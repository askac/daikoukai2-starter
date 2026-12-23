"""Extract MAIN's dispatch references and world tables without running it."""

import argparse
import hashlib
import json
from pathlib import Path
import struct

from import_materials import ROOT, load_text, verified_bytes
from scenario_effects import EFFECTS
from scenario_presentation import COMMANDS


SNAPSHOT = 'reference/main-rules.json'
SCHEMA = 'native-main-rules-v1'
WORD = struct.Struct('<H')
FAR = struct.Struct('<HH')
MZ = struct.Struct('<2s13H')
# File offsets in the localized PC-98 MAIN. Only the segment operands at
# relocation sites are relative to the image following the DOS header.
SWITCH = 0x374ac
ERROR = 0x37531
INTERPRETER = 0x3779e
GATES = {0x378d4: 'common_lookup', 0x37843: 'common_run', 0x37978: 'common_lookup_run',
         0x37a15: 'route_lookup', 0x37999: 'route_run', 0x37acb: 'route_lookup_run',
         INTERPRETER: 'interpreter'}
FILTERS = {0x1c16a: 'neutral', 0x1c184: 'home', 0x1c1aa: 'range', 0x1c1bf: 'player', 0x1c1f8: 'target'}


def operand(data, site, prefix, *, byte=False):
    if not data.startswith(prefix, site):
        raise ValueError(f'Unexpected MAIN instruction at {site:#x}')
    start = site + len(prefix)
    return data[start] if byte else WORD.unpack_from(data, start)[0]


def image_layout(data):
    magic, last, pages, count, paragraphs, _, _, _, _, _, ip, cs, start, overlay = MZ.unpack_from(data)
    header = paragraphs * 16
    end = start + count * FAR.size
    if (magic != b'MZ' or overlay or last >= 512 or (pages - 1) * 512 + (last or 512) != len(data)
            or not MZ.size <= start < end <= header < len(data)):
        raise ValueError('Invalid MAIN executable header')
    relocations = {header + seg * 16 + off for off, seg in FAR.iter_unpack(data[start:end])}
    # The startup routine loads the initialized data segment into DI.
    setup = header + cs * 16 + ip + 13
    if len(relocations) != count or max(relocations) + WORD.size > len(data) or setup + 1 not in relocations:
        raise ValueError('Invalid MAIN relocation table')
    ds = header + operand(data, setup, b'\xbf') * 16
    if not header < INTERPRETER < ds < len(data):
        raise ValueError('Invalid MAIN data segment')
    return header, relocations, ds


def jump_table(data, site, count):
    # JMP CS:[BX+disp16], followed immediately by the CS-relative words.
    start = site + 5
    base = start - operand(data, site, b'\x2e\xff\xa7')
    return [base + value for value in struct.unpack_from(f'<{count}H', data, start)]


def near_target(data, site):
    if not data.startswith(b'\x0e\xe8', site - 1):
        raise ValueError(f'Unexpected MAIN near call at {site:#x}')
    return site + 3 + struct.unpack_from('<h', data, site + 1)[0]


def far_target(data, start, header, relocations):
    if start + WORD.size not in relocations:
        raise ValueError(f'Missing MAIN pointer relocation at {start:#x}')
    off, seg = FAR.unpack_from(data, start)
    return header + seg * 16 + off


def direct_calls(data, header, relocations, ds):
    # Relocated far calls and PUSH CS followed by CALL rel16. The scan
    # includes data, so callers must filter for verified destinations.
    for site in range(header, ds - FAR.size):
        if data[site] == 0xe8 and data[site - 1] == 0x0e:
            yield site, near_target(data, site)
        elif data[site] == 0x9a and site + 3 in relocations:
            yield site, far_target(data, site + 1, header, relocations)


def scenario_tables(data, header, relocations, ds):
    # The interpreter splits the command byte at bit 6. The last family
    # goes through the fixed command switch, the first three call directly.
    families = [near_target(data, site) for site in (0x377d4, 0x377dc, 0x377e2)]
    if operand(data, 0x377be, b'\xb1', byte=True) != 6 or near_target(data, 0x377eb) != 0x3748d:
        raise ValueError('Unexpected MAIN interpreter layout')
    slots = jump_table(data, SWITCH, 0x100 - 0xc0)
    first = min(slots)
    calls = [[site, target] for site, target in direct_calls(data, header, relocations, ds)
             if target in GATES or first <= site < INTERPRETER]
    # AL holds a sea trigger or the current port. DL is the second key.
    # Read the immediates at the actual callers, including both battle banks.
    triggers = {}
    for site, target in calls:
        if site >= first or 'lookup' not in GATES[target]:
            continue
        if data[site - 2] == 0xb0:
            key = [data[site - 1], 'admiral']
        elif data[site - 6] == 0xb0 and data[site - 4:site - 2] == b'\x8a\x16':
            key = [data[site - 5], 'days']
        elif data[site - 5] == 0xa0 and data[site - 2] == 0xb2:
            key = ['port', data[site - 1]]
        elif data[site - 5:site - 2] == b'\x8b\xd7\xa0':
            key = ['port', 'room']
        else:
            raise ValueError(f'Unrecognized MAIN scenario key at {site:#x}')
        triggers[str(site)] = key
    return dict(families=families, slots=slots, calls=calls, triggers=triggers)


def record_tables(data, ds):
    # D0/DC call the same record resolver. Decode its fixed forms only.
    # Singletons have no multiply. Their extent ends at the next table.
    count = operand(data, 0x362cb, b'\x3d') + 1
    if count != 20 or near_target(data, 0x37638) != 0x362b7:
        raise ValueError('Unexpected MAIN record switch')
    groups = []
    for group, site in enumerate(jump_table(data, 0x362d3, count)):
        start = site
        kind = 'indexed'
        if group == 7:
            # Indices below the branch limit use the active fleet header.
            kind = 'ship'
            slots = operand(data, site, b'\x80\x7e\xff', byte=True)
            stride = operand(data, site + 6, b'\xb0', byte=True)
            header = operand(data, site + 17, b'\x83\xc6', byte=True)
            start += 6 + operand(data, site + 4, b'\x73', byte=True)
            if operand(data, start, b'\xb0', byte=True) != stride:
                raise ValueError('Inconsistent MAIN ship strides')
        if group in (2, 6):
            kind = 'single'
            base = operand(data, start, b'\xbe')
            stride = 0
        elif group == 18:
            # COLONY.DAT is read a record at a time into one shared buffer.
            kind = 'buffer'
            stride = operand(data, start + 3, b'\xb0', byte=True)
            base = operand(data, start + 0x38, b'\xbe')
            if (operand(data, start + 0x20, b'\xb8') != stride
                    or operand(data, start + 0x24, b'\xb8') != base):
                raise ValueError('Inconsistent MAIN colony buffer')
        elif group == 19:
            stride = WORD.size
            base = operand(data, start, b'\x8a\x46\xff\x2a\xe4\x8b\xf0\xd1\xe6\x81\xc6')
        elif data[start] == 0xb1:
            stride = 1 << data[start + 1]
            base = operand(data, start + 2, b'\x8a\x46\xff\x2a\xe4\x8b\xf0\xd3\xe6\x81\xc6')
        else:
            stride = operand(data, start, b'\xb0', byte=True)
            base = operand(data, start + 2, b'\xf6\x66\xff\x8b\xf0\x81\xc6')
        groups.append(dict(site=site, kind=kind, base=base, stride=stride))
    for group in (2, 6):
        base = groups[group]['base']
        groups[group]['stride'] = min(row['base'] for row in groups if row['base'] > base) - base

    # The executable stores offsets into the translated string catalog.
    # Preserve pointer order even when strings are no longer contiguous.
    def references(offset, size):
        return [ds + value for value in struct.unpack_from(f'<{size}H', data, ds + offset)]

    if operand(data, 0x1a8d9, b'\x89\x87') != groups[19]['base']:
        raise ValueError('MAIN commodity pointer destination disagrees with group 19')
    goods = references(operand(data, 0x1a8d5, b'\x8b\x87'), operand(data, 0x1a8de, b'\x83\xfe', byte=True))
    countries = references(operand(data, 0x3164f, b'\xb8'), operand(data, 0x316c4, b'\x80\x7f\x02', byte=True))
    jobs = [ds + operand(data, site, b'\xc7\x46' + bytes([0xec + i * WORD.size]))
            for i, site in enumerate(range(0x3139d, 0x313b6, 5))]
    return dict(groups=groups, origin=operand(data, 0x1a6ea, b'\xb8'), end=operand(data, 0x1a6e3, b'\xb8'), segment=ds,
                ship_slots=slots, fleet_header=header, goods=goods, countries=countries, guild_jobs=jobs,
                income=ds + operand(data, 0x314da, b'\xb8'), relations=ds + operand(data, 0x3153a, b'\x8d\x1e'))


def duel_animation(data):
    """Read the six move rows initialized as local byte constants at MAIN 0x16091."""
    frames = operand(data, 0x16182, b'\xb0', byte=True)
    attacks = operand(data, 0x16152, b'\x80\x46\xfe', byte=True)
    stride = operand(data, 0x15748, b'\xb8')
    base = operand(data, 0x1618b, b'\x8a\x43', byte=True)
    if (frames != operand(data, 0x1619a, b'\xb0', byte=True)
            or attacks != operand(data, 0x1615b, b'\x80\x46\xff', byte=True)
            or stride != operand(data, 0x1578b, b'\xb8')
            or base != operand(data, 0x161a3, b'\x8a\x43', byte=True)
            or 256 - base != operand(data, 0x16094, b'\x83\xec', byte=True)):
        raise ValueError('Inconsistent MAIN duel animation layout')
    # The compiler groups equal bytes into runs of stores. Accept only
    # this constant initializer, with exactly one store per table cell.
    cells = {}
    at = 0x1609a
    while at < 0x1611d:
        if data.startswith(b'\xc6\x46', at):
            value = data[at + 3]
            destinations = [data[at + 2]]
            at += 4
        else:
            value = 0 if data.startswith(b'\x2a\xc0', at) else operand(data, at, b'\xb0', byte=True)
            at += 2
            destinations = []
            while data.startswith(b'\x88\x46', at):
                destinations.append(data[at + 2])
                at += 3
        if not destinations:
            raise ValueError('Missing MAIN duel frame stores')
        for dest in destinations:
            if dest in cells:
                raise ValueError('Duplicate MAIN duel frame')
            cells[dest] = value
    if at != 0x1611d or set(cells) != set(range(base, base + 2 * attacks * frames)):
        raise ValueError('Incomplete MAIN duel frame table')
    # Low nibble selects a pose. Horizontal offsets use eight-pixel columns
    # and the second fighter applies the opposite sign (0x161AD).
    steps = [[value & 15, ((value >> 4) - 1) * 8] for _, value in sorted(cells.items())]
    actions = [steps[i:i + frames] for i in range(0, len(steps), frames)]
    lift = operand(data, 0x161da, b'\xc7\x06\xee\x9d')
    if lift != operand(data, 0x161e7, b'\xc7\x06\xf2\x9d') or lift < 0x8000:
        raise ValueError('Unexpected MAIN duel recoil')
    columns = operand(data, 0x159a1, b'\xb8')
    height = operand(data, 0x159ac, b'\xb9')
    # The two entry positions are one half-canvas from the even balance.
    step = operand(data, 0x15479, b'\xb9')
    if not step or step != operand(data, 0x15484, b'\xb1', byte=True):
        raise ValueError('Unexpected MAIN duel balance step')
    center = operand(data, 0x1546e, b'\xb8') // 2 // step
    if (operand(data, 0x15c0f, b'\xbf') != center + columns // 2
            or operand(data, 0x15c12, b'\xbe') != ((center - columns // 2) & 0xffff)
            or near_target(data, 0x15c4e) != 0x15a85):
        raise ValueError('Unexpected MAIN duel entry')
    # The final wait uses SI, the half-turn count at loop exhaustion.
    pose_ticks = operand(data, 0x16014, b'\xb8')
    if (any(operand(data, site, b'\xb8') != pose_ticks
            for site in (0x15c72, 0x15ca1, 0x15cbc, 0x15ccd, 0x15cdc, 0x1690a, 0x1691b))
            or operand(data, 0x168e6, b'\x83\xfe', byte=True) != operand(data, 0x168eb, b'\x83\xfe', byte=True)
            or operand(data, 0x1692a, b'\x8b\xc6\x9a') != operand(data, 0x16222, b'\x9a')):
        raise ValueError('Unexpected MAIN duel timing')
    return dict(size=[columns * 8, height],
                variants=stride - 1, idle_count=operand(data, 0x159c3, b'\x83\x7e\xfc', byte=True),
                actions=actions, impact=operand(data, 0x161cb, b'\x83\xfe', byte=True), lift=lift - 0x10000,
                move_ticks=operand(data, 0x1621f, b'\xb8'), pose_ticks=pose_ticks,
                fall_frames=operand(data, 0x15e32, b'\x83\xfe', byte=True),
                win_frames=operand(data, 0x15ebd, b'\x83\x7e\xfe', byte=True))


def shipyard_tables(data, ds):
    # 0x20206 counts eligible secondhand designs. 0x3013C scans the
    # same regional rows at a separate address for construction.
    used = ds + operand(data, 0x20206, b'\x80\xb8')
    pool = ds + operand(data, 0x2028e, b'\x8a\x87')
    plans = ds + operand(data, 0x3013c, b'\x81\xc6')
    captions = ds + operand(data, 0x301ac, b'\xff\xb7')
    width = operand(data, 0x30177, b'\x83\xff', byte=True)
    if (not width or width != operand(data, 0x20230, b'\x83\xfe', byte=True)
            or used != ds + operand(data, 0x2025d, b'\x8a\x87')
            or not used < pool or (pool - used) % width or data[used:pool] != data[plans:captions]):
        raise ValueError('Mismatched MAIN shipyard tables')
    rows = []
    for start in range(plans, captions, width):
        row = data[start:start + width].rstrip(b'\xff')
        rows.append(list(row))
    materials = ds + operand(data, 0x186d0, b'\x8d\x87')
    count = operand(data, 0x3007e, b'\xbf')
    ceiling = operand(data, 0x20275, b'\xba')
    step = operand(data, 0x2027d, b'\xb9')
    if not step or data[pool + ceiling // step + 1] != 0xff:
        raise ValueError('MAIN shipyard commerce range does not end at the pool boundary')
    return dict(plans=rows, materials=list(struct.unpack_from(f'<{count}H', data, materials)),
                used_pool=list(data[pool:pool + ceiling // step + 1]), commerce_step=step,
                ports=operand(data, 0x20161, b'\x83\xfe', byte=True),
                slots=operand(data, 0x201f0, b'\x83\xfe', byte=True),
                local_draws=operand(data, 0x20240, b'\x83\xff', byte=True),
                pool_draws=operand(data, 0x2026b, b'\x83\xff', byte=True))


def sea_event_layout(data, relocations, ds):
    # MAIN 353D6 counts positions. A separate table of far pointers at
    # 3529B determines the number of handlers that the kind byte may select.
    start = ds + operand(data, 0x3529b, b'\x8b\x87')
    handlers = 0
    while start + handlers * FAR.size + WORD.size in relocations:
        handlers += 1
    if not handlers or near_target(data, 0x3542d) != 0x35284:
        raise ValueError('Unexpected MAIN sea event dispatch')
    return dict(slots=operand(data, 0x353d6, b'\x80\x7e\xff', byte=True), handlers=handlers,
                positions=operand(data, 0x353ee, b'\x39\x87'), kinds=operand(data, 0x35426, b'\x8a\x84'),
                cursor=operand(data, 0x35443, b'\xa0'), stride=operand(data, 0x35448, b'\xb9'),
                warning=ds + operand(data, 0x35301, b'\x8d\x1e'))


def replacement_tables(data, ds, nations):
    # MAIN 0x1C643, 0x1C737 and 0x1C82C select a design by country,
    # income bracket and a random nibble in a packed word.
    levels = operand(data, 0x1c676, b'\x83\xfe', byte=True)
    choices = operand(data, 0x1c6c3, b'\xb8')
    if (nations != operand(data, 0x1c729, b'\x83\x7e\xf2', byte=True)
            or levels != 3 or choices != 3):
        raise ValueError('Unsupported fleet replacement dimensions')
    groups = []
    for table, budget in ((0x1c6df, 0x1c65e), (0x1c7d3, 0x1c752), (0x1c8bc, 0x1c847)):
        start = ds + operand(data, table, b'\x8b\x87')
        base = operand(data, table + 8, b'\x04', byte=True)
        divisor = operand(data, budget, b'\xb9')
        words = struct.unpack_from(f'<{nations * levels}H', data, start)
        if not divisor or any(word >> (choices * 4) for word in words):
            raise ValueError('Invalid fleet replacement table')
        options = [[base + ((word >> (index * 4)) & 15) for index in range(choices)] for word in words]
        groups.append(dict(divisor=divisor, designs=options))
    # MAIN 0x1C90B draws the two parts independently from NAME.TBL.
    size = operand(data, 0x1c95b, b'\xb8')
    count = operand(data, 0x1c932, b'\xb8')
    if (size != 13 or operand(data, 0x1c943, b'\xb9') != size * 2 or count != 16
            or operand(data, 0x1cc96, b'\xb8') != nations - 1):
        raise ValueError('Unsupported NAME.TBL layout')
    return dict(groups=groups, bracket=operand(data, 0x1c66e, b'\xb9'),
                width=size, count=count, people=operand(data, 0x1c9b6, b'\x83\x7e\xfc', byte=True))


def world_tables(data, header, relocations, ds):
    # MAIN 1C320 calls target, policy and port selection in this order.
    if [near_target(data, site) for site in (0x1c321, 0x1c325, 0x1c329)] != [0x1bf7d, 0x1c0e6, 0x1c23f]:
        raise ValueError('Unexpected MAIN monthly call order')
    divisors = ds + operand(data, 0x1bedc, b'\x8a\x8c')
    pointers = ds + operand(data, 0x1c273, b'\x8b\x87')
    orders = ds + operand(data, 0x38045, b'\x8b\x87')
    count = operand(data, 0x1c2ce, b'\x3d') + 1
    if (operand(data, 0x1c15b, b'\xb0', byte=True) != count
            or operand(data, 0x1c15f, b'\xb0', byte=True) != count + 1):
        raise ValueError('Unexpected MAIN pirate policies')
    selectors = []
    for index, branch in enumerate(jump_table(data, 0x1c2d6, count)):
        target = far_target(data, pointers + index * FAR.size, header, relocations)
        if target not in FILTERS:
            raise ValueError(f'Unknown MAIN port filter at {target:#x}')
        fallback = -1 if branch == 0x1c2f9 else operand(data, branch, b'\xc6\x46\xfe', byte=True)
        selectors.append(dict(filter=FILTERS[target], fallback=fallback))
    national = dict(income_divisors=list(data[divisors:pointers]),
                    regional_industry=operand(data, 0x1bec4, b'\x81\x3f'),
                    dispatch_orders=list(struct.unpack_from(f'<{count + 2}H', data, orders)),
                    selectors=selectors, port_count=operand(data, 0x1c292, b'\x83\xfe', byte=True),
                    port_range=[operand(data, site, b'\x83\xfa', byte=True) for site in (0x1c1aa, 0x1c1af)],
                    port_roll=operand(data, 0x1c2ac, b'\xb8'), passive_count=operand(data, 0x1c0d4, b'\xb8'),
                    weaker_roll=operand(data, 0x1c123, b'\xb8'), other_roll=operand(data, 0x1c128, b'\xb8'))
    # Eight headings by eight rigs. DATA1 has ten market index bytes.
    wind = ds + operand(data, 0xc3ff, b'\x05')
    goods = ds + operand(data, 0x298bf, b'\x8a\x87')
    return dict(national_rules=national, shipyard=shipyard_tables(data, ds), goods_ends=list(data[goods:goods + 10]),
                replacements=replacement_tables(data, ds, len(selectors)),
                sea_events=sea_event_layout(data, relocations, ds),
                wind_factor=[list(data[i:i + 8]) for i in range(wind, wind + 8 * 8, 8)])


def validate(rules):
    scenario = rules['scenario']
    slots = scenario['slots']
    if len(scenario['families']) != 3 or len(slots) != 0x100 - 0xc0:
        raise ValueError('Invalid MAIN dispatch dimensions')
    for opcode, address in enumerate(slots, 0xc0):
        if not ERROR <= address < INTERPRETER or (opcode in COMMANDS or opcode in EFFECTS) != (address != ERROR):
            raise ValueError(f'Importer and MAIN switch differ at {opcode:#x}')
    calls = scenario['calls']
    destinations = [target for _, target in calls if target in GATES]
    # The independent listing has 17 external and 6 internal gate calls,
    # plus 78 direct calls inside the fixed command arms.
    if (set(destinations) != GATES.keys() or len(destinations) != 23
            or sum(ERROR <= site < INTERPRETER for site, _ in calls) != 78
            or len({site for site, _ in calls}) != len(calls) or calls != sorted(calls)
            or any(target not in GATES and not ERROR <= site < INTERPRETER for site, target in calls)):
        raise ValueError('Incomplete MAIN scenario references')
    lookups = {str(site) for site, target in calls if site < ERROR and 'lookup' in GATES[target]}
    if len(lookups) != 11 or scenario['triggers'].keys() != lookups:
        raise ValueError('Incomplete MAIN scenario keys')
    records = rules['records']
    groups = records['groups']
    if (len(groups) != 20 or len({row['base'] for row in groups}) != len(groups)
            or any(row['stride'] <= 0 or row['base'] < records['origin'] for row in groups)
            or records['fleet_header'] + records['ship_slots'] * groups[7]['stride'] != groups[8]['stride']):
        raise ValueError('Invalid MAIN record dimensions')
    template = sorted(groups[:18], key=lambda row: row['base'])
    for row, end in zip(template, [r['base'] for r in template[1:]] + [records['end']]):
        if end <= row['base'] or (end - row['base']) % row['stride']:
            raise ValueError(f"Invalid MAIN record boundary at {row['base']:#x}")
    duel = rules['duel']
    if (len(duel['actions']) != 6 or duel['idle_count'] != 6 or duel['variants'] != 4
            or any(len(row) != 6 for row in duel['actions']) or not 0 <= duel['impact'] < 6
            or min(*duel['size'], duel['move_ticks'], duel['pose_ticks'], duel['fall_frames'], duel['win_frames']) <= 0):
        raise ValueError('Invalid MAIN duel animation')
    world = rules['world']
    events = world['sea_events']
    if (not 0 < events['slots'] <= 255 or not 0 < events['handlers'] <= 256
            or not records['origin'] <= events['positions'] < events['cursor'] < groups[0]['base']
            or events['kinds'] - events['positions'] != events['slots'] * 2 * WORD.size
            or events['cursor'] - events['kinds'] != events['slots'] or events['stride'] != 2 * WORD.size + 1):
        raise ValueError('Invalid MAIN sea event layout')
    yard = world['shipyard']
    types = (groups[12]['base'] - groups[11]['base']) // groups[11]['stride']
    if (yard['ports'] * groups[15]['stride'] != groups[16]['base'] - groups[15]['base']
            or not 0 < yard['slots'] < groups[15]['stride'] or min(yard['local_draws'], yard['pool_draws']) <= 0
            or yard['slots'] != yard['local_draws'] + yard['pool_draws'] or yard['commerce_step'] <= 0
            or len(yard['materials']) != 6 or len(set(yard['materials'])) != len(yard['materials'])
            or not yard['plans'] or any(not row or min(row) < 0 or max(row) >= types
                                       for row in yard['plans'] + [yard['used_pool']])):
        raise ValueError('Invalid MAIN shipyard layout')
    ends = world['goods_ends']
    wind = world['wind_factor']
    if (len(ends) != 10 or ends != sorted(set(ends)) or ends[0] <= 0
            or ends[-1] != len(records['goods']) or len(wind) != 8
            or any(len(row) != 8 or min(row) <= 0 for row in wind)):
        raise ValueError('Invalid MAIN trade or sailing tables')
    national = world['national_rules']
    selectors = national['selectors']
    low, high = national['port_range']
    if (len(national['income_divisors']) != 8 or min(national['income_divisors']) <= 0
            or len(selectors) != 7 or len(records['countries']) != len(selectors)
            or len(national['dispatch_orders']) != len(selectors) + 2
            or not 0 <= low <= high < national['port_count'] or national['passive_count'] != 3
            or any(national[name] <= 0 for name in ('regional_industry', 'weaker_roll', 'other_roll', 'port_roll'))):
        raise ValueError('Invalid MAIN national rules')
    # Only the inclusive, owner-independent range guarantees a candidate.
    for index in range(len(selectors)):
        seen = set()
        while index != -1:
            if index in seen or not 0 <= index < len(selectors):
                raise ValueError('Invalid MAIN selector fallback')
            seen.add(index)
            row = selectors[index]
            if row['filter'] not in FILTERS.values() or (row['filter'] == 'range') != (row['fallback'] == -1):
                raise ValueError('Invalid MAIN port filter')
            index = row['fallback']


def extract(data):
    try:
        layout = image_layout(data)
        rules = dict(scenario=scenario_tables(data, *layout), records=record_tables(data, layout[2]),
                     world=world_tables(data, *layout), duel=duel_animation(data))
        validate(rules)
        return rules
    except (IndexError, struct.error) as error:
        raise ValueError('Truncated MAIN table') from error


def main_record(source):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    data = load_text(source, manifest)
    return next(row for row in data['executables'] if row['file'] == 'MAIN.EXE')


def digest(rules):
    return hashlib.sha256(json.dumps(rules, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def load_rules(source, original=None):
    record = main_record(source)
    if original is not None:
        return extract(verified_bytes(original, record))
    path = source / SNAPSHOT
    if not path.is_file():
        raise ValueError('Prepare the local snapshot with tools/import_main_rules.py --main <MAIN.EXE>')
    snapshot = json.loads(path.read_text(encoding='utf-8'))
    if (not isinstance(snapshot, dict) or snapshot.get('schema') != SCHEMA
            or snapshot.get('source_sha256') != record['sha256']
            or snapshot.get('rules_sha256') != digest(snapshot.get('rules'))):
        raise ValueError('Invalid or mismatched MAIN snapshot')
    try:
        validate(snapshot['rules'])
    except (TypeError, KeyError, IndexError) as error:
        raise ValueError('Malformed MAIN snapshot') from error
    return snapshot['rules']


def prepare(source, original):
    record = main_record(source)
    rules = extract(verified_bytes(original, record))
    snapshot = dict(schema=SCHEMA, source_sha256=record['sha256'], rules_sha256=digest(rules), rules=rules)
    path = source / SNAPSHOT
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open('x', encoding='utf-8', newline='\n') as stream:
            json.dump(snapshot, stream, indent=2)
            stream.write('\n')
    if load_rules(source) != rules:
        raise ValueError(f'Refusing to replace different rules at {path}')
    return path


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--main', type=Path, required=True)
    args = parser.parse_args()
    print(f'Verified MAIN rules in {prepare(args.source, args.main)}')
