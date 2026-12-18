extends RefCounted

const Management := preload("res://src/fleet_management.gd")
const Market := preload("res://src/port_market.gd")
const Event := preload("res://src/scenario_event.gd")
const Survey := preload("res://src/cartography.gd")
const BLOCKED := -2
var route: Array = []
var grid := AStarGrid2D.new()
var goal: Vector2i
var leg := -1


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


@warning_ignore("integer_division")
static func _nearest_copy(point: Vector2i, start: Vector2i, width: int) -> Vector2i:
	point.x = start.x + posmod(point.x - start.x + width / 2, width) - width / 2
	return point


# Use the imported route graph for longer passages and the native 2x2
# anchorage instead of the settlement's land tile for the final approach.
static func _plot(ocean, passage: Dictionary) -> Array:
	var start := _point(passage.origin)
	var berth: Array = ocean.world.ports[int(passage.port)].anchorage
	var end := _point(berth)
	var span := (_nearest_copy(end, start, ocean.dimensions.x) - start).abs()
	if maxi(span.x, span.y) <= ocean.world.climate_cell:
		return [berth]
	return ocean.Traffic.Course.plot(ocean.world, start, end)


static func valid(ocean, story: Dictionary, passage: Variant) -> bool:
	if not passage is Dictionary or not qualified(story) or not Event._in_range(passage.get("port"), ocean.world.ports.size()):
		return false
	var origin = passage.get("origin")
	return (known(ocean, story, passage.port) and origin is Array and origin.size() == 2
			and Event._in_range(origin[0], ocean.dimensions.x) and Event._in_range(origin[1], ocean.dimensions.y)
			and ocean.can_sail_at(_point(origin)) and Event._in_range(passage.get("leg"), _plot(ocean, passage).size()))


func begin(ocean, story: Dictionary, port: int) -> bool:
	var ship: Dictionary = story.voyage
	if ship.has("shore_wait") or not qualified(story) or not known(ocean, story, port):
		return false
	var passage := {"port": port, "origin": [int(ship.x), int(ship.y)], "leg": 0}
	var plotted := _plot(ocean, passage)
	if plotted.is_empty():
		return false
	route = plotted
	leg = -1
	ship.erase("stopped")
	ship.passage = passage
	return true


# Local detours use the same navigable hull footprint as manual steering.
# Keep only the strategic leg in the save. Rebuild the grid after loading.
@warning_ignore("integer_division")
func _prepare(ocean, passage: Dictionary, at: Vector2i) -> bool:
	var index := int(passage.leg)
	var start := _point(passage.origin if index == 0 else route[index - 1])
	goal = _nearest_copy(_point(route[index]), start, ocean.dimensions.x)
	var area := Rect2i(start, Vector2i.ONE).expand(goal)
	var extent := int(ocean.world.climate_cell)
	var chart := Rect2i(start.x - ocean.dimensions.x / 2, 0, ocean.dimensions.x, ocean.dimensions.y)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ALWAYS
	grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	grid.default_estimate_heuristic = grid.default_compute_heuristic
	for margin in [extent / 3, extent, extent * 2]:
		grid.region = area.grow(margin).intersection(chart)
		grid.update()
		for y in range(grid.region.position.y, grid.region.end.y):
			for x in range(grid.region.position.x, grid.region.end.x):
				var point := Vector2i(x, y)
				grid.set_point_solid(point, not ocean.can_sail_at(point))
		var here := _nearest_copy(at, goal, ocean.dimensions.x)
		if grid.region.has_point(here) and not grid.get_id_path(here, goal).is_empty():
			leg = index
			return true
	return false


func heading(ocean, story: Dictionary) -> int:
	var ship: Dictionary = story.voyage
	var passage: Dictionary = ship.passage
	var at := Vector2i(ship.x, ship.y)
	if route.is_empty():
		route = _plot(ocean, passage)
	while passage.leg < route.size() and at == _point(route[int(passage.leg)]):
		passage.leg += 1
	if passage.leg >= route.size():
		return BLOCKED
	if leg != passage.leg and not _prepare(ocean, passage, at):
		return BLOCKED
	var here := _nearest_copy(at, goal, ocean.dimensions.x)
	if not grid.region.has_point(here):
		return BLOCKED
	var path := grid.get_id_path(here, goal)
	if path.size() < 2:
		return BLOCKED
	# Aim at the center of the next passable cell, allowing for drift. In
	# adverse weather a stationary period may be better than going backwards.
	var scale: int = ocean.FRACTIONS
	var offset := Vector2i(ship.fx, ship.fy)
	var aim := (path[1] - here) * scale + Vector2i.ONE * (scale >> 1)
	var best := offset.distance_squared_to(aim)
	var bearing := -1
	for direction in ocean.HEADINGS.size():
		var predicted: Vector2i = offset + ocean.velocity(story, direction)
		var next := here + Vector2i((Vector2(predicted) / scale).floor())
		var distance := predicted.distance_squared_to(aim)
		if distance < best and grid.region.has_point(next) and not grid.is_point_solid(next):
			best = distance
			bearing = direction
	return bearing
