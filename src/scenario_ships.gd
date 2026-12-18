extends RefCounted

const Stores := preload("res://src/ship_stores.gd")
# MAIN 0x36978 limits player ship designs to the first 40 group-10 records.
const DESIGN_SLOTS := 40

static func available_captains(story: Dictionary) -> Array[int]:
	var available: Array[int] = []
	var roster: Array = story.get("navigators", [story.get("navigator", -1)])
	var lead := int(story.get("flagship", {}).get("captain_id", -1))
	for sailor in roster:
		var id := int(sailor)
		if id in [-1, 255] or id == lead or id in available:
			continue
		# Older saves recorded recruitment in the roster before FB stored the job.
		var role := int(story.get("people", {}).get(str(id), {}).get("role", 6))
		if id == 75:
			role = int(story.get("matthew_role", role))
		if role > 2:
			available.append(id)
	return available


static func occupied_designs(story: Dictionary) -> Dictionary:
	var used := {}
	if story.has("flagship") and int(story.get("flagship_status", 0x10)) & 0x30:
		used[int(story.flagship.get("design_slot", 0))] = true
	for pool in [story.get("escorts", {}), story.get("prepared_ships", {})]:
		for key in pool:
			used[int(pool[key].get("design_slot", int(key)))] = true
	for pool in story.get("docked_ships", {}).values():
		for key in pool:
			used[int(key)] = true
	return used


static func next_design(story: Dictionary) -> int:
	var used := occupied_designs(story)
	var design := 0
	while used.has(design):
		design += 1
	return design


static func free_escort_slot(story: Dictionary) -> int:
	var escorts: Dictionary = story.get("escorts", {})
	var prepared: Dictionary = story.get("prepared_ships", {})
	for slot in range(1, Stores.FLEET_SLOTS):
		if not escorts.has(str(slot)) and not prepared.has(str(slot)):
			return slot
	return -1


static func yard_slot(story: Dictionary, port: int) -> int:
	var prepared: Dictionary = story.get("prepared_ships", {})
	for key in prepared:
		if prepared[key].get("port", -1) == port:
			return int(key)
	return -1


# MAIN 0x1DA29 decrements the unfinished orders in every port.
static func advance_orders(story: Dictionary) -> void:
	for ship in story.get("prepared_ships", {}).values():
		if ship.has("days") and ship.days > 0:
			ship.days -= 1


static func prepare(story: Dictionary, type_id: int, order := {}) -> bool:
	var prepared: Dictionary = story.get("prepared_ships", {})
	var slot := 0
	if story.has("flagship") and int(story.get("flagship_status", 0x10)) & 0x30:
		slot = 1
	while story.get("escorts", {}).has(str(slot)) or prepared.has(str(slot)):
		slot += 1
	var design := next_design(story)
	# MAIN 0x16BDA can reserve a yard berth beyond the ten sailing slots.
	var limit := DESIGN_SLOTS if order.has("material") else Stores.FLEET_SLOTS
	if slot >= limit or design >= DESIGN_SLOTS:
		return false
	prepared[str(slot)] = {"type_id": type_id, "design_slot": design}
	prepared[str(slot)].merge(order)
	story.prepared_ships = prepared
	if slot == 0:
		story.ship_template = type_id
	return true


static func release_order(story: Dictionary, key: String) -> void:
	story.prepared_ships.erase(key)
	if story.prepared_ships.is_empty():
		story.erase("prepared_ships")


static func commission(story: Dictionary, world: Dictionary, player: int, name_value: String, port := -1, chosen := -1) -> int:
	var prepared: Dictionary = story.get("prepared_ships", {})
	# Opening saves made before berth allocation carry only the prepared type.
	if prepared.is_empty() and story.get("ship_template", -1) >= 0 and not story.has("flagship"):
		prepared["0"] = {"type_id": int(story.ship_template), "design_slot": 0}
	for berth in (DESIGN_SLOTS if port >= 0 else Stores.FLEET_SLOTS):
		var key := str(berth)
		if not prepared.has(key) or prepared[key].get("port", -1) != port or prepared[key].get("days", 0) > 0:
			continue
		var slot := berth if berth < Stores.FLEET_SLOTS else free_escort_slot(story)
		if slot < 0:
			return -1
		var type_id := int(prepared[key].type_id)
		if type_id < 0 or type_id >= world.get("ship_types", []).size():
			return -1
		var spec: Dictionary = world.ship_types[type_id]
		var hull := int(spec.commissioned_hull)
		if prepared[key].has("material"):
			hull = preload("res://src/fleet_traffic.gd").built_hull(spec, int(prepared[key].material))
		var condition := {"hull": hull, "max_hull": hull, "turning": int(spec.turning), "drive": int(spec.drive)}
		var ship := {"type_id": type_id, "name": name_value}
		for field in ["layout", "material"]:
			if prepared[key].has(field):
				ship[field] = prepared[key][field]
		if int(prepared[key].design_slot) != slot:
			ship.design_slot = int(prepared[key].design_slot)
		var captain := player
		if slot == 0:
			if story.has("flagship") and (int(story.get("flagship_status", 0x10)) & 0x10):
				return -1
			if story.has("flagship"):
				for field in ["cargo", "crew_split", "flagship_status", "scripted_hull", "scripted_max_hull"]:
					story.erase(field)
				for field in ["flagship_guns", "crew", "water", "food", "materials", "ammo"]:
					story[field] = 0
			if story.has("last_battle"):
				ship.condition = condition
			ship.captain_id = player
			story.flagship = ship
			story.ship_template = type_id
			story.ship_collected = true
		else:
			var available := available_captains(story)
			if available.is_empty() or story.get("escorts", {}).has(str(slot)):
				return -1
			if chosen >= 0 and not chosen in available:
				return -1
			captain = chosen if chosen >= 0 else available[0]
			ship.merge(condition)
			ship.merge({"captain": captain, "crew": 0, "water": 0, "food": 0, "materials": 0, "ammo": 0, "morale": 50})
			if not story.has("escorts"):
				story.escorts = {}
			story.escorts[str(slot)] = ship
		if story.has("prepared_ships"):
			release_order(story, key)
		return captain
	return -1
