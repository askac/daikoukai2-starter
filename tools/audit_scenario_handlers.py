"""Index SNDT entry control flow, MAIN dispatch targets and native VM arms."""

import argparse
from bisect import bisect_right
from collections import Counter, defaultdict
import csv
import json
from pathlib import Path
import re
from typing import NamedTuple

from import_main_rules import GATES, INTERPRETER, load_rules
from import_materials import ROOT, verified_bytes
from import_scenarios import BANKS, convert_bank, message_count, record_data
from scenario_effects import EFFECTS
from scenario_presentation import COMMANDS
from scenario_reachability import (BATTLE_OPPONENT, EVENT_VARIABLE, GUILD_TIER, WORD, arithmetic, low_byte,
                                   operand, persistent_domain, section_intervals, transfer, written_word)


# In this MAIN listing IDA labels are 0xB000 above the printed file offsets.
LABEL_BASE = 0xB000
# Special menu actions reuse the current port and supply a fixed room key.
MENU_CALLERS = {0x2ebb7: 'palace', 0x2ebc1: 'palace', 0x2ebd2: 'palace', 0x31485: 'guild'}


def listing_calls(lines):
    for line in lines:
        match = re.match(r'^([0-9a-f]+)\s+(?:call|jmp)\s+(?:near ptr )?sub_([0-9A-Fa-f]+)\b', line)
        if match:
            site, dest = (int(s, 16) for s in match.groups())
            yield site, dest - LABEL_BASE


def check_listing(listing, scenario):
    first = min(scenario['slots'])
    lines = listing.read_text(encoding='utf-8').splitlines()
    listed = [[site, target] for site, target in listing_calls(lines)
              if target in GATES or first <= site < INTERPRETER]
    if listed != scenario['calls']:
        raise ValueError('MAIN listing disagrees with the extracted scenario references')


def original_calls(scenario):
    calls, arm_calls = [], defaultdict(list)
    starts = sorted(set(scenario['slots']))
    for site, target in scenario['calls']:
        if target in GATES:
            calls.append(dict(site=hex(site), target=hex(target), gate=GATES[target]))
        if starts[0] <= site < INTERPRETER:
            arm_calls[starts[bisect_right(starts, site) - 1]].append(hex(target))
    return calls, arm_calls


def checked_records(source, manifest, files, layout, programs):
    current = json.loads((programs / 'records.json').read_text(encoding='utf-8'))
    if current != json.loads(record_data(source, manifest, files, layout)):
        raise ValueError('Generated scenario records differ from MAIN and the material tables')
    return current['groups']


def native_cases():
    lines = (ROOT / 'src/scenario_event.gd').read_text(encoding='utf-8').splitlines()
    start = next(n for n, line in enumerate(lines) if line.startswith('func advance('))
    cases = {}
    for n, line in enumerate(lines[start:], start + 1):
        if re.fullmatch(r'\t{3}"[a-z_]+"(?:, "[a-z_]+")*:', line):
            for op in re.findall(r'"([a-z_]+)"', line):
                cases[op] = f'src/scenario_event.gd:{n}'
    return cases


def port_doors(generated):
    by_room = defaultdict(set)
    cities = json.loads((generated / 'world/world.json').read_text(encoding='utf-8'))['ports']
    for city in cities:
        if 'street' not in city:
            continue
        port = json.loads((generated / 'ports' / city['street'] / 'port.json').read_text(encoding='utf-8'))
        for name, door in port['doors'].items():
            by_room[name].add(tuple(door['dispatch']))
    return by_room


def entry_domain(generated, bank, doors, scenario):
    rooms = {}
    for file in sorted((generated / 'scenarios').glob('*/opening.json')):
        opening = json.loads(file.read_text(encoding='utf-8'))
        if bank == BANKS[0] or opening['bank'] == bank + '.MES':
            rooms[opening['bank']] = set(opening['rooms'])
    if len(rooms) != (len(BANKS) - 1 if bank == BANKS[0] else 1):
        raise ValueError(f'Missing opening room manifest for {bank}')
    keys = set()
    enabled = set.union(*rooms.values())
    family = 'common_' if bank == BANKS[0] else 'route_'
    for site, target in scenario['calls']:
        key = scenario['triggers'].get(str(site))
        if not key or not GATES[target].startswith(family):
            continue
        primary, secondary = key
        if primary != 'port':
            # The second byte is symbolic, not a fleet or calendar simulation.
            keys.update((primary, value) for value in range(256))
        elif secondary == 'room':
            for name in enabled:
                keys.update(doors[name])
        else:
            name = MENU_CALLERS[site]
            if name in enabled:
                keys.update((city, secondary) for city, _ in doors[name])
    return keys


def first_matches(section, keys, bank, tables):
    """MAIN 0x37942/0x37A97 consume matching keys in file order.

    A3 covers all ports for common events, but only street ports for
    protagonist events (DATA1 groups 12 and 13, respectively).
    """
    limit = len(tables['12' if bank == BANKS[0] else '13']['rows'])
    unused = set(keys)
    for entry in section['entries']:
        primary, secondary = entry['key']
        matches = {k for k in unused if (primary == k[0] or (primary == 0xa3 and k[0] < limit))
                   and secondary in (0xff, k[1])}
        unused -= matches
        yield entry, matches


def reachable(code, start, directions=None):
    pending = [start]
    seen = set()
    while pending:
        pc = pending.pop()
        if pc in seen:
            continue
        seen.add(pc)
        op = code[pc]
        if op['op'] == 'jump_unless' and directions is not None:
            for passed, target in ((False, op['target']), (True, pc + 1)):
                if (op['source_offset'], passed) in directions:
                    pending.append(target)
            continue
        if 'target' in op:
            pending.append(op['target'])
        if op['op'] not in ('jump', 'end'):
            pending.append(pc + 1)
    return seen


def predecessors(section):
    incoming = defaultdict(set)
    for row in section['entries']:
        incoming[row['start']].add(-1)
    for pc, op in enumerate(section['instructions']):
        if 'target' in op:
            incoming[op['target']].add(pc)
        if op['op'] not in ('jump', 'end'):
            incoming[pc + 1].add(pc)
    return incoming


class CountedLoop(NamedTuple):
    test: int
    repeat: int
    back: int
    counter: int
    count: int


def unit_step(code, incoming, head, loop, index, operation='add'):
    """Require one unit change on every path from head to the back edge."""
    pending = [(loop.back, False)]
    seen = set()
    while pending:
        pc, changed = pending.pop()
        if (pc, changed) in seen:
            continue
        seen.add((pc, changed))
        op = code[pc]
        if written_word(op) == index:
            if (changed or op['op'] != operation or op.get('destination_width') != 16
                    or op['source'] != dict(kind='immediate', value=1)
                    or (index == loop.counter and pc >= loop.test)):
                return False
            changed = True
        if pc == head:
            if not changed:
                return False
            continue
        # A second entry or nested back edge can bypass the initialization.
        if not incoming[pc] or any(not head <= prev < pc for prev in incoming[pc]):
            return False
        pending.extend((prev, changed) for prev in incoming[pc])
    return True


def counted_loops(section, states=None):
    """Recognize a tested counter and bound trips that return to the head."""
    code = section['instructions']
    incoming = predecessors(section)
    loops = {}
    for back, jump in enumerate(code):
        if jump['op'] != 'jump' or not 0 < jump['target'] < back:
            continue
        head = jump['target']
        if incoming[head] != {head - 1, back}:
            continue
        # SNR1 0x293D increments its pointer after testing the counter.
        repeat = back - 1 if incoming[back] == {back - 1} and code[back - 1]['op'] == 'add' else back
        if len(incoming[repeat]) != 1:
            continue
        test, = incoming[repeat]
        if not head < test < repeat:
            continue
        guard = code[test]
        if (guard['op'] != 'jump_unless' or guard['target'] == test + 1
                or guard['left']['kind'] != 'variable' or guard['right']['kind'] != 'immediate'):
            continue
        index = guard['left']['index']
        if states is None:
            _, states = section_intervals(section, True)
        if head - 1 not in states:
            continue
        before = transfer(code[head - 1], states[head - 1], {})
        lo, hi = before.get(('variable', index), WORD)
        if lo != hi:
            continue
        limit = guard['right']['value']
        operation = 'add'
        if guard['predicate'] == 'unsigned_at_most' and repeat == test + 1 and lo == 0:
            count = limit + 1
        elif guard['predicate'] == 'unsigned_at_least' and repeat == guard['target'] and lo == 0:
            count = limit
        elif guard['predicate'] == 'not_equal' and repeat == test + 1 and limit == 0:
            count = lo
            operation = 'subtract'
        else:
            continue
        loop = CountedLoop(test, repeat, back, index, count)
        if 0 < count <= WORD[1] and unit_step(code, incoming, head, loop, index, operation):
            loops[head] = loop
    return loops


def byte_scans(section, states=None, loops=None):
    """Prove paired counter and pointer increments over group 6."""
    code = section['instructions']
    incoming = predecessors(section)
    scans = {}
    if loops is None:
        loops = counted_loops(section, states)
    for head, loop in loops.items():
        op, load = code[head - 1:head + 1]
        if (op['op'] != 'address_indexed_record_field' or op['group_id'] != 6
                or loop.counter != op['record_index_variable'] or loop.count > WORD[1] - op['field_offset']
                or code[loop.test]['predicate'] == 'not_equal'):
            continue
        pointer = op['destination_variable']
        if (pointer != loop.counter and load['op'] == 'assign' and load['width'] == 8
                and load['source'] == dict(kind='indirect', index=pointer)
                and load['destination']['kind'] == 'variable' and load['destination']['index'] not in (pointer, loop.counter)
                and unit_step(code, incoming, head, loop, pointer)):
            scans[head] = op['field_offset'], loop.count
    return scans


def field_text(fields, width):
    """Use a scan for consecutive bytes, brackets for an enclosing interval."""
    if WORD in fields:
        return '*'
    first = min(lo for lo, _ in fields)
    last = max(hi for _, hi in fields)
    if first == last:
        return str(first)
    if width == '8' and len(fields) == last - first + 1 and all(lo == hi for lo, hi in fields):
        return f'{first}..{last}'
    return f'[{first}..{last}]'


def indirect_uses(code, origin, states, loops=None):
    """Follow one D0/DC address and its word copies to F2 or reassignment."""
    address = code[origin]
    base = address['field_offset'], address['field_offset']
    pointer = address['destination_variable']
    # The pointer precedes either the first access (inventory) or the
    # counter reset and first access (person stats). Other loops widen.
    indirect = dict(kind='indirect', index=pointer)
    head = next((i for i in (origin + 1, origin + 2) if loops and i in loops
                 and code[i]['op'] == 'assign' and indirect in (code[i]['source'], code[i]['destination'])), None)
    loop = loops[head] if head is not None else None
    pending = [(origin + 1, pointer, base, 0)]
    visited, uses = set(), defaultdict(set)
    while pending:
        state = pending.pop()
        if state in visited:
            continue
        visited.add(state)
        pc, register, field, trip = state
        op = code[pc]
        name = op['op']
        if name == 'end':
            continue
        for key in ('destination', 'source', 'left', 'right'):
            if op.get(key) == {'kind': 'indirect', 'index': register}:
                width = ('string' if name == 'read_context' else
                         str(op.get('width', op.get('source_width', 16))))
                uses[op['source_offset'], 'write' if key == 'destination' else 'read', width].add(field)
        # A copied address survives even if the original register is overwritten.
        aliases = []
        source = op.get('source', {})
        dest = op.get('destination', {})
        if (name == 'assign' and op['width'] == 16 and dest['kind'] == 'variable'
                and source == {'kind': 'variable', 'index': register}):
            aliases.append((dest['index'], field))
        if dest == {'kind': 'variable', 'index': register} and name in ('add', 'subtract'):
            bounds = operand(source, states.get(pc, {}))
            if field == WORD or bounds == WORD:
                field = WORD
            else:
                field = arithmetic(name, field, low_byte(bounds) if op['source_width'] == 8 else bounds)
            aliases.append((register, field))
        elif written_word(op) != register:
            aliases.append((register, field))
        targets = [op['target']] if 'target' in op else []
        if name != 'jump':
            targets.append(pc + 1)
        if loop and pc == loop.test:
            # The fallthrough write after the last trip sees the advanced
            # address. Early exits from the body still see the current slot.
            targets = [t for t in targets if (t == loop.repeat) == (trip + 1 < loop.count)]
        for target in targets:
            repeating = loop and pc == loop.back
            next_trip = trip if loop and head <= target <= loop.back else 0
            if repeating:
                next_trip += 1
            for reg, offset in aliases:
                if target <= pc and not repeating and offset != base:
                    # A nested lookup may leave an outer slot pointer intact.
                    if any(written_word(step) == reg for step in code[target:pc]):
                        offset = WORD
                pending.append((target, reg, offset, next_trip))
    return sorted((*key, field_text(fields, key[2])) for key, fields in uses.items())


def common_inputs(section, previous, tables, tiers):
    """Keep assumptions about a common job separate from arbitrary bank inputs."""
    if tiers != WORD:
        for value in range(tiers[0], tiers[1] + 1):
            yield f'v{GUILD_TIER[1]}={value}', {GUILD_TIER: (value, value)}
    if not previous:
        return
    # A common job can be restored directly in a later subblock. Only
    # qualify the tighter range with the actual F0 that supplied the word.
    code = section['instructions']
    carried = {op['source']['index'] for op in code if op['op'] in ('add', 'subtract')
               and op['source']['kind'] == 'variable'}
    carried -= {BATTLE_OPPONENT, EVENT_VARIABLE} | {written_word(op) for op in code}
    prior = previous['instructions']
    _, states = section_intervals(previous, True, tables)
    for pc, op in enumerate(prior):
        if op['op'] != 'queue_next_subblock' or pc not in states:
            continue
        changed = {written_word(prior[i]) for i in reachable(prior, pc + 1)}
        for index in sorted(carried - changed):
            key = 'variable', index
            if key in states[pc]:
                lo, hi = states[pc][key]
                yield f"F0@{op['source_offset']:#x}/v{index}={lo}..{hi}", {key: (lo, hi)}


def conditional_fields(section, previous, tables, tiers, pc, loops):
    fields = defaultdict(list)
    for label, initial in common_inputs(section, previous, tables, tiers):
        _, states = section_intervals(section, True, tables, initial)
        if pc not in states:
            continue
        for at, access, width, field in indirect_uses(section['instructions'], pc, states, loops):
            if field != '*':
                fields[at, access, width].append(f'{label}:{field}')
    return fields


def record_index_kind(op, layout, count):
    if not 0 <= op['field_offset'] < layout['stride']:
        raise ValueError(f"Invalid starting field at DAT {op['source_offset']:#x}")
    if layout['kind'] == 'single':
        return 'single'
    if 'record_index_variable' in op:
        return 'variable'
    if not 0 <= op['record_index'] < count:
        raise ValueError(f"Invalid record index at DAT {op['source_offset']:#x}")
    return 'fixed'


def access_extent(code, pc, field, width, stride):
    """Classify the footprint, keeping a masked word load visible as a crossing."""
    if field == '*':
        return 'dynamic-field', ''
    if field.startswith('['):
        first, last = map(int, field[1:-1].split('..'))
        if width == 'string':
            return ('string-start' if 0 <= first <= last < stride else 'outside-row'), ''
        return ('bounded-field' if 0 <= first <= last <= stride - int(width) // 8 else 'outside-row'), ''
    if '..' in field:
        first, last = map(int, field.split('..'))
        return ('byte-scan' if width == '8' and 0 <= first <= last < stride else 'outside-row'), ''
    if not 0 <= int(field) < stride:
        return 'outside-row', ''
    if width == 'string':
        return 'string-start', ''
    if int(field) + int(width) // 8 <= stride:
        return 'in-row', ''
    op = code[pc]
    if (op['op'] == 'assign' and op['source']['kind'] == 'indirect'
            and op['destination']['kind'] == 'variable' and pc + 1 < len(code)):
        following = code[pc + 1]
        if (following['op'] == 'bit_and' and following['destination'] == op['destination']
                and following['source']['kind'] == 'immediate' and following['source']['value'] <= 0xff):
            return 'next-row', hex(following['source']['value'])
    return 'next-row', ''


def audit(main, listing, out):
    source = ROOT / 'assets/source'
    rules = load_rules(source, main)
    scenario = rules['scenario']
    if listing:
        check_listing(listing, scenario)
    slots = scenario['slots']
    calls, arm_calls = original_calls(scenario)
    cases = native_cases()
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    files = {r['name']: r for r in manifest['files']}
    counts = defaultdict(Counter)
    groups = Counter()
    indexes = defaultdict(Counter)
    entries = []
    sites = []
    fields = []
    accesses = []
    generated = ROOT / 'assets/generated'
    doors = port_doors(generated)
    tables = checked_records(source, manifest, files, rules['records'], generated / 'scenarios/programs')
    commands = COMMANDS | EFFECTS
    for bank in BANKS:
        dat, mes = (verified_bytes(source / 'files' / name, files[name]) for name in (bank + '.DAT', bank + '.MES'))
        program = convert_bank(dat, bank, message_count(mes))
        domain = entry_domain(generated, bank, doors, scenario)
        common = bank == BANKS[0]
        tiers = persistent_domain(program, tables, GUILD_TIER) if common else WORD
        for block, chapter in enumerate(program['blocks']):
            for sub, section in enumerate(chapter['subblocks']):
                owners = defaultdict(list)
                code = section['instructions']
                positions = {op['source_offset']: pc for pc, op in enumerate(code)}
                _, states = section_intervals(section, common, tables)
                loops = counted_loops(section, states)
                for row, (entry, matches) in enumerate(first_matches(section, domain, bank, tables)):
                    pcs = reachable(code, entry['start'])
                    for pc in pcs:
                        owners[pc].append(row)
                    entries.append(dict(bank=bank, block=block, subblock=sub, row=row, key=entry['key'],
                                        start=hex(code[entry['start']]['source_offset']), first_match_keys=len(matches),
                                        operations=sorted({code[pc]['op'] for pc in pcs})))
                for pc, op in enumerate(code):
                    raw, name = op['opcode'], op['op']
                    counts[name][raw] += 1
                    if 'group_id' in op:
                        group = op['group_id']
                        layout = rules['records']['groups'][group]
                        kind = record_index_kind(op, layout, len(tables[str(group)]['rows']))
                        groups[group] += 1
                        indexes[group][kind] += 1
                        record = op.get('record_index') if 'record_index' in op else f"v{op['record_index_variable']}"
                        if kind == 'variable':
                            key = 'variable', op['record_index_variable']
                            bounds = low_byte(states.get(pc, {}).get(key, WORD))
                            if (pc in loops and loops[pc].counter == key[1]
                                    and code[loops[pc].test]['predicate'] != 'not_equal'):
                                bounds = low_byte((0, loops[pc].count - 1))
                        else:
                            index = 0 if kind == 'single' else record
                            bounds = index, index
                        uses = indirect_uses(code, pc, states, loops)
                        alternatives = {}
                        if common and any(field == '*' for _, _, _, field in uses):
                            previous = chapter['subblocks'][sub - 1] if sub else None
                            alternatives = conditional_fields(section, previous, tables, tiers, pc, loops)
                        fields.append((group, op['field_offset'], bank, block, sub,
                                       hex(op['source_offset']), f'{raw:02X}', record,
                                       ' '.join(map(str, owners[pc])),
                                       ' '.join(f'{at:#x}:{access}:{width}@{field}' for at, access, width, field in uses),
                                       kind, *bounds, len(tables[str(group)]['rows'])))
                        for at, access, width, field in uses:
                            extent = access_extent(code, positions[at], field, width, layout['stride'])
                            accesses.append((bank, block, sub, hex(op['source_offset']), hex(at), group, kind,
                                             record, field, layout['stride'], access, width, *extent, *bounds,
                                             ' '.join(alternatives.get((at, access, width), ())) if field == '*' else ''))
                    target = slots[raw - 0xc0] if raw >= 0xc0 else scenario['families'][raw >> 6]
                    branch = hex(code[op['target']]['source_offset']) if 'target' in op else ''
                    operands = {k: v for k, v in op.items() if k not in ('op', 'source_offset', 'opcode', 'target')}
                    sites.append((bank, block, sub, hex(op['source_offset']), f'{raw:02X}', name,
                                  hex(target), cases.get(name, ''), branch, ' '.join(map(str, owners[pc])),
                                  json.dumps(operands, separators=(',', ':'))))
    operations = {name: dict(native=cases.get(name), sites=sum(raws.values()),
                             opcodes={f'{raw:02X}': n for raw, n in sorted(raws.items())})
                  for name, raws in sorted(counts.items())}
    used = {raw for raws in counts.values() for raw in raws}
    summary = dict(operations=operations, record_group_sites=dict(sorted(groups.items())), original_calls=calls,
                   command_slots=[dict(opcode=f'{raw:02X}', target=hex(address), used=raw in used,
                                       operation=commands.get(raw, (None,))[0],
                                       native=cases.get(commands[raw][0]) if raw in commands else None,
                                       calls_in_arm_body=arm_calls[address])
                                  for raw, address in enumerate(slots, 0xc0)])
    out.mkdir(parents=True, exist_ok=True)
    with (out / 'host.tsv').open('w', encoding='utf-8', newline='') as output:
        writer = csv.writer(output, delimiter='\t', lineterminator='\n')
        writer.writerow(('site', 'target', 'gate', 'room', 'primary', 'secondary'))
        for call in calls:
            site = int(call['site'], 16)
            key = scenario['triggers'].get(str(site), ['', ''])
            writer.writerow((call['site'], call['target'], call['gate'], MENU_CALLERS.get(site, ''),
                             *(hex(part) if isinstance(part, int) else part for part in key)))
    for name, value in [('handlers', summary), ('entries', entries)]:
        (out / (name + '.json')).write_text(json.dumps(value, indent=2) + '\n', encoding='utf-8')
    with (out / 'sites.tsv').open('w', encoding='utf-8', newline='') as output:
        writer = csv.writer(output, delimiter='\t', lineterminator='\n')
        writer.writerow(('bank', 'block', 'subblock', 'dat_offset', 'opcode', 'operation', 'main_offset',
                         'native_arm', 'jump_dat_offset', 'entry_rows', 'operands'))
        writer.writerows(sites)
    with (out / 'record-fields.tsv').open('w', encoding='utf-8', newline='') as output:
        writer = csv.writer(output, delimiter='\t', lineterminator='\n')
        writer.writerow(('group', 'base_field', 'bank', 'block', 'subblock', 'dat_offset', 'opcode',
                         'record_or_variable', 'entry_rows', 'indirect_uses', 'index_kind', 'index_min', 'index_max', 'rows'))
        writer.writerows(sorted(fields))
    with (out / 'record-groups.tsv').open('w', encoding='utf-8', newline='') as output:
        writer = csv.writer(output, delimiter='\t', lineterminator='\n')
        writer.writerow(('group', 'main_offset', 'kind', 'base', 'stride', 'rows', 'single', 'fixed', 'variable'))
        for group, layout in enumerate(rules['records']['groups']):
            writer.writerow((group, hex(layout['site']), layout['kind'], hex(layout['base']), layout['stride'],
                             len(tables[str(group)]['rows']), *(indexes[group][k] for k in ('single', 'fixed', 'variable'))))
    with (out / 'record-access.tsv').open('w', encoding='utf-8', newline='') as output:
        writer = csv.writer(output, delimiter='\t', lineterminator='\n')
        writer.writerow(('bank', 'block', 'subblock', 'address_dat', 'use_dat', 'group', 'index_kind',
                         'record_or_variable', 'field', 'stride', 'access', 'width', 'extent', 'low_mask',
                         'index_min', 'index_max', 'conditional_fields'))
        writer.writerows(accesses)
    print(f'{len(entries)} entries, {len(sites)} sites, {len(used)} opcode bytes, {len(operations)} operations')
    missing = (counts.keys() | {layout[0] for layout in commands.values()}) - cases.keys()
    print(f'{len(calls)} original dispatcher references, {len(missing)} missing VM arms')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--main', type=Path, help='Read the original instead of the prepared MAIN snapshot')
    parser.add_argument('--listing', type=Path, help='Cross-check each direct call against an IDA listing')
    parser.add_argument('--out', type=Path, default=ROOT / 'build/scenario-handlers')
    args = parser.parse_args()
    audit(args.main, args.listing, args.out)
