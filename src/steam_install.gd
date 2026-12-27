extends RefCounted

# The Japanese Steam release's appmanifest_628170.acf names the common folder.
const APP_ID := "628170"
const DIRECTORY := "Daikoukai2"
const GAME := "Daikoukai2.exe"
const PREFERENCES := "import.cfg"


static func available(folder: String) -> bool:
	return not folder.is_empty() and FileAccess.file_exists(folder.path_join(GAME))


static func roots() -> PackedStringArray:
	var paths := PackedStringArray()
	if OS.get_name() == "Windows":
		_add(paths, OS.get_environment("DAIKOUKAI2_STEAM_ROOT"))
		for key in ["ProgramFiles(x86)", "ProgramFiles"]:
			var base := OS.get_environment(key)
			if not base.is_empty():
				_add(paths, base.path_join("Steam"))
	else:
		var home := OS.get_environment("HOME")
		if not home.is_empty():
			if OS.get_name() == "macOS":
				_add(paths, home.path_join("Library/Application Support/Steam"))
			else:
				_add(paths, home.path_join(".local/share/Steam"))
				_add(paths, home.path_join(".steam/steam"))
				_add(paths, home.path_join(".var/app/com.valvesoftware.Steam/data/Steam"))
	return paths


# Only follow local, absolute library paths. Do not search drives or network shares.
static func _local(path: String) -> String:
	path = path.replace("\\", "/")
	if not path.is_absolute_path() or path.begins_with("//") or path.contains("://"):
		return ""
	return path.simplify_path()


static func _add(paths: PackedStringArray, path: String) -> void:
	var local := _local(path)
	if not local.is_empty() and local not in paths:
		paths.append(local)


# Only the quoted leaf fields of Steam's local KeyValues files are needed.
static func _fields(path: String) -> Array[PackedStringArray]:
	var result: Array[PackedStringArray] = []
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		return result
	while file.get_position() < file.get_length():
		var line := file.get_line().strip_edges()
		if not line.begins_with('"'):
			continue
		var pair := line.split('"', true, 4)
		if pair.size() == 5 and pair[2].strip_edges().is_empty():
			result.append(PackedStringArray([pair[1].to_lower(), pair[3]]))
	return result


static func find(clients: PackedStringArray, previous := "") -> String:
	previous = _local(previous)
	if available(previous):
		return previous
	var libraries := PackedStringArray()
	for client in clients:
		var root := _local(client)
		if root.is_empty():
			continue
		_add(libraries, root)
		for pair in _fields(root.path_join("steamapps/libraryfolders.vdf")):
			# Older clients used numbered paths instead of a nested "path" field.
			if pair[0] == "path" or pair[0].is_valid_int():
				_add(libraries, pair[1].replace("\\\\", "\\"))
	var fallback := ""
	for library in libraries:
		var apps := library.path_join("steamapps")
		var common := apps.path_join("common")
		var manifest := {}
		for pair in _fields(apps.path_join("appmanifest_%s.acf" % APP_ID)):
			manifest[pair[0]] = pair[1]
		var name: String = manifest.get("installdir", "")
		if manifest.get("appid") == APP_ID and name.is_valid_filename() and not name.begins_with(".") \
				and available(common.path_join(name)):
			return common.path_join(name)
		if fallback.is_empty() and available(common.path_join(DIRECTORY)):
			fallback = common.path_join(DIRECTORY)
	return fallback
