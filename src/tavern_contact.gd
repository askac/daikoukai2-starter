extends RefCounted

const Event := preload("res://src/scenario_event.gd")
const Records := Event.Records
const Market := preload("res://src/port_market.gd")
const Maps := preload("res://src/cartography.gd")
const Shore := Maps.Patron.Shore
const Stores := preload("res://src/ship_stores.gd")
const RandomSource := preload("res://src/game_random.gd")
# MAIN 0x2BB8B..0x2BC6B, group 5 +18 and the protagonist's group 3 +49.
const PRESENT := 8
const HOST := 0x40
const RESTRICTED := 0x10
const PORTRAIT_BASE := 97
const FEE := 10 # MAIN 0x2B9D1..0x2BA02.
const REACTIONS := [314, 315, 316, 317, 318, 319, 320, 315]
const ORDER_MESSAGES := [542, 542, 542, 550, 551, 543, 543, 543, 549, 548]
const SPECIALTY_PORTS := 40 # MAIN 0x2B707 tests just these street markets.
enum Action { SHARE, GIFT, INVESTIGATE, ASK }
enum Question { JOB, LIKES, AGE }
var story: Dictionary
var world: Dictionary
var opening
var city: int
var captain: int
var restricted: bool
var host := -1
var id := -1
var flags: int
var kind: int


func _init(visit: Dictionary, source, charts: Dictionary = {}, reading := false) -> void:
	story = visit.story
	opening = source
	city = visit.port
	captain = visit.protagonist_id
	world = charts
	restricted = (Event.captain_stat(story, captain, "flags") & RESTRICTED) != 0
	for index in Event.TAVERN_CONTACTS:
		if Records.initial([5, index, 14], 8, -1) != city:
			continue
		var status := int(story.get("record_overrides", {}).get("5/%d/18/8" % index, Records.initial([5, index, 18], 8, -1)))
		if not status & PRESENT:
			continue
		if status & HOST:
			if not restricted and host < 0:
				host = index
		elif id < 0 and (reading or not restricted or status & 1):
			id = index
			flags = status
			kind = (flags >> 4) & 3


func message(record: int) -> String:
	return opening.page(record, opening.service_messages)


func greeting(drink: String) -> String:
	if host >= 0:
		return message(17) % [Records.display_name([3, captain, 0], story), drink]
	var text := message(18) % drink
	if restricted and id >= 0:
		text += "\n" + message(307 if days() == 0 else 308)
	return text


func enter() -> bool:
	if id < 0 or story.gold < FEE:
		return false
	story.gold -= FEE
	return true


func relation() -> int:
	return int(Event.contact_relation(id, story))


func _gain(amount: int) -> void:
	Event.raise_contact(id, story, relation(), amount)


func _draw(bound: int) -> int:
	var rng := RandomSource.new(RandomSource.service_seed(story))
	var result := rng.below(bound)
	story.scenario_seed = rng.state
	return result


# MAIN 0x2AF92..0x2AFB5 excludes charted but unsearched locations.
func discoveries() -> Array[int]:
	var result: Array[int] = []
	var changes: Dictionary = story.get("record_overrides", {})
	for site in Records.FIRST_TREASURE:
		var status := int(changes.get("16/%d/6/8" % site, 0))
		if status & Shore.DISCOVERED and not status & Shore.HIDDEN:
			result.append(site)
	return result


@warning_ignore("integer_division")
func share(site: int) -> String:
	if restricted or site not in discoveries():
		return message(312)
	var text := message(313)
	var gain := Shore.rating(story, site) / 10 + 1
	# 0x2B030 clears the daily bit before testing it for personalities 2 and 3.
	if kind >= 2:
		text += message(REACTIONS[int(story.record_overrides["16/%d/6/8" % site]) & 7])
		gain *= 2
		story.erase("tavern_shared")
	if not story.get("tavern_shared", false):
		_gain(gain)
		story.tavern_shared = true
	return text


func gifts() -> Array[int]:
	var result: Array[int] = []
	for item in Event.Equipment.carried(story):
		if (int(Records.initial([17, item, 19], 8, -1)) & 15) in [10, 11]:
			result.append(item)
	return result


# MAIN 0x2B06B..0x2B1D8. The thank-you depends on the pre-gift relation.
func give(item: int) -> String:
	if restricted or item not in gifts() or not Event.Equipment.remove_first(story, item):
		return message(330 if flags & 1 else 331)
	var group := int(Records.initial([17, item, 19], 8, -1)) & 15
	var gain := mini(10, int(story.get("record_overrides", {}).get("17/%d/18/8" % item, Records.initial([17, item, 18], 8, -1))))
	var text := message(321)
	if (kind == 0 and group == 10) or (kind == 1 and group == 11) or kind == 3:
		text += message(324 if kind == 3 else 322 + kind)
		gain *= 2
		if relation() >= 80:
			text += "\n" + message(325)
	_gain(gain)
	return text


func days() -> int:
	return int(story.get("record_overrides", {}).get(Event.CONTACT_DAYS % id, -1))


@warning_ignore("integer_division")
func willing() -> bool:
	return restricted or relation() >= 80 / (1 + (flags & 1))


func categories(nation: int) -> Array:
	return opening.investigation_labels[int(nation == Event.Diplomacy.STATELESS)]


# MAIN 0x2B1E3..0x2B2BA uses the raw 0x10 bit, not a boolean, in the divisor.
@warning_ignore("integer_division")
func commission(nation: int, category: int, from_job := false) -> bool:
	if (not Event._in_range(nation, Event.CONTACT_NATIONS) or not Event._in_range(category, Event.CONTACT_GROUPS.size() - 1)
			or not (from_job and investigation_job()) and (days() >= 0 or not willing())):
		return false
	var wait := (110 - relation()) / (5 * (1 + (RESTRICTED if restricted else 0))) + _draw(3)
	if not story.has("record_overrides"):
		story.record_overrides = {}
	story.record_overrides[Event.CONTACT_ORDER % id] = (category << 4) | nation
	story.record_overrides[Event.CONTACT_DAYS % id] = wait
	return true


func _port(index: int) -> String:
	return Records.display_name([12, index, 4], story)


func _coordinates(x: int, y: int) -> String:
	var point := Maps.coordinates(x, y, 1)
	return message(127 if point.south else 126) % point.latitude + message(129 if point.west else 128) % point.longitude


# 0x2B36D reads the live group 8 header, not the one at the time of the request.
func _fleet(slot: int, number: int) -> String:
	var key := str(slot)
	var fleet: Dictionary = world.fleets.get(key, {})
	var state: Dictionary = story.get("traffic", {}).get(key, {})
	if fleet.is_empty() or not Event.Traffic.active(state, fleet):
		return message(556) % number
	var admiral := int(state.get("admiral", fleet.admiral))
	var text := message(541) % Records.display_name([3, admiral, 13], story)
	var order := int(state.get("order", fleet.order))
	var target := int(state.get("target", fleet.return_port))
	if Event._in_range(order, ORDER_MESSAGES.size()):
		var action := message(ORDER_MESSAGES[order])
		if order == 4:
			text += action
		elif order in [5, 6, 7, 8]:
			text += action % Records.display_name([3, target, 13], story)
		else:
			text += action % _port(target)
	var good := int(state.get("cargo_type", fleet.cargo_type))
	if Event._in_range(good, world.goods.size()):
		text += "\n" + message(544) % world.goods[good].name
	return text + "\n" + message(553) + _coordinates(state.get("x", fleet.position[0]), state.get("y", fleet.position[1])) + message(554)


func report() -> Array[String]:
	var pages: Array[String] = []
	if days() != 0:
		return pages
	var order := int(story.record_overrides[Event.CONTACT_ORDER % id])
	var nation := order & 15
	var category := order >> 4
	var header := message(538) + "\n"
	if nation != Event.Diplomacy.STATELESS:
		header += message(539) % Records.guild_info.countries[nation]
	pages.append(header + message(540) % categories(nation)[category])
	var first: int = Event.CONTACT_GROUPS[category]
	for slot in range(first, Event.CONTACT_GROUPS[category + 1]):
		pages.append(_fleet(nation * Event.CONTACT_GROUPS.back() + slot, slot - first + 1))
	return pages


func finish_report() -> void:
	if days() == 0:
		story.record_overrides.erase(Event.CONTACT_ORDER % id)
		story.record_overrides.erase(Event.CONTACT_DAYS % id)


func likes() -> String:
	if _draw(50) >= relation():
		return message(403)
	_gain((kind & 0xfe) + 2)
	return message(405 + kind)


func age() -> String:
	return message(404) % Records.initial([5, id, 13], 8, -1) if relation() > 80 else message(403)


func has_job() -> bool:
	return story.get("common_block", 0) != 0 and story.get("common_subblock", 0) != 0


func _word(index: int) -> int:
	var words: Array = story.get("common_bank", {}).get("variables", [])
	return int(words[index]) if words.size() == Event.BANK_SIZE and Event._natural(words[index]) else -1


func investigation_job() -> bool:
	return has_job() and _word(6) in [4, 12]


func _market_hint(item: int) -> String:
	if not Event._in_range(item, world.goods.size()):
		return message(399)
	var goods: String = world.goods[item].name
	for index in mini(SPECIALTY_PORTS, world.ports.size()):
		var port: Dictionary = world.ports[index]
		var special: Dictionary = port.get("specialty", {})
		if special.get("id", -1) == item and Market.commerce(story, port) >= special.commerce:
			return message(400) % [goods, _port(index)]
	# The descending source scan retains the last match, the lowest region.
	for index in world.trade_regions.size():
		for offer in world.trade_regions[index].offers:
			if offer.id == item:
				return message(202) % goods + message(385 + index) + message(203)
	return message(399)


# MAIN 0x2B536..0x2B82D reads common words 6, 17 and 18.
func job_hint() -> String:
	if not has_job():
		return ""
	var job := _word(6)
	var target := _word(17) & 255
	var item := _word(18)
	match job:
		9: return message(586)
		10: return message(587)
		5: return message(589)
		11:
			for carried in Event.Equipment.carried(story):
				if carried + (Records.FIRST_TREASURE - Records.FIRST_TREASURE_ITEM) == item:
					return message(1018) % Records.display_name([17, carried, 0], story)
				if carried == item:
					if not story.get("tavern_shared", false):
						_gain(10)
						story.tavern_shared = true
					return message(1019) % Records.display_name([17, carried, 0], story)
			return message(588 if target == 255 else 589)
	if job in [1, 7, 8] and target == city:
		return message(585)
	if job in [1, 2, 6]:
		if _draw(150) >= Event.captain_stat(story, captain, "charm") + relation() and not restricted:
			return message(399)
		if job != 1:
			return _market_hint(item)
	if not Event._in_range(target, world.ports.size()):
		return message(399)
	var port: Dictionary = world.ports[target]
	if job == 1 and port.has("trade_region"):
		return message(401) % _port(target) + message(385 + int(port.trade_region)) + message(402)
	var text := ""
	if job == 3:
		text = message(590) % _port(target)
	elif job in [7, 8] and Event._in_range(item, Records.guild_info.countries.size()):
		text = message(591 if item < 4 else 592) % Records.guild_info.countries[item] + message(593) % _port(target)
	else:
		return message(399)
	return text + _coordinates(port.position[0], port.position[1]) + message(594)


# MAIN 0x2A1E5..0x2A337. Fellow patrons can locate a debtor or map seller.
@warning_ignore("integer_division")
func _informant() -> String:
	var target := _word(17)
	if _word(6) not in [5, 11] or not Event._in_range(target, Event.person_catalog().size()) or target % 3 != city % 3:
		return ""
	if _word(6) == 11:
		var item := _word(18)
		var carried := Event.Equipment.carried(story)
		if item in carried or item - (Records.FIRST_TREASURE - Records.FIRST_TREASURE_ITEM) in carried:
			return ""
	var sailor := Market.Contracts.person(story, target)
	if sailor.port != 255:
		var port: Dictionary = world.ports[int(sailor.port)]
		var name := _port(sailor.port)
		return message(599) % [sailor.name, sailor.surname, name] + "\n" + message(600) % name + _coordinates(port.position[0], port.position[1]) + message(601)
	var fleet := int(sailor.fleet)
	var nation := fleet / Stores.FLEET_SLOTS
	if not Event._in_range(nation, Records.guild_info.countries.size()):
		return ""
	var slot := fleet % Stores.FLEET_SLOTS
	var group := 0 if slot == 0 else (1 if slot < Event.CONTACT_GROUPS[1] else 2)
	return message(602) % [sailor.name, sailor.surname, Records.guild_info.countries[nation], opening.guest_fleets[group]] + "\n" + message(603)


func _nearby() -> String:
	for attempt in 10: # MAIN 0x2A08A..0x2A0FA
		var distance := _draw(5)
		var target := city + (-distance if _draw(2) == 0 else distance)
		if not Event._in_range(target, Records.STREET_PORT_COUNT):
			continue
		var port: Dictionary = world.ports[target]
		if Market.flags(story, port) & preload("res://src/voyage.gd").PORT_ON_CHART:
			continue
		var good := int(port.get("specialty", {}).get("id", 255))
		var reply := message(37) + _coordinates(port.position[0], port.position[1]) + message(130) % _port(target)
		return reply + "\n" + (message(742) if good == 255 else message(131) % world.goods[good].name)
	return ""


func _cargo_hint() -> String:
	# MAIN 0x2A18B samples all ten holds, even when most are empty.
	for attempt in 50:
		var slot := _draw(Stores.FLEET_SLOTS)
		var index := _draw(Stores.GOODS_SLOTS)
		var ship: Dictionary = story if slot == 0 else story.get("escorts", {}).get(str(slot), {})
		var goods: Array = ship.get("cargo", {}).keys()
		if index >= goods.size():
			continue
		var good := int(goods[index])
		var best := 0
		var region := 0
		for i in 8: # 0x2A146 only checks the first eight regional sale prices.
			var price := int(world.trade_regions[i].sell_prices[good])
			if price > best and _draw(8) != 0:
				best = price
				region = i
		return message(846) % world.goods[good].name + message(385 + region) + message(847)
	return _nearby()


# MAIN 0x2A432 checks a common mission before the palace summons or a random hint.
func _rumor(rounds: int) -> String:
	if story.get("common_block", 0):
		var hint := _informant()
		if not hint.is_empty():
			return hint
	elif story.has("common_bank"):
		var bits: Array = story.common_bank.flags
		if (bits[Event.SUMMONS_ELIGIBLE] or bits[Event.SUMMONS_HEARD]) and not bits[Event.ROYAL_MISSION]:
			var nation := Event.Diplomacy.player_nation(world, story, captain)
			if nation != Event.Diplomacy.STATELESS:
				bits[Event.SUMMONS_HEARD] = true
				return message(409) + message(410 + nation) + message(416)
	if _draw(200) < Event.captain_stat(story, captain, "challenge_stat"):
		for nation in world.nations.size():
			var policy := int(story.get("record_overrides", {}).get(Records.COUNTRY_POLICY % nation, world.nations[nation].policy))
			if _draw(3) and policy in [3, 7]:
				return message(37) + message(40) % Records.guild_info.countries[nation]
	var limit := (1300 - 12 * rounds) & 0xffff
	return _nearby() if _draw(limit) > Market.commerce(story, world.ports[city]) else _cargo_hint()


func toast(rounds: int) -> String:
	var fame := [int(story.get("trade_fame", 0)), int(story.get("battle_fame", 0)), int(story.get("adventure_fame", 0))]
	var best: int = fame.max()
	var text := message(36)
	if best >= 1000:
		var given := Records.display_name([3, captain, 0], story)
		var surname := Records.display_name([3, captain, 13], story)
		text = message(132) % [opening.fame_titles[fame.find(best)], given, surname] if best < 5000 else message(133) % [given, surname]
	var hint := _rumor(rounds)
	return text if hint.is_empty() else text + "\n" + hint
