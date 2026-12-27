extends RefCounted

const Language := preload("res://src/game_language.gd")
const ScenarioEvent := preload("res://src/scenario_event.gd")
const RandomSource := preload("res://src/game_random.gd")
const Contracts := preload("res://src/navigator_contract.gd")
# MAIN 0x312BF and 0x312E5 draw from all 41 sailors, starting at 79.
const INFORMANT_BASE := 79
const INFORMANT_COUNT := 41
const TEXT_PATH := "res://assets/generated/texts.json"

var facilities: Dictionary
var common_messages: Dictionary
var messages: Dictionary
var encounter_labels: Array
var naval_labels: Array
var naval_info_labels: Array
var information_labels: Array
var management_labels: Array
var fleet_kinds: Array
var battle_results: Array
var sailing_labels: Array
var navigation_labels: Array
var stopped_labels: Array
var item_labels: Array
var watch_labels: Array
var village_labels: Array
var coast_labels: Array
var rank_titles: Array
var guild_labels: Array
var palace_labels: Array
var audience_labels: Array
var dock_labels: Array
var storage_labels: Array
var supply_labels: Array
var supply_port_labels: Array
var shipyard_labels: Array
var refit_labels: Array
var counter_labels: Dictionary
var patron_labels: Array
var coordinate_labels: Array
var workshop_labels: Array
var skill_labels: Array
var tavern_labels: Array
var fame_titles: Array
var guest_fleets: Array
var inn_fleets: Array
var contact_labels: Array
var question_labels: Array
var investigation_labels: Array
var tavern_interview: Array
var inn_interview: Array
var interview_label: String
var facility_labels: Array
var lodging_label: String
var worship_label: String
var donation_label: String
var standings_label: String
var fortune_labels: Array
var compass_labels: Array
var dock_greeting: String
var service_messages: Dictionary
var given_name: String
var surname: String
var _default_given_name: String
var _default_surname: String
var portrait_ids: Array = []
var has_artwork := false


static func _integer(value: Variant) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_FLOAT] and is_finite(value) and value == floor(value)


static func texture(path: String) -> Texture2D:
	var img := Image.new()
	if FileAccess.file_exists(path) and img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) == OK:
		return ImageTexture.create_from_image(img)
	return load(path) as Texture2D if ResourceLoader.exists(path) else null


func load_for(session) -> bool:
	var path: String = session.opening_directory(session.route) + "opening.json"
	var route: Dictionary = session.ROUTES[session.route]
	if not FileAccess.file_exists(path) or not FileAccess.file_exists(TEXT_PATH):
		return false
	var data = Language.read(path)
	var texts = Language.read(TEXT_PATH)
	if not data is Dictionary or data.get("schema") not in ["native-opening-v1", "native-opening-v2"] or data.get("route") != session.route:
		return false
	has_artwork = data.schema == "native-opening-v2"
	if has_artwork:
		if not data.get("portrait_ids") is Array:
			return false
		for id in data.portrait_ids:
			if not _integer(id) or id < 0 or id >= 128 or int(id) in portrait_ids:
				return false
			portrait_ids.append(int(id))
	if data.get("port") != route.port or data.get("bank") != route.bank or not data.get("facilities") is Dictionary:
		return false
	if not data.get("given_name") is String or not data.get("surname") is String:
		return false
	if not texts is Dictionary or not texts.get("banks") is Dictionary:
		return false
	for bank in [data.bank, ScenarioEvent.COMMON_BANK, "MENU.DAT", "MESSAGE.DAT"]:
		if not texts.banks.get(bank) is Dictionary:
			return false
	encounter_labels = texts.banks.get("MENU.DAT", {}).get("54", [])
	facility_labels = texts.banks["MENU.DAT"].get("58", [])
	supply_labels = texts.banks["MENU.DAT"].get("21", [])
	supply_port_labels = texts.banks["MENU.DAT"].get("57", [])
	shipyard_labels = texts.banks["MENU.DAT"].get("22", [])
	storage_labels = texts.banks["MENU.DAT"].get("8", [])
	refit_labels = texts.banks["MENU.DAT"].get("23", [])
	counter_labels = {"bank": texts.banks["MENU.DAT"].get("0", []), "item_shop": texts.banks["MENU.DAT"].get("5", [])}
	patron_labels = texts.banks["MENU.DAT"].get("24", [])
	coordinate_labels = texts.banks["MENU.DAT"].get("48", [])
	workshop_labels = texts.banks["MENU.DAT"].get("25", [])
	skill_labels = texts.banks["MENU.DAT"].get("43", [])
	tavern_labels = texts.banks["MENU.DAT"].get("15", [])
	fame_titles = texts.banks["MENU.DAT"].get("10", [])
	guest_fleets = texts.banks["MENU.DAT"].get("11", [])
	inn_fleets = texts.banks["MENU.DAT"].get("2", [])
	contact_labels = texts.banks["MENU.DAT"].get("14", [])
	question_labels = texts.banks["MENU.DAT"].get("13", [])
	investigation_labels = [texts.banks["MENU.DAT"].get("44", []), texts.banks["MENU.DAT"].get("45", [])]
	tavern_interview = texts.banks["MENU.DAT"]["12"]
	inn_interview = texts.banks["MENU.DAT"]["3"]
	interview_label = texts.banks["MENU.DAT"]["4"][0]
	lodging_label = texts.banks["MENU.DAT"]["4"][2]
	standings_label = texts.banks["MENU.DAT"]["4"][1]
	worship_label = texts.banks["MENU.DAT"]["7"][0]
	donation_label = texts.banks["MENU.DAT"]["7"][1]
	fortune_labels = texts.banks["MENU.DAT"].get("17", [])
	compass_labels = texts.banks["MENU.DAT"]["40"]
	if encounter_labels.size() != 3:
		return false
	naval_labels = texts.banks.get("MENU.DAT", {}).get("50", [])
	naval_info_labels = texts.banks["MENU.DAT"].get("51", [])
	information_labels = texts.banks["MENU.DAT"].get("26", [])
	management_labels = texts.banks["MENU.DAT"].get("27", [])
	fleet_kinds = texts.banks["MENU.DAT"].get("52", [])
	battle_results = texts.banks["MENU.DAT"].get("53", [])
	if information_labels.size() < 10 or management_labels.size() < 6 or fleet_kinds.size() < 3 or battle_results.size() < 3:
		return false
	sailing_labels = texts.banks["MENU.DAT"].get("28", [])
	navigation_labels = texts.banks["MENU.DAT"].get("29", [])
	stopped_labels = texts.banks["MENU.DAT"].get("46", [])
	item_labels = texts.banks["MENU.DAT"].get("33", [])
	watch_labels = texts.banks["MENU.DAT"].get("39", [])
	village_labels = texts.banks["MENU.DAT"].get("35", [])
	coast_labels = texts.banks["MENU.DAT"].get("36", [])
	if (sailing_labels.size() < 6 or navigation_labels.size() < 6 or stopped_labels.size() < 6
			or item_labels.size() < 2 or watch_labels.size() < 3 or compass_labels.size() < 8 or village_labels.size() < 5 or coast_labels.size() < 4
			or inn_interview.size() < 2 or tavern_interview.size() < 3 or tavern_labels.size() < 6
			or contact_labels.size() < 4 or question_labels.size() < 3
			or fame_titles.size() < 3 or guest_fleets.size() < 3 or inn_fleets.size() < 3
			or investigation_labels[0].size() < 3 or investigation_labels[1].size() < 3):
		return false
	guild_labels = texts.banks["MENU.DAT"].get("1", [])
	# MAIN 0x2F20B displays only the first four of five stored labels.
	palace_labels = texts.banks["MENU.DAT"].get("16", []).slice(0, 4)
	audience_labels = texts.banks["MENU.DAT"].get("55", [])
	if palace_labels.size() != 4 or audience_labels.size() != 3:
		return false
	messages = texts.banks[data.bank]
	common_messages = texts.banks[ScenarioEvent.COMMON_BANK]
	service_messages = texts.banks["MESSAGE.DAT"]
	var abroad: bool = session.port.port_id != route.port
	var city = data.get("destinations", {}).get(session.port.port_id, {})
	var doors: Dictionary = session.port.doors
	var manifest_rooms: Array = data.get("rooms", [])
	var use_doors := not doors.is_empty() and not manifest_rooms.is_empty()
	if not use_doors and ((abroad and city.is_empty()) or (not abroad and not route.has("dispatch"))):
		return false
	var keys: Array = doors.keys() if use_doors else (["dock"] if abroad else route.facilities)
	var records := {}
	if use_doors or "dock" in keys or session.route == "otto":
		# MAIN 0x2CF75 loads MENU record 9. 0x2CFFC supplies MESSAGE record 56.
		var labels = texts.banks.get("MENU.DAT", {}).get("9")
		var greeting = texts.banks.get("MESSAGE.DAT", {}).get("56")
		if not labels is Array or labels.size() != 3 or not greeting is Array or greeting.is_empty():
			return false
		for line in labels + greeting:
			if not line is String:
				return false
		dock_labels = labels
		dock_greeting = "\n".join(greeting)
		if not data.get("dock_record_reads") is Array:
			push_error("Regenerate the opening with tools/import_opening.py for this route.")
			return false
		for row in data.dock_record_reads:
			if not row is Array or row.size() != 5:
				return false
			for number in row:
				if not _integer(number) or number < 0:
					return false
			if int(row[3]) not in [8, 16] or row[4] >= (1 << int(row[3])):
				return false
			var field := "%d/%d/%d/%d" % row.slice(0, 4)
			if records.has(field):
				return false
			records[field] = int(row[4])
	for key in keys:
		var cell: Variant
		var dispatch: Variant
		if use_doors:
			if key not in manifest_rooms:
				continue
			if not doors[key] is Dictionary:
				return false
			cell = doors[key].get("cell")
			dispatch = doors[key].get("dispatch")
		else:
			if not data.facilities.has(key):
				continue
			if not data.facilities[key] is Dictionary:
				return false
			cell = city.get("cell") if abroad else data.facilities[key].get("cell")
			dispatch = [city.id, 3] if abroad else route.dispatch[key]
		if not dispatch is Array or dispatch.size() != 2 or not _integer(dispatch[0]) or not _integer(dispatch[1]):
			return false
		if not cell is Array or cell.size() != 2 or not _integer(cell[0]) or not _integer(cell[1]):
			return false
		if not session.port.can_stand(Vector2i(int(cell[0]), int(cell[1]))):
			return false
		# Both opening chapter indices are zero in the new-game data.
		var program := ScenarioEvent.load_entry(route.bank, 0, 0, dispatch)
		if program.is_empty():
			return false
		if has_artwork:
			program.portrait_ids = portrait_ids
		facilities[key] = {"cell": cell, "program": program, "dispatch": dispatch}
		if use_doors or key == "dock" or session.route == "otto":
			var common := ScenarioEvent.load_entry(ScenarioEvent.COMMON_BANK, 0, 0, dispatch)
			var common_text = texts.banks.get(ScenarioEvent.COMMON_BANK)
			if common.is_empty() or not common_text is Dictionary:
				return false
			facilities[key].merge({"common": common, "common_text": common_text, "records": records})
	var titles = data.get("rank_titles", [])
	if not titles is Array or titles.any(func(title): return not title is String or title.is_empty()):
		return false
	rank_titles = titles
	_default_given_name = data.given_name
	_default_surname = data.surname
	refresh_name(session)
	return true


func refresh_name(session) -> void:
	var id := str(session.ROUTES[session.route].protagonist_id)
	var captain: Dictionary = session.story.get("people", {}).get(id, {})
	given_name = captain.get("name", _default_given_name)
	surname = captain.get("surname", _default_surname)


func at_cell(cell: Vector2i) -> String:
	for key in facilities:
		var door: Array = facilities[key].cell
		if cell == Vector2i(int(door[0]), int(door[1])):
			return key
	return ""


func departure_prompt(record: int, story: Dictionary) -> String:
	var prompt := page(record, service_messages)
	if record == 61:
		prompt = prompt % preload("res://src/ship_stores.gd").provision_days(story)
	return prompt


func page(record: int, bank: Variant = null, caption: Variant = null) -> String:
	var lines: Array = (messages if bank == null else bank)[str(record)]
	var message := "\n".join(lines)
	message = message.replace("$n", given_name).replace("$s", surname)
	if message.begins_with("§"):
		var end := message.find("§", 1)
		if end > 0:
			var name_tag := message.substr(1, end - 1)
			var speech := message.substr(end + 1).trim_prefix("\n")
			if caption != null:
				caption.name = name_tag
				return speech
			return name_tag + "\n" + speech
	return message


# MAIN 0x3124A..0x31395 and 0x299BA. The bank remembers the port and
# informant between visits, including when the player asks in another town.
@warning_ignore_start("integer_division")
func guild_reminder(visit: Dictionary) -> String:
	var story: Dictionary = visit.story
	var bank: Dictionary = story.common_bank
	var words: Array = bank.variables
	var city := int(words[16]) & 255
	var kind := int(words[6])
	if story.get("common_block", 0) == 0:
		var captain := int(visit.protagonist_id)
		var flags := int(story.get("people", {}).get(str(captain), {}).get("flags", ScenarioEvent.Records.initial([3, captain, 49], 8, -1)))
		var nation := int(story.get("diplomacy", {}).get("nation", flags & 15))
		return page(410 + nation, service_messages) + "\n" + page(932, service_messages)
	if kind < 6:
		return page(931, service_messages) if city == visit.port else page(338, service_messages) % ScenarioEvent.Records.display_name([12, city, 4], story)
	var item := int(words[18])
	var carried := ScenarioEvent.Equipment.carried(story)
	if kind != 11 or item in carried or ((item - 10) & 255) in carried:
		return page(595, service_messages)
	if city == 255:
		city = RandomSource.service_roll(story, Contracts.FIRST_DISTANT_PORT)
		words[16] = city
	var treasure := ScenarioEvent.Records.display_name([17, item, 0], story)
	if city == visit.port:
		if int(words[17]) == 255:
			var local := RandomSource.service_roll(story, (int(words[23]) + 1) & 0xffff) == 0
			var eligible := []
			for id in range(INFORMANT_BASE, INFORMANT_BASE + INFORMANT_COUNT):
				var port_id := int(story.get("people", {}).get(str(id), {}).get("port", ScenarioEvent.Records.initial([3, id, 45], 8, -1)))
				if port_id != 255 and (port_id < Contracts.FIRST_DISTANT_PORT) == local:
					eligible.append(id)
			# Only guard an empty region. Drawing from the filtered list changes the next roll.
			if eligible.is_empty():
				return page(595, service_messages)
			while words[17] not in eligible:
				words[17] = INFORMANT_BASE + RandomSource.service_roll(story, INFORMANT_COUNT)
		var sailor := int(words[17])
		return page(596, service_messages) % [treasure, ScenarioEvent.Records.display_name([3, sailor, 0], story), ScenarioEvent.Records.display_name([3, sailor, 13], story)] + "\n" + page(597, service_messages)
	var city_name := ScenarioEvent.Records.display_name([12, city, 4], story)
	var latitude := 640 - int(ScenarioEvent.Records.initial([12, city, 2], 16, -1))
	var longitude := (int(ScenarioEvent.Records.initial([12, city, 0], 16, -1)) + 1981) % 2160
	var coordinates := page(126 if latitude >= 0 else 127, service_messages) % (absi(latitude) * 8 / 57)
	coordinates += page(128 if longitude <= 1080 else 129, service_messages) % (mini(longitude, 2160 - longitude) / 6)
	return page(598, service_messages) % [treasure, city_name] + "\n" + page(600, service_messages) % city_name + coordinates + page(601, service_messages)
@warning_ignore_restore("integer_division")


# MAIN 0x314B0..0x31724 uses distance from 100 for the player's
# standing and distance from 30 for diplomatic relations.
func guild_intelligence(visit: Dictionary, country: int) -> Array[String]:
	var info: Dictionary = ScenarioEvent.Records.guild_info
	var story: Dictionary = visit.story
	var dip: Dictionary = story.get("diplomacy", {})
	var captain := int(visit.protagonist_id)
	var standing: int = int(dip.standing[country]) if dip.has("standing") else int(ScenarioEvent.Records.initial([1, captain, ScenarioEvent.STANDING_OFFSET + country], 8, -1))
	var overrides: Dictionary = story.get("record_overrides", {})
	var income := int(overrides.get(ScenarioEvent.Records.COUNTRY_INCOME % country, ScenarioEvent.Records.initial([0, country, 0], 16, -1)))
	var result: Array[String] = [info.countries[country] + "\n" + info.income % income + "%+d" % (standing - 100)]
	for other in ScenarioEvent.Diplomacy.STATELESS:
		if other == country:
			continue
		var relation := int(dip.relations[country][other]) if dip.has("relations") else int(ScenarioEvent.Records.initial([0, country, 11 + other], 8, -1))
		var offset := 18 + other
		var flags := int(story.get("record_overrides", {}).get("0/%d/%d/8" % [country, offset], ScenarioEvent.Records.initial([0, country, offset], 8, -1)))
		var line := "%s: %s %+d" % [info.relations, info.countries[other], relation - 30]
		if flags & 0x20:
			line += "\nAlliance"
		if flags & 0x10:
			line += "\nBlockade"
		result.append(line)
	var target := int(overrides.get(ScenarioEvent.Records.COUNTRY_TARGET % country, ScenarioEvent.Records.initial([0, country, 2], 8, -1)))
	result.append(page(88, service_messages) % [info.countries[country], info.countries[target]] if target < info.countries.size() else page(853, service_messages) % info.countries[country])
	var city := int(overrides.get(ScenarioEvent.Records.COUNTRY_PORT % country, ScenarioEvent.Records.initial([0, country, 4], 8, -1)))
	result.append(page(89, service_messages) % ScenarioEvent.Records.display_name([12, city, 4], story))
	return result


func palace_greeting(visit: Dictionary) -> String:
	if not visit.palace_admitted:
		return page(84, service_messages)
	var rank := int(visit.story.get("rank", 0))
	if rank <= 0:
		return page(576, service_messages)
	# MAIN 0x2F167..0x2F17B passes the captain's surname, then the rank title.
	var captain: Dictionary = visit.story.get("people", {}).get(str(int(visit.protagonist_id)), {})
	var title: String = rank_titles[rank - 1] if rank <= rank_titles.size() else ""
	return page(444, service_messages) % [captain.get("surname", surname), title]


func pages(records: Array, bank: Dictionary, variables := [], story := {}, caption: Variant = null) -> String:
	var parts := PackedStringArray()
	for record in records:
		parts.append(page(int(record), bank, caption))
	var text := "\n".join(parts)
	if "$d" in text:
		for i in variables.size():
			if typeof(variables[i]) in [TYPE_INT, TYPE_FLOAT]:
				text = text.replace("$d%02d" % i, str(int(variables[i])))
	if "$r" in text:
		for i in variables.size():
			var token := "$r%02d" % i
			if text.contains(token):
				var name_value := ScenarioEvent.Records.display_name(variables[i], story)
				if not name_value.is_empty():
					text = text.replace(token, name_value)
	return text
