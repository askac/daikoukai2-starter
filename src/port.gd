extends Control

const Language := preload("res://src/game_language.gd")
const PortState := preload("res://src/port_state.gd")
const Opening := preload("res://src/opening.gd")
const Palace := preload("res://src/palace.gd")
const Market := preload("res://src/port_market.gd")
const Maps := preload("res://src/cartography.gd")
const Contact := preload("res://src/tavern_contact.gd")
const Fortune := preload("res://src/fortune.gd")
const CommandStrip := preload("res://src/ui/command_strip.gd")
const Manifest := preload("res://src/fleet_manifest.gd")
var confirming_departure := false
var save_path: String
var legacy_path: String

@export_range(1.0, 20.0) var tiles_per_second := 6.0
@export_range(50.0, 800.0) var pointer_speed := 260.0
# The quay repeats every four pixels horizontally. Vertical tracking follows each pixel.
@export_range(1, 16, 1) var horizontal_camera_step_pixels := 4
@export_range(1, 16, 1) var vertical_camera_step_pixels := 1
@onready var menu := $Menu as MarginContainer
@onready var enter_format: String = %Enter.text
@onready var leave_room_label: String = %LeaveRoom.text
@onready var session := get_node("/root/GameSession")

var state: PortState
var opening: Opening
var visit_result: Dictionary
var palace: Palace
var shop_panel: Control
var shop_commands: CommandStrip
var reply_panel: Control
var reply_actions: Array[Callable] = []
var reply_cancel: Callable
var facility := ""
var page_index := 0
var terrain: Texture2D
var terrain_directory: String
var terrain_phase: String
var actor: Texture2D
var tile_size: int
var previous: Vector2i
var step_time := 0.0
var remaining := 0.0
var pose := 0
var pointer_position := Vector2.ZERO
var held_triggers: Dictionary = {}


var city_index := -1
var city_name := ""


func _ready() -> void:
	$Bar/Row/MenuButton.pressed.connect(_toggle_menu)
	resized.connect(_fit_street_menu)
	for panel in [%PortMap, %FleetManifest, %Equipment, %GameMenu, %SaveSlots]:
		panel.visibility_changed.connect(_update_instruments)
	%Resume.pressed.connect(_toggle_menu)
	%Browser.pressed.connect(func(): get_tree().change_scene_to_file("res://src/main.tscn"))
	session.place_instruments($Bar/Calendar, $Bar/Harbor)
	%System.pressed.connect(func():
		menu.hide()
		%GameMenu.present(%SaveSlots))
	%GameMenu.settings_changed.connect(func():
		session.place_instruments($Bar/Calendar, $Bar/Harbor)
		queue_redraw())
	%GameMenu.closed.connect(func():
		menu.show()
		%System.grab_focus())
	%Save.pressed.connect(_save)
	%Load.pressed.connect(_load_save)
	%SaveSlots.closed.connect(_return_from_slots)
	%SaveSlots.saved.connect(func():
		%GameMenu.hide()
		_report("saved")
		_return_from_slots())
	%SaveSlots.loaded.connect(func():
		%GameMenu.hide()
		_return_from_slots()
		_apply_loaded_save())
	%ReplayEnding.pressed.connect(_replay_ending)
	%Legacy.pressed.connect(_load_position)
	%Enter.pressed.connect(_enter_facility)
	%Next.pressed.connect(_advance_dialogue)
	%RoomAction.pressed.connect(_use_room)
	%RoomTopic.item_selected.connect(_fortune_topic)
	%RoomExtra.pressed.connect(_room_extra)
	%RoomInterview.pressed.connect(_inn_interview)
	%LeaveRoom.pressed.connect(_leave_room)
	%DonationAmount.setup(%RoomExtra)
	var maximum: String = %RecruitPanel.get_node("Rows/Maximum").text
	%PortCounter.get_node("%Maximum").text = maximum
	%AmountPad.setup(%Dialogue, maximum, %MapBack.text, %RoyalShip.get_node("Accept").text)
	%DialogueChoice.get_node("Yes").pressed.connect(_answer.bind(true))
	%DialogueChoice.get_node("No").pressed.connect(_answer.bind(false))
	%ScenarioOptions.selected.connect(_answer)
	%PalaceServices.selected.connect(_palace_selection)
	%RoyalShip.get_node("Accept").pressed.connect(_name_royal_ship)
	%NewName.text_submitted.connect(func(_text): _name_royal_ship())
	%RoyalShip.get_node("Back").pressed.connect(_show_palace_menu)
	%GuildServices.selected.connect(_guild_selection)
	%LeaveDock.pressed.connect(_finish_visit)
	%ShopServices.selected.connect(_shop_selection)
	%Exchange.closed.connect(_show_shop_menu)
	%Depart.pressed.connect(_depart)
	%Supply.pressed.connect(_open_supplies)
	%Shipyard.pressed.connect(_open_dock_storage)
	%ShipyardPanel.closed.connect(_show_shop_menu)
	%DockStorage.closed.connect(_show_dock_menu.bind(%Shipyard))
	%PortCounter.closed.connect(_show_shop_menu)
	%DiscoveryPatron.closed.connect(_finish_visit)
	%Cartography.closed.connect(_finish_visit)
	%Items.pressed.connect(func():
		if %Equipment.begin(session.story, opening):
			menu.hide())
	%Equipment.closed.connect(func():
		menu.show()
		%Items.grab_focus())
	%FleetCommand.pressed.connect(_open_fleet.bind(Manifest.Section.TRANSFER))
	%Information.pressed.connect(_open_fleet.bind(Manifest.Section.INFORMATION))
	%Management.pressed.connect(_open_fleet.bind(Manifest.Section.MANAGEMENT))
	%FleetManifest.closed.connect(func():
		menu.show()
		_refresh_commands()
		var source: Button = [%FleetCommand, %Information, %Management][%FleetManifest.section]
		(%Information if source.disabled else source).grab_focus())
	%DockSupplies.closed.connect(_show_dock_menu.bind(%Supply))
	$DuelPanel.resolved.connect(_finish_duel)
	%RecruitPanel.get_node("Rows/Leave").pressed.connect(_leave_recruit_panel)
	%RecruitPanel.closed.connect(_leave_recruit_panel)
	for panel in [%RecruitPanel, %Exchange]:
		panel.speaker_page.connect(_speaker_page.bind(panel))
	%Wait.pressed.connect(_wait_hour)
	pointer_position = size / 2
	var route: Dictionary = session.ROUTES[session.route]
	if session.story.has("voyage"):
		get_tree().call_deferred("change_scene_to_file", "res://src/sailing.tscn")
		return
	var street: String = session.port.port_id if session.port else route.port
	var directory := "res://assets/generated/ports/%s/" % street
	save_path = session.default_save_path(session.route)
	legacy_path = route.get("legacy_save", "")
	$Bar/Harbor/Heading/Title.text = street.capitalize()
	var port = Language.read(directory + "port.json")
	if port is Dictionary and port.get("schema") == "native-port-v1" and port.get("id") == street:
		city_index = int(port.get("index", -1))
		city_name = port.get("name", street.capitalize())
		terrain_directory = directory
		_refresh_terrain()
		actor = _texture("actor.png", session.port_directory(session.route))
		tile_size = int(port.get("tile_size", 0))
		if _valid_map(port):
			state = session.enter_port(port)
			session.play_port_music(city_index)
			$Bar.load_harbor(session, street)
			previous = state.cell
			%Chart.visible = FileAccess.file_exists("res://assets/generated/world/world.json")
			if %Chart.visible:
				%Chart.pressed.connect(func(): get_tree().change_scene_to_file("res://src/world_chart.tscn"))
			%Save.text = port.labels.save
			%Load.text = port.labels.load
			var candidate := Opening.new()
			if candidate.load_for(session):
				opening = candidate
				%Books.show()
				%Information.text = %FleetManifest.get_node("%Info").text
				%Management.text = %FleetManifest.get_node("%Manage").text
				%Save.hide()
				%Load.hide()
				%Doors.hide()
				%Status.hide()
				%System.show()
				%LocalMap.text = opening.information_labels[9]
				%LocalMap.tooltip_text = %Doors.get_meta("controls")
				%LocalMap.show()
				%LocalMap.pressed.connect(_open_port_map)
				%MapArea.draw.connect(_draw_port_map)
				%MapBack.pressed.connect(_toggle_menu)
				if not opening.dock_labels.is_empty():
					var buttons = %DockServices.get_node("Actions")
					for i in opening.dock_labels.size():
						buttons.get_child(i).text = opening.dock_labels[i]
				%LeaveDock.text = %LeaveRoom.text
				%Dialogue.prepare(opening, _texture.bind(session.opening_directory(session.route)))
				%Dialogue.load_backdrops(int(port.get("region", -1)))
				%Wait.show()
				%Legacy.visible = not legacy_path.is_empty() and FileAccess.file_exists(legacy_path)
			else:
				%Resume.text = port.labels.resume
				%Doors.text = %Doors.get_meta("story_materials")
				if route.has("dispatch"):
					%Doors.text += "\n" + str(%Doors.get_meta("scenario_materials"))
				%Save.disabled = legacy_path.is_empty()
				%Load.disabled = %Save.disabled
			_refresh_street()
			print("Native %s port loaded." % street.capitalize())
			return
	menu.show()
	$Bar/Row/MenuButton.disabled = true
	for button in [%Resume, %Save, %Load]:
		button.disabled = true
	%Status.text = %Status.get_meta("port_materials") % street.capitalize()
	%Browser.grab_focus()


func _valid_map(port: Dictionary) -> bool:
	if not terrain or not actor or tile_size <= 0 or not port.get("walk") is Array:
		return false
	var rows: Array = port.walk
	if rows.is_empty() or terrain.get_height() != rows.size() * tile_size:
		return false
	for row in rows:
		if not row is String or row.length() * tile_size != terrain.get_width() or row.replace("0", "").replace("1", "") != "":
			return false
	var spawn = port.get("spawn")
	if not spawn is Array or spawn.size() != 2 or not port.get("labels") is Dictionary:
		return false
	for key in ["resume", "save", "load"]:
		if not port.labels.get(key) is String:
			return false
	for coordinate in spawn:
		if typeof(coordinate) not in [TYPE_INT, TYPE_FLOAT] or coordinate < 0 or coordinate != floor(coordinate):
			return false
	return (spawn[1] < rows.size() and spawn[0] < rows[0].length() and rows[int(spawn[1])][int(spawn[0])] == "1"
			and actor.get_height() == tile_size * 2 and actor.get_width() == actor.get_height() * PortState.FACINGS.size() * 2)


func _texture(filename: String, directory: String) -> Texture2D:
	return Opening.texture(directory + filename)


func _report(key: String) -> void:
	%Status.text = %Status.get_meta(key)
	%Status.show()


func _save() -> void:
	if opening and save_path == session.default_save_path(session.route):
		_open_save_slots(true)
		return
	var saved: bool = session.save_to(save_path) if opening else not legacy_path.is_empty() and state.save_to(legacy_path)
	_report("saved" if saved else "save_failed")


func _load_save() -> void:
	if opening and save_path == session.default_save_path(session.route):
		_open_save_slots(false)
	elif not legacy_path.is_empty() and (not opening or not FileAccess.file_exists(save_path)):
		_load_position()
	elif session.load_from(save_path):
		_apply_loaded_save()
	else:
		_report("no_save")


func _open_save_slots(writing: bool) -> void:
	menu.hide()
	%SaveSlots.present(writing)


func _return_from_slots() -> void:
	if %GameMenu.visible:
		%GameMenu.resume()
		return
	menu.show()
	if opening:
		%System.grab_focus()
	elif %SaveSlots.writing:
		%Save.grab_focus()
	else:
		%Load.grab_focus()


func _apply_loaded_save() -> void:
	if session.story.has("voyage"):
		get_tree().change_scene_to_file("res://src/sailing.tscn")
	elif session.port != state:
		get_tree().reload_current_scene()
	else:
		if opening:
			opening.refresh_name(session)
			_refresh_commands()
		_reset_pose()
		_report("loaded")


func _replay_ending() -> void:
	if session.load_from(session.ending_checkpoint(save_path), true):
		session.begin_ending(save_path)
	else:
		_report("no_ending")


func _load_position() -> void:
	if not legacy_path.is_empty() and state.load_from(legacy_path):
		_reset_pose()
		_report("position_loaded")
	else:
		_report("no_save")


func _reset_pose() -> void:
	previous = state.cell
	remaining = 0
	pose = 0
	_refresh_street()
	queue_redraw()


func _refresh_street() -> void:
	_refresh_terrain()
	$Bar.refresh(session, opening, city_index, city_name)
	if not opening:
		return
	var place := opening.at_cell(state.cell)
	%Enter.visible = not place.is_empty() and not menu.visible and not %Dialogue.visible
	if %Enter.visible:
		%Enter.text = enter_format % _facility_label(place)


func _facility_label(place: String) -> String:
	var slot := int(opening.facilities[place].dispatch[1])
	var label := place.capitalize()
	if slot >= 0 and slot < opening.facility_labels.size():
		label = opening.facility_labels[slot]
	return %Enter.get_meta("place_names").get(place, label)


func _refresh_terrain() -> void:
	var phase: String = session.lighting_phase()
	if phase == terrain_phase:
		return
	terrain_phase = phase
	var filename := "terrain.png" if phase == "day" else "terrain-%s.png" % phase
	terrain = _texture(filename, terrain_directory)
	if not terrain and phase != "day":
		push_warning("Missing %s%s. Reimport port materials for time-of-day lighting." % [terrain_directory, filename])
		terrain = _texture("terrain.png", terrain_directory)
	queue_redraw()


func _wait_hour() -> void:
	session.advance_port_time(session.PERIODS_PER_HOUR)
	_refresh_street()


func _enter_facility() -> void:
	if not opening or menu.visible or %Dialogue.visible:
		return
	facility = opening.at_cell(state.cell)
	if facility.is_empty():
		return
	var previous_track: int = session.music_track
	visit_result = session.visit(facility, opening.facilities[facility], opening.messages)
	if visit_result.is_empty():
		return
	# MAIN 0x1FACE. Leave any scenario music request in control.
	if not visit_result.has("closed") and session.music_track == previous_track:
		if facility == "tavern":
			session.play_music(19)
		elif facility == "palace":
			session.play_music(18)
	page_index = 0
	remaining = 0
	queue_redraw()
	%Dialogue.begin_conversation(session, opening)
	%Dialogue.show()
	$Bar/Row/MenuButton.disabled = true
	get_viewport().gui_release_focus()
	_refresh_street()
	if visit_result.has("closed"):
		var hours: String = %Dialogue.get_meta("opens_at") % int(visit_result.opens_at)
		%Dialogue.show_page(facility, {}, hours)
	elif visit_result.has("choice_pending"):
		_show_choice()
	elif visit_result.has("duel_opponent"):
		_open_duel()
	elif visit_result.messages.is_empty():
		if facility in ["tavern", "shipyard"]:
			visit_result.greeting = true
		_advance_dialogue()
	else:
		_show_page()


func _show_greeting() -> bool:
	if facility == "shipyard" and visit_result.story.get("yard_refused", false):
		visit_result.suppress_service = true
		%Dialogue.show_page(facility, {"active": 0, "faces": {}}, opening.page(249, opening.service_messages))
		return true
	if facility == "shipyard" and visit_result.story.has("flagship"):
		%Dialogue.show_page(facility, {"active": 0, "faces": {}}, %Dialogue.get_meta("flagship") % visit_result.story.flagship.name)
		return true
	if facility == "tavern":
		# MAIN 0x2BCE2 indexes the local drink by port market byte 0x24.
		var drink := Market.Contracts.drink_type(visit_result.port)
		var names: PackedStringArray = %RecruitPanel.get_meta("drink_names")
		var greeting := opening.page(0, opening.service_messages)
		var layout := {"active": 2, "faces": {}}
		if session.ScenarioEvent._in_range(drink, names.size()):
			var hostess := Contact.new(visit_result, opening)
			greeting = hostess.greeting(names[int(drink)])
			if hostess.host >= 0 and (Contact.PORTRAIT_BASE + hostess.host) in opening.portrait_ids:
				layout = {"active": 1, "faces": {1: Contact.PORTRAIT_BASE + hostess.host}}
		%Dialogue.show_page(facility, layout, greeting)
		return true
	return false


func _show_entry_page() -> void:
	var id := int(visit_result.entry_pages.pop_front())
	var text := opening.page(id, opening.service_messages)
	if id == 838:
		if not session.ScenarioEvent.Records._load() or not session.ScenarioEvent.Records.guild_info.has("countries"):
			push_error("Reimport scenario materials for the port warning.")
			_close_dialogue()
			return
		text = text % session.ScenarioEvent.Records.guild_info.countries[visit_result.warning_country]
	elif id == 840:
		text = text % session.ScenarioEvent.Records.display_name([3, visit_result.protagonist_id, 13], visit_result.story)
	%Dialogue.show_page(facility, {"active": 0 if id in [840, 845, 749, 753] else 2, "faces": {}}, text)


func _show_page() -> void:
	var layout: Dictionary = visit_result.layouts[page_index]
	var records: Array = layout.get("preceding", []) + [visit_result.messages[page_index]]
	_show_records(layout, records)


func _show_records(layout: Dictionary, records: Array) -> void:
	var caption: Variant = null
	if %Dialogue.backdrops.has(facility) and layout.get("faces", {}).has(layout.get("active")):
		caption = {}
	var speech := opening.pages(records, visit_result.execution.messages, visit_result.execution.bank.variables,
			visit_result.story, caption)
	if caption != null and caption.has("name"):
		%Dialogue.speaker_names[layout.faces[layout.active]] = caption.name
	%Dialogue.show_page(facility, layout, speech)


func _advance_dialogue() -> void:
	if not %Dialogue.visible:
		return
	if visit_result.has("palace_pages"):
		_next_palace_page()
		return
	if visit_result.has("guild_pages"):
		_next_guild_page()
		return
	if visit_result.has("closed"):
		_close_dialogue()
		return
	page_index += 1
	if visit_result.has("execution") and not session.advance_visit(visit_result):
		_close_dialogue()
		return
	if visit_result.has("choice_pending"):
		_show_choice()
		return
	if visit_result.has("duel_opponent"):
		_open_duel()
		return
	if page_index < visit_result.get("messages", []).size():
		_show_page()
		return
	if visit_result.get("show_ending", false):
		session.finish_visit(visit_result)
		session.begin_ending(save_path)
		return
	if visit_result.has("entry_pages"):
		if not visit_result.entry_pages.is_empty():
			_show_entry_page()
			return
		visit_result.erase("entry_pages")
	if visit_result.erase("greeting") and not visit_result.suppress_service and _show_greeting():
		return
	if facility in ["inn", "church"] and not visit_result.suppress_service:
		if visit_result.has("denied_worship"):
			_finish_visit()
		else:
			_show_room()
		return
	if facility == "fortune_teller" and visit_result.messages.is_empty() and not visit_result.suppress_service:
		if opening.fortune_labels.size() == 4:
			_show_fortune()
			return
	if facility == "guild" and not visit_result.suppress_service and visit_result.story.has("common_bank"):
		_show_guild_menu()
		return
	if facility == "palace" and not visit_result.suppress_service:
		if not visit_result.has("palace_admitted"):
			if not session.load_port_world():
				_close_dialogue()
				return
			palace = Palace.new(visit_result, session.port_ocean.world)
			var interception := palace.interception()
			if not interception.is_empty():
				visit_result.palace_admitted = false
				_palace_reply(interception)
				return
			visit_result.palace_admitted = session.palace_admits(visit_result)
			%Dialogue.show_page(facility, {"active": 0, "faces": {}}, opening.palace_greeting(visit_result))
			return
		if visit_result.palace_admitted:
			_show_palace_menu()
			return
	if facility == "exchange" and not visit_result.suppress_service:
		if %Exchange.begin(visit_result.story, state.port_id, opening.service_messages, visit_result.protagonist_id):
			_begin_shop(%Exchange, %Exchange.get_node("%Mode"))
			return
	if facility == "shipyard" and visit_result.messages.is_empty() and not visit_result.suppress_service:
		if %ShipyardPanel.begin(visit_result.story, state.port_id, visit_result.protagonist_id,
				opening.shipyard_labels, opening.refit_labels, opening.service_messages):
			_begin_shop(%ShipyardPanel, %ShipyardPanel.get_node("%Work"))
			return
	if opening.counter_labels.has(facility) and visit_result.messages.is_empty() and not visit_result.suppress_service:
		if %PortCounter.begin(visit_result, facility, opening):
			_begin_shop(%PortCounter, %PortCounter.get_node("%Work"))
			return
	if facility == "manor" and not visit_result.suppress_service:
		if visit_result.has("lesson"):
			_confirm_tuition()
			return
		if %DiscoveryPatron.begin(visit_result, opening) or %Cartography.begin(visit_result, opening):
			%Dialogue.show_page(facility, {"active": -1, "faces": {}}, "")
			%Speech.hide()
			%Next.hide()
			return
		# MAIN 0x325BC..0x32620. Unassigned manors have a locked door.
		for kind in [Maps.SURVEYOR, Maps.GUNNER]:
			if Maps.Patron.at_port(visit_result.port, kind) >= 0:
				visit_result.lesson = kind
				_ask_lesson(Maps.LESSONS[kind].offer)
				return
		visit_result.suppress_service = true
		visit_result.entry_pages = [933]
		_show_entry_page()
		return
	if facility == "tavern" and not visit_result.suppress_service:
		if session.load_port_world() and %RecruitPanel.begin(visit_result, opening, session.port_ocean.world):
			_begin_shop(%RecruitPanel, %RecruitPanel.get_node("Rows/Work"))
			return
	if facility == "dock" and not visit_result.suppress_service:
		if not visit_result.has("summons"):
			visit_result.summons = session.dock_summons(visit_result)
			if not visit_result.summons.is_empty():
				var lines := PackedStringArray()
				for id in visit_result.summons:
					lines.append(opening.page(id, opening.service_messages))
				%Dialogue.show_page(facility, {"active": 0, "faces": {}}, "".join(lines))
				return
		var announced: bool = not visit_result.summons.is_empty()
		if announced:
			visit_result.story.common_bank.flags[session.ScenarioEvent.SUMMONS_HEARD] = true
		_show_dock_menu(%LeaveDock)
		return
	_finish_visit()


func _ask_lesson(record: int) -> void:
	%Dialogue.show_page(facility, {"active": 0, "faces": {}}, opening.page(record, opening.service_messages))
	_show_choice()


func _end_lesson(reason := "") -> void:
	visit_result.suppress_service = true
	visit_result.entry_pages = [Maps.LESSONS[visit_result.lesson].farewell]
	visit_result.erase("lesson")
	if reason.is_empty():
		_show_entry_page()
	else:
		%Dialogue.show_page(facility, {"active": 0, "faces": {}}, reason)


# MAIN 0x32342 and 0x3247F ask once before checking stats and again after quoting the fee.
func _answer_lesson(accepted: bool) -> void:
	var kind := int(visit_result.lesson)
	var lesson: Dictionary = Maps.LESSONS[kind]
	var story: Dictionary = visit_result.story
	var captain := int(visit_result.protagonist_id)
	if not accepted:
		_end_lesson()
	elif visit_result.has("tuition"):
		Maps.learn(story, captain, kind)
		_end_lesson()
	elif Maps.skilled(story, captain, kind):
		_end_lesson(opening.page(lesson.known, opening.service_messages))
	else:
		var index := Maps.missing(story, captain, kind)
		if index >= 0:
			var field: String = lesson.fields[index]
			var stat := Maps.REQUIREMENTS.find(field)
			var label: String = opening.skill_labels[stat] if stat >= 0 else %Dialogue.get_meta("stats")[field]
			_end_lesson(opening.page(lesson.missing, opening.service_messages) % [label, lesson.minimum[index]])
			return
		visit_result.tuition = Maps.tuition(story, captain)
		var quote := opening.page(503, opening.service_messages).replace("%u", "%d") % visit_result.tuition
		%Dialogue.show_page(facility, {"active": 0, "faces": {}}, quote)


func _confirm_tuition() -> void:
	var lesson: Dictionary = Maps.LESSONS[visit_result.lesson]
	if Maps.can_pay(visit_result.story, visit_result.tuition):
		_ask_lesson(lesson.confirm)
	else:
		_end_lesson(opening.page(lesson.poor, opening.service_messages))


func _room_page(text: String, commands: Container = null, speaker := {}) -> void:
	# The facility list calls both places of worship a church.
	var mosque := bool(state.doors[facility].get("mosque", false))
	var page := {"active": 0, "faces": {}}
	if speaker.is_empty():
		%RoomTitle.text = "%s  %s" % [city_name, opening.worship_label if mosque else _facility_label(facility)]
	else:
		%RoomTitle.text = "%s・%s" % [speaker.name, speaker.surname]
		page = {"active": 1, "faces": {}, "speaker": %Dialogue.person_portrait(speaker)}
	%RoomCash.text = %PortCounter.get_meta("cash") % int(visit_result.story.gold)
	%Next.hide()
	%Speech.visible = not text.is_empty()
	if not commands:
		commands = %RoomServices
	commands.show()
	%Dialogue.show_page(facility, page, text)


func _show_room() -> void:
	var record := 66
	if facility == "church":
		# MAIN 0x311FF compares the captain's nation to the place of worship.
		var id := int(visit_result.protagonist_id)
		var story: Dictionary = visit_result.story
		var flags := int(story.get("people", {}).get(str(id), {}).get("flags", session.ScenarioEvent.Records.initial([3, id, 49], 8, -1)))
		var nation := int(story.get("diplomacy", {}).get("nation", flags & 15))
		var mosque := bool(state.doors[facility].get("mosque", false))
		if (nation == 2) != mosque:
			visit_result.denied_worship = true
		record = (802 if mosque else 90) + int(not visit_result.has("denied_worship"))
	var text: String = opening.page(record, opening.service_messages)
	if visit_result.has("denied_worship"):
		%Dialogue.show_page(facility, {"active": 2, "faces": {}}, text)
		return
	%RoomInterview.visible = facility == "inn"
	%RoomInterview.text = opening.interview_label
	%RoomAction.text = opening.lodging_label if facility == "inn" else opening.worship_label
	%RoomExtra.text = opening.standings_label if facility == "inn" else opening.donation_label
	%RoomServices.move_child(%RoomExtra, 1 if facility == "inn" else %RoomServices.get_child_count() - 2)
	%RoomExtra.show()
	%RoomExtra.disabled = facility == "inn" and session.port_ocean == null
	if facility == "church":
		_update_donation()
	_room_page(text)
	%RoomAction.grab_focus()


func _update_donation() -> void:
	var gold := int(visit_result.story.gold)
	%RoomExtra.disabled = gold == 0
	%DonationAmount.set_limit(gold)


func _edit_donation(editing: bool) -> void:
	%RoomAction.visible = not editing
	%DonationAmount.visible = editing
	%LeaveRoom.text = %MapBack.text if editing else leave_room_label


func _leave_room() -> void:
	if %DonationAmount.visible:
		_edit_donation(false)
		_room_page(visit_result.donation_return)
		visit_result.erase("donation_return")
		%RoomExtra.grab_focus()
	elif facility == "fortune_teller" and not %RoomTopic.visible:
		_fortune_menu()
	else:
		_finish_visit()


func _inn_interview() -> void:
	if not %RoomInterview.is_visible_in_tree() or not session.load_port_world():
		return
	var previous: String = %Speech.text
	if %RecruitPanel.begin(visit_result, opening, session.port_ocean.world, true):
		visit_result.inn_return = previous
		%RoomServices.hide()
		if not reply_panel:
			%Speech.hide()
			%Dialogue.show_page(facility, {"active": -1, "faces": {}}, "")


func _leave_recruit_panel() -> void:
	if %RecruitPanel.cancel_offer():
		return
	if facility == "inn":
		%RecruitPanel.hide()
		_room_page(visit_result.inn_return)
		visit_result.erase("inn_return")
		%RoomInterview.grab_focus()
	else:
		_show_shop_menu()


func _use_room() -> void:
	if facility == "fortune_teller":
		_read_fortune()
		return
	if facility == "inn":
		# MAIN 0x2D29F requests a new day. 0x1DA8B sets wake-up to 08:00.
		visit_result.duration = session.PERIODS_PER_DAY - int(visit_result.story.time) % session.PERIODS_PER_DAY + 8 * session.PERIODS_PER_HOUR
		_finish_visit()
		return
	# MAIN 0x3101C grants the prayer roll once per visit, capped at 100.
	if not visit_result.get("prayed", false):
		var id := int(visit_result.protagonist_id)
		var story: Dictionary = visit_result.story
		var stat := int(story.get("people", {}).get(str(id), {}).get("challenge_stat", session.ScenarioEvent.Records.initial([3, id, 35], 8, -1)))
		session.ScenarioEvent.write_person(story, str(id), "challenge_stat", mini(100, stat + session.Voyage.GameRandom.service_roll(story, 2)))
		visit_result.prayed = true
	var record := 804 if state.doors[facility].get("mosque", false) else 92
	_room_page(opening.page(record, opening.service_messages))
	%LeaveRoom.grab_focus()


func _room_extra() -> void:
	if not %RoomServices.is_visible_in_tree() or %RoomExtra.disabled:
		return
	var story: Dictionary = visit_result.story
	if facility == "inn":
		var ocean = session.port_ocean
		var city: Dictionary = ocean.harbor(state.port_id)
		var shares: Array = story.get("investments", {}).get(state.port_id, {}).get("shares", city.get("shares", []))
		var support := PackedStringArray()
		if session.ScenarioEvent.Records._load():
			var countries: Array = session.ScenarioEvent.Records.guild_info.get("countries", [])
			for i in mini(shares.size(), countries.size()):
				if int(shares[i]) > 0:
					support.append(%RoomExtra.get_meta("support") % [countries[i], int(shares[i])])
		_room_page("\n".join(support) if not support.is_empty() else %RoomExtra.get_meta("no_support"))
		return
	if facility != "church":
		return
	var mosque := bool(state.doors[facility].get("mosque", false))
	if not %DonationAmount.visible:
		visit_result.donation_return = %Speech.text
		_edit_donation(true)
		%DonationAmount.value = %DonationAmount.min_value
		_room_page(opening.page(805 if mosque else 93, opening.service_messages))
		%DonationAmount.get_line_edit().grab_focus()
		return
	var amount := int(%DonationAmount.value)
	if amount <= 0 or amount > int(story.gold):
		return
	story.gold -= amount
	var response := (806 if mosque else 94) if amount < int(%DonationAmount.get_meta("substantial")) else (807 if mosque else 96)
	visit_result.erase("donation_return")
	_edit_donation(false)
	_update_donation()
	_room_page(opening.page(response, opening.service_messages))
	%LeaveRoom.grab_focus()


func _show_fortune() -> void:
	%RoomTopic.clear()
	for i in opening.fortune_labels.size():
		%RoomTopic.add_item(opening.fortune_labels[i], i)
		var button: Button = %RoomTopic.get_child(i)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size.y = %LeaveRoom.custom_minimum_size.y
	%Companion.clear()
	for id in Fortune.companions(visit_result.story):
		var person := Market.Contracts.person(visit_result.story, id)
		%Companion.add_item("%s・%s" % [person.name, person.surname], id)
	%RoomExtra.hide()
	%RoomAction.text = %RoomAction.get_meta("reading") % %RoomTopic.get_meta("fee")
	_fortune_menu()


func _fortune_menu(reply: Variant = null) -> void:
	%RoomTopic.show()
	%Companion.hide()
	%RoomAction.hide()
	%LeaveRoom.text = leave_room_label
	%RoomAction.disabled = int(visit_result.story.gold) < int(%RoomTopic.get_meta("fee"))
	for i in %RoomTopic.item_count:
		var unavailable: bool = (i == Fortune.Topic.LOVE and visit_result.protagonist_id == Fortune.CATALINA) \
				or (i == Fortune.Topic.COMPANION and %Companion.item_count == 0)
		%RoomTopic.set_item_disabled(i, unavailable or %RoomAction.disabled)
	var greeting := 300 if %RoomAction.disabled else 298
	_room_page(opening.page(greeting, opening.service_messages) if reply == null else reply)
	if reply != null or %RoomAction.disabled:
		%LeaveRoom.grab_focus()
	else:
		%RoomTopic.focus_selection()


func _fortune_topic(index: int) -> void:
	if not %RoomTopic.is_visible_in_tree() or %RoomTopic.is_item_disabled(index):
		return
	%RoomTopic.hide()
	%RoomAction.show()
	%LeaveRoom.text = %MapBack.text
	%Companion.visible = index == Fortune.Topic.COMPANION and %Companion.item_count > 0
	var prompt: String = opening.page(792 if %Companion.visible else 299, opening.service_messages)
	_room_page("%s\n%s" % [opening.fortune_labels[index], prompt])
	if %Companion.visible:
		%Companion.grab_focus()
	else:
		%RoomAction.grab_focus()


func _read_fortune() -> void:
	var story: Dictionary = visit_result.story
	var fee := int(%RoomTopic.get_meta("fee"))
	if not %RoomAction.is_visible_in_tree() or %RoomAction.disabled or int(story.gold) < fee:
		return
	var topic: int = %RoomTopic.get_selected_id()
	var reading := Fortune.reading(visit_result, opening, topic, %Companion.get_selected_id())
	if reading.is_empty():
		return
	story.gold -= fee
	var response := "%s\n%s" % [opening.fortune_labels[topic], reading]
	_fortune_menu(response)


func _show_guild_menu() -> void:
	var labels := PackedStringArray()
	var story: Dictionary = visit_result.story
	if visit_result.get("guild_board", false):
		if not session.ScenarioEvent.Records._load():
			_close_dialogue()
			return
		for i in session.GUILD_OFFERS:
			var kind = story.common_bank.variables[i]
			if not session.ScenarioEvent._in_range(kind, session.ScenarioEvent.Records.guild_jobs.size()):
				push_error("Reimport scenario materials for the guild job board.")
				_close_dialogue()
				return
			labels.append(session.ScenarioEvent.Records.guild_jobs[int(kind)])
	else:
		labels = PackedStringArray(opening.guild_labels)
	labels.append(%MapBack.text if visit_result.get("guild_board", false) else %LeaveRoom.text)
	%GuildServices.present(labels)
	_room_page("", %GuildServices)


func _next_guild_page() -> void:
	var pages: Array = visit_result.guild_pages
	if pages.is_empty():
		visit_result.erase("guild_pages")
		_show_guild_menu()
		return
	%GuildServices.hide()
	%Speech.show()
	%Next.show()
	%Dialogue.show_page(facility, {"active": 0, "faces": {}}, pages.pop_front())


func _guild_prompt(record: int, labels: PackedStringArray) -> void:
	%GuildServices.present(labels)
	_room_page(opening.page(record, opening.service_messages), %GuildServices)


func _guild_selection(index: int) -> void:
	var story: Dictionary = visit_result.story
	var bank: Dictionary = story.common_bank
	if visit_result.has("guild_quote"):
		var country := int(visit_result.guild_quote)
		visit_result.erase("guild_quote")
		# MAIN 0x31693..0x316AA charges 100 only on a funded purchase.
		if index != 0 or story.gold < 100:
			visit_result.guild_pages = [opening.page(87 if index != 0 else 163, opening.service_messages)]
		else:
			story.gold -= 100
			session.story = story.duplicate(true)
			visit_result.guild_pages = opening.guild_intelligence(visit_result, country)
		_next_guild_page()
		return
	if visit_result.erase("guild_nations"):
		if index == %GuildServices.get_child_count() - 1:
			_show_guild_menu()
		else:
			visit_result.guild_quote = index
			_guild_prompt(86, PackedStringArray([%DialogueChoice.get_node("Yes").text, %DialogueChoice.get_node("No").text]))
		return
	if index == %GuildServices.get_child_count() - 1:
		if visit_result.get("guild_board", false):
			visit_result.guild_board = false
			_show_guild_menu()
		else:
			_finish_visit()
		return
	if not visit_result.get("guild_board", false):
		if index == 1:
			if not session.ScenarioEvent.Records._load() or session.ScenarioEvent.Records.guild_info.is_empty():
				push_error("Reimport the guild intelligence materials.")
				return
			var countries := PackedStringArray(session.ScenarioEvent.Records.guild_info.countries.slice(0, session.Diplomacy.STATELESS))
			countries.append(%MapBack.text)
			visit_result.guild_nations = true
			_guild_prompt(162, countries)
			return
		if story.get("common_block", 0) == 0 and not (bank.flags[16] and bank.flags[17]):
			visit_result.guild_board = true
			_show_guild_menu()
			return
		var speech := opening.guild_reminder(visit_result)
		%GuildServices.hide()
		%Speech.show()
		%Next.show()
		%Dialogue.show_page(facility, {"active": 0, "faces": {}}, speech)
		return
	%GuildServices.hide()
	%Speech.show()
	%Next.show()
	page_index = visit_result.messages.size()
	if not session.begin_guild_offer(visit_result, opening, index):
		_close_dialogue()
	elif visit_result.has("choice_pending"):
		_show_choice()
	elif page_index < visit_result.messages.size():
		_show_page()
	else:
		_show_guild_menu()


func _show_palace_menu() -> void:
	%RoyalShip.hide()
	var ordinary: bool = visit_result.get("audience_services", false)
	var labels := PackedStringArray(opening.audience_labels if ordinary else opening.palace_labels)
	var regions := visit_result.has("palace_regions")
	if regions:
		labels.clear()
		for area in palace.world.national_rules.income_divisors.size():
			labels.append(_palace_text(Palace.FIRST_REGION + area))
	labels.append(%MapBack.text if regions or ordinary else %LeaveRoom.text)
	%PalaceServices.present(labels)
	_room_page("", %PalaceServices)
	if regions:
		return
	if ordinary:
		%PalaceServices.get_child(Palace.Audience.PRIVATEER).disabled = palace.home() != palace.owner
	else:
		for i in range(1, opening.palace_labels.size()):
			%PalaceServices.get_child(i).disabled = not palace.allowed(i)
	%PalaceServices.get_child(0).grab_focus()


func _palace_selection(index: int) -> void:
	if visit_result.has("palace_regions"):
		if index == %PalaceServices.get_child_count() - 1:
			visit_result.erase("palace_regions")
			_palace_reply([454])
		else:
			_palace_report(index)
	elif visit_result.get("audience_services", false):
		if index < opening.audience_labels.size():
			_ordinary_audience(index)
		else:
			visit_result.audience_services = false
			_show_palace_menu()
	elif index == opening.palace_labels.size():
		_finish_visit()
	elif index == 0:
		%PalaceServices.hide()
		%Speech.show()
		%Next.show()
		get_viewport().gui_release_focus()
		page_index = visit_result.messages.size()
		if not session.begin_audience(visit_result, opening):
			_close_dialogue()
		elif visit_result.has("choice_pending"):
			_show_choice()
		elif visit_result.has("duel_opponent"):
			_open_duel()
		elif page_index < visit_result.messages.size():
			_show_page()
		else:
			_show_palace_menu()
	elif palace.allowed(index):
		match index:
			Palace.Service.OATH:
				_palace_reply([458], PalaceQuestion.OATH)
			Palace.Service.FUNDS:
				var grant := palace.funds()
				_palace_reply([_palace_text(462) % grant.amount, 463] if grant.has("amount") else [grant.message])
			Palace.Service.SHIP:
				var offer := palace.ship_offer()
				if not offer.has("type_id"):
					_palace_reply([offer.message])
					return
				%NewName.text = palace.world.ship_types[offer.type_id].type_name
				_palace_reply([_palace_text(464) % %NewName.text, 555])


enum PalaceQuestion { OATH, APPLY, PAY }


func _palace_text(id: int) -> String:
	var speech := opening.page(id, opening.service_messages)
	if id in [443, 449, 453, 458, 870, 876]:
		speech = speech % Palace.Records.display_name([3, palace.captain, 13], palace.story)
	return speech


func _palace_reply(pages: Array, question := -1) -> void:
	%PalaceServices.hide()
	%RoyalShip.hide()
	%Speech.show()
	get_viewport().gui_release_focus()
	visit_result.palace_pages = pages
	if question >= 0:
		visit_result.palace_question = question
	_next_palace_page()


func _next_palace_page() -> void:
	if visit_result.palace_pages.is_empty():
		visit_result.erase("palace_pages")
		if visit_result.palace_admitted:
			_show_palace_menu()
		else:
			_finish_visit()
		return
	var page = visit_result.palace_pages.pop_front()
	var speech: String = page if page is String else _palace_text(page)
	%Dialogue.show_page(facility, {"active": 0, "faces": {}}, speech)
	%Next.show()
	if page is int and page == 555:
		visit_result.erase("palace_pages")
		%Next.hide()
		%RoyalShip.show()
		%NewName.grab_focus()
	elif visit_result.palace_pages.is_empty() and visit_result.has("palace_question"):
		visit_result.erase("palace_pages")
		_show_choice()


func _name_royal_ship() -> void:
	if %RoyalShip.visible and palace.accept_ship(%NewName.text):
		_palace_reply([552, 463])


func _ordinary_audience(index: int) -> void:
	if index == Palace.Audience.REPORT:
		visit_result.palace_regions = true
		_palace_reply([453, _palace_text(883) % palace.allies().size()])
		return
	var request := palace.permit(index)
	if request.is_empty():
		return
	if request.has("message"):
		_palace_reply([866, request.message] if request.message in [867, 868] else [request.message])
	elif index == Palace.Audience.PRIVATEER:
		_palace_reply([866, 869, 870, palace.issue(index)])
	else:
		var pages := [873]
		if int(visit_result.month_index) % 6 < 3:
			pages.append(874)
		pages.append(875)
		_palace_reply(pages, PalaceQuestion.APPLY)


func _answer_palace(accepted: bool) -> void:
	var question: int = visit_result.palace_question
	visit_result.erase("palace_question")
	if question == PalaceQuestion.OATH:
		_palace_reply([460 if accepted and palace.pledge() else 459])
	elif not accepted:
		_show_palace_menu()
	elif question == PalaceQuestion.APPLY:
		var request := palace.permit(Palace.Audience.TAX)
		if request.get("units", 0):
			_palace_reply([869, 876, _palace_text(877) % request.units], PalaceQuestion.PAY)
		else:
			_palace_reply([869, 876, palace.issue(Palace.Audience.TAX)])
	else:
		_palace_reply([palace.issue(Palace.Audience.TAX)])


func _palace_report(area: int) -> void:
	var report := palace.report(area)
	var region := _palace_text(Palace.FIRST_REGION + area)
	var pages := []
	var rows: Array = report.rows
	# Leave room for a heading and three rows at the minimum viewport.
	for offset in range(0, rows.size(), 3):
		var lines := PackedStringArray([region])
		for row in rows.slice(offset, offset + 3):
			lines.append(%PalaceServices.get_meta("country_report") % row)
		pages.append("\n".join(lines))
	var summary := region + _palace_text(report.message).replace("%u", "%d")
	pages.append(summary % report.income if report.has("income") else summary)
	_palace_reply(pages)


func _show_choice() -> void:
	if visit_result.has("prompt_messages"):
		_show_records(visit_result.prompt_layout, visit_result.prompt_messages)
		%Speech.show()
	%Next.hide()
	%DialogueChoice.show()
	var options: PackedStringArray = visit_result.get("option_labels", PackedStringArray())
	%DialogueChoice.get_node("Yes").visible = options.is_empty()
	%DialogueChoice.get_node("No").visible = options.is_empty()
	%ScenarioOptions.present(options)
	if options.is_empty():
		%DialogueChoice.get_node("Yes").grab_focus()


func _answer(value: Variant) -> void:
	if not visit_result.has("choice_pending") and not visit_result.has("lesson") and not visit_result.has("palace_question"):
		return
	%ScenarioOptions.hide()
	%DialogueChoice.hide()
	%Next.show()
	if visit_result.has("palace_question"):
		_answer_palace(value)
		return
	if visit_result.has("lesson"):
		_answer_lesson(value)
		return
	visit_result.answer = value
	page_index -= 1
	_advance_dialogue()


func _open_duel() -> void:
	var opponent := int(visit_result.duel_opponent)
	visit_result.erase("duel_opponent")
	if $DuelPanel.begin(visit_result.protagonist_id, opponent, visit_result.story):
		%Dialogue.hide()
	else:
		push_error("Prepare the combat materials with tools/import_combat.py.")
		_close_dialogue()


func _finish_duel(balance: int) -> void:
	visit_result.duel_balance = balance
	page_index -= 1 # A duel yields without appending a dialogue page.
	%Dialogue.show()
	get_viewport().gui_release_focus()
	_advance_dialogue()


func _show_dock_menu(focus: Button) -> void:
	var greet: bool = visit_result.summons.is_empty() and not visit_result.common_event and not visit_result.route_event
	%Depart.disabled = not visit_result.story.has("flagship") or not visit_result.story.has("crew")
	%Supply.disabled = not visit_result.story.has("flagship")
	%Shipyard.visible = session.load_port_world() and Market.is_capital(session.port_ocean.world, session.port_ocean.harbor(state.port_id))
	%Shipyard.disabled = %Supply.disabled
	_room_page(opening.dock_greeting if greet else "", %DockServices)
	focus.grab_focus()


func _open_supplies() -> void:
	if not %Supply.is_visible_in_tree() or %Supply.disabled:
		return
	if %DockSupplies.begin(visit_result.story, state.port_id, opening.service_messages, opening.supply_labels):
		confirming_departure = false
		%DockServices.hide()
		%Dialogue.show_page(facility, {"active": -1, "faces": {}}, "")
		%Speech.hide()


func _begin_shop(panel: Control, commands: CommandStrip) -> void:
	# Keep the same offers, stock and pending ledger until the player leaves.
	shop_panel = panel
	shop_commands = commands
	_show_shop_menu()


func _show_shop_menu() -> void:
	if shop_panel == %ShipyardPanel and visit_result.story.get("yard_refused", false):
		_finish_visit()
		return
	shop_panel.hide()
	var labels := PackedStringArray()
	for i in shop_commands.item_count:
		labels.append(shop_commands.get_item_text(i))
	labels.append(%LeaveRoom.text)
	%ShopServices.present(labels)
	var focus: int = shop_commands.selected
	for i in shop_commands.item_count:
		%ShopServices.get_child(i).disabled = shop_commands.is_item_disabled(i)
		if i == focus and shop_commands.is_item_disabled(i):
			focus = shop_commands.item_count
	_room_page("", %ShopServices)
	%ShopServices.get_child(focus).grab_focus()


func _speaker_page(speaker: Dictionary, text: String, labels: PackedStringArray,
		actions: Array[Callable], cancel: Callable, panel: Control) -> void:
	reply_panel = panel
	reply_actions = actions
	reply_cancel = cancel
	panel.hide()
	%ShopServices.present(labels)
	_room_page(text, %ShopServices, speaker)


func _show_ledger(panel: Control) -> void:
	%ShopServices.hide()
	%Dialogue.show_page(facility, {"active": -1, "faces": {}}, "")
	%Speech.hide()
	%Next.hide()
	panel.show()


func _answer_speaker(action: Callable) -> void:
	_show_ledger(reply_panel)
	reply_panel = null
	reply_actions = []
	reply_cancel = Callable()
	action.call()


func _shop_selection(index: int) -> void:
	if reply_panel:
		_answer_speaker(reply_actions[index])
		return
	if index == shop_commands.item_count:
		_finish_visit()
		return
	if shop_commands.is_item_disabled(index):
		return
	_show_ledger(shop_panel)
	shop_commands.select(index)
	shop_commands.focus_selection()
	shop_commands.item_selected.emit(index)
	if shop_panel == %PortCounter:
		%PortCounter.focus_order()


func _open_dock_storage() -> void:
	if not %Shipyard.is_visible_in_tree() or %Shipyard.disabled:
		return
	if %DockStorage.begin(visit_result.story, session.port_ocean.world, state.port_id, opening.storage_labels, opening.service_messages):
		confirming_departure = false
		%DockServices.hide()
		%Dialogue.show_page(facility, {"active": -1, "faces": {}}, "")
		%Speech.hide()


func _depart() -> void:
	if not %Depart.is_visible_in_tree() or %Depart.disabled:
		return
	var pending: Dictionary = visit_result.story
	if not confirming_departure:
		var message := preload("res://src/voyage.gd").departure_message(pending)
		var prompt := opening.departure_prompt(message, pending)
		_room_page(prompt, %DockServices)
		confirming_departure = message in [58, 60, 61]
		return
	var ocean := preload("res://src/voyage.gd").new()
	if ocean.load_world() and ocean.start(pending, state.port_id):
		var before: int = pending.time % session.PERIODS_PER_DAY
		session.finish_visit(visit_result)
		if int(pending.time) % session.PERIODS_PER_DAY < before:
			# finish_visit already advanced the port economy through midnight.
			ocean.finish_sea_day(pending)
			pending.voyage.day_event_pending = true
		ocean.update_weather(pending, session.PERIODS_PER_DAY, true)
		get_tree().change_scene_to_file("res://src/sailing.tscn")


func _finish_visit() -> void:
	if visit_result.has("story"):
		session.finish_visit(visit_result)
	_close_dialogue()


func _close_dialogue() -> void:
	session.play_port_music(city_index)
	visit_result = {}
	%RoomTopic.hide()
	%Companion.hide()
	%RoomInterview.hide()
	_edit_donation(false)
	%RoomAction.disabled = false
	%RoomServices.hide()
	%ShopServices.hide()
	shop_panel = null
	shop_commands = null
	%GuildServices.hide()
	%PalaceServices.hide()
	%RoyalShip.hide()
	palace = null
	%RecruitPanel.hide()
	%Exchange.hide()
	%ShipyardPanel.hide()
	%DockStorage.hide()
	%PortCounter.hide()
	%DiscoveryPatron.hide()
	%Cartography.hide()
	%DialogueChoice.hide()
	confirming_departure = false
	%DockServices.hide()
	%Speech.show()
	%Next.show()
	%Dialogue.hide()
	$Bar/Row/MenuButton.disabled = false
	get_viewport().gui_release_focus()
	_refresh_street()


# MAIN 0x222E0..0x22385 selects two adjacent 24-cell blocks on each axis.
const MAP_BLOCK := 24


func _open_port_map() -> void:
	$Menu/Panel.hide()
	%PortMap.show()
	%MapTitle.text = city_name
	%MapBack.grab_focus()
	%MapArea.queue_redraw()


func _draw_port_map() -> void:
	var area: Control = %MapArea
	var extent := Vector2i.ONE * MAP_BLOCK * 2
	var limit := Vector2i(state.rows[0].length(), state.rows.size()) - extent
	var origin := (Vector2(state.cell) / MAP_BLOCK - Vector2.ONE * 0.5).floor()
	var start := (Vector2i(origin) * MAP_BLOCK).clamp(Vector2i.ZERO, limit)
	var view := Rect2i(start, extent)
	var scale_xy := area.size / Vector2(extent)
	area.draw_texture_rect_region(terrain, Rect2(Vector2.ZERO, area.size), Rect2(start * tile_size, extent * tile_size))
	var legend := PackedStringArray()
	var font := area.get_theme_font("font")
	for place in opening.facilities:
		var door: Dictionary = opening.facilities[place]
		var cell := Vector2i(door.cell[0], door.cell[1])
		# MAIN 0x223C4 omits the manor even when the door is in view.
		if int(door.dispatch[1]) == 7 or not view.has_point(cell):
			continue
		var number := str(legend.size() + 1)
		legend.append("%s  %s" % [number, _facility_label(place)])
		var point := (Vector2(cell - start) + Vector2.ONE) * scale_xy
		var center := (point - Vector2(0, 10)).clamp(Vector2.ONE * 10, area.size - Vector2.ONE * 10)
		area.draw_circle(center, 10, Color("#f6d490"))
		area.draw_circle(center, 9, Color("#142e3c"))
		area.draw_string(font, center + Vector2(-10, 5), number, HORIZONTAL_ALIGNMENT_CENTER, 20, 13)
	var player := (Vector2(state.cell - start) + Vector2.ONE) * scale_xy
	area.draw_circle(player, 6, Color.WHITE)
	area.draw_circle(player, 4, Color("#c82b1b"))
	%MapLegend.text = "\n".join(legend)


func _update_instruments() -> void:
	# Keep the street labels from showing through the translucent ledgers.
	if is_node_ready():
		$Bar.visible = not (%PortMap.visible or %FleetManifest.visible or %Equipment.visible
				or %GameMenu.visible or %SaveSlots.visible)


func _open_fleet(section: Manifest.Section) -> void:
	if session.load_port_world() and %FleetManifest.begin(session.story, session.port_ocean.world, opening, section):
		menu.hide()


func _refresh_commands() -> void:
	# MENU.DAT groups 26 and 27 remain accessible separately in port.
	var has_ship: bool = session.story.has("flagship")
	%Management.disabled = not has_ship
	%FleetCommand.disabled = not has_ship
	%ReplayEnding.visible = opening != null and FileAccess.file_exists(session.ending_checkpoint(save_path))
	_fit_street_menu()


func _fit_street_menu() -> void:
	if not menu.visible:
		return
	# Optional ending and legacy commands must fit below the port readings.
	var actions: GridContainer = $Menu/Panel/Actions
	actions.columns = 1
	var upper := maxf($Bar/Harbor.get_rect().end.y, $Bar/Calendar.get_rect().end.y)
	var bottom := size.y - menu.get_theme_constant("margin_bottom")
	if $Menu/Panel.get_combined_minimum_size().y > bottom - upper:
		actions.columns = 2


func _toggle_menu() -> void:
	if state == null or %Dialogue.visible or $DuelPanel.visible or %Equipment.visible or %FleetManifest.visible or %SaveSlots.visible or %GameMenu.visible:
		return
	if %PortMap.visible:
		%PortMap.hide()
		$Menu/Panel.show()
		%LocalMap.grab_focus()
		return
	menu.visible = not menu.visible
	$Bar/Row/MenuButton.disabled = menu.visible
	if menu.visible:
		%Status.hide()
		_refresh_commands()
		(%Information if opening else %Resume).grab_focus()
	else:
		get_viewport().gui_release_focus()
	_refresh_street()


func _input(event: InputEvent) -> void:
	if state == null:
		return
	if event is InputEventMouseMotion and not event.has_meta(&"port_pointer"):
		$Pointer.hide()
		pointer_position = event.position
	if event is InputEventJoypadButton and (event.is_action_pressed("port_click") or event.is_action_released("port_click")):
		var click := InputEventMouseButton.new()
		click.position = pointer_position
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = event.is_action_pressed("port_click")
		_show_pointer()
		get_viewport().set_input_as_handled()
		get_viewport().push_input(click, true)
		return
	if %AmountPad.visible or %SaveSlots.visible or %GameMenu.visible:
		return
	if reply_panel:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			_answer_speaker(reply_cancel)
		return
	if %FleetManifest.visible:
		if event.is_action_pressed("ui_cancel"):
			if %FleetManifest.popup_open():
				return
			get_viewport().set_input_as_handled()
			%FleetManifest.close()
		return
	if %Equipment.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			%Equipment.close()
		return
	if %PortCounter.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			%PortCounter.close()
		return
	if %DiscoveryPatron.visible or %Cartography.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			(%DiscoveryPatron if %DiscoveryPatron.visible else %Cartography).close()
		return
	if %ShipyardPanel.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			%ShipyardPanel.close()
		return
	if %DockStorage.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			%DockStorage.close()
		return
	if %Exchange.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			%Exchange.back()
		return
	if %RecruitPanel.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			_leave_recruit_panel()
		return
	if %DockSupplies.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			%DockSupplies.close()
		return
	if $DuelPanel.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			$DuelPanel.hide()
			_close_dialogue()
		return
	if %RoyalShip.visible:
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			_show_palace_menu()
		return
	if (%Dialogue.services or %DialogueChoice.visible) and event.is_action("ui_accept"):
		return # Let the focused service menu button handle confirmation.
	if %Dialogue.visible and (event.is_action_pressed("ui_accept") or event.is_action_pressed("ui_cancel")):
		get_viewport().set_input_as_handled()
		if %GuildServices.visible:
			_guild_selection(%GuildServices.get_child_count() - 1)
		elif %PalaceServices.visible:
			_palace_selection(%PalaceServices.get_child_count() - 1)
		elif %RoomServices.visible:
			_leave_room()
		elif %DockServices.visible or %ShopServices.visible:
			_finish_visit()
		elif event.is_action_pressed("ui_cancel"):
			if visit_result.has("lesson") or visit_result.has("palace_question"):
				_answer(false)
			elif visit_result.has("palace_pages"):
				_next_palace_page()
			elif visit_result.has("entry_pages") or (facility in ["shipyard", "tavern"] and visit_result.has("warning_country")):
				_finish_visit()
			else:
				_close_dialogue()
		else:
			_advance_dialogue()
	elif not menu.visible and not %Dialogue.visible and %Enter.visible and event.is_action_pressed("ui_accept"):
		get_viewport().set_input_as_handled()
		_enter_facility()
	elif event is InputEventJoypadMotion and event.is_action("port_context"):
		var trigger := Vector2i(event.device, event.axis)
		if event.is_action_pressed("port_context"):
			if not held_triggers.has(trigger):
				held_triggers[trigger] = true
				_toggle_menu()
		else:
			held_triggers.erase(trigger)
		get_viewport().set_input_as_handled()
	elif (event.is_action_pressed("ui_cancel") or event.is_action_pressed("port_context")
			or (not menu.visible and event.is_action_pressed("ui_accept"))):
		get_viewport().set_input_as_handled()
		_toggle_menu()


func _show_pointer() -> void:
	$Pointer.position = pointer_position
	$Pointer.show()


func _physics_process(delta: float) -> void:
	if state == null:
		return
	var stick := Input.get_vector("pointer_left", "pointer_right", "pointer_up", "pointer_down")
	if stick != Vector2.ZERO:
		# MAIN 0x2581E scales by 2 * (level + 2). The midpoint retains the configured speed.
		var gain: float = (session.pointer_level + 2) / 4.0
		pointer_position = (pointer_position + stick * pointer_speed * gain * delta).clamp(Vector2.ZERO, size - Vector2.ONE)
		var motion := InputEventMouseMotion.new()
		motion.set_meta(&"port_pointer", true)
		motion.position = pointer_position
		get_viewport().push_input(motion, true)
		_show_pointer()
	if menu.visible or %Dialogue.visible or $DuelPanel.visible or %Equipment.visible or %FleetManifest.visible or %SaveSlots.visible or %GameMenu.visible:
		return
	remaining = maxf(0, remaining - delta)
	if is_zero_approx(remaining):
		remaining = 0.0
		var axis := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
		if axis != Vector2.ZERO:
			var direction := Vector2i(Vector2.RIGHT.rotated(snappedf(axis.angle(), PI / 4)).round())
			previous = state.cell
			if state.step(direction):
				step_time = Vector2(direction).length() / tiles_per_second
				remaining = step_time
				pose = 1 - pose
				_refresh_street()
	queue_redraw()


func _draw() -> void:
	if not state:
		return
	var anchor := Vector2(state.cell)
	if remaining > 0 and session.display_effects:
		anchor = Vector2(previous).lerp(anchor, 1.0 - remaining / step_time)
	var world := (anchor * tile_size).round()
	var limit := (terrain.get_size() - size).max(Vector2.ZERO)
	var follow := (world + Vector2.ONE * tile_size - size / 2).round().clamp(Vector2.ZERO, limit)
	var step := Vector2(horizontal_camera_step_pixels, vertical_camera_step_pixels)
	var camera := follow.snapped(step).clamp(Vector2.ZERO, limit)
	draw_texture_rect_region(terrain, Rect2(Vector2.ZERO, size), Rect2(camera, size))
	var side := actor.get_height()
	var frame := PortState.FACINGS.find(state.facing) * 2 + pose
	draw_texture_rect_region(actor, Rect2(world - follow, Vector2(side, side)), Rect2(frame * side, 0, side, side))
