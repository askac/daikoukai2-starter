extends RefCounted

const Traffic := preload("res://src/fleet_traffic.gd")
const Course := preload("res://src/fleet_course.gd")
# MAIN 0x362B7 group 8. These are the fields accessed by the battle events.
const BYTES := {27: "order", 28: "target", 33: "cargo_type", 38: "home_port", 40: "fleet_status", 41: "flags", 42: "admiral"}
const WORDS := {0: "x", 2: "y", 4: "destination_x", 6: "destination_y", 12: "route_cursor",
		34: "cargo_quantity", Traffic.Trade.FUNDS_OFFSET: "gold_units"}
var world: Dictionary
var current_port := -1
var fleets: Dictionary:
	get: return world.get("fleets", {})
var changed_courses := {}


func field(address: Array, width: int) -> String:
	if address[0] != 8 or not fleets.has(str(int(address[1]))):
		return ""
	return (BYTES if width == 8 else WORDS).get(int(address[2]), "")


func read(story: Dictionary, slot: String, key: String) -> Variant:
	var fleet: Dictionary = fleets[slot]
	if key in ["x", "y"] and fleet.get("ships", []).is_empty() and fleet.admiral == story.get("flagship", {}).get("captain_id", -1):
		if story.has("voyage"):
			return story.voyage[key]
		if story.get("mooring", {}).get("port", -1) == current_port and current_port >= 0:
			return int(story.mooring[key])
		var ports: Array = world.get("ports", [])
		if current_port >= 0 and current_port < ports.size():
			var harbor: Dictionary = ports[current_port]
			return harbor.get("anchorage", harbor.position)[int(key == "y")]
	var state: Dictionary = story.get("traffic", {}).get(slot, {})
	if state.has(key):
		return state[key]
	match key:
		"flags": return int(fleet.get("flags", Traffic.ACTIVE_FLAG)) & (~1 if not Traffic.active(state, fleet) else 0xff)
		"target": return fleet.return_port
		"gold_units": return Traffic.Records.initial([8, int(slot), Traffic.Trade.FUNDS_OFFSET], 16, -1)
		"x", "y": return fleet.position[int(key == "y")]
		"destination_x", "destination_y": return fleet.destination[int(key == "destination_y")]
	return fleet.get(key)


func write(story: Dictionary, slot: String, key: String, value: int) -> void:
	if not story.has("traffic"):
		story.traffic = {}
	if not story.traffic.has(slot):
		story.traffic[slot] = Traffic.initial(fleets[slot])
	story.traffic[slot][key] = value
	if key in ["x", "y", "destination_x", "destination_y", "route_cursor", "target", "order"]:
		changed_courses[slot] = true


# MAIN 0x37E8D and 0x37DAB. A2 invokes D1 for order 7 against the
# protagonist. Resolve the target's current position before plotting the course.
func update_target(story: Dictionary, slot: String, player: int, current_port: int) -> bool:
	if not fleets.has(slot):
		return false
	var order := int(read(story, slot, "order"))
	var target := int(read(story, slot, "target"))
	# MAIN 0x37EA7 tests group 1, player record +13 (rank).
	if order == 4:
		if story.get("rank", 0) <= 0:
			return true
		target = player
	if order in [0, 1, 2, 3, 9]:
		if target >= world.ports.size():
			return false
		var port: Array = world.ports[target].position
		write(story, slot, "destination_x", int(port[0]))
		write(story, slot, "destination_y", int(port[1]))
	elif target == player:
		if story.has("voyage"):
			write(story, slot, "destination_x", int(story.voyage.x))
			write(story, slot, "destination_y", int(story.voyage.y))
		elif current_port >= 0 and current_port < world.ports.size():
			var port: Array = world.ports[current_port].position
			write(story, slot, "destination_x", int(port[0]))
			write(story, slot, "destination_y", int(port[1]))
		else:
			return false
	else:
		var fleet_id := int(story.get("people", {}).get(str(target), {}).get("fleet", -1))
		if fleet_id < 0:
			for id in fleets:
				if fleets[id].admiral == target:
					fleet_id = int(id)
					break
		if not fleets.has(str(fleet_id)):
			return false
		write(story, slot, "destination_x", int(read(story, str(fleet_id), "x")))
		write(story, slot, "destination_y", int(read(story, str(fleet_id), "y")))
	write(story, slot, "route_cursor", 0x4000)
	return true


func finish(story: Dictionary) -> bool:
	for slot in changed_courses:
		var state: Dictionary = story.traffic[slot]
		if not Traffic.active(state, fleets[slot]):
			continue
		if not world.has("route_nodes") or not world.has("ports"):
			return false
		var order := int(read(story, slot, "order"))
		var end := Vector2i(int(read(story, slot, "destination_x")), int(read(story, slot, "destination_y")))
		if order == 0:
			var target := int(read(story, slot, "target"))
			if target < 0 or target >= world.ports.size():
				return false
			var p: Array = world.ports[target].position
			end = Vector2i(p[0], p[1])
		# A scenario may recall a merchant while it waits in port.
		if state.has("port_wait"):
			for city in world.ports:
				if city.position[0] == state.x and city.position[1] == state.y:
					if not city.has("anchorage"):
						return false
					state.x = int(city.anchorage[0])
					state.y = int(city.anchorage[1])
					break
			state.erase("port_wait")
			state.erase("berth")
		var course := Course.plot(world, Vector2i(state.x, state.y), end)
		if course.is_empty():
			return false
		state.course = course
		state.leg = 0
		state.new_leg = true
		state.error = 0
	changed_courses.clear()
	return true
