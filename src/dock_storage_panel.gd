extends PanelContainer

signal closed

const Dock := preload("res://src/dock_storage.gd")
const Work := Dock.Work

var story: Dictionary
var world: Dictionary
var street: String
var messages: Dictionary


func _ready() -> void:
	%Work.item_selected.connect(func(_index):
		%Notice.text = ""
		_refresh())
	%Fleet.item_selected.connect(func(_index): _quote())
	%Stored.item_selected.connect(func(_index): _quote())
	%Apply.pressed.connect(_apply)
	%Back.pressed.connect(close)


func begin(pending: Dictionary, charts: Dictionary, harbor: String, labels: Array, replies: Dictionary) -> bool:
	if labels.size() != Work.size():
		return false
	story = pending
	world = charts
	street = harbor
	messages = replies
	%Work.clear()
	for label in labels:
		%Work.add_item(label)
	%Notice.text = ""
	_refresh()
	show()
	%Work.focus_selection()
	return true


func _message(id: int) -> String:
	return "\n".join(messages.get(str(id), []))


func _refresh() -> void:
	var work: int = %Work.selected
	var stored := Dock.ships_at(story, street)
	%Berths.text = get_meta("berths") % [stored.size(), Dock.CAPACITY]
	%FleetColumn.visible = work != Work.DEPLOY
	%StoredColumn.visible = work != Work.STORE
	%Fleet.clear()
	%Stored.clear()
	for slot in Dock.Stores.slots(story):
		if slot == 0 and work != Work.SWAP:
			continue
		var ship := Dock.active_ship(story, world, slot)
		if not ship.is_empty():
			%Fleet.add_choice(ship.name, slot)
	var designs: Array = stored.keys().map(func(key): return int(key))
	designs.sort()
	for design: int in designs:
		%Stored.add_choice(stored[str(design)].name, design)
	_apply_quote()


func _quote() -> void:
	%Notice.text = ""
	_apply_quote()


func _apply_quote() -> void:
	var work: int = %Work.selected
	var active: int = %Fleet.get_selected_id()
	var design: int = %Stored.get_selected_id()
	var ship := Dock.active_ship(story, world, active)
	var reserved: Dictionary = Dock.ships_at(story, street).get(str(design), {})
	%FleetDetails.text = get_meta("condition") % [ship.hull, ship.max_hull, ship.crew] if not ship.is_empty() else ""
	%StoredDetails.text = get_meta("hull") % [reserved.hull, reserved.max_hull] if not reserved.is_empty() else ""
	%Apply.text = %Work.get_item_text(work)
	var allowed := true
	var prompt := _message(201)
	match work:
		Work.STORE:
			if active < 0 or Dock.ships_at(story, street).size() >= Dock.CAPACITY:
				allowed = false
				prompt = _message(279 if active < 0 else 288)
			else:
				var crew := int(ship.crew)
				prompt = _message(281) % crew if crew > 0 else _message(280)
		Work.DEPLOY:
			if design < 0:
				allowed = false
				prompt = _message(283)
			elif Dock.Ships.available_captains(story).is_empty():
				allowed = false
				prompt = _message(285)
			elif Dock.Ships.free_escort_slot(story) < 0:
				allowed = false
				prompt = get_meta("full_fleet")
			else:
				prompt = _message(284)
		Work.SWAP:
			if design < 0 or active < 0:
				allowed = false
				prompt = _message(283 if design < 0 else 279)
			elif active == 0 and not Dock.can_park_flagship(story, world):
				allowed = false
				prompt = get_meta("unavailable_flagship")
			else:
				var limit := int(Dock.Traffic.design(world, reserved).crew_capacity)
				var crew := int(ship.crew)
				if crew > limit:
					prompt = _message(281) % (crew - limit)
	%Apply.disabled = not allowed
	%Quote.text = prompt


func _apply() -> void:
	if not is_visible_in_tree() or %Apply.disabled:
		return
	var work: int = %Work.selected
	var active: int = %Fleet.get_selected_id()
	var design: int = %Stored.get_selected_id()
	var done: bool
	match work:
		Work.STORE: done = Dock.store(story, street, active)
		Work.DEPLOY: done = Dock.deploy(story, street, design)
		Work.SWAP: done = Dock.swap(story, world, street, active, design)
	if done:
		_refresh()
		%Notice.text = _message([282, 286, 287][work])
		if %Apply.disabled:
			%Work.focus_selection()


func close() -> void:
	hide()
	closed.emit()
