extends Container

signal item_selected(index: int)

var selected := -1
var item_count: int:
	get:
		return get_child_count()


# Keep native keyboard and controller repeat. HFlowContainer's geometric
# search can otherwise cross rows, stop on disabled buttons or leave the room.
static func link_rows(flow: Container, back: Button = null, below: Control = null) -> void:
	var buttons: Array[Button] = []
	if flow.visible:
		for button: Button in flow.get_children():
			button.focus_mode = FOCUS_NONE if button.disabled else FOCUS_ALL
			if button.visible and not button.disabled:
				buttons.append(button)
	if back:
		buttons.append(back)
	for i in buttons.size():
		var button := buttons[i]
		var above: Control = button
		var under: Control = below if below else button
		if button != back:
			above = _adjacent(button, buttons, -1, above)
			under = _adjacent(button, buttons, 1, under)
		link(button, buttons[maxi(0, i - 1)], buttons[mini(buttons.size() - 1, i + 1)], above, under)


static func _adjacent(button: Button, buttons: Array[Button], direction: int, fallback: Control) -> Control:
	var closest := Vector2(INF, INF)
	var center := button.get_rect().get_center()
	for other in buttons:
		if other.get_parent() != button.get_parent():
			continue
		var offset := other.get_rect().get_center() - center
		var distance := Vector2(offset.y * direction, absf(offset.x))
		if distance.x > 0 and distance < closest:
			closest = distance
			fallback = other
	return fallback


static func link(control: Control, left: Control, right: Control, above: Control, below: Control) -> void:
	control.focus_neighbor_left = control.get_path_to(left)
	control.focus_neighbor_right = control.get_path_to(right)
	control.focus_neighbor_top = control.get_path_to(above)
	control.focus_neighbor_bottom = control.get_path_to(below)
	control.focus_previous = control.focus_neighbor_left
	control.focus_next = control.focus_neighbor_right


func clear() -> void:
	for button in get_children():
		remove_child(button)
		button.queue_free()
	selected = -1


func add_item(caption: String, id := -1) -> void:
	var index := item_count
	var button := Button.new()
	button.text = caption
	button.toggle_mode = true
	button.set_meta("id", index if id < 0 else id)
	button.add_theme_font_override("font", get_theme_font("font"))
	button.pressed.connect(_picked.bind(index))
	add_child(button)
	if selected < 0:
		select(index)


func select(index: int) -> void:
	selected = index
	for i in item_count:
		get_child(i).set_pressed_no_signal(i == index)


func _picked(index: int) -> void:
	select(index)
	item_selected.emit(index)


func focus_selection() -> void:
	if selected >= 0 and not is_item_disabled(selected):
		get_child(selected).grab_focus()
	else:
		for button: Button in get_children():
			if not button.disabled:
				button.grab_focus()
				return


func get_selected_id() -> int:
	return -1 if selected < 0 else get_child(selected).get_meta("id")


func get_item_index(id: int) -> int:
	for i in item_count:
		if get_child(i).get_meta("id") == id:
			return i
	return -1


func get_item_text(index: int) -> String:
	return get_child(index).text


func set_item_text(index: int, caption: String) -> void:
	get_child(index).text = caption


func set_item_disabled(index: int, disabled: bool) -> void:
	get_child(index).disabled = disabled


func is_item_disabled(index: int) -> bool:
	return get_child(index).disabled
