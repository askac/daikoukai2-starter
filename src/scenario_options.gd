extends Container

signal selected(index: int)

const CommandStrip := preload("res://src/ui/command_strip.gd")


func _ready() -> void:
	if is_class("HFlowContainer"):
		sort_children.connect(CommandStrip.link_rows.bind(self))


func present(labels: PackedStringArray) -> void:
	for previous in get_children():
		remove_child(previous)
		previous.queue_free()
	visible = not labels.is_empty()
	for i in labels.size():
		var button := Button.new()
		button.text = labels[i]
		if is_class("HFlowContainer"):
			button.size_flags_horizontal = SIZE_EXPAND_FILL
			button.custom_minimum_size = Vector2(get_theme_font_size("font_size") * 4, custom_minimum_size.y)
			button.add_theme_font_override("font", get_theme_font("font"))
		add_child(button)
		button.pressed.connect(selected.emit.bind(i))
	if visible:
		get_child(0).grab_focus()
