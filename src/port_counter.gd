extends RefCounted

const Equipment := preload("res://src/equipment.gd")
const Event := preload("res://src/scenario_event.gd")
const Records := Event.Records
const RandomSource := preload("res://src/game_random.gd")
# MAIN 0x16FD5..0x17025 reads group 13 +29. The fourth slot only
# appears in periods 6..8 of the 72-period port clock.
const STOCK_OFFSET := 29
const DAY_SLOTS := 3
const COINS := 100 # Group 17 +16 is the price in hundreds.
enum Shopping { BUY, SELL }


static func for_sale(story: Dictionary, city: int) -> Array[int]:
	var result: Array[int] = []
	if not Event._in_range(city, Records.STREET_PORT_COUNT):
		return result
	var period := int(story.time) % preload("res://src/game_session.gd").PERIODS_PER_DAY
	for index in DAY_SLOTS + int(period >= 6 and period < 9):
		var offset := STOCK_OFFSET + index
		var id := int(story.get("record_overrides", {}).get("13/%d/%d/8" % [city, offset], Records.initial([13, city, offset], 8, -1)))
		if id != 255:
			result.append(id)
	return result


static func free_slot(story: Dictionary) -> int:
	for index in Equipment.PACK_SLOTS:
		if int(story.get("backpack_slot_%d" % index, -1)) in [-1, 255]:
			return index
	return -1


# MAIN 0x2E1AA checks duplicates only for equipment. At 0x2E311
# the merchant halves the price word before multiplying by 100.
@warning_ignore("integer_division")
static func quote(visit: Dictionary, items: Array, work: Shopping, id: int, bargained := false) -> Dictionary:
	if not Event._in_range(id, items.size()):
		return {}
	var story: Dictionary = visit.story
	var carried := Equipment.carried(story)
	var changes: Dictionary = story.get("record_overrides", {})
	var units := int(changes.get("17/%d/16/16" % id, Records.initial([17, id, 16], 16, -1)))
	if work == Shopping.BUY:
		if id not in for_sale(story, visit.port):
			return {}
		if not story.get("gold", 0):
			return {"message": 236}
		if free_slot(story) < 0:
			return {"message": 237}
		if id in carried and int(items[id].kind) < 7:
			return {"message": 332}
		if story.gold < units * COINS:
			return {"message": 239}
		return {"price": units * COINS}
	if work != Shopping.SELL or id not in carried:
		return {}
	if id in Equipment.equipped(story, items).values():
		return {"message": 333}
	var field := "17/%d/18/8" % id
	var power := int(items[id].power)
	if id >= Records.FIRST_TREASURE_ITEM and id < Records.FIRST_TREASURE_ITEM + Records.TREASURES:
		power = int(Records.discovery_layout(story.get("discovery_seed", visit.protagonist_id)).get(field, power))
	if not int(changes.get(field, power)):
		return {"message": 929}
	var price := units / 2 * COINS
	if bargained:
		price += price * Event.captain_stat(story, visit.protagonist_id, "charm") / 200
	return {"price": price}


# MAIN 0x2E360. The initial refusal draws once, even at maximum luck.
static func bargain(visit: Dictionary) -> bool:
	var rng := RandomSource.new(RandomSource.service_seed(visit.story))
	var roll := rng.below(100)
	visit.story.scenario_seed = rng.state
	return roll <= Event.captain_stat(visit.story, visit.protagonist_id, "challenge_stat")


static func shop(visit: Dictionary, items: Array, work: Shopping, id: int, bargained := false) -> bool:
	var offer := quote(visit, items, work, id, bargained)
	if not offer.has("price"):
		return false
	var story: Dictionary = visit.story
	if work == Shopping.BUY:
		story["backpack_slot_%d" % free_slot(story)] = id
		story.gold -= offer.price
		return true
	if not Equipment.remove_first(story, id):
		return false
	story.gold = mini(Event.MAX_GOLD, int(story.gold) + offer.price)
	return true
