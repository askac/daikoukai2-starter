"""Cross-check reviewed native commands against the localized MAIN and MENU.DAT."""

import argparse
from collections import Counter, defaultdict
import csv
import io
import json
from pathlib import Path
import re
import struct

from import_main_rules import (FAR, WORD, direct_calls, far_target, image_layout,
                               jump_table, main_record, near_target, operand, record_tables, sea_event_layout)
from import_materials import ROOT, verified_bytes, write_output
from import_port import FACILITY_SLOTS
from import_scenarios import record_data


# File offsets, not IDA addresses. MAIN 37BFC forwards a 256-byte request to
# 37B52. The list headings use the larger buffer and call the reader directly.
READ_MENU = 0x37b52
LOAD_MENU = 0x37bfc
FORWARD_MENU = 0x37c08
# Record -> (instruction loading the visible count, indexed DS pointer load).
# The count is in BL for services and AL for tactical menus. The tavern
# hostess menu builds a subset of four original indices before dispatch.
POINTERS = {
    0: (0x2d94f, 0x2d965), 1: (0x31765, 0x3177b), 3: (0x2d228, 0x2d23d),
    4: (0x2d3d9, 0x2d3ef), 5: (0x2e4a3, 0x2e4b9), 6: (0x29981, 0x29997),
    7: (0x311ab, 0x311c1), 8: (0x2cb77, 0x2cb8d), 9: (0x2d02f, 0x2d045),
    12: (0x2ae5b, 0x2ae71), 13: (0x2b90d, 0x2b923), 14: (0x2b966, 0x2ba5b),
    15: (0x2bd46, 0x2bd5c), 16: (0x2f209, 0x2f21f), 17: (0x319b7, 0x31a1f),
    22: (0x30fc5, 0x30fdb), 23: (0x30c26, 0x30c3c), 24: (0x31df6, 0x31e19),
    25: (0x322eb, 0x32316), 50: (0x0fbd7, 0x0fbeb), 51: (0x0f5b1, 0x0f580),
    55: (0x2ec19, 0x2ec2f), 56: (0x1b395, 0x1b3ad), 57: (0x2cd30, 0x2cd46),
}
# The two navigation captions (29, 46) use one switch. Index by 29.
# Record -> (MOV DX,count, CMP AX,last, JMP CS:[BX+table]).
SWITCHES = {26: (0x24f2a, 0x24f34, 0x24f3f), 27: (0x25051, 0x25069, 0x25071),
            28: (0x25128, 0x25132, 0x2513a), 29: (0x25234, 0x2523e, 0x25246)}
# Record -> (visible count, start of OR AX,AX / DEC AX chain).
BRANCHES = {20: (0x25987, 0x25992), 33: (0x2e0c0, 0x2e0cb),
            35: (0x3909f, 0x390a8), 36: (0x391b3, 0x391bc), 54: (0x13c24, 0x13c3d)}
SELECTORS = POINTERS | SWITCHES | BRANCHES
REVIEW = ROOT / 'docs/main-commands.tsv'


def menu_counts(data):
    # MAIN 37B5E..37BF3 reads a big-endian offset, width, count, and
    # NUL-terminated labels. The next offset can include zero padding.
    if len(data) < WORD.size:
        raise ValueError('Truncated MENU header')
    start = int.from_bytes(data[:WORD.size], 'big')
    if not start or start % WORD.size or start >= len(data):
        raise ValueError('Invalid MENU directory size')
    bounds = [v for v, in struct.iter_unpack('>H', data[:start])] + [len(data)]
    counts = {}
    for menu, (a, b) in enumerate(zip(bounds, bounds[1:])):
        record = data[a:b]
        if len(record) < 3 or not record[0] or not record[1]:
            raise ValueError(f'Invalid MENU record {menu}')
        parts = record[2:].split(b'\0', record[1])
        if len(parts) != record[1] + 1 or any(parts[-1]):
            raise ValueError(f'Invalid MENU labels in record {menu}')
        counts[menu] = record[1]
    return counts


def menu_loads(data, layout):
    if near_target(data, FORWARD_MENU) != READ_MENU:
        raise ValueError('Unexpected MAIN menu reader')
    loads = defaultdict(list)
    for site, target in direct_calls(data, *layout):
        if target not in (LOAD_MENU, READ_MENU) or site == FORWARD_MENU:
            continue
        # LEA BX,[BP+disp16], LEA DX,[BP+disp8/16], optional NOP/PUSH CS.
        end = site - 2 if data[site] == 0xe8 else site
        if data[end - 3:end - 1] == b'\x8d\x56':
            end -= 3
        elif data[end - 4:end - 2] == b'\x8d\x96':
            end -= 4
        else:
            raise ValueError(f'Unexpected MENU labels pointer at {site:#x}')
        end -= 4
        if not data.startswith(b'\x8d\x9e', end):
            raise ValueError(f'Unexpected MENU buffer at {site:#x}')
        if data[end - 2:end] == b'\x2b\xc0':
            records = [0]  # SUB AX,AX
        elif data[end - 3] == 0xb8:
            records = [WORD.unpack_from(data, end - 2)[0]]
        elif data[end - 7:end - 4] == b'\x1b\xc0\x24':
            # SBB AX,AX / AND AL,mask / ADD AX,base, with AH still 0xff
            # on the carry path. Both possibilities reach the same call.
            base = operand(data, end - 3, b'\x05')
            records = [base + data[end - 4] - 0x100, base]
        else:
            raise ValueError(f'Unknown MAIN menu argument at {site:#x}')
        for record in records:
            loads[record].append(site)
    return dict(loads)


def pointers(data, layout, site, count, first=0):
    header, relocations, ds = layout
    # SHL index,1 twice, then load offset into AX (or CX) and segment
    # into DX using the same BX, DI or SI index and adjacent DS words.
    register, shift = {0x87: (0x97, 0xe3), 0x8f: (0x97, 0xe3),
                       0x85: (0x95, 0xe7), 0x84: (0x94, 0xe6)}.get(data[site + 1], (0, 0))
    if not register or data[site - 4:site + 1] != bytes([0xd1, shift, 0xd1, shift, 0x8b]):
        raise ValueError(f'Unexpected MAIN table index at {site:#x}')
    offset = WORD.unpack_from(data, site + 2)[0]
    if operand(data, site + 4, bytes([0x8b, register])) != offset + WORD.size:
        raise ValueError(f'Unpaired MAIN pointer at {site:#x}')
    # Check that both halves reach the same indirect far call. The small
    # toolbar stack frames use disp8. Service menus use disp16.
    short = data[site + 9] == 0x56
    step = 3 if short else 4
    segment = operand(data, site + 8, b'\x89\x56' if short else b'\x89\x96', byte=short)
    low = b'\x89\x46' if short else (b'\x89\x8e' if data[site + 1] == 0x8f else b'\x89\x86')
    local = operand(data, site + 8 + step, low, byte=short)
    call = site + 8 + 2 * step
    if data.startswith(b'\x8d\x5e', call):  # Title passes the labels in BX.
        call += 3
    elif data.startswith(b'\x89\x86', call):  # Hostess saves the original index.
        call += 4
    called = operand(data, call, b'\xff\x5e' if short else b'\xff\x9e', byte=short)
    if segment != local + WORD.size or called != local:
        raise ValueError(f'Unpaired MAIN indirect call at {call:#x}')
    start = ds + offset + first * FAR.size
    return [far_target(data, start + i * FAR.size, header, relocations) for i in range(count)]


def branch_targets(data, site, count):
    # Some menus test zero first. The encounter menu decrements immediately
    # and uses the trailing unconditional jump for the first (fight) choice.
    default_first = data[site] == 0x48
    if not default_first:
        if not data.startswith(b'\x0b\xc0', site):
            raise ValueError(f'Unexpected MAIN menu test at {site:#x}')
        site += 2
    targets = []
    for i in range(int(default_first), count):
        if i:
            while data[site] == 0x90:
                site += 1
            if data[site] != 0x48:
                raise ValueError(f'Unexpected MAIN menu decrement at {site:#x}')
            site += 1
        if data[site:site + 2] == b'\x75\x03' and i == count - 1:
            site += 2
            break
        if data[site] != 0x74:
            raise ValueError(f'Unexpected MAIN menu branch at {site:#x}')
        targets.append(site + 2 + struct.unpack_from('b', data, site + 1)[0])
        site += 2
    if len(targets) < count:
        if data[site] != 0xe9:
            raise ValueError(f'Unexpected MAIN menu jump at {site:#x}')
        targets.insert(0 if default_first else len(targets), site + 3 + struct.unpack_from('<h', data, site + 1)[0])
    return targets


def menu_dispatch(data, counts):
    layout = image_layout(data)
    header, _, ds = layout
    loads = menu_loads(data, layout)
    if set(loads) - counts.keys() or loads.get(29) != loads.get(46) or counts.get(29) != counts.get(46):
        raise ValueError('Inconsistent MAIN menu records')
    arms = {}
    for menu, (size, site) in POINTERS.items():
        if menu == 14:
            # 2B966..2B9B5 builds [0,1,2,3] or [2,3], then indexes
            # the dispatch table by the original index, not the screen row.
            indices = [operand(data, size, b'\xc6\x46\xfa', byte=True),
                       operand(data, 0x2b970, b'\xb0', byte=True)]
            indices.extend(operand(data, pos, b'\xc6\x42\xfa', byte=True) for pos in (0x2b993, 0x2b9a9))
            count = len(indices)
            if indices != list(range(count)) or not data.startswith(b'\x8a\x5a\xfa', 0x2ba50):
                raise ValueError('Unexpected MAIN hostess indices')
        else:
            count = operand(data, size, b'\xb0' if menu in (50, 51) else b'\xb3', byte=True)
        arms[menu] = pointers(data, layout, site, count)
    for menu, (size, bound, site) in SWITCHES.items():
        count = operand(data, size, b'\xba')
        if operand(data, bound, b'\x3d') + 1 != count:
            raise ValueError(f'Inconsistent MAIN switch bound for menu {menu}')
        arms[menu] = jump_table(data, site, count)
    for menu, (size, site) in BRANCHES.items():
        if menu in (20, 33):
            count = operand(data, size, b'\xba')
        else:
            count = operand(data, size, b'\xb0' if menu == 54 else b'\xb3', byte=True)
        arms[menu] = branch_targets(data, site, count)
    sites = sorted({site for group in loads.values() for site in group})
    for menu, targets in arms.items():
        # The nearest preceding load supplies the labels. The item loop
        # at 2E0C0 jumps to the load below its selector on entry.
        size = SELECTORS[menu][0]
        if menu == 33:
            load = next((s for s in sites if s > size), None)
        else:
            load = next((s for s in reversed(sites) if s < size), None)
        if (load not in loads.get(menu, ()) or not 0 < len(targets) <= counts[menu]
                or any(not header <= target < ds for target in targets)):
            raise ValueError(f'Invalid MAIN dispatch for menu {menu}')
    # Port and sea toolbar indices start at different values. Both sets of
    # far pointers must reach the same four routines and load the right bank.
    roots = []
    for base, table in ((0x1fc6f, 0x1fc7d), (0x2533d, 0x2534b)):
        first = 0x100 - operand(data, base, b'\x8d\x45', byte=True)
        roots.append(pointers(data, layout, table, len(SWITCHES), first))
    if roots[0] != roots[1] or any(not root < loads[menu][0] < SWITCHES[menu][0]
                                   for root, menu in zip(roots[0], SWITCHES)):
        raise ValueError('Inconsistent MAIN toolbar roots')
    if counts.get(58) != len(FACILITY_SLOTS) or 58 not in loads:
        raise ValueError('Inconsistent MAIN facility count')
    rooms = pointers(data, layout, 0x1fbcf, counts[58])
    if any(not header <= target < ds for target in rooms):
        raise ValueError('Invalid MAIN facility handler')
    return loads, arms, rooms, roots[0]


def other_dispatches(data, manors):
    """Trace selected nested and automatic tables separately from player choices."""
    layout = image_layout(data)
    # 325BC searches group 4 in order, stopping at the first matching port.
    count = operand(data, 0x325cf, b'\x83\xfe', byte=True)
    port = operand(data, 0x325db, b'\x38\x47', byte=True)
    kind = operand(data, 0x325e8, b'\x8a\x5f', byte=True)
    if count != len(manors['rows']) or max(port, kind) >= manors['stride']:
        raise ValueError('Inconsistent MAIN manor records')
    patrons = {}
    for row in manors['rows']:
        person = bytes.fromhex(row)
        patrons.setdefault(person[port], person[kind])
    kinds = set(patrons.values())
    if not kinds or kinds != set(range(len(kinds))):
        raise ValueError('Unexpected MAIN manor types')
    tables = {'manor': pointers(data, layout, 0x325f1, len(kinds))}
    games = operand(data, 0x2bb2c, b'\xb3', byte=True)
    tables['tavern_game'] = pointers(data, layout, 0x2bb42, games)
    tables['hail'] = jump_table(data, 0x244ac, operand(data, 0x244a1, b'\x3d') + 1)
    _, relocations, ds = layout
    events = sea_event_layout(data, relocations, ds)
    tables['sea_event'] = pointers(data, layout, 0x3529b, events['handlers'])
    # 38436..38440 admits orders below the first bound or equal to the
    # second. Index 9 reaches a bare RETF in this copy.
    low = operand(data, 0x38436, b'\x80\x7f\x1b', byte=True)
    last = operand(data, 0x3843c, b'\x80\x7f\x1b', byte=True)
    if not 0 < low <= last:
        raise ValueError('Inconsistent MAIN arrival orders')
    arrivals = pointers(data, layout, 0x38457, last + 1)
    cases = {(name, i): target for name, targets in tables.items() for i, target in enumerate(targets)}
    for order in [*range(low), last]:
        cases['fleet_arrival', order] = arrivals[order]
    if any(not layout[0] <= target < ds for target in cases.values()):
        raise ValueError('Invalid MAIN secondary dispatch')
    return cases, patrons


def check_listing(lines, data, loads, targets):
    from audit_scenario_handlers import listing_calls
    sites = {site for group in loads.values() for site in group} | {FORWARD_MENU}
    calls = [(site, dest) for site, dest in direct_calls(data, *image_layout(data)) if site in sites]
    if [(site, dest) for site, dest in listing_calls(lines) if dest in (READ_MENU, LOAD_MENU)] != calls:
        raise ValueError('MAIN listing disagrees with the menu calls')
    heads = {int(line.split()[0], 16) for line in lines if line.strip()}
    for target in targets:
        # IDA can omit a leading single-byte NOP at a far entry.
        if target not in heads and not (data[target] == 0x90 and target + 1 in heads):
            raise ValueError(f'MAIN listing lacks target {target:#x}')


def review_rows(arms, review=REVIEW):
    """Validate review keys and source locations. Judgments are manual."""
    rows = {}
    functions = {}
    with review.open(encoding='utf-8', newline='') as stream:
        for row in csv.DictReader(stream, delimiter='\t'):
            key = int(row['menu']), int(row['slot'])
            if (key in rows or row['status'] not in ('available', 'partial', 'missing', 'disabled')
                    or not row['action'] or not row['assessment']):
                raise ValueError(f'Invalid or duplicate command review {key}')
            module, method = row['native'].split('.')
            script = ROOT / 'src' / (module + '.gd')
            if module not in functions:
                functions[module] = {}
                for line, text in enumerate(script.read_text(encoding='utf-8').splitlines(), 1):
                    match = re.match(r'^(?:static )?func (\w+)\(', text)
                    if match:
                        functions[module][match[1]] = line
            if method not in functions[module]:
                raise ValueError(f'Missing source anchor {row["native"]}')
            row['source'] = f'{script.relative_to(ROOT).as_posix()}:{functions[module][method]}'
            if row['test'] != '-':
                path = ROOT / 'tests' / f'test_{row["test"]}.gd'
                if not path.is_file():
                    raise ValueError(f'Missing related test {path.name}')
                row['test'] = path.relative_to(ROOT).as_posix()
            rows[key] = row
    expected = {(menu, i) for menu in arms for i in range(len(arms[menu]))}
    if expected != rows.keys():
        raise ValueError(f'Unmatched MAIN command reviews: {sorted(expected ^ rows.keys())}')
    return rows


def tsv(header, rows):
    stream = io.StringIO()
    writer = csv.writer(stream, delimiter='\t', lineterminator='\n')
    writer.writerow(header)
    writer.writerows(rows)
    return stream.getvalue().encode('utf-8')


def audit(source, original, listing=None):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    if manifest.get('schema') != 'daikoukai2-material-source-v1':
        raise ValueError('Unsupported source manifest')
    inputs = {row['name']: row for row in manifest['files']}
    counts = menu_counts(verified_bytes(source / 'files/MENU.DAT', inputs['MENU.DAT']))
    data = verified_bytes(original, main_record(source))
    loads, arms, rooms, roots = menu_dispatch(data, counts)
    targets = {target for branches in arms.values() for target in branches}
    initial = json.loads(record_data(source, manifest, inputs, record_tables(data, image_layout(data)[2])))
    cases, patrons = other_dispatches(data, initial['groups']['4'])
    if listing:
        check_listing(listing.read_text(encoding='utf-8').splitlines(), data, loads,
                      targets.union(rooms, roots, cases.values()))
    reviews = review_rows(arms)
    commands = []
    for (menu, slot), row in sorted(reviews.items()):
        commands.append([menu, slot, hex(arms[menu][slot]), row['status'], row['action'], row['native'],
                         row['source'], row['test'], row['assessment']])
    records = []
    for menu, count in counts.items():
        kind = 'other' if menu in loads else 'no_direct_load'
        if menu in arms:
            kind = 'commands'
        elif menu == 46:
            kind = 'alias_29'
        elif menu == 58:
            kind = 'facilities'
        selector = SELECTORS.get(menu)
        records.append([menu, count, kind, len(arms.get(menu, [])), ','.join(map(hex, loads.get(menu, []))),
                        hex(selector[0]) if selector else '', hex(selector[-1]) if selector else ''])
    entries = [[name, hex(rooms[slot])] for name, slot in FACILITY_SLOTS.items()]
    entries.extend([f'menu_{menu}', hex(root)] for menu, root in zip(SWITCHES, roots))
    other = []
    for (name, i), target in cases.items():
        ports = sorted(port for port, kind in patrons.items() if kind == i) if name == 'manor' else []
        other.append([name, i, hex(target), ','.join(map(str, ports))])
    files = {
        'commands.tsv': tsv(['menu', 'slot', 'target', 'status', 'action', 'native', 'source', 'related_test',
                             'assessment'], commands),
        'menus.tsv': tsv(['menu', 'labels', 'use', 'reviewed_slots', 'load_sites', 'count_site', 'dispatch_site'],
                         records),
        'entries.tsv': tsv(['entry', 'target'], entries),
        'other.tsv': tsv(['dispatch', 'index', 'target', 'manor_ports'], other),
    }
    summary = dict(records=len(counts), loaded=len(loads), load_sites=len({s for sites in loads.values() for s in sites}),
                   menus=len(arms), slots=len(commands), targets=len(targets), facilities=len(rooms), other=len(cases),
                   review=Counter(r['status'] for r in reviews.values()), listing_checked=bool(listing))
    return files, summary


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--main', type=Path, required=True)
    parser.add_argument('--listing', type=Path)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    files, summary = audit(args.source, args.main, args.listing)
    write_output(args.out, files)
    print(json.dumps(summary, sort_keys=True))
