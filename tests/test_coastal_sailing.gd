extends "res://tests/test_voyage.gd"

const Course := Voyage.Traffic.Course
const Pilot := Voyage.AutoCourse
const Coast := Voyage.Shore
const Deployment := preload("res://src/naval_deployment.gd")


func check_shore() -> void:
	var ocean := Voyage.new()
	ocean.dimensions = Vector2i(24, 12)
	var width := ocean.dimensions.x
	ocean.terrain.resize(width * ocean.dimensions.y)
	var start := {"x": 3, "y": 4, "fx": 0, "fy": 0}
	var ship := start.duplicate()
	var northwest := Voyage.HEADINGS.find(Vector2i(-1, -1))
	# Only the diagonal is blocked. Both cardinal directions are free.
	ocean.terrain[3 * width + 2] = 1
	check(ocean.steer(ship, northwest, 30, Vector2i.ZERO) == Voyage.Step.CLEAR and ship.x == 3 and ship.y == 3 and ship.fy == 30,
			"Expected clockwise retry at the original speed")
	ship = start.duplicate()
	ocean.terrain[3 * width + 4] = 1
	check(ocean.steer(ship, northwest, 30, Vector2i.ZERO) == Voyage.Step.CLEAR and ship.x == 2 and ship.fx == 30 and ship.y == 4,
			"Expected counterclockwise retry")
	ship = start.duplicate()
	ocean.terrain[5 * width + 2] = 1
	check(ocean.steer(ship, northwest, 30, Vector2i.ZERO) == Voyage.Step.BLOCKED and ship == start, "Crossed a closed corner")
	ocean.terrain.fill(0)
	ocean.terrain[4 * width + 2] = 1
	check(ocean._move(ship, Vector2i(-30, 2)) == Voyage.Step.CLAMPED and ship.x == 3 and ship.fx == 0 and ship.fy == 2,
			"Blocked axis accelerated a partial diagonal")
	ocean.terrain.fill(0)
	ship = start.duplicate()
	ship.x = 0
	ocean._move(ship, Vector2i(-12, 8))
	check(ship.x == width - Voyage.HULL_WIDTH and ship.fx == Voyage.FRACTIONS - 12 and ship.fy == 8,
			"Incorrect westward chart crossing")
	ocean.terrain[start.y * width + width - 1] = 1
	ship = start.duplicate()
	ship.x = 0
	ocean._move(ship, Vector2i(-12, 8))
	check(ship.x == 0 and ship.fx == Voyage.FRACTIONS - 12 and ship.fy == 8, "Incorrect blocked seam recovery")


func check_pilot(ocean: Voyage, source: Dictionary) -> void:
	var story := source.duplicate(true)
	story.navigators.append(69)
	story.people = {"69": {"role": Pilot.Management.Role.DEPUTY}}
	var pilot := Pilot.new()
	var ship: Dictionary = story.voyage
	var nodes: Array = ocean.world.route_nodes
	check(nodes.size() == 622, "Used padded route records")
	var course := Course.plot(ocean.world, Pilot._point(nodes[608].position), Pilot._point(nodes[0].position))
	check(course.size() > 5 and course[5] == nodes[612].position, "Skipped the four-slot refill at node 4")
	var cells := []
	for node in nodes:
		var sector := Pilot._point(node.position) / Pilot.Survey.SECTOR
		var id := sector.y * Pilot.Survey.GRID.x + sector.x
		if not Pilot.Survey.INITIAL.has_point(sector) and id not in cells:
			cells.append(id)
	story.cartography = {"cells": cells, "reported": 0}
	Voyage.chart_port(story, ocean.world.ports[54])
	check(not pilot.begin(ocean, story, 54), "Used nodes surveyed since departure")
	ship.chart_count = cells.size()
	check(pilot.begin(ocean, story, 54), "Rejected fully charted route")
	ship.merge({"x": 294, "y": 313}, true)
	Voyage.chart_port(story, ocean.world.ports[0])
	check(pilot.begin(ocean, story, 0) and pilot.route.front() == nodes[285].position, "Belgrade routed over the watershed")
	ship.merge({"x": 87, "y": 440}, true)
	var window := Voyage.Traffic.local_window(ship, ocean.world.climate_cell, ocean.dimensions)
	var at := Vector2i(ship.x, ship.y)
	var end := Vector2i(80, 436)
	check(Course.local_leg(ocean, window, at, end) == Vector2i(85, 441), "Wrong first 45-degree turn")
	check(Course.local_leg(ocean, window, at, end, false) == Vector2i(86, 441), "Retry crossed a second run")
	ship.merge({"x": 1062, "y": 886}, true)
	window = Voyage.Traffic.local_window(ship, ocean.world.climate_cell, ocean.dimensions)
	check(Course.waypoint(ocean, {}, window, Vector2i(ship.x, ship.y), Vector2i(1042, 930)) == Vector2i(1053, 900),
			"Projected a distant route onto land")
	# The first product is -34744. MAIN divides its signed low word.
	ship.merge({"x": 1476, "y": 732}, true)
	window = Voyage.Traffic.local_window(ship, ocean.world.climate_cell, ocean.dimensions)
	check(Course._project(ocean, window, Vector2i(ship.x, ship.y), Pilot._point(nodes[493].position)) == Vector2i(1480, 696),
			"Pacific projection lost its signed word intermediate")
	var positions := {}
	for port in ocean.world.ports:
		var center := Pilot._point(port.position)
		for offset: Vector2i in Voyage.HARBOR_EDGES:
			var berth := center - offset
			if ocean.can_sail_at(berth):
				check(ocean.arrival_at(berth).get("id", -1) == port.id, "Unrecognized berth at %s" % berth)
				# MAIN 0x35656 recognizes the port itself before choosing a berth.
				ship.merge({"x": berth.x, "y": berth.y}, true)
				var visible := ocean.watch_window(ship)
				check(Pilot.begin_point(ocean, story, visible, center), "Port cannot be selected at %s" % center)
				var steering := pilot.heading(ocean, story)
				check(steering != Pilot.BLOCKED and Pilot.valid(ocean, story, ship.passage),
						"Invalid local course to %s from %s" % [center, berth])
				var dock := Pilot._point(ship.passage.get("approach", [berth.x, berth.y]))
				check(ocean.arrival_at(dock).get("id", -1) == port.id, "Wrong selected port at %s" % dock)
				positions[berth] = true
	check(positions.size() == 481, "Unexpected number of legal harbor positions")


# The same ship and weather expose a persistent loop at the first cape.
# At the other cape the normal wind changes free the ship without a retry.
func check_bend(ocean: Voyage, source: Dictionary, first: int, goal: int, split: bool) -> void:
	var story := source.duplicate(true)
	var ship: Dictionary = story.voyage
	var start: Array = ocean.world.route_nodes[first].position
	var end: Array = ocean.world.route_nodes[goal].position
	ship.merge({"x": int(start[0]), "y": int(start[1]), "passage": {"leg": 0, "new_leg": true, "error": 0}}, true)
	ocean.update_weather(story, session.PERIODS_PER_DAY, true)
	var pilot := Pilot.new()
	pilot.route = [end]
	var divided := false
	var begin_time: int = story.time
	for i in Voyage.Stores.provision_days(story) * session.PERIODS_PER_DAY:
		if Vector2i(ship.x, ship.y) == Pilot._point(end):
			break
		var heading := pilot.heading(ocean, story)
		if heading < 0:
			break
		ocean.advance(story, heading, session.PERIODS_PER_DAY)
		divided = divided or ship.passage.has("blocked_bend")
	check(Vector2i(ship.x, ship.y) == Pilot._point(end) and divided == split, "Unexpected coastal retry at %d" % first)
	if not split:
		check(story.time - begin_time == 323 and ship.fx == 9 and ship.fy == 25, "Changed a recoverable passage")


# MAIN 0x1F3E3 checks contact before refreshing an old sighting. Fleet
# 42 is also due for its scheduled update at 14:00 on this voyage.
func check_pursuit(ocean: Voyage, source: Dictionary) -> void:
	var story := source.duplicate(true)
	var fleets: Dictionary = ocean.world.fleets
	var slot: int = int(story.time) % session.PERIODS_PER_DAY
	var id := str(slot)
	var fleet: Dictionary = fleets[id]
	ocean.world.fleets = {id: fleet}
	var state := Voyage.Traffic.initial(fleet)
	state.merge({"x": 138, "y": 374, "order": 5, "target": story.flagship.captain_id,
			"destination_x": 140, "destination_y": 374, "course": [[140, 374]], "dispatch_seed": 1}, true)
	story.traffic = {id: state}
	story.rank = 1
	Voyage.Traffic.advance(ocean, story, session.PERIODS_PER_DAY)
	check(state.destination_x == 140 and state.dispatch_seed == 1, "Nearby fleet skipped its last sighting")
	state.x = 140
	Voyage.Traffic.advance(ocean, story, session.PERIODS_PER_DAY)
	check(state.course == [[142, 374]] and state.get("route_cursor") == 0x6000, "Local pursuit used a strategic detour")
	story.voyage.x = 141
	Voyage.Traffic.advance(ocean, story, session.PERIODS_PER_DAY)
	check(state.destination_x == 142, "Fleet followed a moving target before reaching its sighting")
	state.x = story.voyage.x
	check(Voyage.Traffic.advance(ocean, story, session.PERIODS_PER_DAY) == id, "Pursuit skipped an earlier contact")
	check(Voyage.Traffic.valid(ocean, story.traffic), "Invalid local pursuit after contact")

	# 0x1EA6A draws once per distant slot. Seeds 1 and 0 give 2 and 0.
	var window := Voyage.Traffic.local_window(story.voyage, ocean.world.climate_cell, ocean.dimensions)
	for seed_value in [1, 0]:
		state = Voyage.Traffic.initial(fleet)
		state.merge({"order": 7, "target": story.flagship.captain_id, "dispatch_seed": seed_value,
				"destination_x": fleet.destination[0], "destination_y": fleet.destination[1]}, true)
		story.traffic[id] = state
		Voyage.Traffic.advance_distant(ocean, story, slot, window)
		var wanted := int(story.voyage.x) if seed_value == 0 else int(fleet.destination[0])
		check(state.destination_x == wanted and state.dispatch_seed != seed_value, "Incorrect distant tracking draw")
		check(Voyage.Traffic.valid(ocean, story.traffic), "Invalid distant pursuit")

	# 0x1E6EC refreshes at the sighting even if the earlier draw missed.
	var last: Array = fleet.course.front()
	for order in [7, 4]:
		for seed_value in [1, 0]:
			if order == 7 and seed_value == 0:
				continue
			state = Voyage.Traffic.initial(fleet)
			state.merge({"order": order, "target": story.flagship.captain_id, "dispatch_seed": seed_value,
					"destination_x": last[0], "destination_y": last[1], "course": [last]}, true)
			story.traffic[id] = state
			Voyage.Traffic.advance_distant(ocean, story, slot, window)
			if order == 7:
				check(state.destination_x == story.voyage.x and state.get("route_cursor") == 0x4000,
						"Distant pursuer did not update on arrival")
			else:
				check(state.order == (0 if seed_value == 0 else 4) and state.dispatch_seed != seed_value,
						"Patrol missed its return draw")
			check(Voyage.Traffic.valid(ocean, story.traffic), "Invalid order after a distant arrival")

	# At Cairo's southern window edge, several distant nodes project
	# onto the fleet itself. Only the actual node consumes a route slot.
	var nodes: Array = ocean.world.route_nodes
	var original: Dictionary = story.voyage
	story.voyage = original.duplicate()
	story.voyage.merge({"x": 378, "y": 429}, true)
	var at := Pilot._point(nodes[185].position)
	state = Voyage.Traffic.initial(fleet)
	state.merge({"x": at.x, "y": at.y, "course": [nodes[185].position, nodes[186].position, nodes[288].position]}, true)
	story.traffic[id] = state
	var local := Voyage.Traffic.local_window(story.voyage, ocean.world.climate_cell, ocean.dimensions)
	check(Course._project(ocean, local, at, Pilot._point(nodes[186].position)) == at, "Unexpected Red Sea projection")
	Voyage.Traffic.advance(ocean, story, session.PERIODS_PER_DAY)
	check(state.leg == 1 and state.has("waypoint") and Pilot._point(state.waypoint) == Pilot._point(nodes[186].position),
			"Fleet consumed remote nodes at the local boundary")
	story.time += 1
	for i in Voyage.FRACTIONS * Voyage.HULL_WIDTH:
		if not local.has_point(Vector2i(state.x, state.y)):
			break
		Voyage.Traffic.advance(ocean, story, session.PERIODS_PER_DAY)
	check(state.y >= local.end.y and state.leg == 1 and ocean.can_sail_at(Vector2i(state.x, state.y)),
			"Fleet turned toward the chart origin instead of crossing the southern edge")
	check(Course.waypoint(ocean, {}, local, Vector2i(336, 405), Vector2i(319, 402)) == Vector2i(319, 402),
			"Westbound fleet turned toward the chart origin")
	story.voyage = original

	# 0x1F3A6 handles moored fleets at midnight. The later slot
	# reaches remote ports only. Never tick the nearby berth twice.
	for port_id in [0, 2]:
		var city: Array = ocean.world.ports[port_id].position
		state = Voyage.Traffic.initial(fleet)
		state.merge({"x": city[0], "y": city[1], "order": 0, "target": port_id, "port_wait": 5,
				"leg": fleet.course.size(), "dispatch_seed": 1}, true)
		story.traffic[id] = state
		story.time = 0
		Voyage.Traffic.advance(ocean, story, session.PERIODS_PER_DAY)
		check(state.port_wait == 4, "Moored fleet missed the midnight update")
		story.time = slot
		Voyage.Traffic.advance(ocean, story, session.PERIODS_PER_DAY)
		check(state.port_wait == (4 if port_id == 0 else 3), "Incorrect scheduled berth update")
	ocean.world.fleets = fleets
	# 0x1EFE8 continues to the first waypoint upon a distant departure.
	state.port_wait = 1
	state.flags = Voyage.Traffic.ACTIVE_FLAG | Voyage.Traffic.SCENARIO_FLAG
	Voyage.Traffic.advance_distant(ocean, story, slot, window)
	check(not state.has("port_wait") and state.leg > 0, "Distant departure lost a scheduled move")
	check(Voyage.Traffic.valid(ocean, story.traffic), "Invalid distant departure")


func check_supplies(ocean: Voyage, source: Dictionary) -> void:
	var story := source.duplicate(true)
	story.merge({"crew": 20, "water": 0, "food": 300, "escorts": {"1": {"crew": 10, "captain": 69,
			"water": 300, "food": 0, "morale": 100, "crew_split": [0, 25]}}}, true)
	check(Voyage.departure_message(story) == 57, "An escort without sailing hands could depart")
	story.escorts["1"].crew_split[0] = 50
	check(Voyage.departure_message(story) == 61 and Voyage.Stores.provision_days(story) == 10,
			"Did not combine fleet stores and crew")
	ocean.issue_rations(story)
	check(story.food == 268 and story.escorts["1"].water == 268 and story.voyage.days == 0,
			"Fleet rations were not issued in slot order")
	check(Voyage.supply_totals(story).slice(0, 2) == [26, 26], "Stale fleet totals after rations")
	story.merge({"water": 758, "food": 159, "materials": 3, "ammo": 50, "flagship_status": 0x13,
			"escorts": {"3": {"water": 4, "food": 42, "materials": 12, "ammo": 6}},
			"docked_ships": {"lisbon": {"4": {"water": 500, "food": 500, "materials": 5, "ammo": 5}}}}, true)
	check(Voyage.supply_totals(story) == [76, 20, 15, 56] and story.water == 758 and story.escorts["3"].food == 42,
			"Fleet readings must pool active holds before conversion and preserve fractions")
	story.flagship_status = 0x30
	check(Voyage.supply_totals(story) == [0, 4, 12, 6], "Included an inactive flagship in the stores panel")
	story.flagship_status = 0x10
	story.escorts["3"].merge({"water": 0xffff, "materials": 0xffff}, true)
	check(Voyage.supply_totals(story) == [75, 20, 2, 56], "Ignored word overflow in fleet stores")


func check_whales(ocean: Voyage) -> void:
	const Yard := Voyage.Shore.Yard
	const Events := Voyage.Encounters
	var original: Dictionary = session.story
	var data := original.duplicate(true)
	data.gold = 10000
	check(Yard.add_escort(data, ocean.world, 5, 72, "Tender"), "Could not add an escort")
	if not data.has("escorts"):
		return
	var escort: Dictionary = data.escorts["1"]
	escort.crew = 10
	escort.hull = 3
	escort.cargo = {"1": 1}
	Events._apply(data, Events.Kind.WHALES)
	check(escort.hull == 1, "Whale damage did not round down")
	Events._apply(data, Events.Kind.WHALES)
	check(data.has("escorts") and escort.hull == 0 and escort.crew == 10 and escort.cargo["1"] == 1
			and data.people["72"].role == 2, "Whales discarded an active escort or its crew")
	if not data.has("escorts"):
		return
	var temporary := FileAccess.create_temp(FileAccess.READ_WRITE, "whales", "json")
	var path := temporary.get_path_absolute()
	temporary.close()
	session.story = data
	check(session.save_to(path) and session.load_from(path), "Could not reload an escort with no remaining hull")
	data = session.story
	check(data.escorts["1"].hull == 0 and data.escorts["1"].cargo["1"] == 1, "Lost escort state on reload")
	var restored := int(data.escorts["1"].max_hull)
	check(Yard.service(data, ocean.world, 1, Yard.Work.REPAIR) and data.escorts["1"].hull == restored
			and data.gold == 10000 - restored * Yard.REPAIR_PER_POINT, "Cannot repair a whale-damaged hull")
	data.flagship.condition = {"hull": 1, "max_hull": 1, "drive": 1, "turning": 1}
	data.voyage.conditions = Voyage.Conditions.STORM
	ocean.update_weather(data, session.PERIODS_PER_DAY, true)
	check(ocean.flagship_lost and data.has("escorts"), "A surviving escort prevented a storm loss")
	session.story = original
	ocean.update_weather(original, session.PERIODS_PER_DAY, false)
	check(not ocean.flagship_lost, "Storm loss leaked into a new step")


func check_chart(ocean: Voyage, source: Dictionary) -> void:
	# Only the seed reaches west. Fresh sand also reaches east in the same pass.
	var row := PackedByteArray([0x49, 0x49, Coast.DRY_TILE, 0x49, 0x49, 1])
	var expanded := Coast.upgrade_chart(row, row.size())
	check(expanded.size() == 3 and row == PackedByteArray([0x49, 0x59, 0x59, 0x59, 0x59, 0x19]),
			"Legacy chart lost the direction of the sand pass")
	var story := source.duplicate(true)
	var ship: Dictionary = story.voyage
	ship.merge({"x": 498, "y": 461, "shore_direction": 6, "shore_wait": Coast.WAIT_COAST}, true)
	ocean.upgrade_shore_wait(ship, story)
	check(ship.shore_wait == Coast.WAIT_DRY and ocean.valid_state(ship, story), "Cannot resume an old coast wait on new sand")
	ship.shore_wait = Coast.WAIT_COAST
	ship.shore_direction = 5 # Immediately south is pre-existing desert.
	ocean.upgrade_shore_wait(ship, story)
	check(ship.shore_wait == Coast.WAIT_COAST and not ocean.valid_state(ship, story), "Relaxed validation for old desert")
	ship.shore_direction = Coast.EDGES.size()
	ocean.upgrade_shore_wait(ship, story)
	check(ship.shore_wait == Coast.WAIT_COAST and not ocean.valid_state(ship, story), "Accepted an invalid landing")
	var site: Dictionary = Coast.villages(story)[Vector2i(364, 444)]
	if not story.has("record_overrides"):
		story.record_overrides = {}
	story.record_overrides[site.key] = Coast.HIDDEN
	ship.merge({"x": 366, "y": 443, "shore_direction": 6}, true)
	ocean.upgrade_shore_wait(ship, story)
	check(ship.shore_wait == Coast.WAIT_DRY and ocean.valid_state(ship, story), "Lost the dry cover over a hidden site")
	# MAIN 0x12F60 samples two additional blocked shore shapes west of Seville.
	var random := Voyage.GameRandom.new(1)
	var battle := Deployment.battlefield(ocean, Vector2i(133, 375), random)
	var blocked := battle.size() - battle.count(0) - battle.count(1)
	check(blocked == 672 and blocked - battle.count(Deployment.LAND) == 60 and random.state == 770427433,
			"Wrong shore sample, edge frames or random consumption")
	for crossing in [24, 48]:
		story = source.duplicate(true)
		story.erase("cartography")
		var at := Vector2i(crossing - 1, 390)
		story.voyage.merge({"x": at.x, "y": at.y, "fx": Voyage.FRACTIONS - 1, "fy": 0, "current": 17, "wind": 20}, true)
		Voyage.Cartography.survey(story, at)
		var seen: int = story.cartography.cells.size()
		ocean.advance(story, Voyage.HEADINGS.find(Vector2i.RIGHT), session.PERIODS_PER_DAY)
		check(story.voyage.x == crossing and story.cartography.cells.size() - seen == (0 if crossing == 24 else 3),
				"Survey did not follow the loaded chart window")


func check_store_panel() -> void:
	await process_frame
	var panel: Rect2 = sea.get_node("Stores").get_global_rect()
	check(not panel.intersects(sea.get_node("%Commands").get_global_rect()), "Stores overlap sailing orders")
	check(sea.store_readings.map(func(value): return value.text) == ["87", "87", "0", "50"],
			"Wrong supplies after departure rations")
	for i in range(1, sea.store_readings.size()):
		var previous: Rect2 = sea.store_readings[i - 1].get_global_rect()
		var current: Rect2 = sea.store_readings[i].get_global_rect()
		check(current.end.x == previous.end.x and current.position.y == previous.position.y + 32,
				"Misaligned sailing supply rows")
	var entry: Button = sea.get_node("%Anchor")
	var wait_button: Control = sea.get_node("%Wait")
	var orders := wait_button.get_global_rect()
	var caption := entry.text
	entry.text = caption.repeat(3)
	await process_frame
	await process_frame
	check(sea.get_node("Stores").get_global_rect() == panel and wait_button.get_global_rect() == orders,
			"A long port name moved supplies or sailing orders")
	check(not panel.intersects(sea.get_node("%Commands").get_global_rect())
			and not orders.intersects(entry.get_global_rect()), "Long entry action blocked the lower instruments")
	# Godot sizes a button from its normal face. Even a two-pixel shortfall
	# in a different state can drop the final glyph of a full-width label.
	for button: Button in sea.actions.get_children():
		var normal := button.get_theme_stylebox("normal").get_minimum_size()
		for state in ["hover", "pressed", "disabled"]:
			check(button.get_theme_stylebox(state).get_minimum_size() == normal,
					"Deck label changes width on %s: %s" % [state, button.name])
	entry.text = caption


func check_weather_line(ship: Dictionary) -> void:
	var date: Label = sea.get_node("%Calendar")
	var weather: Label = sea.get_node("%Weather")
	var alerts: Label = sea.get_node("%Conditions")
	var meters: Control = sea.get_node("%FleetStatus")
	var panel: Control = sea.get_node("Heading")
	sea._refresh()
	await process_frame
	var clock := date.get_global_rect()
	var gauges := meters.get_global_rect()
	var bounds := panel.get_global_rect()
	var illness := Voyage.Conditions.RATS | Voyage.Conditions.SCURVY
	for kind in [Voyage.Conditions.FOG, Voyage.Conditions.STORM, Voyage.Conditions.CALM, 0]:
		ship.conditions = kind
		sea._refresh()
		await process_frame
		check(weather.text == alerts.get_meta("weather")[kind] and not alerts.visible, "Wrong weather label")
		check(date.get_global_rect() == clock and weather.global_position.x >= clock.end.x
				and weather.global_position.y == clock.position.y, "Weather displaced the clock")
		check(meters.get_global_rect() == gauges and panel.get_global_rect() == bounds, "Weather resized the instruments")
	ship.conditions = illness | Voyage.Conditions.FOG
	sea._refresh()
	await process_frame
	check(alerts.visible and alerts.global_position.y >= gauges.end.y and meters.get_global_rect() == gauges,
			"Crew warnings displaced the gauges")
	ship.conditions = 0
	sea._refresh()


func check_fog_drift(ship: Dictionary) -> void:
	var saved := int(ship.wind)
	var rose: Control = sea.get_node("%WindRose")
	for heading in Voyage.HEADINGS.size():
		for strength: int in [0, 1, 5]:
			# Test both a live wind change and one made with effects off.
			if strength == 5:
				session.display_effects = false
				sea._apply_settings()
			ship.wind = Voyage.Conditions.ZONE | (heading << 3) | strength
			sea._refresh()
			if not session.display_effects:
				session.display_effects = true
				sea._apply_settings()
			var origin: Vector2 = sea.fog_offset
			sea._process(sea.repeat_seconds)
			var direction := Vector2(Voyage.HEADINGS[heading]).normalized() if strength else Vector2.ZERO
			var wind := direction * (strength / 7.0)
			var expected: Vector2 = origin + wind * (sea.FOG_DRIFT_SPEED * sea.repeat_seconds)
			check(rose.direction.is_equal_approx(direction) and sea.fog_offset.is_equal_approx(expected)
					and sea.surface.get_shader_parameter("fog_wind").is_equal_approx(wind),
					"Fog drift disagrees with the compass or wind strength")
	ship.wind = saved
	sea._refresh()


func check_visibility() -> void:
	var saved: Dictionary = session.story
	var effects: bool = session.display_effects
	var story := saved.duplicate(true)
	session.story = story
	story.traffic = {}
	for id in sea.ocean.world.fleets:
		story.traffic[id] = Voyage.Traffic.initial(sea.ocean.world.fleets[id])
		story.traffic[id].flags = 0
	var other: Dictionary = story.traffic["1"]
	other.merge({"x": 184, "y": 264, "flags": Voyage.Traffic.ACTIVE_FLAG}, true)
	var ship: Dictionary = story.voyage
	ship.merge({"x": 190, "y": 261, "conditions": 0, "weather_seed": 509}, true)
	story.time = session.PERIODS_PER_DAY + 12 * session.PERIODS_PER_HOUR
	session.display_effects = false
	sea._apply_settings()
	await check_weather_line(ship)
	check(sea._visible_ships().size() == 2, "Missing ship in clear weather")
	other.flags |= sea.HIDDEN_FLEET
	check(sea._visible_ships().size() == 1, "Displayed a hidden ship")
	other.flags &= ~sea.HIDDEN_FLEET
	sea.ocean.update_weather(story, session.PERIODS_PER_DAY, false)
	sea._refresh()
	check(ship.conditions == (Voyage.Conditions.PENDING | Voyage.Conditions.FOG)
			and sea.light_phase == "day" and sea._visible_ships().size() == 1, "Incorrect fog forecast")
	check(sea.get_node("%Weather").text.is_empty(), "A forecast revealed the pending weather")
	for i in 4 * session.PERIODS_PER_HOUR:
		story.time += 1
		sea.ocean.update_weather(story, session.PERIODS_PER_DAY, false)
		sea._refresh()
	check(sea.light_phase == "fog" and sea._visible_ships().size() == 1, "The fog did not take effect")
	if FileAccess.file_exists(Voyage.DIRECTORY + "sea-tiles-fog.png"):
		sea._refresh()
		check(sea.light_step == 1 and sea.original_tiles != null, "A redraw advanced the fog palette")
	var fog_tiles: Texture2D = sea.original_tiles
	var first: float = sea.fog_strength
	session.display_effects = true
	sea._apply_settings()
	sea._refresh()
	check(first > 0.0 and first < 1.0 and sea.fog_strength == first, "Changing effects advanced the fog")
	check(sea.surface.get_shader_parameter("fog_atlas") == fog_tiles, "Modern fog lost the native inks")
	session.display_effects = false
	sea._apply_settings()
	if FileAccess.file_exists(Voyage.DIRECTORY + "sea-tiles-fog.png"):
		check(sea.light_step == 1 and sea.previous_tiles != null, "Lost the native palette transition")
	session.display_effects = true
	sea._apply_settings()
	ship.wind = 5
	for i in range(1, int(sea.FOG_STEPS)):
		story.time += 1
		sea._refresh()
		if i == 1:
			sea.surface_wind = sea.target_surface_wind
			var origin: Vector2 = sea.fog_offset
			sea._process(0.5 * sea.repeat_seconds)
			check(sea.fog_blend > first and sea.fog_blend < sea.fog_strength, "Abrupt fog transition")
			check((sea.fog_offset - origin).dot(sea.target_surface_wind) > 0.0, "Fog drifted against the wind")
		sea._process(sea.repeat_seconds)
	check(sea.fog_strength == 1.0 and sea._visible_ships().size() == 1, "Missing dense fog")
	check_fog_drift(ship)
	ship.erase("conditions")
	for i in int(sea.FOG_STEPS):
		story.time += 1
		sea._refresh()
		check(sea.surface.get_shader_parameter("fog_atlas") == fog_tiles, "Lost the tint while fog cleared")
		sea._process(sea.repeat_seconds)
	check(sea.fog_blend == 0.0 and sea._visible_ships().size() == 2, "Mist or hidden fleet after clearing")
	session.story = saved
	session.display_effects = effects
	sea._apply_settings()
	sea._refresh()


func check_seville_grid() -> void:
	var mouth := Vector2i(138, 375)
	var west := Voyage.HEADINGS.find(Vector2i.LEFT)
	var southwest := Voyage.HEADINGS.find(Vector2i(-1, 1))
	var drift: Vector2i = Voyage.HEADINGS[southwest] * 2
	var ocean: Voyage = sea.ocean
	check(not ocean.water_at(mouth + Vector2i.LEFT) and not ocean.can_sail_at(mouth + Vector2i.LEFT)
			and ocean.can_sail_at(mouth + Vector2i.DOWN) and ocean.can_sail_at(mouth + Voyage.HEADINGS[southwest]),
			"Wrong west bank at the Seville outlet")
	var ship := {"x": mouth.x, "y": mouth.y, "fx": 0, "fy": Voyage.FRACTIONS - 2 * drift.y}
	var tile: int = sea.SEA_TILE_SIZE
	var center: Vector2 = Vector2(mouth * tile) + Vector2.ONE * (sea.ship_sprites.get_width() * 0.5)
	var speed := ocean._speed(session.story, west)
	check(ocean.steer(ship, west, speed, drift) == Voyage.Step.CLAMPED and ship.fy == Voyage.FRACTIONS - drift.y,
			"Lost the southward current against the west bank")
	check(sea._waterline(ship) == center, "Partial drift moved the sprite out of its chart cells")
	var below := {"x": mouth.x, "y": mouth.y + 1, "fx": 0, "fy": 0}
	var other: Vector3 = sea._project_ship(sea._waterline(below), center)
	check(Vector2(other.x, other.y) == (sea.size * 0.5).floor() + Vector2.DOWN * tile and other.z == 1.0,
			"Adjacent ship rows did not differ by one native tile")
	check(ocean.steer(ship, southwest, ocean._speed(session.story, southwest), drift) == Voyage.Step.CLEAR
			and Vector2i(ship.x, ship.y) == mouth + Voyage.HEADINGS[southwest], "Southwest turn missed the channel")
	check(ocean.steer(below, west, speed, drift) == Voyage.Step.CLEAR and Vector2i(below.x, below.y) == Vector2i(ship.x, ship.y),
			"Could not sail west along row 376")
	var margin: int = session.scroll_margin
	session.scroll_margin = session.SCROLL_LIMIT
	sea._track_ship(Vector2.ONE * session.SCROLL_LIMIT * tile)
	var scroll: Vector2 = sea.tracking_offset / tile
	check(scroll == scroll.floor(), "The maximum scroll margin split a chart cell")
	sea._track_ship(-sea.tracking_offset)
	session.scroll_margin = margin


func _run() -> void:
	check_shore()
	session = root.get_node("GameSession")
	session.select_route("catalina")
	check(session.load_port_world(), "Missing world data")
	var home: String = session.ROUTES[session.route].port
	session.port = session.arrival_port(home)
	# First departure, with the southwest current at the Seville outlet.
	var story: Dictionary = session.story
	story.merge({"time": 14 * session.PERIODS_PER_HOUR, "route_subblock": 2, "ship_collected": true,
			"ship_template": 10, "flagship": {"captain_id": session.ROUTES[session.route].protagonist_id,
				"type_id": 10, "name": "Rebellion"}, "navigators": [72], "crew": 120, "morale": 100,
			"food": 1000, "water": 1000, "ammo": 50, "materials": 0}, true)
	check(session.port_ocean.start(story, home), "Cannot leave Seville")
	check_chart(session.port_ocean, story)
	check_whales(session.port_ocean)
	story.voyage.merge({"wind": 37, "current": 42, "weather_seed": 1903025068}, true)
	check_pilot(session.port_ocean, story)
	check_bend(session.port_ocean, story, 313, 315, true)
	check_bend(session.port_ocean, story, 449, 451, false)
	check_pursuit(session.port_ocean, story)
	check_supplies(session.port_ocean, story)
	change_scene_to_file("res://src/sailing.tscn")
	await scene_changed
	sea = current_scene
	sea.set_physics_process(false)
	await check_store_panel()
	await check_visibility()
	check_seville_grid()
	var west := Voyage.HEADINGS.find(Vector2i.LEFT)
	var southwest := Voyage.HEADINGS.find(Vector2i(-1, 1))
	for i in 7:
		step_ocean(west)
	var ship: Dictionary = session.story.voyage
	var before: Vector2 = sea._waterline(ship)
	step_ocean(west)
	check(Vector2i(ship.x, ship.y) == Vector2i(138, 374) and sea._waterline(ship) == before,
			"A westward command automatically rounded the headland")
	for i in 24:
		step_ocean(southwest if ship.y < 376 else west)
		check(sea.ocean.can_sail_at(Vector2i(ship.x, ship.y)), "Hull touched land")
		if ship.x <= 129:
			break
	check(ship.x <= 129 and ship.y == 376, "Southwest turn did not clear the Seville outlet")
	print("Coasts, steering, routes, berths and provisions: ", failures, " failures")
	quit(int(failures > 0))
