extends "res://tests/test_room_layout.gd"

const Hints := preload("res://src/story_hints.gd")


func check_sections(menu: Control) -> void:
	var count := 0
	var clues: Dictionary = menu.get_meta("clues")
	var steps: Dictionary = menu.get_meta("steps")
	for route in session.ROUTES:
		var info: Dictionary = session.ROUTES[route]
		var file: String = session.ScenarioEvent.PROGRAM_DIRECTORY + info.bank.get_basename() + ".json"
		var blocks: Array = JSON.parse_string(FileAccess.get_file_as_string(file)).blocks
		if session.ScenarioEvent._can_end_early(blocks.back()):
			var stopped := Hints.next_step(route, info, {"route_block": blocks.size()}, {})
			check(stopped.id != "complete" and clues.has(stopped.id) and steps.has(stopped.id),
					"Unrecognized early ending: " + route)
		for i in blocks.size():
			for j in blocks[i].subblocks.size():
				count += 1
				for set_flags in [false, true]:
					var data: Dictionary = info.initial.duplicate(true)
					data.route_block = i
					data.route_subblock = j
					data.route_bank = session.ScenarioEvent.new_bank()
					data.route_bank.flags.fill(set_flags)
					for field in info.flag_fields.values():
						data[field] = set_flags
					var before := data.duplicate(true)
					var result := Hints.next_step(route, info, data, session.port_ocean.world)
					check(result.id != "unknown" and clues.has(result.id) and steps.has(result.id),
							"Missing guide entry: " + result.id)
					check(data == before, "Hint mutated the chapter: " + result.id)
		var ending := Hints.next_step(route, info, {"completed_route": info.protagonist_id}, {})
		check(ending.id == "complete", "Ending suggested another task")
	print("Checked ", count, " story sections")


func check_branches(menu: Control) -> void:
	var world: Dictionary = session.port_ocean.world
	var data := {"route_block": 5, "route_subblock": 3, "route_bank": session.ScenarioEvent.new_bank()}
	var bank: Dictionary = data.route_bank
	bank.flags[4] = true
	check(Hints.next_step("otto", session.ROUTES.otto, data, world).id == "otto_5_3",
			"Checking a port before the appointment suggested battle")
	bank.flags[4] = false
	bank.flags[5] = true
	check(Hints.next_step("otto", session.ROUTES.otto, data, world).id == "otto_5_3_battle",
			"Fifth flag did not indicate the encounter")
	data.merge({"route_block": 2, "route_subblock": 1}, true)
	bank.flags.fill(false)
	bank.flags[0] = true
	bank.variables[16] = 20
	bank.variables[18] = 79
	var fortune := Hints.next_step("pietro", session.ROUTES.pietro, data, world)
	check(fortune.id == "pietro_2_1_fortune" and fortune.port == 20, "Lost the fortune teller destination")
	bank.flags[1] = true
	var map_hint := Hints.next_step("pietro", session.ROUTES.pietro, data, world)
	check(map_hint.id == "pietro_2_1_map" and map_hint.port == 79, "Lost the tavern destination")
	bank.variables[18] = Hints.Records.STREET_PORT_COUNT
	check(Hints.next_step("pietro", session.ROUTES.pietro, data, world).id == "unknown",
			"Out-of-range destination produced a port name")
	data.merge({"route_block": 1, "route_subblock": 0}, true)
	bank.flags.fill(false)
	for i in 4:
		var repayment := Hints.next_step("ali", session.ROUTES.ali, data, world)
		check(repayment.cost == [10000, 20000, 20000, 10000][i] and menu.get_meta("steps").has(repayment.id),
				"Incorrect minimum cash for the visit")
		bank.flags[i] = true
	data.route_block = 2
	data.route_subblock = 3
	data.voyage = {"days": 5}
	var letter := Hints.next_step("ali", session.ROUTES.ali, data, world)
	check(letter.id == "ali_2_3_return" and not letter.has("day"), "Completed voyage suggested a restart")
	data.route_block = 3
	data.route_subblock = 0
	bank.flags.fill(false)
	var allies := Hints.next_step("ali", session.ROUTES.ali, data, world)
	var city: Dictionary = world.ports[0]
	var allied := (Hints.Market.flags(data, city) & 7) == 2
	Hints.Market.set_flags(data, city, 0 if allied else 2)
	var changed := Hints.next_step("ali", session.ROUTES.ali, data, world)
	check(allies.target == 30 and changed.allies == allies.allies + (-1 if allied else 1),
			"Allies were counted from the base world instead of the active game")
	data.route_block = 5
	data.route_subblock = 2
	bank.flags[0] = true
	bank.flags[1] = true
	for amount in [749, 10000]:
		bank.variables[21] = amount
		var price := Hints.next_step("ali", session.ROUTES.ali, data, world)
		check(price.id == "ali_5_2_pay" and price.cost == amount * 10000, "Stored price was not used")


func check_catalina(menu: Control) -> void:
	var guide: Button = menu.get_node("%Guide")
	var panel: Control = menu.get_node("GuidePanel")
	var more: Button = menu.get_node("%More")
	var clue: Label = menu.get_node("%Clue")
	var steps: Label = menu.get_node("%Steps")
	var progress: Label = menu.get_node("%Progress")
	var data: Dictionary = session.story
	for phase in ["home", "tavern", "", "tavern", ""]:
		var expected := "catalina_%d_%d" % [data.route_block, data.route_subblock]
		if not phase.is_empty():
			expected += "_" + phase
		var before := data.duplicate(true)
		guide.grab_focus()
		press("ui_accept")
		await process_frame
		check(panel.is_visible_in_tree() and more.has_focus() and clue.text == menu.get_meta("clues")[expected],
				"Incorrect next action for " + expected)
		check(not steps.is_visible_in_tree(), "Guide disclosed the detailed route automatically")
		press("ui_accept")
		check(steps.is_visible_in_tree() and steps.text == menu.get_meta("steps")[expected], "Cannot expand " + expected)
		press("ui_cancel")
		check(not panel.visible and guide.has_focus() and before == data, "Closing a guide changed the visit or focus")
		if not data.catalina_flag_0:
			data.catalina_flag_0 = true
		elif not data.route_bank.flags[4]:
			data.route_bank.flags[4] = true
		elif data.route_subblock == 0:
			data.route_subblock = 1
		else:
			data.route_bank.flags[5] = true
	data.route_block = 4
	data.route_subblock = 1
	data.battle_fame = 7995
	guide.pressed.emit()
	check(progress.visible and progress.text == menu.get_meta("fame") % [menu.get_meta("fame_names").battle_fame, 7995, 8000, 5],
			"Guide did not calculate the missing fame")
	press("ui_cancel")
	data.route_subblock = 3
	for destination in [19, 21]:
		data.route_bank.variables[16] = destination
		guide.pressed.emit()
		press("ui_accept")
		var expected: String = session.ScenarioEvent.Records.display_name([12, destination, 4], data)
		check(steps.text == menu.get_meta("steps").catalina_4_3 % expected, "Guide ignored the saved destination")
		press("ui_cancel")


func _run() -> void:
	session = root.get_node("GameSession")
	check(session.load_port_world(), "World data unavailable")
	session.modern_rules = false
	await arrive("seville", "catalina")
	session.story = session.ROUTES.catalina.initial.duplicate(true)
	session.story.route_bank = session.ScenarioEvent.new_bank()
	press("ui_cancel")
	var menu = port.get_node("%GameMenu")
	port.get_node("%System").pressed.emit()
	var guide = menu.get_node("%Guide")
	guide.pressed.emit()
	check(not guide.visible and not menu.get_node("GuidePanel").visible, "Guide enabled under original rules")
	menu.get_node("%Settings").pressed.emit()
	var settings = menu.get_node("SettingsPanel")
	settings.get_node("%ModernRules").button_pressed = true
	var temporary := DirAccess.create_temp("guide")
	session.save_directory = temporary.get_current_dir()
	press("ui_cancel")
	check(guide.is_visible_in_tree(), "Enabling modern rules did not reveal the guide")
	await check_catalina(menu)
	check_sections(menu)
	check_branches(menu)
	print("Story hint failures: ", failures)
	quit(int(failures > 0))
