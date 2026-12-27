extends RefCounted

const Cache := preload("res://src/steam_cache.gd")
const Language := preload("res://src/game_language.gd")
const Slots := preload("res://src/save_slots.gd")
const LOCAL_TEMPLATE := Cache.TRANSLATIONS + Cache.TEMPLATE

# A plan belongs to one confirmation. The file chooser can supply a parent
# directory, never the destination names or paths inside the player profile.
var session: Node
var root: String
var writes := {}
var originals := {}
var saves := 0
var caches := 0
var skipped := 0
var restart := false
var destination := ""
var error := ""
var detail := ""
var _moved := []
var _pending := {}


func _init(game: Node) -> void:
	session = game
	root = ProjectSettings.globalize_path(session.save_directory).simplify_path()


func _fail(key: String, name := "") -> bool:
	error = key
	detail = name
	return false


static func _linked(path: String) -> bool:
	var parent := DirAccess.open(path.get_base_dir())
	return parent == null or parent.is_link(path.get_file())


static func _exists(path: String) -> bool:
	return FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path) or _linked(path)


func _save_names(directory: String) -> Dictionary:
	var files := {}
	for filename in DirAccess.get_files_at(directory):
		files[filename] = true
	var names := {}
	var bases := {Slots.SHARED_BASE: ""}
	for id in session.ROUTES:
		var base: String = session.default_save_path(id).get_file()
		bases[base] = id
		var ending: String = session.ending_checkpoint(base)
		if files.has(ending):
			names[ending] = id
		var legacy: String = session.ROUTES[id].get("legacy_save", "").get_file()
		if files.has(legacy):
			names[legacy] = id
	for base in bases:
		for slot in Slots.SLOT_COUNT:
			var name := Slots.path_for(base, slot)
			if files.has(name):
				names[name] = bases[base]
	return names


func _valid_save(reader: Node, path: String, route: String) -> bool:
	if route.is_empty():
		return reader.load_saved_game(path)
	var def: Dictionary = session.ROUTES[route]
	if path.get_file() == def.get("legacy_save", "").get_file():
		var port = Language.read(session.port_directory(route) + "port.json")
		return port is Dictionary and session.PortState.new(port).load_from(path)
	reader.select_route(route)
	return reader.load_from(path, path.get_file() == session.ending_checkpoint(def.save).get_file())


func _read_saves(directory: String) -> bool:
	var names := _save_names(directory)
	if names.is_empty():
		return _fail("missing_saves")
	# Run the same restore checks as the game, without changing its current route.
	var reader: Node = session.get_script().new()
	for name in names:
		var path := directory.path_join(name)
		if _linked(path):
			reader.free()
			return _fail("invalid_file", name)
		var bytes := FileAccess.get_file_as_bytes(path)
		if bytes.is_empty() or not _valid_save(reader, path, names[name]) or FileAccess.get_file_as_bytes(path) != bytes:
			reader.free()
			return _fail("invalid_file", name)
		writes[name] = bytes
		saves += 1
	reader.free()
	return true


# Accept only the scalar fields written by settings_config. Never decode
# objects, resource expressions or local paths from an external backup.
func _settings(bytes: PackedByteArray) -> String:
	var config := ConfigFile.new()
	var known: ConfigFile = session.settings_config()
	var section := ""
	for raw in bytes.get_string_from_utf8().split("\n", false):
		var line := raw.strip_edges()
		if line.is_empty():
			continue
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2)
			if not known.has_section(section) or config.has_section(section):
				return ""
			continue
		var pair := line.split("=", true, 1)
		var key := pair[0].strip_edges()
		if pair.size() != 2 or not known.has_section_key(section, key) or config.has_section_key(section, key):
			return ""
		var value = JSON.parse_string(pair[1])
		match typeof(known.get_value(section, key)):
			TYPE_BOOL:
				if not value is bool:
					return ""
			TYPE_INT:
				var limit: int = session.POINTER_LIMIT if key == "pointer" else session.SCROLL_LIMIT
				if not value is float or value != floor(value) or value < 0 or value > limit:
					return ""
				value = int(value)
			TYPE_FLOAT:
				if not value is float or not is_finite(value) or value < 0 or value > 1:
					return ""
			TYPE_STRING:
				if not value is String or (value not in [Language.JAPANESE, Language.IMPORTED]
						and (not value.is_valid_filename() or value.get_extension().to_lower() != "json")):
					return ""
			_:
				return ""
		config.set_value(section, key, value)
	for group in known.get_sections():
		for key in known.get_section_keys(group):
			if not config.has_section_key(group, key):
				return ""
	return config.encode_to_text()


static func _blank(records: Variant) -> bool:
	if not records is Dictionary or records.is_empty():
		return false
	for item in records.values():
		if not item is Dictionary or item.size() != 2 or not item.get("ja") is String or item.get("text") != "":
			return false
	return true


func prepare_export(blank: bool, include_saves: bool, settings: ConfigFile = null) -> bool:
	if include_saves and not _read_saves(root):
		return false
	if settings:
		var data := _settings(settings.encode_to_text().to_utf8_buffer())
		if data.is_empty():
			return _fail("invalid_file", session.SETTINGS_FILE)
		writes[session.SETTINGS_FILE] = data.to_utf8_buffer()
	if blank:
		if Language.bindings.is_empty() or not _blank(session.language.template):
			return _fail("invalid_file", Cache.TEMPLATE)
		writes[Cache.TEMPLATE] = session.language.template_document().to_utf8_buffer()
	return not writes.is_empty()


func prepare_restore(directory: String, include_saves: bool, settings: bool) -> bool:
	directory = ProjectSettings.globalize_path(directory).simplify_path()
	if directory == root or not DirAccess.dir_exists_absolute(directory):
		return _fail("pick_backup")
	if include_saves and not _read_saves(directory):
		return false
	if settings:
		var path := directory.path_join(session.SETTINGS_FILE)
		if not FileAccess.file_exists(path) or _linked(path):
			return _fail("invalid_file", session.SETTINGS_FILE)
		var data := _settings(FileAccess.get_file_as_bytes(path))
		if data.is_empty():
			return _fail("invalid_file", session.SETTINGS_FILE)
		writes[session.SETTINGS_FILE] = data.to_utf8_buffer()
		restart = true
	for name in writes:
		var path := root.path_join(name)
		if _exists(path) and not _remember(name):
			return false
	return not writes.is_empty()


func _remember(name: String) -> bool:
	var path := root.path_join(name)
	if _linked(path) or not FileAccess.file_exists(path):
		return _fail("invalid_file", name)
	var digest := FileAccess.get_sha256(path)
	if digest.is_empty():
		return _fail("invalid_file", name)
	originals[name] = digest
	return true


# Recognize only complete managed caches. A translated reference, a link or
# an extra file disqualifies the entire directory, including its active pointer.
static func _cache_stamp(path: String) -> String:
	if _linked(path):
		return ""
	var folder := DirAccess.open(path)
	if not folder:
		return ""
	folder.include_hidden = true
	if not folder.get_directories().is_empty():
		return ""
	var names := folder.get_files()
	var expected := [Cache.RECEIPT, Cache.PACK, Cache.TEMPLATE]
	if names.size() != expected.size():
		return ""
	for name in expected:
		if name not in names or _linked(path.path_join(name)):
			return ""
	var info := Cache.new()._verify(path, true)
	if info.is_empty():
		return ""
	var template := path.path_join(Cache.TEMPLATE)
	var records = JSON.parse_string(FileAccess.get_file_as_string(template))
	if not _blank(records) or records.size() != info.records:
		return ""
	return info.sha256 + FileAccess.get_sha256(path.path_join(Cache.RECEIPT)) + FileAccess.get_sha256(template)


func _collect_caches() -> bool:
	var relative := Cache.ROOT.trim_prefix("user://")
	var steam := root.path_join(relative)
	if not DirAccess.dir_exists_absolute(steam):
		return true
	if _linked(steam.trim_suffix("/")):
		return _fail("invalid_file", relative)
	var pointer := Cache.ACTIVE.trim_prefix("user://")
	var active := root.path_join(pointer)
	var id := ""
	if FileAccess.file_exists(active):
		if _linked(active):
			return _fail("invalid_file", pointer)
		id = FileAccess.get_file_as_string(active).strip_edges()
	for name in DirAccess.get_directories_at(steam):
		if not Cache.valid_id(name):
			continue
		var stamp := _cache_stamp(steam.path_join(name))
		if stamp.is_empty():
			skipped += 1
			continue
		originals[relative.path_join(name)] = stamp
		caches += 1
		if id == name:
			if not _remember(pointer):
				return false
			restart = true
	return true


func prepare_clear(materials: bool, blank: bool, include_saves: bool, settings: bool) -> bool:
	if materials and not _collect_caches():
		return false
	if blank:
		var name := LOCAL_TEMPLATE
		var path := root.path_join(name)
		if FileAccess.file_exists(path):
			if (_linked(path.get_base_dir()) or _linked(path) or Language.bindings.is_empty()
					or not _blank(session.language.template)
					or FileAccess.get_file_as_bytes(path) != session.language.template_document().to_utf8_buffer()):
				skipped += 1
			elif not _remember(name):
				return false
	if include_saves:
		for name in _save_names(root):
			if not _remember(name):
				return false
			saves += 1
	if settings and FileAccess.file_exists(root.path_join(session.SETTINGS_FILE)):
		if not _remember(session.SETTINGS_FILE):
			return false
		restart = true
	return true


static func _folder(parent: String, kind: String) -> String:
	var stamp := Time.get_datetime_string_from_system().replace(":", "-")
	var base := parent.path_join("Daikoukai2-" + kind + "-" + stamp)
	var path := base
	var index := 1
	while FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path):
		index += 1
		path = base + "-" + str(index)
	return path if DirAccess.make_dir_absolute(path) == OK else ""


func _write(path: String, data: PackedByteArray) -> bool:
	if _exists(path):
		return _fail("write_error", path.get_file())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.store_buffer(data)
		file.close()
		if FileAccess.get_file_as_bytes(path) == data:
			return true
	return _fail("write_error", path.get_file())


func export_to(parent: String) -> bool:
	if writes.is_empty() or not error.is_empty():
		return false
	destination = _folder(parent, "export")
	if destination.is_empty():
		return _fail("write_error", parent)
	for name in writes:
		if not _write(destination.path_join(name), writes[name]):
			return false
	return true


static func _rename(source: String, target: String) -> bool:
	if _linked(source) or _exists(target) or DirAccess.rename_absolute(source, target) != OK:
		return false
	return not _exists(source) and _exists(target)


func _move(source: String, target: String) -> bool:
	if not _rename(source, target):
		return _fail("write_error", source.get_file())
	_moved.append([source, target])
	return true


func _rollback() -> bool:
	var ok := true
	while not _moved.is_empty():
		var pair: Array = _moved.pop_back()
		if not _rename(pair[1], pair[0]):
			ok = false
	if not ok:
		return _fail("recovery", root if destination.is_empty() else destination)
	for name in _pending:
		var pending: String = _pending[name]
		if FileAccess.file_exists(pending) and not _linked(pending) and FileAccess.get_file_as_bytes(pending) == writes[name]:
			OS.move_to_trash(pending)
	return false


func _set_aside() -> bool:
	for name in originals:
		var source := root.path_join(name)
		var target := destination.path_join(name)
		if _linked(source.get_base_dir()) or _linked(source):
			return _fail("changed", name)
		var digest := _cache_stamp(source) if DirAccess.dir_exists_absolute(source) else FileAccess.get_sha256(source)
		if digest != originals[name]:
			return _fail("changed", name)
		if DirAccess.make_dir_recursive_absolute(target.get_base_dir()) != OK:
			return _fail("write_error", name)
		if not _move(source, target):
			return false
	return true


func restore() -> bool:
	if writes.is_empty() or not error.is_empty():
		return false
	# Stage and read back the entire selection on the profile volume before
	# moving any originals. Keep overwritten files as an importable backup.
	if not originals.is_empty():
		destination = _folder(root, "backup")
		if destination.is_empty():
			return _fail("write_error", root)
	for name in writes:
		var path := root.path_join(name + ".incoming-" + str(Time.get_ticks_usec()))
		if not _write(path, writes[name]):
			return _rollback()
		_pending[name] = path
	if not _set_aside():
		return _rollback()
	for name in _pending:
		var path := root.path_join(name)
		if not _move(_pending[name], path):
			return _rollback()
		if FileAccess.get_file_as_bytes(path) != writes[name]:
			_fail("write_error", name)
			return _rollback()
	return true


func clear() -> bool:
	if originals.is_empty() or not error.is_empty():
		return false
	destination = _folder(root, "cleared")
	if destination.is_empty():
		return _fail("write_error", root)
	if not _set_aside():
		return _rollback()
	if OS.move_to_trash(destination) != OK or DirAccess.dir_exists_absolute(destination):
		_fail("trash_error")
		return _rollback()
	destination = ""
	return true
