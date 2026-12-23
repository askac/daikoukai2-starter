extends RefCounted

const Traffic := preload("res://src/fleet_traffic.gd")
const Event := preload("res://src/scenario_event.gd")
const Supplies := preload("res://src/ship_stores.gd")
const FLEET_SLOTS := Supplies.FLEET_SLOTS
const Equipment := preload("res://src/equipment.gd")
var hulls: Array = []
var stock := {}
var item_name := ""
var cargo_id := -1


# MAIN 0x14647..0x146FC. A free backpack slot receives the enemy's item first.
func award(story: Dictionary, fleet: Dictionary, items: Array, state := {}) -> int:
	var item := int(state.prize_items[0] if state.has("prize_items") else fleet.prize_item)
	if item >= 0 and item != 255 and item < items.size():
		for i in Equipment.PACK_SLOTS:
			var key := "backpack_slot_%d" % i
			if int(story.get(key, -1)) in [-1, 255]:
				story[key] = item
				item_name = items[item].name
				break
	var money := int(fleet.prize_gold)
	if state.has("gold_units"):
		money = ((int(state.gold_units) + 1) & 0xffff) * Traffic.Trade.COINS
	story.gold = (int(story.gold) + money) & 0xffffffff
	return money


@warning_ignore_start("integer_division")
# MAIN 0x14226..0x14444 pools the holds within the final battle window.
func collect(ships: Array, view: Rect2i, fleet: Dictionary, slot: String, rng, state := {}) -> void:
	var surviving := 0
	var capacity := 0
	for unit in ships:
		if unit.fleet != slot or unit.hull <= 0:
			continue
		surviving += 1
		if view.has_point(unit.cell):
			hulls.append(unit)
			capacity += int(unit.hold)
	if hulls.is_empty():
		return
	cargo_id = int(state.get("cargo_type", fleet.cargo_type))
	var goods := int(state.get("cargo_quantity", fleet.cargo_quantity)) * hulls.size() / surviving
	if cargo_id == 255:
		goods = 0
		if rng.below(2) != 0 and int(slot) % 10 in range(1, 5):
			if rng.below(10):
				cargo_id = 10 + rng.below(6)
				goods = capacity / 5
			else:
				cargo_id = 26 + rng.below(7)
				goods = capacity / 4 / 5
	goods /= hulls.size()
	stock = {"water": 0, "food": 0, "materials": 0, "ammo": 0, "cargo": goods * hulls.size()}
	for unit in hulls:
		var room := int(unit.hold) - int(unit.ammo) - goods
		for field in ["water", "food"]:
			stock[field] += (((30 + rng.below(5)) * room) & 0xffff) / 100
		stock.materials += (((2 + rng.below(2)) * room) & 0xffff) / 100
		stock.ammo += int(unit.ammo)


func transfer_limit(stores: Dictionary, capacity: int, field: String) -> int:
	var key := str(cargo_id) if field == "cargo" else field
	return mini(int(stock.get(field, 0)), Supplies.load_limit(stores, capacity, key))


func take(stores: Dictionary, capacity: int, field: String, quantity: int) -> bool:
	var key := str(cargo_id) if field == "cargo" else field
	if quantity > int(stock.get(field, 0)) or not Supplies.load_units(stores, capacity, key, quantity):
		return false
	stock[field] -= quantity
	return true


static func captains(story: Dictionary) -> Array:
	return Event.ScenarioShips.available_captains(story)


func capture(story: Dictionary, chosen: Dictionary, captain: int, name: String) -> bool:
	if not chosen in hulls or not captain in captains(story) or name.strip_edges().is_empty():
		return false
	var escorts: Dictionary = story.get("escorts", {})
	for i in range(1, FLEET_SLOTS):
		if escorts.has(str(i)) or story.get("prepared_ships", {}).has(str(i)):
			continue
		var ship := {"source_fleet": chosen.fleet, "source_slot": int(chosen.ship), "name": name,
				"captain": captain, "crew": mini(int(chosen.crew) / 10, int(chosen.crew_capacity)),
				"water": 0, "food": 0, "materials": 0, "ammo": 0, "morale": 60}
		if chosen.has("stock"):
			ship.stock = chosen.stock.duplicate()
		var design := Event.ScenarioShips.next_design(story)
		if design >= Event.ScenarioShips.DESIGN_SLOTS:
			return false
		if design != i:
			ship.design_slot = design
		for key in Traffic.CONDITION:
			ship[key] = int(chosen[key])
		escorts[str(i)] = ship
		story.escorts = escorts
		Event.write_person(story, str(captain), "role", 2)
		if captain == 75:
			story.matthew_role = 2
		hulls.erase(chosen)
		return true
	return false
@warning_ignore_restore("integer_division")


static func valid_cargo(cargo: Variant) -> bool:
	if not cargo is Dictionary or cargo.size() > Supplies.GOODS_SLOTS:
		return false
	for id in cargo:
		if not id is String or str(int(id)) != id or not Event._in_range(int(id), 128) or not Event._in_range(cargo[id], 65536):
			return false
	return true


static func valid_armament(ship: Dictionary) -> bool:
	if not ship.has("guns") and not ship.has("gun_type"):
		return true
	return Event._in_range(ship.get("guns"), 256) and Event._in_range(ship.get("gun_type"), 8)


static func valid_escorts(world: Dictionary, story: Dictionary) -> bool:
	var escorts = story.escorts
	if not escorts is Dictionary or escorts.size() >= FLEET_SLOTS:
		return false
	var assigned := [story.flagship.captain_id]
	var designs := [int(story.flagship.get("design_slot", 0))]
	for slot in escorts:
		if str(int(slot)) != slot or int(slot) < 1 or int(slot) >= FLEET_SLOTS or not escorts[slot] is Dictionary:
			return false
		var ship: Dictionary = escorts[slot]
		if not valid_armament(ship) or not Supplies.valid_duties(ship):
			return false
		var design = ship.get("design_slot", int(slot))
		if not Event._in_range(design, Event.ScenarioShips.DESIGN_SLOTS) or int(design) in designs:
			return false
		designs.append(int(design))
		var spec := Traffic.design(world, ship)
		if spec.is_empty() or not Traffic.valid_condition(ship, spec, true) or not Event._in_range(ship.get("crew"), int(spec.crew_capacity) + 1):
			return false
		if not ship.get("name") is String or ship.name.strip_edges().is_empty() or not Event._in_range(ship.get("captain"), 120):
			return false
		var captain := int(ship.captain)
		if captain >= world.captain_navigation.size() or captain in assigned or int(story.get("people", {}).get(str(captain), {}).get("role", 0)) != 2:
			return false
		assigned.append(captain)
		for key in Supplies.STORES:
			if not Event._in_range(ship.get(key), 65536):
				return false
		if (not valid_cargo(ship.get("cargo", {})) or not Event._in_range(ship.get("morale", 60), 101)
				or Supplies.occupied(ship) > spec.hold):
			return false
	return true
