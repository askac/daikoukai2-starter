extends RefCounted

const Shore := preload("res://src/shore.gd")
const Records := preload("res://src/scenario_records.gd")
const Diplomacy := preload("res://src/naval_diplomacy.gd")
const PATRON_GROUP := 4
const PATRON_KIND := 0
const CONTRACT_FIELD := 20
const CONTRACTED := 0x10
const DISCOVERED := Shore.DISCOVERED
const REPORTED := Shore.REPORTED
const MAX_RATING := 100
const GOLD_LIMIT := 600000000


@warning_ignore("integer_division")
static func _patrons(kind := PATRON_KIND) -> Array[int]:
	var patrons: Array[int] = []
	if not Records._load():
		return patrons
	var table: Dictionary = Records.tables[str(PATRON_GROUP)]
	for id in int(table.bytes.size()) / int(table.stride):
		if Records.initial([PATRON_GROUP, id, 0x11], 8, -1) == kind:
			patrons.append(id)
	return patrons


# Legacy manor records identify the patron by type and port, independently of the dialogue.
static func at_port(port_id: int, kind := PATRON_KIND) -> int:
	for id in _patrons(kind):
		if Records.initial([PATRON_GROUP, id, 0x15], 8, -1) == port_id:
			return id
	return -1


static func _contract_key(patron: int) -> String:
	return "%d/%d/%d/8" % [PATRON_GROUP, patron, CONTRACT_FIELD]


static func _contract_flags(story: Dictionary, patron: int) -> int:
	return int(story.get("record_overrides", {}).get(_contract_key(patron),
			Records.initial([PATRON_GROUP, patron, CONTRACT_FIELD], 8, -1)))


static func contracted(story: Dictionary, patron: int) -> bool:
	return patron >= 0 and (_contract_flags(story, patron) & CONTRACTED) != 0


static func sign(story: Dictionary, patron: int, kind := PATRON_KIND) -> void:
	var choices := _patrons(kind)
	if patron not in choices:
		return
	if not story.has("record_overrides"):
		story.record_overrides = {}
	for id in choices:
		var previous := _contract_flags(story, id)
		var current := (previous | CONTRACTED) if id == patron else (previous & ~CONTRACTED)
		if previous != current:
			story.record_overrides[_contract_key(id)] = current


@warning_ignore("integer_division")
static func _available(story: Dictionary, id: int, include_reported := false) -> bool:
	if not Records._load():
		return false
	var table: Dictionary = Records.tables[str(Shore.VILLAGE_GROUP)]
	if id < 0 or id >= int(table.bytes.size()) / int(table.stride):
		return false
	var key := "%d/%d/%d/8" % [Shore.VILLAGE_GROUP, id, Shore.VILLAGE_FLAGS]
	var flags := int(story.get("record_overrides", {}).get(key, 0))
	# MAIN 0x31ACF..0x31ADB requires discovery. Honor earlier chart-only saves.
	var legacy: bool = (flags & Shore.CHARTED) != 0 and id not in story.get("unsearched_villages", [])
	if include_reported:
		return legacy and not (flags & Shore.HIDDEN)
	return (legacy or (flags & DISCOVERED) != 0) and (flags & (Shore.HIDDEN | REPORTED)) == 0


@warning_ignore("integer_division")
static func findings(story: Dictionary, include_reported := false) -> Array[int]:
	var pending: Array[int] = []
	if not Records._load():
		return pending
	var table: Dictionary = Records.tables[str(Shore.VILLAGE_GROUP)]
	for id in int(table.bytes.size()) / int(table.stride):
		if _available(story, id, include_reported):
			pending.append(id)
	return pending


static func report(story: Dictionary, patron: int, id: int) -> Dictionary:
	if patron not in _patrons() or not contracted(story, patron) or not _available(story, id):
		return {}
	# Settlement uses the village rating and the patron's two-bit reward grade.
	var rating := Shore.rating(story, id)
	var exceptional := rating == MAX_RATING
	var score := rating * (15 if exceptional else 8)
	var coins := rating * 50 * (5 - (_contract_flags(story, patron) & 3)) * (4 if exceptional else 1)
	var fame := mini(score, maxi(0, Diplomacy.FAME_CAP - int(story.get("adventure_fame", 0))))
	var gold := mini(coins, maxi(0, GOLD_LIMIT - int(story.gold)))
	var key := "%d/%d/%d/8" % [Shore.VILLAGE_GROUP, id, Shore.VILLAGE_FLAGS]
	story.record_overrides[key] = int(story.record_overrides[key]) | DISCOVERED | REPORTED
	story.adventure_fame = int(story.get("adventure_fame", 0)) + fame
	story.gold += gold
	return {"fame": fame, "gold": gold}
