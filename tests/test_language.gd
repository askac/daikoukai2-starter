extends "res://tests/test_sea_orders.gd"

const Language := preload("res://src/game_language.gd")
const START := "UI/main/Start/Actions/ChooseCaptain:text"
const CARD := "UI/main/Artwork:cards/catalina"
const BACK := "UI/settings_panel/Panel/Margin/Rows/AudioBack:text"
const GIVEN := "DATA1/3/0/0"
const CITY := "DATA1/12/0/4"
const SAMPLE := "Harbor.json"
const FIGUREHEAD := "UI/ship_labels:@figureheads/1"
var lang


func write_file(name: String, content: String) -> void:
	var file := FileAccess.open(lang.directory.path_join(name), FileAccess.WRITE)
	check(file != null, "Cannot write the local language fixture")
	file.store_string(content)
	file.close()


func switch(settings: Control, id: String) -> void:
	var picker: OptionButton = settings.get_node("%Language")
	for i in picker.item_count:
		if picker.get_item_metadata(i) == id:
			picker.select(i)
			picker.item_selected.emit(i)
			settings.get_node("%AudioBack").pressed.emit()
			check(lang.current == id, "Failed to apply " + id + " at " + lang.error)
			if lang.current == id:
				await scene_changed
			return
	check(false, "Missing option " + id)


func select_new_file(contents: String) -> void:
	var settings := current_scene.get_node("%VolumePanel")
	var picker: OptionButton = settings.get_node("%Language")
	picker.grab_focus()
	await process_frame
	write_file(SAMPLE, contents)
	press("ui_accept")
	await process_frame
	var popup := picker.get_popup()
	check(popup.visible and popup.get_focused_item() == picker.selected, "Refreshing files lost keyboard focus")
	check(picker.allow_reselect, "Cannot reload the current translation")
	var last := picker.item_count - 1
	check(picker.get_item_metadata(last) == SAMPLE, "Opening the list did not discover the new file")
	for i in last - picker.selected:
		press("ui_down")
	press("ui_accept")
	await process_frame
	check(not popup.visible and picker.get_selected_metadata() == SAMPLE, "Keyboard selection failed")
	if failures:
		return
	press("ui_cancel")
	check(lang.current == SAMPLE, "Returning did not apply the language")
	if lang.current == SAMPLE:
		await scene_changed


func invalid_files() -> void:
	var original: String = lang.template[GIVEN].ja
	var choice: String = lang.choices.keys().front()
	var key := "UI/cartography_panel:@summary"
	for bad in [
		"[", "[]", '{"bad":{"ja":"","text":""}}', '{"bad":{},"bad":{}}',
		JSON.stringify({GIVEN: {"ja": "stale", "text": "Other"}}),
		JSON.stringify({GIVEN: {"ja": original, "text": "%s"}}),
		JSON.stringify({CARD: {"ja": "Edited", "text": "Captain"}}),
		JSON.stringify({CARD: {"ja": "", "text": "%s"}}),
		JSON.stringify({choice: {"ja": lang.template[choice].ja, "text": "Lost option"}}),
		JSON.stringify({key: {"ja": lang.template[key].ja, "text": "Missing formats"}}),
		'{"%s":{"ja":"","text":"","text":""}}' % GIVEN,
	]:
		write_file("broken.json", bad)
		check(not session.change_language("broken.json") and lang.current == SAMPLE, "Accepted broken language data")
	check(not session.change_language("../" + SAMPLE), "Language traversal accepted")
	check(Language.read(Language.ROOT + "scenarios/joao/opening.json").given_name == "Marin",
			"A rejected translation changed the previous text")


func check_startup_translation(expected: String) -> void:
	# Add the session and the first UI together, as Godot does on normal startup.
	# A later change_scene_to_file would miss the race with the autoload's _ready.
	check(session.change_language(Language.JAPANESE), "Cannot reset the live session")
	var startup := Node.new()
	var fresh = session.get_script().new()
	fresh.save_directory = session.save_directory
	fresh.language.directory = lang.directory
	startup.add_child(fresh)
	var panel := preload("res://src/settings_panel.tscn").instantiate()
	startup.add_child(panel)
	root.add_child(startup)
	check(fresh.language.current == SAMPLE, "Startup did not restore the saved selection")
	check(panel.get_node("%AudioBack").text == expected, "First screen missed the saved language")
	startup.free()


func _run() -> void:
	session = root.get_node("GameSession")
	lang = session.language
	var temp := DirAccess.create_temp("language")
	session.save_directory = temp.get_current_dir()
	lang.directory = session.save_directory.path_join("translations")
	session.load_settings()
	if Language.bindings.is_empty() or lang.choices.is_empty():
		push_error("Prepare an indexed Japanese Steam import for the language test.")
		quit(1)
		return
	check(session.change_language(Language.JAPANESE), "Japanese is missing")
	var extra := "UI/game_menu:@clues/catalina_0_0_home"
	check(lang.extra_text.has(extra) and not lang.template.has(extra)
			and lang.ui.game_menu["@clues/catalina_0_0_home"] == lang.extra_text[extra].ja,
			"Supplemental Japanese guide was missing or merged into the draft template")
	check(lang.prepare_folder() and lang.files().is_empty(), "The blank template must not become a language")
	var template := FileAccess.get_file_as_string(lang.directory.path_join(Language.Cache.TEMPLATE))
	check(JSON.parse_string(template) == lang.template, "Local template does not include all interface and game fields")
	check(not RegEx.create_from_string(r"[\x00-\x09\x0b-\x1f]").search(template),
			"Literal control characters make the translation template invalid JSON")
	write_file("zh-TW.json", JSON.stringify({GIVEN: {"ja": lang.template[GIVEN].ja, "text": "Francis"}}))
	check(lang.files() == PackedStringArray([Language.CHINESE]), "Only the installed language should be listed")
	check(session.change_language(Language.CHINESE) and Language.phrases[START] == lang.template[START].ja, "Missing Japanese fallback")
	check(lang.ui.game_menu["@clues/catalina_0_0_home"] == lang.extra_text[extra]["zh-TW"]
			and not Language.phrases.has(extra), "Supplemental language did not follow the local selection")
	check(lang.template[CARD] == {"ja": "", "text": ""} and Language.phrases[CARD] == "",
			"A translation without cards should keep the original artwork")
	check(Language.read(Language.ROOT + "scenarios/joao/opening.json").given_name == "Francis",
			"The Chinese selection did not use the local translation")
	check(session.change_language(Language.JAPANESE), "Cannot return to Japanese")
	var edits := {}
	for key in [START, BACK, GIVEN, CITY, FIGUREHEAD, "UI/port/Bar/Row/MenuButton:text", "UI/fleet_book:@roles/1"]:
		edits[key] = lang.template[key].duplicate()
	edits["DATA1/3/0/13"] = {"ja": "", "text": ""}
	edits[CARD] = {"ja": "", "text": "Mira Tide\n24, Female\n" + "The beacon went dark. ".repeat(8)}
	edits[START].text = "Embark"
	edits[BACK].text = "Return to chart"
	edits[GIVEN].text = "Marin"
	edits[CITY].text = "Test Harbor"
	edits[FIGUREHEAD].text = "Sea monster"
	edits["UI/port/Bar/Row/MenuButton:text"].text = "Port"
	edits["UI/fleet_book:@roles/1"].text = "Captain"
	session.intro_seen = true
	change_scene_to_file("res://src/main.tscn")
	await scene_changed
	check(current_scene.get_node("%ChooseCaptain").text == lang.template[START].ja, "Japanese interface missing")
	current_scene.get_node("%Audio").pressed.emit()
	await select_new_file("\ufeff" + JSON.stringify(edits))
	if failures:
		quit(1)
		return
	check(current_scene.get_node("%ChooseCaptain").text == "Embark", "Custom interface missing")
	var art = current_scene.get_node("%Artwork")
	art.preview("catalina")
	check(art.cards.catalina == edits[CARD].text and art.paragraphs.size() == 3 and art.paragraphs[2].get_line_count() > 1,
			"Captain preview did not wrap the translated biography")
	check(art.caption_height <= art.images["cast-%d" % art.page].get_height(), "Biography exceeds the portrait area")
	art.preview("otto")
	check(art.paragraphs.is_empty(), "An untranslated captain should keep the original card")
	art.present(art.MENU)
	check(Language.SHIP_LABELS.get_meta("figureheads")[1] == "Sea monster", "Custom ship labels missing")
	check(current_scene.default_names.joao.given == "Marin" and current_scene.default_names.joao.surname == lang.template["DATA1/3/0/13"].ja,
			"Missing custom name or Japanese fallback")
	invalid_files()
	choose_captain("joao", false)
	current_scene.get_node("%GivenName").text = "Nemo"
	current_scene.get_node("%ConfirmName").pressed.emit()
	await scene_changed
	port = current_scene
	check(port.city_name == "Test Harbor" and port.get_node("Bar/Row/MenuButton").text == "Port", "Port language did not apply")
	check(port.opening.given_name == "Nemo", "Language replaced a custom name")
	walk_to("shipyard")
	var before: Dictionary = session.story.duplicate(true)
	var cell: Vector2i = port.state.cell
	press("ui_cancel")
	port.get_node("%System").pressed.emit()
	port.get_node("%GameMenu/%Settings").pressed.emit()
	await switch(port.get_node("%GameMenu/SettingsPanel"), Language.JAPANESE)
	port = current_scene
	check(port.city_name == lang.template[CITY].ja and port.opening.given_name == "Nemo", "Incorrect name after switching")
	check(Language.SHIP_LABELS.get_meta("figureheads")[1] == lang.template[FIGUREHEAD].ja,
			"Custom ship label remained in Japanese")
	check(port.state.cell == cell and session.story == before, "Changing language moved the player or altered progress")
	await setup()
	before = session.story.duplicate(true)
	sea.get_node("%System").pressed.emit()
	sea.get_node("%GameMenu/%Settings").pressed.emit()
	await switch(sea.get_node("%GameMenu/SettingsPanel"), SAMPLE)
	sea = current_scene
	sea.set_physics_process(false)
	check(sea.ocean.world.ports[0].name == "Test Harbor" and before == session.story, "Language switch advanced the voyage")
	check(session.change_language(Language.CHINESE), "Traditional Chinese unavailable")
	session.load_settings()
	check(lang.current == SAMPLE, "The chosen language was not saved")
	check(lang.prepare_folder() and FileAccess.get_file_as_string(lang.directory.path_join(Language.Cache.TEMPLATE)) == template,
			"The personal template was replaced")
	check_startup_translation(edits[BACK].text)
	print("Language, name, menu, street and voyage checks: ", failures, " failures")
	quit(int(failures > 0))
