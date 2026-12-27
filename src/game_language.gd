extends RefCounted

const Cache := preload("res://src/steam_cache.gd")
const ROOT := "res://" + Cache.PREFIX
const UI := "res://src/ui/ja.json"
const EXTRAS := "res://src/ui/extra.jsonl"
const INDEX := ROOT + "language.json"
const JAPANESE := "ja"
const CHINESE := "zh-TW.json"
const IMPORTED := "@imported"
# Keep the same file limit and ordered substitutions as tools/steam_text.py.
const MAX_BYTES := 64 * 1024 * 1024
const TOKENS := r"\$(?:[dr]\d\d|[ns])|\$|%(?:-?\d*(?:\.\d+)?l?[sduwf]|%)|%|\x1b[BCF]\d|[\x00-\x09\x0b-\x1f]|\x{a7}"
const SHIP_LABELS := preload("res://src/ship_labels.tres")

static var bindings := {}
static var phrases := {}
var current := ""
var initial := ""
var directory := Cache.DRAFT.get_base_dir()
var template := {}
var interface_text := {}
var extra_text := {}
var imported_ui := {}
var choices := {}
var ui := {}
var error := ""
var ship_defaults := {}
var _tokens := RegEx.create_from_string(TOKENS)


func _init() -> void:
	for key in SHIP_LABELS.get_meta_list():
		ship_defaults[key] = SHIP_LABELS.get_meta(key)
	interface_text = JSON.parse_string(FileAccess.get_file_as_string(UI))
	extra_text = _extras()


# The bundled additions are independent of player drafts and the imported template.
func _extras() -> Dictionary:
	var result := {}
	for line in FileAccess.get_file_as_string(EXTRAS).split("\n", false):
		var item = JSON.parse_string(line)
		if (not item is Dictionary or item.get("source") != "starter" or not item.get("id") is String
				or not item.id.begins_with("UI/") or item.id.count(":") != 1
				or result.has(item.id) or interface_text.has(item.id)
				or not item.get(JAPANESE) is String or not item.get(CHINESE.get_basename()) is String
				or _codes(item[JAPANESE]) != _codes(item[CHINESE.get_basename()])
				or (item.has("en") and (not item.en is String or _codes(item[JAPANESE]) != _codes(item.en)))):
			push_error("Invalid supplemental interface record in " + EXTRAS)
			return {}
		result[item.id] = item
	return result


func configure(cache, requested := "") -> void:
	choices.clear()
	imported_ui.clear()
	bindings.clear()
	template.clear()
	var path: String = cache.directory.path_join(Cache.TEMPLATE) if not cache.directory.is_empty() else ROOT + Cache.TEMPLATE
	if FileAccess.file_exists(INDEX) and FileAccess.file_exists(path):
		var data = JSON.parse_string(FileAccess.get_file_as_string(INDEX))
		var records = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary and data.get("files") is Dictionary and data.get("choices") is Array \
				and records is Dictionary and _valid_template(records, data.files):
			bindings = data.files
			template = records
			imported_ui = data.get("interface", {})
			for key in data.choices:
				choices[key] = true
	for key in interface_text:
		template[key] = {"ja": interface_text[key], "text": ""}
	initial = JAPANESE
	if cache.receipt.get("translated", 0) > 0 or not imported_ui.is_empty():
		initial = IMPORTED
	if requested.is_empty():
		requested = initial
	if not select(requested):
		push_warning("Unavailable language selection: " + error)
		_apply(initial, {})


func _valid_template(records: Dictionary, files_by_path: Dictionary) -> bool:
	# The reference copy lives outside the ZIP. An incomplete template must
	# never feed missing names or keys into a running game.
	for key in records:
		if not records[key] is Dictionary or not records[key].get("ja") is String:
			return false
	for rows in files_by_path.values():
		for row in rows:
			for key in row[1]:
				if not records.has(key):
					return false
	return true


func files() -> PackedStringArray:
	var names := PackedStringArray()
	if DirAccess.dir_exists_absolute(directory):
		for file in DirAccess.get_files_at(directory):
			if file.get_extension().to_lower() == "json" and file != Cache.TEMPLATE:
				names.append(file)
	names.sort()
	return names


func prepare_folder() -> bool:
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory)) != OK:
		return false
	var path := directory.path_join(Cache.TEMPLATE)
	if FileAccess.file_exists(path):
		return true
	var output := FileAccess.open(path, FileAccess.WRITE)
	if not output:
		return false
	var document := template_document()
	output.store_string(document)
	output.close()
	return FileAccess.get_file_as_string(path) == document


func template_document() -> String:
	var document := JSON.stringify(template, "  ") + "\n"
	# Godot leaves some C0 codes (notably END's ESC) as literal bytes.
	# Keep the pretty printer's line breaks and escape the rest for JSON editors.
	for code in range(1, 0x20):
		if code != 0x0a:
			document = document.replace(String.chr(code), "\\u%04x" % code)
	return document


func _codes(value: String) -> PackedStringArray:
	var result := PackedStringArray()
	for token in _tokens.search_all(value):
		result.append(token.get_string())
	return result


func _validate(edits: Dictionary) -> bool:
	for key in edits:
		error = str(key)
		var entry = edits[key]
		if not template.has(key) or not entry is Dictionary or entry.size() != 2 or not entry.get("text") is String:
			return false
		var original: String = template[key].ja
		if entry.get("ja") == "" and entry.text == "":
			continue
		if entry.get("ja") != original:
			return false
		var value: String = entry.text
		if value.is_empty():
			continue
		if value.strip_edges().is_empty() or _codes(value) != _codes(original):
			return false
		if choices.has(key):
			var items := value.split("\n")
			if items.size() != original.split("\n").size():
				return false
			for item in items:
				if item.strip_edges().is_empty():
					return false
	return true


func select(id: String) -> bool:
	var file := ""
	if id != JAPANESE and not (id == IMPORTED and initial == IMPORTED):
		if id != id.get_file() or id not in files():
			error = id
			return false
		file = id
	var edits := {}
	if not file.is_empty():
		error = file
		var input := FileAccess.open(directory.path_join(file), FileAccess.READ)
		if not input or input.get_length() > MAX_BYTES:
			return false
		var source := input.get_as_text().trim_prefix("\ufeff")
		var parser := JSON.new()
		if parser.parse(source) != OK or not parser.data is Dictionary:
			error = "%s (%d)" % [file, parser.get_error_line()]
			return false
		edits = parser.data
		if not _validate(edits):
			return false
		# The JSON reader keeps the last duplicate. Count property tokens
		# outside quoted strings before trusting the two-field records.
		var keys := 0
		for token in RegEx.create_from_string(r'"(?:[^"\\]|\\.)*"\s*:?').search_all(source):
			if token.get_string().ends_with(":"):
				keys += 1
		if keys != edits.size() * 3:
			error = file
			return false
	_apply(id, edits, not file.is_empty())
	return true


func _apply(id: String, edits: Dictionary, from_file := false) -> void:
	error = ""
	current = id
	phrases.clear()
	ui.clear()
	# The base cache is immutable. Always start a new language from Japanese,
	# never from the last translation or the player's saved names.
	if id != initial or from_file:
		for key in template:
			var value: String = edits.get(key, {}).get("text", "")
			phrases[key] = template[key].ja if value.is_empty() else value
	for key in interface_text:
		var value: String = imported_ui.get(key, interface_text[key]) if id == IMPORTED else phrases.get(key, interface_text[key])
		_add_label(key, value)
	var locale := CHINESE.get_basename() if id == CHINESE or id.begins_with(CHINESE.get_basename() + "-") else JAPANESE
	for key in extra_text:
		_add_label(key, extra_text[key][locale])
	for key in ship_defaults:
		SHIP_LABELS.set_meta(key, ship_defaults[key])
	_set_labels(SHIP_LABELS, "ship_labels")


func _add_label(key: String, value: String) -> void:
	var parts := key.trim_prefix("UI/").split(":", true, 1)
	if not ui.has(parts[0]):
		ui[parts[0]] = {}
	ui[parts[0]][parts[1]] = value


# Only paths defined by the application's UI catalog can address a property.
# Apply them before _ready so dynamic controls use localized metadata too.
func translate_node(node: Node) -> void:
	if ui.is_empty():
		return
	var scene := node if not node.scene_file_path.is_empty() else node.owner
	if not scene or not scene.scene_file_path.begins_with("res://src/"):
		return
	var key := scene.scene_file_path.get_file().get_basename()
	if node != scene:
		key += "/" + str(scene.get_path_to(node))
	_set_labels(node, key)


func _set_labels(target: Object, key: String) -> void:
	if not ui.has(key):
		return
	var entries: Dictionary = ui[key]
	for field in entries:
		var parts: PackedStringArray = field.split("/")
		var name := parts[0].trim_prefix("@")
		var meta := parts[0].begins_with("@")
		var value = entries[field]
		if parts.size() > 1:
			var group = target.get_meta(name) if meta else target.get(name)
			group = group.duplicate()
			var index = parts[1] if group is Dictionary else parts[1].to_int()
			group[index] = value
			value = group
		if meta:
			target.set_meta(name, value)
		else:
			target.set(name, value)


static func read(path: String) -> Variant:
	var name := path.trim_prefix(ROOT)
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if phrases.is_empty() or not bindings.has(name) or not data is Dictionary:
		return data
	for entry in bindings[name]:
		var fields: Array = entry[0]
		var ids: Array = entry[1]
		var row = data
		for i in fields.size() - 1:
			row = row[fields[i]]
		var value: String = phrases[ids.front()]
		if ids.size() > 1:
			value += "・" + phrases[ids.back()]
		if fields[0] == "dialogue":
			# Same END control sequence and argument order as ending_line().
			value = value.trim_prefix("\u001bC7\u001bB0\u001bF5")
			for field in ["{given}", "{surname}"]:
				var pos := value.find("%s")
				if pos >= 0:
					value = value.substr(0, pos) + field + value.substr(pos + 2)
		elif fields[0] == "sea_events":
			value = value.strip_edges()
		row[fields.back()] = value
	return data
