extends Container

signal item_selected(index: int)

var selected := -1
var item_count: int:
	get:
		return get_child_count()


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
