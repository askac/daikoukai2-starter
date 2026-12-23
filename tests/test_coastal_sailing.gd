extends "res://tests/test_voyage.gd"

const Course := Voyage.Traffic.Course
const Pilot := Voyage.AutoCourse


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
