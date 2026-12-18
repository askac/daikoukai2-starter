extends PanelContainer

signal closed

const Maps := preload("res://src/cartography.gd")
enum Action { SIGN, LEARN, REPORT, APPRAISE }
var story: Dictionary
var workshop: int
var captain: int
var opening
var reported: bool
var confirmation := -1


func _ready() -> void:
	for button in %Actions.get_children():
		button.pressed.connect(_select.bind(button.get_index()))
	%Confirm.pressed.connect(_confirm)
	%Back.pressed.connect(close)


func begin(visit: Dictionary, source) -> bool:
	workshop = Maps.Patron.at_port(visit.port, Maps.WORKSHOP)
	if workshop < 0 or source.workshop_labels.size() != Action.size() or source.skill_labels.size() != Maps.REQUIREMENTS.size():
		return false
	opening = source
	story = visit.story
	captain = visit.protagonist_id
	reported = false
	for i in Action.size():
		%Actions.get_child(i).text = opening.workshop_labels[i]
	show()
	_refresh(_message(494) % opening.surname if Maps.Patron.contracted(story, workshop) else _message(493))
	return true


func _message(id: int) -> String:
	return opening.page(id, opening.service_messages).replace("%ld", "%d").replace("%u", "%d")


func _refresh(message: String) -> void:
	confirmation = -1
	%Confirm.hide()
	%Actions.show()
	var signed := Maps.Patron.contracted(story, workshop)
	%Sign.disabled = signed
	%Learn.disabled = Maps.skilled(story, captain)
	%Report.disabled = not signed or reported
	%Appraise.disabled = Maps.map_site(story) < 0
	var status: String = get_meta("signed" if signed else "unsigned")
	%Summary.text = get_meta("summary") % [status, Maps.pending(story), story.gold]
	%Progress.max_value = Maps.COMPLETE
	%Progress.value = Maps.total(story)
	%Receipt.text = message
	for button in %Actions.get_children():
		if not button.disabled:
			button.grab_focus()
			return
	%Back.grab_focus()


func _select(action: int) -> void:
	if not is_visible_in_tree() or confirmation >= 0 or %Actions.get_child(action).disabled:
		return
	var prompt: String
	match action:
		Action.SIGN:
			if not Maps.skilled(story, captain):
				_refresh(_message(495) + "\n" + _message(496))
				return
			prompt = _message(495) + "\n" + _message(497)
			if Maps.pending(story):
				prompt += "\n" + str(get_meta("forfeit"))
		Action.LEARN:
			var index := Maps.missing(story, captain)
			if index >= 0:
				_refresh(_message(502) % opening.skill_labels[index])
				return
			var fee := Maps.tuition(story, captain)
			prompt = _message(501) + "\n" + _message(503) % fee
			if not Maps.can_pay(story, fee):
				_refresh(prompt + "\n" + _message(504))
				return
			prompt += "\n" + _message(505)
		Action.REPORT:
			reported = true
			var reward := Maps.report(story, workshop)
			if reward.is_empty():
				_refresh(_message(506))
				return
			var receipt := _message(508) % reward.gold + "\n" + _message(476) % reward.fame
			_refresh(_message(507) + "\n" + receipt if Maps.finished(story) else receipt + "\n" + _message(509))
			return
		Action.APPRAISE:
			prompt = _message(785)
	confirmation = action
	%Receipt.text = prompt
	%Actions.hide()
	%Confirm.show()
	%Confirm.grab_focus()


func _confirm() -> void:
	match confirmation:
		Action.SIGN:
			if Maps.sign(story, captain, workshop):
				_refresh(_message(500))
		Action.LEARN:
			if Maps.learn(story, captain):
				_refresh(get_meta("learned"))
		Action.APPRAISE:
			var result := Maps.appraise(story)
			if result.is_empty():
				_refresh(_message(239))
				return
			_refresh(_message(786) + "\n" + _message(783) + _message(127 if result.south else 126) % result.latitude
					+ _message(129 if result.west else 128) % result.longitude + _message(784))


func close() -> void:
	if confirmation >= 0:
		_refresh(_message(499) if confirmation == Action.SIGN else "")
		return
	hide()
	story = {}
	closed.emit()
