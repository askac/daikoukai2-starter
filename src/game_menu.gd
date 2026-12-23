extends CenterContainer

signal closed
signal settings_changed

const Hints := preload("res://src/story_hints.gd")
const Voyage := preload("res://src/voyage.gd")

@onready var more_label: String = %More.text
@onready var session := get_node("/root/GameSession")
var library: Control
var ocean: Voyage


func _ready() -> void:
	%Guide.pressed.connect(_guide)
	%More.pressed.connect(func(): _details(not %Steps.visible))
	%GuideBack.pressed.connect(_back)
	%Settings.pressed.connect(func():
		$Commands.hide()
		$SettingsPanel.present())
	$SettingsPanel.closed.connect(func():
		_update_guide()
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


func present(slots: Control, chart: Voyage = null) -> void:
	library = slots
	ocean = chart
	_update_guide()
	$GuidePanel.hide()
	$Commands.show()
	$Confirm.hide()
	show()
	%Settings.grab_focus()


func _update_guide() -> void:
	%Guide.visible = session.modern_rules and get_meta("clues").has("unknown") and get_meta("steps").has("unknown")


func _guide() -> void:
	if not session.modern_rules or not %Guide.is_visible_in_tree():
		return
	var story: Dictionary = session.story
	var chart: Voyage = ocean if ocean else session.port_ocean
	if not chart and session.route == "ali" and session.load_port_world():
		chart = session.port_ocean
	var hint := Hints.next_step(session.route, session.ROUTES[session.route], story, chart.world if chart else {})
	var id: String = hint.id
	if not get_meta("clues").has(id) or not get_meta("steps").has(id):
		id = "unknown"
	%Clue.text = get_meta("clues")[id]
	%Steps.text = get_meta("steps")[id]
	if id != "unknown" and hint.has("port"):
		%Steps.text = %Steps.text % Voyage.Records.display_name([12, hint.port, 4], story)
	var progress := PackedStringArray()
	if hint.has("fame"):
		var name_label: String = get_meta("fame_names")[hint.fame]
		var value := int(story.get(hint.fame, 0))
		if value >= hint.target:
			progress.append(get_meta("ready") % [name_label, value, hint.target])
		else:
			progress.append(get_meta("fame") % [name_label, value, hint.target, hint.target - value])
	if hint.has("day"):
		var elapsed := int(story.get("voyage", {}).get("days", 0))
		progress.append(get_meta("restart" if elapsed >= hint.day else "day") % [elapsed, hint.day])
	if hint.has("allies"):
		progress.append(get_meta("allies") % [hint.allies, hint.target])
	if hint.has("cost"):
		var cash := int(story.get("gold", 0))
		progress.append(get_meta("cash") % [cash, hint.cost, maxi(0, hint.cost - cash)])
	%Progress.text = "\n".join(progress)
	%Progress.visible = not progress.is_empty()
	%Notes.visible = story.has("flagship")
	if %Notes.visible:
		var days := Voyage.Stores.provision_days(story)
		%Notes.text = get_meta("supplies") % days if days > 0 else get_meta("crew" if days < 0 else "refill")
		if ocean and story.has("voyage"):
			var at := Vector2i(story.voyage.x, story.voyage.y)
			var clear := PackedStringArray()
			for i in Voyage.HEADINGS.size():
				if ocean.can_sail_at(at + Voyage.HEADINGS[i]):
					clear.append(get_meta("bearings")[i])
			if clear.size() > 0 and clear.size() < Voyage.HEADINGS.size():
				%Notes.text += "\n" + get_meta("waters") % "、".join(clear)
	_details(false)
	$Commands.hide()
	$GuidePanel.show()
	%More.grab_focus()


func _details(expanded: bool) -> void:
	%Steps.visible = expanded
	%More.text = get_meta("less") if expanded else more_label


func _slots(writing: bool) -> void:
	$Commands.hide()
	library.present(writing)


func resume() -> void:
	$Commands.show()
	(%Save if library.writing else %Load).grab_focus()


func _back() -> void:
	if $GuidePanel.visible:
		$GuidePanel.hide()
		$Commands.show()
		%Guide.grab_focus()
	elif $Confirm.visible:
		$Confirm.hide()
		$Commands.show()
		%End.grab_focus()
	else:
		hide()
		closed.emit()


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and ($Commands.visible or $Confirm.visible or $GuidePanel.visible) and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_back()
