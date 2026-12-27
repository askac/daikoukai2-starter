"""Trim the verified FluidR3 GM bank without resampling or changing its programs."""

from collections import defaultdict
from struct import Struct, pack


# SoundFont 2.01 sections 7 and 8. The terminal row of each table supplies
# the exclusive end index for the preceding preset, instrument or zone.
HEADER = Struct('<4sI')
PRESET = Struct('<20sHHHIII')
INSTRUMENT = Struct('<20sH')
BAG = Struct('<HH')
GEN = Struct('<HH')
MOD = Struct('<HHhHH')
SAMPLE = Struct('<20sIIIIIBbHH')
KEY_RANGE, INSTRUMENT_ID, SAMPLE_ID = 43, 41, 53
MONO, RIGHT, LEFT = 1, 2, 4
GUARD = 46
MIDI_KEYS = frozenset(range(128))
DRUM_BANK = 128


def chunk(tag, data):
    return HEADER.pack(tag, len(data)) + data + bytes(len(data) % 2)


def chunks(data, form):
    if data[:4] != form:
        raise ValueError(f'Expected SoundFont form {form!r}')
    pos = len(form)
    while pos < len(data):
        tag, size = HEADER.unpack_from(data, pos)
        pos += HEADER.size
        if pos + size > len(data):
            raise ValueError('Truncated SoundFont chunk')
        yield tag, data[pos:pos + size]
        pos += size + size % 2
    if pos != len(data):
        raise ValueError('Invalid SoundFont alignment')


def zones(tables, requested, preset):
    header, fmt, prefix, pointer, link = (
        (b'phdr', PRESET, b'p', 3, INSTRUMENT_ID) if preset else (b'inst', INSTRUMENT, b'i', 1, SAMPLE_ID))
    rows = list(fmt.iter_unpack(tables[header]))
    bags = list(BAG.iter_unpack(tables[prefix + b'bag']))
    generators = list(GEN.iter_unpack(tables[prefix + b'gen']))
    modulators = list(MOD.iter_unpack(tables[prefix + b'mod']))
    output, indices, mods, gens = [], [], [], []
    references = defaultdict(set)
    for i, row in enumerate(rows[:-1]):
        key = (row[2], row[1]) if preset else i
        if key not in requested:
            continue
        output.append(row[:pointer] + (len(indices),) + row[pointer + 1:])
        for j in range(row[pointer], rows[i + 1][pointer]):
            g, m = bags[j]
            end_g, end_m = bags[j + 1]
            zone = generators[g:end_g]
            keys = requested[key]
            for op, value in zone:
                if op == KEY_RANGE:
                    keys = keys.intersection(range(value & 255, (value >> 8) + 1))
            if not keys:
                continue
            indices.append((len(gens), len(mods)))
            mods.extend(modulators[m:end_m])
            for op, value in zone:
                if op == link:
                    references[value].update(keys)
                gens.append((op, value))
    if len(output) != len(requested) or not references:
        raise ValueError(f'Missing SoundFont {header!r} selection')
    output.append(rows[-1][:pointer] + (len(indices),) + rows[-1][pointer + 1:])
    indices.append((len(gens), len(mods)))
    mods.append(modulators[-1])
    remap = {old: new for new, old in enumerate(sorted(references))}
    tables[header] = b''.join(fmt.pack(*row) for row in output)
    tables[prefix + b'bag'] = b''.join(BAG.pack(*row) for row in indices)
    tables[prefix + b'mod'] = b''.join(MOD.pack(*row) for row in mods)
    tables[prefix + b'gen'] = b''.join(GEN.pack(op, remap[value] if op == link else value)
                                      for op, value in gens) + GEN.pack(*generators[-1])
    return references


def instruments():
    from audition_rhythm import SIDE_STICK, SNARE, TAMBOURINE, HIGH_CONGA, LOW_CONGA, MARACAS
    from audition_scores import PRESETS, PHRASES, PIZZICATO
    from import_modern_audio import MENU_PARTS

    programs = set(PRESETS.values()) | {PIZZICATO}
    for phrase in PHRASES.values():
        programs.update(phrase.values())
    programs.update(program for program, _ in MENU_PARTS.values())
    return programs, {SIDE_STICK, SNARE, TAMBOURINE, HIGH_CONGA, LOW_CONGA, MARACAS}


def subset(data, programs, drums):
    if HEADER.unpack_from(data) != (b'RIFF', len(data) - HEADER.size):
        raise ValueError('Invalid SoundFont length')
    (info, samples, pdta) = (part for tag, part in chunks(data[HEADER.size:], b'sfbk') if tag == b'LIST')
    if dict(chunks(info, b'INFO'))[b'ifil'] != pack('<HH', 2, 1):
        raise ValueError('Expected a SoundFont 2.01 bank')
    (raw,) = (part for tag, part in chunks(samples, b'sdta') if tag == b'smpl')
    tables = dict(chunks(pdta, b'pdta'))
    requested = {(0, program): MIDI_KEYS for program in programs}
    requested[DRUM_BANK, 0] = set(drums)
    instruments = zones(tables, requested, True)
    selected = zones(tables, instruments, False)
    headers = list(SAMPLE.iter_unpack(tables[b'shdr']))
    ids = {old: new for new, old in enumerate(sorted(selected))}
    # A zone can reference just one half of a stereo pair. Keep its partner
    # after the directly referenced samples so the generator indices stay valid.
    for i in sorted(selected):
        link, kind = headers[i][-2:]
        if kind in (RIGHT, LEFT):
            ids.setdefault(link, len(ids))
    pcm, output = bytearray(), bytearray()
    for i in ids:
        name, start, end, loop, stop, rate, pitch, fine, link, kind = headers[i]
        if kind not in (MONO, RIGHT, LEFT) or (kind != MONO and link not in ids):
            raise ValueError('Unsupported or incomplete linked samples')
        if not start < end <= len(raw) // 2 or not start <= loop <= stop <= end:
            raise ValueError('Invalid sample or loop bounds')
        delta = len(pcm) // 2 - start
        output.extend(SAMPLE.pack(name, start + delta, end + delta, loop + delta, stop + delta,
                                  rate, pitch, fine, 0 if kind == MONO else ids[link], kind))
        pcm.extend(raw[2 * start:2 * end])
        pcm.extend(bytes(2 * GUARD))
    tables[b'shdr'] = output + SAMPLE.pack(*headers[-1])
    pdta = b'pdta' + b''.join(chunk(tag, part) for tag, part in tables.items())
    return chunk(b'RIFF', b'sfbk' + chunk(b'LIST', info) + chunk(b'LIST', b'sdta' + chunk(b'smpl', pcm))
                 + chunk(b'LIST', pdta))
