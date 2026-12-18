"""Classify uncovered SNDT edges using conservative word intervals from every entry."""

import argparse
from collections import deque
import json
from pathlib import Path

from import_materials import ROOT
from import_opening import ROUTES
from import_scenarios import BANKS
from scenario_format import BANK_SIZE

WORD = (0, 65535)
BIT = (0, 1)
PORT = ('context', 'port')
# The host sets the opponent at MAIN 0x150A7 and clears the event
# marker before dispatch. Neither word belongs to persistent route state.
BATTLE_OPPONENT = 60
EVENT_VARIABLE = BANK_SIZE - 1
PERSON_FLEET = (3, 44)  # DATA1 person record, fleet membership byte.
# GameSession advances three 20-minute periods per hour.
TIME = (0, 24 * 3 - 1)
# SNR0 derives the guild job tier from rank at 0x01E8 and 0x022E.
GUILD_TIER = ('variable', 23)
# MAIN 0x37813..0x37835 clears four bytes of flags on F1. Higher flags
# can survive a chapter change, so the route analysis leaves them unknown.
RESET_FLAGS = 4 * 8
RESET_MASK = (1 << RESET_FLAGS) - 1
ARITHMETIC = {'add', 'subtract', 'multiply', 'divide_unsigned', 'bit_and', 'bit_or', 'shift_left', 'shift_right'}


def domain(key):
    return BIT if key[0] == 'flag' else WORD


def put(state, key, interval):
    if interval == domain(key):
        state.pop(key, None)
    else:
        state[key] = interval


def operand(arg, state):
    if arg['kind'] == 'immediate':
        value = int(arg['value'])
        return value, value
    key = arg['kind'], arg['index']
    return state.get(key, domain(key))


def low_byte(bounds):
    lo, hi = bounds
    return (lo & 255, hi & 255) if lo >> 8 == hi >> 8 else (0, 255)


def arithmetic(op, left, right):
    lo, hi = left
    low, high = right
    if op == 'add':
        bounds = lo + low, hi + high
    elif op == 'subtract':
        bounds = lo - high, hi - low
    elif op == 'multiply':
        bounds = lo * low, hi * high
    elif op == 'divide_unsigned':
        return (lo // max(1, high), hi // max(1, low)) if high else WORD
    elif op == 'bit_and':
        return (lo & low, lo & low) if lo == hi and low == high else (0, min(hi, high))
    elif op == 'bit_or':
        return (lo | low, lo | low) if lo == hi and low == high else (max(lo, low), WORD[1])
    elif low != high:
        return WORD
    elif op == 'shift_left':
        bounds = lo << (low & 7), hi << (low & 7)
    else:
        return lo >> (low & 7), hi >> (low & 7)
    if bounds[0] // 65536 != bounds[1] // 65536:
        return WORD
    return bounds[0] & 65535, bounds[1] & 65535


def transfer(op, before, tables):
    state = before.copy()
    name = op['op']
    dest = op.get('destination', {})
    if 'destination_variable' in op:
        key = 'variable', op['destination_variable']
        # Most structured addresses depend on live records or on the current fleet.
        bounds = WORD
        if name == 'random_below':
            bounds = (0, max(0, op['upper_bound'] - 1))
        elif name == 'address_record_field' and op['group_id'] == 3 and '3' in tables:
            # ScenarioRecords.pointer resolves person addresses before a comparison.
            table = tables['3']
            address = (table['base'] + op['record_index'] * table['stride'] + op['field_offset']) & 65535
            bounds = (address, address)
        put(state, key, bounds)
    if dest.get('kind') in ('variable', 'flag'):
        key = dest['kind'], dest['index']
        rhs = operand(op['source'], state) if 'source' in op else WORD
        if name == 'assign':
            put(state, key, low_byte(rhs) if op['width'] == 8 else rhs)
        elif name == 'assign_flag_from_nonzero':
            put(state, key, (int(rhs[0] > 0), int(rhs[1] > 0)))
        elif name in ARITHMETIC:
            if op.get('source_width') == 8:
                rhs = low_byte(rhs)
            put(state, key, arithmetic(name, state.get(key, WORD), rhs))
        elif name == 'read_context':
            bounds = state.get(('context', op['field']), TIME if op['field'] == 'time_period' else WORD)
            put(state, key, bounds)
        else:
            put(state, key, domain(key))
    if name == 'unload_cargo':
        state.pop(('variable', op['quantity_variable']), None)
    if name == 'store_choice_flag':
        for bit in range(op['flag'] & ~7, op['flag'] + 1):
            state.pop(('flag', bit), None)
    if name == 'commission_ship':
        # An opening route aliases ship collection to a named story flag.
        state = {key: value for key, value in state.items() if key[0] != 'flag'}
    return state


def narrow(op, passed, before):
    left, right = op['left'], op['right']
    a, b = operand(left, before)
    c, d = operand(right, before)
    pred = op['predicate']
    if not passed:
        pred = {'equal': 'not_equal', 'not_equal': 'equal', 'unsigned_at_least': 'less',
                'unsigned_at_most': 'greater'}[pred]
    if pred == 'equal':
        a = c = max(a, c)
        b = d = min(b, d)
    elif pred == 'not_equal':
        if left == right or a == b == c == d:
            return None
        if c == d:
            a, b = a + (a == c), b - (b == c)
        if a == b:
            c, d = c + (c == a), d - (d == a)
    elif pred in ('unsigned_at_least', 'greater'):
        strict = int(pred == 'greater')
        a, d = max(a, c + strict), min(d, b - strict)
    else:
        strict = int(pred == 'less')
        b, c = min(b, d - strict), max(c, a + strict)
    if a > b or c > d:
        return None
    after = before.copy()
    for arg, bounds in ((left, (a, b)), (right, (c, d))):
        if arg['kind'] in ('variable', 'flag'):
            put(after, (arg['kind'], arg['index']), bounds)
    return after


def possible_edges(section, common, tables=None, initial=None, exit_word=None, exits=None):
    return section_intervals(section, common, tables, initial, exit_word, exits)[0]


def section_intervals(section, common, tables=None, initial=None, exit_word=None, exits=None):
    """Return possible branch directions and word bounds on entry to each instruction."""
    ops = section['instructions']
    states = {}
    pending = deque()
    possible = set()

    def offer(pc, incoming, backward=False):
        old = states.get(pc)
        if old is None:
            states[pc] = incoming
        else:
            merged = {}
            for key in old.keys() & incoming.keys():
                a, b = old[key]
                c, d = incoming[key]
                low, high = domain(key)
                # Widen expanding loop intervals to ensure convergence.
                put(merged, key, (low if backward and c < a else min(a, c),
                                  high if backward and d > b else max(b, d)))
            if merged == old:
                return
            states[pc] = merged
        pending.append(pc)

    for row in section['entries']:
        port = int(row['key'][0])
        if port == 0xa3:
            ports = 0, 129 if common else 99
        elif port in (0xa0, 0xa1, 0xa2):
            ports = 255, 255
        else:
            ports = port, port
        offer(row['start'], {**(initial or {}), PORT: ports})
    while pending:
        pc = pending.popleft()
        op, state = ops[pc], states[pc]
        if op['op'] == 'jump_unless':
            for passed, target in ((False, op['target']), (True, pc + 1)):
                following = narrow(op, passed, state)
                if following is not None:
                    possible.add((op['source_offset'], passed))
                    offer(target, following, target <= pc)
        elif op['op'] == 'jump':
            offer(op['target'], state, op['target'] <= pc)
        elif op['op'] == 'end':
            if exits is not None:
                exits.add(state.get(exit_word, domain(exit_word)))
        else:
            offer(pc + 1, transfer(op, state, tables or {}))
    return possible, states


def ship_flag(program):
    aliases = next(fields for hero, _, _, fields in ROUTES.values() if hero == program['header_id'])
    return sum(1 << bit for bit, field in aliases.items() if field == 'ship_collected')


def written_word(op):
    """Return the bank register replaced by this operation, if any."""
    if op['op'] == 'unload_cargo':
        return op['quantity_variable']
    if op.get('destination', {}).get('kind') == 'variable':
        return op['destination']['index']
    return op.get('destination_variable')


def constant_words(program):
    """Find compared route words whose only writes are literal assignments."""
    compared, assigned = set(), set()
    dynamic = {BATTLE_OPPONENT, EVENT_VARIABLE}
    for block in program['blocks']:
        for section in block['subblocks']:
            for op in section['instructions']:
                if op['op'] == 'jump_unless':
                    compared.update(arg['index'] for arg in (op['left'], op['right']) if arg['kind'] == 'variable')
                index = written_word(op)
                if index is not None:
                    if op['op'] == 'assign' and op['source']['kind'] == 'immediate':
                        assigned.add(index)
                    else:
                        dynamic.add(index)
    return tuple(sorted((compared & assigned) - dynamic))


def route_exits(section, chapter, initial, collected, mask=RESET_MASK, edges=None):
    """Follow one visit, keeping F4 distinct even if both paths share an F2."""
    block_id, sub = chapter
    flags, ship, words = initial
    code = section['instructions']
    for row in section['entries']:
        if not ship and row['key'][0] in (0xa0, 0xa1, 0xa2):
            continue
        start = row['start']
        queue = [(start, flags, ship, words, sub, -1)]
        visited = set()
        while queue:
            pc, current, commissioned, values, target, ending = state = queue.pop()
            if state in visited:
                continue
            visited.add(state)
            op = code[pc]
            name = op['op']
            if name == 'end':
                dest = (block_id + 1, 0) if target is None else (block_id, target)
                after = 0 if target is None else current, commissioned, values
                yield code[start]['source_offset'], op['source_offset'], dest, ending, after
                continue
            if name == 'jump_unless':
                bounds = {('variable', i): (value, value) for i, value in values}
                for arg in (op['left'], op['right']):
                    if arg['kind'] == 'flag' and arg['index'] < RESET_FLAGS:
                        value = (current >> arg['index']) & 1
                        bounds['flag', arg['index']] = value, value
                for passed, successor in ((False, op['target']), (True, pc + 1)):
                    if narrow(op, passed, bounds) is not None:
                        if edges is not None:
                            edges.add((op['source_offset'], passed))
                        queue.append((successor, current, commissioned, values, target, ending))
                continue
            if name == 'queue_next_subblock' and target is not None:
                target = sub + 1
            elif name == 'queue_next_block':
                target = None
            elif name == 'run_outcome_sequence':
                ending = op['sequence_id']
            elif name == 'assign' and op['destination']['kind'] == 'variable' and op['source']['kind'] == 'immediate':
                values = tuple((i, op['source']['value'] if i == op['destination']['index'] else v) for i, v in values)
            elif name == 'assign_flag_from_nonzero':
                bit = 1 << op['destination']['index']
                current = current | bit if op['source']['value'] else current & ~bit
            elif name == 'store_choice_flag':
                # Yes sets one bit. No clears it and the preceding bits of that byte.
                bit = op['flag']
                queue.append((pc + 1, (current | (1 << bit)) & mask, commissioned, values, target, ending))
                current &= ~sum(1 << i for i in range(bit & ~7, bit + 1))
            elif name == 'commission_ship':
                commissioned = True
                if not block_id:
                    current |= collected
            queue.append((op.get('target', pc + 1), current & mask, commissioned, values, target, ending))


def route_history(program):
    """Carry tested flags and literal-valued words from a fresh route bank.

    Allow arbitrary visits, opponents and other numeric inputs. Opening sea events
    require a commissioned ship. The host assigns common missions separately.
    """
    if program['bank'] == BANKS[0]:
        return {}
    collected = ship_flag(program)
    words = constant_words(program)
    chapters = {}
    for block_id, block in enumerate(program['blocks']):
        sections = block['subblocks']
        bits = {arg['index'] for section in sections for op in section['instructions'] if op['op'] == 'jump_unless'
                for arg in (op['left'], op['right']) if arg['kind'] == 'flag' and arg['index'] < RESET_FLAGS}
        mask = sum(1 << bit for bit in bits)
        for sub in range(len(sections)):
            chapters[block_id, sub] = dict(mask=mask, words=words, inputs=set(), edges=set(), exits=set())
    pending = [((0, 0), (0, False, tuple((i, 0) for i in words)))]
    while pending:
        chapter, state = pending.pop()
        record = chapters[chapter]
        if state in record['inputs']:
            continue
        record['inputs'].add(state)
        block_id, sub = chapter
        section = program['blocks'][block_id]['subblocks'][sub]
        visits = route_exits(section, chapter, state, collected, record['mask'], record['edges'])
        for start, stop, dest, ending, after in visits:
            record['exits'].add((start, stop, dest, ending))
            if dest in chapters:
                # F1 clears low flags but preserves words. After the opening
                # allow sailing regardless of the fleet in the save.
                flags, ship, values = after
                pending.append((dest, (flags, bool(dest[0]) or ship, values)))
    return chapters


def opponent_fleet_load(code, start):
    """Return the first instruction after an unambiguous opponent fleet read."""
    address = code[start]
    if (address['op'] != 'address_indexed_record_field' or address['record_index_variable'] != BATTLE_OPPONENT
            or (address['group_id'], address['field_offset']) != PERSON_FLEET):
        return None
    pc = start + 1
    load = code[pc]
    # Common missions clear the destination word first. Skip only
    # immediate writes that leave the pointer intact.
    while (load['op'] == 'assign' and load['source']['kind'] == 'immediate'
           and load['destination']['kind'] == 'variable' and load['destination']['index'] != address['destination_variable']):
        pc += 1
        load = code[pc]
    if (load['op'] == 'assign' and load['width'] == 8 and load['destination']['kind'] == 'variable'
            and load['source'] == {'kind': 'indirect', 'index': address['destination_variable']}):
        return pc + 1, ('variable', load['destination']['index'])


def opponent_slot_edges(program, tables):
    """Compare A1 with an arbitrary fleet byte and a consistent active admiral.

    MAIN 0x150A7 puts the opponent in v60. Only specialize an immediate
    group 3 +44 load at dispatch. After combat (A2) the fleet may be 255.
    """
    slots = len(tables['8']['rows'])
    if not 0 < slots < 256:
        raise ValueError('Expected a fleet table indexed by a byte with 255 reserved')
    for i, block in enumerate(program['blocks']):
        for j, section in enumerate(block['subblocks']):
            for entry in section['entries']:
                if entry['key'][0] != 0xa1:
                    continue
                load = opponent_fleet_load(section['instructions'], entry['start'])
                if load is None:
                    continue
                pc, dest = load
                tail = dict(section, entries=[dict(entry, start=pc)])
                common = program['bank'] == BANKS[0]
                unrestricted = possible_edges(tail, common, tables, {dest: (0, 255)})
                active = possible_edges(tail, common, tables, {dest: (0, slots - 1)})
                yield (i, j), section['instructions'][entry['start']]['source_offset'], unrestricted - active


def timing_bases(section, unresolved):
    """Look for comparisons between the clock and a saved word or its copy."""
    ops = section['instructions']
    clocks = {op['destination']['index'] for op in ops if op['op'] == 'read_context'
              and op['field'] == 'time_period' and op['destination']['kind'] == 'variable'}
    copies = {(op['source']['index'], op['destination']['index']) for op in ops
              if op['op'] == 'assign' and op['source']['kind'] == op['destination']['kind'] == 'variable'}
    bases = set()
    for op in ops:
        if op['source_offset'] not in unresolved or op['op'] != 'jump_unless':
            continue
        if op['left']['kind'] == op['right']['kind'] == 'variable':
            for clock, bound in ((op['left'], op['right']), (op['right'], op['left'])):
                if clock['index'] in clocks:
                    bases.update(source for source, dest in copies if dest == bound['index'])
    return bases


def persistent_domain(program, tables, key):
    """Overapproximate this zero-initialized bank word across arbitrary complete dispatches."""
    bounds = (0, 0)
    while bounds != WORD:
        exits = {bounds}
        for block in program['blocks']:
            for section in block['subblocks']:
                possible_edges(section, True, tables, {key: bounds}, key, exits)
        expanded = min(lo for lo, _ in exits), max(hi for _, hi in exits)
        if expanded == bounds:
            break
        if expanded[1] - expanded[0] > 16:
            return WORD  # A large domain gives no cheap partition.
        bounds = expanded
    return bounds


def classify(directory, audit):
    result = {}
    tables = json.loads((directory / 'records.json').read_text(encoding='utf-8'))['groups']
    for bank in BANKS:
        program = json.loads((directory / f'{bank}.json').read_text(encoding='utf-8'))
        tier = persistent_domain(program, tables, GUILD_TIER) if bank == 'SNR0' else WORD
        missing = []
        for i, chapter in enumerate(program['blocks']):
            for j, section in enumerate(chapter['subblocks']):
                common = bank == 'SNR0'
                possible = possible_edges(section, common, tables)
                sites = audit[bank]['sites']
                unresolved = {offset for offset, side in possible if sites[str(offset)]['completed'][side] is None}
                if unresolved and tier != WORD:
                    partitioned = set()
                    for value in range(tier[0], tier[1] + 1):
                        partitioned.update(possible_edges(section, common, tables, {GUILD_TIER: (value, value)}))
                    possible.intersection_update(partitioned)
                for base in timing_bases(section, unresolved):
                    # Cover the entire initial word domain. Separate small deadlines so
                    # timing comparisons retain the correlation with derived deadlines.
                    bounds = [(n, n) for n in range(TIME[1] + 1)] + [(TIME[1] + 1, WORD[1])]
                    partitioned = set()
                    for interval in bounds:
                        partitioned.update(possible_edges(section, common, tables, {('variable', base): interval}))
                    possible.intersection_update(partitioned)
                for op in section['instructions']:
                    if op['op'] in ('choose_message_option', 'store_choice_flag'):
                        site = sites[str(op['source_offset'])]
                        for option, witness in enumerate(site['completed']):
                            if witness is None:
                                missing.append(dict(chapter=[i, j], offset=op['source_offset'], option=option,
                                                    status='needs_witness'))
                    if op['op'] != 'jump_unless':
                        continue
                    offset = op['source_offset']
                    site = audit[bank]['sites'][str(offset)]
                    for passed in (False, True):
                        excluded = (offset, passed) not in possible
                        if site['seen'][passed] and excluded:
                            raise ValueError(f'Observed edge excluded at {bank} {offset:#x}, outcome {passed}')
                        if site['completed'][passed] is None:
                            missing.append(dict(chapter=[i, j], offset=offset, passed=passed,
                                                status='excluded_by_script' if excluded else 'needs_witness'))
        result[bank] = missing
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('audit', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--programs', type=Path, default=ROOT / 'assets/generated/scenarios/programs')
    args = parser.parse_args()
    result = classify(args.programs, json.loads(args.audit.read_text(encoding='utf-8')))
    args.output.write_text(json.dumps(result, indent=2) + '\n', encoding='utf-8')
    for bank, rows in result.items():
        excluded = sum(row['status'] == 'excluded_by_script' for row in rows)
        print(f'{bank}: {excluded} excluded by script, {len(rows) - excluded} need a witness')
