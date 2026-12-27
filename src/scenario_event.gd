extends RefCounted

signal music_requested(track: int)

const Language := preload("res://src/game_language.gd")
const ScenarioShips := preload("res://src/scenario_ships.gd")
const Bank := preload("res://src/bank_account.gd")
const Records := preload("res://src/scenario_records.gd")
const Traffic := preload("res://src/fleet_traffic.gd")
const Diplomacy := preload("res://src/naval_diplomacy.gd")
const Equipment := preload("res://src/equipment.gd")
const RATION_KEYS := ["6/0/1/8", "6/0/2/8"] # MAIN 0x24BA0..0x24BCE, water then food.
const ROSTER_SLOTS := 30 # MAIN 0x36B03, group 6 offsets 3 through 32.
const ROSTER_OFFSET := 3 # MAIN 0x36B22 writes DS:2E63 in group 6 at DS:2E60.
const SALARY_OFFSET := ROSTER_OFFSET + ROSTER_SLOTS # DS:2E81, in tens of gold.
const MAX_SALARY := 2000 # MAIN 0x24C83 caps the player's offer.
const SALARY_UNIT := 10
const BACKPACK_OFFSET := 63 # SNR6 1/1 scans the item bytes from group 6, record 0, field 63.
const TAVERN_CONTACTS := 30 # Group 5 at DS:2C26, up to the group 6 base.
const CONTACT_RELATION := 15 # MAIN 0x36B59 reads this byte and clamps the sum to 100.
const CONTACT_ORDER := "5/%d/16/8"
const CONTACT_DAYS := "5/%d/17/8"
const CONTACT_GROUPS := [1, 5, 7, 10] # DS:B1AE, half-open fleet slot ranges for MENU 44 and 45.
const CONTACT_NATIONS := 7 # MAIN 0x2B1FF.
const CONTACT_MAX_DAYS := 110 / 5 + 2 # MAIN 0x2B26A..0x2B299 at zero relation.
const STANDING_OFFSET := 6 # Group 1 stores three fame words before the national standing bytes.
# MAIN 0x378DD and 0x37A1E reset the last of each bank's 64 words.
const BANK_SIZE := 64
const EVENT_VARIABLE := BANK_SIZE - 1
# MAIN 0x37908 points to common flags at DS:0DA8. The dock tests byte +2.
const SUMMONS_ELIGIBLE := 16
const SUMMONS_HEARD := 17
const ROYAL_MISSION := 18
const MISSION_BLOCK := 30 # MAIN 0x2EBA7 reads the low byte of this common word.
const BATTLE_OPPONENT := 60 # MAIN 0x150A7 writes both banks before battle.
const GOLD_PER_INGOT := 10000 # MAIN 0xCABB and 0xCACF split the purse into coins and ingots.
const MAX_GOLD := Bank.MAX_GOLD # MAIN 0x3668A, upper bound for the signed cash addition.
# Byte writes in the Lisbon scripts, keyed by [data group, record, offset].
const STORY_BYTES := {
	"7/0/2": "scripted_hull", "7/0/3": "scripted_max_hull",
	"5/2/15": "istanbul_contact", "7/0/6": "flagship_guns", "7/0/8": "flagship_status",
	"12/1/21": "seville_flags",
	"17/1/19": "weapon_flags", "17/16/19": "armor_flags", "3/75/46": "matthew_role",
	"5/0/15": "carlota_contact", "5/1/15": "lucia_contact",
}
const STORY_WORDS := {"2/0/4": "account_word", "7/0/0": "crew", "9/0/0": "water", "9/0/2": "food", "9/0/4": "materials", "9/0/6": "ammo"}
const COMMON_BANK := "SNR0.MES"
const PROGRAM_DIRECTORY := "res://assets/generated/scenarios/programs/"

static var programs := {}

var entry: Dictionary
var scene_image := {}
var string_buffer: String
var cargo_slot_items := {}
static var people: Dictionary
var discoveries := {}
var random_state := -1
var needs_initial_seed: bool
var pc: int
var flag_fields: Dictionary
var messages: Dictionary
var window := 0
var open_windows: Array[int] = []
var faces := {}
var is_common: bool
var protagonist := -1
var bank: Dictionary
var records: Dictionary
var fleet_orders := preload("res://src/scenario_fleets.gd").new()
var next_subblock := false
var next_block := false


static func _natural(value: Variant) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_FLOAT] and is_finite(value) and value >= 0 and value == floor(value)


static func _in_range(value: Variant, limit: int) -> bool:
	return _natural(value) and value < limit


static func _element(array: Variant, index: int) -> Variant:
	if array is Array and _in_range(index, array.size()):
		return array[index]
	return null


# The street panel and the script VM both divide the signed wallet.
# MAIN 0xCAE3 uses a signed remainder and an unsigned word for the ingots.
@warning_ignore("integer_division")
static func split_gold(gold: int) -> Dictionary:
	if gold >= 0x80000000:
		gold -= 0x100000000
	return {"coins": gold % GOLD_PER_INGOT, "ingots": (gold / GOLD_PER_INGOT) & 0xffff}


static func new_bank() -> Dictionary:
	var variables := []
	var flags := []
	variables.resize(BANK_SIZE)
	flags.resize(BANK_SIZE)
	variables.fill(0)
	flags.fill(false)
	return {"variables": variables, "flags": flags}


static func valid_bank(value: Variant) -> bool:
	if not value is Dictionary or not value.get("variables") is Array or not value.get("flags") is Array:
		return false
	if value.variables.size() != BANK_SIZE or value.flags.size() != BANK_SIZE:
		return false
	for i in BANK_SIZE:
		if not value.flags[i] is bool:
			return false
		var word = value.variables[i]
		if word is Array and word.size() == 3:
			if not _in_range(word[0], 20) or not _in_range(word[1], 256) or not _in_range(word[2], 1 << 16):
				return false
		elif not _in_range(word, 1 << 16):
			return false
	return true


# MAIN 0x37942 and 0x37A97 scan in file order. A3 matches a port
# below the bank-specific limit. FF in the second byte matches any slot.
static func matches(pair: Array, key: Array, common: bool) -> bool:
	if pair.size() != 2 or key.size() != 2:
		return false
	var port_limit := Records.PORT_COUNT if common else Records.STREET_PORT_COUNT
	var port_matches: bool = pair[0] == key[0] or (pair[0] == 0xa3 and key[0] < port_limit)
	return port_matches and (pair[1] == key[1] or pair[1] == 0xff)


# A final F1 may end a campaign without F4. Follow both conditional arms
# and retain the latch across jumps until F2 commits it (MAIN 0x377F4).
static func _can_end_early(chapter: Variant) -> bool:
	if not chapter is Dictionary or not chapter.get("subblocks") is Array:
		return false
	for section in chapter.subblocks:
		if not section is Dictionary or not section.get("entries") is Array or not section.get("instructions") is Array:
			return false
		var pending := []
		for row in section.entries:
			if not row is Dictionary or not _in_range(row.get("start"), section.instructions.size()):
				return false
			pending.append([int(row.start), false])
		var seen := {}
		while not pending.is_empty():
			var state: Array = pending.pop_back()
			if seen.has(state):
				continue
			seen[state] = true
			var pc: int = state[0]
			var op = _element(section.instructions, pc)
			if not op is Dictionary or not op.get("op") is String:
				return false
			if op.op == "run_outcome_sequence":
				continue
			if op.op == "end":
				if state[1]:
					return true
				continue
			var queued: bool = state[1] or op.op == "queue_next_block"
			if op.op in ["jump", "jump_unless"]:
				if not _in_range(op.get("target"), section.instructions.size()):
					return false
				pending.append([int(op.target), queued])
			if op.op != "jump":
				pending.append([pc + 1, queued])
	return false


static func load_entry(message_bank: String, block: int, subblock: int, key: Array, completed := false) -> Dictionary:
	var bank := message_bank.get_basename()
	var location := "%s block %d subblock %d key %s" % [bank, block, subblock, key]
	var path := PROGRAM_DIRECTORY + bank + ".json"
	if not FileAccess.file_exists(path):
		push_error("Missing %s. Run tools/import_scenarios.py." % path)
		return {}
	var program = programs.get(path)
	if program == null:
		program = JSON.parse_string(FileAccess.get_file_as_string(path))
	if (not program is Dictionary or program.get("schema") != "native-scenario-v1"
			or program.get("bank") != bank or program.get("message_bank") != message_bank
			or not _natural(program.get("message_count"))):
		push_error("Invalid scenario program for " + location)
		return {}
	programs[path] = program # The imported instructions are immutable for the running game.
	if (message_bank != COMMON_BANK and program.get("blocks") is Array and not program.blocks.is_empty()
			and block == program.blocks.size() and subblock == 0):
		if completed or _can_end_early(program.blocks.back()):
			return {"start": -1}
	var chapter = _element(program.get("blocks"), block)
	var section = _element(chapter.get("subblocks"), subblock) if chapter is Dictionary else null
	if section is Dictionary and section.get("entries") is Array and section.get("instructions") is Array:
		for row in section.entries:
			var pair = row.get("key") if row is Dictionary else null
			if (not pair is Array or pair.size() != 2 or not _in_range(pair[0], 256)
					or not _in_range(pair[1], 256) or not _in_range(row.get("start"), section.instructions.size())):
				push_error("Invalid dispatch row for " + location)
				return {}
			if matches(pair, key, message_bank == COMMON_BANK):
				return {"location": location, "bank": bank, "instructions": section.instructions,
						"start": int(row.start), "message_count": int(program.message_count)}
		return {"start": -1}
	push_error("Invalid dispatch table for " + location)
	return {}


func _init(program_entry: Dictionary, fields: Dictionary, text_bank: Dictionary,
		common_state: Dictionary = {}, record_values: Dictionary = {}) -> void:
	entry = program_entry
	needs_initial_seed = entry.instructions.any(func(op): return op is Dictionary and op.get("op") in ["read_random_seed_word", "random_below"])
	pc = entry.start
	flag_fields = fields
	messages = text_bank
	is_common = not common_state.is_empty()
	bank = common_state if is_common else new_bank()
	records = record_values


func _fail(reason: String) -> bool:
	push_error("%s instruction %d: %s" % [entry.location, pc, reason])
	return false


static func _width(bits: Variant) -> bool:
	return bits == 8 or bits == 16


static func _operand(value: Variant, kind: String) -> bool:
	return value is Dictionary and value.get("kind") == kind


# SNDT group 3 uses the 50-byte sailor records. Keep changes by sailor ID
# so a later duel or script sees the same character after a rename or promotion.
const PERSON_BYTES := {26: "portrait", 27: "service_flags", 28: "leadership", 29: "seamanship", 30: "knowledge", 31: "intuition",
		32: "courage", 33: "strength", 34: "charm", 35: "challenge_stat", 36: "sailing_level", 37: "sword_level",
		42: "age", 43: "loyalty", 44: "fleet", 45: "port", 46: "role", 47: "disposition", 48: "skill_flags", 49: "flags"}
const PERSON_NAMES := {0: "name", 13: "surname"}

static func valid_people(value: Variant) -> bool:
	if not value is Dictionary:
		return false
	for id in value:
		if (not id is String or not id.is_valid_int() or str(int(id)) != id
				or not _in_range(int(id), 120) or not value[id] is Dictionary):
			return false
		for field in value[id]:
			var entry_value = value[id][field]
			if field in PERSON_NAMES.values():
				if not entry_value is String or entry_value.strip_edges().is_empty():
					return false
			elif field == "name_pair":
				if not _in_range(entry_value, Traffic.Replacements.NAME_PAIRS) or not value[id].has_all(["name", "surname"]):
					return false
			elif field in ["sword_experience", "sailing_experience"]:
				if not _in_range(entry_value, 65536):
					return false
			elif field not in PERSON_BYTES.values() or not _in_range(entry_value, 101 if field in preload("res://src/duel.gd").CAPTAIN_STATS else 256):
				return false
	return true


func _person_field(address: Array, width: int) -> String:
	if address[0] == 3 and width == 16 and address[2] in [38, 40]:
		return "sailing_experience" if address[2] == 38 else "sword_experience"
	if address[0] != 3 or (width != 8 and not (width == 16 and address[2] == 26)):
		return ""
	return PERSON_BYTES.get(int(address[2]), "")


static func person_catalog() -> Dictionary:
	if people.is_empty():
		var catalog = Language.read("res://assets/generated/combat/combat.json")
		if not catalog is Dictionary or not catalog.get("people") is Dictionary:
			return {}
		people = catalog.people
	return people


static func person_defaults(id: String) -> Dictionary:
	return person_catalog().get(id, {})


static func captain_stat(story: Dictionary, captain: int, field: String) -> int:
	var sailor: Dictionary = story.get("people", {}).get(str(captain), {})
	return int(sailor.get(field, story.get("captain_stats", {}).get(field,
			Records.initial([3, captain, PERSON_BYTES.find_key(field)], 8, -1))))


func _read_person_location(story: Dictionary, id: int, offset: int) -> Variant:
	var field: String = PERSON_BYTES[offset]
	var changed: Dictionary = story.get("people", {}).get(str(id), {})
	return changed[field] if changed.has(field) else person_defaults(str(id)).get(field)


static func write_person(story: Dictionary, id: String, field: String, value: Variant) -> void:
	if not story.has("people"):
		story.people = {}
	if not story.people.has(id):
		story.people[id] = {}
	story.people[id][field] = value


static func _roster_slot(address: Array, width: int) -> int:
	var slot := int(address[2]) - ROSTER_OFFSET
	return slot if address[0] == 6 and width == 8 and _in_range(slot, ROSTER_SLOTS) else -1


static func _roster(story: Dictionary) -> Array:
	if story.has("navigators"):
		return story.navigators
	var legacy := int(story.get("navigator", -1))
	return [legacy] if legacy >= 0 else []


func _story_field(address: Array, width: int) -> Variant:
	if width == 8 and address[0] == 6 and address[1] == 0:
		var slot := int(address[2]) - BACKPACK_OFFSET
		if _in_range(slot, Equipment.PACK_SLOTS):
			return "backpack_slot_%d" % slot
	if address[0] == 1 and address[1] == protagonist:
		if width == 16 and address[2] == 0:
			return "trade_fame"
		if width == 16 and address[2] == 2:
			return "battle_fame"
		if width == 16 and address[2] == 4:
			return "adventure_fame"
		if width == 8 and address[2] == 13:
			return "rank"
	return (STORY_BYTES if width == 8 else STORY_WORDS).get("%d/%d/%d" % address)


func _standing_country(address: Array, width: int, captain: int) -> int:
	if width != 8 or address[0] != 1 or address[1] != captain:
		return -1
	var country := int(address[2]) - STANDING_OFFSET
	return country if country >= 0 and country <= Diplomacy.STATELESS else -1


func _active_fleet(address: Array, story: Dictionary) -> int:
	if address[0] != 7 or address[1] >= 10 or protagonist < 0:
		return -1
	var id := str(protagonist)
	var sailor: Dictionary = story.get("people", {}).get(id, {})
	var fleet = sailor.fleet if sailor.has("fleet") else person_defaults(id).get("fleet")
	return int(fleet) if _in_range(fleet, 256) else -1


func _comparison_word(value: Variant, story: Dictionary) -> Variant:
	return Records.pointer(value, _active_fleet(value, story)) if value is Array else value


static func valid_record_override(key: String, value: Variant) -> bool:
	var parts := key.split("/")
	if parts.size() != 4:
		return false
	if parts[1] != str(int(parts[1])) or parts[2] != str(int(parts[2])):
		return false
	var id := int(parts[1])
	var offset := int(parts[2])
	if parts[0] == "0" and _in_range(id, Diplomacy.STATELESS + 1):
		if key == Records.COUNTRY_INCOME % id:
			return _in_range(value, 65536)
		if key == Records.COUNTRY_TARGET % id:
			return _in_range(value, Diplomacy.STATELESS + 2)
		if key == Records.COUNTRY_POLICY % id:
			if id == Diplomacy.STATELESS:
				return _in_range(value, 9) and int(value) >= 7
			return _in_range(value, 7)
		if key == Records.COUNTRY_PORT % id:
			return id != Diplomacy.STATELESS and _in_range(value, Records.STREET_PORT_COUNT)
		if id != Diplomacy.STATELESS:
			if key in [Records.AID_FUNDS % id, Records.AID_SUPPLIES % id]:
				return _in_range(value, Records.AID_CAP + 1)
			if key == Records.AID_TYPE % id:
				return _in_range(value, Records.LAST_AID_TYPE + 1) or value == 255
			if key == Records.AID_SHIPS % id:
				return _in_range(value, 256)
	if parts[3] != "8" or not _in_range(value, 256):
		return false
	match parts[0]:
		"0": return _in_range(id, Diplomacy.STATELESS + 1) and offset in range(18, 18 + Diplomacy.STATELESS + 1)
		"4": return _in_range(id, 20) and offset == 20
		"5":
			if not _in_range(id, TAVERN_CONTACTS):
				return false
			if key == CONTACT_ORDER % id:
				return (int(value) & 15) < CONTACT_NATIONS and (int(value) >> 4) < CONTACT_GROUPS.size() - 1
			if key == CONTACT_DAYS % id:
				return value <= CONTACT_MAX_DAYS
			return offset == 18 or (offset == CONTACT_RELATION and not STORY_BYTES.has("5/%d/%d" % [id, offset]))
		"6":
			if key in RATION_KEYS:
				return value <= 100
			return id == 0 and _in_range(offset - SALARY_OFFSET, ROSTER_SLOTS) and value * SALARY_UNIT <= MAX_SALARY
		"16": return _in_range(id, 100) and offset in [4, 5, 6]
		"17": return _in_range(id, 100) and offset == 18
		"12": return _in_range(id, Records.PORT_COUNT) and offset == 21
	return false


static func contact_relation(id: int, story: Dictionary, defaults: Dictionary = {}) -> Variant:
	var address := [5, id, CONTACT_RELATION]
	var field = STORY_BYTES.get("%d/%d/%d" % address)
	if field != null and int(story.get(field, -1)) >= 0:
		return int(story[field])
	var key := "5/%d/%d/8" % [id, CONTACT_RELATION]
	if story.get("record_overrides", {}).has(key):
		return int(story.record_overrides[key])
	if defaults.has(key):
		return int(defaults[key])
	return Records.initial(address, 8, -1)


static func raise_contact(id: int, story: Dictionary, current: int, amount: int) -> void:
	var value := mini(100, current + amount)
	var field = STORY_BYTES.get("5/%d/%d" % [id, CONTACT_RELATION])
	if field != null:
		story[field] = value
	else:
		if not story.has("record_overrides"):
			story.record_overrides = {}
		story.record_overrides["5/%d/%d/8" % [id, CONTACT_RELATION]] = value


# MAIN 0x1DA29..0x1DA95. Completed orders wait until the player returns.
static func advance_services(story: Dictionary) -> void:
	ScenarioShips.advance_orders(story)
	story.erase("yard_refused")
	story.erase("tavern_shared")
	story.erase("tavern_hired")
	var changes: Dictionary = story.get("record_overrides", {})
	for id in TAVERN_CONTACTS:
		var key := CONTACT_DAYS % id
		if changes.get(key, 0) > 0:
			changes[key] = int(changes[key]) - 1


func _read(arg: Variant, width: int, story: Dictionary) -> Variant:
	if not arg is Dictionary:
		return null
	if _operand(arg, "immediate"):
		var literal = arg.get("value")
		if literal is bool:
			return literal
		return int(literal) if _in_range(literal, 1 << width) else null
	if not _in_range(arg.get("index"), BANK_SIZE):
		return null
	var i := int(arg.index)
	if _operand(arg, "flag"):
		if is_common or (story.has("route_bank") and not flag_fields.has(i)):
			return bank.flags[i]
		return story.get(flag_fields.get(i, ""))
	var word = bank.variables[i]
	if _operand(arg, "variable") and word is Array:
		if width == 16:
			return word
		var pointer = _comparison_word(word, story)
		return null if pointer == null else int(pointer) & 255
	if _operand(arg, "variable") and _natural(word):
		return int(word) & ((1 << width) - 1)
	if _operand(arg, "indirect") and word is Array:
		var key := "%d/%d/%d" % word
		var record := "%s/%d" % [key, width]
		if word[0] == 5 and word[2] == CONTACT_RELATION and width == 8 and _in_range(word[1], TAVERN_CONTACTS):
			return contact_relation(int(word[1]), story, records)
		if story.get("record_overrides", {}).has(record):
			return int(story.record_overrides[record])
		if word[0] == 0 and width == 8 and int(word[2]) in range(11, 18) and story.has("diplomacy") and _in_range(word[1], story.diplomacy.relations.size()):
			return int(story.diplomacy.relations[int(word[1])][int(word[2]) - 11])
		if word[0] == 7 and width == 8:
			var berth: Dictionary = story.get("prepared_ships", {}).get(str(int(word[1])), {})
			if not berth.is_empty():
				match int(word[2]):
					7: return int(berth.design_slot)
					8: return 0x20
		if word[0] == 10 and word[2] == 15 and width == 8:
			for slot in story.get("prepared_ships", {}):
				var ship: Dictionary = story.prepared_ships[slot]
				if ship.design_slot == word[1]:
					return int(ship.type_id)
		if word == [10, 0, 15] and width == 8 and story.has("ship_template"):
			return int(story.ship_template) & 255
		var slot := _roster_slot(word, width)
		if slot >= 0:
			var roster := _roster(story)
			return int(roster[slot]) if slot < roster.size() else 255
		var fleet_field := fleet_orders.field(word, width)
		if not fleet_field.is_empty():
			var value = fleet_orders.read(story, str(int(word[1])), fleet_field)
			return int(value) if value != null else null
		var field = _story_field(word, width)
		if field != null and word[0] == 6:
			return int(story.get(field, -1)) & 0xff
		if field in ["scripted_hull", "scripted_max_hull"] and story.get("flagship", {}).has("condition"):
			return int(story.flagship.condition["hull" if field == "scripted_hull" else "max_hull"])
		if field == "flagship_status" and story.has("flagship"):
			return int(story.get(field, 0x10)) # MAIN 0x36A50 commissions the prepared slot.
		if field != null and story.has(field) and (field != "seville_flags" or int(story[field]) >= 0):
			return int(story[field]) & ((1 << width) - 1)
		var captain := int(story.get("flagship", {}).get("captain_id", protagonist))
		if word[0] == 3 and word[1] == captain and word[2] == 49:
			# Preserve the other person flags and the following byte of a word read.
			var raw = records.get("%s/16" % key)
			if raw != null:
				var flags := int(story.get("people", {}).get(str(captain), {}).get("flags", raw))
				if story.has("diplomacy"):
					flags = (flags & 0xf0) | int(story.diplomacy.nation)
				return ((int(raw) & ~0xff) | (flags & 0xff)) & ((1 << width) - 1)
		var country := _standing_country(word, width, captain)
		if country >= 0:
			if story.has("diplomacy"):
				return int(story.diplomacy.standing[country])
			if fleet_orders.world.has("initial_standings"):
				return int(fleet_orders.world.initial_standings[captain][country])
		var person_field := _person_field(word, width)
		if not person_field.is_empty():
			var id := str(int(word[1]))
			if story.get("people", {}).get(id, {}).has(person_field):
				var value = story.people[id][person_field]
				return int(value) if _natural(value) else value
			if person_field == "sword_level" and word[1] == story.get("flagship", {}).get("captain_id") and story.has("captain_stats"):
				return story.captain_stats.sword_level
			if not records.has("%s/%d" % [key, width]):
				var default_value = person_defaults(id).get(person_field)
				if default_value != null:
					return default_value
		if records.has(record):
			return records[record]
		if word == [2, 0, 7] and width == 8 and protagonist >= 0:
			return protagonist
		if (word[0] == 16 or (word[0] == 17 and word[2] == 18)) and width == 8:
			if discoveries.is_empty():
				# Old saves predate village placement. The route ID supplies a stable layout.
				discoveries = Records.discovery_layout(int(story.get("discovery_seed", protagonist)))
			if discoveries.has(record):
				return discoveries[record]
		return Records.initial(word, width, _active_fleet(word, story))
	return null


func _condition(op: Dictionary, story: Dictionary) -> Variant:
	var left = _comparison_word(_read(op.get("left"), 16, story), story)
	var right = _comparison_word(_read(op.get("right"), 16, story), story)
	if left == null or right == null or (typeof(left) != typeof(right) and not (_natural(left) and _natural(right))):
		return null
	match op.get("predicate"):
		"equal": return left == right
		"not_equal": return left != right
		"unsigned_at_least", "unsigned_at_most":
			if _natural(left) and _natural(right):
				return left >= right if op.predicate == "unsigned_at_least" else left <= right
	return null


func _address(op: Dictionary) -> bool:
	var index = op.get("record_index")
	if op.op == "address_indexed_record_field":
		if not _in_range(op.get("record_index_variable"), BANK_SIZE):
			return false
		var value = bank.variables[int(op.record_index_variable)]
		if not _natural(value):
			return false
		index = int(value) & 0xff
	if (not _in_range(index, 256) or not _in_range(op.get("group_id"), 20)
			or not _in_range(op.get("field_offset"), 256) or not _in_range(op.get("destination_variable"), BANK_SIZE)):
		return false
	bank.variables[int(op.destination_variable)] = [int(op.group_id), 0 if int(op.group_id) in [2, 6] else int(index), int(op.field_offset)]
	return true


# MAIN 0x37856 / 0x379A0 initialize the script generator on bank entry.
func _initial_random_state(result: Dictionary) -> int:
	var id := str(protagonist)
	var changes: Dictionary = result.story.get("people", {}).get(id, {})
	var defaults := person_defaults(id)
	var level = changes.get("sailing_level", defaults.get("sailing_level"))
	var experience = changes.get("sailing_experience", defaults.get("sailing_experience"))
	if level == null or experience == null:
		return -1
	var value := int(result.year_index) * int(result.month_index) * (int(level) + Records.signed_word(int(experience)))
	value += int(result.day_index)
	if not is_common:
		value += int(result.time_period)
	return (value << 8) & 0xffffffff


# Resume at the next instruction after each wait. The street owns the pending
# result and drops it on cancel. Only a completed visit can update the session.
func advance(result: Dictionary) -> bool:
	protagonist = int(result.get("protagonist_id", -1))
	fleet_orders.current_port = int(result.get("port", -1))
	if needs_initial_seed:
		needs_initial_seed = false
		if result.has("year_index") and protagonist >= 0:
			random_state = _initial_random_state(result)
	var displayed: Array[int] = []
	var layout := {}
	# One original A2 scan visits all 120 sailors without yielding. Bound
	# malformed cycles while allowing a full pass per sailor in a subblock.
	var budget: int = entry.instructions.size() * 256
	while pc < entry.instructions.size():
		budget -= 1
		if budget < 0:
			return _fail("Scenario loop did not yield.")
		var op = entry.instructions[pc]
		if not op is Dictionary:
			return _fail("Expected a scenario instruction.")
		match op.get("op"):
			"address_record_field", "address_indexed_record_field":
				if not _address(op):
					return _fail("Unsupported record address.")
			"jump":
				if not _in_range(op.get("target"), entry.instructions.size()):
					return _fail("Expected a valid instruction target.")
				pc = int(op.target)
				continue
			"jump_unless":
				var pass_test = _condition(op, result.story)
				if pass_test == null:
					return _fail("Unsupported condition operands or predicate.")
				var target = op.get("target")
				if not _in_range(target, entry.instructions.size()):
					return _fail("Expected a valid instruction target.")
				if not pass_test:
					pc = int(target)
					continue
			"read_context":
				var dest = op.get("destination")
				var field = op.get("field")
				if field == "string_buffer" and _operand(dest, "indirect") and _in_range(dest.get("index"), BANK_SIZE):
					var address = bank.variables[int(dest.index)]
					if not address is Array or string_buffer.strip_edges().is_empty():
						return _fail("Invalid name destination.")
					if address[0] == 3 and _in_range(address[1], 120) and PERSON_NAMES.has(int(address[2])):
						write_person(result.story, str(int(address[1])), PERSON_NAMES[int(address[2])], string_buffer)
					elif address[0] == 12 and address[2] == 4 and Records.initial(address, 8, -1) != null:
						if not result.story.has("port_names"):
							result.story.port_names = {}
						result.story.port_names[str(int(address[1]))] = string_buffer
					else:
						return _fail("Unsupported name destination.")
					pc += 1
					continue
				if field not in ["time_period", "port", "day_index", "month_index", "year_index", "duel_balance"] or not result.has(field) or not _operand(dest, "variable") or not _in_range(dest.get("index"), BANK_SIZE):
					return _fail("Unsupported context read.")
				bank.variables[int(dest.index)] = result[field]
			"assign":
				var dest = op.get("destination")
				if not dest is Dictionary or not _in_range(dest.get("index"), BANK_SIZE) or not _width(op.get("width")):
					return _fail("Unsupported assignment destination or width.")
				var value = _read(op.get("source"), int(op.width), result.story)
				if _operand(dest, "indirect"):
					value = _comparison_word(value, result.story)
				var i := int(dest.index)
				if not _natural(value) and not (value is Array and _operand(dest, "variable")):
					return _fail("Unsupported assignment source.")
				if _operand(dest, "variable"):
					bank.variables[i] = value.duplicate() if value is Array else int(value)
					if not is_common and i == EVENT_VARIABLE:
						result.route_event = value is Array or value != 0
				elif _operand(dest, "indirect") and bank.variables[i] is Array:
					var address: Array = bank.variables[i]
					var key := "%d/%d/%d" % address
					var fleet_field := fleet_orders.field(address, int(op.width))
					var field = _story_field(address, int(op.width))
					var country := _standing_country(address, int(op.width), protagonist)
					var slot := _roster_slot(address, int(op.width))
					var record := "%s/%d" % [key, op.width]
					if field == "account_word":
						Bank.write_word(result.story, int(value))
					elif field != null:
						result.story[field] = int(value)
						if field == "matthew_role":
							write_person(result.story, "75", "role", int(value))
						if field in ["scripted_hull", "scripted_max_hull"] and result.story.get("flagship", {}).has("condition"):
							result.story.flagship.condition["hull" if field == "scripted_hull" else "max_hull"] = int(value)
					elif slot >= 0 and value == 255:
						var roster := _roster(result.story)
						if slot < roster.size():
							var removed := int(roster[slot])
							roster[slot] = 255
							result.story.navigators = roster
							if result.story.get("navigator", -1) == removed and removed not in roster:
								result.story.navigator = -1
					elif country >= 0:
						if value > Diplomacy.STANDING_CAP:
							return _fail("Invalid national standing.")
						if not result.story.has("diplomacy"):
							if not fleet_orders.world.has("initial_standings"):
								return _fail("Missing initial national standings.")
							result.story.diplomacy = Diplomacy.initial(fleet_orders.world, result.story, protagonist)
						result.story.diplomacy.standing[country] = int(value)
					elif address[0] == 9 and address[1] == 0 and op.width == 8 and int(address[2]) in range(22, 27) and value < 128:
						# 0x369FE: five item bytes accompany the five quantity words at +12.
						cargo_slot_items[int(address[2]) - 22] = str(int(value))
					elif address[0] == 9 and address[1] == 0 and op.width == 16 and int(address[2]) in range(12, 22, 2):
						var item = cargo_slot_items.get((int(address[2]) - 12) >> 1)
						if item == null:
							return _fail("Missing cargo item for the scripted load.")
						if not result.story.has("cargo"):
							result.story.cargo = {}
						result.story.cargo[item] = int(value)
					elif address[0] == 0 and op.width == 8 and int(address[2]) in range(11, 18) and _in_range(address[1], 7) and value <= 100:
						if not result.story.has("diplomacy"):
							result.story.diplomacy = Diplomacy.initial(fleet_orders.world, result.story, protagonist)
						result.story.diplomacy.relations[int(address[1])][int(address[2]) - 11] = int(value)
					elif address == [10, 0, 15] and op.width == 8 and value == 255:
						result.story.ship_template = -1
					elif valid_record_override(record, value):
						if not result.story.has("record_overrides"):
							result.story.record_overrides = {}
						result.story.record_overrides[record] = int(value)
					elif not _person_field(address, int(op.width)).is_empty() and _in_range(address[1], 120):
						if result.story.has("diplomacy") and address == [3, protagonist, 49]:
							if (int(value) & 15) > Diplomacy.STATELESS:
								return _fail("Invalid protagonist nationality.")
							result.story.diplomacy.nation = int(value) & 15
						write_person(result.story, str(int(address[1])), _person_field(address, int(op.width)), int(value))
					elif not fleet_field.is_empty():
						fleet_orders.write(result.story, str(int(address[1])), fleet_field, int(value))
					else:
						return _fail("Unmapped story field %s." % key)
				else:
					return _fail("Unsupported assignment destination.")
			"assign_flag_from_nonzero":
				var dest = op.get("destination")
				var value = _read(op.get("source"), 16, result.story)
				if (not _operand(dest, "flag") or not _in_range(dest.get("index"), BANK_SIZE)
						or not _operand(op.get("source"), "immediate") or not _natural(value)):
					return _fail("Unsupported flag assignment.")
				var i := int(dest.index)
				if is_common or (result.story.has("route_bank") and not flag_fields.has(i)):
					bank.flags[i] = value != 0
				elif flag_fields.has(i):
					result.story[flag_fields[i]] = value != 0
				else:
					return _fail("Unmapped route flag.")
			"add", "subtract", "multiply", "divide_unsigned", "shift_left", "shift_right", "bit_and", "bit_or":
				var dest = op.get("destination")
				if (not _operand(dest, "variable") or not _in_range(dest.get("index"), BANK_SIZE)
						or op.get("destination_width") != 16 or not _width(op.get("source_width"))):
					return _fail("Unsupported arithmetic operands.")
				var i := int(dest.index)
				var left = bank.variables[i]
				var right = _comparison_word(_read(op.get("source"), int(op.source_width), result.story), result.story)
				if not _natural(right):
					return _fail("Unsupported arithmetic source.")
				if left is Array and op.op in ["add", "subtract"]:
					var offset := int(left[2]) + (int(right) if op.op == "add" else -int(right))
					bank.variables[i] = [left[0], left[1], offset & 0xffff]
					pc += 1
					continue
				left = _comparison_word(left, result.story)
				if _natural(left):
					match op.op:
						"add": bank.variables[i] = (int(left) + int(right)) & 0xffff
						"subtract": bank.variables[i] = (int(left) - int(right)) & 0xffff
						"shift_left": bank.variables[i] = (int(left) << (int(right) & 7)) & 0xffff
						"shift_right": bank.variables[i] = int(left) >> (int(right) & 7)
						"divide_unsigned":
							if int(right) == 0:
								return _fail("Division by zero.")
							@warning_ignore("integer_division")
							bank.variables[i] = int(left) / int(right)
						"multiply": bank.variables[i] = (int(left) * int(right)) & 0xffff
						"bit_and": bank.variables[i] = int(left) & int(right)
						"bit_or": bank.variables[i] = int(left) | int(right)
				else:
					return _fail("Unsupported arithmetic destination.")
			"update_fleet_target":
				var id = _element(bank.variables, int(op.fleet_variable))
				if not _natural(id) or not fleet_orders.update_target(result.story, str(int(id)), int(result.protagonist_id), int(result.port)):
					return _fail("Unsupported fleet target.")
			"seed_random":
				var word = _element(bank.variables, int(op.seed_variable))
				if not _in_range(word, 65536):
					return _fail("Invalid random seed word.")
				random_state = (Records.signed_word(int(word)) << 8) & 0xffffffff
			"random_below", "read_random_seed_word":
				if random_state < 0 or not _in_range(op.destination_variable, BANK_SIZE):
					return _fail("Missing scenario random seed or destination.")
				var value := (random_state >> 8) & 0xffff
				if op.op == "random_below":
					if not _in_range(op.upper_bound, 65536):
						return _fail("Invalid random bound.")
					value = 0
					if op.upper_bound > 0:
						random_state = (random_state * 0x5d588b65 + 1) & 0xffffffff
						value = ((random_state >> 8) & 0x7fff) % int(op.upper_bound)
				bank.variables[int(op.destination_variable)] = value
			"load_cargo", "unload_cargo", "read_free_cargo_space":
				var quantity := 0
				var item := 0
				if op.op != "read_free_cargo_space":
					var goods = _element(bank.variables, int(op.goods_variable))
					var amount = _element(bank.variables, int(op.quantity_variable))
					if not _in_range(goods, 65536) or not _in_range(amount, 65536):
						return _fail("Invalid cargo operands.")
					item = int(goods) & 255
					quantity = int(amount)
				var total := preload("res://src/ship_stores.gd").scenario_cargo(result.story, fleet_orders.world, op.op, item, quantity)
				if total < 0:
					return _fail("Missing ship hold definition.")
				if op.op == "unload_cargo":
					bank.variables[int(op.quantity_variable)] = total
				elif op.op == "read_free_cargo_space":
					if not _in_range(op.destination_variable, BANK_SIZE):
						return _fail("Invalid cargo destination.")
					bank.variables[int(op.destination_variable)] = total
			"run_outcome_sequence":
				if op.sequence_id != result.get("protagonist_id"):
					return _fail("Unsupported outcome sequence.")
				if not result.story.has("completed_route"):
					result.show_ending = true
				result.story.completed_route = int(op.sequence_id)
			"read_gold_in_ten_thousands":
				if not _in_range(op.destination_variable, BANK_SIZE):
					return _fail("Invalid cash destination.")
				bank.variables[int(op.destination_variable)] = split_gold(int(result.story.gold)).ingots
			"set_gold", "add_gold", "subtract_gold":
				if not _in_range(op.get("amount_variable"), BANK_SIZE):
					return _fail("Invalid gold variable.")
				var amount = bank.variables[int(op.amount_variable)]
				if not _in_range(amount, 1 << 16):
					return _fail("Expected a cash word.")
				var signed_amount := Records.signed_word(int(amount))
				if op.op == "subtract_gold":
					result.story.gold = maxi(0, int(result.story.gold) - (signed_amount & 0xffffffff))
				else:
					var total := (int(result.story.gold) + signed_amount if op.op == "add_gold" else signed_amount) & 0xffffffff
					result.story.gold = total if total >= 0x80000000 else mini(MAX_GOLD, total)
			"prepare_ship":
				if not _in_range(op.get("ship_type"), 256) or not ScenarioShips.prepare(result.story, int(op.ship_type)):
					return _fail("No free berth for the prepared ship.")
			"commission_ship":
				if protagonist < 0 or not _in_range(op.get("message_id"), entry.message_count):
					return _fail("Invalid ship commission.")
				var lines = messages.get(str(int(op.message_id)))
				if not lines is Array or lines.size() != 1 or not lines[0] is String or lines[0].strip_edges().is_empty():
					return _fail("Missing ship name.")
				var captain := ScenarioShips.commission(result.story, fleet_orders.world, protagonist, lines[0])
				if captain < 0:
					return _fail("Missing prepared ship or available captain.")
				var role := 1 if captain == protagonist else 2
				write_person(result.story, str(captain), "role", role)
				if captain == 75:
					result.story.matthew_role = role
			"recruit_navigator":
				if not _in_range(op.get("navigator_id"), 120):
					return _fail("Unsupported opening navigator.")
				var roster := _roster(result.story)
				result.story.navigators = roster
				var id := int(op.navigator_id)
				var free := roster.find(255)
				if free >= 0:
					roster[free] = id
					result.story.navigator = id
				elif roster.size() < ROSTER_SLOTS:
					roster.append(id)
					result.story.navigator = id
				# MAIN still updates the sailor when all roster slots are occupied.
				for offset in [44, 45]:
					var value = _read_person_location(result.story, protagonist, offset)
					if value == null:
						return _fail("Missing captain location.")
					write_person(result.story, str(id), PERSON_BYTES[offset], int(value))
				write_person(result.story, str(id), "role", 6)
				if id == 75:
					result.story.matthew_role = 6
			"play_music":
				music_requested.emit(int(op.track_id))
			"set_event_result_zero":
				result.suppress_service = true
			"choose_message_option":
				var lines = messages.get(str(int(op.message_id)))
				if not _in_range(op.destination_variable, BANK_SIZE) or not lines is Array or lines.size() != 1 or not lines[0] is String:
					return _fail("Invalid menu message.")
				var options: PackedStringArray = lines[0].split("\n")
				if not result.has("answer"):
					result.choice_pending = true
					if not displayed.is_empty():
						result.prompt_messages = displayed
						result.prompt_layout = layout
					result.option_labels = options
					return true
				if not _in_range(result.answer, options.size()):
					return _fail("Invalid menu selection.")
				bank.variables[int(op.destination_variable)] = int(result.answer)
				result.erase("answer")
				result.erase("choice_pending")
				result.erase("prompt_messages")
				result.erase("prompt_layout")
				result.erase("option_labels")
			"store_choice_flag":
				var bit := int(op.flag)
				if not _in_range(bit, BANK_SIZE):
					return _fail("Invalid choice flag.")
				if not result.has("answer"):
					result.choice_pending = true
					if not displayed.is_empty():
						result.prompt_messages = displayed
						result.prompt_layout = layout
					return true
				for changed in range(bit if result.answer else bit & ~7, bit + 1):
					bank.flags[changed] = result.answer
					if not is_common and flag_fields.has(changed):
						result.story[flag_fields[changed]] = result.answer
				result.erase("answer")
				result.erase("choice_pending")
				result.erase("prompt_messages")
				result.erase("prompt_layout")
			"nop":
				pass
			"activate_open_window":
				if not _in_range(op.get("window_id"), 256):
					return _fail("Expected a window selector byte.")
				if int(op.window_id) in open_windows:
					window = int(op.window_id)
			"increase_tavern_contact":
				if not _in_range(op.get("contact_id"), TAVERN_CONTACTS) or not _in_range(op.get("amount"), 256):
					return _fail("Invalid tavern contact or increment.")
				var id := int(op.contact_id)
				var current = contact_relation(id, result.story, records)
				if not _in_range(current, 256):
					return _fail("Missing tavern contact relation.")
				raise_contact(id, result.story, current, op.amount)
			"select_window":
				if not _in_range(op.get("window_id"), 4):
					return _fail("Invalid dialogue window.")
				window = int(op.window_id)
				if window not in open_windows and open_windows.size() < 2:
					open_windows.append(window)
			"draw_portrait", "draw_variable_portrait":
				var id = _element(bank.variables, int(op.portrait_variable)) if op.op == "draw_variable_portrait" else op.get("portrait_id")
				if not _in_range(id, 128) or (entry.has("portrait_ids") and int(id) not in entry.portrait_ids):
					return _fail("Invalid dialogue portrait.")
				faces[window] = int(id)
			"format_message":
				var lines = messages.get(str(int(op.message_id)))
				if not lines is Array or lines.size() != 1 or not lines[0] is String:
					return _fail("Expected a single name record.")
				string_buffer = lines[0]
			"draw_event_image":
				var path := PROGRAM_DIRECTORY + "%s/%d.png" % [entry.bank, int(op.image_id)]
				if not FileAccess.file_exists(path):
					return _fail("Missing event illustration: " + path)
				scene_image = {"path": path, "position": Vector2i(int(op.x), int(op.y))}
			"duel":
				if not _in_range(op.get("opponent_id"), 120):
					return _fail("Invalid duel opponent.")
				result.duel_opponent = int(op.opponent_id)
				pc += 1
				return true
			"queue_next_subblock", "queue_next_block":
				if not result.story.has("route_subblock") and not is_common:
					return _fail("Missing chapter progress.")
				if op.op == "queue_next_subblock":
					next_subblock = true
				else:
					next_block = true
			"close_top_window":
				if not open_windows.is_empty():
					faces.erase(open_windows.pop_back())
				window = 0 if open_windows.is_empty() else open_windows.back()
			"close_all_windows":
				open_windows.clear()
				faces.clear()
				window = 0
			"show_message":
				if not _in_range(op.get("message_id"), entry.message_count):
					return _fail("Invalid message record.")
				var message := int(op.message_id)
				displayed.append(message)
				var lines = messages.get(str(message))
				if not lines is Array or lines.is_empty():
					return _fail("Missing message %d." % message)
				for line in lines:
					if not line is String:
						return _fail("Invalid text for message %d." % message)
				layout = {"active": window, "faces": faces.duplicate()}
				# Window 0 uses the facility picture unless CC/CD supplied a face.
				# Keep it while a portrait in the other window replies.
				if 0 in open_windows and not faces.has(0) and not faces.is_empty():
					layout.facility_open = true
				if not scene_image.is_empty():
					layout.image = scene_image
			"wait_for_advance":
				if displayed.is_empty():
					return _fail("Expected a message before the wait.")
				result.messages.append(displayed.back())
				if displayed.size() > 1:
					layout.preceding = displayed.slice(0, -1)
				result.layouts.append(layout)
				pc += 1
				return true
			"end":
				if is_common:
					var marker = bank.variables[EVENT_VARIABLE]
					result.common_event = marker is Array or marker != 0
				# MAIN 0x377F4 commits both latches on exit, in this order.
				var block_key := "common_block" if is_common else "route_block"
				var sub_key := "common_subblock" if is_common else "route_subblock"
				if next_subblock:
					result.story[sub_key] = int(result.story.get(sub_key, 0)) + 1
				if next_block:
					# MAIN 0x378B2 returns a changed common block to the idle dispatcher.
					result.story[block_key] = 0 if is_common else int(result.story.get(block_key, 0)) + 1
					result.story[sub_key] = 0
					for i in 32:
						bank.flags[i] = false
						if flag_fields.has(i) and flag_fields[i] != "ship_collected":
							result.story[flag_fields[i]] = false
				if not fleet_orders.finish(result.story):
					return _fail("Could not plot scenario fleet course.")
				result.erase("execution")
				return true
			_:
				return _fail("Unsupported operation %s." % op.get("op"))
		pc += 1
	return _fail("Reached the end of the subblock without an end instruction.")
