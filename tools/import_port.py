"""Build native port streets from a local material snapshot."""

import argparse
import json
from pathlib import Path
import struct
import zlib

from import_materials import ROOT, load_text, verified_bytes, write_output
from resource_codecs.archives import extract_entry

# PORTMAP and ZA_DAT are indexed by port. CHAR is indexed by protagonist
# (MAIN.EXE 0xCD19); each starting-port bundle carries that route's actor.
PORT_INDICES = {'lisbon': 0, 'seville': 1, 'london': 29, 'amsterdam': 33, 'genoa': 8, 'istanbul': 2}
STARTING_ACTORS = {'lisbon': 0, 'seville': 1, 'london': 2, 'amsterdam': 3, 'genoa': 4, 'istanbul': 5}
# MENU.DAT record 58 lists the ZA_DAT slots in this order.
FACILITY_SLOTS = {name: i for i, name in enumerate(('exchange', 'tavern', 'shipyard', 'dock', 'inn', 'palace',
                                                    'guild', 'manor', 'bank', 'item_shop', 'church', 'fortune_teller'))}

# DATA1 entry 15 port table, including supply ports beyond the street maps.
PORTS_OFFSET, PORT_COUNT = 0x52B0, 130
PORT = struct.Struct('<HH17sx')
PORT_NAME_BASE = 0x400A0

SLOTS_PER_PORT = len(FACILITY_SLOTS)  # ZA_DAT stores one byte per coordinate, x followed by y.
DOCK_SLOT = FACILITY_SLOTS['dock']
MAP_WIDTH = 96
TILE = 16
PLANES = 4
PLANE_BYTES = TILE * TILE // 8
TRANSPARENT = 1 << PLANES
# MAIN 0x1DAC2 selects one entry every four hours; 0x1DAFF indexes 16 BRG triplets.
PHASES = ('night', 'dawn', 'day', 'dusk')
PHASE_TABLE = 0x4471C
PALETTE_BASE = 0x44724
PALETTE_BYTES = TRANSPARENT * 3
PALETTE_REFERENCE = 'reference/port-palettes.rgb'


def day_palette(rgb):
    index = PHASES.index('day') * PALETTE_BYTES
    return rgb[index:index + PALETTE_BYTES]


def extract_palette(main, index):
    start = PALETTE_BASE + index * PALETTE_BYTES
    raw = main[start:start + PALETTE_BYTES]
    if len(raw) != PALETTE_BYTES or max(raw) > 15:
        raise ValueError('Invalid MAIN palette')
    return bytes(raw[i + channel] * 17 for i in range(0, len(raw), 3) for channel in (1, 2, 0))


def extract_port_palettes(main, daylight=None):
    if main[PHASE_TABLE:PHASE_TABLE + 6] != bytes((0, 1, 2, 2, 3, 0)):
        raise ValueError('Unsupported MAIN street lighting schedule')
    rgb = b''.join(extract_palette(main, i) for i in range(len(PHASES)))
    street_palettes(rgb, day_palette(rgb) if daylight is None else daylight)
    return rgb


def street_palettes(rgb, daylight):
    if len(rgb) != len(PHASES) * PALETTE_BYTES:
        raise ValueError('Expected four street palettes')
    palettes = dict(zip(PHASES, (rgb[i:i + PALETTE_BYTES] for i in range(0, len(rgb), PALETTE_BYTES))))
    # CHAR sprites use the lower eight color slots plus a separate opacity mask.
    fixed = PALETTE_BYTES // 2
    if palettes['day'] != daylight or any(colors[:fixed] != daylight[:fixed] for colors in palettes.values()):
        raise ValueError('Street palette does not match the calibrated day or fixed actor colors')
    return palettes


def street_id(index):
    return next((name for name, value in PORT_INDICES.items() if value == index), f'port-{index}')


def facility_cell(doors, port_index, slot):
    record_size = SLOTS_PER_PORT * 2
    if len(doors) % record_size or not 0 <= port_index < len(doors) // record_size:
        raise ValueError('Unsupported port entrance table')
    if not 0 <= slot < SLOTS_PER_PORT:
        raise ValueError(f'Unknown street entrance slot {slot}')
    start = port_index * record_size + slot * 2
    cell = list(doors[start:start + 2])
    if max(cell) >= MAP_WIDTH:
        raise ValueError(f'Missing street entrance for port {port_index}, slot {slot}')
    return cell


def unpack_tiles(data, planes):
    stride = PLANE_BYTES * planes
    if not data or len(data) % stride:
        raise ValueError('Incomplete planar tiles')
    tiles = []
    for start in range(0, len(data), stride):
        pixels = bytearray(TILE * TILE)
        for plane in range(planes):
            begin = start + plane * PLANE_BYTES
            for i, value in enumerate(data[begin:begin + PLANE_BYTES]):
                for bit in range(8):
                    if value & (0x80 >> bit):
                        pixels[i * 8 + bit] |= 1 << plane
        tiles.append(bytes(pixels))
    return tiles


def raster(rows, tiles):
    return [b''.join(tiles[t][y * TILE:(y + 1) * TILE] for t in row)
            for row in rows for y in range(TILE)]


def png_chunk(kind, payload):
    return (struct.pack('>I', len(payload)) + kind + payload
            + struct.pack('>I', zlib.crc32(kind + payload)))


def indexed_png(rows, palette, masked=False):
    header = struct.pack('>IIBBBBB', len(rows[0]), len(rows), 8, 3, 0, 0, 0)
    colors = palette + (bytes(3) if masked else b'')
    alpha = png_chunk(b'tRNS', bytes([255]) * TRANSPARENT + bytes(1)) if masked else b''
    body = zlib.compress(b''.join(b'\0' + row for row in rows))
    return (b'\x89PNG\r\n\x1a\n' + png_chunk(b'IHDR', header) + png_chunk(b'PLTE', colors)
            + alpha + png_chunk(b'IDAT', body) + png_chunk(b'IEND', b''))


def light_street(terrain, palettes):
    # indexed_png writes PLTE immediately after IHDR. Keep the compressed index plane intact.
    header_end = 8 + 12 + struct.unpack_from('>I', terrain, 8)[0]
    day_chunk = png_chunk(b'PLTE', palettes['day'])
    if not terrain.startswith(day_chunk, header_end):
        raise ValueError('Street PNG is missing its original indexed day palette')
    return {f'terrain-{phase}.png': terrain[:header_end] + png_chunk(b'PLTE', colors)
            + terrain[header_end + len(day_chunk):] for phase, colors in palettes.items() if phase != 'day'}


def build_port(grid, chips, params, actor, palette, labels, *, port_id, dock):
    tiles = unpack_tiles(chips, PLANES)
    if len(grid) != MAP_WIDTH ** 2 or len(tiles) != 240 or max(grid) >= len(tiles):
        raise ValueError('Unsupported port grid or chip layout')
    if len(params) != 4 or not (params[1] <= params[2] <= params[3] <= len(tiles)):
        raise ValueError('Unsupported port terrain thresholds')
    if len(palette) != TRANSPARENT * 3:
        raise ValueError('Expected sixteen RGB colors')
    rows = [grid[i:i + MAP_WIDTH] for i in range(0, len(grid), MAP_WIDTH)]
    # Each anchor occupies four tiles. The original tests the two at its feet.
    _, lower, split, upper = params
    walk = []
    for feet in rows[1:]:
        walk.append(''.join('1' if left < split and (right < lower or split <= right < upper)
                            else '0' for left, right in zip(feet, feet[1:])) + '0')
    walk.append('0' * MAP_WIDTH)
    # On first arrival MAIN.EXE 0xD019..0xD02F places the actor one row below the dock.
    x, y = dock
    if not (0 <= x < MAP_WIDTH and 0 <= y < MAP_WIDTH - 1
            and walk[y][x] == '1' and walk[y + 1][x] == '1'):
        raise ValueError('Port arrival or dock entrance is obstructed')

    port = dict(schema='native-port-v1', id=port_id, tile_size=TILE,
                spawn=[x, y + 1], walk=walk, labels=labels)
    output = {'terrain.png': indexed_png(raster(rows, tiles), palette),
              'port.json': (json.dumps(port, ensure_ascii=False) + '\n').encode('utf-8')}
    if actor is None:
        return output

    parts = unpack_tiles(actor, PLANES + 1)
    expected_frames = 8  # Two poses per cardinal direction in a protagonist CHAR entry.
    if len(parts) != expected_frames * 4:
        raise ValueError('Unsupported character frame layout')
    parts = [bytes(min(value, TRANSPARENT) for value in part) for part in parts]
    char_rows = [[i + slot for i in range(0, len(parts), 4) for slot in (row, row + 1)]
                 for row in (0, 2)]
    output['actor.png'] = indexed_png(raster(char_rows, parts), palette, True)
    return output


def prepare_port(source, port_id='lisbon'):
    return next(prepare_ports(source, (port_id,)))[1]


def prepare_ports(source, cities=None):
    # A full import shares the verified archives, labels and regional tiles.
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    if manifest.get('schema') != 'daikoukai2-material-source-v1':
        raise ValueError('Unsupported source manifest')
    files = {item['name']: item for item in manifest['files']}

    def material(name):
        return verified_bytes(source / 'files' / name, files[name])

    selector = material('CHIP_NO.DAT')
    if len(selector) != 100:
        raise ValueError('Unsupported port chip selector layout')
    indices = {street_id(i): i for i in range(len(selector))}
    chips = material('PORTCHIP.LZW')
    translation = load_text(source, manifest)
    menu = next(bank['translations'] for bank in translation['banks'] if bank['file'] == 'MENU.DAT')
    labels = dict(save=menu['20'][1], load=menu['20'][2], resume=menu['31'][0])
    doors = material('ZA_DAT.DAT')
    daylight = verified_bytes(source / 'reference/lisbon-day.rgb', manifest['lisbon_day_palette'])
    reference = source / PALETTE_REFERENCE
    if not reference.is_file():
        raise ValueError('Missing street palette snapshot. Pass --palette-main with the original MAIN.EXE.')
    palettes = street_palettes(reference.read_bytes(), daylight)
    maps = material('PORTMAP.LZW')
    tiles = {}
    names = next(table['strings'] for table in translation['executables'] if table['file'] == 'MAIN.EXE')
    for port_id in indices if cities is None else cities:
        if port_id not in indices:
            raise ValueError(f'Unknown street {port_id}')
        port_index = indices[port_id]
        entry = selector[port_index] * 2
        dock = facility_cell(doors, port_index, DOCK_SLOT)
        actor = extract_entry(material('CHAR.LZW'), STARTING_ACTORS[port_id]) if port_id in STARTING_ACTORS else None
        if entry not in tiles:
            tiles[entry] = extract_entry(chips, entry), extract_entry(chips, entry + 1)
        output = build_port(extract_entry(maps, port_index), *tiles[entry], actor,
                            daylight, labels, port_id=port_id, dock=dock)
        output.update(light_street(output['terrain.png'], palettes))

        port = json.loads(output['port.json'])
        port['index'] = port_index
        # Use the player's tile-set selector for the matching room paintings.
        port['region'] = selector[port_index]
        name_offset = PORT_NAME_BASE + port_index * PORT.size
        port['name'] = next((row['text'] for row in names if row['offset'] == name_offset), port_id.capitalize())
        port['doors'] = {}
        for name, slot in FACILITY_SLOTS.items():
            offset = (port_index * SLOTS_PER_PORT + slot) * 2
            if doors[offset:offset + 2] != b'\xff\xff':
                cell = facility_cell(doors, port_index, slot)
                if port['walk'][cell[1]][cell[0]] != '1':
                    raise ValueError(f'Obstructed {name} at port {port_index}')
                port['doors'][name] = dict(cell=cell, dispatch=[port_index, slot])
                # MAIN 0x31129 uses CHIP_NO's regional tile set to identify mosques.
                if name == 'church' and selector[port_index] == 2:
                    port['doors'][name]['mosque'] = True
        output['port.json'] = (json.dumps(port, ensure_ascii=False) + '\n').encode()
        yield port_id, output


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--port', default='lisbon', help='A starting city, port-N, or all')
    parser.add_argument('--output', type=Path)
    parser.add_argument('--palette-main', type=Path, help='Prepare the local street palette snapshot from MAIN.EXE')
    args = parser.parse_args()
    if args.palette_main:
        reference = args.source / PALETTE_REFERENCE
        rgb = extract_port_palettes(args.palette_main.read_bytes(), (args.source / 'reference/lisbon-day.rgb').read_bytes())
        if reference.exists() and reference.read_bytes() != rgb:
            raise ValueError('Existing street palette snapshot differs')
        if not reference.exists():
            with reference.open('xb') as out:
                out.write(rgb)
    if args.port == 'all':
        parent = args.output or ROOT / 'assets/generated/ports'
        for city, files in prepare_ports(args.source):
            write_output(parent / city, files)
        print(f'Prepared all streets in {parent}')
    else:
        output = args.output or ROOT / 'assets/generated/ports' / args.port
        write_output(output, prepare_port(args.source, args.port))
        print(f'{args.port.capitalize()} terrain and native port data verified in {output}')
