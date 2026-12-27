"""Build the native world chart and its source-resolution coastline."""

import argparse
from collections import deque
import json
from pathlib import Path
import struct

from fleet_routes import CAPTAINS, FLEETS, FLEET_SIZE, opening_fleets, route_graph
from import_main_rules import load_rules
from import_opening import NAME_RECORD_SIZE, STANDING, STANDINGS_OFFSET
from import_materials import ROOT, load_text, verified_bytes, write_output
from import_port import PORT, PORTS_OFFSET, PORT_COUNT, PORT_NAME_BASE, STARTING_ACTORS, indexed_png, street_id
from import_port import PALETTE_REFERENCE, TILE, TRANSPARENT, raster, street_palettes, unpack_tiles
from resource_codecs.archives import extract_entry, read_archive

# MAIN 0x271E3 expands three strips of 30 by 45 blocks, 12 chips per side.
STRIPS, COLUMNS, ROWS, SIDE = 3, 30, 45, 12
DIRECTORY = struct.Struct(f'<{COLUMNS * ROWS}H')
# MAIN 0x9E9E indexes the country records before the protagonist standings.
# 0x13F8E reads the preferred opponent and the two country-indexed byte arrays.
NATIONS_OFFSET = 0x11c2 - 0xcec
NATION = struct.Struct('<2xBBB5xB7s7s7x')
# MAIN 0x2724B reads these six coastline patterns at file offset 0x44E10.
HALF = SIDE // 2
WEST = bytes([15]) * HALF + bytes(HALF)
NORTH = bytes([15]) * SIDE * HALF
EMPTY = bytes(SIDE * HALF)
# MAIN 0x9F7A and 0x9F84 bound the regional market table in DATA1 entry 15.
# MAIN 0x9F6A locates a city's 37-byte market relative to the new-game template.
MARKETS_OFFSET = 0x6ac8 - 0xcec
PORT_MARKET = struct.Struct('<4H6s10sHBB5xB3x')
GOODS_COUNT = 46
REGIONAL_OFFERS = 9
TRADE_REGION = struct.Struct(f'<{GOODS_COUNT}H{REGIONAL_OFFERS}H{REGIONAL_OFFERS}B{REGIONAL_OFFERS}B')
EVENT_POSITION = struct.Struct('<HH')
SEA_EVENT = struct.Struct('<HHB')


def sea_events(template, replacements, layout, origin, warning, terrain):
    # MAIN 353D6..35485. DATA1 stores the initial positions and kinds
    # separately. MONSTER.DAT ends with one empty record for each slot.
    positions, kinds, cursor = (layout[key] - origin for key in ('positions', 'kinds', 'cursor'))
    slots = layout['slots']
    padding = slots * SEA_EVENT.size
    if (not warning or not 0 <= positions < kinds < cursor < len(template) or template[cursor]
            or kinds - positions != EVENT_POSITION.size * slots or cursor - kinds != slots
            or layout['stride'] != SEA_EVENT.size or len(replacements) % SEA_EVENT.size
            or not padding <= len(replacements) <= 255 * SEA_EVENT.size or any(replacements[-padding:])):
        raise ValueError('Unsupported sea event layout')
    points = [(*pair, kind) for pair, kind in zip(EVENT_POSITION.iter_unpack(template[positions:kinds]),
                                                template[kinds:cursor])]
    points.extend(SEA_EVENT.iter_unpack(replacements[:-padding]))
    for x, y, kind in points:
        if (kind >= layout['handlers'] or x >= len(terrain[0]) or y + 1 >= len(terrain)
                or any(terrain[y + j][(x + i) % len(terrain[0])] for j in range(2) for i in range(2))):
            raise ValueError('Invalid sea event position or handler')
    return dict(slots=slots, points=points, warning=warning.strip())


def trade_tables(template, names, goods_ends, records):
    # Use the same pointer order as SNDT group 19.
    if len(records['goods']) != GOODS_COUNT or any(o not in names for o in records['goods']):
        raise ValueError('Missing commodity names')
    goods = [dict(name=names[offset], category=next(i for i, end in enumerate(goods_ends) if item < end))
             for item, offset in enumerate(records['goods'])]
    regions = []
    start, end = (records['groups'][i]['base'] - records['origin'] for i in (14, 15))
    items = GOODS_COUNT + REGIONAL_OFFERS
    gates = items + REGIONAL_OFFERS
    for row in TRADE_REGION.iter_unpack(template[start:end]):
        offers = []
        for item, base, gate in zip(row[items:gates], row[GOODS_COUNT:items], row[gates:]):
            if item == 255:
                break
            if item >= len(goods) or not base:
                raise ValueError('Invalid regional offer')
            offers.append(dict(id=item, price=base, commerce=10 * gate))
        regions.append(dict(offers=offers, sell_prices=row[:len(goods)]))
    return goods, regions


DEFAULTS = (WEST * SIDE, WEST[::-1] * SIDE, NORTH + EMPTY, EMPTY + NORTH,
            NORTH * 2, EMPTY * 2)


def decode_block(data):
    if not data or not 120 <= data[0] & 127 <= 125:
        raise ValueError('Unknown world block template')
    chips = bytearray(DEFAULTS[(data[0] & 127) - 120])
    if data[0] & 128:
        if len(data) != 1:
            raise ValueError('Unexpected data after uniform block')
        return chips
    mask_end = 1 + len(chips) // 8
    mask = data[1:mask_end]
    if len(data) != mask_end + sum(value.bit_count() for value in mask):
        raise ValueError('World block bitmap and exceptions differ')
    changes = iter(data[mask_end:])
    for cell in range(len(chips)):
        if mask[cell // 8] & (128 >> (cell % 8)):
            chips[cell] = next(changes)
    return chips


# MAIN 0x26C8C..0x26CD6 selects the fourth set of eight shore tiles near sand.
SAND = 0x59
SAND_VARIANT = 0x18


def world_rows(tracks, quadrants, shores, *, new_sand=None):
    if len(tracks) != STRIPS or len(quadrants) != 256 * 4 or len(shores) != 512:
        raise ValueError('Unsupported world strip or terrain lookup size')
    # MAIN 0x2734C..0x27401 expands ordinary chips and temporarily removes
    # water artwork. Keep the special quadrants for the final overlay.
    plain = [bytes(0x41 if c & bit else 0 for bit in (8, 4, 2, 1)) for c in range(16)]
    tiles = plain + [quadrants[c * 4:c * 4 + 4] for c in range(len(plain), 256)]
    overlays = []
    expanded = []
    seed = bytes(i if i >= 0x34 else 0 for i in range(256))
    width = STRIPS * COLUMNS * SIDE * 2
    rows = [bytearray(width) for _ in range(ROWS * SIDE * 2)]
    for strip, track in enumerate(tracks):
        if len(track) <= DIRECTORY.size:
            raise ValueError('Missing world blocks')
        offsets = DIRECTORY.unpack_from(track)
        payload = track[DIRECTORY.size:]
        if offsets[0] or any(a >= b for a, b in zip(offsets, (*offsets[1:], len(payload)))):
            raise ValueError('Invalid world block directory')
        for i, (a, b) in enumerate(zip(offsets, (*offsets[1:], len(payload)))):
            chips = decode_block(payload[a:b])
            left = (strip * COLUMNS + i % COLUMNS) * SIDE * 2
            top = i // COLUMNS * SIDE * 2
            for j, chip in enumerate(chips):
                x, y = left + j % SIDE * 2, top + j // SIDE * 2
                tile = tiles[chip]
                if chip >= len(plain):
                    overlays.append((x, y, tile))
                    tile = tile.translate(seed)
                rows[y][x:x + 2] = tile[:2]
                rows[y + 1][x:x + 2] = tile[2:]
    # The rolling three-row mask at 0x266FA preserves the original terrain.
    # Sand checks use the live chart instead, including earlier writes in
    # the same row. Keep the stable center result across scrolling windows.
    solid = bytes(int(i >= 0x29) for i in range(256))
    water_map = [row.translate(solid) for row in rows]
    for y, row in enumerate(rows):
        latitude = y // (SIDE * 2)
        variant = 16 if latitude in (0, ROWS - 1) else 0 if 14 <= latitude <= 30 else 8
        north, middle, south = (water_map[min(max(0, y + dy), len(rows) - 1)] for dy in (-1, 0, 1))
        above, below = rows[max(0, y - 1)], rows[min(len(rows) - 1, y + 1)]
        for x, tile in enumerate(row):
            if tile >= SAND:
                continue
            west = x - 1 if x else x
            east = x + 1 if x + 1 < width else x
            # MAIN 0x26C2A..0x26C85. North is bit 0, clockwise.
            mask = (north[x] | north[east] << 1 | middle[east] << 2 | south[east] << 3 |
                    south[x] << 4 | south[west] << 5 | middle[west] << 6 | north[west] << 7)
            shore = shores[mask if middle[x] else 256 + mask]
            desert = above[x] == SAND or row[west] == SAND or row[east] == SAND or below[x] == SAND
            row[x] = shore + (SAND_VARIANT if desert else variant) if shore else 0
            if row[x] == SAND:
                expanded.append(y * width + x)
    # MAIN 0x274D8..0x275D5. Settlements are concealed at runtime.
    for x, y, tile in overlays:
        rows[y][x:x + 2] = tile[:2]
        rows[y + 1][x:x + 2] = tile[2:]
    if new_sand is not None:
        # Only ordinary land which changed from coast to dry may migrate an old wait.
        new_sand.extend(i for i in expanded if rows[i // width][i % width] == SAND)
    return water_map, rows


def shore_depth(land):
    """Visual distance to land, capped at eight cells and wrapping in longitude."""
    width, height = len(land[0]), len(land)
    scale = 32
    depths = [row.translate(bytes([255, 0]) + bytes(254)) for row in land]
    near = deque()
    for y, row in enumerate(land):
        north, south = land[max(0, y - 1)], land[min(height - 1, y + 1)]
        for x, solid in enumerate(row):
            if not solid and (row[x - 1] or row[(x + 1) % width] or north[x] or south[x]):
                near.append((x, y))
                depths[y][x] = scale
    while near:
        x, y = near.popleft()
        distance = depths[y][x] + scale
        if distance < 255:
            for nx, ny in (((x - 1) % width, y), ((x + 1) % width, y), (x, y - 1), (x, y + 1)):
                if 0 <= ny < height and depths[ny][nx] > distance:
                    depths[ny][nx] = distance
                    near.append((nx, ny))
    return indexed_png(depths, b''.join(bytes([i]) * 3 for i in range(256)))


def sailing_ships(raw, palette):
    # MAIN 0xB4CA..0xB529 selects owner, rig, view and animation phase.
    # 0x777E blits 32 rows, each with two 16-pixel mask/B/R/G groups.
    side = 2 * TILE
    frame_bytes = side * side // 2
    frames = 2 * 2 * 4 * 2
    if len(raw) != frames * frame_bytes:
        raise ValueError('Unsupported sailing ship sheet')
    rows = []
    for start in range(0, len(raw), frame_bytes // side):
        row = bytearray()
        for group in (start, start + 8):
            for x in range(TILE):
                bit = 0x80 >> (x % 8)
                byte = group + x // 8
                color = sum(1 << p for p in range(3) if raw[byte + 2 * (1 + p)] & bit)
                row.append(TRANSPARENT if raw[byte] & bit else color)
        rows.append(row)
    return indexed_png(rows, palette, masked=True)


def fleet_replacements(rules, raw, template, nations, first_design, types):
    width = rules['width']
    count = rules['count']
    if (width != 13 or count != 16 or len(raw) != (nations - 1) * count * width * 2
            or rules['bracket'] <= 0 or rules['people'] != 120 or len(rules['groups']) != 3
            or len(template) < CAPTAINS + rules['people'] * NAME_RECORD_SIZE):
        raise ValueError('Unsupported fleet replacement data')

    def pair(data, start):
        fields = (data[i:i + width] for i in (start, start + width))
        return tuple(field.partition(b'\0')[0] for field in fields)

    # Assign numeric pair IDs before translation. The original duplicate
    # check compares both fixed-width fields against all other people.
    names = []
    ids = {}
    for home in range(nations - 1):
        entries = [pair(raw, (home * count + i) * width * 2) for i in range(count)]
        labels = [[field.decode('cp932') for field in row] for row in entries]
        if any(not text.strip() for row in labels for text in row):
            raise ValueError('Empty NAME.TBL field')
        names.append(labels)
        for given, (first, _) in enumerate(entries):
            for family, (_, last) in enumerate(entries):
                ids[first, last] = (home * count + given) * count + family
    if len(ids) != (nations - 1) * count * count:
        raise ValueError('Ambiguous NAME.TBL pairs')
    initial = {}
    for index in range(rules['people']):
        key = pair(template, CAPTAINS + index * NAME_RECORD_SIZE)
        if key in ids:
            initial[str(index)] = ids[key]
    groups = []
    for group in rules['groups']:
        options = [[value - first_design for value in row] for row in group['designs']]
        if (len(options) != nations * 3 or group['divisor'] <= 0 or any(len(row) != 3 for row in options)
                or any(not 0 <= value < types for row in options for value in row)):
            raise ValueError('Invalid replacement ship design')
        groups.append(dict(divisor=group['divisor'], types=options))
    return dict(groups=groups, bracket=rules['bracket'], names=names, initial=initial)


def sailing_terrain(atlas, palettes, fog=None):
    # MAIN 0x1DAD6..0x1DB16 shares the street clock, uses night during
    # storms, and selects the next BRG palette at DS:A6E4 in fog.
    output = {f'sea-tiles-{phase}.png': indexed_png(atlas, rgb) for phase, rgb in palettes.items()}
    if fog is not None:
        fixed = len(palettes['day']) // 2
        if len(fog) != len(palettes['day']) or fog[:fixed] != palettes['day'][:fixed]:
            raise ValueError('Invalid fixed ship colors in the fog palette')
        output['sea-tiles-fog.png'] = indexed_png(atlas, fog)
    return output


def prepare(source, *, fog=None):
    main = load_rules(source)
    rules = main['world']
    national = rules['national_rules']
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    files = {item['name']: item for item in manifest['files']}
    if 'replacements' not in rules or 'NAME.TBL' not in files:
        raise ValueError('Reimport the local Japanese materials for monthly fleet replacements')

    def material(name):
        return verified_bytes(source / 'files' / name, files[name])

    archive = material('WORLDMAP.LZW')
    data = material('DATA1.LZW')
    new_sand = []
    rows, scenery = world_rows([extract_entry(archive, e['index']) for e in read_archive(archive)],
                               extract_entry(data, 18), extract_entry(data, 10), new_sand=new_sand)
    sheet = extract_entry(data, 11)
    # 0xB350 adds 16 before multiplying by two phases and 512 bytes per frame.
    ship_start = 16 * 2 * 512
    tiles = unpack_tiles(sheet[:ship_start], 4)
    if len(tiles) != 128 or max(map(max, scenery)) >= len(tiles):
        raise ValueError('Unsupported sailing terrain atlas')
    # The first half of DATA1 entry 11 contains 16x16 sailing terrain.
    atlas = raster([range(i, i + TILE) for i in range(0, len(tiles), TILE)], tiles)
    # Extract the blue water inks and their dark stipple from the source tiles.
    # Mountain shadows, architecture and forest outlines remain solid land.
    masks = []
    for index, pixels in enumerate(tiles):
        water_inks = {1, 5, 9, 12} if index < 52 or 65 < index < 89 else set()
        wet = bytearray(c in water_inks for c in pixels)
        for y in range(TILE):
            for x in range(TILE):
                p = y * TILE + x
                if pixels[p] == 0:
                    wet[p] = sum(pixels[((y + dy) % TILE) * TILE + (x + dx) % TILE] in water_inks
                                 for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1))) >= 2
        masks.append(bytes([1]) * len(pixels) if index == 0 else bytes(wet))
    mask_atlas = raster([range(i, i + TILE) for i in range(0, len(masks), TILE)], masks)
    sea_palette = bytes.fromhex('173545 335b75 a75737 985675 407450 71b5ae d7a56b f5e5c4 '
                                '858986 24586e 97683a d8b574 377286 326856 548755 f8eed6')
    template = extract_entry(data, 15)
    translation = load_text(source, manifest)
    strings = next(item['strings'] for item in translation['executables'] if item['file'] == 'MAIN.EXE')
    names = {s['offset']: s['text'] for s in strings}
    events = sea_events(template, material('MONSTER.DAT'), rules['sea_events'], main['records']['origin'],
                        names.get(rules['sea_events']['warning']), rows)
    yard = rules['shipyard'].copy()
    yard['materials'] = [names.get(main['records']['segment'] + addr) for addr in yard['materials']]
    if not all(yard['materials']):
        raise ValueError('Missing shipbuilding material name')
    goods, trade_regions = trade_tables(template, names, rules['goods_ends'], main['records'])
    ports = []
    for i in range(PORT_COUNT):
        offset = PORTS_OFFSET + i * PORT.size
        x, y, raw = PORT.unpack_from(template, offset)
        if x >= len(rows[0]) or y >= len(rows):
            raise ValueError('Port lies outside the world')
        name = names.get(PORT_NAME_BASE + i * PORT.size) or raw.split(b'\0')[0].decode('cp932')
        ports.append(dict(id=i, name=name, position=[x, y], flags=template[offset + PORT.size - 1]))
    if national['port_count'] != len(material('CHIP_NO.DAT')):
        raise ValueError('MAIN destination count differs from the street port table')
    for index in range(national['port_count']):
        port_id = street_id(index)
        ports[index]['street'] = port_id
        # MAIN 0xCB80 selects the current 37-byte market. Dock purchase at
        # 0x2C182 uses byte 0x10 for food/shot and byte 0x17 for materials.
        market = MARKETS_OFFSET + PORT_MARKET.size * index
        commerce, deposited, industry, shipyard_deposit, shares, indices, price, item, gate, region = PORT_MARKET.unpack_from(template, market)
        if not 0 < commerce <= 1000 or deposited or shipyard_deposit or sum(shares) > 100:
            raise ValueError('Unsupported initial investment record')
        ports[index].update(commercial_value=commerce, industry=industry, shares=list(shares),
                            supply_market=[indices[2], indices[9]])
        if (region >= len(trade_regions) or max(indices) > 100 or (item != 255 and item >= len(goods))
                or len(indices) != len(rules['goods_ends']) or template[market + 28] >= len(national['income_divisors'])):
            raise ValueError('Invalid port market')
        # MAIN 0x30133 uses group 13 +34, distinct from the trade region.
        district = template[market + 34]
        if district >= len(yard['plans']) or template[market + 35] != 255:
            raise ValueError('Unexpected initial shipyard record')
        ports[index].update(trade_region=region, market_indices=list(indices), shipyard=district)
        if item != 255:
            ports[index]['specialty'] = dict(id=item, price=price, commerce=10 * gate)
        if port_id not in STARTING_ACTORS:
            continue
        captain = CAPTAINS + NAME_RECORD_SIZE * STARTING_ACTORS[port_id]
        fleet = FLEETS + FLEET_SIZE * template[captain + 44]
        if template[fleet + 38] != index:
            raise ValueError('Starting fleet belongs to another port')
        x, y = struct.unpack_from('<HH', template, fleet)
        if not (0 <= x < len(rows[0]) - 1 and 0 <= y < len(rows) - 1) or any(
                any(row[x:x + 2]) for row in rows[y:y + 2]):
            raise ValueError('Starting fleet lies on an obstructed anchor')
        ports[index]['anchorage'] = [x, y]
        ports[index]['fraction'] = list(template[fleet + 24:fleet + 26])
    # MAIN 0x36910 commissions these type parameters. The last designs in
    # group 10 supply the ship names displayed by 0x24305 during observation.
    records = main['records']
    designs, types, towns = records['groups'][10:13]
    count, extra = divmod(towns['base'] - types['base'], types['stride'])
    first = types['base'] - count * designs['stride']
    if extra or types['stride'] != 12 or designs['stride'] != 22 or first < designs['base']:
        raise ValueError('Unsupported ship design layout')
    ship_types = []
    for i in range(count):
        spec = types['base'] - records['origin'] + types['stride'] * i
        address = first + designs['stride'] * i
        hull = address - records['origin']
        name = names.get(records['segment'] + address)
        if not name or template[hull + 15] != i:
            raise ValueError(f'Missing or mismatched ship design {i}')
        capacity = struct.unpack_from('<H', template, spec + 6)[0]
        # MAIN 0x36A30 allocates the remaining space to the hold on commission.
        hold = capacity - template[hull + 17] - struct.unpack_from('<H', template, hull + 18)[0]
        # MAIN 0x36996 initializes both hull fields to 9/10 of design hull.
        ship_types.append(dict(type_name=name, industry=10 * template[spec], design_hull=template[spec + 1],
                               storm_resistant=bool(template[hull + 16] & 0x40), ammo_roll=template[spec + 8] // 5,
                               commissioned_hull=9 * template[spec + 1] // 10, turning=template[spec + 2], drive=template[spec + 3],
                               minimum_crew=template[spec + 5], capacity=capacity, hold=hold,
                               crew_capacity=struct.unpack_from('<H', template, hull + 18)[0],
                               rig=template[spec + 9], sail_only=bool(template[hull + 16] & 16)))
    climate = material('WINDCUR.DAT')
    cell_size = SIDE * 2 * 3  # MAIN 0x27706
    region_count = (len(rows[0]) // cell_size) * (len(rows) // cell_size)
    if len(climate) != region_count * 3:
        raise ValueError('Unexpected seasonal wind and current layout')
    menu = next(bank['translations'] for bank in translation['banks'] if bank['file'] == 'MENU.DAT')
    graph = route_graph(extract_entry(data, 4), extract_entry(data, 5), len(rows[0]), len(rows))
    nations = [dict(target=target, relations=list(relations), flags=list(flags), capital=capital,
                    dispatch_port=port, policy=policy)
               for target, policy, port, capital, relations, flags in NATION.iter_unpack(template[NATIONS_OFFSET:STANDINGS_OFFSET])]
    if (len(nations) != len(national['selectors'])
            or any(len(row['relations']) != len(nations) or row['policy'] >= len(national['dispatch_orders'])
                   for row in nations)):
        raise ValueError('Unsupported country relation table')
    # The cash word pair at DS:12F6 immediately follows the protagonist records.
    standings = [list(row[3]) for row in STANDING.iter_unpack(template[STANDINGS_OFFSET:0x12f6 - 0xcec])]
    if len(standings) != 6 or any(len(row) != len(nations) for row in standings):
        raise ValueError('Unsupported protagonist standing table')
    first_design = (first - designs['base']) // designs['stride']
    replacements = fleet_replacements(rules['replacements'], material('NAME.TBL'), template, len(nations), first_design, count)
    chart = dict(schema='native-world-v1', new_sand=new_sand, replacements=replacements, size=[len(rows[0]), len(rows)],
                 national_rules=national, shipyard=yard, wind_factor=rules['wind_factor'], sea_events=events,
                 route_nodes=[dict(position=row[:2], links=[[n, cost] for n, cost in zip(row[2:6], row[6:]) if n != 0xffff]) for row in graph],
                 fleets=opening_fleets(template, graph, names, len(rows[0])),
                 nations=nations, initial_standings=standings, goods=goods, trade_regions=trade_regions,
                 trade_labels=[menu['6'][i] for i in (0, 1, 3, 2)],
                 captain_nations=[template[CAPTAINS + NAME_RECORD_SIZE * i + 49] & 15 for i in range(6)],
                 captain_charm=[template[CAPTAINS + NAME_RECORD_SIZE * i + 0x22] for i in range(len(STARTING_ACTORS))],
                 ports=ports, label=menu['26'][7], ship_types=ship_types, climate_cell=cell_size,
                 captain_navigation=[list(template[CAPTAINS + NAME_RECORD_SIZE * i + j] for j in (0x1d, 0x24, 0x1c))
                                     for i in range(rules['replacements']['people'])], rations=list(template[0x2e61 - 0xcec:0x2e63 - 0xcec]),
                 initial_morale=template[0x531c - 0xcec + 0x1c])
    # The chart and the simulation share geometry, independent of display colors.
    daylight = verified_bytes(source / 'reference/lisbon-day.rgb', manifest['lisbon_day_palette'])
    palettes = street_palettes((source / PALETTE_REFERENCE).read_bytes(), daylight)
    return {**sailing_terrain(atlas, palettes, fog),
            'coast.png': indexed_png(rows, bytes.fromhex('204c69 bcac77')),
            'sailing-ships.png': sailing_ships(sheet[ship_start:], daylight),
            'sea-tiles.png': indexed_png(atlas, sea_palette), 'sea-tiles.bin': b''.join(scenery),
            'sea-water-mask.png': indexed_png(mask_atlas, bytes.fromhex('000000 ffffff')),
            'sea-shore-depth.png': shore_depth(rows),
            'terrain.bin': b''.join(rows), 'climate.bin': climate,
            'world.json': (json.dumps(chart, ensure_ascii=False) + '\n').encode()}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--output', type=Path, default=ROOT / 'assets/generated/world')
    args = parser.parse_args()
    write_output(args.output, prepare(args.source))
    print(f'World coast and port positions verified in {args.output}')
