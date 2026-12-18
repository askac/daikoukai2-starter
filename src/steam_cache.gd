extends RefCounted

# The pointer is local to this Godot user profile. Only completed, verified
# directories can become active. Personal copies of the template are never read here.
const ROOT := "user://steam/"
const ACTIVE := ROOT + "active.txt"
const PACK := "materials.zip"
const TEMPLATE := "translation-template.json"
const DRAFT := "user://translations/my.personal.json"
const PREFIX := "assets/generated/"
const CATALOG := "res://" + PREFIX + "catalog.json"
const SCENE := "res://src/steam_import.tscn"
const MENU := "res://src/main.tscn"

var directory := ""
var receipt := {}
var invalid := false


func restore() -> void:
	if not FileAccess.file_exists(ACTIVE):
		return
	var id := FileAccess.get_file_as_string(ACTIVE).strip_edges()
	invalid = not activate(id, false)


func prepare_draft(template := "") -> bool:
	# Copy once on explicit request. New imports never overwrite the player's work.
	if FileAccess.file_exists(DRAFT):
		return true
	if template.is_empty():
		template = directory.path_join(TEMPLATE)
	if directory.is_empty() or not FileAccess.file_exists(template):
		return false
	var target := ProjectSettings.globalize_path(DRAFT)
	if DirAccess.make_dir_recursive_absolute(target.get_base_dir()) != OK:
		return false
	if DirAccess.copy_absolute(ProjectSettings.globalize_path(template), target) != OK:
		return false
	return FileAccess.get_sha256(DRAFT) == FileAccess.get_sha256(template)


func _verify(path: String) -> Dictionary:
	var metadata := path.path_join("receipt.json")
	var pack := path.path_join(PACK)
	if not FileAccess.file_exists(metadata) or not FileAccess.file_exists(pack):
		return {}
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(metadata)) != OK:
		return {}
	var info = parser.data
	if not info is Dictionary or info.get("schema") != "native-steam-import-v1" or info.get("language") != "ja":
		return {}
	if not info.get("sha256") is String or info.sha256.length() != 64 or FileAccess.get_sha256(pack) != info.sha256:
		return {}
	var reader := ZIPReader.new()
	if reader.open(pack) != OK:
		return {}
	var names := reader.get_files()
	# A resource pack can shadow scripts and scenes. Permit only the generated
	# material namespace and raw formats produced by the offline converters.
	var allowed := RegEx.create_from_string("^assets/generated/([a-zA-Z0-9_-]+/)*[a-zA-Z0-9_-]+\\.(json|png|wav|bin)$")
	var seen := {}
	for item in names:
		if seen.has(item) or not allowed.search(item):
			reader.close()
			return {}
		seen[item] = true
	reader.close()
	if names.size() != info.get("entries") or not info.get("audio") is bool:
		return {}
	for field in ["records", "translated", "ports"]:
		if typeof(info.get(field)) not in [TYPE_INT, TYPE_FLOAT] or info[field] < 0 or info[field] != int(info[field]):
			return {}
	if info.translated > info.records or info.ports == 0:
		return {}
	for key in ["catalog.json", "texts.json", "title/motion.json", "title/title.png", "scenarios/programs/records.json",
			"scenarios/programs/SNR0.json", "world/world.json", "world/terrain.bin", "world/climate.bin", "combat/combat.json"]:
		if not seen.has(PREFIX + key):
			return {}
	if info.audio and not seen.has(PREFIX + "audio/music.json"):
		return {}
	return info


func activate(id: String, remember := true) -> bool:
	if id.length() != 16 or not id.is_valid_hex_number(false) or id.get_file() != id:
		return false
	var path := ROOT + id
	var info := _verify(path)
	if info.is_empty():
		return false
	if remember:
		var pending := path.path_join("active.tmp")
		var file := FileAccess.open(pending, FileAccess.WRITE)
		if not file:
			return false
		file.store_string(id)
		file.close()
		if FileAccess.get_file_as_string(pending) != id:
			return false
	if not ProjectSettings.load_resource_pack(ProjectSettings.globalize_path(path.path_join(PACK))):
		return false
	if remember:
		var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(path.path_join("active.tmp")), ProjectSettings.globalize_path(ACTIVE))
		if err != OK or FileAccess.get_file_as_string(ACTIVE) != id:
			if not directory.is_empty():
				ProjectSettings.load_resource_pack(ProjectSettings.globalize_path(directory.path_join(PACK)))
			return false
	directory = path
	receipt = info
	invalid = false
	return true
