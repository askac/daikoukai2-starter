extends RefCounted

const Contacts := preload("res://src/tavern_contact.gd")
const Contracts := preload("res://src/navigator_contract.gd")
const Duel := preload("res://src/duel.gd")
const Event := Contracts.Event
enum Topic { LIFE, WORK, LOVE, COMPANION }
# MAIN 0x31845 reads nine unsigned fame thresholds from DS:B774.
const RANK_FAME := [500, 2000, 4500, 8000, 12500, 18000, 24500, 32000, 40000]
const CATALINA := 1 # MAIN 0x319A1 excludes the love reading for protagonist 1.


static func companions(story: Dictionary) -> Array:
	return Event._roster(story).filter(func(id): return id != 255)


# MAIN 0x3179E and 0x3192A use luck and loyalty in steps of 25.
@warning_ignore("integer_division")
static func _tier(value: int) -> int:
	return mini(100, value) / 25


static func _work(visit: Dictionary, source) -> String:
	var data: Dictionary = visit.story
	var captain := Contracts.person(data, visit.protagonist_id, true)
	var lines := PackedStringArray()
	for skill in ["sailing", "sword"]:
		var threshold := Duel.experience_threshold(captain[skill + "_level"])
		var remaining := Event.Records.signed_word((threshold - int(captain[skill + "_experience"])) & 0xffff)
		lines.append(source.page(545 + lines.size(), source.service_messages) % remaining)
	var nation := int(data.get("diplomacy", {}).get("nation", int(captain.flags) & 15))
	if nation != Event.Diplomacy.STATELESS:
		var rank := int(data.get("rank", 0))
		var fame := maxi(int(data.get("trade_fame", 0)), maxi(int(data.get("adventure_fame", 0)), int(data.get("battle_fame", 0))))
		if Event._in_range(rank, RANK_FAME.size()) and RANK_FAME[rank] > fame:
			lines.append(source.page(547, source.service_messages) % (RANK_FAME[rank] - fame))
		else:
			lines.append(source.page(754, source.service_messages))
	return "\n".join(lines)


static func reading(visit: Dictionary, source, topic: int, companion := -1) -> String:
	var data: Dictionary = visit.story
	match topic:
		Topic.LIFE:
			return source.page(302 + _tier(Event.captain_stat(data, visit.protagonist_id, "challenge_stat")), source.service_messages)
		Topic.WORK:
			return _work(visit, source)
		Topic.LOVE:
			if visit.protagonist_id == CATALINA:
				return ""
			# 0x31877 searches for an active, non-host group 5 record at this port.
			var person := Contacts.new(visit, source, {}, true)
			if person.id < 0:
				return person.message(329)
			var relation := person.relation()
			if relation >= 80:
				return person.message(326) % Event.Records.display_name([5, person.id, 0], data)
			return person.message(327 if relation >= 50 else 328)
		Topic.COMPANION:
			if companion not in companions(data):
				return ""
			var person := Contracts.person(data, companion)
			return source.page(78 + _tier(person.challenge_stat), source.service_messages) + "\n" + source.page(
					793 + _tier(person.loyalty), source.service_messages)
	return ""
