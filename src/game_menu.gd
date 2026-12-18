extends CenterContainer

signal closed
signal settings_changed

@onready var session := get_node("/root/GameSession")
var library: Control


func _ready() -> void:
	%Settings.pressed.connect(func():
		$Commands.hide()
		$SettingsPanel.present())
	$SettingsPanel.closed.connect(func():
		$Commands.show()
		%Settings.grab_focus()
		settings_changed.emit())
	%Save.pressed.connect(_slots.bind(true))
	%Load.pressed.connect(_slots.bind(false))
	%End.pressed.connect(func():
		$Commands.hide()
		$Confirm.show()
		%Cancel.grab_focus())
	%Title.pressed.connect(session.end_game)
	%Quit.pressed.connect(session.quit_game)
	%Cancel.pressed.connect(_back)
	%Back.pressed.connect(_back)


func present(slots: Control) -> void:
	library = slots
	$Commands.show()
	$Confirm.hide()
	show()
	%Settings.grab_focus()


func _slots(writing: bool) -> void:
	$Commands.hide()
	library.present(writing)


func resume() -> void:
	$Commands.show()
	(%Save if library.writing else %Load).grab_focus()


func _back() -> void:
	if $Confirm.visible:
		$Confirm.hide()
		$Commands.show()
		%End.grab_focus()
	else:
		hide()
		closed.emit()


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and ($Commands.visible or $Confirm.visible) and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_back()
