extends RefCounted

const Patron := preload("res://src/discovery_patron.gd")
const Event := preload("res://src/scenario_event.gd")
const Records := preload("res://src/scenario_records.gd")
const Counter := preload("res://src/port_counter.gd")
const RandomSource := preload("res://src/game_random.gd")
# MAIN 0x1A8E9, 0x0AFED and 0x31FD5. Initial coverage never earns a reward.
const SECTOR := 24
const GRID := Vector2i(90, 45)
const INITIAL := Rect2i(4, 8, 13, 10)
const COMPLETE := 3300

# MAIN 0x325BC selects the group-4 kind. The three lessons index person +28
# through the arrays at 0x458A2, 0x458B6 and 0x458BA, in that order.
const WORKSHOP := 1
const SURVEYOR := 2
const GUNNER := 3
const REQUIREMENTS := ["seamanship", "knowledge", "intuition"]
const LESSONS := {
	WORKSHOP: {"skill": 0x08, "fields": REQUIREMENTS, "minimum": [75, 75, 75]},
	SURVEYOR: {"skill": 0x10, "fields": REQUIREMENTS, "minimum": [70, 80, 70],
			"offer": 750, "known": 751, "missing": 752, "poor": 504, "confirm": 505, "farewell": 753},
	GUNNER: {"skill": 0x04, "fields": ["leadership", "knowledge", "courage"], "minimum": [75, 65, 80],
			"offer": 743, "known": 744, "missing": 745, "poor": 747, "confirm": 748, "farewell": 749},
}
const APPRAISAL := 20000 # MAIN 0x321DE rejects even an exact balance.
const MAP_PRICE := 1000 # MAIN 0x2A7AB and 0x2A80F, mission 11 informant.


static func valid(data: Variant) -> bool:
	if (not data is Dictionary or not data.get("cells") is Array
			or data.cells.size() > GRID.x * GRID.y - INITIAL.get_area()
			or not Event._in_range(data.get("reported"), data.cells.size() + 1)):
		return false
	if data.has("complete") and (not data.complete is bool or not data.complete
			or data.reported != data.cells.size() or data.reported + INITIAL.get_area() < COMPLETE):
		return false
	var seen := {}
	for id in data.cells:
		if not Event._in_range(id, GRID.x * GRID.y) or seen.has(int(id)) or INITIAL.has_point(point(int(id))):
			return false
		seen[int(id)] = true
	return true


@warning_ignore("integer_division")
static func point(id: int) -> Vector2i:
	return Vector2i(id % GRID.x, id / GRID.x)


static func pending(story: Dictionary) -> int:
	if not story.has("cartography"):
		return 0
	return story.cartography.cells.size() - int(story.cartography.reported)


static func total(story: Dictionary) -> int:
	return INITIAL.get_area() + story.get("cartography", {}).get("cells", []).size()


static func finished(story: Dictionary) -> bool:
	return story.get("cartography", {}).get("complete", false)


static func survey(story: Dictionary, position: Vector2i) -> void:
	if finished(story):
		return
	var center := position / SECTOR
	for y in range(maxi(0, center.y - 1), mini(GRID.y, center.y + 2)):
		for column in range(center.x - 1, center.x + 2):
			var x := posmod(column, GRID.x)
			if INITIAL.has_point(Vector2i(x, y)):
				continue
			if not story.has("cartography"):
				story.cartography = {"cells": [], "reported": 0}
			var id := y * GRID.x + x
			if id not in story.cartography.cells:
				story.cartography.cells.append(id)


static func skilled(story: Dictionary, captain: int, kind := WORKSHOP) -> bool:
	return (Event.captain_stat(story, captain, "skill_flags") & int(LESSONS[kind].skill)) != 0


static func missing(story: Dictionary, captain: int, kind := WORKSHOP) -> int:
	var lesson: Dictionary = LESSONS[kind]
	for i in lesson.fields.size():
		if Event.captain_stat(story, captain, lesson.fields[i]) < lesson.minimum[i]:
			return i
	return -1


# MAIN 0x31F2F..0x31F57 uses integer division and an unsigned 16-bit product.
@warning_ignore("integer_division")
static func tuition(story: Dictionary, captain: int) -> int:
	var divisor := Event.captain_stat(story, captain, "charm") / 5 + 1
	return mini(60000, ((5000 / divisor + 200) * 100) & 0xffff)


static func can_pay(story: Dictionary, fee: int) -> bool:
	# MAIN 0x31F6C, 0x32417 and 0x32554 compare the high word as signed.
	return story.gold >= fee and story.gold < 0x80000000


static func learn(story: Dictionary, captain: int, kind := WORKSHOP) -> bool:
	var fee := tuition(story, captain)
	if skilled(story, captain, kind) or missing(story, captain, kind) >= 0 or not can_pay(story, fee):
		return false
	story.gold -= fee
	var flags := Event.captain_stat(story, captain, "skill_flags")
	Event.write_person(story, str(captain), "skill_flags", flags | int(LESSONS[kind].skill))
	return true


static func sign(story: Dictionary, captain: int, workshop: int) -> bool:
	if not skilled(story, captain) or workshop not in Patron._patrons(WORKSHOP) or Patron.contracted(story, workshop):
		return false
	Patron.sign(story, workshop, WORKSHOP)
	# MAIN 0x31EBB clears only unreported progress when signing in person.
	if story.has("cartography"):
		story.cartography.reported = story.cartography.cells.size()
	return true


static func report(story: Dictionary, workshop: int) -> Dictionary:
	var count := pending(story)
	if not count or workshop not in Patron._patrons(WORKSHOP) or not Patron.contracted(story, workshop):
		return {}
	# MAIN 0x32047..0x320EB. Grade is independent of the contract bit.
	var gold := mini(20 * count * (5 - (Patron._contract_flags(story, workshop) & 3)),
			maxi(0, Event.MAX_GOLD - int(story.gold)))
	var previous := int(story.get("adventure_fame", 0))
	var fame := mini(5 * count, maxi(0, Event.Diplomacy.FAME_CAP - previous))
	story.gold += gold
	story.adventure_fame = previous + fame
	story.cartography.reported = story.cartography.cells.size()
	# Only reporting fills the remaining sectors, even if a prior signature cleared credit.
	if total(story) >= COMPLETE:
		story.cartography.complete = true
	return {"gold": gold, "fame": fame}


# MAIN 0x320F7..0x32239 uses the first carried treasure map, not the world chart.
static func map_site(story: Dictionary) -> int:
	for item in Event.Equipment.carried(story):
		if item >= Records.FIRST_TREASURE_ITEM and item < Records.FIRST_TREASURE_ITEM + Records.TREASURES:
			return _map_village(story, item).get("id", -1)
	return -1


static func _map_village(story: Dictionary, item: int) -> Dictionary:
	var key := "17/%d/18/8" % item
	var captain := int(story.get("flagship", {}).get("captain_id", 0))
	var layout := Records.discovery_layout(int(story.get("discovery_seed", captain)))
	var changes: Dictionary = story.get("record_overrides", {})
	var id := int(changes.get(key, layout.get(key, -1)))
	if id < 0 or id >= Records.RANDOM_VILLAGES:
		return {}
	return _village(id, changes, layout)


static func _village(id: int, changes: Dictionary, layout: Dictionary) -> Dictionary:
	var address := [Patron.Shore.VILLAGE_GROUP, id, Patron.Shore.VILLAGE_FLAGS]
	var key := "%d/%d/%d/8" % address
	return {"id": id, "key": key, "flags": int(changes.get(key, layout.get(key, Records.initial(address, 8, -1))))}


# MAIN 0x2441D compares the mission word and the low byte of the informant ID.
static func mission_map(story: Dictionary, admiral: int) -> Dictionary:
	var words: Array = story.get("common_bank", {}).get("variables", [])
	if story.get("common_block", 0) == 0 or words.size() != Event.BANK_SIZE or words[6] != 11:
		return {}
	if not Event._natural(words[17]) or (int(words[17]) & 255) != admiral or not Event._natural(words[18]):
		return {}
	var treasure := int(words[18]) & 255
	var offset := treasure - Records.FIRST_TREASURE
	if offset < 0 or offset >= Records.TREASURES:
		return {}
	return {"treasure": treasure, "item": Records.FIRST_TREASURE_ITEM + offset}


# MAIN 0x2A742..0x2A835 uses this map's village, even with another map first in the pack.
static func buy_map(story: Dictionary, admiral: int) -> Array[int]:
	var offer := mission_map(story, admiral)
	if offer.is_empty() or offer.item in Event.Equipment.carried(story):
		return [879]
	if story.gold < MAP_PRICE or story.gold >= 0x80000000: # Signed high word at 0x2A7A2.
		return [607]
	var slot := Counter.free_slot(story)
	if slot < 0:
		return [606, 880]
	var village := _map_village(story, offer.item)
	if village.is_empty():
		return [879]
	if not story.has("record_overrides"):
		story.record_overrides = {}
	story.record_overrides[village.key] = village.flags | Patron.DISCOVERED
	story["backpack_slot_%d" % slot] = offer.item
	story.gold -= MAP_PRICE
	return [606]


# Earlier pickups zeroed the village's treasure ID. Recover only a carried
# commission target at its original site, in the pending audience transaction.
static func restore_legacy_pickup(story: Dictionary) -> void:
	if story.get("common_block") != 11 or story.get("common_subblock") != 2:
		return
	var target = story.common_bank.variables[18]
	if not Event._natural(target) or target not in Event.Equipment.carried(story):
		return
	var item := Records.FIRST_TREASURE_ITEM + int(target) - Records.FIRST_TREASURE
	var captain := int(story.get("flagship", {}).get("captain_id", 0))
	var layout := Records.discovery_layout(int(story.get("discovery_seed", captain)))
	var id := int(layout.get("17/%d/18/8" % item, -1))
	var changes: Dictionary = story.get("record_overrides", {})
	if id < 0 or not (_village(id, changes, layout).flags & Patron.Shore.CHARTED):
		return
	var key := "%d/%d/%d/8" % [Patron.Shore.VILLAGE_GROUP, id, Patron.Shore.VILLAGE_FIND]
	if changes.get(key) == 0 and layout.get(key) == target:
		changes.erase(key)


# MAIN 0x2DF8F uses the instrument's graduation. 0x31CF8 and 0x32139
# use the same projection with five-degree intervals for village clues.
@warning_ignore("integer_division")
static func coordinates(x: int, y: int, graduation: int) -> Dictionary:
	var longitude := (x + 0x7bd) % (GRID.x * SECTOR)
	var latitude := 640 - y
	var west := longitude > GRID.x * SECTOR / 2
	if west:
		longitude = GRID.x * SECTOR - longitude
	return {"longitude": longitude / (6 * graduation) * graduation, "latitude": absi(latitude) * 8 / (57 * graduation) * graduation,
			"west": west, "south": latitude < 0}


static func _coordinates(site: int) -> Dictionary:
	var x := int(Records.initial([Patron.Shore.VILLAGE_GROUP, site, 0], 16, -1))
	var y := int(Records.initial([Patron.Shore.VILLAGE_GROUP, site, 2], 16, -1))
	return coordinates(x, y, 5)


# MAIN 0x31C3E checks the first 50 slots, not all 98 randomized villages.
static func rumor(story: Dictionary, captain: int, patron: int) -> Dictionary:
	if patron not in Patron._patrons() or not Patron.contracted(story, patron):
		return {}
	var layout := Records.discovery_layout(int(story.get("discovery_seed", captain)))
	var changes: Dictionary = story.get("record_overrides", {})
	for id in Records.VISIBLE_VILLAGES:
		var site := _village(id, changes, layout)
		if int(site.flags) & (Patron.Shore.HIDDEN | Patron.Shore.CHARTED):
			continue
		var rng := RandomSource.new(RandomSource.service_seed(story))
		var result: Dictionary
		if rng.below(80) <= Event.captain_stat(story, captain, "challenge_stat"):
			result = _coordinates(id)
		else:
			var x := rng.below(72)
			var y := rng.below(27)
			# 0x31CD8 compares the second draw to 50, so it always says south.
			result = {"longitude": absi(x - 36) * 5, "latitude": absi(y - 10) * 5,
					"west": x >= 36, "south": true}
		story.scenario_seed = rng.state
		return result
	return {}


static func appraise(story: Dictionary) -> Dictionary:
	var site := map_site(story)
	if site < 0 or story.gold <= APPRAISAL:
		return {}
	var result := _coordinates(site)
	var rng := RandomSource.new(RandomSource.service_seed(story))
	result.longitude += rng.below(2) * 5
	result.latitude += rng.below(2) * 5
	story.scenario_seed = rng.state
	story.gold -= APPRAISAL
	return result
