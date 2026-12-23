extends RefCounted

const Yard := preload("res://src/shipyard.gd")
const Ships := preload("res://src/scenario_ships.gd")
const Stores := preload("res://src/ship_stores.gd")
const Traffic := preload("res://src/fleet_traffic.gd")
const Event := preload("res://src/scenario_event.gd")
const Prize := preload("res://src/naval_prize.gd")
const CAPACITY := 5 # MAIN 0x2C6C0 sets the per-port berth limit.
const SCRIPTED_HULL := ["scripted_hull", "scripted_max_hull"]

enum Work { STORE, DEPLOY, SWAP }


static func ships_at(story: Dictionary, street: String) -> Dictionary:
	return story.get("docked_ships", {}).get(street, {})


static func store(story: Dictionary, street: String, slot: int) -> bool:
	var fleet: Dictionary = story.get("escorts", {})
	var moored := ships_at(story, street)
	if slot <= 0 or not fleet.has(str(slot)) or moored.size() >= CAPACITY:
		return false
	var ship: Dictionary = fleet[str(slot)]
	var captain := int(ship.captain)
	_park(moored, ship, slot)
	fleet.erase(str(slot))
	if fleet.is_empty():
		story.erase("escorts")
	_set_moored(story, street, moored)
	Yard.assign_role(story, captain, 6)
	return true


static func deploy(story: Dictionary, street: String, design: int) -> bool:
	var moored := ships_at(story, street)
	var captains := Ships.available_captains(story)
	var slot := Ships.free_escort_slot(story)
	if not moored.has(str(design)) or captains.is_empty() or slot < 0:
		return false
	var ship: Dictionary = moored[str(design)]
	ship.captain = captains[0]
	moored.erase(str(design))
	if not story.has("escorts"):
		story.escorts = {}
	story.escorts[str(slot)] = ship
	_set_moored(story, street, moored)
	Yard.assign_role(story, captains[0], 2)
	return true


static func swap(story: Dictionary, world: Dictionary, street: String, slot: int, design: int) -> bool:
	var fleet: Dictionary = story.get("escorts", {})
	var moored := ships_at(story, street)
	var active := active_ship(story, world, slot)
	if active.is_empty() or not moored.has(str(design)):
		return false
	var reserved: Dictionary = moored[str(design)]
	var spec := Traffic.design(world, reserved)
	if spec.is_empty():
		return false
	if slot == 0 and not can_park_flagship(story, world):
		return false
	reserved.crew = mini(int(active.crew), int(spec.crew_capacity))
	reserved.morale = int(active.get("morale", 50))
	if slot == 0:
		_select_flagship(story, reserved, spec)
	else:
		reserved.captain = int(active.captain)
		fleet[str(slot)] = reserved
	moored.erase(str(design))
	_park(moored, active, slot)
	return true


static func active_ship(story: Dictionary, world: Dictionary, slot: int) -> Dictionary:
	if slot != 0:
		return story.get("escorts", {}).get(str(slot), {})
	if not story.has("flagship") or (int(story.get("flagship_status", 0x10)) & 0xb0) != 0x10:
		return {}
	var lead: Dictionary = story.flagship
	var vessels := Yard.fleet(story, world)
	var index := vessels.find_custom(func(vessel): return vessel.slot == 0)
	if index < 0:
		return {}
	var record: Dictionary = vessels[index].condition.duplicate()
	record.merge({"type_id": int(lead.type_id), "name": lead.name, "crew": int(story.get("crew", 0)),
			"morale": int(story.get("morale", 50)), "guns": int(story.get("flagship_guns", 0)),
			"gun_type": int(story.get("flagship_status", 0x10)) & 7})
	for key in ["design_slot", "source_fleet", "source_slot", "stock", "figurehead", "layout", "material"]:
		if lead.has(key):
			record[key] = lead[key]
	for key in SCRIPTED_HULL:
		if story.has(key):
			record[key] = story[key]
	for field in Stores.STORES:
		record[field] = int(story.get(field, 0))
	for field in ["cargo", "crew_split"]:
		if story.has(field):
			record[field] = story[field]
	return record


static func can_park_flagship(story: Dictionary, world: Dictionary) -> bool:
	var ship := active_ship(story, world, 0)
	if ship.is_empty():
		return false
	var spec := Traffic.design(world, ship)
	return (not spec.is_empty() and Traffic.valid_condition(ship, spec, true)
			and Stores.occupied(ship) <= int(spec.hold) and Prize.valid_cargo(ship.get("cargo", {})))


static func _select_flagship(story: Dictionary, ship: Dictionary, spec: Dictionary) -> void:
	var condition := {}
	for field in Traffic.CONDITION:
		condition[field] = int(ship[field])
	var lead := {"captain_id": int(story.flagship.captain_id), "name": ship.name, "type_id": int(spec.type_id),
			"condition": condition, "design_slot": int(ship.design_slot)}
	for field in ["source_fleet", "source_slot", "stock", "figurehead", "layout", "material"]:
		if ship.has(field):
			lead[field] = ship[field]
	story.flagship = lead
	story.ship_template = lead.type_id
	story.flagship_guns = int(spec.guns)
	story.flagship_status = 0x10 | int(spec.gun_type)
	for key in SCRIPTED_HULL:
		if ship.has(key):
			story[key] = int(ship[key])
		else:
			story.erase(key)
	for field in Stores.STORES + ["crew", "morale"]:
		story[field] = int(ship[field])
	for field in ["cargo", "crew_split"]:
		if ship.has(field):
			story[field] = ship[field]
		else:
			story.erase(field)


static func _park(moored: Dictionary, ship: Dictionary, slot: int) -> void:
	var design := int(ship.get("design_slot", slot))
	ship.design_slot = design
	ship.erase("captain")
	ship.crew = 0
	moored[str(design)] = ship


static func _set_moored(story: Dictionary, street: String, moored: Dictionary) -> void:
	var docks: Dictionary = story.get("docked_ships", {})
	if moored.is_empty():
		docks.erase(street)
	else:
		docks[street] = moored
	if docks.is_empty():
		story.erase("docked_ships")
	else:
		story.docked_ships = docks


static func valid(ocean, story: Dictionary, docks: Variant) -> bool:
	if not docks is Dictionary:
		return false
	var designs := Ships.occupied_designs(story)
	for street in docks:
		if not ocean.Market.is_capital(ocean.world, ocean.harbor(street)):
			return false
		var moored = docks[street]
		if not moored is Dictionary or moored.is_empty() or moored.size() > CAPACITY:
			return false
		for key in moored:
			if key != str(int(key)) or not Event._in_range(int(key), Ships.DESIGN_SLOTS) or designs.has(int(key)):
				return false
			var ship = moored[key]
			if (not ship is Dictionary or ship.has("captain") or ship.get("crew") != 0 or not Prize.valid_armament(ship) or not Stores.valid_duties(ship)
					or ship.get("design_slot") != int(key) or not ship.get("name") is String or ship.name.strip_edges().is_empty()):
				return false
			var spec := Traffic.design(ocean.world, ship)
			if spec.is_empty() or not Traffic.valid_condition(ship, spec, true):
				return false
			for field in Stores.STORES:
				if not Event._in_range(ship.get(field), 65536):
					return false
			if (not Prize.valid_cargo(ship.get("cargo", {})) or Stores.occupied(ship) > int(spec.hold)
					or not Event._in_range(ship.get("morale", 50), 101)):
				return false
			designs[int(key)] = true
	return true
