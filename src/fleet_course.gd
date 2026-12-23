extends RefCounted

const Records := preload("res://src/scenario_records.gd")

# MAIN 0x27ECA expands from the goal. DS:B074 lists north first, then
# clockwise, with costs 2 for a cardinal step and 3 for a diagonal.
# Cells keep their first cost. Equal costs are processed in discovery order.
const NO_POINT := Vector2i(-1, -1)
const STRAIGHT_COST := 2
const DIAGONAL_COST := 3
const TRACE_LIMIT := 256 # MAIN 0x2816E, 256 cell indices in the local path.
const UNVISITED := 0x800 # MAIN 0x27E60 initializes the local cost field.
const OBSTACLE := UNVISITED + 1
const ROUTE_SLOTS := 4 # MAIN 0x27CDF fills the four slots at fleet +16.


# MAIN 0x27952 expands from the destination. Match the importer's first
# discovery and slot-order tie breaks when a scenario replaces an itinerary.
static func _nearest(nodes: Array, point: Vector2i, width: int, skip := {}) -> int:
	var best := -1
	var distance := 0x7fffffff
	for i in nodes.size():
		if i in skip:
			continue
		var p: Array = nodes[i].position
		var dx := absi(point.x - int(p[0]))
		var dy := point.y - int(p[1])
		dx = mini(dx, width - dx)
		var squared := dx * dx + dy * dy
		if squared <= distance:
			distance = squared
			best = i
	return best


static func plot(world: Dictionary, start: Vector2i, destination: Vector2i, slots := ROUTE_SLOTS) -> Array:
	var nodes: Array = world.route_nodes
	var first := _nearest(nodes, start, world.size[0])
	var goal := _nearest(nodes, destination, world.size[0])
	if first < 0 or goal < 0:
		return []
	return plot_nodes(nodes, first, goal, start, destination, {}, slots)


# Each refill starts a new reverse search. A later, cheaper link may
# change a fork that was already discovered during the previous search.
static func plot_nodes(nodes: Array, first: int, goal: int, start: Vector2i, destination: Vector2i,
		excluded: Dictionary, slots := ROUTE_SLOTS) -> Array:
	var course := [nodes[first].position]
	var limit := slots - int(Vector2i(course[0][0], course[0][1]) != start)
	while first != goal:
		var chain := _section(nodes, first, goal, limit, excluded)
		if chain.is_empty():
			return []
		for index in chain:
			course.append(nodes[index].position)
		first = chain.back()
		limit = slots
	if course.back()[0] != destination.x or course.back()[1] != destination.y:
		course.append([destination.x, destination.y])
	return course


static func _section(nodes: Array, first: int, goal: int, limit: int, excluded: Dictionary) -> Array:
	var queue := [goal]
	var costs := {goal: 0}
	var parents := {goal: []}
	var cursor := 0
	while not costs.has(first) and cursor < queue.size():
		var here: int = queue[cursor]
		cursor += 1
		for link in nodes[here].links:
			var other := int(link[0])
			if other in excluded or other in parents[here] or not nodes[other].links.any(func(back): return back[0] == here):
				continue
			var cost := int(costs[here]) + int(link[1])
			if not costs.has(other):
				queue.append(other)
				costs[other] = cost
				parents[other] = []
			parents[other].append(here)
			costs[other] = mini(costs[other], cost)
	var at := first
	var chain := []
	while at != goal and chain.size() < limit:
		var next := -1
		for link in nodes[at].links:
			var other := int(link[0])
			if other in parents.get(at, []) and costs[other] + link[1] == costs[at]:
				next = other
				break
		if next < 0:
			return []
		at = next
		chain.append(at)
	return chain


static func _trace(ocean, costs: Dictionary, start: Vector2i, goal: Vector2i, bend: bool) -> Vector2i:
	# MAIN 0x280D8 walks downhill. Keep the first straight run and only
	# extend it through an adjacent 45-degree turn on the first attempt.
	var at := start
	var first := -1
	var run := 0
	for i in TRACE_LIMIT:
		if at == goal:
			break
		var best := int(costs.get(at, UNVISITED))
		var heading := -1
		for direction in ocean.HEADINGS.size():
			var cost := int(costs.get(at + ocean.HEADINGS[direction], best))
			if cost < best:
				best = cost
				heading = direction
		if heading < 0:
			return NO_POINT
		if first < 0:
			first = heading
		elif first != heading:
			if not bend or posmod(heading - first, ocean.HEADINGS.size()) not in [1, ocean.HEADINGS.size() - 1]:
				break
			bend = false
			first = heading
			if run == 1:
				return at + ocean.HEADINGS[heading]
		at += ocean.HEADINGS[heading]
		run += 1
	return at


static func local_leg(ocean, window: Rect2i, start: Vector2i, goal: Vector2i, bend := true) -> Vector2i:
	if not window.has_point(goal) or not ocean.water_at(goal):
		return NO_POINT
	if start == goal:
		return goal
	var costs := {goal: 0}
	var layers := [[goal]]
	var cost := 0
	while cost < layers.size():
		for cell: Vector2i in layers[cost]:
			for direction: Vector2i in ocean.HEADINGS:
				var next := cell + direction
				if next == start:
					return _trace(ocean, costs, start, goal, bend)
				if not window.has_point(next) or costs.has(next):
					continue
				if not ocean.can_sail_at(next):
					costs[next] = OBSTACLE
					continue
				var score := cost + (DIAGONAL_COST if direction.x and direction.y else STRAIGHT_COST)
				costs[next] = score
				while layers.size() <= score:
					layers.append([])
				layers[score].append(next)
		cost += 1
	return NO_POINT


# MAIN 0x28589..0x28616 and 0x1E5C6..0x1E744 sign-extend the low
# word of the product before dividing. This changes long Pacific legs.
@warning_ignore("integer_division")
static func clip_to_edge(point: Vector2i, toward: Vector2i, axis: int, edge: int) -> Vector2i:
	var across := 1 - axis
	var product := (toward[across] - point[across]) * (edge - point[axis])
	point[across] += Records.signed_word(product & 0xffff) / (toward[axis] - point[axis])
	point[axis] = edge
	return point


# MAIN 0x28521 and 0x28632 project a distant goal into the current chart
# window, clipping longitude first. At a strip boundary aim across the seam.
@warning_ignore("integer_division")
static func _project(ocean, window: Rect2i, at: Vector2i, goal: Vector2i) -> Vector2i:
	var strip: int = ocean.dimensions.x / ocean.STRIPS
	if at.x < strip and goal.x >= strip * 2:
		goal.x -= ocean.dimensions.x
	elif at.x >= strip * 2 and goal.x < strip:
		goal.x += ocean.dimensions.x
	var hull: int = ocean.HULL_WIDTH
	if at.x % strip == 0 and goal.x < at.x:
		return Vector2i(at.x - hull, goal.y)
	if at.x % strip == strip - hull and goal.x > at.x:
		return Vector2i(at.x + hull, goal.y)
	if at.y == 0 and goal.y < at.y:
		return Vector2i(goal.x, at.y - hull)
	if at.y == ocean.dimensions.y - hull and goal.y > at.y:
		return Vector2i(goal.x, at.y + hull)
	for axis in [0, 1]:
		if goal[axis] >= window.position[axis] and goal[axis] < window.end[axis]:
			continue
		var edge: int = window.position[axis] if goal[axis] < window.position[axis] else window.end[axis] - hull
		goal = clip_to_edge(goal, at, axis, edge)
	return goal


static func _edge_leg(ocean, window: Rect2i, at: Vector2i, goal: Vector2i) -> Vector2i:
	# 0x28521 can clip a graph edge onto land. Only in that case,
	# try neighboring water on the same window boundary.
	for side in [0, 1]:
		if goal[side] != window.position[side] and goal[side] != window.end[side] - ocean.HULL_WIDTH:
			continue
		var along: int = 1 - side
		for distance in range(1, window.size[along]):
			for sign_step in [-1, 1]:
				var nearby := goal
				nearby[along] += sign_step * distance
				if nearby == at or not window.has_point(nearby) or not ocean.can_sail_at(nearby):
					continue
				var step := local_leg(ocean, window, at, nearby)
				if step != NO_POINT:
					return step
	return NO_POINT


# MAIN 0x28447 chooses the first reachable berth. The strategic destination
# stays at the port until both the port and its approach are in the window.
static func waypoint(ocean, state: Dictionary, window: Rect2i, at: Vector2i, goal: Vector2i) -> Vector2i:
	if window.has_point(goal) and not ocean.can_sail_at(goal):
		for offset: Vector2i in ocean.Traffic.APPROACHES:
			var dock := goal + offset
			if not window.has_point(dock) or not ocean.can_sail_at(dock):
				continue
			var step := local_leg(ocean, window, at, dock)
			if step != NO_POINT:
				state.approach = [dock.x, dock.y]
				return step
		return NO_POINT
	if not window.has_point(goal):
		var projected := _project(ocean, window, at, goal)
		# MAIN 0x28144..0x28153 redirects a fleet to the chart origin
		# when its own cell is the projection. This can trap it on the
		# edge. Keep steering toward the real node until it leaves.
		if projected == at:
			return goal
		goal = projected
		if not window.has_point(goal):
			return goal
		if not ocean.water_at(goal):
			return _edge_leg(ocean, window, at, goal)
	return local_leg(ocean, window, at, goal)


# MAIN 0x2887A retries the current waypoint without extending a second run.
static func retry(ocean, state: Dictionary, window: Rect2i, at: Vector2i, cycle := false) -> void:
	if not state.has("waypoint"):
		return
	var goal := Vector2i(state.waypoint[0], state.waypoint[1])
	var next := local_leg(ocean, window, at, goal, false)
	if next != NO_POINT and next != at:
		if cycle and next != goal:
			state.blocked_bend = state.waypoint
		state.waypoint = [next.x, next.y]
