"""Decode the opening fleets and their first itineraries from DATA1."""

from collections import deque
import struct

from import_opening import FIRST_NAME_RECORD, NAME_RECORD_SIZE

# MAIN 0x9EE8 and 0x1F0A2 address ten nine-byte ship slots after the header.
SHIP = struct.Struct('<H7B')
SLOTS = 10
HEADER = 43
FLEET_SIZE = HEADER + SLOTS * SHIP.size
FLEETS = 0x2ebe - 0xcec
CAPTAINS = 0x12fe - 0xcec
NODE = struct.Struct('<HH4H4B')
NO_EDGE = 0xffff


def route_graph(raw, count_record, width, height):
    # MAIN 0x1A7A6 reads DATA1 entry 5 into DS:C022. Entry 4 contains
    # nonzero records beyond this count that 0x2787B never visits.
    if len(count_record) != 2:
        raise ValueError('Invalid sea route count record')
    count, = struct.unpack('<H', count_record)
    if not count or len(raw) % NODE.size or count * NODE.size > len(raw):
        raise ValueError('Invalid sea route table extent')
    nodes = list(NODE.iter_unpack(raw[:count * NODE.size]))
    for row in nodes:
        if row[0] >= width or row[1] >= height:
            raise ValueError('Sea route node lies outside the chart')
        for neighbor, weight in zip(row[2:6], row[6:]):
            if neighbor != NO_EDGE and (neighbor >= len(nodes) or not weight):
                raise ValueError('Invalid sea route edge')
    return nodes


def itinerary(nodes, start, destination, width):
    def nearest(point):
        def squared(i):
            x, y = nodes[i][:2]
            dx = abs(point[0] - x)
            return min(dx, width - dx) ** 2 + (point[1] - y) ** 2
        return min(reversed(range(len(nodes))), key=squared)

    # Retain the original cache's full list for saves indexed into it. New
    # voyages refill the four slots at runtime in fleet_course.gd.
    # MAIN 0x27952 expands from the goal. The first discovery of the start
    # ends the search after that node's four edges. Reconstruct in slot order.
    first, goal = nearest(start), nearest(destination)
    queue = deque([goal])
    cost, parents = {goal: 0}, {goal: set()}
    while first not in cost and queue:
        here = queue.popleft()
        for other, weight in zip(nodes[here][2:6], nodes[here][6:]):
            if other == NO_EDGE or other in parents[here] or here not in nodes[other][2:6]:
                continue
            total = cost[here] + weight
            if other not in cost:
                queue.append(other)
                cost[other], parents[other] = total, set()
            parents[other].add(here)
            cost[other] = min(cost[other], total)
    current = first
    route = [nodes[current][:2]]
    while current != goal:
        for other, weight in zip(nodes[current][2:6], nodes[current][6:]):
            if other in parents.get(current, ()) and cost[other] + weight == cost[current]:
                break
        else:
            raise ValueError(f'Cannot reconstruct opening course {first} to {goal}')
        route.append(nodes[other][:2])
        current = other
    if route[-1] != destination:
        route.append(destination)
    return route


def opening_fleets(template, graph, names, width):
    fleets = {}
    # MAIN 0x16EC3 scans 70 records. Opening order zero is the return voyage.
    for slot in range(70):
        pos = FLEETS + slot * FLEET_SIZE
        flags, admiral = template[pos + 41:pos + 43]
        if flags & 16:
            continue
        person = CAPTAINS + admiral * NAME_RECORD_SIZE
        if (flags & 1 and template[person + 44] != slot) or template[pos + 27] != 0:
            raise ValueError('Unsupported opening fleet order or admiral assignment')
        name = []
        for field, size in [(0, 13), (13, 13)]:
            original = template[person + field:person + field + size].split(b'\0')[0].decode('cp932')
            name.append(names.get(FIRST_NAME_RECORD + admiral * NAME_RECORD_SIZE + field, original))
        ships = []
        slots = SHIP.iter_unpack(template[pos + HEADER:pos + FLEET_SIZE])
        for slot_id, (crew, hull, max_hull, turning, drive, guns, design, status) in enumerate(slots):
            if status & 0x30 != 0x10:
                continue
            record = 0x58da - 0xcec + 22 * design
            type_id = template[record + 15]
            ships.append(dict(slot=slot_id, type_id=type_id, crew=crew, hull=hull, max_hull=max_hull, turning=turning,
                              crew_capacity=struct.unpack_from('<H', template, record + 18)[0],
                              hold=struct.unpack_from('<H', template, record + 20)[0],
                              drive=drive, guns=guns, gun_type=status & 7, sail_only=bool(template[record + 16] & 16)))
        start = struct.unpack_from('<HH', template, pos)
        destination = struct.unpack_from('<HH', template, pos + 4)
        if flags & 1 and not ships:
            raise ValueError('Active opening fleet has no ships')
        # MAIN 0x14665 increments the opposing fleet's header word before scaling it.
        gold_units = struct.unpack_from('<H', template, pos + 0x24)[0]
        fleets[str(slot)] = dict(flags=flags, fleet_status=template[pos + 40], route_cursor=struct.unpack_from('<H', template, pos + 12)[0],
                                 home_port=template[pos + 38], destination=destination, prize_item=template[pos + 29],
                                 cargo_type=template[pos + 33], cargo_quantity=struct.unpack_from('<H', template, pos + 34)[0],
                                 prize_gold=((gold_units + 1) & 0xffff) * 100, admiral=admiral, name='・'.join(filter(None, name)), nation=slot // 10,
                                 skill=template[person + 29], level=template[person + 36], order=template[pos + 27],
                                 return_port=template[pos + 28], position=start, fraction=list(template[pos + 24:pos + 26]), heading=template[pos + 26],
                                 course=itinerary(graph, start, destination, width) if flags & 1 else [], ships=ships)
    return fleets
