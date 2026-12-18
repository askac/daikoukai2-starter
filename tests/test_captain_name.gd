extends "res://tests/test_opening.gd"

const Slots := preload("res://src/save_slots.gd")
const Records := preload("res://src/scenario_records.gd")
const GIVEN := "\u660e\u73e0"
const FAMILY := "\u9673"


func key(code: Key, character := 0) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.unicode = character
	event.pressed = true
	root.push_input(event, true)
	event.pressed = false
	root.push_input(event, true)


func type_text(content: String) -> void:
	for character in content:
		var code := character.unicode_at(0)
		key(KEY_NONE if code > 127 else code, code)


func controller(button: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	root.push_input(event, true)
	event.pressed = false
	root.push_input(event, true)


func check_name(given: String, surname: String) -> void:
	var id: int = session.ROUTES[session.route].protagonist_id
	check(port.get_node("Bar/Captain/Name").text == given + " " + surname, "Unexpected name on the street")
	check(port.opening.given_name == given and port.opening.surname == surname, "Unexpected name in dialogue")
	check(Records.display_name([3, id, 0], session.story) == given, "Scenario given name mismatch")
	check(Records.display_name([3, id, 13], session.story) == surname, "Scenario surname mismatch")


func resume_names() -> void:
	var menu := current_scene
	var defaults: Dictionary = menu.default_names
	menu.get_node("%LoadGame").pressed.emit()
	var slots = menu.get_node("%SaveSlots")
	check(slots.buttons[0].text.contains(GIVEN + " " + FAMILY), "Title did not show the saved captain")
	check(slots.buttons[1].text.contains(defaults.joao.given + " de la Cruz"), "Wrong default given name after restart")
	check(slots.buttons[2].text.contains(GIVEN.repeat(6) + " " + defaults.otto.surname), "Truncated name in save")
	if failures:
		quit(1)
		return
	slots.buttons[2].pressed.emit()
	await scene_changed
	port = current_scene
	check_name(GIVEN.repeat(6), defaults.otto.surname)
	slots = port.get_node("%SaveSlots")
	slots.present(false)
	slots.buttons[0].pressed.emit()
	await scene_changed
	port = current_scene
	check_name(GIVEN, FAMILY)
	print("Restored captain names from three slots: ", failures, " failures")
	if failures:
		quit(1)
	else:
		session.quit_game()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var resume := args.size() == 2 and args[0] == "--resume"
	if not resume and (args.size() != 1 or DirAccess.dir_exists_absolute(args[0]) or DirAccess.make_dir_recursive_absolute(args[0]) != OK):
		push_error("Pass a new directory for test saves or --resume and the existing directory")
		quit(2)
		return
	session = root.get_node("GameSession")
	session.save_directory = args[-1]
	session.intro_seen = true
	change_scene_to_file("res://src/main.tscn")
	await scene_changed
	if resume:
		await resume_names()
		return
	var base := args[0].path_join(Slots.SHARED_BASE)
	var menu := current_scene
	var given: LineEdit = menu.get_node("%GivenName")
	var surname: LineEdit = menu.get_node("%Surname")
	var hint: Label = menu.get_node("%NameHint")
	var before: Dictionary = session.story.duplicate(true)
	choose_captain("otto", false)
	await process_frame
	type_text("Test")
	key(KEY_ESCAPE)
	check(menu.get_node("%Routes/otto").has_focus() and not menu.get_node("%NameEntry").visible,
			"Cancel must return to the same preview")
	check(session.route == "joao" and session.story == before and not session.port, "Preview changed the active game")
	menu.get_node("%Routes/joao").pressed.emit()
	await process_frame
	var original := given.text
	var family := surname.text
	check(given.is_editing() and given.get_selected_text() == original, "Typing should replace the default")
	given.text = " \u3000"
	key(KEY_ENTER)
	check(hint.text == hint.get_meta("empty") and given.has_focus(), "Blank name was accepted")
	type_text("$n")
	key(KEY_ENTER)
	check(hint.text == hint.get_meta("reserved") and given.is_editing(), "Reserved token or lost focus on retry")
	surname.text = ""
	menu.get_node("%OriginalName").pressed.emit()
	check(given.text == original and surname.text == family, "Restore both original fields")
	type_text(GIVEN)
	key(KEY_TAB)
	await process_frame
	check(surname.get_selected_text() == family, "Tab should select the second field")
	type_text(FAMILY)
	key(KEY_ENTER)
	await scene_changed
	port = current_scene
	check_name(GIVEN, FAMILY)
	check(port.opening.page(0).contains(GIVEN), "Missing captain in the opening message")
	check(session.save_to(base), "Could not save a custom captain")
	session.end_game()
	await scene_changed
	choose_captain("joao", false)
	key(KEY_TAB)
	await process_frame
	type_text("\u3000de la Cruz ")
	current_scene.get_node("%ConfirmName").pressed.emit()
	await scene_changed
	port = current_scene
	check_name(original, "de la Cruz")
	check(not session.story.people["0"].has("name"), "An untouched field should follow the current language")
	check(session.save_to(Slots.path_for(base, 1)), "Could not save the second captain")
	var slots = port.get_node("%SaveSlots")
	slots.present(false)
	check(slots.buttons[0].text.contains(GIVEN + " " + FAMILY) and slots.buttons[1].text.contains(original + " de la Cruz"),
			"Slot previews must use each save's own overrides")
	slots.buttons[0].pressed.emit()
	check_name(GIVEN, FAMILY)
	slots.present(false)
	slots.buttons[1].pressed.emit()
	check_name(original, "de la Cruz")
	slots.present(false)
	slots.buttons[0].pressed.emit()
	port.get_node("%Browser").pressed.emit()
	await scene_changed
	choose_captain("otto", false)
	current_scene.get_node("%NameBack").pressed.emit()
	current_scene.get_node("%Routes/otto").pressed.emit()
	var second_family: String = current_scene.get_node("%Surname").text
	var longer := GIVEN.repeat(6)
	type_text(longer)
	controller(JOY_BUTTON_A)
	await scene_changed
	port = current_scene
	check_name(longer, second_family)
	var label: Label = port.get_node("Bar/Captain/Name")
	var width := label.get_theme_font("font").get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1,
			label.get_theme_font_size("font_size")).x
	check(width <= label.size.x, "A longer Unicode name must use the available room")
	check(session.save_to(Slots.path_for(base, 2)), "Could not save the longer name")
	port.get_node("%Browser").pressed.emit()
	await scene_changed
	choose_captain("catalina", false)
	controller(JOY_BUTTON_B)
	check(current_scene.get_node("%Routes/catalina").has_focus(), "Controller cancel should restore focus")
	current_scene.get_node("%Routes/joao").pressed.emit()
	if current_scene and current_scene.get_node("%NameEntry").visible:
		check(false, "Returning to a suspended captain should not open the name form")
		quit(1)
		return
	await scene_changed
	port = current_scene
	check_name(GIVEN, FAMILY)
	walk_to("manor")
	press("ui_accept")
	check(port.get_node("%Dialogue").cast_names.get(0) == GIVEN, "Stale protagonist caption")
	session.end_game()
	await scene_changed
	choose_captain("otto", false)
	await scene_changed
	port = current_scene
	check_name(longer, second_family)
	session.end_game()
	await scene_changed
	for route in session.ROUTES:
		choose_captain(route, false)
		var opening: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(session.opening_directory(route) + "opening.json"))
		check(current_scene.get_node("%GivenName").text == opening.given_name
				and current_scene.get_node("%Surname").text == opening.surname, "Missing default names for " + route)
		press("ui_accept")
		await scene_changed
		port = current_scene
		check_name(opening.given_name, opening.surname)
		check(not session.story.has("people"), "Default names should not change the save data")
		session.end_game()
		await scene_changed
	print("Captain names, direct input, saves and six route defaults: ", failures, " failures")
	if failures:
		quit(1)
	else:
		session.quit_game()
