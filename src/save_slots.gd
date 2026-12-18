extends CenterContainer

signal closed
signal saved
signal loaded

const Language := preload("res://src/game_language.gd")
const Voyage := preload("res://src/voyage.gd")
const SHARED_BASE := "native-save-library-v1.json"
const SLOT_COUNT := 99
const PAGE_SIZE := 10
const PAGE_COUNT := ceili(float(SLOT_COUNT) / PAGE_SIZE)
const MAX_PREVIEW_PERIOD := 1 << 32

var base_path: String
var writing: bool
var legacy_view: bool
var legacy_paths := PackedStringArray()
var page := 0
var overwrite_slot := -1
var buttons: Array[Button] = []
var port_names := {}
var captain_names := {}
@onready var session := get_node("/root/GameSession")


static func path_for(base: String, slot: int) -> String:
	return base if slot == 0 else "%s-slot-%d.json" % [base.get_basename(), slot + 1]


static func _first_occupied(base: String) -> int:
	for slot in SLOT_COUNT:
		if FileAccess.file_exists(path_for(base, slot)):
			return slot
	return -1


func _ready() -> void:
	%Back.pressed.connect(_back)
	%Overwrite.pressed.connect(_write)
	%PreviousPage.pressed.connect(_change_page.bind(-1))
	%NextPage.pressed.connect(_change_page.bind(1))
	%Library.pressed.connect(_toggle_library)
	for index in PAGE_SIZE:
		var choice := Button.new()
		choice.name = "Slot%d" % (index + 1)
		choice.alignment = HORIZONTAL_ALIGNMENT_LEFT
		choice.clip_text = true
		choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choice.add_theme_font_override("font", %Slots.get_theme_font("font"))
		choice.add_theme_color_override("font_disabled_color", %Slots.get_theme_color("font_disabled_color"))
		choice.add_theme_stylebox_override("disabled", %Slots.get_theme_stylebox("disabled"))
		choice.custom_minimum_size.y = %Slots.get_meta("row_height")
		choice.pressed.connect(_choose.bind(index))
		%Slots.add_child(choice)
		buttons.append(choice)


func present(save_mode: bool) -> void:
	base_path = session.save_directory.path_join(SHARED_BASE)
	writing = save_mode
	legacy_paths = PackedStringArray() if writing else _find_legacy_saves()
	var first := _first_occupied(base_path) if not writing else 0
	legacy_view = first < 0 and not legacy_paths.is_empty()
	@warning_ignore("integer_division")
	page = maxi(0, first) / PAGE_SIZE
	show()
	_list_slots()


func _find_legacy_saves() -> PackedStringArray:
	var files := {}
	for filename in DirAccess.get_files_at(session.save_directory):
		files[filename] = true
	var result := PackedStringArray()
	for id: String in session.ROUTES:
		var legacy_base: String = session.default_save_path(id)
		for slot in SLOT_COUNT:
			var path := path_for(legacy_base, slot)
			if files.has(path.get_file()):
				result.append(path)
	return result


func _toggle_library() -> void:
	legacy_view = not legacy_view
	@warning_ignore("integer_division")
	page = 0 if legacy_view else maxi(0, _first_occupied(base_path)) / PAGE_SIZE
	_list_slots()


func _slot_path(slot: int) -> String:
	return legacy_paths[slot] if legacy_view else path_for(base_path, slot)


func _page_count() -> int:
	return ceili(float(legacy_paths.size()) / PAGE_SIZE) if legacy_view else PAGE_COUNT


func _change_page(offset: int) -> void:
	page = clampi(page + offset, 0, _page_count() - 1)
	_list_slots()
	# Keep the button focused so a player can turn several pages in order.
	var direction: Button = %PreviousPage if offset < 0 else %NextPage
	if not direction.disabled:
		direction.grab_focus()


func _list_slots(note := "", focus_slot := -1) -> void:
	overwrite_slot = -1
	%Slots.show()
	%Pages.show()
	%Overwrite.hide()
	%Heading.text = get_meta("save_heading" if writing else "legacy_heading" if legacy_view else "load_heading")
	%Library.visible = not legacy_paths.is_empty()
	%Library.text = get_meta("shared_library" if legacy_view else "legacy_library")
	%PageNumber.text = %PageNumber.get_meta("format") % [page + 1, _page_count()]
	%PreviousPage.disabled = page == 0
	%NextPage.disabled = page == _page_count() - 1
	%Notice.text = note
	%Notice.visible = not note.is_empty()
	var first: Button
	for index in PAGE_SIZE:
		var slot := page * PAGE_SIZE + index
		var choice := buttons[index]
		choice.visible = slot < (legacy_paths.size() if legacy_view else SLOT_COUNT)
		if not choice.visible:
			continue
		var path := _slot_path(slot)
		var summary := _preview(path)
		if summary.is_empty():
			summary = get_meta("unreadable") if FileAccess.file_exists(path) else get_meta("empty")
			choice.disabled = not writing
		else:
			choice.disabled = false
		choice.text = get_meta("legacy_slot" if legacy_view else "slot") % [slot + 1, summary]
		if not choice.disabled and (first == null or slot == focus_slot):
			first = choice
	if first:
		first.grab_focus()
	elif not %NextPage.disabled:
		%NextPage.grab_focus()
	elif not %PreviousPage.disabled:
		%PreviousPage.grab_focus()
	else:
		%Back.grab_focus()


func _preview(path: String) -> String:
	var document: Dictionary = session.read_save(path)
	if not document.get("story") is Dictionary or not document.get("position") is Dictionary:
		return ""
	var story: Dictionary = document.story
	var time = story.get("time")
	if not session.ScenarioEvent._in_range(time, 1 << 53):
		return ""
	var place: String
	if story.get("voyage") is Dictionary:
		place = get_meta("at_sea")
	else:
		var port = document.position.get("port")
		if not port is String or not port.is_valid_filename() or port.begins_with("."):
			return ""
		place = _port_name(port, story)
	var captain := _captain_name(document.route, story)
	if captain.is_empty():
		return ""
	if int(time) >= MAX_PREVIEW_PERIOD:
		return "%s　%s" % [captain, place]
	var date := Voyage.date_at(int(time), session.PERIODS_PER_DAY)
	var hour := floori(float(int(time) % session.PERIODS_PER_DAY) / session.PERIODS_PER_HOUR)
	return get_meta("summary") % [date.year, date.month, date.day, captain, place, hour,
			(int(time) % session.PERIODS_PER_HOUR) * 20]


func _captain_name(id: String, story: Dictionary) -> String:
	var people = story.get("people", {})
	if not people is Dictionary:
		return ""
	var sailor = people.get(str(session.ROUTES[id].protagonist_id), {})
	if not sailor is Dictionary:
		return ""
	if not captain_names.has(id):
		var path: String = session.opening_directory(id) + "opening.json"
		var opening = Language.read(path) if FileAccess.file_exists(path) else null
		var fallback: Dictionary = get_meta("captains")
		if not opening is Dictionary:
			opening = {}
		captain_names[id] = {"name": opening.get("given_name", fallback[id]), "surname": opening.get("surname", "")}
	var defaults: Dictionary = captain_names[id]
	if not sailor.has("name") and not sailor.has("surname"):
		return defaults.name
	var given = sailor.get("name", defaults.name)
	var surname = sailor.get("surname", defaults.surname)
	if not given is String or not surname is String:
		return ""
	return (given + " " + surname).strip_edges()


func _port_name(port: String, story: Dictionary) -> String:
	if not port_names.has(port):
		var path := "res://assets/generated/ports/%s/port.json" % port
		var data = Language.read(path) if FileAccess.file_exists(path) else null
		port_names[port] = [str(int(data.get("index", -1))), data.get("name", port)] if data is Dictionary else ["", port]
	var record: Array = port_names[port]
	var names = story.get("port_names", {})
	return str(names.get(record[0], record[1])) if names is Dictionary else str(record[1])


func _choose(index: int) -> void:
	var slot := page * PAGE_SIZE + index
	if not visible or overwrite_slot >= 0 or not buttons[index].visible or buttons[index].disabled:
		return
	if writing:
		overwrite_slot = slot
		_write()
		return
	if session.load_saved_game(_slot_path(slot)):
		hide()
		loaded.emit()
	else:
		_list_slots(get_meta("load_error"), slot)


func _write() -> void:
	if not visible or not writing or overwrite_slot < 0:
		return
	var slot := overwrite_slot
	var path := path_for(base_path, slot)
	if not %Overwrite.visible and FileAccess.file_exists(path):
		%Slots.hide()
		%Pages.hide()
		%Overwrite.show()
		%Notice.text = get_meta("confirm_overwrite") % (slot + 1) + "\n" + buttons[slot % PAGE_SIZE].text
		%Notice.show()
		%Back.grab_focus()
		return
	if session.save_to(path):
		hide()
		saved.emit()
	else:
		_list_slots(get_meta("save_error"), slot)


func _back() -> void:
	if overwrite_slot >= 0:
		_list_slots("", overwrite_slot)
	else:
		hide()
		closed.emit()


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_back()
