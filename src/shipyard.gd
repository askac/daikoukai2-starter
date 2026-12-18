extends RefCounted

const Traffic := preload("res://src/fleet_traffic.gd")
const Ships := preload("res://src/scenario_ships.gd")
const Stores := preload("res://src/ship_stores.gd")
const Event := preload("res://src/scenario_event.gd")
const Market := preload("res://src/port_market.gd")
const RandomSource := preload("res://src/game_random.gd")
const LABELS := preload("res://src/ship_labels.tres")

enum Work { NEW, USED, REPAIR, SELL, OVERHAUL, RENAME, INDUSTRY, ARMAMENT, FIGUREHEAD, LAYOUT }

# MAIN 0x30522..0x30565 charges for all three deficits together.
const REPAIR_PER_POINT := 20
# The native overhaul remains a separate service for the hull ceiling.
const OVERHAUL_PER_POINT := 60
const STANDARD_MATERIAL := 2 # Group 10 designs use the base price (8 + 2 tenths).
# MAIN 0x3070C, 0x3086C. The armament prices at DS:0892 are indexed
# by the low three bits of the ship's status byte.
const FIGUREHEAD_PRICE := 500
const ARMAMENT_PRICES := [0, 360, 80, 40, 250, 40, 5, 600]


static func fleet(story: Dictionary, world: Dictionary) -> Array:
	var vessels := []
	if story.has("flagship") and int(story.get("flagship_status", 0x10)) & 0x10:
		var ship: Dictionary = story.flagship
		var design := Traffic.design(world, ship)
		if not design.is_empty():
			design.guns = int(story.get("flagship_guns", 0))
			design.gun_type = int(story.get("flagship_status", 0x10)) & 7
			var condition := {"hull": int(story.get("scripted_hull", design.hull)),
					"max_hull": int(story.get("scripted_max_hull", design.max_hull)),
					"turning": int(design.turning), "drive": int(design.drive)}
			condition.merge(ship.get("condition", {}), true)
			vessels.append({"slot": 0, "name": ship.name, "condition": condition, "design": design,
					"ceiling": maxi(int(design.max_hull), int(story.get("scripted_max_hull", 0)))})
	var escorts: Dictionary = story.get("escorts", {})
	for slot in range(1, Stores.FLEET_SLOTS):
		var ship: Dictionary = escorts.get(str(slot), {})
		var design := Traffic.design(world, ship)
		if not design.is_empty():
			vessels.append({"slot": slot, "name": ship.name, "condition": ship, "design": design,
					"ceiling": int(design.max_hull)})
	if story.has("formation"):
		vessels.sort_custom(func(a, b): return story.formation.find(a.slot) < story.formation.find(b.slot))
	return vessels


static func can_order(story: Dictionary) -> bool:
	return (story.has("flagship") and (int(story.get("flagship_status", 0x10)) & 0x30) == 0x10
			and Ships.next_design(story) < Ships.DESIGN_SLOTS)


static func available_slot(story: Dictionary) -> int:
	return Ships.free_escort_slot(story) if can_order(story) else -1


# MAIN 0x2FC17 asks for an active ship when there is no free captain
# or sailing berth. A finished order may already occupy its own berth.
static func needs_trade(story: Dictionary, berth: int) -> bool:
	if not story.has("flagship") or (int(story.get("flagship_status", 0x10)) & 0x30) != 0x10 or berth == 0:
		return false
	return (Ships.available_captains(story).is_empty() or
			((berth < 0 or berth >= Stores.FLEET_SLOTS) and Ships.free_escort_slot(story) < 0))


static func collect(story: Dictionary, world: Dictionary, port: int, player: int, captain: int) -> bool:
	var slot := Ships.yard_slot(story, port)
	if slot < 0 or (slot > 0 and captain not in Ships.available_captains(story)):
		return false
	var ship: Dictionary = story.prepared_ships[str(slot)]
	var assigned := Ships.commission(story, world, player, ship.name, port, captain)
	if assigned < 0:
		return false
	assign_role(story, assigned, 1 if assigned == player else 2)
	return true


# MAIN 0x30125 filters each regional plan against the live industry.
static func plans(story: Dictionary, world: Dictionary, city: Dictionary) -> Array[int]:
	var result: Array[int] = []
	var industry := Market.industry(story, city)
	for type_id in world.shipyard.plans[city.shipyard]:
		if world.ship_types[type_id].industry <= industry:
			result.append(int(type_id))
	return result


# MAIN 0x20154..0x20299 keeps the last three ports, including sold
# positions. On a miss it draws from the eligible prefix of the local
# table, then from the commerce pool. Duplicate types are independent.
@warning_ignore("integer_division")
static func arrive(story: Dictionary, world: Dictionary, city: Dictionary) -> void:
	var rules: Dictionary = world.shipyard
	var history: Array = story.get("used_ships", [])
	var index := history.find_custom(func(row): return row.port == city.id)
	if index >= 0:
		history.push_front(history.pop_at(index))
		return
	var stock := []
	var choices: Array = rules.plans[city.shipyard]
	var count := plans(story, world, city).size()
	# Continue the last arrival draw. A legacy save already on the street
	# uses its saved market seed or game clock on the first visit.
	var rng := RandomSource.new(story.get("voyage", {}).get("weather_seed", story.get("market_seed", story.time)))
	if count > 0:
		for i in int(rules.local_draws):
			stock.append(int(choices[rng.below(count)]))
	var pool: Array = rules.used_pool
	var available := mini(pool.size(), Market.commerce(story, city) / int(rules.commerce_step) + 1)
	for i in int(rules.pool_draws):
		stock.append(int(pool[rng.below(available)]))
	while stock.size() < rules.slots:
		stock.append(255)
	history.push_front({"port": int(city.id), "stock": stock})
	if history.size() > rules.ports:
		history.pop_back()
	story.used_ships = history


static func valid_stock(world: Dictionary, history: Variant) -> bool:
	if not history is Array or history.is_empty() or history.size() > world.shipyard.ports:
		return false
	var seen := {}
	for row in history:
		if (not row is Dictionary or not Event._in_range(row.get("port"), Event.Records.STREET_PORT_COUNT)
				or seen.has(int(row.port)) or not row.get("stock") is Array or row.stock.size() != world.shipyard.slots):
			return false
		for id in row.stock:
			if id != 255 and not Event._in_range(id, world.ship_types.size()):
				return false
		seen[int(row.port)] = true
	return true


static func used_stock(story: Dictionary, port: int) -> Array:
	for row in story.get("used_ships", []):
		if row.port == port:
			return row.stock
	return []


@warning_ignore_start("integer_division")
# MAIN 0x30078. Design 24 alone offers all six materials unconditionally.
static func material_count(story: Dictionary, world: Dictionary, city: Dictionary, type_id: int) -> int:
	var count: int = world.shipyard.materials.size()
	if type_id == 24:
		return count
	return mini(count, 3 + maxi(0, Market.industry(story, city) - 500) / 200)


# 0x2FE21 uses the integer mean of the market's ten price indices.
# Quoted amounts are rounded down to tens. Used ships start at base price.
static func price(story: Dictionary, city: Dictionary, type_id: int, material := STANDARD_MATERIAL) -> int:
	var base := int(Traffic.layout_limits(type_id).price)
	var units := (base * 4 / 5 + base * material / 10) & 0xffff
	var market: Array = story.get("market_indices", {}).get(city.street, city.market_indices)
	var total := 0
	for value in market:
		total += int(value)
	return units * (50 + total / market.size()) / 100 * 10


# MAIN 0x302C3. The yard counts down at midnight, including days at sea.
static func days(story: Dictionary, city: Dictionary, design: Dictionary) -> int:
	return (100 - Market.industry(story, city) / 50) * int(design.design_hull) / 100


static func order(story: Dictionary, world: Dictionary, city: Dictionary, type_id: int,
		ship_name: String, material: int, layout: Dictionary, bid := -1) -> bool:
	if (type_id not in plans(story, world, city) or ship_name.strip_edges().is_empty() or not can_order(story)
			or Ships.yard_slot(story, city.id) >= 0 or not Event._in_range(material, material_count(story, world, city, type_id))):
		return false
	var design: Dictionary = world.ship_types[type_id]
	var cost := price(story, city, type_id, material)
	if Traffic.hold_size(design.merged({"type_id": type_id}), layout) < 0 or not _accepted(story, cost, bid):
		return false
	var request := {"port": int(city.id), "days": days(story, city, design), "name": ship_name.strip_edges(),
			"material": material, "layout": layout.duplicate()}
	if not Ships.prepare(story, type_id, request):
		return false
	story.gold -= cost if bid < 0 else bid
	return true


static func used_hull(design: Dictionary) -> int:
	var limit := int(design.commissioned_hull)
	return limit - limit / 15 # MAIN 0x2F3B3


static func buy(story: Dictionary, world: Dictionary, city: Dictionary, index: int,
		captain: int, ship_name: String, bid := -1) -> bool:
	var offers := used_stock(story, city.id)
	if not Event._in_range(index, offers.size()) or offers[index] == 255:
		return false
	var type_id := int(offers[index])
	var cost := price(story, city, type_id)
	if (available_slot(story) < 0 or captain not in Ships.available_captains(story) or ship_name.strip_edges().is_empty()
			or not _accepted(story, cost, bid) or not add_escort(story, world, type_id, captain, ship_name, true)):
		return false
	story.gold -= cost if bid < 0 else bid
	offers[index] = 255
	return true


# MAIN 0x2FECF multiplies before the division, rounding the bid down.
static func minimum_bid(story: Dictionary, cost: int) -> int:
	var charm := Event.captain_stat(story, int(story.flagship.captain_id), "charm")
	return cost * (500 - charm) / 500


# 0x2FF07..0x2FF57. Only an untrained accountant consumes a draw.
static func advice(story: Dictionary, cost: int) -> int:
	const Management := preload("res://src/fleet_management.gd")
	const Contracts := preload("res://src/navigator_contract.gd")
	var accountant := Management.holder(story, Management.Role.ACCOUNTANT)
	if accountant < 0 or not story.has("flagship"):
		return -1
	var floor_price := minimum_bid(story, cost)
	if int(Contracts.person(story, accountant).skill_flags) & 2:
		return floor_price
	var rng := RandomSource.new(RandomSource.service_seed(story))
	var percent := 95 + rng.below(10)
	story.scenario_seed = rng.state
	return floor_price * percent / 100


static func _accepted(story: Dictionary, cost: int, bid: int, credit := 0) -> bool:
	var funds := int(story.gold) + credit
	if story.get("yard_refused", false):
		return false
	if bid == -1:
		return cost <= funds
	if not story.has("flagship") or bid < 0 or bid > mini(cost, funds):
		return false
	if bid >= minimum_bid(story, cost):
		return true
	var rng := RandomSource.new(RandomSource.service_seed(story))
	if rng.below(5) == 0:
		story.yard_refused = true
	story.scenario_seed = rng.state
	return false


static func quote(vessel: Dictionary, work: Work, story: Dictionary, city: Dictionary) -> int:
	var condition: Dictionary = vessel.condition
	var limit := int(condition.max_hull)
	var missing := maxi(0, limit - int(condition.hull))
	if work == Work.SELL:
		var ship: Dictionary = story.flagship if vessel.slot == 0 else condition
		return price(story, city, vessel.design.type_id, ship.get("material", STANDARD_MATERIAL)) / 2
	for key in ["turning", "drive"]:
		missing += maxi(0, int(vessel.design[key]) - int(condition[key]))
	var restored := maxi(0, int(vessel.ceiling) - limit) if work == Work.OVERHAUL else 0
	return missing * REPAIR_PER_POINT + restored * OVERHAUL_PER_POINT


static func add_escort(story: Dictionary, world: Dictionary, type_id: int, captain: int, ship_name: String, used := false) -> bool:
	var slot := available_slot(story)
	var name_value := ship_name.strip_edges()
	if slot < 0 or name_value.is_empty() or captain not in Ships.available_captains(story) or not Event._in_range(type_id, world.ship_types.size()):
		return false
	var ship := _vessel(world, type_id, name_value, used)
	ship.captain = captain
	var design_slot := Ships.next_design(story)
	if design_slot != slot:
		ship.design_slot = design_slot
	if not story.has("escorts"):
		story.escorts = {}
	story.escorts[str(slot)] = ship
	assign_role(story, captain, 2)
	return true


static func _vessel(world: Dictionary, type_id: int, name_value: String, used: bool, order := {}) -> Dictionary:
	var design: Dictionary = world.ship_types[type_id]
	var hull := used_hull(design) if used else int(design.commissioned_hull)
	if order.has("material"):
		hull = Traffic.built_hull(design, order.material)
	var ship := {"type_id": type_id, "name": name_value, "hull": hull,
			"max_hull": hull, "turning": int(design.turning), "drive": int(design.drive),
			"crew": 0, "water": 0, "food": 0, "materials": 0, "ammo": 0, "morale": 50}
	for field in ["layout", "material", "design_slot"]:
		if order.has(field):
			ship[field] = order[field]
	if used:
		var limits := Traffic.layout_limits(type_id)
		if limits.mounts != mountings(design):
			ship.layout = {"crew": int(design.crew_capacity), "mounts": int(limits.mounts)}
	return ship


# MAIN 0x2F8F6. A used purchase selects a stock position. Collection
# uses the paid order and credits the old vessel only on delivery.
static func trade_terms(story: Dictionary, world: Dictionary, city: Dictionary, slot: int, index := -1) -> Dictionary:
	const Dock := preload("res://src/dock_storage.gd")
	var berth := Ships.yard_slot(story, city.id) if index == -1 else -1
	if story.get("yard_refused", false) or not needs_trade(story, berth):
		return {}
	var old := Dock.active_ship(story, world, slot)
	var old_design := Traffic.design(world, old)
	if old_design.is_empty():
		return {}
	var ship: Dictionary
	var cost := 0
	if index == -1:
		if berth < 1:
			return {}
		var order: Dictionary = story.prepared_ships[str(berth)]
		if order.days != 0:
			return {}
		ship = _vessel(world, order.type_id, order.name, false, order)
	else:
		var offers := used_stock(story, city.id)
		if not Event._in_range(index, offers.size()) or offers[index] == 255:
			return {}
		var type_id := int(offers[index])
		cost = price(story, city, type_id)
		ship = _vessel(world, type_id, world.ship_types[type_id].type_name, true)
		ship.design_slot = int(old.get("design_slot", slot))
	var spec := Traffic.design(world, ship)
	if spec.is_empty():
		return {}
	ship.crew = mini(int(old.crew), int(spec.crew_capacity))
	ship.guns = mini(int(old_design.guns), mountings(spec))
	ship.gun_type = int(old_design.gun_type) if ship.guns else 0
	ship.morale = int(old.get("morale", 50))
	if old.has("crew_split"):
		ship.crew_split = old.crew_split
	if slot != 0:
		ship.captain = old.captain
	var credit := price(story, city, old_design.type_id, old.get("material", STANDARD_MATERIAL)) / 2
	var unloaded := {}
	if index == -1 and Stores.occupied(old) <= spec.hold:
		for key in Stores.STORES + ["cargo"]:
			if old.has(key):
				ship[key] = old[key]
	else:
		# 0x2F9E3 reopens the loading counter with whole barrels only.
		for field in Stores.STORES:
			var units := Stores.units(old, field)
			if units > 0:
				unloaded[field] = units
		for key in old.get("cargo", {}):
			if old.cargo[key] > 0:
				unloaded[key] = int(old.cargo[key])
	return {"ship": ship, "slot": slot, "credit": credit, "cost": cost, "berth": berth, "unloaded": unloaded,
			"crew_loss": int(old.crew) - int(ship.crew), "gun_loss": int(old_design.guns) - int(ship.guns)}


static func trade_in(story: Dictionary, world: Dictionary, city: Dictionary, slot: int, index := -1,
		ship_name := "", bid := -1) -> Dictionary:
	var terms := trade_terms(story, world, city, slot, index)
	if terms.is_empty():
		return {}
	var ship: Dictionary = terms.ship
	var payment := int(terms.cost) if bid == -1 else bid
	var balance := int(story.gold) + int(terms.credit) - payment
	if balance < 0 or balance > 0xffffffff:
		return {}
	if index == -1:
		if bid != -1:
			return {}
		Ships.release_order(story, str(terms.berth))
	else:
		if ship_name.strip_edges().is_empty() or not _accepted(story, terms.cost, bid, terms.credit):
			return {}
		ship.name = ship_name.strip_edges()
		used_stock(story, city.id)[index] = 255
	if slot == 0:
		preload("res://src/dock_storage.gd")._select_flagship(story, ship, Traffic.design(world, ship))
	else:
		story.escorts[str(slot)] = ship
	story.gold = balance
	return terms
@warning_ignore_restore("integer_division")


static func sale_needs_confirmation(vessel: Dictionary) -> bool:
	return (vessel.slot == 0 or vessel.condition.crew > 0 or Stores.cargo_total(vessel.condition) > 0
			or Stores.STORES.any(func(field): return vessel.condition[field] > 0))


static func service(story: Dictionary, world: Dictionary, slot: int, work: Work, city := {},
		confirmed := false, successor := -1) -> bool:
	if work == Work.SELL and city.is_empty():
		return false
	for vessel in fleet(story, world):
		if int(vessel.slot) != slot:
			continue
		var price := quote(vessel, work, story, city)
		if work == Work.SELL:
			# MAIN 0x2FBAC and 0x305E3..0x306A6. Transfer the flag before
			# releasing the displaced captain and discarding the old hold.
			const Management := preload("res://src/fleet_management.gd")
			if (sale_needs_confirmation(vessel) and not confirmed) or price <= 0 or int(story.gold) > 0xffffffff - price:
				return false
			if slot == 0:
				if successor <= 0 or not Management.change_captain(story, world, successor, int(story.flagship.captain_id)):
					return false
				slot = successor
			if not Management.discard(story, slot):
				return false
			story.gold += price
			return true
		if work not in [Work.REPAIR, Work.OVERHAUL] or price <= 0 or price > int(story.gold):
			return false
		var condition: Dictionary = vessel.condition
		if work == Work.OVERHAUL:
			condition.max_hull = maxi(int(condition.max_hull), int(vessel.ceiling))
		condition.hull = int(condition.max_hull)
		for key in ["turning", "drive"]:
			condition[key] = int(vessel.design[key])
		if slot == 0:
			story.flagship.condition = condition
		story.gold -= price
		return true
	return false


static func rename_ship(story: Dictionary, slot: int, ship_name: String) -> bool:
	var ship: Dictionary = story.get("flagship", {}) if slot == 0 else story.get("escorts", {}).get(str(slot), {})
	var name_value := ship_name.strip_edges()
	if ship.is_empty() or name_value.is_empty() or name_value == ship.name:
		return false
	ship.name = name_value
	return true


# MAIN 0x3090A and 0x309D6 draw for rare stock once on entering
# the service, before selecting the first ship.
@warning_ignore("integer_division")
static func stock(story: Dictionary, city: Dictionary, captain: int, work: Work) -> int:
	var commerce := Market.commerce(story, city)
	var industry := Market.industry(story, city)
	var luck := Event.captain_stat(story, captain, "challenge_stat")
	var figure := work == Work.FIGUREHEAD
	var count := mini(8, 1 + commerce / 100) if figure else mini(6, 1 + (commerce + industry) / 200)
	var threshold := 800 if figure else 900
	if commerce > threshold and industry > threshold and luck > threshold / 10:
		var rng := RandomSource.new(RandomSource.service_seed(story))
		if rng.below(20) == 0:
			count += 1
			if figure and rng.below(luck) >= 90:
				count += 1
		story.scenario_seed = rng.state
	return count


static func mountings(spec: Dictionary) -> int:
	return int(spec.capacity) - int(spec.hold) - int(spec.crew_capacity)


static func armament_limit(spec: Dictionary, kind: int) -> int:
	return maxi(0, mountings(spec) - (int(spec.guns) if kind == spec.gun_type else 0))


static func part_price(work: Work, kind: int, quantity := 1) -> int:
	if work == Work.FIGUREHEAD and kind > 0 and kind <= Traffic.FIGUREHEADS:
		return kind * kind * FIGUREHEAD_PRICE
	if work == Work.ARMAMENT and kind > 0 and kind < ARMAMENT_PRICES.size() and quantity > 0:
		return int(ARMAMENT_PRICES[kind]) * quantity
	return -1


static func _arm(story: Dictionary, slot: int, kind: int, count: int) -> void:
	if slot == 0:
		story.flagship_status = (int(story.get("flagship_status", 0x10)) & ~7) | kind
		story.flagship_guns = count
	else:
		story.escorts[str(slot)].gun_type = kind
		story.escorts[str(slot)].guns = count


# MAIN 0x308DD..0x308FC adds only when the chosen type matches.
static func install(story: Dictionary, world: Dictionary, slot: int, work: Work, available: int, kind: int, quantity := 1) -> bool:
	var price := part_price(work, kind, quantity)
	if kind > available or price < 0 or price > story.gold:
		return false
	for vessel in fleet(story, world):
		if vessel.slot != slot:
			continue
		if work == Work.FIGUREHEAD:
			var ship: Dictionary = story.flagship if slot == 0 else story.escorts[str(slot)]
			ship.figurehead = kind
		else:
			var spec: Dictionary = vessel.design
			if quantity > armament_limit(spec, kind):
				return false
			_arm(story, slot, kind, quantity + (int(spec.guns) if spec.gun_type == kind else 0))
		story.gold -= price
		return true
	return false


# MAIN 0x2F867..0x2F8B9 rejects an overfilled hold, then trims the
# existing crew and installed count to the new allocation.
static func rearrange(story: Dictionary, world: Dictionary, slot: int, layout: Dictionary) -> bool:
	for vessel in fleet(story, world):
		if vessel.slot != slot:
			continue
		var spec: Dictionary = vessel.design
		var stores: Dictionary = story if slot == 0 else story.escorts[str(slot)]
		var hold := Traffic.hold_size(spec, layout)
		var price := int(Traffic.layout_limits(spec.type_id).price)
		if hold < Stores.occupied(stores) or price > story.gold:
			return false
		var ship: Dictionary = story.flagship if slot == 0 else stores
		ship.layout = layout.duplicate()
		stores.crew = mini(int(stores.get("crew", 0)), int(layout.crew))
		if spec.guns > layout.mounts:
			_arm(story, slot, int(spec.gun_type), int(layout.mounts))
		story.gold -= price
		return true
	return false


static func assign_role(story: Dictionary, captain: int, role: int) -> void:
	Event.write_person(story, str(captain), "role", role)
	if captain == 75:
		story.matthew_role = role
