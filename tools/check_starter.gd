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
	if session.language.extra_text.is_empty():
		printerr("Cannot load supplemental interface text.")
		quit(1)
		return
	for path in [Cache.SCENE, Cache.MENU, "res://src/port.tscn", "res://src/sailing.tscn",
			"res://src/settings_panel.tscn", "res://src/ui/update_panel.tscn"]:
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
	# The windowed Windows build may have no console. Confirm that this
	# script reached the end even when the engine exits successfully.
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		var report := FileAccess.open(args[0], FileAccess.WRITE)
		if not report:
			printerr("Cannot write the startup check report.")
			quit(1)
			return
		report.store_string(JSON.stringify({"starter": true}))
		report.close()
	else:
		print("Starter scene and image checks passed.")
	quit(0)
