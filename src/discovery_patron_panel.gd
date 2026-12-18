extends PanelContainer

signal closed

const Maps := preload("res://src/cartography.gd")
const Patron := Maps.Patron
var story: Dictionary
var patron: int
var captain: int
var opening


func _ready() -> void:
	%Sign.pressed.connect(_sign)
	%Report.pressed.connect(_report)
	%Rumor.pressed.connect(_rumor)
	%Back.pressed.connect(close)


func begin(visit: Dictionary, source) -> bool:
	patron = Patron.at_port(visit.port)
	if patron < 0 or source.patron_labels.size() != 3 or source.coordinate_labels.size() != 4:
		return false
	story = visit.story
	captain = visit.protagonist_id
	opening = source
	%Sign.text = opening.patron_labels[0]
	%Report.text = opening.patron_labels[1]
	%Rumor.text = opening.patron_labels[2]
	%Receipt.text = ""
	_refresh()
	show()
	_focus_action()
	return true


func _refresh() -> void:
	var signed := Patron.contracted(story, patron)
	%Sign.disabled = signed
	%Rumor.disabled = not signed
	%Findings.clear()
	for id in Patron.findings(story):
		var caption := Patron.Records.display_name([18, id, 0], story)
		%Findings.add_choice(caption, id)
	%Report.disabled = not signed or %Findings.item_count == 0
	var status: String = get_meta("signed" if signed else "unsigned")
	%Summary.text = status + get_meta("pending") % %Findings.item_count


func _sign() -> void:
	if not is_visible_in_tree() or %Sign.disabled:
		return
	Patron.sign(story, patron)
	_refresh()
	%Receipt.text = get_meta("contract")
	_focus_action()


func _report() -> void:
	if not is_visible_in_tree() or %Report.disabled:
		return
	var id: int = %Findings.get_selected_id()
	var reward := Patron.report(story, patron, id)
	if reward.is_empty():
		return
	var discovery_name := Patron.Records.display_name([18, id, 0], story)
	%Receipt.text = get_meta("reward") % [discovery_name, reward.gold, reward.fame]
	_refresh()
	if %Report.disabled:
		_focus_action()


func _rumor() -> void:
	if not is_visible_in_tree() or %Rumor.disabled:
		return
	var position_hint := Maps.rumor(story, captain, patron)
	if position_hint.is_empty():
		%Receipt.text = opening.page(491, opening.service_messages)
		return
	var labels: Array = opening.coordinate_labels
	%Receipt.text = opening.page(492, opening.service_messages) % [
			labels[int(position_hint.west)], position_hint.longitude,
			labels[2 + int(position_hint.south)], position_hint.latitude]


func _focus_action() -> void:
	if not %Sign.disabled:
		%Sign.grab_focus()
	elif not %Report.disabled:
		%Findings.grab_focus()
	else:
		%Rumor.grab_focus()


func close() -> void:
	hide()
	story = {}
	closed.emit()
