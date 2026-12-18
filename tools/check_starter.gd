extends SceneTree

const Cache := preload("res://src/steam_cache.gd")
const Dialogue := preload("res://src/facility_dialogue.gd")


func _initialize() -> void:
	call_deferred("_check")


func _check() -> void:
	var session := root.get_node_or_null("GameSession")
	if not session or not OS.has_method("execute_with_pipe") or not is_instance_valid(session.get("language")):
		printerr("This runtime cannot load the game session or the local importer.")
		quit(1)
		return
	for path in [Cache.SCENE, Cache.MENU, "res://src/port.tscn", "res://src/sailing.tscn"]:
		var scene := load(path) as PackedScene
		if not scene or not scene.can_instantiate():
			printerr("Cannot load ", path)
			quit(1)
			return
	var example := Dialogue.ART_DIRECTORY + "0/manor.webp"
	if Image.new().load_webp_from_buffer(FileAccess.get_file_as_bytes(example)) != OK:
		printerr("Missing or unreadable room art.")
		quit(1)
		return
	print("Starter scene and image checks passed.")
	quit(0)
