extends PanelContainer

signal closed
const Language := preload("res://src/game_language.gd")
const Yard := preload("res://src/shipyard.gd")
const Voyage := preload("res://src/voyage.gd")
const Work := Yard.Work
const REFIT := Work.LAYOUT + 1
const REFITS := [Work.FIGUREHEAD, Work.ARMAMENT, Work.LAYOUT, Work.RENAME]

# MESSAGE.DAT prompts used by MAIN 0x2FB1D and 0x305E3.
enum Sale { SHIP = 201, LAST = 208, FLAG, SUCCESSOR, CARGO, CREW, PRICE, DECLINED }

@onready var session := get_node("/root/GameSession")
var sale: Array[int] = []
var story: Dictionary
var world: Dictionary
var people: Dictionary
var vessels: Array
var harbor: Dictionary
var protagonist: int
var refit_labels: Array
var yard_slot := -1
var messages: Dictionary
var advised := false
var exchanging := false
var confirming := false
var loading := {}
var unloaded := {}


func _ready() -> void:
	%Work.item_selected.connect(func(_index):
		_list_services()
		_focus_subject())
	%SubWork.item_selected.connect(func(_index):
		_open_service()
		_focus_subject())
	%Subject.item_selected.connect(func(_index): _select_subject())
	%Subject.item_activated.connect(func(_index):
		if %Assignment.visible and %Captain.item_count > 0:
			%Captain.grab_focus()
		elif %NameRow.visible:
			%ShipName.grab_focus()
		elif %Parts.visible:
			%Parts.grab_focus()
		elif %Berths.visible:
			%Berths.get_line_edit().grab_focus()
		elif %Amount.visible:
			%Amount.get_line_edit().grab_focus()
		elif not %Apply.disabled:
			%Apply.grab_focus())
	%Captain.item_activated.connect(func(_index):
		if not loading.is_empty() and not %Apply.disabled:
			%Amount.get_line_edit().grab_focus()
		elif %NameRow.visible:
			%ShipName.grab_focus()
		elif not %Apply.disabled:
			%Apply.grab_focus()
	)
	%Captain.item_selected.connect(func(_index):
		if exchanging or _work() == Work.SELL:
			_quote())
	%ShipName.text_submitted.connect(func(_value):
		if %Material.visible:
			%Material.grab_focus()
		elif %Proposal.visible:
			%Bid.get_line_edit().grab_focus()
		elif not %Apply.disabled:
			%Apply.grab_focus())
	%Material.item_selected.connect(func(_index): _offer())
	%Bid.setup(%Apply, null, _return_to_list)
	%Bid.get_line_edit().focus_entered.connect(_advice)
	%Bid.value_changed.connect(func(_amount):
		_advice()
		_quote())
	%ShipName.text_changed.connect(func(_value): _quote())
	%Parts.item_selected.connect(func(_index): _quote())
	%Parts.item_activated.connect(func(_index):
		if %Amount.visible:
			%Amount.get_line_edit().grab_focus()
		elif not %Apply.disabled:
			%Apply.grab_focus())
	%Berths.setup(%Apply, null, _return_to_list)
	%Berths.value_changed.connect(func(_amount): _quote())
	%Amount.setup(%Apply, null, _return_to_list)
	%Amount.value_changed.connect(func(_amount): _quote())
	%Apply.pressed.connect(_apply)
	%Finish.pressed.connect(_finish_loading)
	%Back.pressed.connect(close)


func begin(pending: Dictionary, street: String, captain: int, labels: Array, refits: Array, service_messages := {}) -> bool:
	var ocean := Voyage.new()
	if not ocean.load_world() or not ocean.world.get("ship_types") is Array:
		return false
	story = pending
	world = ocean.world
	harbor = ocean.harbor(street)
	if harbor.is_empty() or not harbor.has("shipyard") or story.get("yard_refused", false):
		return false
	Yard.arrive(story, world, harbor)
	protagonist = captain
	refit_labels = refits
	messages = service_messages
	var catalog = Language.read("res://assets/generated/combat/combat.json")
	people = catalog.get("people", {}) if catalog is Dictionary else {}
	%Work.clear()
	var modes: Array = [Work.NEW, Work.USED, Work.REPAIR, Work.SELL, REFIT, Work.INDUSTRY]
	var fallback: PackedStringArray = get_meta("commands")
	for i in modes.size():
		var work: int = modes[i]
		var caption: String = get_meta("refit") if work == REFIT else fallback[work]
		if i < labels.size():
			caption = labels[i]
		%Work.add_item(caption, work)
	%Work.set_item_disabled(%Work.get_item_index(Work.USED), not _has_used_ships())
	%Work.select(%Work.get_item_index(Work.REPAIR))
	_list_services()
	show()
	%Work.focus_selection()
	return true


func _list_services() -> void:
	%Notice.text = ""
	var command: int = %Work.get_selected_id()
	var fallback: PackedStringArray = get_meta("commands")
	%SubWork.clear()
	%SubWork.visible = command == REFIT or (command == Work.REPAIR and session.modern_rules)
	if command == Work.REPAIR and session.modern_rules:
		for work in [Work.REPAIR, Work.OVERHAUL]:
			var label: String = get_meta("overhaul", fallback[work]) if work == Work.OVERHAUL else fallback[work]
			%SubWork.add_item(label, work)
	elif command == REFIT:
		for i in REFITS.size():
			%SubWork.add_item(refit_labels[i] if i < refit_labels.size() else fallback[REFITS[i]], REFITS[i])
	_open_service()


func _open_service() -> void:
	var work := _work()
	%Notice.text = ""
	%Parts.clear()
	%Parts.visible = work in [Work.FIGUREHEAD, Work.ARMAMENT]
	if %Parts.visible:
		var count := Yard.stock(story, harbor, protagonist, work)
		var names: PackedStringArray = Yard.LABELS.get_meta("figureheads" if work == Work.FIGUREHEAD else "armaments")
		for id in range(1, count + 1):
			%Parts.add_choice(names[id], id)
		if count > (8 if work == Work.FIGUREHEAD else 6):
			%Notice.text = get_meta("rare")
	_list_subjects()


func _work() -> int:
	return %SubWork.get_selected_id() if %SubWork.visible else %Work.get_selected_id()


func _is_order(work: int) -> bool:
	return work in [Work.NEW, Work.USED]


func _has_used_ships() -> bool:
	return Yard.used_stock(story, harbor.id).any(func(id): return id != 255)


func _return_to_list() -> void:
	if %Subject.visible and %Subject.item_count > 0:
		%Subject.grab_focus()
	else:
		%Work.focus_selection()


func _focus_subject() -> void:
	if _work() == Work.INDUSTRY and not %Apply.disabled:
		%Amount.get_line_edit().grab_focus()
	else:
		_return_to_list()


func _list_subjects(preferred := -1) -> void:
	var work := _work()
	var order := _is_order(work)
	yard_slot = Yard.Ships.yard_slot(story, harbor.id) if work == Work.NEW else -1
	vessels = Yard.fleet(story, world)
	%Subject.clear()
	%Captain.clear()
	%Subject.visible = work != Work.INDUSTRY
	var building := work == Work.NEW and yard_slot < 0
	%Assignment.visible = work == Work.USED or (yard_slot > 0 and story.prepared_ships[str(yard_slot)].days == 0)
	exchanging = %Assignment.visible and Yard.needs_trade(story, yard_slot)
	%Assignment.get_node("Label").text = get_meta("assignments")[int(exchanging)]
	%NameRow.visible = (order and yard_slot < 0) or work == Work.RENAME
	%Proposal.visible = order and yard_slot < 0
	%Material.visible = building
	%Spacer.visible = not %Assignment.visible and not %Parts.visible
	%Berths.visible = work == Work.LAYOUT or building
	%Amount.visible = work in [Work.INDUSTRY, Work.ARMAMENT] or %Berths.visible
	%Amount.prefix = get_meta("mounts") if %Berths.visible else (get_meta("quantity") if work == Work.ARMAMENT else "")
	if order:
		var choices: Array = []
		if yard_slot >= 0:
			var reserved: Dictionary = story.prepared_ships[str(yard_slot)]
			%Subject.add_choice(reserved.name, reserved.type_id)
		elif building:
			choices = Yard.plans(story, world, harbor)
		else:
			choices = Yard.used_stock(story, harbor.id)
		for index in choices.size():
			var id := int(choices[index])
			if id == 255:
				continue
			var design: Dictionary = world.ship_types[id]
			var caption: String = get_meta("design") % [design.type_name, design.capacity, design.crew_capacity]
			%Subject.add_choice(caption, id, index)
		if exchanging:
			for vessel in vessels:
				%Captain.add_choice(vessel.name, int(vessel.slot))
		elif %Assignment.visible and story.has("flagship"):
			for captain: int in Yard.Ships.available_captains(story):
				var person: Dictionary = people.get(str(captain), {})
				%Captain.add_choice(person.get("name", get_meta("captain") % captain), captain)
	elif work != Work.INDUSTRY:
		for i in vessels.size():
			var vessel: Dictionary = vessels[i]
			# MAIN 0x16B50 keeps fleet order, including the admiral.
			if work != Work.SELL or vessels.size() > 1:
				%Subject.add_choice(vessel.name, i)
		if work == Work.SELL and vessels.size() > 1:
			for vessel in vessels:
				if vessel.slot != 0:
					%Captain.add_choice(vessel.name, int(vessel.slot))
	if %Subject.visible and %Subject.item_count == 0:
		for field in [%Proposal, %NameRow, %Assignment, %Material, %Berths, %Amount]:
			field.hide()
	var index: int = %Subject.get_item_index(preferred)
	if index >= 0:
		%Subject.select(index)
	%Subject.ensure_current_is_visible()
	_select_subject()


func _select_subject() -> void:
	if not loading.is_empty():
		_quote()
		return
	var selection: int = %Subject.get_selected_id()
	sale.clear()
	if _work() == Work.SELL and selection >= 0:
		var vessel: Dictionary = vessels[selection]
		var stores: Dictionary = story if vessel.slot == 0 else vessel.condition
		sale.append(Sale.SHIP)
		if vessel.slot == 0:
			sale.append_array([Sale.FLAG, Sale.SUCCESSOR])
		# 0x09FF6 counts whole barrels and goods, then 0x30643 checks crew.
		if Yard.Stores.occupied(stores) > 0:
			sale.append(Sale.CARGO)
		if int(stores.get("crew", 0)) > 0:
			sale.append(Sale.CREW)
		sale.append(Sale.PRICE)
	if %NameRow.visible and %Subject.selected >= 0:
		%ShipName.text = world.ship_types[selection].type_name if _is_order(_work()) else vessels[selection].name
	if %Material.visible and selection >= 0:
		%Material.clear()
		for i in Yard.material_count(story, world, harbor, selection):
			%Material.add_item(world.shipyard.materials[i], i)
		%Material.select(Yard.STANDARD_MATERIAL)
	if %Berths.visible and %Subject.selected >= 0:
		var spec: Dictionary = world.ship_types[selection] if %Material.visible else vessels[selection].design
		var limits := Yard.Traffic.layout_limits(selection if %Material.visible else spec.type_id)
		for field in [%Berths, %Amount]:
			field.set_block_signals(true)
			field.min_value = spec.minimum_crew if field == %Berths else 0
			field.max_value = limits.crew if field == %Berths else limits.mounts
			field.value = spec.crew_capacity if field == %Berths else Yard.mountings(spec)
			field.set_block_signals(false)
	_offer()


func _material() -> int:
	return %Material.get_selected_id() if %Material.visible else Yard.STANDARD_MATERIAL


func _offer() -> void:
	if advised:
		%Notice.text = ""
	advised = false
	if %Proposal.visible and %Subject.selected >= 0:
		%Bid.set_block_signals(true)
		%Bid.max_value = Yard.price(story, harbor, %Subject.get_selected_id(), _material())
		%Bid.value = %Bid.max_value
		%Bid.set_block_signals(false)
	_quote()


func _advice() -> void:
	if advised or not %Proposal.is_visible_in_tree() or not messages.has("196"):
		return
	var price := Yard.advice(story, int(%Bid.max_value))
	if price >= 0:
		%Notice.text = "\n".join(messages["196"]).replace("%ld", "%d") % price
		advised = true


func _quote() -> void:
	if confirming:
		%Notice.text = ""
	confirming = false
	if not loading.is_empty():
		_quote_loading()
		return
	var work := _work()
	var selection: int = %Subject.get_selected_id()
	var money := int(story.get("gold", 0))
	%Cash.text = get_meta("cash") % money
	%Apply.disabled = true
	var buttons: PackedStringArray = get_meta("actions")
	%Apply.text = get_meta("overhaul", buttons[work]) if work == Work.OVERHAUL else buttons[work]
	if work == Work.INDUSTRY:
		if not Voyage.Market.eligible(world, harbor, protagonist):
			%Amount.hide()
			%Details.text = get_meta("cannot_invest")
			return
		var limit := Voyage.Market.industrial_limit(story, harbor)
		_limit_amount(limit)
		var invested := int(story.get("investments", {}).get(harbor.street, {}).get("industrial_pending", 0))
		%Details.text = get_meta("industry") % [Voyage.Market.industry(story, harbor), invested + int(%Amount.value), Voyage.Market.GOLD_PER_POINT]
		%Apply.disabled = limit == 0
		return
	if selection < 0:
		if work == Work.SELL and vessels.size() == 1:
			%Details.text = _sale_message(Sale.LAST)
		else:
			%Details.text = get_meta("no_plans" if work == Work.NEW else "no_ship")
		return
	if exchanging:
		var terms := _terms()
		if terms.is_empty():
			%Details.text = get_meta("cannot_apply")
			return
		var balance := money + int(terms.credit) - (int(%Bid.value) if work == Work.USED else 0)
		%Details.text = get_meta("trade") % [terms.credit, balance]
		%Details.text += "\n" + get_meta("trade_losses") % [terms.crew_loss, terms.gun_loss]
		if work == Work.USED:
			%Details.text = get_meta("price") % [terms.cost, terms.ship.hull] + "\n" + %Details.text
		else:
			%Apply.text = get_meta("collect")
		%Apply.disabled = balance < 0 or balance > 0xffffffff or (work == Work.USED and %ShipName.text.strip_edges().is_empty())
		return
	if yard_slot >= 0:
		var reserved: Dictionary = story.prepared_ships[str(yard_slot)]
		%Apply.text = get_meta("collect")
		if reserved.days > 0:
			%Details.text = get_meta("building") % reserved.days
		elif yard_slot > 0 and %Captain.selected < 0:
			%Details.text = get_meta("no_captain")
		else:
			%Details.text = get_meta("ready") % world.ship_types[selection].type_name
			%Apply.disabled = false
		return
	if _is_order(work):
		var design: Dictionary = world.ship_types[selection]
		var hull := Yard.Traffic.built_hull(design, _material()) if work == Work.NEW else Yard.used_hull(design)
		%Details.text = get_meta("price") % [int(%Bid.max_value), hull]
		if work == Work.NEW:
			var hold := int(design.capacity) - int(%Berths.value) - int(%Amount.value)
			%Details.text += "\n" + get_meta("build") % [hold, Yard.days(story, harbor, design)]
			if hold < 0:
				return
		if not Yard.can_order(story):
			%Details.text = get_meta("no_berth")
		elif work == Work.USED and %Captain.selected < 0:
			%Details.text += "\n" + str(get_meta("no_captain"))
		else:
			%Apply.disabled = %Bid.value > money or %ShipName.text.strip_edges().is_empty()
		return
	var vessel: Dictionary = vessels[selection]
	var spec: Dictionary = vessel.design
	if work == Work.FIGUREHEAD:
		var ship: Dictionary = story.flagship if vessel.slot == 0 else vessel.condition
		var names: PackedStringArray = Yard.LABELS.get_meta("figureheads")
		var kind: int = %Parts.get_selected_id()
		var price := Yard.part_price(work, kind)
		%Details.text = get_meta("figurehead") % [names[int(ship.get("figurehead", 0))], names[kind], price]
		%Apply.disabled = money < price
		return
	if work == Work.ARMAMENT:
		var kind: int = %Parts.get_selected_id()
		var limit := Yard.armament_limit(spec, kind)
		_limit_amount(limit)
		var names: PackedStringArray = Yard.LABELS.get_meta("armaments")
		var count := int(%Amount.value)
		var price := Yard.part_price(work, kind, count)
		%Details.text = get_meta("armament") % [names[int(spec.gun_type)], spec.guns, names[kind],
				count + (int(spec.guns) if kind == spec.gun_type else 0), maxi(0, price)]
		%Apply.disabled = limit == 0 or money < price
		return
	if work == Work.LAYOUT:
		var stores: Dictionary = story if vessel.slot == 0 else vessel.condition
		var hold := Yard.Traffic.hold_size(spec, _layout())
		var load_total := Yard.Stores.occupied(stores)
		var price := int(Yard.Traffic.layout_limits(spec.type_id).price)
		if hold < load_total:
			%Details.text = get_meta("full") % [load_total, hold]
			return
		%Details.text = get_meta("allocation") % [load_total, hold, price,
				maxi(0, int(stores.get("crew", 0)) - int(%Berths.value)), maxi(0, int(spec.guns) - int(%Amount.value))]
		%Apply.disabled = price > money
		return
	if work == Work.RENAME:
		%Details.text = get_meta("current_name") % vessel.name
		var ship_name: String = %ShipName.text.strip_edges()
		%Apply.disabled = ship_name.is_empty() or ship_name == vessel.name
		return
	var condition: Dictionary = vessel.condition
	var cost := Yard.quote(vessel, work, story, harbor, session.modern_rules)
	%Details.text = get_meta("condition") % [condition.hull, condition.max_hull]
	if work == Work.SELL:
		var step := sale[0]
		%Assignment.visible = step == Sale.SUCCESSOR
		%Assignment.get_node("Label").text = get_meta("successor")
		%Spacer.visible = not %Assignment.visible
		var prompt := _sale_message(step)
		if step == Sale.PRICE:
			prompt = prompt.replace("%ld", "%d") % cost
		var stores: Dictionary = story if vessel.slot == 0 else condition
		%Details.text += "\n" + get_meta("occupied") % [int(stores.get("crew", 0)), Yard.Stores.occupied(stores)]
		%Details.text += "\n" + prompt
		%Apply.text = get_meta("confirm_sale" if step == Sale.PRICE else "continue_sale")
		%Apply.disabled = cost <= 0 or money > 0xffffffff - cost or (vessel.slot == 0 and %Captain.selected < 0)
	else:
		var target := int(condition.max_hull) if work == Work.REPAIR else maxi(int(condition.max_hull), int(vessel.ceiling))
		%Details.text += "\n" + get_meta("performance") % [condition.turning, spec.turning, condition.drive, spec.drive]
		%Details.text += "\n" + (get_meta("repair") % [target, cost])
		%Apply.disabled = cost <= 0 or cost > money


func _sale_message(record: int) -> String:
	return "\n".join(messages[str(record)])


func _limit_amount(limit: int) -> void:
	%Amount.set_block_signals(true)
	%Amount.min_value = mini(limit, 1)
	%Amount.max_value = limit
	%Amount.set_block_signals(false)


func _layout() -> Dictionary:
	return {"crew": int(%Berths.value), "mounts": int(%Amount.value)}


func _stock_index() -> int:
	return %Subject.get_detail(%Subject.selected) if _work() == Work.USED else -1


func _terms() -> Dictionary:
	return Yard.trade_terms(story, world, harbor, %Captain.get_selected_id(), _stock_index())


func _trade_in() -> void:
	if not confirming:
		confirming = true
		%Apply.text = get_meta("check_trade")
		%Notice.text = get_meta("repack") if not _terms().unloaded.is_empty() else "\n".join(messages.get("167", []))
		return
	confirming = false
	var pending := story.duplicate(true)
	var terms := Yard.trade_in(pending, world, harbor, %Captain.get_selected_id(), _stock_index(),
			%ShipName.text, int(%Bid.value) if _work() == Work.USED else -1)
	if terms.is_empty():
		for field in ["scenario_seed", "yard_refused"]:
			if pending.has(field):
				story[field] = pending[field]
		_quote()
		_result(false)
		return
	loading = pending
	unloaded = terms.unloaded
	if unloaded.is_empty():
		_finish_loading()
		return
	%Work.hide()
	%Finish.show()
	%NameRow.hide()
	%Proposal.hide()
	%Amount.show()
	%Amount.prefix = get_meta("transfer_amount")
	%Assignment.get_node("Label").text = get_meta("assignments")[2]
	%Notice.text = get_meta("repack")
	vessels = Yard.fleet(loading, world)
	%Captain.clear()
	for i in vessels.size():
		%Captain.add_choice(vessels[i].name, i)
	%Captain.select(vessels.find_custom(func(row): return row.slot == terms.slot))
	_list_unloaded()


func _list_unloaded() -> void:
	%Subject.clear()
	for key in unloaded:
		var i := Yard.Stores.STORES.find(key)
		var caption: String
		if i >= 0:
			caption = get_meta("supplies")[i]
		else:
			caption = world.goods[int(key)].name if int(key) < world.goods.size() else get_meta("goods") % int(key)
		%Subject.add_choice(get_meta("remaining") % [caption, unloaded[key]], %Subject.item_count, key)
	_quote()
	%Subject.grab_focus()


func _destination() -> Dictionary:
	var slot: int = vessels[%Captain.get_selected_id()].slot
	return loading if slot == 0 else loading.escorts[str(slot)]


func _quote_loading() -> void:
	var target := _destination()
	var hold := int(vessels[%Captain.get_selected_id()].design.hold)
	var key: String = %Subject.get_detail(%Subject.selected)
	var limit := mini(int(unloaded[key]), Yard.Stores.load_limit(target, hold, key))
	_limit_amount(limit)
	%Details.text = get_meta("hold") % [Yard.Stores.occupied(target), hold, limit]
	%Cash.text = get_meta("cash") % int(loading.gold)
	%Finish.text = get_meta("finish")
	%Apply.text = get_meta("load")
	%Apply.disabled = limit == 0


func _load_goods() -> void:
	var key: String = %Subject.get_detail(%Subject.selected)
	var amount := int(%Amount.value)
	var hold := int(vessels[%Captain.get_selected_id()].design.hold)
	if amount > unloaded[key] or not Yard.Stores.load_units(_destination(), hold, key, amount):
		return
	confirming = false
	unloaded[key] -= amount
	if unloaded[key] == 0:
		unloaded.erase(key)
	if unloaded.is_empty():
		_finish_loading()
	else:
		_list_unloaded()


func _finish_loading() -> void:
	if loading.is_empty():
		return
	if not unloaded.is_empty() and not confirming:
		confirming = true
		%Finish.text = get_meta("abandon")
		%Notice.text = get_meta("discard")
		return
	story.clear()
	story.merge(loading)
	_reset_loading()
	_result(true)


func _reset_loading() -> void:
	loading = {}
	unloaded = {}
	confirming = false
	%Finish.hide()
	%Work.show()


func _apply() -> void:
	if not is_visible_in_tree() or %Apply.disabled:
		return
	if not loading.is_empty():
		_load_goods()
		return
	if exchanging:
		_trade_in()
		return
	var work := _work()
	var selection: int = %Subject.get_selected_id()
	var completed: bool
	if yard_slot >= 0:
		completed = Yard.collect(story, world, harbor.id, protagonist, %Captain.get_selected_id())
	elif work == Work.NEW:
		completed = Yard.order(story, world, harbor, selection, %ShipName.text, _material(), _layout(), int(%Bid.value))
	elif work == Work.USED:
		completed = Yard.buy(story, world, harbor, _stock_index(),
				%Captain.get_selected_id(), %ShipName.text, int(%Bid.value))
	elif work == Work.RENAME:
		completed = Yard.rename_ship(story, int(vessels[selection].slot), %ShipName.text)
	elif work == Work.INDUSTRY:
		completed = Voyage.Market.invest_in_industry(world, story, harbor, protagonist, int(%Amount.value))
	elif work in [Work.FIGUREHEAD, Work.ARMAMENT]:
		completed = Yard.install(story, world, int(vessels[selection].slot), work, %Parts.item_count,
				%Parts.get_selected_id(), int(%Amount.value))
	elif work == Work.LAYOUT:
		completed = Yard.rearrange(story, world, int(vessels[selection].slot), _layout())
	else:
		if work == Work.SELL and sale[0] != Sale.PRICE:
			sale.pop_front()
			_quote()
			if %Assignment.visible:
				%Captain.grab_focus()
			else:
				%Apply.grab_focus()
			return
		completed = Yard.service(story, world, int(vessels[selection].slot), work, harbor,
				work == Work.SELL and sale[0] == Sale.PRICE, %Captain.get_selected_id(), session.modern_rules)
	_result(completed, selection)


func _result(completed: bool, selection := -1) -> void:
	advised = false
	if _work() == Work.USED:
		%Work.set_item_disabled(%Work.get_item_index(Work.USED), not _has_used_ships())
	if story.get("yard_refused", false):
		%Notice.text = get_meta("refused")
		%Work.hide()
		$Rows/Ledger.hide()
		%Back.grab_focus()
		return
	if not completed and %Proposal.visible:
		%Notice.text = get_meta("bid_low")
		%Bid.get_line_edit().grab_focus()
		return
	%Notice.text = get_meta("completed" if completed else "cannot_apply")
	_list_subjects(selection if _work() != Work.SELL else -1)
	_return_to_list()


func close() -> void:
	if not loading.is_empty():
		_reset_loading()
		_open_service()
		_return_to_list()
		return
	if not sale.is_empty() and sale[0] != Sale.SHIP:
		%Notice.text = _sale_message(Sale.DECLINED) if sale[0] == Sale.PRICE else ""
		_select_subject()
		_return_to_list()
		return
	if confirming:
		_quote()
		_return_to_list()
		return
	hide()
	%Work.show()
	$Rows/Ledger.show()
	closed.emit()
