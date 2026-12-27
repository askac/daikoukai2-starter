extends Control

const Language := preload("res://src/game_language.gd")
const SteamCache := preload("res://src/steam_cache.gd")
const CATALOG_PATH := SteamCache.CATALOG
const TEXT_PATH := "res://assets/generated/texts.json"
const Opening := preload("res://src/opening.gd")
const Voyage := preload("res://src/voyage.gd")

var resources: Array
var texts: Dictionary
var browser_loaded := false
var first_route: Button
var default_names := {}
var pending_route := ""
@onready var session := get_node("/root/GameSession")


func _ready() -> void:
	get_window().title = %Title.text
	if session.steam_cache.invalid or (not FileAccess.file_exists(CATALOG_PATH)
			and not FileAccess.file_exists(session.port_directory("joao") + "port.json")):
		get_tree().change_scene_to_file.call_deferred(SteamCache.SCENE)
		return
	%Title.visible = not %Artwork.visible
	%Map.visible = %Title.visible
	%Replay.visible = %Artwork.visible
	if %Map.visible:
		%Map.texture = Opening.texture(Voyage.DIRECTORY + "coast.png")
	%Artwork.finished.connect(_menu)
	%Replay.pressed.connect(_play_intro)
	%Audio.pressed.connect(_open_audio)
	%VolumePanel.closed.connect(_close_audio)
	%Exit.pressed.connect(session.quit_game)
	%Materials.pressed.connect(_open_browser)
	%LocalImport.pressed.connect(func(): get_tree().change_scene_to_file(SteamCache.SCENE))
	%Back.pressed.connect(_close_browser)
	%Listing.item_selected.connect(_on_item_selected)
	%LoadGame.pressed.connect(_choose_save)
	%ChooseCaptain.pressed.connect(_show_routes.bind(true))
	%RouteBack.pressed.connect(_show_routes.bind(false))
	%NameBack.pressed.connect(_cancel_name)
	%OriginalName.pressed.connect(_reset_name)
	%ConfirmName.pressed.connect(_confirm_name)
	for field in [%GivenName, %Surname]:
		field.text_submitted.connect(func(_value): _confirm_name())
		field.text_changed.connect(func(_value): %NameHint.text = %NameHint.get_meta("hint"))
	%SaveSlots.closed.connect(func():
		%Start.show()
		%LoadGame.grab_focus())
	%SaveSlots.loaded.connect(_enter_session)
	for route_id in session.ROUTES:
		var enter := Button.new()
		enter.name = route_id
		var port_path: String = session.port_directory(route_id) + "port.json"
		var opening_path: String = session.opening_directory(route_id) + "opening.json"
		var has_port := FileAccess.file_exists(port_path)
		var has_opening := FileAccess.file_exists(opening_path)
		var city: String = get_meta("ports")[route_id]
		if has_port:
			var port_data = Language.read(port_path)
			if port_data is Dictionary:
				city = port_data.get("name", city)
		var caption := city
		if has_opening:
			var opening = Language.read(opening_path)
			if opening is Dictionary:
				var given = opening.get("given_name")
				if given is String and not given.is_empty():
					caption = get_meta("route") % [given, city]
					if opening.get("surname") is String and not opening.surname.is_empty():
						default_names[route_id] = {"given": given, "surname": opening.surname}
		enter.text = caption
		enter.add_theme_font_override("font", %Routes.get_theme_font("font"))
		enter.add_theme_font_size_override("font_size", 13)
		enter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		enter.disabled = not has_port or (not has_opening and not session.ROUTES[route_id].has("legacy_save"))
		enter.pressed.connect(_choose_route.bind(route_id))
		enter.focus_entered.connect(%Artwork.preview.bind(route_id))
		enter.mouse_entered.connect(enter.grab_focus)
		%Routes.add_child(enter)
		if not enter.disabled and not first_route:
			first_route = enter
	if not first_route:
		%ChooseCaptain.disabled = true
		%Status.text = get_meta("prepare_materials")
	if not session.intro_seen and first_route and %Artwork.visible:
		_play_intro()
	else:
		_menu()


func _play_intro() -> void:
	session.play_music(0)
	var duration := 0.0
	if session.music_track == 0 and session.music:
		var cue: AudioStream = session.music.stream
		if cue is AudioStreamWAV:
			cue.loop_mode = AudioStreamWAV.LOOP_DISABLED
		elif cue is AudioStreamOggVorbis:
			cue.loop = false
		duration = cue.get_length()
	session.intro_seen = true
	%Start.hide()
	%Artwork.play_intro(duration)


func _menu() -> void:
	session.play_music(session.MENU_TRACK)
	%Start.show()
	_show_routes(false)


func _open_audio() -> void:
	%Start.hide()
	%VolumePanel.present(true)


func _close_audio() -> void:
	session.play_music(session.MENU_TRACK)
	%Start.show()
	%Audio.grab_focus()


func _input(event: InputEvent) -> void:
	if %NameEntry.visible:
		if %GivenName.has_ime_text() or %Surname.has_ime_text():
			return
		if event.is_action_pressed("ui_cancel"):
			get_viewport().set_input_as_handled()
			_cancel_name()
		elif event.is_action_pressed("ui_accept") and not event is InputEventKey and (%GivenName.has_focus() or %Surname.has_focus()):
			get_viewport().set_input_as_handled()
			_confirm_name()
		return
	if not %Artwork.playing or not event.is_pressed() or event.is_echo():
		return
	# OPEN 0x4CDD waits for the timer or skips the sequence on Enter or Space.
	if event.is_action_pressed("ui_accept") or event.is_action_pressed("port_click") \
			or event.is_action_pressed("port_context") \
			or event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		_menu()


func _open_browser() -> void:
	%Start.hide()
	%Browser.show()
	%Back.grab_focus()
	if browser_loaded:
		return
	if not FileAccess.file_exists(CATALOG_PATH):
		%BrowserStatus.text = get_meta("prepare_materials")
		return
	var catalog = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
	if not catalog is Dictionary or catalog.get("schema") != "daikoukai2-materials-v1":
		%BrowserStatus.text = get_meta("invalid_catalog")
		return
	resources = catalog["resources"]
	var text_document = Language.read(TEXT_PATH)
	if text_document is Dictionary:
		texts = text_document.get("banks", {})
	%BrowserStatus.text = get_meta("resource_count") % resources.size()
	for resource in resources:
		%Listing.add_item(resource["name"])
	browser_loaded = true
	print("Material browser loaded %d source resources." % resources.size())
	if not resources.is_empty():
		%Listing.select(0)
		_on_item_selected(0)


func _close_browser() -> void:
	%Browser.hide()
	%Start.show()
	%Materials.grab_focus()


func _choose_save() -> void:
	if %Artwork.playing:
		_menu()
	%Start.hide()
	%SaveSlots.present(false)


func _show_routes(selecting: bool) -> void:
	%Routes.visible = selecting
	%RouteBack.visible = selecting
	%Actions.visible = not selecting
	if selecting and first_route:
		first_route.grab_focus()
	else:
		%Artwork.present(%Artwork.MENU)
		if first_route:
			%ChooseCaptain.grab_focus()
		else:
			%LoadGame.grab_focus()


func _choose_route(route_id: String) -> void:
	if session.has_active_route(route_id) or not default_names.has(route_id):
		if session.select_route(route_id):
			_enter_session()
		return
	pending_route = route_id
	%Routes.hide()
	%RouteBack.hide()
	%Artwork.preview(route_id)
	%NameEntry.show()
	_reset_name()


func _reset_name() -> void:
	%GivenName.text = default_names[pending_route].given
	%Surname.text = default_names[pending_route].surname
	%NameHint.text = %NameHint.get_meta("hint")
	%GivenName.grab_focus()
	%GivenName.edit()
	%GivenName.select_all()


func _cancel_name() -> void:
	%NameEntry.hide()
	%Routes.show()
	%RouteBack.show()
	%Routes.get_node(pending_route).grab_focus()
	pending_route = ""


func _confirm_name() -> void:
	var defaults: Dictionary = default_names[pending_route]
	var trim := RegEx.create_from_string(r"^[\s\p{Z}]+|[\s\p{Z}]+$")
	# Names enter SNDT, printf, speaker and ending templates as plain data.
	var reserved := RegEx.create_from_string(r"[\p{Cc}\p{Zl}\p{Zp}$%{}\x{a7}]")
	var edits := {}
	for field: LineEdit in [%GivenName, %Surname]:
		var value := trim.sub(field.text, "", true)
		if value.is_empty() or reserved.search(value):
			%NameHint.text = %NameHint.get_meta("empty" if value.is_empty() else "reserved")
			field.grab_focus()
			field.edit()
			field.select_all()
			return
		var key := "given" if field == %GivenName else "surname"
		if value != defaults[key]:
			edits[key] = value
	if session.start_route(pending_route, edits.get("given", ""), edits.get("surname", "")):
		_enter_session()


func _enter_session() -> void:
	get_tree().change_scene_to_file("res://src/sailing.tscn" if session.story.has("voyage") else "res://src/port.tscn")


func _on_item_selected(index: int) -> void:
	if index < 0 or index >= resources.size():
		return
	var resource: Dictionary = resources[index]
	var view := JSON.stringify(resource, "\t")
	var bank_id: String = resource.get("text_bank", "")
	if texts.has(bank_id):
		view += "\n\n" + JSON.stringify(texts[bank_id], "\t", false)
	%Details.text = view


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return
	if %Browser.visible:
		get_viewport().set_input_as_handled()
		_close_browser()
	elif %Routes.visible:
		get_viewport().set_input_as_handled()
		_show_routes(false)
