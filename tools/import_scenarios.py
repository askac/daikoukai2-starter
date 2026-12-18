"""Convert all seven PC-98 SNDT banks to structured native scenario programs."""

import argparse
import json
from pathlib import Path

from import_main_rules import load_rules
from import_materials import ROOT, load_text, verified_bytes, write_output
from import_port import indexed_png
from resource_codecs.images import decode_frame, image_slices
import scenario_alu
from scenario_records import prepare_records
import scenario_effects
import scenario_presentation
from scenario_format import DWORD, HEADER_SIZE, WORD, dispatch_rows, scenario_blocks


# SNR0 holds common events and SNR1 through SNR6 are the six protagonist banks.
BANKS = tuple(f'SNR{i}' for i in range(7))


def message_count(data):
    # MAIN.EXE 0x36BB1: the first big-endian dword is the first record offset.
    if len(data) < DWORD.size:
        raise ValueError('Truncated MES directory')
    first = DWORD.unpack_from(data)[0]
    if not DWORD.size <= first < len(data) or first % DWORD.size:
        raise ValueError('Invalid MES directory size')
    bounds = [offset for offset, in DWORD.iter_unpack(data[:first])] + [len(data)]
    for start, end in zip(bounds, bounds[1:]):
        if not start < end <= len(data) or data[end - 1] != 0:
            raise ValueError(f'Invalid MES record at {start:#x}')
    return len(bounds) - 1


def convert_subblock(data, base, end, count):
    rows = dispatch_rows(data, base, end)
    starts = sorted({address for _, _, address in rows})
    labels, instructions = {}, []
    for pos, stop in zip(starts, starts[1:] + [end]):
        while pos < stop:
            opcode = data[pos]
            if opcode < 0xc0:
                decode = scenario_alu.decode
            elif opcode < 0xe0:
                decode = scenario_presentation.decode
            else:
                decode = scenario_effects.decode
            following, instruction = decode(data, pos, stop)
            if 'message_id' in instruction and not 0 <= instruction['message_id'] < count:
                raise ValueError(f'Unknown MES record {instruction["message_id"]} at {pos:#x}')
            labels[pos] = len(instructions)
            instructions.append(dict(source_offset=pos, opcode=opcode, **instruction))
            pos = following
    if instructions and instructions[-1]['op'] not in ('end', 'jump'):
        raise ValueError(f'Unterminated scenario subblock at {base:#x}')
    # The original PC is relative to the subblock, including jumps to other
    # entry bodies. Resolve only after every instruction boundary is known.
    for instruction in instructions:
        if 'target_offset' in instruction:
            address = base + instruction.pop('target_offset')
            if address not in labels:
                raise ValueError(f'Invalid branch at {instruction["source_offset"]:#x} to {address:#x}')
            instruction['target'] = labels[address]
    entries = [dict(key=[primary, secondary], start=labels[address]) for primary, secondary, address in rows]
    return dict(entries=entries, instructions=instructions)


def convert_bank(data, name, count):
    directories = scenario_blocks(data)
    # The supported snapshot tags the common bank 0x80 and the six route
    # banks by their zero-based protagonist index. The remaining header bytes are zero.
    expected_id = 0x80 if name == BANKS[0] else BANKS.index(name) - 1
    header_id = WORD.unpack_from(data, 4)[0]
    if header_id != expected_id or any(data[4 + WORD.size:HEADER_SIZE]):
        raise ValueError(f'Unsupported {name}.DAT header')
    blocks = []
    for i, ranges in enumerate(directories):
        subblocks = []
        for j, (base, end) in enumerate(ranges):
            try:
                subblocks.append(convert_subblock(data, base, end, count))
            except ValueError as exc:
                raise ValueError(f'{name}.DAT block {i}, subblock {j}: {exc}') from exc
        blocks.append(dict(subblocks=subblocks))
    return dict(schema='native-scenario-v1', bank=name, message_bank=name + '.MES',
                header_id=header_id, message_count=count, blocks=blocks)


def record_data(source, manifest, files, layout):
    translation = load_text(source, manifest)
    return prepare_records(
        verified_bytes(source / 'files/DATA1.LZW', files['DATA1.LZW']),
        verified_bytes(source / 'files/COLONY.DAT', files['COLONY.DAT']), translation, layout)


def prepare_scenarios(source):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    if manifest.get('schema') != 'daikoukai2-material-source-v1':
        raise ValueError('Unsupported source manifest')
    files = {item['name']: item for item in manifest['files']}
    output = {'records.json': record_data(source, manifest, files, load_rules(source)['records'])}
    palette = verified_bytes(source / 'reference/lisbon-day.rgb', manifest['lisbon_day_palette'])
    for index, bank in enumerate(BANKS):
        art = f'EVENT{index}.DAT'
        frames = verified_bytes(source / 'files' / art, files[art])
        for image, (start, end) in enumerate(image_slices(frames)):
            width, _, pixels = decode_frame(frames[start:end])
            output[f'{bank}/{image}.png'] = indexed_png(
                [pixels[i:i + width] for i in range(0, len(pixels), width)], palette)
        dat, mes = bank + '.DAT', bank + '.MES'
        if dat not in files or mes not in files:
            raise ValueError(f'Missing scenario file pair for {bank}')
        count = message_count(verified_bytes(source / 'files' / mes, files[mes]))
        program = convert_bank(verified_bytes(source / 'files' / dat, files[dat]), bank, count)
        output[bank + '.json'] = (json.dumps(program, indent=2, ensure_ascii=False) + '\n').encode('utf-8')
    return output


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--output', type=Path, default=ROOT / 'assets/generated/scenarios/programs')
    args = parser.parse_args()
    files = prepare_scenarios(args.source)
    write_output(args.output, files)
    print(f'{len(BANKS)} native scenario programs and their illustrations verified in {args.output}')
