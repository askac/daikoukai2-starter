extends RefCounted

const Records := preload("res://src/scenario_records.gd")
const Yard := preload("res://src/shipyard.gd")
const Counter := preload("res://src/port_counter.gd")
const Event := preload("res://src/scenario_event.gd")
const Stores := preload("res://src/ship_stores.gd")
const RandomSource := preload("res://src/game_random.gd")
# The village record stores coordinates in its first two words and map flags at byte 6.
const VILLAGE_GROUP := 16
const VILLAGE_FLAGS := 6
const VILLAGE_FIND := 4
const VILLAGE_RATING := 5
const REPORTED := 0x10
const DISCOVERED := 0x20
const CHARTED := 0x40
const HIDDEN := 0x80
# MAIN 0x38E89..0x38EA8 uses tenths of a barrel and a visit-local bonus.
const GIFT_BARRELS := 2
const GIFT_FOOD := GIFT_BARRELS * Stores.UNITS[1]
const GOODWILL := 5
# MAIN 0x390D4, 0x391DF and 0x39438. The upper byte also has a stop
# bit (0x20), implicit when a native voyage has a shore_wait value.
const WAIT_COAST := 0x08
const WAIT_DRY := 0x10
const WAIT_VILLAGE := 0x18
const DRY_TILE := 0x59
# MAIN 0x392CA reads the two eight-word tables at DS:BC7E and DS:BC8E.
# The reference point is the northwest cell of the two-by-two hull.
const EDGES := [Vector2i(0, -1), Vector2i(1, -1), Vector2i(2, 0), Vector2i(2, 1),
		Vector2i(1, 2), Vector2i(0, 2), Vector2i(-1, 1), Vector2i(-1, 0)]
const COAST_TILES := [0x41, 0x49, 0x51, DRY_TILE] # MAIN 0x393E2..0x39444
const LEGACY_REACH := 3
# MAIN 0x387D7..0x388D9, in the order of the component selector.
const PARTS := ["hull", "turning", "drive"]
const POINTS_PER_MATERIAL := 5


static func villages(story: Dictionary) -> Dictionary:
	var sites := {}
	if not Records._load():
		return sites
	var table: Dictionary = Records.tables[str(VILLAGE_GROUP)]
	var captain := int(story.get("flagship", {}).get("captain_id", 0))
	var layout := Records.discovery_layout(int(story.get("discovery_seed", captain)))
	@warning_ignore("integer_division")
	var count: int = mini(Records.RANDOM_VILLAGES, table.bytes.size() / int(table.stride))
	for id in count:
		var x := int(Records.initial([VILLAGE_GROUP, id, 0], 16, -1))
		var y := int(Records.initial([VILLAGE_GROUP, id, 2], 16, -1))
		var key := "%d/%d/%d/8" % [VILLAGE_GROUP, id, VILLAGE_FLAGS]
		var flags := int(Records.initial([VILLAGE_GROUP, id, VILLAGE_FLAGS], 8, -1))
		var find_key := "%d/%d/%d/8" % [VILLAGE_GROUP, id, VILLAGE_FIND]
		sites[Vector2i(x, y)] = {"id": id, "key": key, "flags": int(layout.get(key, flags)),
				"find_key": find_key, "find": int(layout.get(find_key, 0))}
	return sites


static func flags(story: Dictionary, site: Dictionary) -> int:
	return int(story.get("record_overrides", {}).get(site.key, site.flags))


static func rating(story: Dictionary, id: int) -> int:
	var field := [VILLAGE_GROUP, id, VILLAGE_RATING]
	return int(story.get("record_overrides", {}).get("%d/%d/%d/8" % field, Records.initial(field, 8, -1)))


static func is_village(story: Dictionary, site: Dictionary) -> bool:
	# MAIN 0x39190. Legacy charted caches remain coast after collection.
	return not site.is_empty() and not (flags(story, site) & HIDDEN) and _treasure_id(story, site) < 0


static func landings(ocean, ship: Dictionary, tiles: PackedByteArray, sites: Dictionary) -> Dictionary:
	var choices := {}
	var cell := Vector2i(ship.x, ship.y)
	var window: Rect2i = ocean.watch_window(ship)
	for direction in EDGES.size():
		var point: Vector2i = cell + EDGES[direction]
		if not window.has_point(point):
			continue
		var index: int = point.y * ocean.dimensions.x + point.x
		if not ocean.terrain[index]:
			continue
		# MAIN 0x38FED matches the selected cell to the entire 2x2 site.
		var site: Dictionary = sites.get(Vector2i(point.x & ~1, point.y & ~1), {})
		var tile := int(tiles[index]) if index < tiles.size() else -1
		if tile >= 0 and tile not in COAST_TILES and site.is_empty():
			continue
		choices[direction] = {"point": point, "site": site, "dry": tile == DRY_TILE}
	return choices


# Old waits stored neither the direction nor the exact cell. Preserve their
# original validity and village only until the player relaunches.
static func legacy_adjacent(ocean, cell: Vector2i) -> bool:
	for y in range(maxi(0, cell.y - 1), mini(ocean.dimensions.y, cell.y + 3)):
		for unwrapped_x in range(cell.x - 1, cell.x + 3):
			var x := posmod(unwrapped_x, ocean.dimensions.x)
			var index: int = y * ocean.dimensions.x + x
			if ocean.terrain[index] != 0:
				return true
	return false


static func legacy_village(sites: Dictionary, cell: Vector2i, width: int) -> Dictionary:
	var nearest := {}
	var best := LEGACY_REACH * LEGACY_REACH + 1
	for point: Vector2i in sites:
		var dx := posmod(point.x - cell.x, width)
		dx = mini(dx, width - dx)
		var dy := point.y - cell.y
		var distance := dx * dx + dy * dy
		if distance < best:
			best = distance
			nearest = sites[point]
	return nearest


static func survey(story: Dictionary, site: Dictionary) -> bool:
	if site.is_empty() or flags(story, site) & (CHARTED | HIDDEN):
		return false
	if not story.has("record_overrides"):
		story.record_overrides = {}
	story.record_overrides[site.key] = flags(story, site) | CHARTED
	# Older saves already owed a patron reward for charting alone. Track only
	# new surveys awaiting a search, without changing the original village byte.
	if not flags(story, site) & (DISCOVERED | REPORTED):
		if not story.has("unsearched_villages"):
			story.unsearched_villages = []
		story.unsearched_villages.append(site.id)
	return true


static func _found(story: Dictionary, site: Dictionary, flag: int) -> void:
	if not story.has("record_overrides"):
		story.record_overrides = {}
	story.record_overrides[site.key] = flags(story, site) | flag
	if story.has("unsearched_villages"):
		story.unsearched_villages.erase(site.id)
		if story.unsearched_villages.is_empty():
			story.erase("unsearched_villages")


static func _treasure_id(story: Dictionary, site: Dictionary) -> int:
	var id := int(story.get("record_overrides", {}).get(site.find_key, site.find))
	return id if id in range(Records.FIRST_TREASURE, Records.FIRST_TREASURE + Records.TREASURES) else -1


static func treasure(story: Dictionary, site: Dictionary) -> int:
	if site.is_empty():
		return -1
	var current := flags(story, site)
	if current & REPORTED or not (current & CHARTED or (current & HIDDEN and current & DISCOVERED)):
		return -1
	return _treasure_id(story, site)


static func treasure_slot(story: Dictionary, id: int) -> int:
	if id < 0 or id in Counter.Equipment.carried(story):
		return -1
	# MAIN 0x38AAB..0x38AD2 replaces the matching map in place, even in a full pack.
	var map_id := Records.FIRST_TREASURE_ITEM + (id - Records.FIRST_TREASURE)
	for slot in Counter.Equipment.PACK_SLOTS:
		if story.get("backpack_slot_%d" % slot, -1) == map_id:
			return slot
	return -1


# MAIN 0x38CC7 includes only ships in service. Escorts are stored by active slot.
static func _active_ships(story: Dictionary) -> Array:
	var ships := []
	for slot in Stores.slots(story):
		if slot != 0:
			ships.append(story.escorts[str(slot)])
		elif (int(story.get("flagship_status", 0x10)) & 0x30) == 0x10:
			ships.append(story)
	return ships


# MAIN 0x38C5B and 0x38E74 use the first qualifying ship, without pooling food.
static func _supplier(story: Dictionary, gift: bool) -> Dictionary:
	for ship in _active_ships(story):
		var food := int(ship.get("food", 0))
		if (Records.signed_word(food) >= GIFT_FOOD if gift else food > 0):
			return ship
	return {}


static func treat(story: Dictionary) -> bool:
	var ship := _supplier(story, true)
	if ship.is_empty():
		return false
	ship.food -= GIFT_FOOD
	return true


# MAIN 0x39164 draws once on entry. Repeated searches use the same result.
static func spring(story: Dictionary, dry: bool) -> bool:
	var rng := RandomSource.new(RandomSource.service_seed(story))
	var roll := rng.below(100)
	story.scenario_seed = rng.state
	return not dry and Event.captain_stat(story, story.flagship.captain_id, "challenge_stat") > roll


# MAIN 0x38F0E..0x38FE6. Both draws and the attribute cost precede stowage.
static func raid(story: Dictionary) -> Dictionary:
	var captain := int(story.flagship.captain_id)
	var rng := RandomSource.new(RandomSource.service_seed(story))
	var food := (rng.below(5) + 2) * 10
	var hostile := rng.below(4) == 0
	story.scenario_seed = rng.state
	var charm := Event.captain_stat(story, captain, "charm")
	var luck := Event.captain_stat(story, captain, "challenge_stat")
	# 0x09214 takes the unsigned word minimum, then 0x38FBF subtracts a byte.
	Event.write_person(story, str(captain), "charm", (charm - mini(2, (charm - 50) & 0xffff)) & 255)
	Event.write_person(story, str(captain), "challenge_stat", maxi(0, luck - 2))
	return {"food": food, "hostile": hostile, "lost": _casualties(story, captain) if hostile else 0}


static func room(story: Dictionary, vessel: Dictionary) -> int:
	var ship: Dictionary = story if vessel.slot == 0 else story.escorts[str(vessel.slot)]
	return maxi(0, int(vessel.design.hold) - Stores.occupied(ship))


# MAIN 0x389E6..0x389F5 and 0x23BBF write back whole barrels.
@warning_ignore("integer_division")
static func stow(story: Dictionary, vessel: Dictionary, barrels: int, food: bool) -> bool:
	if barrels <= 0 or barrels > room(story, vessel):
		return false
	var ship: Dictionary = story if vessel.slot == 0 else story.escorts[str(vessel.slot)]
	var field: String = Stores.STORES[int(food)]
	var unit: int = Stores.UNITS[int(food)]
	ship[field] = (int(ship[field]) / unit + barrels) * unit
	return true


# MAIN 0x38CA6 loses a fraction of each ship's crew, truncated separately.
@warning_ignore("integer_division")
static func _casualties(story: Dictionary, captain: int) -> int:
	var strength := Event.captain_stat(story, captain, "strength") / 2
	var level := Event.captain_stat(story, captain, "sword_level")
	var loss := (100 - mini(100, strength + strength * level / 25)) / 2
	var total := 0
	for ship in _active_ships(story):
		var count := int(ship.crew) * loss / 100
		ship.crew -= count
		total += count
	return total


# MAIN 0x38D0D..0x38E3D. Mapping the coast and finding the local discovery
# are distinct actions. SNR0 10/2 checks bit 5 when the captain returns.
@warning_ignore("integer_division")
static func discover(story: Dictionary, site: Dictionary, goodwill: int) -> Dictionary:
	if not is_village(story, site) or not (flags(story, site) & CHARTED):
		return {}
	if _supplier(story, false).is_empty():
		return {"message": 428}
	var current := flags(story, site)
	if current & DISCOVERED:
		return {"message": 432}
	var captain := int(story.flagship.captain_id)
	var score := 7 * Event.captain_stat(story, captain, "intuition") / 20
	score += 3 * Event.captain_stat(story, captain, "challenge_stat") / 20
	if ((score + goodwill) & 255) <= rating(story, site.id):
		return {"message": 429}
	var kind := current & 7
	var hostile := kind in [1, 5]
	_found(story, site, DISCOVERED)
	return {"message": 430 if hostile else 431, "kind": kind, "id": site.id,
			"lost": _casualties(story, captain) if hostile else 0}


static func collect(story: Dictionary, site: Dictionary) -> int:
	var id := treasure(story, site)
	if id < 0:
		return -1
	var slot := treasure_slot(story, id)
	if slot < 0:
		return -1
	story["backpack_slot_%d" % slot] = id
	# MAIN 0x38AFC marks the find. SNR0 11/2 still scans field 4 at 0x27D3.
	_found(story, site, REPORTED)
	return id


static func part_limit(vessel: Dictionary, part: String) -> int:
	return int(vessel.condition.max_hull) if part == "hull" else int(vessel.design[part])


@warning_ignore("integer_division")
static func repair_limit(story: Dictionary, vessel: Dictionary, part: String) -> int:
	var stock := 0
	for ship in _active_ships(story):
		stock += int(ship.get("materials", 0))
	var missing := maxi(0, part_limit(vessel, part) - int(vessel.condition[part]))
	return mini(stock, (missing + POINTS_PER_MATERIAL - 1) / POINTS_PER_MATERIAL)


# MAIN 0x386F9 takes material from active holds in order, regardless of
# which ship receives the repair. A partial last step costs a whole unit.
static func repair(story: Dictionary, vessel: Dictionary, part: String, amount: int) -> bool:
	if part not in PARTS or amount <= 0 or amount > repair_limit(story, vessel, part):
		return false
	var left := amount
	for ship in _active_ships(story):
		var used := mini(left, int(ship.get("materials", 0)))
		if used > 0:
			ship.materials -= used
			left -= used
		if left == 0:
			break
	var condition: Dictionary = vessel.condition
	condition[part] = mini(part_limit(vessel, part), int(condition[part]) + amount * POINTS_PER_MATERIAL)
	if vessel.slot == 0:
		story.flagship.condition = condition
	return true
