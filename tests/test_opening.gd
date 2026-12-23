extends SceneTree

var failures := 0
var port
var session
var save_path: String


func _initialize() -> void:
	call_deferred("_run")


func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)


static func finish_duel_motion(panel) -> void:
	var pictures = panel.get_node("%Pictures")
	for frame in pictures.frames.slice(pictures.frame):
		pictures.advance(frame.ticks * pictures.tick_seconds)


static func play_duel_move(panel, choice: int) -> void:
	# Drive the displayed clock for the entry, the move and the final reaction.
	if panel.duel.turn == 0:
		finish_duel_motion(panel)
	panel.moves[choice].pressed.emit()
	finish_duel_motion(panel)


func press(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	root.push_input(event, true)
	event.pressed = false
	root.push_input(event, true)


func choose_captain(id: String, accept_defaults := true) -> void:
	var menu := current_scene
	if menu.get_node("%Artwork").playing:
		press("ui_accept")
	menu.get_node("%ChooseCaptain").pressed.emit()
	menu.get_node("%Routes").get_node(id).pressed.emit()
	if accept_defaults and menu.get_node("%NameEntry").visible:
		menu.get_node("%ConfirmName").pressed.emit()


func leave_port_service() -> bool:
	for panel in ["%RoomServices", "%DockServices", "%ShopServices", "%RecruitPanel", "%ShipyardPanel", "%PortCounter"]:
		if port.get_node(panel).is_visible_in_tree():
			press("ui_cancel")
			return true
	return false


func walk_to(place: String) -> void:
	var door: Array = port.opening.facilities[place].cell
	var target := Vector2i(int(door[0]), int(door[1]))
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(0, 0, port.state.rows[0].length(), port.state.rows.size())
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.update()
	for y in grid.region.size.y:
		for x in grid.region.size.x:
			grid.set_point_solid(Vector2i(x, y), not port.state.can_stand(Vector2i(x, y)))
	var path := grid.get_id_path(port.state.cell, target)
	check(not path.is_empty(), "No street path to " + place)
	var actions := {Vector2i.LEFT: "ui_left", Vector2i.RIGHT: "ui_right",
			Vector2i.UP: "ui_up", Vector2i.DOWN: "ui_down"}
	for cell in path.slice(1):
		var action: String = actions[cell - port.state.cell]
		Input.action_press(action)
		port._physics_process(1.0)
		Input.action_release(action)
		check(port.state.cell == cell, "Street input failed to reach the next cell")
	port._physics_process(1.0)
	check(port.get_node("%Enter").visible, "The street must expose the facility action")


func visit(place: String, expected: Array) -> void:
	var before: Dictionary = session.story.duplicate(true)
	var street_scale := root.content_scale_mode
	walk_to(place)
	press("ui_accept")
	check(port.get_node("%Dialogue").visible, "Confirm should enter the facility")
	var messages: Array = port.visit_result.get("messages", [])
	for record in expected:
		check(messages.size() == port.page_index + 1 and messages.back() == record, "Expected one page per wait")
		check(session.story == before, "Story or clock changed before the visit ended")
		var screen = port.get_node("%Dialogue")
		var speech: Label = screen.get_node("Speech")
		var caption: Variant = null
		if screen.backdrops.has(place) and screen.layout.faces.has(screen.layout.active):
			caption = {}
		check(speech.text == port.opening.page(record, null, caption), "Unexpected dialogue page")
		check(screen.on_stage and screen.facility == place, "Expected the independent facility screen")
		if screen.backdrops.has(place):
			check(root.content_scale_mode == Window.CONTENT_SCALE_MODE_CANVAS_ITEMS, "Backdrop must render at window resolution")
			if record in [22, 23, 24, 25]:
				check(speech.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT, "Lines must share a common left edge")
				var midpoint: float = speech.position.x + speech.size.x * 0.5
				check((midpoint > screen.size.x * 0.5) == (record in [22, 24]), "The text block must follow the speaker")
				check(screen.cast_names.get(0) == port.opening.given_name, "Missing protagonist caption")
				if record >= 23:
					var father := {}
					port.opening.page(23, null, father)
					check(screen.speaker_names.get(18) == father.name, "Father's caption must persist between replies")
		match record:
			22:
				check(screen.layout.active == 2 and screen.layout.faces == {2: 0}, "The son opens in the lower window")
			23:
				check(screen.layout.active == 1 and screen.layout.faces == {1: 18, 2: 0}, "The father's reply retains both portraits")
			64:
				check(screen.layout.faces == {1: 97}, "The tavern starts with Carlota")
			83:
				check(screen.layout.faces == {1: 98}, "Clearing the windows must remove the previous portrait")
		press("ui_accept")
	check(messages == expected, "Unexpected script path at " + place)
	if expected.is_empty() and not port.get_node("%ShopServices").visible:
		press("ui_accept")
	var services = port.get_node("%ShopServices")
	if services.is_visible_in_tree():
		if place == "tavern":
			check(services.get_child(0).disabled and services.get_child(1).disabled and not services.get_child(4).disabled,
					"Before commissioning only the crew commands should require a ship")
		press("ui_cancel")
	check(not port.get_node("%Dialogue").visible, "Visit should return to the street")
	check(root.content_scale_mode == street_scale, "Leaving a facility must restore the street resolution")
	check(session.story.time - before.time in range(2, 5), "A completed visit must settle its time once")


func check_street_fixture(resume: bool) -> void:
	# Reuse a persisted boolean so this test can round-trip through the existing save schema.
	var flag := "received_gift"
	var place := "manor"
	var program: Dictionary = port.opening.facilities[place].program
	var bit := {"kind": "flag", "index": session.ROUTES.joao.flag_fields.find_key(flag)}
	var branch := {"op": "jump_unless", "predicate": "equal", "left": bit,
			"right": {"kind": "immediate", "value": false}}
	program.start = 0
	program.instructions = [
		{"op": "set_event_result_zero"}, branch, {"op": "select_window", "window_id": 1},
		{"op": "show_message", "message_id": 0}, {"op": "wait_for_advance"},
		{"op": "show_message", "message_id": 1}, {"op": "wait_for_advance"},
		{"op": "assign_flag_from_nonzero", "destination": bit, "source": {"kind": "immediate", "value": 1}},
		{"op": "end"},
	]
	branch.target = program.instructions.size() - 1
	port.opening.messages = {
		"0": ["This seal clears your cargo for inspection."],
		"1": ["Keep the receipt until your cargo is collected."],
	}
	var dialogue = port.get_node("%Dialogue")
	check(not session.story[flag], "The fixture must start with its flag clear")
	if resume:
		var saved = JSON.parse_string(FileAccess.get_file_as_string(save_path))
		if not saved is Dictionary:
			check(false, "The fixture save is missing")
			return
		press("ui_cancel")
		port.get_node("%Load").pressed.emit()
		press("ui_cancel")
		# Compare in JSON's numeric representation, which parses integer fields as floats.
		var restored: Dictionary = JSON.parse_string(JSON.stringify({
			"story": session.story, "position": port.state.snapshot(),
		}))
		check(restored.story == saved.story and session.story[flag],
				"Reloading the fixture must restore its full story")
		check(restored.position == saved.position, "Reloading the fixture must restore its full position")
		check(port.get_node("%Enter").visible, "Reload should return to the facility entrance")
	else:
		walk_to(place)
		var before: Dictionary = session.story.duplicate()
		press("ui_accept")
		check(dialogue.visible and dialogue.on_stage and dialogue.facility == place,
				"The clear-flag branch must use the independent facility dialogue")
		check(port.get_node("%Speech").text == port.opening.page(0), "The clear-flag branch must open the first page")
		press("ui_accept")
		check(port.get_node("%Speech").text == port.opening.page(1), "Confirm must reach the second page")
		check(session.story == before, "The event must not commit before the last page closes")
		press("ui_cancel")
		check(not dialogue.visible and session.story == before, "Cancelling must discard the visit")
		press("ui_accept")
		check(port.get_node("%Speech").text == port.opening.page(0), "Re-entering must restart the dialogue")
		press("ui_accept")
		press("ui_accept")
		check(not dialogue.visible and session.story[flag], "Completing the dialogue must set the flag")
		press("ui_cancel")
		port.get_node("%Save").pressed.emit()
		var status: Label = port.get_node("%Status")
		check(status.text == status.get_meta("saved"), "Menu save failed for the fixture")
		press("ui_cancel")
	var before_revisit: int = session.story.time
	press("ui_accept")
	check(not dialogue.visible and port.get_node("%Enter").visible and session.story[flag],
			"The set-flag branch must return directly to the street")
	check(session.story.time > before_revisit, "The set-flag branch must complete the visit")


func menu_snapshot(button: String, path: String) -> void:
	port.save_path = path
	press("ui_cancel")
	port.get_node("%" + button).pressed.emit()
	var status: Label = port.get_node("%Status")
	check(status.text == status.get_meta("loaded" if button == "Load" else "saved"), "Menu " + button + " failed")
	press("ui_cancel")
	if button == "Load":
		var saved = JSON.parse_string(FileAccess.get_file_as_string(path))
		var actual = JSON.parse_string(JSON.stringify({"position": port.state.snapshot(), "story": session.story}))
		if saved is Dictionary and saved.route == "joao" and not saved.story.has("ship_collected"):
			saved.story.ship_collected = false
		check(saved is Dictionary and actual.position == saved.position and actual.story == saved.story,
				"Load must restore all story fields, the position and facing")


func _run() -> void:
	change_scene_to_file("res://src/main.tscn")
	await scene_changed
	choose_captain("joao")
	await scene_changed
	port = current_scene
	session = root.get_node("GameSession")
	if port.state == null or port.opening == null:
		push_error("Prepare the local port and opening first")
		quit(1)
		return
	var args := OS.get_cmdline_user_args()
	var temporary: FileAccess
	if args.size() >= 2:
		save_path = args[1]
	else:
		temporary = FileAccess.create_temp(FileAccess.READ_WRITE, "joao-opening")
		save_path = temporary.get_path_absolute()
		temporary.close()
	port.save_path = save_path
	var gift_path := save_path + ".gift"
	var temporary_gift: FileAccess
	if args.size() < 2:
		temporary_gift = FileAccess.create_temp(FileAccess.READ_WRITE, "joao-gift")
		gift_path = temporary_gift.get_path_absolute()
		temporary_gift.close()
	var fixture_resume := "--street-fixture-resume" in args
	var fixture := "--street-fixture" in args or fixture_resume
	if fixture:
		check_street_fixture(fixture_resume)
	elif "--resume" in args:
		check(session.story.gold == 0, "Fresh process should start an unplayed session")
		menu_snapshot("Load", save_path)
		check(session.story.received_funds and session.story.gold == 1000, "Restart lost the reward")
		visit("tavern", [63])
		check(session.story.gold == 1000, "Restart reissued the reward")
	elif "--resume-gift" in args:
		check(not session.story.received_gift, "Fresh process should start without the gift")
		menu_snapshot("Load", save_path)
		check(session.story.received_gift and session.story.backpack_slot_0 == 52, "Restart lost the gift")
		visit("manor", range(19, 22))
		visit("tavern", [])
		check(session.story.gold == 1000 and session.story.backpack_slot_0 == 52, "Restart changed settled rewards")
	else:
		visit("tavern", range(56, 63))
		visit("tavern", [55])
		walk_to("manor")
		var before_father: Dictionary = session.story.duplicate(true)
		press("ui_accept")
		for record in range(22, 50):
			press("ui_accept")
		check(port.visit_result.messages.back() == 50 and port.visit_result.story.ship_template == 5,
				"Father must prepare the ship before page 50")
		press("ui_cancel")
		check(session.story == before_father, "Cancelling the father conversation kept its effects")
		visit("manor", range(22, 55))
		check(session.story.met_father and session.story.ship_template == 5 and session.story.navigator == 69, "Opening crew or ship missing")
		visit("manor", [0])
		walk_to("tavern")
		var before_reward: Dictionary = session.story.duplicate(true)
		press("ui_accept")
		for index in 15:
			press("ui_accept")
		check(port.visit_result.story.gold == 1000 and session.story.gold == 0, "Award should still be pending")
		press("ui_cancel")
		check(session.story == before_reward, "Cancelled award changed the session")
		visit("tavern", range(64, 87))
		check(session.story.gold == 1000 and session.story.received_funds, "Missing one-time funds")
		check(session.story.carlota_contact == 100 and session.story.lucia_contact == 100, "Missing contact changes")
		press("ui_cancel")
		port.get_node("%Save").pressed.emit()
		var status: Label = port.get_node("%Status")
		check(status.text == status.get_meta("saved"), "Menu save failed")
		port.get_node("%Browser").pressed.emit()
		await scene_changed
		choose_captain("joao")
		await scene_changed
		port = current_scene
		port.save_path = save_path
		check(port.state.cell == Vector2i(54, 34), "Changing scenes lost the street position")
		visit("tavern", [63])
		check(session.story.gold == 1000, "Revisit reissued funds")

		menu_snapshot("Load", save_path)
		session.story.time = 65
		visit("manor", [18])
		check(not session.story.received_gift and session.story.backpack_slot_0 == -1, "Early visit granted the gift")
		menu_snapshot("Load", save_path)
		session.story.time = 66
		walk_to("manor")
		var before_gift: Dictionary = session.story.duplicate(true)
		press("ui_accept")
		for i in 16:
			press("ui_accept")
		check(port.visit_result.messages.back() == 17, "Expected the last gift page")
		press("ui_cancel")
		check(session.story == before_gift, "Cancelling the night visit changed its progress")
		visit("manor", range(1, 18))
		check(session.story.backpack_slot_0 == 52 and session.story.received_gift, "Night gift missing")
		menu_snapshot("Save", gift_path)
		port.save_path = save_path
		visit("manor", range(19, 22))
		visit("tavern", [])
		session.story.time = 12
		press("ui_accept")
		check(port.visit_result.has("closed"), "The closed tavern accepted entry")
		press("ui_accept")
		check(session.story.time == 12, "Rejected entry advanced the clock")

		var before: Dictionary = session.story.duplicate()
		var bad = JSON.parse_string(FileAccess.get_file_as_string(save_path))
		bad.story.gold = 0.5
		var invalid := FileAccess.create_temp(FileAccess.READ_WRITE, "invalid-opening")
		invalid.store_string(JSON.stringify(bad))
		invalid.flush()
		check(not session.load_from(invalid.get_path_absolute()) and session.story == before,
				"Invalid save changed the live session")
		press("ui_cancel")
		port.get_node("%Load").pressed.emit()
		press("ui_cancel")
		check(session.story.gold == 1000 and not session.story.received_gift, "Menu load failed to restore story")
		visit("tavern", [63])
	if failures == 0:
		if fixture:
			print("Street fixture restart checks passed." if fixture_resume else "Street fixture branch checks passed.")
		else:
			print("Lisbon opening, street interaction and session checks passed.")
	quit(1 if failures else 0)
