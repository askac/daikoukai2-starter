extends RefCounted

enum Tracking { NEARBY, SCHEDULED, ARRIVAL }

const Supplies := preload("res://src/ship_stores.gd")
const Replacements := preload("res://src/fleet_replacements.gd")
const Encounter := preload("res://src/fleet_encounter.gd")
const FLEETS_PER_NATION := 10 # MAIN 0x1E80D and 0x37C1B, group 8 slots.
const Course := preload("res://src/fleet_course.gd")
const Diplomacy := preload("res://src/naval_diplomacy.gd")
const FleetRandom := preload("res://src/game_random.gd")
const Trade := preload("res://src/fleet_trade.gd")
const Records := preload("res://src/scenario_records.gd")
const PORT_ORDERS := [0, 1, 2, 9]
const STRATEGIC_ROUTE := 0x4000 # MAIN 0x37D9D, rebuild from the node table.
const DIRECT_ROUTE := 0x6000 # MAIN 0x1F457, steer to the recorded position.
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


static func snapshot(ship: Dictionary) -> Dictionary:
	var saved := {"crew": int(ship.crew)}
	for key in CONDITION:
		saved[key] = int(ship[key])
	if ship.has("stock"):
		saved.stock = ship.stock
	return saved


static func _template(fleet: Dictionary, slot: int, saved: Dictionary) -> Dictionary:
	if saved.has("stock"):
		return Replacements.ship(slot, saved.stock)
	for unit in fleet.ships:
		if unit.slot == slot:
			return unit
	return {}


static func surviving_ships(fleet: Dictionary, state: Dictionary) -> Array:
	if not state.has("ships"):
		return fleet.ships
	var ships := []
	var slots: Array = state.ships.keys()
	slots.sort() # Group 8 has single-digit slots, independent of save order.
	for key in slots:
		var ship := _template(fleet, int(key), state.ships[key]).duplicate()
		ship.merge(state.ships[key], true)
		ships.append(ship)
	return ships


static func valid_condition(value: Variant, design: Dictionary, allow_zero_hull := false) -> bool:
	if not value is Dictionary:
		return false
	var starting_hull := int(design.get("hull", design.max_hull))
	for key in CONDITION:
		var n = value.get(key)
		var limit := maxi(starting_hull, int(design.max_hull)) if key == "hull" else int(design[key])
		if typeof(n) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(n) or n != floor(n) or n < 0 or n > limit:
			return false
	if (value.hull == 0 and not allow_zero_hull) or value.max_hull <= 0:
		return false
	if value.hull <= value.max_hull:
		return true
	# DATA1 includes ships commissioned above their repair limit. Player combat caps
	# hull at the old limit before it can lower that limit by one.
	# Fleet exchanges at 0x1ECAC can leave an intermediate hull above it.
	return starting_hull > design.max_hull and (
			(value.hull <= starting_hull and value.max_hull == design.max_hull)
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


static func _speed(ocean, story: Dictionary, admiral: int, heading: int, ships: Array) -> int:
	var player: Dictionary = story.voyage
	var id := str(admiral)
	var base := Encounter.Event.person_defaults(id)
	var captain: Dictionary = story.get("people", {}).get(id, {})
	var level := int(captain.get("sailing_level", base.sailing_level))
	var skill := int(captain.get("seamanship", base.seamanship))
	var strength := int(player.wind) & 7
	var diff := absi((int(player.wind) >> 3 & 7) - heading)
	var slowest := 255
	var all_sail := true
	for ship in ships:
		var rig := int(ocean.world.ship_types[int(ship.type_id)].rig)
		var speed: int = int(ocean.world.wind_factor[diff][rig]) * int(ship.drive) * strength / 150
		speed = mini(30, speed + level * speed / 10)
		speed = mini(40, skill * speed / 75)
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


# MAIN 0x35793 carries the line error between moves, even between
# intermediate turns. A new strategic leg initializes it from horizontal span.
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


# Both the player's deputy and nearby fleets use MAIN 0x286D1.
static func local_target(ocean, state: Dictionary, window: Rect2i, at: Vector2i, goal: Vector2i) -> Vector2i:
	if state.new_leg:
		state.erase("waypoint")
		state.erase("blocked_bend")
		state.erase("approach")
	elif state.has("approach"):
		goal = Vector2i(state.approach[0], state.approach[1])
	if at == goal:
		return at
	if state.has("waypoint"):
		var point := Vector2i(state.waypoint[0], state.waypoint[1])
		if point != at:
			return point
	var next := Course.waypoint(ocean, state, window, at, goal)
	# 0x2880C compares the actual route point before advancing a slot.
	# A clipped waypoint alone never means the ship has arrived.
	if next == Course.NO_POINT or (next == at and not state.has("approach")):
		return Course.NO_POINT
	next.x = posmod(next.x, ocean.dimensions.x)
	state.waypoint = [next.x, next.y]
	# Reaching the first corner can recreate the exact bend that just
	# trapped the deputy. Split only that bend at the next corner too.
	if state.has("blocked_bend"):
		if state.blocked_bend == state.waypoint:
			Course.retry(ocean, state, window, at)
			next = Vector2i(state.waypoint[0], state.waypoint[1])
		state.erase("blocked_bend")
	return next


@warning_ignore("integer_division")
static func course_delta(state: Dictionary, at: Vector2i, width: int) -> Vector2i:
	var delta := Vector2i(state.waypoint[0], state.waypoint[1]) - at
	delta.x = wrapi(delta.x, -width / 2, width / 2)
	return delta


static func valid_waypoint(ocean, state: Dictionary) -> bool:
	var err = state.get("error")
	if (not state.get("new_leg") is bool or typeof(err) not in [TYPE_INT, TYPE_FLOAT]
			or not is_finite(err) or err != floor(err) or absi(int(err)) > maxi(ocean.dimensions.x, ocean.dimensions.y)):
		return false
	for key in ["waypoint", "approach", "blocked_bend"]:
		if not state.has(key):
			continue
		var point = state[key]
		if (not point is Array or point.size() != 2 or not _within(point[0], ocean.dimensions.x)
				or not _within(point[1], ocean.dimensions.y)):
			return false
		if key in ["approach", "blocked_bend"] and not ocean.can_sail_at(Vector2i(point[0], point[1])):
			return false
	return true


static func _arrive(ocean, state: Dictionary, fleet: Dictionary, story: Dictionary) -> void:
	state.erase("waypoint")
	state.erase("approach")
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


static func _dispatch_random(story: Dictionary, state: Dictionary) -> FleetRandom:
	return FleetRandom.new(int(state.get("dispatch_seed", story.get("voyage", {}).get("weather_seed", story.time))))


static func _start_port_wait(story: Dictionary, state: Dictionary) -> void:
	var rng := _dispatch_random(story, state)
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
	match slot % FLEETS_PER_NATION:
		1, 2, 3, 4: return Vector2i(1, 4)
		5, 6: return Vector2i(5, 6)
	return Vector2i(7, 9)


static func _policy(world: Dictionary, story: Dictionary, home: int) -> int:
	return int(story.get("record_overrides", {}).get(Records.COUNTRY_POLICY % home, world.nations[home].policy))


static func _target_slot(world: Dictionary, story: Dictionary, home: int, order: int, rng: FleetRandom) -> int:
	# MAIN 0x37EDE..0x37FD5. Target 7 substitutes the player's nation
	# before the policy selects a fleet. A negative slot requests the player.
	if order == 8:
		return home * FLEETS_PER_NATION + 1 + rng.below(4)
	if order == 4:
		return -1
	var faction := Diplomacy.target_nation(world, story, home)
	match _policy(world, story, home):
		3, 7: return -1
		4, 8:
			if int(story.get("rank", 0)) > 2:
				return faction * FLEETS_PER_NATION + rng.below(5)
			return faction * FLEETS_PER_NATION + 1 + rng.below(4)
		5: return faction * FLEETS_PER_NATION + 5 + rng.below(2)
		6: return Diplomacy.STATELESS * FLEETS_PER_NATION + 1 + rng.below(FLEETS_PER_NATION - 1)
	return -1


# MAIN 0x1C5FD stores one byte after rounding the surviving hulls up.
@warning_ignore("integer_division")
static func strength(total: int) -> int:
	return ((total + 4) / 5) & 255


# MAIN 0x380DE also resets ships commissioned above their repair limit.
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
			var saved := snapshot(ship)
			saved.hull = saved.max_hull
			state.ships[str(int(ship.slot))] = saved
	state.fleet_status = strength(total)


static func _quota_full(world: Dictionary, story: Dictionary, slot: int, group: Vector2i) -> bool:
	var sailing := 0
	for member in range(group.x, group.y + 1):
		var key := str(slot - slot % FLEETS_PER_NATION + member)
		if not world.fleets.has(key):
			continue
		var design: Dictionary = world.fleets[key]
		var other: Dictionary = story.traffic.get(key, initial(design))
		if active(other, design) and other.leg < other.get("course", design.course).size():
			sailing += 1
	return sailing >= (2 if group.x == 1 else 1)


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
	if _quota_full(ocean.world, story, slot, group) and not int(state.get("flags", fleet.flags)) & SCENARIO_FLAG:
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
			"route_cursor": STRATEGIC_ROUTE, "order": order, "target": target, "course": course, "leg": 0,
			"new_leg": true, "error": 0}, true)
	state.erase("port_wait")
	state.erase("berth")


static func _at_destination(state: Dictionary, fleet: Dictionary) -> bool:
	return (state.x == state.get("destination_x", fleet.destination[0])
			and state.y == state.get("destination_y", fleet.destination[1]))


# MAIN 0x1F3F8 checks the recorded destination after contact. Only
# distant fleets use the scheduled draw at 0x1EA6A.
static func _follow(ocean, story: Dictionary, fleet: Dictionary, state: Dictionary,
		phase: Tracking, window: Rect2i, street := "") -> void:
	var order := int(state.get("order", fleet.order))
	if phase == Tracking.ARRIVAL and order == 4:
		# MAIN 0x1E707, a distant patrol may return on arrival.
		var rng := _dispatch_random(story, state)
		var recall := rng.below(10) == 0
		state.dispatch_seed = rng.state
		if recall:
			_return_home(ocean.world, fleet, state)
		return
	if order not in [5, 6, 7, 8, 10]:
		return
	var target := int(state.get("target", fleet.return_port))
	var destination: Array = []
	if target == int(story.flagship.captain_id):
		destination = [story.voyage.x, story.voyage.y] if story.has("voyage") else ocean.harbor(street).get("position", [])
	else:
		var id := str(Encounter.assigned(story, target))
		if ocean.world.fleets.has(id):
			var design: Dictionary = ocean.world.fleets[id]
			var other: Dictionary = story.traffic.get(id, {})
			if active(other, design):
				destination = [other.get("x", design.position[0]), other.get("y", design.position[1])]
	var cursor := STRATEGIC_ROUTE
	if destination.is_empty():
		# 0x1EF40 / 0x1EAA3 recall an unassigned target's pursuer.
		_return_home(ocean.world, fleet, state)
		return
	if phase == Tracking.NEARBY and not _at_destination(state, fleet):
		return
	if window.has_point(Vector2i(state.x, state.y)):
		cursor = DIRECT_ROUTE # MAIN 0x1F447 / 0x1E7CB.
	elif phase == Tracking.SCHEDULED:
		var rng := _dispatch_random(story, state)
		var refresh := rng.below(4) == 0
		state.dispatch_seed = rng.state
		if not refresh:
			return
	_retarget(ocean.world, state, order, target, destination, cursor)


static func _return_home(world: Dictionary, fleet: Dictionary, state: Dictionary) -> void:
	var home := int(state.get("home_port", fleet.home_port))
	_retarget(world, state, 0, home, world.ports[home].position, STRATEGIC_ROUTE)


static func _retarget(world: Dictionary, state: Dictionary, order: int, target: int, destination: Array, cursor: int) -> void:
	var course := [destination] if cursor == DIRECT_ROUTE else Course.plot(world,
			Vector2i(state.x, state.y), Vector2i(destination[0], destination[1]))
	if not course.is_empty():
		state.merge({"order": order, "target": target, "destination_x": int(destination[0]), "destination_y": int(destination[1]),
				"route_cursor": cursor, "course": course, "leg": 0, "error": 0, "new_leg": true}, true)


# Older saves reference fleet.course by index. Keep that list stable
# once underway, and plan new departures with MAIN's four-slot refills.
static func _opening_course(world: Dictionary, fleet: Dictionary, state: Dictionary) -> void:
	if state.leg != 0 or state.has("course") or fleet.course.size() <= Course.ROUTE_SLOTS:
		return
	if not fleet.has("opening_course"):
		var start := Vector2i(fleet.position[0], fleet.position[1])
		var end := Vector2i(fleet.destination[0], fleet.destination[1])
		fleet.opening_course = Course.plot(world, start, end)
	if not fleet.opening_course.is_empty():
		state.course = fleet.opening_course


# MAIN 0x1F673 assigns one distant slot per period. A waypoint outside the
# local window is traversed in one update. An inbound ship enters at its edge.
@warning_ignore_start("integer_division")
static func advance_distant(ocean, story: Dictionary, slot: int, window: Rect2i, street := "", end_period := -1) -> void:
	var id := str(slot)
	if not ocean.world.fleets.has(id):
		return
	var fleet: Dictionary = ocean.world.fleets[id]
	var state: Dictionary = story.traffic[id] if story.traffic.has(id) else initial(fleet)
	var here := Vector2i(state.x, state.y)
	# MAIN 0x1EF86 skips nearby ships, including those moored.
	if not active(state, fleet) or window.has_point(here):
		return
	if state.get("admiral", fleet.admiral) == story.get("flagship", {}).get("captain_id", -1):
		return
	# MAIN 0x1F5FF advances the clock before 0x1F673 runs the distant slot.
	var period := slot + 1 if end_period < 0 else end_period
	if state.leg < state.get("course", fleet.course).size():
		_opening_course(ocean.world, fleet, state)
		_follow(ocean, story, fleet, state, Tracking.SCHEDULED, window, street)
	Encounter.reconsider(ocean, story, slot, state, period)
	if Encounter.contact(ocean, story, slot, state, window, period, false):
		story.traffic[id] = state
		return
	if state.leg >= state.get("course", fleet.course).size():
		_port_dispatch(ocean, story, slot, fleet, state, street)
		if state.has("dispatch_seed"):
			story.traffic[id] = state
		if state.leg >= state.get("course", fleet.course).size():
			return
	here = Vector2i(state.x, state.y) # MAIN 0x1EFED moves on departure.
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
				var edge: int = window.position[axis] if next[axis] < window.position[axis] else window.end[axis] - ocean.HULL_WIDTH
				next = Course.clip_to_edge(next, target, axis, edge)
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
		# 0x1E6EC always checks a distant fleet's last sighting again.
		if _at_destination(state, fleet):
			_follow(ocean, story, fleet, state, Tracking.ARRIVAL, window, street)
	story.traffic[id] = state
@warning_ignore_restore("integer_division")


static func advance(ocean, story: Dictionary, periods_per_day: int) -> String:
	if not story.has("traffic"):
		story.traffic = {}
	var player: Dictionary = story.voyage
	var window := local_window(player, ocean.world.climate_cell, ocean.dimensions)
	var attacker := ""
	var due := int(story.time) % periods_per_day
	for id in ocean.world.fleets:
		var fleet: Dictionary = ocean.world.fleets[id]
		var state: Dictionary = story.traffic[id] if story.traffic.has(id) else initial(fleet)
		var position := Vector2i(state.x, state.y)
		if not window.has_point(position) and state.erase("waypoint"):
			state.erase("approach")
			state.new_leg = true
		if not active(state, fleet) or state.get("admiral", fleet.admiral) == story.flagship.captain_id:
			continue
		# MAIN 0x1F3A6 ticks every moored fleet at sea midnight,
		# before checking whether it is inside the local window.
		if due == 0 and state.leg >= state.get("course", fleet.course).size():
			_port_dispatch(ocean, story, int(id), fleet, state, "")
			story.traffic[id] = state
			position = Vector2i(state.x, state.y)
		if not window.has_point(position) or state.leg >= state.get("course", fleet.course).size():
			continue
		story.traffic[id] = state
		_opening_course(ocean.world, fleet, state)
		var order := int(state.get("order", fleet.order))
		var pursuing_player: bool = order in [5, 6, 7] and int(state.get("target", fleet.return_port)) == story.flagship.captain_id
		if (order == 4 or pursuing_player) and position == Vector2i(player.x, player.y):
			if order == 4:
				state.order = 5
			# MAIN 0x1EEDF requires the same cell. 0x1EB3F admits 06:00..17:40.
			if Encounter.daylight(due):
				if int(state.get("flags", fleet.flags)) & SCENARIO_FLAG or int(story.get("rank", 0)) > 0:
					if attacker.is_empty():
						attacker = id
				else:
					_return_home(ocean.world, fleet, state)
			continue
		if Encounter.contact(ocean, story, int(id), state, window, due, true):
			continue
		_follow(ocean, story, fleet, state, Tracking.NEARBY, window)
		while state.leg < state.get("course", fleet.course).size():
			var point: Array = state.get("course", fleet.course)[int(state.leg)]
			var target := Vector2i(point[0], point[1])
			target = local_target(ocean, state, window, position, target)
			if target == Course.NO_POINT:
				break
			if position == target:
				state.leg += 1
				state.new_leg = true
				if state.leg == state.get("course", fleet.course).size():
					_arrive(ocean, state, fleet, story)
					break
				continue
			var delta := course_delta(state, position, ocean.dimensions.x)
			var heading: int = ocean.HEADINGS.find(_direction(state, delta))
			state.heading = heading
			var speed := _speed(ocean, story, int(state.get("admiral", fleet.admiral)), heading, surviving_ships(fleet, state))
			if ocean.steer(state, heading, speed, Vector2i.ZERO, window) == ocean.Step.BLOCKED:
				Course.retry(ocean, state, window, position)
			break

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
		if not valid_waypoint(ocean, state):
			return false
		var field_limits := {"target": 256, "order": 11, "admiral": 256, "home_port": ocean.world.get("ports", []).size(),
				"fleet_status": 256, "route_cursor": 65536, "cargo_type": 256, "cargo_quantity": 65536,
				"gold_units": 65536, "destination_x": ocean.dimensions.x, "destination_y": ocean.dimensions.y}
		for field in field_limits:
			if state.has(field) and not _within(state[field], field_limits[field]):
				return false
		if state.has("dispatch_seed") and not _within(state.dispatch_seed, 0x100000000):
			return false
		if state.has("port_wait"):
			if not _within(state.port_wait, 16) or state.port_wait == 0 or not state.has("dispatch_seed"):
				return false
			# 0x37DD0 can also defer an escort already at sea.
			if state.leg != state.get("course", fleet.course).size() and not (state.port_wait == RETRY_DAYS
					and state.get("order") == 0 and state.get("target") == state.get("home_port", fleet.home_port)):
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
			for slot in state.ships:
				var saved = state.ships[slot]
				if (not slot is String or not slot.is_valid_int() or str(int(slot)) != slot
						or not _within(int(slot), Supplies.FLEET_SLOTS) or not saved is Dictionary
						or saved.size() != CONDITION.size() + 1 + int(saved.has("stock"))):
					return false
				var ship := _template(fleet, int(slot), saved)
				if ship.is_empty() or not valid_condition(saved, ship):
					return false
				var crew = saved.get("crew")
				if typeof(crew) not in [TYPE_INT, TYPE_FLOAT] or crew != floor(crew) or crew <= 0 or crew > ship.crew:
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
	if ship.has("stock") and not ship.has("source_fleet"):
		return {}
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
		if fleet.is_empty() or not _within(ship.get("source_slot"), Supplies.FLEET_SLOTS):
			return {}
		var unit := _template(fleet, int(ship.source_slot), ship)
		if not unit.is_empty():
			spec = world.ship_types[int(unit.type_id)].duplicate()
			spec.merge(unit, true)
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
