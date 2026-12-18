extends SpinBox

var action: Button
var maximum: Button
var previous: Callable


func setup(confirm: Button, select_maximum: Button = null, return_to := Callable()) -> void:
	action = confirm
	maximum = select_maximum
	previous = return_to
	update_on_text_changed = true
	if maximum:
		maximum.pressed.connect(func():
			value = max_value
			action.grab_focus())


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not get_line_edit().has_focus():
		return
	if event.is_action_pressed("ui_up", true) or event.is_action_pressed("ui_down", true):
		value += step if event.is_action("ui_up") else -step
	elif event.is_action_pressed("ui_accept"):
		apply()
		if not action.disabled:
			action.grab_focus()
	elif event.is_action_pressed("ui_right") and maximum and maximum.is_visible_in_tree() and not maximum.disabled:
		maximum.grab_focus()
	elif event.is_action_pressed("ui_left") and previous.is_valid():
		previous.call()
	else:
		return
	get_viewport().set_input_as_handled()
