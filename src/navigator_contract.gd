extends RefCounted

const Event := preload("res://src/scenario_event.gd")
const Records := preload("res://src/scenario_records.gd")
const RandomSource := preload("res://src/game_random.gd")
# Group 3 +47 is distinct from the service flags at +27.
const DISPOSITION := 47
const AT_TAVERN := 0x10
const AVAILABLE := 0x20 # Group 3 +49, MAIN 0x16D52.
const PIRATE_FLEET := 60 # MAIN 0x2A640, pirate fleets are slots 60..69.
const FIRST_DISTANT_PORT := 42 # MAIN 0x2A8AB keeps a fleeing debtor in the same region.
const ATTRIBUTES := ["leadership", "seamanship", "knowledge", "intuition", "courage", "strength", "charm", "challenge_stat"]
# MAIN 0x2A945 indexes DS:0844 (file 0x3A944) by the market drink byte.
const DRINK_PRICES := [3, 4, 5, 6, 3, 3, 2, 2, 1, 1, 3, 2, 3, 2]


static func person(story: Dictionary, id: int, admiral := false) -> Dictionary:
	var sailor := Event.person_defaults(str(id)).duplicate()
	# The combat catalog omits charm. Both recruitment and monthly loyalty read it.
	sailor.charm = int(Records.initial([3, id, Event.PERSON_BYTES.find_key("charm")], 8, -1))
	if admiral:
		sailor.merge(story.get("captain_stats", {}), true)
	sailor.merge(story.get("people", {}).get(str(id), {}), true)
	return sailor


static func disposition(id: int, story := {}) -> int:
	var sailor: Dictionary = story.get("people", {}).get(str(id), {})
	return int(sailor.get("disposition", Records.initial([3, id, DISPOSITION], 8, -1)))


# MAIN 0x16D27, 0x16DB5 and 0x16E15 first collect everyone in town, then split the venues.
static func visitors(story: Dictionary, world: Dictionary, captain: int, city: int, inn: bool) -> Dictionary:
	var lead := person(story, captain)
	var roster := Event._roster(story)
	var result := {"people": [], "elsewhere": false}
	for id in Event.person_catalog().size():
		if id == captain:
			continue
		var sailor := person(story, id)
		if not int(sailor.flags) & AVAILABLE:
			continue
		var fleet := int(sailor.fleet)
		if sailor.port != city and fleet != lead.fleet and id not in roster:
			var design: Dictionary = world.fleets.get(str(fleet), {})
			if design.is_empty():
				continue
			var state: Dictionary = story.get("traffic", {}).get(str(fleet), {})
			var position: Array = world.ports[city].position
			if (not (int(state.get("flags", design.flags)) & 0x10 or state.has("port_wait"))
					or state.get("x", design.position[0]) != position[0] or state.get("y", design.position[1]) != position[1]):
				continue
		if bool(disposition(id, story) & AT_TAVERN) == inn:
			result.elsewhere = true
		else:
			result.people.append(id)
	return result


static func drink_type(city: int) -> int:
	return int(Records.initial([13, city, 0x24], 8, -1))


# MAIN 0x2A92E..0x2AA39. Matching low bits triple the increase, bit 6 doubles it.
static func buy_drink(story: Dictionary, city: int) -> bool:
	var drink := drink_type(city)
	if not Event._in_range(drink, DRINK_PRICES.size()) or story.gold < DRINK_PRICES[drink] or story.gold >= 0x80000000:
		return false
	story.gold -= DRINK_PRICES[drink]
	return true


static func treat(story: Dictionary, captain: int, id: int) -> Dictionary:
	var sailor := person(story, id)
	var flags := disposition(id, story)
	var match_type := ((flags ^ disposition(captain, story)) & 3) == 0
	var gain := (18 if match_type else 6) * (2 if flags & 0x40 else 1)
	var loyalty := mini(100, int(sailor.loyalty) + gain)
	Event.write_person(story, str(id), "loyalty", loyalty)
	var best := strongest(sailor, 5)
	# Pirate crews use the alternate replies selected at 0x2A666.
	var pirate := int(sailor.fleet) in range(PIRATE_FLEET, PIRATE_FLEET + 10)
	return {"message": 861 if pirate else (44 if match_type else 45),
			"talent": best if loyalty > 30 and int(sailor[best]) > 75 else ""}


# MAIN 0x2AAF0..0x2ABB1, after checking the mission contact.
static func information(story: Dictionary, city: int) -> Dictionary:
	var rng := RandomSource.new(RandomSource.service_seed(story))
	var target := mini(Records.STREET_PORT_COUNT - 1, city + rng.below(8))
	target -= mini(target, rng.below(4))
	story.scenario_seed = rng.state
	if target == city:
		return {"message": 47, "drink": drink_type(city)}
	for id in Event.person_catalog().size():
		var sailor := person(story, id)
		if sailor.port == target and int(sailor.flags) & AVAILABLE:
			return {"message": 570, "port": target, "id": id}
	return {"message": 571, "port": target}


# MAIN 0x2A839..0x2A92D. A successful collection clears only the outstanding flag.
static func debt_bars(story: Dictionary, id: int) -> int:
	var words: Array = story.get("common_bank", {}).get("variables", [])
	if (story.get("common_block", 0) == 0 or words.size() != Event.BANK_SIZE or words[6] != 5
			or not Event._natural(words[17]) or (int(words[17]) & 255) != id or words[18] == 0
			or not Event._natural(words[19])):
		return -1
	return int(words[19]) * 5


static func debtor_escapes(story: Dictionary, captain: int) -> bool:
	return RandomSource.service_roll(story, 100) > Event.captain_stat(story, captain, "challenge_stat") \
			and RandomSource.service_roll(story, 3) == 0


# MAIN 0x2A8A7 and 0x2A905 update the port or balance after the last reply.
static func settle_debt(story: Dictionary, id: int, escaped: bool) -> void:
	var bars := debt_bars(story, id)
	if bars < 0:
		return
	if escaped:
		var distant: bool = person(story, id).port >= FIRST_DISTANT_PORT
		var first := FIRST_DISTANT_PORT if distant else 0
		var end := Records.STREET_PORT_COUNT if distant else FIRST_DISTANT_PORT
		Event.write_person(story, str(id), "port", first + RandomSource.service_roll(story, end - first))
	else:
		story.gold = (int(story.gold) + bars * Event.GOLD_PER_INGOT) & 0xffffffff
		story.common_bank.variables[18] = 0


static func strongest(sailor: Dictionary, count: int) -> String:
	var best: String = ATTRIBUTES[0]
	for i in range(1, count):
		if int(sailor[ATTRIBUTES[i]]) > int(sailor[best]):
			best = ATTRIBUTES[i]
	return best


static func free_slot(story: Dictionary) -> int:
	var roster := Event._roster(story)
	var slot := roster.find(255)
	return slot if slot >= 0 or roster.size() >= Event.ROSTER_SLOTS else roster.size()


# MAIN 0x2ABBF, 0x2AD86 and 0x2AC2A. The inn omits the tavern's loyalty test.
@warning_ignore("integer_division")
static func offer(story: Dictionary, captain: int, id: int, inn: bool) -> Dictionary:
	var sailor := person(story, id)
	if sailor.role != 0 or id in Event._roster(story) or id == captain:
		return {"message": 49}
	if free_slot(story) < 0:
		return {"message": 140}
	if not inn and sailor.loyalty <= 30:
		return {"message": 141}
	var best := strongest(sailor, 7)
	var demand := (int(sailor.sailing_level) + int(sailor.sword_level)) * int(sailor[best])
	var score := Event.captain_stat(story, captain, "sailing_level") + Event.captain_stat(story, captain, "sword_level")
	score *= Event.captain_stat(story, captain, best)
	score += Records.signed_word((score * int(story.get("rank", 0))) & 0xffff) / 10
	var rng := RandomSource.new(RandomSource.service_seed(story))
	var accepted := demand + rng.below(20) < (score & 0xffff)
	var proposal := {"message": 145}
	if accepted:
		proposal = {"message": 142, "id": id, "salary": mini(20, demand / 400 + rng.below(3) + 1) * Event.SALARY_UNIT}
	story.scenario_seed = rng.state
	return proposal


static func _salary_key(slot: int) -> String:
	return "6/0/%d/8" % (Event.SALARY_OFFSET + slot)


static func salary(story: Dictionary, slot: int) -> int:
	return int(story.get("record_overrides", {}).get(_salary_key(slot),
			Records.initial([6, 0, Event.SALARY_OFFSET + slot], 8, -1))) * Event.SALARY_UNIT


@warning_ignore("integer_division")
static func _store_salary(story: Dictionary, slot: int, amount: int) -> void:
	if not story.has("record_overrides"):
		story.record_overrides = {}
	story.record_overrides[_salary_key(slot)] = amount / Event.SALARY_UNIT


# MAIN 0x2ACA0..0x2ACFA signs for a monthly salary. No upfront payment.
static func sign(story: Dictionary, captain: int, proposal: Dictionary) -> bool:
	var slot := free_slot(story)
	if (slot < 0 or not Event._in_range(proposal.get("id"), Event.person_catalog().size())
			or not Event._in_range(proposal.get("salary"), Event.MAX_SALARY + 1)
			or proposal.salary < Event.SALARY_UNIT or int(proposal.salary) % Event.SALARY_UNIT != 0):
		return false
	var id := int(proposal.id)
	var roster := Event._roster(story)
	var sailor := person(story, id)
	if id == captain or id in roster or sailor.role != 0:
		return false
	if slot == roster.size():
		roster.append(id)
	else:
		roster[slot] = id
	story.navigators = roster
	Event.write_person(story, str(id), "port", 255)
	Event.write_person(story, str(id), "fleet", person(story, captain).fleet)
	Event.write_person(story, str(id), "role", 6)
	Event.write_person(story, str(id), "loyalty", mini(100, int(sailor.loyalty) + 10))
	_store_salary(story, slot, proposal.salary)
	return true


# MAIN 0x24BF2..0x24D19. Loyalty uses the full raise before pay is stored in tens.
@warning_ignore("integer_division")
static func raise_salary(story: Dictionary, slot: int, amount: int) -> int:
	var roster := Event._roster(story)
	if not Event._in_range(slot, roster.size()) or roster[slot] == 255 or amount < 0 or amount > Event.MAX_SALARY:
		return -1
	var id := int(roster[slot])
	var loyalty := int(person(story, id).loyalty)
	if loyalty >= 80:
		return 220
	var current := salary(story, slot)
	if amount < current:
		return 224
	Event.write_person(story, str(id), "loyalty", mini(100, loyalty + (amount - current) / 5))
	_store_salary(story, slot, amount)
	return 223


# MAIN 0x1D1EA..0x1D301 pays the whole roster or marks every occupied slot unpaid.
@warning_ignore("integer_division")
static func settle_month(story: Dictionary, captain: int) -> int:
	var roster := Event._roster(story)
	if roster.is_empty():
		return 0
	var total := 0
	for slot in roster.size():
		if roster[slot] != 255:
			total += salary(story, slot)
	# 0x1D228 skips the balance test for a zero bill, but still adjusts loyalty.
	var paid: bool = total == 0 or (story.gold >= total and story.gold < 0x80000000)
	if paid:
		story.gold -= total
	var leadership := Event.captain_stat(story, captain, "leadership")
	for slot in roster.size():
		var id := int(roster[slot])
		if id == 255:
			continue
		var sailor := person(story, id)
		if not paid:
			Event.write_person(story, str(id), "flags", int(sailor.flags) | 0x80)
		if sailor.loyalty == 100:
			continue
		var highest := int(sailor[strongest(sailor, ATTRIBUTES.size())])
		var change := leadership + 2 * (salary(story, slot) / Event.SALARY_UNIT) - highest
		# 0x921B uses an unsigned comparison even when the sum is negative.
		Event.write_person(story, str(id), "loyalty", mini(100, (int(sailor.loyalty) + change) & 0xffff))
	return total if paid else -total
