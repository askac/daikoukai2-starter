extends RefCounted

enum Step { BLOCKED, CLEAR, CLAMPED }

const Language := preload("res://src/game_language.gd")
const Cartography := preload("res://src/cartography.gd")
const Duel := preload("res://src/duel.gd")
const Event := preload("res://src/scenario_event.gd")
const GameRandom := preload("res://src/game_random.gd")
const Market := preload("res://src/port_market.gd")
const Traffic := preload("res://src/fleet_traffic.gd")
const DIRECTORY := "res://assets/generated/world/"
const HEADINGS := [Vector2i.UP, Vector2i(1, -1), Vector2i.RIGHT, Vector2i(1, 1),
		Vector2i.DOWN, Vector2i(-1, 1), Vector2i.LEFT, Vector2i(-1, -1)]
const FRACTIONS := 60
const FIRST_LAND_TILE := 0x34 # MAIN 0x3576C..0x35785 tests the final tile IDs.
const HULL_WIDTH := 2 # MAIN 0x3573E requires a square of four water cells.
const STRIPS := 3 # MAIN 0x35B6E and 0x35CF3 divide the world into three strips.
# MAIN 0x202CD scans the twelve surrounding positions in DS:A88E order.
const HARBOR_EDGES := [Vector2i(-1,-2), Vector2i(0,-2), Vector2i(1,-2),
		Vector2i(-2,-1), Vector2i(-2,0), Vector2i(-2,1), Vector2i(2,-1), Vector2i(2,0),
		Vector2i(2,1), Vector2i(-1,2), Vector2i(0,2), Vector2i(1,2)]
const PORT_ON_CHART := 0x10
const PORT_HIDDEN := 0x20
const SPYGLASS := 24 # MAIN 0x0C88E, group 17 item ID.
const NEAR_SIGHT := 2 # MAIN 0x354D7, guaranteed on both axes.
const Records := preload("res://src/scenario_records.gd")
const Logbook := preload("res://src/voyage_log.gd")
const Stores := preload("res://src/ship_stores.gd")
const Shore := preload("res://src/shore.gd")
const Conditions := preload("res://src/sea_conditions.gd")
const Encounters := preload("res://src/sea_events.gd")
const AutoCourse := preload("res://src/auto_course.gd")
var attacker := ""
var encounter := Encounters.NONE
var weather_notices: Array[Dictionary] = []
var flagship_lost := false
var ports_by_position := {}
var _last_waypoint := Traffic.Course.NO_POINT
var _coast_steps := {}
var world: Dictionary
var dimensions: Vector2i
var terrain: PackedByteArray
var scenery: PackedByteArray
var new_sand: PackedInt32Array
var climate: PackedByteArray


func load_world() -> bool:
	var data = Language.read(DIRECTORY + "world.json")
	if not data is Dictionary or data.get("schema") != "native-world-v1" or not data.get("ports") is Array:
		return false
	if not data.has("initial_morale") or not data.get("captain_navigation") is Array or data.captain_navigation.size() < 6:
		return false
	if (not data.get("wind_factor") is Array or data.wind_factor.size() != HEADINGS.size()
			or not Market.valid_rules(data) or not data.get("shipyard") is Dictionary):
		push_error("Rebuild the world with tools/import_main_rules.py and tools/import_world.py.")
		return false
	for row in data.wind_factor:
		if (not row is Array or row.size() != HEADINGS.size()
				or row.any(func(value): return not Traffic._within(value, 256) or value == 0)):
			return false
	if not data.has("fleets"):
		data.fleets = {} # Earlier world-v1 charts contain only player navigation.
	elif not data.fleets is Dictionary or not data.get("captain_nations") is Array or data.captain_nations.size() != 6:
		return false
	var extent = data.get("size")
	if not extent is Array or extent.size() != 2 or int(data.get("climate_cell", 0)) <= 0:
		return false
	dimensions = Vector2i(int(extent[0]), int(extent[1]))
	terrain = FileAccess.get_file_as_bytes(DIRECTORY + "terrain.bin")
	scenery.clear()
	new_sand.clear()
	if FileAccess.file_exists(DIRECTORY + "sea-tiles.bin"):
		scenery = FileAccess.get_file_as_bytes(DIRECTORY + "sea-tiles.bin")
	climate = FileAccess.get_file_as_bytes(DIRECTORY + "climate.bin")
	world = data
	if (dimensions != Cartography.GRID * Cartography.SECTOR or terrain.size() != dimensions.x * dimensions.y
			or climate.size() * int(data.climate_cell) ** 2 != terrain.size() * 3):
		return false
	if data.has("new_sand") or not scenery.is_empty():
		if scenery.size() != terrain.size():
			return false
		if not data.has("new_sand"):
			new_sand = Shore.upgrade_chart(scenery, dimensions.x)
		elif data.new_sand is Array:
			for cell in data.new_sand:
				if (not Event._in_range(cell, scenery.size()) or scenery[int(cell)] != Shore.DRY_TILE
						or (not new_sand.is_empty() and cell <= new_sand[-1])):
					return false
				new_sand.append(int(cell))
		else:
			return false
	if not Encounters.valid_table(self, data.get("sea_events")):
		push_error("Rebuild the sea event table with tools/import_main_rules.py and tools/import_world.py.")
		return false
	# Old world-v1 caches included nonzero padding beyond the declared
	# node count. Those trailing records have no reciprocal connection.
	var nodes = data.get("route_nodes", [])
	if not nodes is Array:
		return false
	while not nodes.is_empty():
		var last: int = nodes.size() - 1
		if not nodes[last] is Dictionary or not nodes[last].get("links") is Array:
			return false
		var connected := false
		for edge in nodes[last].links:
			if not edge is Array or edge.size() != 2 or not Traffic._within(edge[0], nodes.size()):
				return false
			var neighbor = nodes[int(edge[0])]
			if not neighbor is Dictionary or not neighbor.get("links") is Array:
				return false
			if neighbor.links.any(func(back): return back is Array and back.size() == 2 and back[0] == last):
				connected = true
				break
		if connected:
			break
		nodes.pop_back()
	ports_by_position.clear()
	for port in data.ports:
		ports_by_position[Vector2i(port.position[0], port.position[1])] = port
		if port.has("anchorage"):
			continue
		if not is_supply_port(port) and (not port.has("street") or not FileAccess.file_exists(
				"res://assets/generated/ports/%s/port.json" % port.street)):
			continue
		var position := Vector2i(port.position[0], port.position[1])
		var cell := Traffic.approach(self, position)
		if cell.x >= 0:
			port.anchorage = [cell.x, cell.y]
			port.fraction = [0, 0]
	return true


func arrival_at(at: Vector2i) -> Dictionary:
	for offset: Vector2i in HARBOR_EDGES:
		var city: Dictionary = ports_by_position.get(at + offset, {})
		if city.has("anchorage"):
			return city
	return {}


static func is_supply_port(city: Dictionary) -> bool:
	var index := int(city.get("id", -1))
	return index >= Records.STREET_PORT_COUNT and index < Records.PORT_COUNT


func harbor(street: String) -> Dictionary:
	for entry in world.ports:
		if entry.get("street") == street:
			return entry
	return {}


static func chart_port(story: Dictionary, city: Dictionary) -> void:
	var flags := Market.flags(story, city)
	if (flags & PORT_ON_CHART) == 0:
		Market.set_flags(story, city, flags | PORT_ON_CHART)


# MAIN 0x1AA17 keeps the 24-cell watch window inside the current map strip.
@warning_ignore("integer_division")
func watch_window(ship: Dictionary, scroll := Vector2i.ZERO) -> Rect2i:
	var side := Cartography.SECTOR
	var strip := dimensions.x / STRIPS
	var left := int(ship.x) / strip * strip
	var start := Vector2i(ship.x, ship.y) - scroll - Vector2i.ONE * (side / 2 - 1)
	return Rect2i(start.clamp(Vector2i(left, 0), Vector2i(left + strip, dimensions.y) - Vector2i.ONE * side), Vector2i.ONE * side)


# MAIN 0xC41C, 0xC58F..0xC5A3 and 0xC6FB..0xC765. Accumulate each
# active hold in a word before converting water and food to whole barrels.
# The %5d formatter at 0x8AA2 reads the result as a signed word.
@warning_ignore("integer_division")
static func supply_totals(story: Dictionary) -> Array[int]:
	var totals: Array[int] = []
	totals.resize(Stores.STORES.size())
	for ship in Shore._active_ships(story):
		for i in totals.size():
			totals[i] += int(ship.get(Stores.STORES[i], 0))
	for i in totals.size():
		totals[i] = Records.signed_word((totals[i] & 0xffff) / int(Stores.UNITS[i]))
	return totals


# MAIN 0x0C57C..0x0C60A takes the largest watch, then applies the spyglass.
@warning_ignore("integer_division")
static func lookout(story: Dictionary) -> int:
	var best := 0
	for ship in Shore._active_ships(story):
		best = maxi(best, int(ship.crew) * Stores.duties(ship)[1] / 100)
	var radius := mini(12, best)
	if SPYGLASS in Event.Equipment.carried(story):
		radius *= 2
	return maxi(NEAR_SIGHT, radius)


static func _recognize(story: Dictionary) -> bool:
	var best := Event.captain_stat(story, story.flagship.captain_id, "intuition")
	for id in Event._roster(story):
		if id != 255:
			best = maxi(best, int(Market.Contracts.person(story, id).intuition))
	var random := GameRandom.new(story.voyage.weather_seed)
	var roll := random.below(200)
	story.voyage.weather_seed = random.state
	return roll < best


# MAIN 0x35366..0x3557E. Iterate each index in record order. A failed
# distant roll ends this scan even if another site would be closer.
func observe(story: Dictionary, ports: Dictionary, villages: Dictionary) -> Dictionary:
	var ship: Dictionary = story.voyage
	if ship.has("shore_wait"):
		return {}
	var at := Vector2i(ship.x, ship.y)
	var window := watch_window(ship)
	var reach := NEAR_SIGHT if (int(ship.get("conditions", 0)) & Conditions.WEATHER) == Conditions.FOG else lookout(story)
	for sites in [ports, villages]:
		for cell: Vector2i in sites:
			var span := (cell - at).abs()
			var distance := maxi(span.x, span.y)
			if distance > reach or (distance > NEAR_SIGHT and not window.has_point(cell)):
				continue
			var site: Dictionary = sites[cell]
			var port := site.has("position")
			if port:
				if Market.flags(story, site) & (PORT_ON_CHART | PORT_HIDDEN):
					continue
			elif Shore.flags(story, site) & (Shore.CHARTED | Shore.HIDDEN):
				continue
			if distance > NEAR_SIGHT and not _recognize(story):
				return {}
			# MAIN 0x34F6E..0x34FB9 uses the income area, not the trade region.
			var reward := 50
			if port:
				chart_port(story, site)
				Logbook.record(story, Logbook.Kind.DISCOVERY, {"port": int(site.id)})
				if not is_supply_port(site):
					reward = 25 * Market.area_id(site)
			else:
				Shore.survey(story, site)
			var fame := int(story.get("adventure_fame", 0))
			if reward > 0 and fame < Event.Diplomacy.FAME_CAP:
				story.adventure_fame = mini(Event.Diplomacy.FAME_CAP, fame + reward)
			return {"port": int(site.id) if port else -1, "reward": reward}
	return {}


# MAIN 0x27F1F seeds a projected goal from its northwest tile. The
# expansion and actual movement still require the whole 2x2 footprint.
func water_at(cell: Vector2i) -> bool:
	if cell.y < 0 or cell.y >= dimensions.y:
		return false
	var index := cell.y * dimensions.x + posmod(cell.x, dimensions.x)
	return scenery[index] < FIRST_LAND_TILE if scenery.size() == terrain.size() else terrain[index] == 0


func can_sail_at(cell: Vector2i) -> bool:
	if cell.y < 0 or cell.y + HULL_WIDTH > dimensions.y or terrain.is_empty():
		return false
	var west := posmod(cell.x, dimensions.x)
	var east := posmod(west + 1, dimensions.x)
	var row := cell.y * dimensions.x
	if scenery.size() == terrain.size():
		return (scenery[row + west] < FIRST_LAND_TILE and scenery[row + east] < FIRST_LAND_TILE
				and scenery[row + dimensions.x + west] < FIRST_LAND_TILE and scenery[row + dimensions.x + east] < FIRST_LAND_TILE)
	return (terrain[row + west] | terrain[row + east]
			| terrain[row + dimensions.x + west] | terrain[row + dimensions.x + east]) == 0


static func date_at(period: int, periods_per_day: int) -> Dictionary:
	@warning_ignore("integer_division")
	var day := period / periods_per_day
	var origin := Time.get_unix_time_from_datetime_dict({"year": 1522, "month": 5, "day": 17})
	return Time.get_date_dict_from_unix_time(origin + day * 86400)


@warning_ignore_start("integer_division")
static func departure_message(story: Dictionary) -> int:
	var days := Stores.provision_days(story)
	if not story.has("flagship") or days < 0:
		return 57
	if days == 0:
		return 59
	if days < 10:
		return 60
	return 61 if days <= 180 else 58


func start(story: Dictionary, street: String) -> bool:
	var port := harbor(street)
	if not port.has("anchorage") or story.has("voyage") or departure_message(story) in [57, 59]:
		return false
	if story.get("seville_flags") == -1:
		story.seville_flags = int(harbor("seville").flags)
	if not story.has("morale"):
		story.morale = int(world.initial_morale)
	# Saves made before charting was supported may already be docked here.
	chart_port(story, port)
	Logbook.depart(story, port)
	story.voyage = {"x": int(port.anchorage[0]), "y": int(port.anchorage[1]),
			"fx": int(port.fraction[0]), "fy": int(port.fraction[1]), "days": 0,
			"wind": 0, "current": 0, "weather_seed": randi()}
	# MAIN 0x2C008 clears days and heading but keeps the moored position.
	var berth: Dictionary = story.get("mooring", {})
	if berth.get("port", -1) == port.id:
		for key in ["x", "y", "fx", "fy"]:
			story.voyage[key] = int(berth[key])
	story.erase("mooring")
	issue_rations(story)
	story.voyage.chart_count = story.get("cartography", {}).get("cells", []).size()
	Cartography.survey(story, Vector2i(story.voyage.x, story.voyage.y))
	return true


# MAIN 0x2008F..0x20143. Credit the protagonist first, then occupied roster slots.
static func credit_arrival(story: Dictionary) -> void:
	var ship: Dictionary = story.voyage
	ship.chart_count = story.get("cartography", {}).get("cells", []).size()
	var days := int(ship.days)
	# Backing out of a supply port preserves the voyage. Only credit the
	# increase in its cumulative award if the same voyage later continues.
	var credited := int(ship.get("credited_days", 0))
	if ship.has("credited_days") and credited == days:
		return
	var lead := int(story.flagship.captain_id)
	var random := GameRandom.new(ship.weather_seed)
	for sailor in [lead] + Event._roster(story):
		if sailor == 255:
			continue
		var id := str(int(sailor))
		var person := Event.person_defaults(id).duplicate()
		if sailor == lead:
			person.merge(story.get("captain_stats", {}), true)
		person.merge(story.get("people", {}).get(id, {}), true)
		var role := int(story.get("matthew_role", person.role)) if sailor == 75 else int(person.role)
		var senior: bool = sailor == lead or role in [2, 3]
		var limit := 70 if senior else 100
		var current := mini(days, limit)
		var previous := mini(credited, limit)
		var award := (current * current - previous * previous) * (2 if senior else 1)
		var before := person.duplicate()
		# Some initial officers already meet their threshold even on a zero-day trip.
		Duel.add_experience(person, award, random, true)
		for field in ["sailing_level", "sailing_experience"] + Duel.GENERAL_STATS:
			if person[field] == before[field]:
				continue
			Event.write_person(story, id, field, person[field])
			if sailor == lead and field in story.get("captain_stats", {}):
				story.captain_stats[field] = person[field]
	ship.weather_seed = random.state
	ship.credited_days = days


func update_weather(story: Dictionary, periods_per_day: int, force: bool) -> void:
	flagship_lost = false
	weather_notices.clear()
	if not force and story.time % 12 != 0:
		return
	var ship: Dictionary = story.voyage
	var cell := int(world.climate_cell)
	var region := (int(ship.y) / cell) * (dimensions.x / cell) + int(ship.x) / cell
	var regions := climate.size() / 3
	var month := int(date_at(story.time, periods_per_day).month)
	var base := climate[region + (0 if month in range(4, 10) else regions)]
	var random := GameRandom.new(ship.weather_seed)
	# MAIN 0x1E385..0x1E3E2 preserves the last wind during an event.
	if int(ship.get("conditions", 0)) & Conditions.WEATHER:
		ship.wind = (int(ship.wind) & ~Conditions.ZONE) | (base & Conditions.ZONE)
	else:
		var strength := mini(7, (base & 7) + random.below(2))
		var change := random.below(3) - 1
		var delta := change * (random.below(5) >> 2)
		ship.wind = (((base >> 3) + delta) & 7) * 8 + strength
	ship.current = climate[region + regions * 2]
	flagship_lost = Conditions.weather(story, world, base, int(story.time) / periods_per_day, random, weather_notices)
	ship.weather_seed = random.state


func _speed(story: Dictionary, heading: int) -> int:
	var flagship: Dictionary = story.flagship
	var ships := [story]
	var designs := [world.ship_types[int(flagship.type_id)]]
	var captains := [int(flagship.captain_id)]
	for escort in story.get("escorts", {}).values():
		var design := Traffic.design(world, escort)
		ships.append(escort)
		designs.append(world.ship_types[int(design.type_id)])
		captains.append(int(escort.captain))
	var wind := int(story.voyage.wind) & 7
	var diff := absi(((int(story.voyage.wind) >> 3) & 7) - heading)
	var all_sail := true
	var slowest := 255
	for i in ships.size():
		var stores: Dictionary = ships[i]
		var spec: Dictionary = designs[i]
		var condition: Dictionary = flagship.get("condition", spec) if i == 0 else stores
		var nav: Array = world.captain_navigation[captains[i]]
		var sailor: Dictionary = story.get("people", {}).get(str(captains[i]), {})
		var stats: Dictionary = story.get("captain_stats", {}) if i == 0 else {}
		var skill := int(sailor.get("seamanship", stats.get("seamanship", nav[0])))
		var level := int(sailor.get("sailing_level", nav[1]))
		all_sail = all_sail and spec.sail_only
		var breeze := wind if spec.sail_only else maxi(3, wind)
		var speed := int(world.wind_factor[diff][int(spec.rig)]) * int(condition.drive) * breeze / 150
		speed = speed * mini(100, int(stores.crew) * Stores.duties(stores)[0] / int(spec.minimum_crew)) / 100
		speed = speed * mini(150, 180 - 100 * Stores.cargo_total(stores) / int(spec.capacity)) / 100
		speed = mini(30, speed + level * speed / 10)
		speed = mini(40, skill * speed / 75)
		if diff in range(3, 6):
			speed = speed * int(condition.turning) / 100
		slowest = mini(slowest, speed)
	return 0 if all_sail and wind == 0 else maxi(2, slowest)


# MAIN 0x35AF9 (player) and 0x1F1AE (nearby fleets) retain a partial
# diagonal step when the full direction fits but just one axis crossed.
@warning_ignore("integer_division")
func _move(ship: Dictionary, motion: Vector2i, window := Rect2i()) -> Step:
	var result := Step.CLEAR
	var at := Vector2i(ship.x, ship.y)
	var fractions := Vector2i(ship.fx, ship.fy) + motion
	var step := Vector2i((Vector2(fractions) / FRACTIONS).floor())
	var next := at + step
	var crossing := false
	if step != Vector2i.ZERO:
		var strip := dimensions.x / STRIPS
		var local := window.has_area()
		var left := window.position.x if local else at.x / strip * strip
		var right := window.end.x if local else left + strip - HULL_WIDTH + 1
		if next.x < left or next.x >= right:
			next = Vector2i(next.x + signi(motion.x), at.y)
			crossing = true
		if local and (next.y < window.position.y or next.y >= window.end.y):
			next = Vector2i(at.x, next.y + signi(motion.y))
			crossing = true
		elif not local and (next.y < 0 or next.y > dimensions.y - HULL_WIDTH):
			next.x = at.x
			if next.y >= 0 and next.y < dimensions.y:
				next.y += signi(motion.y)
				crossing = true
			else:
				next.y = at.y
		next = Vector2i(posmod(next.x, dimensions.x), posmod(next.y, dimensions.y))
		if not can_sail_at(next):
			if crossing:
				# MAIN 0x35E9D restores the old cell after a blocked strip crossing.
				next = at
			elif not can_sail_at(at + motion.sign()):
				return Step.BLOCKED
			else:
				next = at
				result = Step.CLAMPED
				fractions = fractions.clamp(Vector2i.ZERO, Vector2i.ONE * (FRACTIONS - 1))
	ship.x = next.x
	ship.y = next.y
	ship.fx = posmod(fractions.x, FRACTIONS)
	ship.fy = posmod(fractions.y, FRACTIONS)
	return result


# MAIN 0x35D80..0x35DE3 and 0x1F48F..0x1F4D4 compute speed once.
# Retry clockwise, then counterclockwise. Keep the ordered heading.
func steer(ship: Dictionary, heading: int, speed: int, drift: Vector2i, window := Rect2i()) -> Step:
	for turn in [0, 1, -1]:
		var course: Vector2i = HEADINGS[posmod(heading + turn, HEADINGS.size())]
		var result := _move(ship, course * speed + drift, window)
		if result != Step.BLOCKED:
			return result
	return Step.BLOCKED


# Bug fix for MAIN 0x35D2E. A partial clamp reports success and bypasses
# the normal 0x2887A retry. Only split the turn if distinct steering
# commands each cycle back to their exact clamped state at this corner.
func _repeated_clamp(ship: Dictionary, offset: Vector2i, speed: int) -> bool:
	var at := Vector2i(ship.x, ship.y)
	if not _coast_steps.has(at):
		_coast_steps[at] = {"attempts": {}, "repeated": Vector2i.ZERO}
	var corner: Dictionary = _coast_steps[at]
	var command := Vector2i(ship.heading, speed)
	var key := [offset, command, int(ship.current), int(ship.wind), int(ship.passage.error)]
	if not corner.attempts.has(key):
		corner.attempts[key] = true
		return false
	if corner.repeated == Vector2i.ZERO or corner.repeated == command:
		corner.repeated = command
		return false
	_coast_steps.clear()
	return true


# One headless or controller action advances one original 20-minute sea period.
func advance(story: Dictionary, heading: int, periods_per_day: int) -> int:
	var payroll := 0
	var ship: Dictionary = story.voyage
	if not world.fleets.is_empty():
		attacker = Traffic.advance(self, story, periods_per_day)
	# MAIN 0xB1A2 jumps over the survey when the clamped chart is unchanged.
	var before := Traffic.local_window(ship, world.climate_cell, dimensions).position
	if not ship.has("shore_wait") and heading >= 0 and heading < HEADINGS.size():
		ship.heading = heading
		var current := int(ship.current)
		var drift: Vector2i = HEADINGS[(current >> 3) & 7] * (current & 7)
		var speed := _speed(story, heading)
		var at := Vector2i(ship.x, ship.y)
		var offset := Vector2i(ship.fx, ship.fy)
		var result := steer(ship, heading, speed, drift)
		if ship.has("passage") and ship.passage.has("waypoint"):
			var passage: Dictionary = ship.passage
			var waypoint := Vector2i(passage.waypoint[0], passage.waypoint[1])
			if waypoint != _last_waypoint or passage.new_leg:
				_last_waypoint = waypoint
				_coast_steps.clear()
			var cycle := result == Step.CLAMPED and speed > 0 and _repeated_clamp(ship, offset, speed)
			# Commit the steering error once per period, never during a preview.
			Traffic._direction(passage, Traffic.course_delta(passage, at, dimensions.x))
			if result == Step.BLOCKED or cycle:
				Traffic.Course.retry(self, passage, Traffic.local_window(ship, world.climate_cell, dimensions), at, cycle)
	var after := Vector2i(ship.x, ship.y)
	if before != Traffic.local_window(ship, world.climate_cell, dimensions).position:
		Cartography.survey(story, after)
	encounter = Encounters.check(story, world.sea_events) if attacker.is_empty() else Encounters.NONE
	story.time += 1
	if int(story.time) % periods_per_day == 0:
		finish_day(story)
		var date := date_at(story.time, periods_per_day)
		if date.day == 1:
			payroll = Market.settle_month(world, story, date.month)
	update_weather(story, periods_per_day, false)
	return payroll


func finish_day(story: Dictionary) -> void:
	Market.settle_day(world, story)
	Event.advance_services(story)
	finish_sea_day(story)


func finish_sea_day(story: Dictionary) -> void:
	story.voyage.days += 1
	issue_rations(story)
	Conditions.daily(story)


# MAIN 0x2C025 and 0x1D926 issue food, then water, on departure and
# at each midnight at sea. The departure issue does not advance the day.
func issue_rations(story: Dictionary) -> void:
	# MAIN 0x1D3F5 / 0x1D4A7 divides by 200 while ashore, then adds one.
	var divisor := 200 if story.voyage.has("shore_wait") else 100
	# MAIN 0x1D552 uses the receiver's own supplies first, then scans fleet slots.
	var ships := []
	for slot in Stores.slots(story):
		ships.append(story if slot == 0 else story.escorts[str(slot)])
	for reserve in ["food", "water"]:
		var index := int(reserve == "food")
		var ration := int(story.get("record_overrides", {}).get(Event.RATION_KEYS[index], world.rations[index]))
		for ship in ships:
			var supplier: Dictionary = ship
			if supplier[reserve] <= 0:
				for other in ships:
					if other[reserve] > 0:
						supplier = other
						break
			var affected: Dictionary = supplier if supplier[reserve] > 0 else ship
			var morale := int(affected.get("morale", 60))
			if supplier[reserve] > 0:
				supplier[reserve] = maxi(0, int(supplier[reserve]) - (ration * int(ship.crew) / divisor + 1))
				var captain := int(supplier.get("captain", story.flagship.captain_id))
				var leadership := int(world.captain_navigation[captain][2])
				if captain == story.flagship.captain_id:
					leadership = int(story.get("captain_stats", {}).get("leadership", leadership))
				leadership = int(story.get("people", {}).get(str(captain), {}).get("leadership", leadership))
				var deficit := 100 - leadership / 5 - ration
				morale = clampi(morale - deficit / (5 if deficit > 0 else 10), 0, 100)
			else:
				morale = maxi(0, morale - 16)
			affected.morale = morale
			if morale < 20:
				# MAIN 0x1D463 and 0x1D515 pass the receiving slot.
				var loss := (20 - morale) * int(ship.crew) / 100 + 1
				ship.crew = maxi(0, int(ship.crew) - loss)
@warning_ignore_restore("integer_division")


# The old map saved these exact cells as ordinary coast. Normalize only
# the in-memory candidate. The full landing and state checks still follow.
func upgrade_shore_wait(candidate: Variant, story: Dictionary) -> void:
	if not candidate is Dictionary or candidate.get("shore_wait") != Shore.WAIT_COAST:
		return
	if (not Event._in_range(candidate.get("x"), dimensions.x) or not Event._in_range(candidate.get("y"), dimensions.y)
			or not Event._in_range(candidate.get("shore_direction"), Shore.EDGES.size())):
		return
	var choices := Shore.landings(self, candidate, scenery, Shore.villages(story), story)
	var landing: Dictionary = choices.get(int(candidate.shore_direction), {})
	if landing.is_empty() or not landing.dry:
		return
	# A concealed settlement also used to look like ordinary coast.
	var point: Vector2i = landing.point
	if not landing.site.is_empty() or new_sand.has(point.y * dimensions.x + point.x):
		candidate.shore_wait = Shore.WAIT_DRY


func valid_state(candidate: Variant, story := {}) -> bool:
	if not candidate is Dictionary:
		return false
	var limits := {"x": dimensions.x, "y": dimensions.y, "fx": FRACTIONS, "fy": FRACTIONS,
			"days": 9007199254740991, "weather_seed": 1 << 32, "wind": 256, "current": 256}
	if candidate.has("heading"):
		limits.heading = HEADINGS.size()
	if candidate.has("chart_count"):
		limits.chart_count = story.get("cartography", {}).get("cells", []).size() + 1 if not story.is_empty() else Cartography.GRID.x * Cartography.GRID.y + 1
	for key in limits:
		var value = candidate.get(key)
		if typeof(value) not in [TYPE_INT, TYPE_FLOAT] or value != floor(value) or value < 0 or value >= limits[key]:
			return false
	if candidate.has("credited_days") and not Event._in_range(candidate.credited_days, int(candidate.days) + 1):
		return false
	if candidate.has("conditions") and not Conditions.valid(candidate.conditions):
		return false
	var cell := Vector2i(candidate.x, candidate.y)
	if candidate.has("stopped"):
		if (not candidate.stopped is bool or candidate.has("passage") or candidate.has("shore_wait")
				or (not candidate.stopped and not candidate.has("heading"))):
			return false
	if candidate.has("shore_direction") and not candidate.has("shore_wait"):
		return false
	if candidate.has("shore_wait"):
		if candidate.has("passage"):
			return false
		if not Event._natural(candidate.shore_wait) or int(candidate.shore_wait) not in [Shore.WAIT_COAST, Shore.WAIT_DRY, Shore.WAIT_VILLAGE]:
			return false
		# Existing shore saves may predate the full harbor perimeter.
		if arrival_at(cell).get("anchorage", []) == [cell.x, cell.y]:
			return false
		if candidate.has("shore_direction"):
			if not Event._in_range(candidate.shore_direction, Shore.EDGES.size()):
				return false
			var choices := Shore.landings(self, candidate, scenery, Shore.villages(story), story)
			var landing: Dictionary = choices.get(int(candidate.shore_direction), {})
			if landing.is_empty() or landing.dry != (candidate.shore_wait == Shore.WAIT_DRY):
				return false
			if not story.is_empty() and Shore.is_village(story, landing.site) != (candidate.shore_wait == Shore.WAIT_VILLAGE):
				return false
		elif not Shore.legacy_adjacent(self, cell):
			return false
	return can_sail_at(cell)
