extends RefCounted

const Management := preload("res://src/fleet_management.gd")
const Market := preload("res://src/port_market.gd")
const Event := preload("res://src/scenario_event.gd")
const Course := preload("res://src/fleet_course.gd")
const Survey := preload("res://src/cartography.gd")
const BLOCKED := -2
const ARRIVED := -3
var route: Array = []


# MAIN 0x35695 checks the first deputy's skill, not the protagonist's.
static func qualified(story: Dictionary) -> bool:
	var id := Management.holder(story, Management.Role.DEPUTY)
	if id < 0:
		return false
	var person: Dictionary = story.get("people", {}).get(str(id), {})
	var skills := int(person.get("skill_flags", Event.person_defaults(str(id)).get("skill_flags", 0)))
	return skills & int(Survey.LESSONS[Survey.SURVEYOR].skill) != 0


# MAIN 0x16F98 includes the supply ports when their chart bit is set.
static func known(ocean, story: Dictionary, port: int) -> bool:
	if not Event._in_range(port, ocean.world.ports.size()):
		return false
	var city: Dictionary = ocean.world.ports[port]
	return city.has("anchorage") and Market.flags(story, city) & ocean.PORT_ON_CHART != 0


static func _point(pair: Array) -> Vector2i:
	return Vector2i(pair[0], pair[1])


# 0x2787B can choose a point across a watershed (e.g. Belgrade).
# Only replace that point if the local search proves it disconnected.
static func _terminal(ocean, point: Vector2i, port: bool, excluded: Dictionary) -> int:
	var nodes: Array = ocean.world.route_nodes
	var nearest := Course._nearest(nodes, point, ocean.dimensions.x)
	var index := nearest
	var skip := excluded.duplicate()
	while index >= 0:
		var node := _point(nodes[index].position)
		var at := node if port else point
		var end := point if port else node
		var window: Rect2i = ocean.Traffic.local_window({"x": at.x, "y": at.y}, ocean.world.climate_cell, ocean.dimensions)
		if not window.has_point(end):
			return nearest if index == nearest else -1
		if Course.waypoint(ocean, {}, window, at, end) != Course.NO_POINT:
			return index
		skip[index] = true
		index = Course._nearest(nodes, point, ocean.dimensions.x, skip)
	return -1


# MAIN 0x27772 marks nodes in the surveyed sectors at departure. The
# player branch of 0x27952 filters neighbors while expanding from the goal.
static func _plot(ocean, story: Dictionary, passage: Dictionary) -> Array:
	var cells: Array = story.get("cartography", {}).get("cells", [])
	var chart := {}
	for i in int(story.voyage.get("chart_count", cells.size())):
		chart[Survey.point(int(cells[i]))] = true
	var excluded := {}
	var nodes: Array = ocean.world.route_nodes
	for index in nodes.size():
		var sector := _point(nodes[index].position) / Survey.SECTOR
		if not Survey.INITIAL.has_point(sector) and not chart.has(sector):
			excluded[index] = true
	var city: Dictionary = ocean.world.ports[int(passage.port)]
	var start := _point(passage.origin)
	var end := _point(city.position)
	var first := _terminal(ocean, start, false, excluded)
	var goal := _terminal(ocean, end, true, excluded)
	if first < 0 or goal < 0:
		return []
	return Course.plot_nodes(nodes, first, goal, start, end, excluded)


# MAIN 0x35584..0x35683 selects a hull position inside the current
# watch window. This command does not require a deputy or surveyed sectors.
static func begin_point(ocean, story: Dictionary, window: Rect2i, point: Vector2i) -> bool:
	var ship: Dictionary = story.voyage
	var hull := Vector2i.ONE * int(ocean.HULL_WIDTH)
	if ship.has("shore_wait") or not window.encloses(Rect2i(point, hull)):
		return false
	ship.erase("stopped")
	ship.passage = {"point": [point.x, point.y], "window": [window.position.x, window.position.y],
			"error": 0, "new_leg": true}
	return true


static func _valid_point(ocean, passage: Dictionary) -> bool:
	if (passage.has("port") or passage.has("leg") or passage.has("origin")
			or not ocean.Traffic.valid_waypoint(ocean, passage)
			or (not passage.new_leg and not passage.has("waypoint"))):
		return false
	for key in ["point", "window"]:
		var pair = passage.get(key)
		if (not pair is Array or pair.size() != 2 or not Event._in_range(pair[0], ocean.dimensions.x)
				or not Event._in_range(pair[1], ocean.dimensions.y)):
			return false
	var area := Rect2i(_point(passage.window), Vector2i.ONE * Survey.SECTOR)
	var hull := Vector2i.ONE * int(ocean.HULL_WIDTH)
	if not Rect2i(Vector2i.ZERO, ocean.dimensions).encloses(area) or not area.encloses(Rect2i(_point(passage.point), hull)):
		return false
	if passage.has("approach") and (_point(passage.approach) - _point(passage.point)) not in ocean.Traffic.APPROACHES:
		return false
	return true


static func valid(ocean, story: Dictionary, passage: Variant) -> bool:
	if not passage is Dictionary:
		return false
	if passage.has("point"):
		return _valid_point(ocean, passage)
	if passage.has("window") or not qualified(story) or not Event._in_range(passage.get("port"), ocean.world.ports.size()):
		return false
	var origin = passage.get("origin")
	if (not known(ocean, story, passage.port) or not origin is Array or origin.size() != 2
			or not Event._in_range(origin[0], ocean.dimensions.x) or not Event._in_range(origin[1], ocean.dimensions.y)
			or not ocean.can_sail_at(_point(origin))):
		return false
	if not passage.has("error"):
		# Earlier saves only recorded a strategic leg to the fixed anchorage.
		var berth := _point(ocean.world.ports[int(passage.port)].anchorage)
		var span := (berth - _point(origin)).abs()
		span.x = mini(span.x, ocean.dimensions.x - span.x)
		var count := 1
		if maxi(span.x, span.y) > ocean.world.climate_cell:
			# Old long passages used one search for the entire graph.
			count = Course.plot(ocean.world, _point(origin), berth, ocean.world.route_nodes.size()).size()
		return passage.size() == 3 and Event._in_range(passage.get("leg"), count)
	if not ocean.Traffic.valid_waypoint(ocean, passage) or (not passage.new_leg and not passage.has("waypoint")):
		return false
	var planned := _plot(ocean, story, passage)
	if not Event._in_range(passage.get("leg"), planned.size()):
		return false
	if passage.has("approach"):
		var city: Dictionary = ocean.arrival_at(_point(passage.approach))
		if city.get("id", -1) != passage.port or passage.leg != planned.size() - 1:
			return false
	return true


func begin(ocean, story: Dictionary, port: int) -> bool:
	var ship: Dictionary = story.voyage
	if ship.has("shore_wait") or not qualified(story) or not known(ocean, story, port):
		return false
	var passage := {"port": port, "origin": [int(ship.x), int(ship.y)], "leg": 0, "error": 0, "new_leg": true}
	var plotted := _plot(ocean, story, passage)
	if plotted.is_empty():
		return false
	route = plotted
	ship.erase("stopped")
	ship.passage = passage
	return true


func heading(ocean, story: Dictionary) -> int:
	var ship: Dictionary = story.voyage
	var passage: Dictionary = ship.passage
	var at := Vector2i(ship.x, ship.y)
	if passage.has("point"):
		return _local_heading(ocean, ship, passage, at, _point(passage.point))
	if not passage.has("error"):
		if not begin(ocean, story, int(passage.port)):
			return BLOCKED
		passage = ship.passage
	if route.is_empty():
		route = _plot(ocean, story, passage)
	while passage.leg < route.size() and at == _point(route[int(passage.leg)]):
		passage.leg += 1
		passage.new_leg = true
	if passage.leg >= route.size():
		return ARRIVED
	return _local_heading(ocean, ship, passage, at, _point(route[int(passage.leg)]))


static func _local_heading(ocean, ship: Dictionary, passage: Dictionary, at: Vector2i, goal: Vector2i) -> int:
	var window: Rect2i = ocean.Traffic.local_window(ship, ocean.world.climate_cell, ocean.dimensions)
	var point: Vector2i = ocean.Traffic.local_target(ocean, passage, window, at, goal)
	if point == ocean.Traffic.Course.NO_POINT:
		return BLOCKED
	if point == at:
		return ARRIVED
	# MAIN 0x35793 carries the error into the next period. Preview it
	# without consuming time or changing the accumulated error.
	var delta: Vector2i = ocean.Traffic.course_delta(passage, at, ocean.dimensions.x)
	return ocean.HEADINGS.find(ocean.Traffic._direction(passage.duplicate(), delta))
