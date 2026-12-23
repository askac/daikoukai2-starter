extends PanelContainer

signal closed

enum Section { TRANSFER, INFORMATION, MANAGEMENT }

const Stores := preload("res://src/ship_stores.gd")
const Yard := preload("res://src/shipyard.gd")
const Contracts := preload("res://src/navigator_contract.gd")
var story: Dictionary
var world: Dictionary
var vessels: Array
var opening
var section := Section.TRANSFER


func _ready() -> void:
	%Source.item_selected.connect(func(_index): _list_subjects())
	%Target.item_selected.connect(func(_index): _quote())
	%Resource.item_selected.connect(func(_index): _quote())
	%Info.pressed.connect(_open_book.bind(false))
	%Manage.pressed.connect(_open_book.bind(true))
	%Book.closed.connect(close)
	%Move.pressed.connect(_transfer)
	%Rations.pressed.connect(_show_rations)
	%Salaries.pressed.connect(_show_salaries)
	%Employee.item_selected.connect(func(_index): _show_salary())
	%Pay.max_value = Contracts.Event.MAX_SALARY
	%Pay.setup(%Raise)
	%Water.setup(%Return)
	%Food.setup(%Return)
	%Raise.pressed.connect(_raise_salary)
	%Water.value_changed.connect(_ration_changed.bind(0))
	%Food.value_changed.connect(_ration_changed.bind(1))
	%Return.pressed.connect(close)
	%Back.pressed.connect(close)


func begin(pending: Dictionary, charts: Dictionary, source = null, initial := Section.TRANSFER) -> bool:
	if charts.is_empty():
		return false
	story = pending
	world = charts
	opening = source
	section = initial
	%Info.visible = opening != null
	%Manage.visible = opening != null
	%Rations.visible = opening != null and story.has("voyage")
	%Salaries.visible = %Rations.visible
	if %Rations.visible:
		%Rations.text = opening.sailing_labels[4]
		%Salaries.text = opening.sailing_labels[5]
		%Salaries.disabled = not Contracts.Event._roster(story).any(func(id): return id != 255)
	vessels = Yard.fleet(story, world)
	if vessels.is_empty() or section != Section.TRANSFER:
		if not opening:
			return false
		show()
		_open_book(section == Section.MANAGEMENT and not vessels.is_empty())
		return true
	_refresh_ships()
	show()
	%Source.grab_focus()
	return true


func _refresh_ships() -> void:
	%Source.clear()
	for i in vessels.size():
		%Source.add_item(vessels[i].name, i)
	_list_subjects()


func _open_book(management: bool) -> void:
	$Rows.hide()
	%Book.begin(story, world, opening, management)


func popup_open() -> bool:
	return (%Source.get_popup().visible or %Target.get_popup().visible or %Resource.get_popup().visible
			or %Employee.get_popup().visible or %Book.popup_open())


func _showing(index: int) -> Dictionary:
	var slot := int(vessels[index].slot)
	return story if slot == 0 else story.escorts[str(slot)]


func _list_subjects() -> void:
	var source: int = %Source.get_selected_id()
	%Target.clear()
	for i in vessels.size():
		if i != source:
			%Target.add_item(vessels[i].name, i)
	%Target.disabled = vessels.size() == 1
	_list_resources("", "")


func _list_resources(preferred_field: String, preferred_item: String) -> void:
	var labels: PackedStringArray = get_meta("supplies")
	var source := _showing(%Source.get_selected_id())
	%Resource.clear()
	_add_resource(get_meta("crew"), "crew", "", 1)
	for i in Stores.STORES.size():
		_add_resource(labels[i], Stores.STORES[i], "", Stores.UNITS[i])
	for key: String in source.get("cargo", {}):
		if int(key) >= world.goods.size():
			continue
		var item: Dictionary = world.goods[int(key)]
		_add_resource(item.name, "cargo", key, 1)
	for index in %Resource.item_count:
		var spec: Array = %Resource.get_item_metadata(index)
		if spec[0] == preferred_field and spec[1] == preferred_item:
			%Resource.select(index)
			break
	_quote()


func _add_resource(caption: String, field: String, item: String, units: int) -> void:
	%Resource.add_item(caption)
	%Resource.set_item_metadata(%Resource.item_count - 1, [field, item, units])


func _limit(resource: Array) -> int:
	if %Target.selected < 0:
		return 0
	var from: int = %Source.get_selected_id()
	var to: int = %Target.get_selected_id()
	if from == to or from < 0 or to < 0:
		return 0
	var source := _showing(from)
	var target := _showing(to)
	var design: Dictionary = vessels[to].design
	var field: String = resource[0]
	if field == "crew":
		var spare := int(source.get("crew", 0)) - int(int(vessels[from].slot) == 0)
		return maxi(0, mini(spare, int(design.crew_capacity) - int(target.get("crew", 0))))
	var room := int(design.hold) - Stores.occupied(target)
	if field == "cargo":
		var aboard: Dictionary = target.get("cargo", {})
		var item: String = resource[1]
		if not aboard.has(item) and aboard.size() >= Stores.GOODS_SLOTS:
			return 0
		return maxi(0, mini(int(source.get("cargo", {}).get(item, 0)), room))
	var units: int = resource[2]
	var target_stock := int(target.get(field, 0))
	return maxi(0, mini(int(source.get(field, 0)), room * units - target_stock % units))


func _quote() -> void:
	var from: int = %Source.get_selected_id()
	var vessel: Dictionary = vessels[from]
	var source := _showing(from)
	var condition: Dictionary = vessel.condition
	var design: Dictionary = vessel.design
	%Status.text = get_meta("status") % [condition.hull, condition.max_hull, int(source.get("crew", 0)),
			design.crew_capacity, Stores.occupied(source), design.hold]
	var spec: Array = %Resource.get_item_metadata(%Resource.selected)
	var limit := _limit(spec)
	%Quantity.step = 1.0 / float(spec[2])
	%Quantity.max_value = float(limit) / float(spec[2])
	%Quantity.value = minf(%Quantity.max_value, 1.0)
	%Move.disabled = limit <= 0
	if %Target.selected < 0:
		%Quote.text = get_meta("no_target")
	else:
		%Quote.text = get_meta("limit") % str(%Quantity.max_value)


func _transfer() -> void:
	if not is_visible_in_tree() or %Move.disabled:
		return
	if %Quantity.get_line_edit().has_focus():
		%Quantity.apply()
	var spec: Array = %Resource.get_item_metadata(%Resource.selected)
	var amount := roundi(float(%Quantity.value) * float(spec[2]))
	if amount <= 0 or amount > _limit(spec):
		return
	var source := _showing(%Source.get_selected_id())
	var target := _showing(%Target.get_selected_id())
	var field: String = spec[0]
	var item: String = spec[1]
	if field == "cargo":
		var cargo: Dictionary = target.get("cargo", {})
		cargo[item] = int(cargo.get(item, 0)) + amount
		target.cargo = cargo
		source.cargo[item] = int(source.cargo[item]) - amount
		if int(source.cargo[item]) == 0:
			source.cargo.erase(item)
	else:
		var before := int(target.get(field, 0))
		if field == "crew":
			var weighted := before * int(target.get("morale", 50)) + amount * int(source.get("morale", 50))
			@warning_ignore("integer_division")
			target.morale = weighted / (before + amount)
		target[field] = before + amount
		source[field] = int(source[field]) - amount
	_list_resources(field, item)
	if %Move.disabled:
		%Resource.grab_focus()


func _show_rations() -> void:
	$Rows.hide()
	%Settings.show()
	%Allowances.show()
	%Payroll.hide()
	%Heading.text = %Rations.text
	var changes: Dictionary = story.get("record_overrides", {})
	for i in Contracts.Event.RATION_KEYS.size():
		var field: SpinBox = [%Water, %Food][i]
		field.set_value_no_signal(changes.get(Contracts.Event.RATION_KEYS[i], world.rations[i]))
	%Water.get_line_edit().grab_focus()


func _ration_changed(value: float, index: int) -> void:
	if not %Allowances.is_visible_in_tree():
		return
	var key: String = Contracts.Event.RATION_KEYS[index]
	if value == world.rations[index]:
		if story.has("record_overrides"):
			story.record_overrides.erase(key)
			if story.record_overrides.is_empty():
				story.erase("record_overrides")
		return
	if not story.has("record_overrides"):
		story.record_overrides = {}
	story.record_overrides[key] = int(value)


func _show_salaries() -> void:
	$Rows.hide()
	%Settings.show()
	%Payroll.show()
	%Allowances.hide()
	%Heading.text = %Salaries.text
	%Employee.clear()
	var roster := Contracts.Event._roster(story)
	for slot in roster.size():
		if roster[slot] != 255:
			var sailor := Contracts.person(story, roster[slot])
			%Employee.add_item("%s・%s" % [sailor.name, sailor.surname], slot)
	_show_salary()
	%Employee.grab_focus()


func _show_salary(reply := -1) -> void:
	var slot: int = %Employee.get_selected_id()
	var id := int(Contracts.Event._roster(story)[slot])
	var sailor := Contracts.person(story, id)
	var amount := Contracts.salary(story, slot)
	%Pay.value = amount
	%Salary.text = %Salary.get_meta("format") % [amount, sailor.loyalty]
	%Raise.disabled = sailor.loyalty >= 80
	%Pay.editable = not %Raise.disabled
	var message := reply if reply >= 0 else (220 if %Raise.disabled else 222)
	var question: String = opening.page(message, opening.service_messages)
	%Reply.text = question % sailor.surname if message == 222 else question


func _raise_salary() -> void:
	if %Raise.is_visible_in_tree() and not %Raise.disabled:
		_show_salary(Contracts.raise_salary(story, %Employee.get_selected_id(), int(%Pay.value)))
		%Employee.grab_focus()


func close() -> void:
	if %Book.visible:
		if %Book.cancel_allocation():
			return
		var button: Button = %Manage if %Book.management else %Info
		%Book.hide()
		$Rows.show()
		vessels = Yard.fleet(story, world)
		if section == Section.TRANSFER and not vessels.is_empty():
			_refresh_ships()
			button.grab_focus()
			return
	if %Settings.visible:
		%Settings.hide()
		$Rows.show()
		(%Salaries if %Payroll.visible else %Rations).grab_focus()
		return
	hide()
	closed.emit()
