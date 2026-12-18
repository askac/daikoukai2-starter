extends PanelContainer

signal closed
const Voyage := preload("res://src/voyage.gd")
const Stores := preload("res://src/ship_stores.gd")
const STORES := Stores.STORES
const UNITS := Stores.UNITS
var story: Dictionary
var ship: Dictionary
var prices: Array
var labels: Array
var hold: int
var messages: Dictionary


func _ready() -> void:
	%Vessel.item_selected.connect(_vessel)
	%Vessel.item_activated.connect(func(_i): _focus_quantity())
	%Resource.item_selected.connect(func(_i):
		refresh()
		_focus_quantity())
	%Unload.toggled.connect(func(_on): refresh())
	%Quantity.setup(%Apply, %Maximum, %Vessel.grab_focus)
	%Quantity.value_changed.connect(func(_amount): _preview())
	%Apply.pressed.connect(_apply)
	%Done.pressed.connect(close)


func begin(pending: Dictionary, street: String, service_messages: Dictionary, supply_labels: Array = []) -> bool:
	var ocean := Voyage.new()
	if not ocean.load_world():
		return false
	var harbor := ocean.harbor(street)
	var spec := Voyage.Traffic.design(ocean.world, pending.flagship)
	if not harbor.has("supply_market") or not spec.has("hold"):
		return false
	var market: Array = harbor.supply_market
	if pending.get("market_indices", {}).has(street):
		var indices: Array = pending.market_indices[street]
		market = [indices[2], indices[9]]
	@warning_ignore("integer_division")
	prices = [0, 20 * (50 + int(market[0])) / 100, 90 * (50 + int(market[1])) / 100,
			120 * (50 + int(market[0])) / 100]
	story = pending
	%Vessel.clear()
	for slot in Stores.slots(story):
		if slot == 0:
			_add_ship(story, "", int(spec.hold))
		else:
			var escort: Dictionary = pending.escorts[str(slot)]
			_add_ship(escort, str(slot), int(ocean.Traffic.design(ocean.world, escort).hold))
	messages = service_messages
	labels = supply_labels if supply_labels.size() == STORES.size() else Array(get_meta("resources"))
	%Resource.clear()
	for label in labels:
		%Resource.add_item(label)
	%Resource.select(0)
	%Unload.set_pressed_no_signal(false)
	show()
	_vessel(0)
	%Resource.focus_selection()
	return true


func _add_ship(vessel: Dictionary, slot: String, capacity: int) -> void:
	%Vessel.add_choice(_hold_label(vessel, capacity), int(slot) if slot else 0, [slot, capacity])


func _hold_label(vessel: Dictionary, capacity: int) -> String:
	var design: Dictionary = vessel.get("flagship", vessel)
	return %Vessel.get_meta("status") % [design.name, maxi(0, capacity - Stores.occupied(vessel))]


func _vessel(index: int) -> void:
	var record: Array = %Vessel.get_detail(index)
	ship = story if record[0] == "" else story.escorts[record[0]]
	hold = int(record[1])
	refresh()


func _focus_quantity() -> void:
	if %Apply.disabled:
		%Unload.grab_focus()
	else:
		%Quantity.get_line_edit().grab_focus()


func _preview() -> void:
	var cost := 0 if %Unload.button_pressed else int(%Quantity.value) * int(prices[%Resource.selected])
	%Preview.text = %Preview.get_meta("cost") % [cost, int(story.gold) - cost]


@warning_ignore_start("integer_division")
func refresh() -> void:
	var i: int = %Resource.selected
	var occupied := Stores.occupied(ship)
	for index in STORES.size():
		var amount := float(ship.get(STORES[index], 0)) / float(UNITS[index])
		%Resource.set_item_text(index, "%s　%s" % [labels[index], str(amount)])
	var stock := float(ship.get(STORES[i], 0)) / float(UNITS[i])
	var limit := ceili(stock) if %Unload.button_pressed else maxi(0, hold - occupied)
	if not %Unload.button_pressed and int(prices[i]) > 0:
		limit = mini(limit, int(story.gold) / int(prices[i]))
	%Stock.text = %Stock.get_meta("cargo") % [str(stock), occupied, hold, story.gold]
	if %Unload.button_pressed:
		%Quote.text = %Quote.get_meta("unload") % limit
	else:
		var prompt := "\n".join(messages[str(62 + i)]).replace("%ld", "%d")
		%Quote.text = prompt % ([limit] if i == 0 else [prices[i], limit])
	%Quantity.max_value = limit
	%Quantity.value = mini(1, limit)
	%Apply.disabled = limit == 0
	%Maximum.disabled = limit == 0
	%Maximum.text = %Maximum.get_meta("all" if %Unload.button_pressed else "maximum")
	%Apply.text = %Apply.get_meta("unload" if %Unload.button_pressed else "load")
	_preview()
@warning_ignore_restore("integer_division")


func _apply() -> void:
	var count := int(%Quantity.value)
	if count <= 0 or count > %Quantity.max_value:
		return
	var i: int = %Resource.selected
	if %Unload.button_pressed:
		count = -count
	else:
		story.gold -= count * int(prices[i])
	ship[STORES[i]] = maxi(0, int(ship.get(STORES[i], 0)) + count * int(UNITS[i]))
	%Vessel.set_item_text(%Vessel.selected, _hold_label(ship, hold))
	refresh()
	%Resource.focus_selection()


func close() -> void:
	hide()
	story = {}
	closed.emit()
