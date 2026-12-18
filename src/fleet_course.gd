extends RefCounted

# MAIN 0x27952 expands from the destination. Match the importer's first
# discovery and slot-order tie breaks when a scenario replaces an itinerary.
static func _nearest(nodes: Array, point: Vector2i, width: int) -> int:
	var best := -1
	var distance := 0x7fffffff
	for i in nodes.size():
		var p: Array = nodes[i].position
		var dx := absi(point.x - int(p[0]))
		var dy := point.y - int(p[1])
		dx = mini(dx, width - dx)
		var squared := dx * dx + dy * dy
		if squared <= distance:
			distance = squared
			best = i
	return best


static func plot(world: Dictionary, start: Vector2i, destination: Vector2i) -> Array:
	var nodes: Array = world.route_nodes
	var first := _nearest(nodes, start, world.size[0])
	var goal := _nearest(nodes, destination, world.size[0])
	if first < 0 or goal < 0:
		return []
	var queue := [goal]
	var costs := {goal: 0}
	var parents := {goal: []}
	var cursor := 0
	while not costs.has(first) and cursor < queue.size():
		var here: int = queue[cursor]
		cursor += 1
		for link in nodes[here].links:
			var other := int(link[0])
			if other in parents[here] or not nodes[other].links.any(func(back): return back[0] == here):
				continue
			var cost := int(costs[here]) + int(link[1])
			if not costs.has(other):
				queue.append(other)
				costs[other] = cost
				parents[other] = []
			parents[other].append(here)
			costs[other] = mini(costs[other], cost)
	var at := first
	var course := [nodes[first].position]
	while at != goal:
		var next := -1
		for link in nodes[at].links:
			var other := int(link[0])
			if other in parents.get(at, []) and costs[other] + link[1] == costs[at]:
				next = other
				break
		if next < 0:
			return []
		at = next
		course.append(nodes[at].position)
	if course.back()[0] != destination.x or course.back()[1] != destination.y:
		course.append([destination.x, destination.y])
	return course
