extends PanelContainer

signal closed(button: Button)

const Data := preload("res://src/player_data.gd")
const Cache := preload("res://src/steam_cache.gd")

@onready var session := get_node("/root/GameSession")
var action: String
var opener: Button
var config: ConfigFile
var busy := false
var finished := false
var restart := false
var next_import := false
var directory := ""


func _ready() -> void:
	# The compact Windows engine omits the default checkmark textures.
	var edge: int = %Saves.get_theme_font_size("font_size")
	var spacer := ImageTexture.create_from_image(Image.create_empty(edge, edge, false, Image.FORMAT_RGBA8))
	for box in %Options.get_children():
		for icon in ["checked", "unchecked", "checked_disabled", "unchecked_disabled"]:
			box.add_theme_icon_override(icon, spacer)
		box.draw.connect(_checkmark.bind(box, edge))
		box.toggled.connect(_refresh.unbind(1))
	%Cancel.pressed.connect(back)
	%Proceed.pressed.connect(_proceed)
	%Directory.dir_selected.connect(_selected)
	%Directory.canceled.connect(_unlock)


func _checkmark(box: CheckBox, edge: float) -> void:
	var start := Vector2(7, floorf((box.size.y - edge) / 2))
	var rect := Rect2(start, Vector2.ONE * edge)
	var gold := Color(0.56, 0.62, 0.67) if box.disabled else Color(1, 0.84, 0.54)
	box.draw_rect(rect, Color(0.04, 0.09, 0.14))
	box.draw_rect(rect, gold, false)
	if box.button_pressed:
		box.draw_polyline(PackedVector2Array([start + Vector2(0.18, 0.50) * edge,
				start + Vector2(0.41, 0.76) * edge, start + Vector2(0.85, 0.21) * edge]), gold, 2.0, true)


func present(mode: String, button: Button, settings: ConfigFile) -> void:
	action = mode
	opener = button
	config = settings
	finished = false
	restart = false
	next_import = false
	directory = ""
	%Heading.text = button.text
	$ToolKit.title = button.text
	%Materials.text = get_meta("cache" if mode == "clear" else "materials")
	%Template.text = get_meta("untouched" if mode == "clear" else "template")
	%Saves.text = get_meta("saves")
	%Settings.text = get_meta("settings")
	%Materials.visible = mode != "export"
	%Template.visible = mode != "import"
	%Tools.visible = mode == "clear"
	%Options.show()
	for box in %Options.get_children():
		box.set_pressed_no_signal(false)
	%Materials.set_pressed_no_signal(mode == "import")
	%Template.set_pressed_no_signal(mode == "export")
	%Cancel.text = get_meta("back")
	%Proceed.show()
	show()
	_unlock()
	(%Materials if %Materials.visible else %Template).grab_focus()


func _refresh() -> void:
	var restore: bool = action == "import" and (%Saves.button_pressed or %Settings.button_pressed)
	%Proceed.disabled = not %Options.get_children().any(func(box): return box.visible and box.button_pressed)
	%Proceed.text = get_meta("choose" if action == "export" or restore else "next")
	var hint := action + "_hint"
	if restore:
		hint = "combined_hint" if %Materials.button_pressed else "restore_hint"
	_status(get_meta(hint))


func _status(message: String) -> void:
	%Status.text = message
	%Status.tooltip_text = message


func _unlock() -> void:
	busy = false
	%Cancel.disabled = false
	for box in %Options.get_children():
		if box != %Tools:
			box.disabled = false
	%Tools.disabled = not %Tools.visible or not $ToolKit.installed($ToolKit.inventory())
	if %Tools.disabled:
		%Tools.set_pressed_no_signal(false)
	%Tools.text = get_meta("uninstalled" if %Tools.disabled else "tools")
	_refresh()
	(%Cancel if %Proceed.disabled else %Proceed).grab_focus()


func _proceed() -> void:
	if finished:
		if not directory.is_empty() and OS.shell_open(directory) != OK:
			_status(directory)
		return
	if busy:
		return
	if action == "import" and not %Settings.button_pressed and not %Saves.button_pressed:
		_open_import()
		return
	busy = true
	%Proceed.disabled = true
	%Cancel.disabled = true
	for box in %Options.get_children():
		box.disabled = true
	if action == "clear":
		_selected("")
	else:
		%Directory.title = get_meta("pick_backup" if action == "import" else "pick_export")
		%Directory.popup_centered_ratio()


func _report(data: Data) -> void:
	_unlock()
	var message: String = get_meta(data.error)
	_status(message % data.detail if not data.detail.is_empty() else message)


func _summary(data: Data) -> String:
	var lines := PackedStringArray()
	if data.caches:
		lines.append(get_meta("cache_count") % data.caches)
	if data.originals.has(Data.LOCAL_TEMPLATE):
		lines.append(%Template.text)
	if %Tools.button_pressed:
		lines.append(get_meta("tool_size") % (float($ToolKit.inventory().unpacked) / $ToolKit.MIB))
	if data.saves:
		lines.append(get_meta("save_count") % data.saves)
	if data.originals.has(session.SETTINGS_FILE) or data.writes.has(session.SETTINGS_FILE):
		lines.append(%Settings.text)
	if data.skipped:
		lines.append(get_meta("skipped") % data.skipped)
	if action == "clear":
		lines.append(get_meta("trash"))
	elif not data.originals.is_empty():
		lines.append(get_meta("replace") % data.originals.size())
	else:
		lines.append(get_meta("restore_new"))
	if action == "import" and %Materials.button_pressed:
		lines.append(get_meta("then_import"))
	elif data.restart:
		lines.append(get_meta("restart"))
	return "\n".join(lines)


func _selected(folder: String) -> void:
	_status(get_meta("checking"))
	await get_tree().process_frame
	var data := Data.new(session)
	var saves: bool = %Saves.button_pressed
	var settings: bool = %Settings.button_pressed
	match action:
		"export":
			if not data.prepare_export(%Template.button_pressed, saves, config if settings else null) \
					or not data.export_to(folder):
				_report(data)
				return
		"import":
			if not data.prepare_restore(folder, saves, settings):
				_report(data)
				return
		"clear":
			if not data.prepare_clear(%Materials.button_pressed, %Template.button_pressed, saves, settings):
				_report(data)
				return
			if data.originals.is_empty() and not %Tools.button_pressed:
				_unlock()
				_status(get_meta("nothing") if not data.skipped else get_meta("skipped") % data.skipped)
				return
	if action != "export":
		$ToolKit.set_meta("proceed", get_meta("recycle" if action == "clear" else "restore"))
		if not await $ToolKit._ask(_summary(data), "proceed", "cancel"):
			_unlock()
			return
		if action == "import":
			if not data.restore():
				_report(data)
				return
			next_import = %Materials.button_pressed
			if settings and next_import:
				session.load_settings()
		else:
			if %Tools.button_pressed and not await $ToolKit.recycle(%Status, false):
				_unlock()
				_status(get_meta("tool_error") % $ToolKit.detail)
				return
			if not data.originals.is_empty() and not data.clear():
				var removed: bool = %Tools.button_pressed
				_report(data)
				if removed:
					_status(get_meta("tools_removed") + "\n" + %Status.text)
				return
	finished = true
	busy = false
	restart = data.restart and not next_import
	directory = data.destination
	%Options.hide()
	var message: String = get_meta(action + "_done")
	if not directory.is_empty():
		if action == "import":
			message += "\n" + get_meta("backup")
		message += "\n" + directory
	if restart:
		message += "\n" + get_meta("restart")
	_status(message)
	%Proceed.visible = not directory.is_empty()
	%Proceed.disabled = false
	%Proceed.text = get_meta("open")
	%Cancel.disabled = false
	%Cancel.text = get_meta("quit" if restart else ("next" if next_import else "back"))
	%Cancel.grab_focus()


func _open_import() -> void:
	if get_tree().change_scene_to_file(Cache.SCENE) != OK:
		_status(get_meta("scene_error"))


func back() -> void:
	if busy or $ToolKit.visible:
		return
	if restart:
		session.quit_game()
	elif next_import:
		_open_import()
	else:
		hide()
		closed.emit(opener)
