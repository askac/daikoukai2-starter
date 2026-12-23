extends RefCounted

const Language := preload("res://src/game_language.gd")
const PATH := "res://assets/generated/scenarios/programs/records.json"
# DATA1 groups 12 and 13. MAIN 0x2CD74..0x2CD83 uses MENU.DAT 57
# for the ports beyond the street market table.
const PORT_COUNT := 130
const STREET_PORT_COUNT := 100
# DATA1 group 0. MAIN 0x1BDE4..0x1C32C updates these fields at month end.
const COUNTRY_INCOME := "0/%d/0/16"
const COUNTRY_TARGET := "0/%d/2/8"
const COUNTRY_POLICY := "0/%d/3/8"
const COUNTRY_PORT := "0/%d/4/8"
# MAIN 0x1CD5E..0x1CE1B, monthly aid balances in group 0.
const AID_FUNDS := "0/%d/5/8"
const AID_SUPPLIES := "0/%d/6/8"
const AID_TYPE := "0/%d/7/8"
const AID_SHIPS := "0/%d/8/8"
const AID_CAP := 100
const LAST_AID_TYPE := 7
static var tables := {}
static var names := {}
static var guild_jobs: Array
static var guild_info: Dictionary
static var fleet_header: int
static var ship_slots: int


static func signed_word(word: int) -> int:
	return word if word < 0x8000 else word - 0x10000


static func _load() -> bool:
	if not tables.is_empty():
		return true
	if not FileAccess.file_exists(PATH):
		push_error("Import the scenario record tables with tools/import_scenarios.py.")
		return false
	var data = Language.read(PATH)
	if not data is Dictionary or data.get("schema") != "native-scenario-records-v1" or not data.get("groups") is Dictionary:
		return false
	if (not data.get("names") is Dictionary or data.groups.size() != 20
			or int(data.get("fleet_header", 0)) <= 0 or int(data.get("ship_slots", 0)) <= 0):
		return false
	for id in data.groups.size():
		var group = data.groups.get(str(id))
		if (not group is Dictionary or not group.get("rows") is Array or group.rows.is_empty()
				or int(group.get("stride", 0)) <= 0 or int(group.get("base", -1)) < 0):
			return false
		var rows := PackedByteArray()
		for row in group.rows:
			if not row is String:
				return false
			var bytes: PackedByteArray = row.hex_decode()
			if bytes.size() != int(group.stride):
				return false
			rows.append_array(bytes)
		group.bytes = rows
		group.erase("rows")
	tables = data.groups
	names = data.names
	guild_jobs = data.get("guild_jobs", [])
	guild_info = data.get("guild_info", {})
	fleet_header = int(data.fleet_header)
	ship_slots = int(data.ship_slots)
	return true


@warning_ignore("integer_division")
static func count(group: int) -> int:
	if not _load() or not tables.has(str(group)):
		return 0
	var source: Dictionary = tables[str(group)]
	return source.bytes.size() / int(source.stride)


# Groups 2 and 6 are singletons. MAIN's group 18 resolver reads the
# selected colony into the same buffer, so all colonies have one word address.
static func pointer(address: Array, active_fleet: int) -> Variant:
	if not _load():
		return null
	var group := int(address[0])
	var id := int(address[1])
	var offset := int(address[2])
	if group == 7 and id < ship_slots:
		if active_fleet < 0:
			return null
		return pointer([8, active_fleet, fleet_header + id * int(tables["7"].stride) + offset], active_fleet)
	var table: Dictionary = tables[str(group)]
	return (int(table.base) + (0 if group in [2, 6, 18] else id * int(table.stride)) + offset) & 0xffff


static func initial(address: Array, width: int, active_fleet: int) -> Variant:
	if not _load():
		return null
	var group := int(address[0])
	var id := int(address[1])
	var offset := int(address[2])
	if group == 7 and id < ship_slots:
		if active_fleet < 0:
			return null
		return initial([8, active_fleet, fleet_header + id * int(tables["7"].stride) + offset], width, active_fleet)
	var table: Dictionary = tables[str(group)]
	var start := (0 if group in [2, 6] else id * int(table.stride)) + offset
	var bytes: PackedByteArray = table.bytes
	if start < 0 or start + (width >> 3) > bytes.size():
		return null
	return bytes.decode_u16(start) if width == 16 else int(bytes[start])


static func display_name(reference: Variant, story: Dictionary) -> String:
	if not _load():
		return ""
	if reference is Array and reference.size() == 3:
		var id := str(int(reference[1]))
		if reference[0] == 12 and reference[2] == 4 and story.get("port_names", {}).has(id):
			return story.port_names[id]
		if reference[0] == 3 and reference[2] in [0, 13]:
			var sailor: Dictionary = story.get("people", {}).get(id, {})
			var field := "name" if reference[2] == 0 else "surname"
			if sailor.has(field):
				return sailor[field]
		return names.get("%d/%d/%d" % reference, "")
	if typeof(reference) in [TYPE_INT, TYPE_FLOAT]:
		return names.get(str(int(reference)), "")
	return ""


# MAIN 0x1A981 initializes the first 98 village slots on a new game.
# Fifty lose the hidden bit. Ten distinct remaining sites hold treasures.
const RANDOM_VILLAGES := 98
const VISIBLE_VILLAGES := 50
const FIRST_TREASURE := 90
const FIRST_TREASURE_ITEM := 80
const TREASURES := 10


static func discovery_layout(seed_value: int) -> Dictionary:
	var rng := preload("res://src/game_random.gd").new(seed_value)
	var layout := {}
	var visible := {}
	while visible.size() < VISIBLE_VILLAGES:
		var id := rng.below(RANDOM_VILLAGES)
		if not visible.has(id):
			visible[id] = true
			var flags = initial([16, id, 6], 8, -1)
			if flags == null:
				return {}
			layout["16/%d/6/8" % id] = int(flags) & 0x7f
	var count := 0
	while count < TREASURES:
		var id := rng.below(RANDOM_VILLAGES)
		var key := "16/%d/4/8" % id
		if visible.has(id) or layout.has(key):
			continue
		layout[key] = FIRST_TREASURE + count
		layout["17/%d/18/8" % (FIRST_TREASURE_ITEM + count)] = id
		count += 1
	return layout
