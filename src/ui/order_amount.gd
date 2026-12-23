extends SpinBox

var action: Button
var maximum: Button
var previous: Callable
var keypad: Button


func set_limit(limit: int) -> void:
	set_block_signals(true)
	min_value = mini(1, limit)
	max_value = limit
	set_block_signals(false)
	editable = limit > 0
	_update_keypad()


func setup(confirm: Button, select_maximum: Button = null, return_to := Callable()) -> void:
	action = confirm
	maximum = select_maximum
	previous = return_to
	update_on_text_changed = true
	get_line_edit().select_all_on_focus = true
	if maximum:
		maximum.pressed.connect(func():
			value = max_value
			action.grab_focus())


func add_keypad(pad: Control) -> void:
	var edit := get_line_edit()
	keypad = Button.new()
	keypad.name = "Calculator"
	edit.add_child(keypad)
	keypad.anchor_bottom = 1
	var inset := 3
	keypad.offset_left = inset
	keypad.offset_top = inset
	keypad.offset_right = inset + 26
	keypad.offset_bottom = -inset
	keypad.draw.connect(_draw_keypad)
	keypad.pressed.connect(pad.present.bind(self))
	keypad.focus_neighbor_left = keypad.get_path_to(edit)
	var field := edit.get_theme_stylebox("normal").duplicate() as StyleBox
	field.content_margin_left += keypad.offset_right
	edit.add_theme_stylebox_override("normal", field)
	edit.add_theme_stylebox_override("read_only", field)
	changed.connect(_update_keypad)
	visibility_changed.connect(_update_keypad)
	_update_keypad()


func _update_keypad() -> void:
	if keypad:
		keypad.disabled = not editable or max_value <= 0
		var next := maximum if maximum and maximum.visible else action
		keypad.focus_neighbor_right = keypad.get_path_to(next)


func _draw_keypad() -> void:
	var origin := (keypad.size / 2).floor() - Vector2(5, 6)
	var ink := keypad.get_theme_color("font_color")
	keypad.draw_rect(Rect2(origin, Vector2(10, 3)), ink)
	for row in 3:
		for column in 3:
			keypad.draw_rect(Rect2(origin + Vector2(column * 4, 5 + row * 3), Vector2(2, 2)), ink)


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not editable or not get_line_edit().has_focus():
		return
	if event.is_action_pressed("ui_up", true) or event.is_action_pressed("ui_down", true):
		value += step if event.is_action("ui_up") else -step
	elif event.is_action_pressed("ui_accept"):
		apply()
		if not action.disabled:
			action.grab_focus()
	elif keypad and not keypad.disabled and event.is_action_pressed("ui_right"):
		keypad.grab_focus()
	elif event.is_action_pressed("ui_right") and maximum and maximum.is_visible_in_tree() and not maximum.disabled:
		maximum.grab_focus()
	elif event.is_action_pressed("ui_left") and previous.is_valid():
		previous.call()
	else:
		return
	get_viewport().set_input_as_handled()
