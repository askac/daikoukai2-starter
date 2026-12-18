extends HBoxContainer

signal selected(index: int)


func present(labels: PackedStringArray) -> void:
	for previous in get_children():
		remove_child(previous)
		previous.queue_free()
	visible = not labels.is_empty()
	for i in labels.size():
		var button := Button.new()
		button.text = labels[i]
		add_child(button)
		button.pressed.connect(selected.emit.bind(i))
	if visible:
		get_child(0).grab_focus()
