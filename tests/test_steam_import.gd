extends "res://tests/test_opening.gd"

# Run in an isolated profile. Pass a Steam folder on the first launch, then
# run again without arguments to verify startup without the source installation.
const Cache := preload("res://src/steam_cache.gd")


func _run() -> void:
	session = root.get_node("GameSession")
	var args := OS.get_cmdline_user_args()
	change_scene_to_file(Cache.MENU)
	await scene_changed
	if args.size() == 1:
		if FileAccess.file_exists(Cache.ACTIVE) or FileAccess.file_exists(Cache.CATALOG):
			push_error("Use an empty test profile and a project without development assets.")
			quit(1)
			return
		if current_scene.scene_file_path != Cache.SCENE:
			await scene_changed
		var setup := current_scene
		check(setup.scene_file_path == Cache.SCENE, "First launch did not offer import")
		check(session.language.current == session.language.JAPANESE, "First launch was not Japanese")
		if failures:
			quit(1)
			return
		setup.get_node("%GameFolder").dir_selected.emit(OS.get_temp_dir().path_join("missing-game-folder"))
		check(setup.process.is_empty() and not FileAccess.file_exists(Cache.ACTIVE), "Accepted an invalid folder")
		check(setup.translation.is_empty(), "A personal translation was selected by default")
		var kit = setup.get_node("ToolKit")
		if FileAccess.file_exists(kit.MANIFEST) and not FileAccess.file_exists(OS.get_environment("DAIKOUKAI2_PYTHON")):
			push_error("Prepare the Base import tools before running this test.")
			quit(1)
			return
		setup.get_node("%GameFolder").dir_selected.emit(args[0])
		check(setup.folder == args[0] and setup.process.is_empty(), "The folder picker should not start a download")
		setup.get_node("%Choose").pressed.emit()
		while current_scene == setup and (not setup.process.is_empty() or kit.busy):
			if kit.visible:
				check(kit.get_cancel_button().has_focus(), "Keep tools should have focus")
				kit.get_cancel_button().pressed.emit()
			await process_frame
		if current_scene == setup:
			push_error("Import did not complete: " + setup.get_node("%Status").text)
			quit(1)
			return
		if not current_scene:
			await scene_changed
	elif not args.is_empty():
		quit(1)
		return
	if session.steam_cache.directory.is_empty() or current_scene.scene_file_path != Cache.MENU:
		push_error("No active Japanese cache")
		quit(1)
		return
	var path: String = session.steam_cache.directory.path_join(Cache.TEMPLATE)
	var reference: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(session.steam_cache.receipt.translated == 0, "Expected the original language")
	check(reference.size() == session.steam_cache.receipt.records, "Incomplete local text template")
	check(session.language.current == session.language.JAPANESE, "Expected Japanese after an import without a translation")
	var key := "UI/main/Start/Actions/ChooseCaptain:text"
	check(current_scene.get_node("%ChooseCaptain").text == session.language.template[key].ja, "Missing Japanese interface")
	var local := FileAccess.get_file_as_string(session.language.directory.path_join(Cache.TEMPLATE))
	check(JSON.parse_string(local) == session.language.template, "Untranslated game and UI template was not created")
	check(session.language.template.values().all(func(entry): return entry.text.is_empty()), "Template contains translations")
	if not OS.get_environment("DAIKOUKAI2_SOUNDFONT").is_empty():
		check(session.steam_cache.receipt.modern and session.modern_music, "The enhanced launch skipped arrangements")
		for track in [0, session.MENU_TRACK]:
			check(not session.music_path(session.MODERN_AUDIO + "track-%d" % track).is_empty(), "Missing title music")
	check(current_scene.get_node("%Artwork").playing, "Prologue did not start")
	if session.steam_cache.receipt.audio:
		check(session.music_track == 0, "Missing title music")
	press("ui_accept")
	current_scene.get_node("%Materials").pressed.emit()
	check(current_scene.resources.size() == 50, "Unexpected material count")
	for row in current_scene.resources:
		check(row.name.get_extension() not in ["EXE", "COM", "SYS"], "Unexpected program in material list")
	for route in session.ROUTES:
		var definition: Dictionary = session.ROUTES[route]
		var name_id := "DATA1/3/%d/0" % definition.protagonist_id
		var original: String = reference[name_id].ja
		check(session.select_route(route), "Cannot select " + route)
		change_scene_to_file("res://src/port.tscn")
		await scene_changed
		port = current_scene
		check(port.opening != null and port.opening.given_name == original, "Wrong captain in " + route)
		if port.opening == null:
			continue
		check(port.opening.messages["0"][0] == reference[definition.bank + "/0/0"].ja, "Wrong story in " + route)
		check(port.opening.dock_labels[0] == reference["MENU.DAT/9/0"].ja, "Wrong menu in " + route)
		var label: Label = port.get_node("Bar/Captain/Name")
		var width := label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x
		check(width <= label.size.x, "Clipped captain name in " + route)
		check(session.load_port_world(), "Missing chart in " + route)
		check(not port.opening.facilities.is_empty(), "Missing facilities in " + route)
	print("Japanese cache, title, six starting ports and text sources: %d failures" % failures)
	quit(1 if failures else 0)
