extends RefCounted

const Course := preload("res://src/fleet_course.gd")
const Diplomacy := preload("res://src/naval_diplomacy.gd")
const FleetRandom := preload("res://src/game_random.gd")
const Trade := preload("res://src/fleet_trade.gd")
const Records := preload("res://src/scenario_records.gd")
const PORT_ORDERS := [0, 1, 2, 9]
const CONDITION := ["hull", "max_hull", "drive", "turning"]
const FIGUREHEADS := 10 # MAIN 0x30925..0x3096A and DS:090E.
const ACTIVE_FLAG := 1 # Fleet header +41 in DATA1.
const SCENARIO_FLAG := 0x40 # Scenario-controlled orders in the same byte.
const RETRY_DAYS := 5 # MAIN 0x37D31, 0x37DDD.
const NO_ADMIRAL := 0xff # MAIN 0x14071 releases the admiral at header +42.
# MAIN 0x283A9 tries these twelve coastal offsets in this order.
const APPROACHES := [Vector2i(0,-2), Vector2i(0,2), Vector2i(2,0), Vector2i(-2,0),
		Vector2i(-1,-2), Vector2i(1,-2), Vector2i(2,-1), Vector2i(2,1),
		Vector2i(-1,2), Vector2i(1,2), Vector2i(-2,-1), Vector2i(-2,1)]


static func active(state: Dictionary, fleet: Dictionary = {}) -> bool:
	return state.get("admiral", fleet.get("admiral")) != NO_ADMIRAL and _enabled(state, fleet)


static func _enabled(state: Dictionary, fleet: Dictionary) -> bool:
	if not int(state.get("flags", fleet.get("flags", ACTIVE_FLAG))) & ACTIVE_FLAG:
		return false
	# The protagonist templates have no ships in DATA1. A scenario can
	# reactivate them after a battle, and may clear bit 6 on the return trip.
	return not state.has("ships") or (state.ships is Dictionary and (
			not state.ships.is_empty() or (fleet.has("ships") and fleet.ships.is_empty())))


static func surviving_ships(fleet: Dictionary, state: Dictionary) -> Array:
	if not state.has("ships"):
		return fleet.ships
	var ships := []
	for template in fleet.ships:
		var slot := str(int(template.slot))
		if state.ships.has(slot):
			var ship: Dictionary = template.duplicate()
			ship.merge(state.ships[slot], true)
			ships.append(ship)
	return ships


static func valid_condition(value: Variant, design: Dictionary) -> bool:
	if not value is Dictionary:
		return false
	var starting_hull := int(design.get("hull", design.max_hull))
	for key in CONDITION:
		var n = value.get(key)
		var limit := maxi(starting_hull, int(design.max_hull)) if key == "hull" else int(design[key])
		if typeof(n) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(n) or n != floor(n) or n < 0 or n > limit:
			return false
	if value.hull <= 0 or value.max_hull <= 0:
		return false
	if value.hull <= value.max_hull:
		return true
	# DATA1 includes ships commissioned above their repair limit. A hit caps
	# hull at the old limit before it can lower that limit by one.
	return starting_hull > design.max_hull and (
			(value.hull == starting_hull and value.max_hull == design.max_hull)
			or (value.hull == value.max_hull + 1 and value.hull <= design.max_hull))


static func initial(fleet: Dictionary) -> Dictionary:
	var state := {"x": int(fleet.position[0]), "y": int(fleet.position[1]), "fx": int(fleet.fraction[0]),
			"fy": int(fleet.fraction[1]), "leg": 0, "error": 0, "new_leg": true, "heading": int(fleet.heading)}
	if fleet.get("flags", ACTIVE_FLAG) != ACTIVE_FLAG:
		state.flags = int(fleet.flags)
	return state


@warning_ignore_start("integer_division")
static func local_window(player: Dictionary, cell: int, dimensions: Vector2i) -> Rect2i:
	# MAIN 0x35E09 selects three 24-cell blocks per axis in the current strip.
	var block := cell / 3
	var strip := dimensions.x / 3
	var strip_x := int(player.x) / strip * strip
	var x := clampi((int(player.x) - strip_x) / block - 1, 0, strip / block - 3)
	var y := clampi(int(player.y) / block - 1, 0, dimensions.y / block - 3)
	return Rect2i(strip_x + x * block, y * block, cell, cell)


static func _speed(ocean, fleet: Dictionary, player: Dictionary, heading: int, ships: Array) -> int:
	var strength := int(player.wind) & 7
	var diff := absi((int(player.wind) >> 3 & 7) - heading)
	var slowest := 255
	var all_sail := true
	for ship in ships:
		var rig := int(ocean.world.ship_types[int(ship.type_id)].rig)
		var speed: int = int(ocean.world.wind_factor[diff][rig]) * int(ship.drive) * strength / 150
		speed = mini(30, speed + int(fleet.level) * speed / 10)
		speed = mini(40, int(fleet.skill) * speed / 75)
		if diff >= 3 and diff <= 5:
			speed = speed * int(ship.turning) / 100
		slowest = mini(slowest, speed)
		all_sail = all_sail and ship.sail_only
	if strength == 0 and all_sail:
		return 0
	slowest = maxi(2, slowest)
	var current := int(player.current) & 7
	match absi((int(player.current) >> 3 & 7) - heading):
		0, 1, 7: return mini(40, slowest + current)
		3, 4, 5: return maxi(1, slowest - current)
	return slowest


static func _direction(state: Dictionary, delta: Vector2i) -> Vector2i:
	var span := delta.abs()
	if state.new_leg:
		state.error = -(span.x / 2)
		state.new_leg = false
	state.error += mini(span.x, span.y)
	var dir := delta.sign()
	if state.error >= 0:
		state.error -= maxi(span.x, span.y)
	elif span.x > span.y:
		dir.y = 0
	else:
		dir.x = 0
	return dir
@warning_ignore_restore("integer_division")


static func _arrive(ocean, state: Dictionary, fleet: Dictionary, story: Dictionary) -> void:
	# MAIN 0x1E4C7 resolves return order zero through the port in header +28.
	if int(state.get("order", fleet.order)) not in PORT_ORDERS:
		# A patrol or pursuit remains at sea on reaching its destination.
		state.leg = maxi(0, state.get("course", fleet.course).size() - 1)
		state.new_leg = true
		return
	var home: Array = ocean.world.ports[int(state.get("target", fleet.return_port))].position
	state.x = int(home[0])
	state.y = int(home[1])
	state.leg = state.get("course", fleet.course).size()
	state.new_leg = true
	if int(state.get("order", fleet.order)) != 9 and ocean.world.has("national_rules"):
		_start_port_wait(story, state)


static func _start_port_wait(story: Dictionary, state: Dictionary) -> void:
	var rng := FleetRandom.new(int(state.get("dispatch_seed", story.get("voyage", {}).get("weather_seed", story.time))))
	state.port_wait = 7 + rng.below(8) # MAIN 0x1E524 draws 8..15 and ticks once on arrival.
	state.dispatch_seed = rng.state


static func approach(ocean, point: Vector2i) -> Vector2i:
	for offset: Vector2i in APPROACHES:
		var coast := point + offset
		if ocean.can_sail_at(coast):
			return Vector2i(posmod(coast.x, ocean.dimensions.x), coast.y)
	return Vector2i(-1, -1)


# MAIN 0x37C10 limits departures by national fleet slot, while 0x3803E
# takes a nibble from the country's policy word for the same slot group.
static func _dispatch_group(slot: int) -> Vector2i:
	match slot % 10:
		1, 2, 3, 4: return Vector2i(1, 4)
		5, 6: return Vector2i(5, 6)
	return Vector2i(7, 9)


static func _policy(world: Dictionary, story: Dictionary, home: int) -> int:
	return int(story.get("record_overrides", {}).get(Records.COUNTRY_POLICY % home, world.nations[home].policy))


static func _target_slot(world: Dictionary, story: Dictionary, home: int, order: int, rng: FleetRandom) -> int:
	# MAIN 0x37EDE..0x37FD5. Target 7 substitutes the player's nation
	# before the policy selects a fleet. A negative slot requests the player.
	if order == 8:
		return home * 10 + 1 + rng.below(4)
	if order == 4:
		return -1
	var faction := Diplomacy.target_nation(world, story, home)
	match _policy(world, story, home):
		3, 7: return -1
		4, 8:
			if int(story.get("rank", 0)) > 2:
				return faction * 10 + rng.below(5)
			return faction * 10 + 1 + rng.below(4)
		5: return faction * 10 + 5 + rng.below(2)
		6: return 61 + rng.below(9)
	return -1


# MAIN 0x380DE and 0x1C5FD restore the hull byte even on opening
# ships that started above their repair limit, then sum surviving hulls.
@warning_ignore("integer_division")
static func _repair(fleet: Dictionary, state: Dictionary) -> void:
	var ships: Array = surviving_ships(fleet, state)
	var total := 0
	var changed := false
	for ship in ships:
		total += int(ship.max_hull)
		changed = changed or ship.hull != ship.max_hull
	if changed:
		state.ships = {}
		for ship in ships:
			var saved := {"crew": int(ship.crew)}
			for key in CONDITION:
				saved[key] = int(ship[key])
			saved.hull = saved.max_hull
			state.ships[str(int(ship.slot))] = saved
	state.fleet_status = ((total + 4) / 5) & 255


static func _port_dispatch(ocean, story: Dictionary, slot: int, fleet: Dictionary, state: Dictionary, street: String) -> void:
	if not ocean.world.has("national_rules"):
		return
	var home := int(fleet.nation)
	var nation: Dictionary = ocean.world.nations[home]
	var previous := int(state.get("order", fleet.order))
	if previous == 9:
		return # The original order-nine port handler returns immediately.
	if not state.has("port_wait"):
		_start_port_wait(story, state) # A fleet moored in an earlier save.
		return
	state.port_wait -= 1
	if state.port_wait > 0:
		return
	var rng := FleetRandom.new(int(state.dispatch_seed))
	if previous == 0:
		_repair(fleet, state)
	Trade.settle(ocean.world, story, slot, state, rng)
	state.dispatch_seed = rng.state
	# 0x382EA / 0x38415 switch to return duty before checking the
	# departure quota. Keep the physical berth while waiting for a slot.
	var target := int(state.get("home_port", fleet.home_port))
	if previous in [1, 2]:
		var berth := int(state.get("target", fleet.return_port))
		if berth != target:
			state.berth = berth
		state.order = 0
		state.target = target
	var group := _dispatch_group(slot)
	var sailing := 0
	for member in range(group.x, group.y + 1):
		var key := str(slot - slot % 10 + member)
		var design: Dictionary = ocean.world.fleets[key]
		var other: Dictionary = story.traffic.get(key, initial(design))
		if active(other, design) and other.leg < other.get("course", design.course).size():
			sailing += 1
	if sailing >= (2 if group.x == 1 else 1) and not int(state.get("flags", fleet.flags)) & SCENARIO_FLAG:
		state.port_wait = RETRY_DAYS
		return
	var at := Vector2i(state.x, state.y)
	var order := 0
	if previous == 0 and int(state.get("target", fleet.return_port)) == int(nation.capital):
		var shift := 8 if group.x == 1 else (4 if group.x == 5 else 0)
		var policy := _policy(ocean.world, story, home)
		order = (int(ocean.world.national_rules.dispatch_orders[policy]) >> shift) & 15
	if order in [1, 2]:
		target = int(story.get("record_overrides", {}).get(Records.COUNTRY_PORT % home, nation.dispatch_port))
	var destination: Array = ocean.world.ports[target].position
	if order not in PORT_ORDERS:
		var target_slot := _target_slot(ocean.world, story, int(fleet.nation), order, rng)
		var design: Dictionary = ocean.world.fleets.get(str(target_slot), {})
		var other: Dictionary = story.traffic.get(str(target_slot), {})
		var captain := int(story.flagship.captain_id)
		if target_slot == -1 or int(other.get("admiral", design.get("admiral", -1))) == captain:
			target = captain
			if story.has("voyage"):
				destination = [story.voyage.x, story.voyage.y]
			else:
				destination = ocean.harbor(street).get("position", [])
				if destination.is_empty():
					state.port_wait = RETRY_DAYS
					return
		elif not design.is_empty() and active(story.traffic.get(str(target_slot), initial(design)), design):
			target = int(other.get("admiral", design.admiral))
			destination = [other.get("x", design.position[0]), other.get("y", design.position[1])]
		else:
			order = 0 # 0x37DED falls back to the fleet's own port.
			target = int(state.get("home_port", fleet.home_port))
	state.dispatch_seed = rng.state
	var coast := approach(ocean, at)
	if coast.x < 0:
		state.port_wait = RETRY_DAYS
		return
	var course := Course.plot(ocean.world, coast, Vector2i(destination[0], destination[1]))
	if course.is_empty():
		state.port_wait = RETRY_DAYS
		return
	state.merge({"x": coast.x, "y": coast.y, "destination_x": int(destination[0]), "destination_y": int(destination[1]),
			"route_cursor": 0x4000, "order": order, "target": target, "course": course, "leg": 0,
			"new_leg": true, "error": 0}, true)
	state.erase("port_wait")
	state.erase("berth")


static func _follow(ocean, story: Dictionary, fleet: Dictionary, state: Dictionary, street: String) -> void:
	var order := int(state.get("order", fleet.order))
	if not state.has("dispatch_seed") or order not in [4, 5, 6, 8]:
		return
	var target := int(state.target)
	var destination: Array = []
	if target == int(story.flagship.captain_id):
		destination = [story.voyage.x, story.voyage.y] if story.has("voyage") else ocean.harbor(street).get("position", [])
	else:
		for id in ocean.world.fleets:
			var design: Dictionary = ocean.world.fleets[id]
			var other: Dictionary = story.traffic.get(id, {})
			if int(other.get("admiral", design.admiral)) != target:
				continue
			if active(story.traffic.get(id, initial(design)), design) and (order == 8 or not other.has("port_wait")):
				destination = [other.get("x", design.position[0]), other.get("y", design.position[1])]
			break
	if destination.is_empty():
		order = 0
		target = int(state.get("home_port", fleet.home_port))
		destination = ocean.world.ports[target].position
	if destination == [state.destination_x, state.destination_y] and order == state.order:
		return
	var course := Course.plot(ocean.world, Vector2i(state.x, state.y), Vector2i(destination[0], destination[1]))
	if not course.is_empty():
		state.merge({"order": order, "target": target, "destination_x": int(destination[0]), "destination_y": int(destination[1]),
				"course": course, "leg": 0, "error": 0, "new_leg": true}, true)


# MAIN 0x1F673 assigns one distant slot per period. A waypoint outside the
# local window is traversed in one update. An inbound ship enters at its edge.
@warning_ignore_start("integer_division")
static func advance_distant(ocean, story: Dictionary, slot: int, window: Rect2i, street := "") -> void:
	var id := str(slot)
	if not ocean.world.fleets.has(id):
		return
	var fleet: Dictionary = ocean.world.fleets[id]
	var state: Dictionary = story.traffic[id] if story.traffic.has(id) else initial(fleet)
	var here := Vector2i(state.x, state.y)
	if not active(state, fleet):
		return
	if state.leg >= state.get("course", fleet.course).size():
		_port_dispatch(ocean, story, slot, fleet, state, street)
		if state.has("dispatch_seed"):
			story.traffic[id] = state
		return
	_follow(ocean, story, fleet, state, street)
	if window.has_point(here):
		return
	while state.leg < state.get("course", fleet.course).size():
		var pair: Array = state.get("course", fleet.course)[int(state.leg)]
		var target := Vector2i(pair[0], pair[1])
		if target == here:
			state.leg += 1
			continue
		var next := target
		if not ocean.can_sail_at(target) and int(state.get("order", fleet.order)) not in PORT_ORDERS:
			next = approach(ocean, target)
			if next.x < 0:
				return
			target = next
		if window.has_point(target):
			# 0x1E53A clips x then y, leaving room for the two-cell hull.
			var width: int = ocean.dimensions.x
			here.x = target.x + wrapi(here.x - target.x, -width / 2, width / 2)
			next = here
			for axis in [0, 1]:
				var across: int = 1 - axis
				if next[axis] >= window.position[axis] and next[axis] < window.end[axis]:
					continue
				var edge: int = window.position[axis] if next[axis] < window.position[axis] else window.end[axis] - 2
				next[across] += (target[across] - next[across]) * (edge - next[axis]) / (target[axis] - next[axis])
				next[axis] = edge
				if window.has_point(next) and not ocean.can_sail_at(next):
					for v in range(window.position[across], window.end[across] - 1):
						next[across] = v
						if ocean.can_sail_at(next):
							break
			if not ocean.can_sail_at(next):
				return
		state.x = next.x
		state.y = next.y
		state.new_leg = true
		if next == target:
			state.leg += 1
		break
	if state.leg == state.get("course", fleet.course).size():
		_arrive(ocean, state, fleet, story)
	story.traffic[id] = state
@warning_ignore_restore("integer_division")


static func advance(ocean, story: Dictionary, periods_per_day: int) -> String:
	if not story.has("traffic"):
		story.traffic = {}
	var player: Dictionary = story.voyage
	var window := local_window(player, ocean.world.climate_cell, ocean.dimensions)
	var attacker := ""
	var due := int(story.time) % periods_per_day
	var arrived_on_schedule := false
	for id in ocean.world.fleets:
		var fleet: Dictionary = ocean.world.fleets[id]
		var state: Dictionary = story.traffic[id] if story.traffic.has(id) else initial(fleet)
		var position := Vector2i(state.x, state.y)
		if not active(state, fleet) or not window.has_point(position) or state.leg >= state.get("course", fleet.course).size():
			continue
		story.traffic[id] = state
		var order := int(state.get("order", fleet.order))
		var chasing: bool = order in [5, 6, 7, 8, 10] and int(state.get("target", fleet.return_port)) == story.flagship.captain_id
		if order == 4 or chasing:
			var target := Vector2i(player.x, player.y)
			if target == position and (order == 4 or order in [5, 6, 7]):
				var period := int(story.time) % periods_per_day
				if order == 4:
					state.order = 5
					state.target = int(story.flagship.captain_id)
				# MAIN 0x1EEDF requires the same cell. 0x1EB3F admits 06:00..17:40.
				if period >= 18 and period < 54:
					if int(state.get("flags", fleet.flags)) & SCENARIO_FLAG or int(story.get("rank", 0)) > 0:
						if attacker.is_empty():
							attacker = id
					else:
						var home_port := int(state.get("home_port", fleet.home_port))
						var home: Array = ocean.world.ports[home_port].position
						var course := Course.plot(ocean.world, position, Vector2i(home[0], home[1]))
						if course.is_empty():
							continue
						state.order = 0
						state.target = home_port
						state.course = course
						state.leg = 0
						state.new_leg = true
				continue
			if chasing and (state.get("destination_x") != target.x or state.get("destination_y") != target.y):
				var course := Course.plot(ocean.world, position, target)
				if course.is_empty():
					continue
				state.destination_x = target.x
				state.destination_y = target.y
				state.course = course
				state.leg = 0
				state.new_leg = true
		while state.leg < state.get("course", fleet.course).size():
			var point: Array = state.get("course", fleet.course)[int(state.leg)]
			var target := Vector2i(point[0], point[1])
			if state.leg == state.get("course", fleet.course).size() - 1 and not ocean.can_sail_at(target):
				for offset: Vector2i in APPROACHES:
					if ocean.can_sail_at(target + offset):
						target += offset
						break
			if position == target:
				state.leg += 1
				state.new_leg = true
				if state.leg == state.get("course", fleet.course).size():
					_arrive(ocean, state, fleet, story)
					arrived_on_schedule = arrived_on_schedule or (int(id) == due and state.has("port_wait"))
					break
				continue
			var delta := target - position
			var width: int = ocean.dimensions.x
			delta.x = wrapi(delta.x, -floori(width / 2.0), ceili(width / 2.0))
			var heading: int = ocean.HEADINGS.find(_direction(state, delta))
			state.heading = heading
			var speed := _speed(ocean, fleet, player, heading, surviving_ships(fleet, state))
			for turn in [0, 1, -1]:
				var velocity: Vector2i = ocean.HEADINGS[posmod(heading + turn, 8)] * speed
				var frac := Vector2i(state.fx, state.fy) + velocity
				var unit: int = ocean.FRACTIONS
				var next := position + Vector2i(floori(float(frac.x) / unit), floori(float(frac.y) / unit))
				if ocean.can_sail_at(next):
					state.x = posmod(next.x, width)
					state.y = next.y
					state.fx = posmod(frac.x, unit)
					state.fy = posmod(frac.y, unit)
					break
			break

	if not arrived_on_schedule:
		advance_distant(ocean, story, due, window)
	return attacker


static func contacts(world: Dictionary, story: Dictionary) -> Array:
	var ids := []
	var states: Dictionary = story.get("traffic", {})
	for id in world.fleets:
		var fleet: Dictionary = world.fleets[id]
		var state: Dictionary = states[id] if states.has(id) else initial(fleet)
		# MAIN 0x16EC3 lists enabled admirals at sea without counting ships.
		if (active(state, fleet) and state.leg < state.get("course", fleet.course).size()
				and int(state.get("admiral", fleet.admiral)) != story.flagship.captain_id
				and absi(int(state.x) - int(story.voyage.x)) <= 2 and absi(int(state.y) - int(story.voyage.y)) <= 2):
			ids.append(id)
	ids.sort_custom(func(a, b): return int(a) < int(b))
	return ids


static func _within(value: Variant, limit: int) -> bool:
	return typeof(value) in [TYPE_FLOAT, TYPE_INT] and value >= 0 and value < limit and value == floor(value)


static func valid(ocean, states: Variant) -> bool:
	if not states is Dictionary:
		return false
	for id in states:
		if not ocean.world.fleets.has(id) or not states[id] is Dictionary:
			return false
		var state: Dictionary = states[id]
		var fleet: Dictionary = ocean.world.fleets[id]
		if state.has("course"):
			if not ocean.world.get("route_nodes") is Array or not state.course is Array or state.course.is_empty() or state.course.size() > ocean.world.route_nodes.size() + 1:
				return false
			for point in state.course:
				if (not point is Array or point.size() != 2 or not _within(point[0], ocean.dimensions.x)
						or not _within(point[1], ocean.dimensions.y)):
					return false
		if state.has("flags") and (not _within(state.flags, 256) or (int(state.flags) & ~(ACTIVE_FLAG | SCENARIO_FLAG)) != 0):
			return false
		var limits := {"x": ocean.dimensions.x, "y": ocean.dimensions.y, "fx": ocean.FRACTIONS,
				"fy": ocean.FRACTIONS, "leg": state.get("course", fleet.course).size() + 1, "heading": 8}
		for key in limits:
			var value = state.get(key)
			if typeof(value) not in [TYPE_INT, TYPE_FLOAT] or value != floor(value) or value < 0 or value >= limits[key]:
				return false
		var err = state.get("error")
		if (not state.get("new_leg") is bool or typeof(err) not in [TYPE_INT, TYPE_FLOAT]
				or err != floor(err) or absi(int(err)) > maxi(ocean.dimensions.x, ocean.dimensions.y)):
			return false
		var field_limits := {"target": 256, "order": 11, "admiral": 256, "home_port": ocean.world.get("ports", []).size(),
				"fleet_status": 256, "route_cursor": 65536, "cargo_type": 256, "cargo_quantity": 65536,
				"gold_units": 65536, "destination_x": ocean.dimensions.x, "destination_y": ocean.dimensions.y}
		for field in field_limits:
			if state.has(field) and not _within(state[field], field_limits[field]):
				return false
		if state.has("dispatch_seed") and not _within(state.dispatch_seed, 0x100000000):
			return false
		if state.has("port_wait") and (not _within(state.port_wait, 16) or state.port_wait == 0 or not state.has("dispatch_seed") or state.leg != state.get("course", fleet.course).size()):
			return false
		if state.has("berth") and (not _within(state.berth, ocean.world.ports.size()) or state.get("order") != 0
				or state.get("target") != state.get("home_port", fleet.home_port) or state.get("port_wait", 16) > RETRY_DAYS):
			return false
		if state.has("prize_items"):
			if not state.prize_items is Array or state.prize_items.size() != Trade.ITEM_SLOTS:
				return false
			for item in state.prize_items:
				if item != 255 and (not _within(item, Trade.FIRST_ITEM + Trade.ITEM_COUNT) or item < Trade.FIRST_ITEM):
					return false
		if state.has("ships"):
			if not state.ships is Dictionary:
				return false
			var found := 0
			for ship in fleet.ships:
				var slot := str(int(ship.slot))
				if not state.ships.has(slot):
					continue
				var saved = state.ships[slot]
				if not valid_condition(saved, ship) or saved.size() != CONDITION.size() + 1:
					return false
				var crew = saved.get("crew")
				if typeof(crew) not in [TYPE_INT, TYPE_FLOAT] or crew != floor(crew) or crew <= 0 or crew > ship.crew:
					return false
				found += 1
			if found != state.ships.size():
				return false
		if not _enabled(state, fleet):
			continue
		if int(state.get("order", fleet.order)) in PORT_ORDERS and int(state.get("target", fleet.return_port)) >= ocean.world.ports.size():
			return false
		# SNR2 3062..3083 restores a return order even if the admiral was
		# released. Validate the port and position but keep the slot vacant.
		var recalled: bool = (state.get("admiral") == NO_ADMIRAL and state.get("flags") == ACTIVE_FLAG
				and state.get("order") == 0 and fleet.ships.is_empty() and state.get("ships") == {})
		if not recalled and not _within(state.get("admiral", fleet.admiral), 120): # DATA1 sailor table.
			return false
		if state.leg == state.get("course", fleet.course).size():
			if int(state.get("order", fleet.order)) not in PORT_ORDERS:
				return false
			var home: Array = ocean.world.ports[int(state.get("berth", state.get("target", fleet.return_port)))].position
			if state.x != home[0] or state.y != home[1]:
				return false
		elif not ocean.can_sail_at(Vector2i(state.x, state.y)):
			return false
	return true


# MAIN 0x2F7D3..0x2F836 limits a replacement layout by group 11.
# The factory plans for types 18 and 22 exceed the refit crew limit.
static func layout_limits(type_id: int) -> Dictionary:
	return {"crew": int(Records.initial([11, type_id, 4], 8, -1)) * 10,
			"mounts": int(Records.initial([11, type_id, 8], 8, -1)),
			"price": int(Records.initial([11, type_id, 10], 16, -1))}


static func hold_size(spec: Dictionary, layout: Variant) -> int:
	if not layout is Dictionary or layout.size() != 2 or not layout.has_all(["crew", "mounts"]):
		return -1
	var limits := layout_limits(spec.type_id)
	if (not _within(layout.crew, limits.crew + 1) or layout.crew < spec.minimum_crew
			or not _within(layout.mounts, limits.mounts + 1)):
		return -1
	return int(spec.capacity) - int(layout.crew) - int(layout.mounts)


# MAIN 0x30276 applies the chosen material to group 11's design hull.
@warning_ignore("integer_division")
static func built_hull(design: Dictionary, material: int) -> int:
	return mini(100, (8 + material) * int(design.design_hull) / 10)


static func design(world: Dictionary, ship: Dictionary) -> Dictionary:
	if not _within(ship.get("figurehead", 0), FIGUREHEADS + 1):
		return {}
	var spec := {}
	if ship.has("type_id") and not ship.has("source_fleet"):
		var id = ship.type_id
		if typeof(id) not in [TYPE_FLOAT, TYPE_INT] or id != floor(id) or id < 0 or id >= world.ship_types.size():
			return {}
		spec = world.ship_types[int(id)].duplicate()
		spec.merge({"type_id": int(id), "guns": 0, "gun_type": 0, "hull": spec.commissioned_hull, "max_hull": spec.commissioned_hull})
		if ship.has("material"):
			if not _within(ship.material, world.shipyard.materials.size()):
				return {}
			spec.max_hull = built_hull(spec, int(ship.material))
			spec.hull = spec.max_hull
		# SNR3 0/2 sets both hull bytes above the standard design in Seville.
		# Keep those limits separate from the ship's current damage.
		if ship.has("scripted_hull") or ship.has("scripted_max_hull"):
			if (not _within(ship.get("scripted_max_hull"), 256) or not _within(ship.get("scripted_hull"), int(ship.scripted_max_hull) + 1)
					or ship.scripted_hull == 0):
				return {}
			spec.hull = int(ship.scripted_hull)
			spec.max_hull = int(ship.scripted_max_hull)
	else:
		if ship.has("scripted_hull") or ship.has("scripted_max_hull") or ship.has("material"):
			return {} # Captured ships use the hull limits of their fleet template.
		var fleet: Dictionary = world.fleets.get(ship.get("source_fleet", ""), {})
		for unit in fleet.get("ships", []):
			if unit.slot == ship.get("source_slot"):
				spec = world.ship_types[int(unit.type_id)].duplicate()
				spec.merge(unit, true)
				break
	if spec.is_empty():
		return {}
	if ship.has("guns"):
		spec.guns = int(ship.guns)
		spec.gun_type = int(ship.gun_type)
	if ship.has("layout"):
		var hold := hold_size(spec, ship.layout)
		if hold < 0 or (not ship.has("captain_id") and spec.guns > ship.layout.mounts):
			return {}
		spec.hold = hold
		spec.crew_capacity = int(ship.layout.crew)
	return spec
