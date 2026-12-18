"""Convert researched port facility scripts and their artwork to native event data."""

import argparse
import json
from pathlib import Path
from struct import Struct, unpack_from

from import_materials import ROOT, load_text, verified_bytes, write_output
from import_port import DOCK_SLOT, PORT, PORTS_OFFSET, PORT_INDICES, FACILITY_SLOTS, facility_cell, indexed_png
from resource_codecs.archives import extract_entry, read_archive
from resource_codecs.images import decode_frame, image_slices
from scenario_format import dispatch_rows, scenario_blocks

# ZA_DAT facility slots and route-specific flags.
FACILITIES = {'manor': 7, 'tavern': 1, 'shipyard': 2}
FLAGS = {0: 'met_father', 1: 'received_gift', 3: 'ship_collected', 4: 'visited_tavern', 5: 'received_funds'}
# The protagonist index selects SNR(index + 1) and a 50-byte MAIN name record.
# The translation snapshot retains the source offset and size of each name field.
FIRST_NAME_RECORD = 0x3b3fe
NAME_RECORD_SIZE = 50
# MAIN 0x9EA8 maps three fame words, seven national standings and a rank.
STANDINGS_OFFSET = 0x12a2 - 0x0cec
STANDING = Struct('<3H7sB')
# MAIN 0x1A809 loads 0x51 bytes of rank titles, 0x2F167 indexes nine-byte slots.
RANK_TITLE = Struct('9s')
ROUTES = {
    'ernst': (3, 'amsterdam', {'manor': 7}, {}),
    'pietro': (4, 'genoa', {'tavern': 1}, {}),
    'ali': (5, 'istanbul', {'shipyard': 2}, {}),
    'joao': (0, 'lisbon', FACILITIES, FLAGS),
    'otto': (2, 'london', {'palace': 5, 'shipyard': 2, 'dock': 3, 'tavern': 1}, {}),
    'catalina': (1, 'seville', {'dock': DOCK_SLOT}, {0: 'catalina_flag_0'}),
}
# Timing and audio cues are independent of selecting a conversation window or portrait.
PRESENTATION = {0xc7: 1, 0xca: 2}
FACE_WIDTH, FACE_HEIGHT = 64, 80  # KAO portrait blit at MAIN.EXE file offset 0xC01E.
SHIP_SIZE = 64  # DATA1 entry 14, last monochrome tile drawn by MAIN.EXE at 0xD176.
SHIP_OFFSET = 0x3ca0
FRAME_OFFSET = 0x2c20  # DATA1 entry 14: four corners followed by top, left, right, bottom.
# DATA1 entry 9. MAIN 0x3276F uses four suits plus a back, 0x33208
# draws six dice from the next byte. The dice are drawn in face order.
TAVERN_TILES = (('cards', 5, 32, 48), ('dice', 6, 24, 24))
# Source data groups and byte fields positively identified on these two paths.
STORES = {(5, 0, 15): 'carlota_contact', (5, 1, 15): 'lucia_contact',
          (6, 0, 63): 'backpack_slot_0'}


def compile_event(data, base, start, end, messages, flags=FLAGS):
    code, labels, jumps = [], {}, []
    pos = start
    while pos < end:
        labels[pos] = len(code)
        op = data[pos]

        def take(size):
            if pos + size > end:
                raise ValueError(f'Truncated opening instruction at {pos:#x}')
            return data[pos:pos + size]

        if op in PRESENTATION:
            raw = take(PRESENTATION[op])
        elif op == 0xc0 and take(2)[1] in (0, 1, 2):
            raw = take(2)
            code.append(['window', raw[1]])
        elif op == 0xcc:
            raw = take(3)
            face = int.from_bytes(raw[1:], 'big')
            if face >= 128:
                raise ValueError(f'Expected a KAO portrait at {pos:#x}')
            code.append(['portrait', face])
        elif op == 0xc4:
            raw = take(1)
            code.append(['clear_windows'])
        elif op == 0xc8:
            raw = take(3)
            record = int.from_bytes(raw[1:], 'big')
            if str(record) not in messages:
                raise ValueError(f'Missing message {record} at {pos:#x}')
            code.append(['say', record])
        elif op in (0xac, 0xad, 0xfe, 0x8e, 0x8f):
            raw = take({0xac: 4, 0xad: 4, 0xfe: 3, 0x8e: 5, 0x8f: 5}[op])
            target = base + int.from_bytes(raw[-2:], 'big')
            jumps.append((len(code), pos, target))
            if op == 0xfe:
                code.append(['jump', target])
            elif op in (0xac, 0xad) and raw[1] in flags:
                code.append(['jump_if_flag', flags[raw[1]], op == 0xac, target])
            elif op in (0x8e, 0x8f) and raw[1] == 1:
                code.append(['jump_before' if op == 0x8e else 'jump_after', raw[2], target])
            else:
                raise ValueError(f'Unsupported opening condition at {pos:#x}')
        elif op == 0x0f and take(3) == bytes([op, 1, 7]):
            # Only the verified read of the current time into comparison variable 1.
            raw = take(3)
            code.append(['read_time'])
        elif op == 0x2c and take(3)[1] in flags and take(3)[2] == 1:
            raw = take(3)
            code.append(['set_flag', flags[raw[1]]])
        elif op == 0x0c:
            raw = take(4)
            if raw[1] == 0 and take(6)[4:] == bytes([0xe6, 0]):
                raw = take(6)
                amount = int.from_bytes(raw[2:4], 'big', signed=True)
                if amount < 0:
                    raise ValueError(f'Unsupported debit in opening event at {pos:#x}')
                code.append(['add_gold', amount])
            elif raw == bytes([op, 63, 0, 1]):
                code.append(['mark_route_event'])
            else:
                raise ValueError(f'Unsupported variable use at {pos:#x}')
        elif op == 0xdc:
            raw = take(8)
            field = STORES.get(tuple(raw[2:5]))
            if raw[1] != 0 or raw[5:7] != bytes([0x1d, 0]) or field is None:
                raise ValueError(f'Unsupported opening field write at {pos:#x}')
            code.append(['set_value', field, raw[7]])
        elif op == 0xf9 and take(3)[1:] == bytes([5, 5]):
            raw = take(3)
            code.append(['set_value', 'ship_template', raw[1]])
        elif op == 0xfa:
            raw = take(4)
            name_record = int.from_bytes(raw[2:], 'big')
            if str(name_record) not in messages:
                raise ValueError(f'Missing ship name {name_record} at {pos:#x}')
            code.append(['commission_ship', name_record])
        elif op == 0xfb:
            raw = take(2)
            code.append(['set_value', 'navigator', raw[1]])
        elif op in (0xf8, 0xf2):
            raw = take(1)
            code.append(['suppress_service' if op == 0xf8 else 'end'])
        else:
            raise ValueError(f'Unsupported opening instruction {op:#04x} at {pos:#x}')
        pos += len(raw)
    if not code or code[-1] != ['end']:
        raise ValueError(f'Unterminated opening event at {start:#x}')
    for index, origin, target in jumps:
        if target not in labels or labels[target] <= index:
            raise ValueError(f'Invalid opening branch at {origin:#x} to {target:#x}')
        code[index][-1] = labels[target]
    return code


def read_facilities(data, doors, messages, *, port_id=PORT_INDICES['lisbon'], facilities=FACILITIES, flags=FLAGS):
    base, stop = scenario_blocks(data)[0][0]
    entries = {}
    for port, slot, start in dispatch_rows(data, base, stop):
        if (port, slot) in entries:
            raise ValueError('Duplicate facility key')
        entries[port, slot] = start
    offsets = sorted(set(entries.values()) | {stop})
    result = {}
    for name, slot in facilities.items():
        if (port_id, slot) not in entries:
            raise ValueError(f'Missing port {port_id} event for {name}')
        start = entries[port_id, slot]
        end = offsets[offsets.index(start) + 1]
        cell = facility_cell(doors, port_id, slot)
        result[name] = dict(cell=cell, code=compile_event(data, base, start, end, messages, flags))
    return result


def planar_rows(raw, width, height, planes):
    stride = width // 8 * planes
    if len(raw) != stride * height:
        raise ValueError('Unexpected planar image length')
    rows = []
    for y in range(height):
        row = bytearray()
        for pos in range(y * stride, (y + 1) * stride, planes):
            for bit in reversed(range(8)):
                row.append(sum(((raw[pos + p] >> bit) & 1) << p for p in range(planes)))
        rows.append(row)
    return rows


def tavern_art(raw, palette):
    offset = 0
    output = {}
    for name, count, width, height in TAVERN_TILES:
        size = width * height * 4 // 8
        end = offset + count * size
        tiles = [planar_rows(raw[i:i + size], width, height, 4) for i in range(offset, end, size)]
        output[name + '.png'] = indexed_png([b''.join(row) for row in zip(*tiles)], palette)
        offset = end
    if offset != len(raw):
        raise ValueError('Unexpected tavern tile layout')
    return output


def dialogue_art(slots, material, palette, ids):
    if len(palette) != 16 * 3:
        raise ValueError('Incompatible dialogue palette')
    output = {}
    if ids:
        kao = material('KAO.LZW')
        rows = [bytearray() for _ in range(FACE_HEIGHT)]
        for face in ids:
            pixels = planar_rows(extract_entry(kao, face), FACE_WIDTH, FACE_HEIGHT, 3)
            for row, line in zip(rows, pixels):
                row.extend(line)
        output['portraits.png'] = indexed_png(rows, palette)
    data = material('DATA1.LZW')
    output.update(tavern_art(extract_entry(data, 9), palette))
    ui_data = extract_entry(data, 14)
    ship = planar_rows(ui_data[SHIP_OFFSET:], SHIP_SIZE, SHIP_SIZE, 1)
    # The second column starts half a ship lower, repeating every two columns.
    backdrop = [line + ship[(y + SHIP_SIZE // 2) % SHIP_SIZE] for y, line in enumerate(ship)]
    output['ships.png'] = indexed_png(backdrop, palette)
    # NinePatchRect's 3x3 grid assembled from the original eight 8x8 tiles and paper colour.
    edge = 8
    stride = edge * edge // 8 * 4
    tiles = [planar_rows(ui_data[i:i + stride], edge, edge, 4)
             for i in range(FRAME_OFFSET, FRAME_OFFSET + stride * 8, stride)]
    tiles.append([bytes([7]) * edge] * edge)
    frame = [b''.join(tiles[index][y] for index in strip)
             for strip in ((0, 4, 1), (5, 8, 6), (2, 7, 3)) for y in range(edge)]
    output['window.png'] = indexed_png(frame, palette)
    graph = material('GRAPH.DAT')
    slices = image_slices(graph)
    for name, slot in slots.items():
        start, end = slices[6 + slot]  # Facility renderer at MAIN.EXE 0xD258.
        width, _, pixels = decode_frame(graph[start:end])
        output[name + '.png'] = indexed_png([pixels[i:i + width] for i in range(0, len(pixels), width)], palette)
    return ids, output


def dock_record_reads(template, protagonist, street_count):
    # DATA1 entry 15 starts at DS:0CEC. MAIN 0x36318..0x36337 maps script
    # groups 1, 2 and 3. Group 2 +7 is selected by the new-game route.
    origin = 0x0cec
    standing = STANDINGS_OFFSET + STANDING.size * protagonist
    person = 0x12fe - origin + NAME_RECORD_SIZE * protagonist
    if person + NAME_RECORD_SIZE >= len(template):
        raise ValueError('Truncated new-game dock records')
    reads = [[2, 0, 7, 8, protagonist]]
    for offset in (0, 2, 4):
        reads.append([1, protagonist, offset, 16, unpack_from('<H', template, standing + offset)[0]])
    reads.append([1, protagonist, 13, 8, template[standing + 13]])
    # The script reads a word at +49, then masks its low three bits.
    reads.append([3, protagonist, 49, 16, unpack_from('<H', template, person + 49)[0]])
    # Groups 4 and 12 are selected by MAIN 0x3633A and 0x363B9.
    # These byte reads precede scripted bit changes to a map and port records.
    reads.append([4, 9, 20, 8, template[0x2a6e - origin + 9 * 22 + 20]])
    flags_offset = PORT.size - 1
    for i in range(street_count):
        reads.append([12, i, flags_offset, 8, template[PORTS_OFFSET + i * PORT.size + flags_offset]])
    return reads


def prepare_opening(source, route='joao'):
    if route not in ROUTES:
        raise ValueError(f'Unsupported opening route: {route}')
    return next(prepare_openings(source, (route,)))[1]


def prepare_openings(source, routes=ROUTES):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    if manifest.get('schema') != 'daikoukai2-material-source-v1':
        raise ValueError('Unsupported source manifest')
    files = {item['name']: item for item in manifest['files']}

    def material(name):
        return verified_bytes(source / 'files' / name, files[name])

    translation = load_text(source, manifest)
    # CD uses the same full-size KAO records as CC, with a runtime index.
    portrait_bytes = FACE_WIDTH * FACE_HEIGHT * 3 // 8
    ids = [row['index'] for row in read_archive(material('KAO.LZW')) if row['unpacked'] == portrait_bytes]
    main = next(b['strings'] for b in translation['executables'] if b['file'] == 'MAIN.EXE')
    names = {row['offset']: row for row in main}
    palette = verified_bytes(source / 'reference/lisbon-day.rgb', manifest['lisbon_day_palette'])
    ids, art = dialogue_art(FACILITY_SLOTS, material, palette, ids)
    data1 = material('DATA1.LZW')
    template = extract_entry(data1, 15)
    street_count = len(material('CHIP_NO.DAT'))
    doors = material('ZA_DAT.DAT')
    for route in routes:
        protagonist, port, slots, flags = ROUTES[route]
        output = art.copy()
        scenario = f'SNR{protagonist + 1}'
        bank = scenario + '.MES'
        messages = next(b['translations'] for b in translation['banks'] if b['file'] == bank)
        script = material(scenario + '.DAT')
        if route in ('joao', 'catalina'):
            facilities = read_facilities(script, doors, messages, port_id=PORT_INDICES[port], facilities=slots, flags=flags)
        else:
            facilities = {name: dict(cell=facility_cell(doors, PORT_INDICES[port], slot)) for name, slot in slots.items()}
        name_offset = FIRST_NAME_RECORD + protagonist * NAME_RECORD_SIZE
        given = names[name_offset]
        surname = names[name_offset + given['field_size']]
        document = dict(schema='native-opening-v2', route=route, port=port, bank=bank, portrait_ids=ids,
                        given_name=given['text'], surname=surname['text'], facilities=facilities, rooms=list(FACILITY_SLOTS))
        if route == 'otto':
            document['destinations'] = {city: dict(id=i, cell=facility_cell(doors, i, DOCK_SLOT))
                                        for city, i in PORT_INDICES.items() if city != port}
        entry = 17 if route == 'ali' else 16
        titles = extract_entry(data1, entry)
        if len(titles) != 0x51:
            raise ValueError('Invalid palace rank title table')
        document['rank_titles'] = []
        for (field,) in RANK_TITLE.iter_unpack(titles):
            label, separator, padding = field.partition(b'\0')
            if not label or not separator or any(padding):
                raise ValueError('Invalid palace rank title')
            document['rank_titles'].append(label.decode('cp932'))
        if 'rank_titles' in translation:
            labels = translation['rank_titles'][str(entry)]
            if len(labels) != len(document['rank_titles']) or not all(labels):
                raise ValueError('Invalid translated rank titles')
            document['rank_titles'] = labels
        document['dock_record_reads'] = dock_record_reads(template, protagonist, street_count)
        output['opening.json'] = (json.dumps(document, ensure_ascii=False) + '\n').encode()
        yield route, output


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--route', choices=ROUTES, default='joao')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    output_dir = args.output or ROOT / 'assets/generated/scenarios' / args.route
    write_output(output_dir, prepare_opening(args.source, args.route))
    print(f'Native {args.route} opening verified in {output_dir}')
