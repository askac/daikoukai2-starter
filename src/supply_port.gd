extends Control

signal closed
signal updated

const Voyage := preload("res://src/voyage.gd")
const Opening := preload("res://src/opening.gd")

@onready var session := get_node("/root/GameSession")
var city: Dictionary
var ocean: Voyage
var texts: Opening


func _ready() -> void:
	%Depart.pressed.connect(_depart)
	%Supply.pressed.connect(_supply)
	%Rename.pressed.connect(_rename)
	%Nickname.text_submitted.connect(_submit_name)
	%Confirm.pressed.connect(_confirm)
	%Back.pressed.connect(cancel)
	%DockSupplies.closed.connect(func():
		%Menu.show()
		%Supply.grab_focus()
		updated.emit())


func begin(harbor: Dictionary, sea: Voyage, opening: Opening) -> bool:
	if opening.supply_port_labels.size() != %Actions.get_child_count():
		return false
	city = harbor
	ocean = sea
	texts = opening
	for i in %Actions.get_child_count():
		%Actions.get_child(i).text = texts.supply_port_labels[i]
	Voyage.chart_port(session.story, city)
	session.story.voyage.erase("conditions") # MAIN 0x20085
	session.play_port_music(int(city.id))
	show()
	%Title.text = _port_name(city)
	_actions(texts.page(56, texts.service_messages), %Supply)
	return true


func _port_name(port: Dictionary) -> String:
	return session.story.get("port_names", {}).get(str(int(port.id)), port.name)


func _actions(message: String, focus: Button) -> void:
	%Prompt.text = message
	%Nickname.hide()
	%Decision.hide()
	%Actions.show()
	focus.grab_focus()


func _supply() -> void:
	# MAIN 0x0CB65 skips updating the market pointer at supply ports.
	# Use the last street port retained by the sailing save.
	if session.port and %DockSupplies.begin(session.story, session.port.port_id, texts.service_messages, texts.supply_labels):
		%Menu.hide()


func _rename() -> void:
	%Prompt.text = texts.page(926, texts.service_messages)
	%Actions.hide()
	%Decision.show()
	%Nickname.show()
	%Nickname.text = _port_name(city)
	%Nickname.grab_focus()
	%Nickname.select_all()


func _submit_name(value: String) -> void:
	var nickname := value.strip_edges()
	if nickname.is_empty():
		%Nickname.grab_focus()
		return
	# MAIN 0x2CC89 checks every other port, including earlier nicknames.
	for other in ocean.world.ports:
		if other.id != city.id and _port_name(other) == nickname:
			%Prompt.text = texts.page(927, texts.service_messages)
			%Nickname.grab_focus()
			%Nickname.select_all()
			return
	if not session.story.has("port_names"):
		session.story.port_names = {}
	session.story.port_names[str(int(city.id))] = nickname
	%Title.text = nickname
	_actions(texts.page(928, texts.service_messages) % nickname, %Rename)
	updated.emit()


func _depart() -> void:
	var message := Voyage.departure_message(session.story)
	%Prompt.text = texts.departure_prompt(message, session.story)
	if message in [57, 59]:
		%Supply.grab_focus()
		return
	%Actions.hide()
	%Decision.show()
	%Confirm.grab_focus()


func _confirm() -> void:
	if %Nickname.visible:
		_submit_name(%Nickname.text)
		return
	# MAIN 0x2C008 resets the days at sea and clears the heading.
	var ship: Dictionary = session.story.voyage
	Voyage.Logbook.depart(session.story, city)
	ship.days = 0
	ship.erase("credited_days")
	ship.erase("heading")
	ocean.issue_rations(session.story)
	_leave()


func cancel() -> void:
	if %DockSupplies.visible:
		%DockSupplies.close()
	elif %Decision.visible:
		_actions(texts.page(56, texts.service_messages), %Rename if %Nickname.visible else %Depart)
	else:
		# Back out to the same anchorage without starting a new voyage.
		_leave()


func _leave() -> void:
	hide()
	session.play_sailing_music()
	closed.emit()
