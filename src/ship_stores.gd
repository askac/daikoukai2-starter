extends RefCounted

# MAIN 0x2C20C. Water and food are stored in tenths of a barrel.
const FLEET_SLOTS := 10 # MAIN 0x140D4
const GOODS_SLOTS := 5 # MAIN 0x141DA
const STORES := ["water", "food", "materials", "ammo"]
const UNITS := [10, 10, 1, 1]
# MAIN 0x369DB: +9 is sailing, +8 is lookout duty. Deck hands take the remainder.
const DEFAULT_SAILING := 50
const DEFAULT_LOOKOUT := 25


# MAIN 0x246B9 exchanges whole ships. Native slot zero stays on the
# admiral, so keep the sailing order separate from the storage keys.
static func slots(story: Dictionary) -> Array[int]:
	var result: Array[int] = []
	var escorts: Dictionary = story.get("escorts", {})
	for slot in story.get("formation", range(FLEET_SLOTS)):
		if slot == 0 or escorts.has(str(slot)):
			result.append(slot)
	return result


# MAIN 0x1C5FD clears the active flag only when the entire fleet has zero hull.
# A whale-damaged escort can change captains or be repaired after the encounter.
static func has_hull(story: Dictionary) -> bool:
	if int(story.flagship.get("condition", {}).get("hull", 1)) > 0:
		return true
	for ship in story.get("escorts", {}).values():
		if int(ship.hull) > 0:
			return true
	return false


# MAIN 0x2BE63..0x2BF8E checks the sailing detail of every ship before
# dividing the fleet's smaller total reserve by its combined crew.
@warning_ignore("integer_division")
static func provision_days(story: Dictionary) -> int:
	var crew := 0
	var food := 0
	var water := 0
	for slot in slots(story):
		var ship: Dictionary = story if slot == 0 else story.escorts[str(slot)]
		var count := int(ship.get("crew", 0))
		if count * duties(ship)[0] / 100 == 0:
			return -1
		crew += count
		food += int(ship.get("food", 0))
		water += int(ship.get("water", 0))
	return mini(food & 0xffff, water & 0xffff) / maxi(crew, 1)


static func arrange(story: Dictionary, order: Array) -> bool:
	var remaining := slots(story)
	if remaining.size() < 2 or order.size() != remaining.size():
		return false
	for slot in order:
		if not slot is int or slot not in remaining:
			return false
		remaining.erase(slot)
	# Empty slots follow the selected ships (MAIN 0x24738).
	var formation := order.duplicate()
	for slot in FLEET_SLOTS:
		if slot not in formation:
			formation.append(slot)
	if formation == range(FLEET_SLOTS):
		story.erase("formation")
	else:
		story.formation = formation
	return true


static func duties(ship: Dictionary) -> Array[int]:
	var split: Array = ship.get("crew_split", [DEFAULT_SAILING, DEFAULT_LOOKOUT])
	return [int(split[0]), int(split[1]), 100 - int(split[0]) - int(split[1])]


static func valid_duties(ship: Dictionary) -> bool:
	if not ship.has("crew_split"):
		return true
	var split = ship.crew_split
	if not split is Array or split.size() != 2:
		return false
	for value in split:
		if typeof(value) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(value) or value != floor(value) or value < 0 or value > 100:
			return false
	return split[0] + split[1] <= 100


# MAIN 0x23507..0x23613 cycles sailing -> lookout -> deck -> sailing.
static func adjust_duty(ship: Dictionary, duty: int, delta: int) -> void:
	var parts := duties(ship)
	if duty < 0 or duty >= parts.size() or delta not in [-1, 1] or parts[duty] + delta not in range(101):
		return
	var other := (duty + 1) % parts.size()
	if delta > 0 and parts[other] == 0:
		other = (other + 1) % parts.size()
	parts[duty] += delta
	parts[other] -= delta
	if parts[0] == DEFAULT_SAILING and parts[1] == DEFAULT_LOOKOUT:
		ship.erase("crew_split")
	else:
		ship.crew_split = parts.slice(0, 2)


static func cargo_total(stores: Dictionary) -> int:
	var total := 0
	for quantity in stores.get("cargo", {}).values():
		total += int(quantity)
	return total


@warning_ignore("integer_division")
static func occupied(stores: Dictionary) -> int:
	var total := cargo_total(stores)
	for i in STORES.size():
		total += int(stores.get(STORES[i], 0)) / int(UNITS[i])
	return total


# MAIN 0x23FDC. The transfer counter uses whole barrels and one
# manifest entry per kind of goods. Supply keys come from STORES.
@warning_ignore("integer_division")
static func load_limit(ship: Dictionary, capacity: int, key: String) -> int:
	var room := maxi(0, capacity - occupied(ship))
	var i := STORES.find(key)
	if i >= 0:
		return mini(room, (0xffff - int(ship.get(key, 0))) / int(UNITS[i]))
	if not key.is_valid_int() or int(key) not in range(128) or str(int(key)) != key:
		return 0
	var cargo: Dictionary = ship.get("cargo", {})
	if not cargo.has(key) and cargo.size() >= GOODS_SLOTS:
		return 0
	return mini(room, 0xffff - int(cargo.get(key, 0)))


static func load_units(ship: Dictionary, capacity: int, key: String, count: int) -> bool:
	if count <= 0 or count > load_limit(ship, capacity, key):
		return false
	var i := STORES.find(key)
	if i >= 0:
		ship[key] = int(ship.get(key, 0)) + count * int(UNITS[i])
	else:
		var cargo: Dictionary = ship.get("cargo", {})
		cargo[key] = int(cargo.get(key, 0)) + count
		ship.cargo = cargo
	return true


# MAIN 0x23932..0x23A34 offers only whole barrels in group 27/5.
@warning_ignore("integer_division")
static func units(ship: Dictionary, key: String) -> int:
	var i := STORES.find(key)
	if i < 0:
		return int(ship.get("cargo", {}).get(key, 0))
	return int(ship.get(key, 0)) / int(UNITS[i])


static func pool_slots() -> int:
	return STORES.size() + GOODS_SLOTS # MAIN 0x23F30


# MAIN 0x23C25..0x23E4B shares nine temporary entries across the fleet.
# The selected ship is written back in full (0x23B39..0x23C11).
static func allocate(ship: Dictionary, capacity: int, pool: Dictionary, key: String, count: int) -> bool:
	var delta := count - units(ship, key)
	if count < 0 or delta == 0 or delta > int(pool.get(key, 0)):
		return false
	if delta > 0:
		if not load_units(ship, capacity, key, delta):
			return false
	else:
		if not pool.has(key) and pool.size() >= pool_slots():
			return false
		var i := STORES.find(key)
		if i >= 0:
			ship[key] = count * int(UNITS[i])
		elif count > 0:
			ship.cargo[key] = count
		else:
			ship.cargo.erase(key)
	pool[key] = int(pool.get(key, 0)) - delta
	if pool[key] == 0:
		pool.erase(key)
	for i in STORES.size():
		var field: String = STORES[i]
		ship[field] = units(ship, field) * int(UNITS[i])
	return true


# MAIN 0x36482, 0x36585 and 0x368AB visit operational holds in fleet-slot order.
static func scenario_cargo(story: Dictionary, world: Dictionary, operation: String, item: int, quantity: int) -> int:
	var total := 0
	var remaining := quantity
	var key := str(item)
	for slot in slots(story):
		var stores: Dictionary
		if slot == 0:
			if not story.has("flagship") or (int(story.get("flagship_status", 0x10)) & 0x30) != 0x10:
				continue
			stores = story
		else:
			stores = story.get("escorts", {}).get(str(slot), {})
			if stores.is_empty():
				continue
		var spec := preload("res://src/fleet_traffic.gd").design(world, story.flagship if slot == 0 else stores)
		if not spec.has("hold"):
			return -1
		var room := maxi(0, int(spec.hold) - occupied(stores))
		var cargo: Dictionary = stores.get("cargo", {})
		var aboard := int(cargo.get(key, 0))
		match operation:
			"read_free_cargo_space":
				total += room
			"load_cargo":
				if room > 0 and (cargo.has(key) or cargo.size() < GOODS_SLOTS):
					var loaded := mini(room, remaining)
					cargo[key] = aboard + loaded
					stores.cargo = cargo
					remaining -= loaded
				if remaining == 0:
					break
			"unload_cargo":
				var removed := mini(aboard, remaining)
				remaining -= removed
				total += aboard - removed
				if removed == aboard:
					cargo.erase(key)
				elif removed > 0:
					cargo[key] = aboard - removed
	return total & 0xffff
