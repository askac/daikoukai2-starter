extends "res://tests/test_opening.gd"

const Fortune := preload("res://src/fortune.gd")
const Palace := preload("res://src/palace.gd")


func arrive(city: String, route := "joao") -> void:
	session.select_route(route)
	session.port = session.arrival_port(city)
	session.story = session.ROUTES[route].initial.duplicate(true)
	session.story.merge({"time": 17 * session.PERIODS_PER_HOUR, "route_block": 1, "gold": 60000,
			"crew": 22, "food": 360, "water": 360, "materials": 0, "ammo": 0,
			"ship_collected": true, "ship_template": 5, "navigators": [69, 255, 70, 71],
			"flagship": {"captain_id": session.ROUTES[route].protagonist_id, "type_id": 5, "name": "Hermes"}}, true)
	change_scene_to_file("res://src/port.tscn")
	await scene_changed
	port = current_scene
	port.set_physics_process(false)


func enter(place: String) -> void:
	var door: Array = port.state.doors[place].cell
	port.state.cell = Vector2i(int(door[0]), int(door[1]))
	port.get_node("%Enter").pressed.emit()
	check(port.get_node("%Dialogue").visible, "Missing dialogue for " + place)


func check_layout(row := "%RoomServices") -> void:
	# Allow nested flow containers to measure wrapped command rows.
	await process_frame
	await process_frame
	var stage = port.get_node("%Dialogue")
	var header: Control = stage.get_node("RoomHeader")
	var actions: Control = port.get_node(row)
	var speech: Label = port.get_node("%Speech")
	check(actions.is_visible_in_tree() and header.is_visible_in_tree() and stage.services == actions,
			"Missing services for " + port.facility)
	check(not port.get_node("%Next").visible and stage.room_portrait != null, "Expected a room attendant and no page arrow")
	if not stage.room_portrait:
		return
	var area: Rect2 = stage.reading_area
	var portrait: Rect2 = stage.room_portrait_rect()
	var inside: Rect2 = area.grow(-stage.INSET.x)
	check(Rect2(Vector2.ZERO, stage.size).encloses(area) and inside.encloses(portrait), "Room does not fit on screen")
	inside.end.y += stage.CAPTION_GAP
	check(actions.get_rect().end.y == portrait.end.y + stage.CAPTION_GAP and actions.get_rect().end.y == inside.end.y,
			"Misaligned command row in " + port.facility)
	for section in [header, speech, actions]:
		if not section.visible:
			continue
		var rect: Rect2 = section.get_rect()
		check(inside.encloses(rect) and rect.position.x >= portrait.end.x + stage.INSET.x,
				"%s overlaps the frame or the attendant in %s: %s" % [section.name, port.facility, rect])
		check(rect.position.x == speech.position.x, "Misaligned room content")
	if speech.visible:
		check(header.get_rect().end.y < speech.position.y and speech.get_rect().end.y < actions.position.y,
				"Speech overlaps the heading or a service row")
		check(speech.size.y >= speech.get_minimum_size().y, "Clipped message")
	else:
		check(header.get_rect().end.y < actions.position.y, "Commands overlap the heading")
	var buttons := []
	for button in actions.find_children("*", "Control", true, false):
		if not button.is_visible_in_tree() or not (button is Button or button is SpinBox):
			continue
		var rect: Rect2 = button.get_global_rect()
		check(actions.get_global_rect().encloses(rect), "Command outside service rows: " + str(button.name))
		if button.get_parent() is LineEdit:
			var edit: LineEdit = button.get_parent()
			check(edit.get_global_rect().encloses(rect)
					and button.get_rect().end.x <= edit.get_theme_stylebox("normal").get_margin(SIDE_LEFT),
					"Calculator covers the amount")
			continue
		for other in buttons:
			check(not other.intersects(rect), "Overlapping command: " + str(button.name))
		buttons.append(rect)
	check(not buttons.is_empty(), "No commands in " + row)
	check(buttons.any(func(rect: Rect2): return rect.end.y == actions.get_global_rect().end.y),
			"The last command row does not reach the bottom in " + port.facility)


func check_civic_services() -> void:
	session.story.time = 12 * session.PERIODS_PER_HOUR
	enter("guild")
	var guild = port.get_node("%GuildServices")
	await check_layout("%GuildServices")
	check(not port.get_node("%Speech").visible, "Empty guild greeting still reserves a line")
	guild.get_child(1).pressed.emit()
	await check_layout("%GuildServices")
	check(port.visit_result.has("guild_nations"), "Missing country selection")
	guild.get_child(0).pressed.emit()
	await check_layout("%GuildServices")
	press("ui_cancel")
	check(not guild.visible and not port.get_node("%Dialogue/RoomHeader").visible, "Guild controls leaked into reply")
	press("ui_accept")
	await check_layout("%GuildServices")
	press("ui_cancel")
	session.story.rank = 3
	enter("palace")
	press("ui_accept")
	var palace = port.get_node("%PalaceServices")
	await check_layout("%PalaceServices")
	check(palace.get_child(Palace.Service.FUNDS).disabled, "A foreign captain can claim funds")
	palace.get_child(Palace.Service.AUDIENCE).pressed.emit()
	await check_layout("%PalaceServices")
	palace.get_child(Palace.Audience.REPORT).pressed.emit()
	press("ui_accept")
	press("ui_accept")
	await check_layout("%PalaceServices")
	check(port.visit_result.has("palace_regions") and palace.get_line_count() > 1, "Region commands did not wrap")
	press("ui_cancel")
	press("ui_accept")
	press("ui_cancel")
	press("ui_cancel")
	check(not port.get_node("%Dialogue").visible, "Cannot leave the palace")


func check_guild_draws() -> void:
	var data := {"common_block": 5, "common_bank": session.ScenarioEvent.new_bank(), "people": {}, "scenario_seed": 1}
	var words: Array = data.common_bank.variables
	words[6] = 11
	words[16] = 255
	words[17] = 255
	words[18] = 90
	for id in range(79, 120):
		data.people[str(id)] = {"port": 255}
	var visit := {"port": 38, "story": data}
	# Seed 1 picks city 38 and the local region, then rejects 106 and 87.
	data.people["106"].port = 42
	data.people["93"].port = 41
	var reply: String = port.opening.guild_reminder(visit)
	check(words[16] == 38 and words[17] == 93 and data.scenario_seed == 4182499122,
			"Informant selection did not consume the rejected draws")
	check(port.opening.guild_reminder(visit) == reply and data.scenario_seed == 4182499122,
			"The remembered informant consumed another draw")
	words[17] = 255
	words[23] = 1
	data.scenario_seed = 2524885223
	port.opening.guild_reminder(visit)
	check(words[17] == 106, "The distant region did not include its boundary")
	data.people["106"].port = 255
	data.scenario_seed = 2524885223
	words[17] = 255
	port.opening.guild_reminder(visit)
	check(words[17] == 255 and data.scenario_seed == 662824084, "Empty region did not stop before the draw loop")


func check_worship_and_inn() -> void:
	session.story.scenario_seed = 1
	enter("church")
	check(port.visit_result.duration == 4 and port.visit_result.story.scenario_seed == 1103527590
			and session.story.scenario_seed == 1, "Visit duration did not use the pending random state")
	await check_layout()
	check(port.get_node("%RoomAction").has_focus(), "Worship lost initial focus")
	var amount: SpinBox = port.get_node("%DonationAmount")
	var donate: Button = port.get_node("%RoomExtra")
	var leave: Button = port.get_node("%LeaveRoom")
	var street := leave.text
	var welcome: String = port.get_node("%Speech").text
	var gold: int = session.story.gold
	check(not amount.visible, "Donation input appeared before choosing to donate")
	press("ui_right")
	check(donate.has_focus(), "Directional input cannot reach the donation command")
	for cancel in [true, false]:
		press("ui_accept")
		await check_layout()
		check(amount.get_line_edit().has_focus() and not port.get_node("%RoomAction").visible,
				"Donation entry must replace worship and take focus")
		check(leave.text == port.get_node("%MapBack").text, "Expected a local back action")
		press("ui_up")
		check(amount.value == amount.min_value + amount.step, "Directional amount input did not step")
		if cancel:
			press("ui_cancel")
		else:
			leave.pressed.emit()
		await check_layout()
		check(not amount.visible and donate.has_focus() and leave.text == street, "Did not return to worship")
		check(port.visit_result.story.gold == gold and port.get_node("%Speech").text == welcome,
				"Cancelled donation changed cash or greeting")
	donate.pressed.emit()
	await check_layout()
	var gap: int = amount.get_parent().get_theme_constant("h_separation")
	check(amount.position.y == donate.position.y and donate.position.x - amount.get_rect().end.x == gap
			and leave.position.x - donate.get_rect().end.x == gap, "Uneven donation field spacing")
	check(amount.value == 1, "Reopening reused a cancelled donation")
	amount.get_line_edit().text = "150"
	press("ui_accept")
	check(donate.has_focus() and amount.value == 150, "Confirm must apply the entered donation")
	press("ui_accept")
	check(not amount.visible and port.get_node("%RoomAction").visible and leave.text == street,
			"Donation did not return to the first menu")
	check(port.visit_result.story.gold == gold - 150 and session.story.gold == gold, "Wrong pending donation")
	check(port.get_node("%RoomCash").text == port.get_node("%PortCounter").get_meta("cash") % (gold - 150),
			"Balance did not refresh")
	await check_layout()
	for i in 2:
		port.get_node("%RoomAction").pressed.emit()
		check(port.visit_result.story.scenario_seed == 2524885223, "Prayer should advance the generator once per visit")
	press("ui_cancel")
	check(session.story.gold == gold - 150, "Donation did not settle on leaving")
	enter("inn")
	await check_layout()
	port.get_node("%RoomExtra").pressed.emit()
	await check_layout()
	var support: String = port.get_node("%Speech").text
	port.get_node("%RoomInterview").pressed.emit()
	check(not port.get_node("%Dialogue/RoomHeader").visible and port.get_node("%Dialogue").layout.active < 0,
			"Room frame stayed under the interview")
	press("ui_cancel")
	await check_layout()
	check(port.get_node("%RoomInterview").has_focus() and port.get_node("%Speech").text == support,
			"Interview did not restore focus and previous message")
	press("ui_cancel")
	session.story.gold = 0
	enter("church")
	await check_layout()
	check(donate.disabled and not amount.editable and amount.value == 0, "Empty purse allows a donation")
	press("ui_cancel")


func check_readings() -> void:
	var topics = port.get_node("%RoomTopic")
	var charge: Button = port.get_node("%RoomAction")
	var leave: Button = port.get_node("%LeaveRoom")
	var companion: OptionButton = port.get_node("%Companion")
	var fee := int(topics.get_meta("fee"))
	var gold: int = session.story.gold
	session.story.gold = 2 * fee
	enter("fortune_teller")
	await check_layout()
	check(topics.visible and not charge.visible and not companion.visible, "Reading options shown before a topic")
	for topic in [Fortune.Topic.WORK, Fortune.Topic.COMPANION]:
		var before: int = port.visit_result.story.gold
		topics.get_child(topic).grab_focus()
		press("ui_accept")
		await check_layout()
		check(not topics.visible and charge.visible and leave.text == port.get_node("%MapBack").text,
				"Topic selection did not open confirmation")
		check(companion.visible == (topic == Fortune.Topic.COMPANION), "Unexpected companion selector")
		if topic == Fortune.Topic.COMPANION:
			check(companion.has_focus(), "Missing companion focus")
			leave.pressed.emit()
		else:
			check(charge.has_focus(), "Missing confirmation focus")
			press("ui_cancel")
		await check_layout()
		check(topics.get_child(topic).has_focus() and not charge.visible and port.visit_result.story.gold == before,
				"Cancelled reading lost focus or charged a fee")
		press("ui_accept")
		charge.pressed.emit()
		charge.pressed.emit()
		await check_layout()
		check(topics.visible and leave.has_focus() and not charge.visible and not companion.visible,
				"Reading did not return to the topic menu")
		check(port.visit_result.story.gold == before - fee and session.story.gold == 2 * fee,
				"Reading charged twice or settled before leaving")
		check(port.get_node("%Speech").text.begins_with(port.opening.fortune_labels[topic]), "Missing selected reading")
	check(charge.disabled and topics.is_item_disabled(Fortune.Topic.WORK), "Empty purse allows another reading")
	var stage = port.get_node("%Dialogue")
	var normal: Vector2 = stage.size
	var caption: String = topics.get_item_text(0)
	for button in topics.get_children():
		button.text = caption.repeat(3)
	stage.size = normal + Vector2(240, 0)
	await check_layout()
	stage.size = normal
	await check_layout()
	check(topics.get_line_count() > 1, "Long localized topics did not wrap")
	press("ui_cancel")
	check(session.story.gold == 0, "Reading fees did not settle on leaving")
	enter("fortune_teller")
	await check_layout()
	check(leave.has_focus() and port.get_node("%Speech").text == port.opening.page(300, port.opening.service_messages),
			"Missing insufficient funds message")
	press("ui_cancel")
	session.story.gold = gold


func check_dock() -> void:
	enter("dock")
	await check_layout("%DockServices")
	check(port.get_node("%LeaveDock").has_focus() and port.get_node("%LeaveDock").text == port.get_node("%LeaveRoom").text,
			"Wrong dock exit")
	for action in ["%Supply", "%Shipyard"]:
		var button: Button = port.get_node(action)
		button.pressed.emit()
		check(not port.get_node("%Dialogue/RoomHeader").visible, "Dock heading stayed over the subpanel")
		press("ui_cancel")
		await check_layout("%DockServices")
		check(button.has_focus(), "Missing dock focus on " + action)
	port.get_node("%Depart").pressed.emit()
	await check_layout("%DockServices")
	press("ui_cancel")


func _run() -> void:
	session = root.get_node("GameSession")
	check(session.load_port_world(), "Missing world data")
	await arrive("port-27")
	check_guild_draws()
	await check_worship_and_inn()
	await arrive("seville")
	await check_readings()
	await check_dock()
	await check_civic_services()
	await arrive("istanbul")
	enter("church")
	check(port.get_node("%Next").visible and not port.get_node("%RoomServices").visible, "Denial exposed services")
	press("ui_cancel")
	await arrive("istanbul", "ali")
	session.story.diplomacy = {"nation": 2}
	enter("church")
	await check_layout()
	port.get_node("%RoomAction").pressed.emit()
	await check_layout()
	port.get_node("%RoomExtra").pressed.emit()
	await check_layout()
	check(port.get_node("%Speech").text == port.opening.page(805, port.opening.service_messages),
			"Mosque used the wrong donation prompt")
	port.get_node("%DonationAmount").value = 1
	port.get_node("%RoomExtra").pressed.emit()
	await check_layout()
	check(port.get_node("%Speech").text == port.opening.page(806, port.opening.service_messages),
			"Mosque used the wrong donation reply")
	print("Room controls, worship, inn, readings, dock, guild and palace: ", failures, " failures")
	quit(int(failures > 0))
