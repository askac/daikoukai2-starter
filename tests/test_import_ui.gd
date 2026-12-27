extends SceneTree

const Install := preload("res://src/steam_install.gd")
const ImportScene := preload("res://src/steam_import.tscn")
const Screen := preload("res://src/steam_import.gd")
const Language := preload("res://src/game_language.gd")
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, reason: String) -> void:
	if not ok:
		printerr(reason)
		failures += 1


func write(path: String, text := "") -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func locations(folder: String) -> String:
	var client := folder.path_join("Steam")
	var library := folder.path_join("Second Library")
	var previous := folder.path_join("Manual")
	var clients := PackedStringArray([client])
	var config := client.path_join("steamapps/libraryfolders.vdf")
	var manifest := library.path_join("steamapps/appmanifest_%s.acf" % Install.APP_ID)
	var game := library.path_join("steamapps/common/Another Name")
	var fallback := client.path_join("steamapps/common").path_join(Install.DIRECTORY)
	var escaped := library.replace("/", "\\\\") if OS.get_name() == "Windows" else library
	write(config, '"libraryfolders"\n{\n"1"\n{\n"path"\t\t"%s"\n}\n}\n' % escaped)
	write(game.path_join(Install.GAME))
	write(manifest, '"appid" "wrong"\n"installdir" "%s"' % game.get_file())
	check(Install.find(clients).is_empty(), "Used a different application manifest")
	write(fallback.path_join(Install.GAME))
	check(Install.find(clients) == fallback, "Missing default Steam directory")
	write(manifest, '"appid" "%s"\n"installdir" "%s"\n' % [Install.APP_ID, game.get_file()])
	check(Install.find(clients) == game, "Missed secondary Steam library or custom folder")
	write(config, '"1"\t\t"%s"\n' % escaped)
	check(Install.find(clients, previous) == game, "Missed legacy library or kept a missing selection")
	write(previous.path_join(Install.GAME))
	check(Install.find(clients, previous) == previous, "Ignored previous manual location")
	for path in ["relative", "user://", "//share/Steam", "\\\\server\\Steam", "https://example.invalid/"]:
		check(Install._local(path).is_empty(), "Used a non-local library")
	return game


func _run() -> void:
	var temp := DirAccess.create_temp("starter-location")
	var folder := temp.get_current_dir()
	var game := locations(folder)
	var session := root.get_node("GameSession")
	session.save_directory = folder
	var initial: String = session.language.current
	var preferences := folder.path_join(Install.PREFERENCES)
	check(Screen.default_locale(Language.CHINESE, "en") == "zh-TW", "Ignored saved game translation")
	check(Screen.default_locale(Language.JAPANESE, "ja") == "ja", "Ignored Japanese locale")
	check(Screen.default_locale("", "zh") == "zh-TW" and Screen.default_locale("", "en") == "en",
			"Unexpected import language")
	var setup := ImportScene.instantiate()
	root.add_child(setup)
	check(not FileAccess.file_exists(preferences) and setup.process.is_empty(), "Startup changed import preferences")
	setup.get_node("%GameFolder").dir_selected.emit(folder)
	check(setup.notice == "wrong_folder" and setup.process.is_empty(), "Accepted an empty directory")
	setup.get_node("%GameFolder").dir_selected.emit(game)
	check(setup.folder == game and setup.selected_by_user and setup.process.is_empty(), "Unexpected picker action")
	setup.select_text(folder.path_join("sample.json"))
	for i in Screen.LOCALES.size():
		setup.get_node("%Languages").get_child(i).pressed.emit()
		var locale: String = Screen.LOCALES[i]
		check(setup.locale == locale and session.language.current == initial, "Changed the game language")
		check(setup.get_node("%Languages").get_children().filter(func(box): return box.button_pressed).size() == 1,
				"Ambiguous import language selection")
		check(setup.get_node("%Heading").text == session.language.extra_text["UI/import_prompt:@heading"][locale],
				"Missing localized import title")
		check(setup.get_node("ToolKit").title == session.language.extra_text["UI/tool_kit:@heading"][locale],
				"Missing localized tool title")
		setup._message("failed", ["A".repeat(250)])
		await process_frame
		await process_frame
		check(setup.get_global_rect().encloses(setup.get_node("Center/Panel").get_global_rect()), "Import panel overflow")
		setup._message("")
	check(not setup.translation.is_empty(), "Lost the draft selection when changing languages")
	var settings := ConfigFile.new()
	check(settings.load(preferences) == OK and not settings.has_section_key("import", "folder"),
			"Remembered an unverified folder")
	setup._remember("folder", game)
	setup.queue_free()
	await process_frame
	var config: ConfigFile = session.settings_config()
	config.set_value("display", "language", Language.CHINESE)
	check(config.save(folder.path_join(session.SETTINGS_FILE)) == OK, "Cannot create saved language fixture")
	var again := ImportScene.instantiate()
	root.add_child(again)
	check(again.folder == game and again.locale == Screen.LOCALES.back() and again.translation.is_empty(),
			"Failed to restore preferences or persisted a personal draft path")
	check(again.get_node("%Selected").text == again.get_meta("reused"), "Ignored retained settings after clearing assets")
	again.queue_free()
	print("Steam libraries, manual selection and import prompts: %d failures" % failures)
	quit(1 if failures else 0)
