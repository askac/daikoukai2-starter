"""Prepare the native initial records addressed by SNDT D0 and DC."""

import json
from struct import pack

from import_combat import ITEM
from import_opening import FIRST_NAME_RECORD, NAME_RECORD_SIZE, STANDING
from import_port import PORT
from fleet_routes import FLEET_SIZE, HEADER, SHIP, SLOTS
from import_world import GOODS_COUNT, NATION, PORT_MARKET, TRADE_REGION
from resource_codecs.archives import extract_entry

# Native consumers of MAIN 0x362B7..0x36462 share these record formats.
STRIDES = {0: NATION.size, 1: STANDING.size, 3: NAME_RECORD_SIZE, 7: SHIP.size, 8: FLEET_SIZE,
           12: PORT.size, 13: PORT_MARKET.size, 14: TRADE_REGION.size, 17: ITEM.size}


def make_table(base, stride, data):
    if not data or len(data) % stride:
        raise ValueError(f'Invalid SNDT record boundaries at {base:#x}')
    return dict(base=base, stride=stride, rows=[data[i:i + stride].hex() for i in range(0, len(data), stride)])


def prepare_records(archive, colonies, translation, records):
    template = extract_entry(archive, 15)
    groups = {}
    layout = records['groups']
    origin, segment = records['origin'], records['segment']
    if (any(layout[i]['stride'] != stride for i, stride in STRIDES.items())
            or records['fleet_header'] != HEADER or records['ship_slots'] != SLOTS
            or segment + layout[3]['base'] != FIRST_NAME_RECORD):
        raise ValueError('MAIN record layout differs from the native formats')
    # The ship table follows group 9 in DATA1, despite its lower group ID.
    tables = sorted(enumerate(layout[:18]), key=lambda pair: pair[1]['base'])
    ends = [row['base'] for _, row in tables[1:]] + [records['end']]
    for (group, row), end in zip(tables, ends):
        base = row['base']
        if end - origin > len(template):
            raise ValueError('Truncated SNDT initial state')
        groups[group] = make_table(base, row['stride'], template[base - origin:end - origin])
    groups[18] = make_table(layout[18]['base'], layout[18]['stride'], colonies)
    # MAIN 0x1A8D1 copies the commodity-name offsets to group 19. The
    # material snapshot preserves each original field offset after translation.
    strings = next(item['strings'] for item in translation['executables'] if item['file'] == 'MAIN.EXE')
    translated = {row['offset']: row['text'] for row in strings}
    offsets = records['goods']
    if len(offsets) != GOODS_COUNT or any(offset not in translated for offset in offsets):
        raise ValueError('Missing commodity name references')
    groups[19] = make_table(layout[19]['base'], layout[19]['stride'], b''.join(pack('<H', offset - segment) for offset in offsets))
    names = {str(offset - segment): translated[offset] for offset in offsets}
    colony = next(row for row in translation['fixed_files'] if row['file'] == 'COLONY.DAT')
    colony_names = {row['offset']: row['text'] for row in colony['strings']}
    for group, fields in ((3, (0, 13)), (5, (0,)), (12, (4,)), (17, (0,)), (18, (0,))):
        table = groups[group]
        for i, row in enumerate(table['rows']):
            for field in fields:
                index = i * table['stride'] + field
                name = (colony_names.get(index) if group == 18 else translated.get(segment + table['base'] + index))
                if name is None:
                    raw = bytes.fromhex(row)[field:].split(b'\0')[0]
                    name = raw.decode('cp932') if raw else ''
                names[f'{group}/{i}/{field}'] = name
    guild_jobs = [translated[o] for o in records['guild_jobs']]
    countries = [translated[o] for o in records['countries']]
    guild_info = dict(countries=countries, income=translated[records['income']], relations=translated[records['relations']])
    return json.dumps(dict(guild_info=guild_info, guild_jobs=guild_jobs, schema='native-scenario-records-v1', groups=groups, names=names,
                           fleet_header=HEADER, ship_slots=SLOTS), ensure_ascii=False, separators=(',', ':')).encode()
