extends PanelContainer

signal closed

const Language := preload("res://src/game_language.gd")
const Counter := preload("res://src/port_counter.gd")
const Bank := preload("res://src/bank_account.gd")
var story: Dictionary
var visit: Dictionary
var texts
var items: Array
var is_bank: bool
var bargained := false


func _ready() -> void:
	%Amount.setup(%Apply, %Maximum, %Work.focus_selection)
	%Work.item_selected.connect(func(_index):
		%Notice.text = ""
		_list_items())
	%Item.item_selected.connect(func(_index):
		%Notice.text = ""
		_quote())
	%Amount.value_changed.connect(func(_amount): _quote())
	%Bargain.pressed.connect(_bargain)
	%Apply.pressed.connect(_apply)
	%Back.pressed.connect(close)


func begin(pending: Dictionary, facility: String, opening) -> bool:
	is_bank = facility == "bank"
	var labels: Array = opening.counter_labels[facility]
	var actions := Bank.Work.values() if is_bank else Counter.Shopping.values()
	if labels.size() != actions.size():
		return false
	if not is_bank:
		var catalog = Language.read("res://assets/generated/combat/combat.json")
		if not catalog is Dictionary or not catalog.get("items") is Array:
			return false
		items = catalog.items
	visit = pending
	story = visit.story
	texts = opening
	%Work.clear()
	for work: int in actions:
		%Work.add_item(labels[work], work)
		%Work.get_child(work).size_flags_horizontal = SIZE_EXPAND_FILL
	%Item.visible = not is_bank
	$Rows/Payment.visible = is_bank
	$Rows/Actions.size_flags_vertical = SIZE_EXPAND | SIZE_SHRINK_END if is_bank else SIZE_FILL
	%Notice.text = ""
	_list_items()
	show()
	focus_order()
	return true


func focus_order() -> void:
	if is_bank and not %Apply.disabled:
		%Amount.get_line_edit().grab_focus()
	elif %Item.visible and %Item.selected >= 0:
		%Item.grab_focus()
	else:
		%Work.focus_selection()


func _list_items(preferred := -1) -> void:
	if not is_bank:
		%Item.clear()
		var listed := Counter.for_sale(story, visit.port) if %Work.get_selected_id() == Counter.Shopping.BUY else Counter.Equipment.carried(story)
		var seen := {}
		for id: int in listed:
			if id not in seen and id >= 0 and id < items.size():
				seen[id] = true
				%Item.add_choice(items[id].name, id)
		var index: int = %Item.get_item_index(preferred) if preferred in seen else -1
		if index >= 0:
			%Item.select(index)
			%Item.ensure_current_is_visible()
	_quote()


func _quote() -> void:
	bargained = false
	%Bargain.hide()
	var work: int = %Work.get_selected_id()
	var gold := int(story.get("gold", 0))
	%Apply.text = %Work.get_item_text(%Work.selected)
	var summary: String = get_meta("cash") % gold
	if is_bank:
		var ledger := Bank.account(story)
		%Cash.text = summary + get_meta("account") % [ledger.balance, ledger.debt]
		var offer := Bank.quote(story, work)
		var limit := int(offer.limit)
		if offer.has("message"):
			%Notice.text = texts.page(offer.message, texts.service_messages)
		%Amount.set_limit(limit)
		%Maximum.disabled = limit == 0
		%Quote.text = get_meta("limit") % limit
		if work == Bank.Work.DEPOSIT or work == Bank.Work.BORROW:
			var rate := Bank.DEPOSIT_RATE if work == Bank.Work.DEPOSIT else Bank.DEBT_RATE
			%Quote.text += get_meta("interest") % rate
		%Apply.disabled = limit == 0
		return
	%Cash.text = summary + get_meta("pack") % [Counter.Equipment.carried(story).size(), Counter.Equipment.PACK_SLOTS]
	%Apply.disabled = true
	var id: int = %Item.get_selected_id()
	if id < 0:
		%Quote.text = get_meta("no_items")
		return
	var offer := Counter.quote(visit, items, work, id)
	if not offer.has("price"):
		%Quote.text = texts.page(offer.message, texts.service_messages).replace("\n", "") if offer.has("message") else get_meta("unavailable")
		return
	%Quote.text = get_meta("price") % offer.price
	%Apply.disabled = false
	%Bargain.visible = work == Counter.Shopping.SELL


func _bargain() -> void:
	if not %Bargain.is_visible_in_tree() or %Apply.disabled:
		return
	bargained = Counter.bargain(visit)
	if bargained:
		var offer := Counter.quote(visit, items, Counter.Shopping.SELL, %Item.get_selected_id(), true)
		%Quote.text = get_meta("price") % offer.price
	%Notice.text = get_meta("higher" if bargained else "firm")
	%Bargain.hide()
	%Apply.grab_focus()


func _apply() -> void:
	if not is_visible_in_tree() or %Apply.disabled:
		return
	var work: int = %Work.get_selected_id()
	var id: int = %Item.get_selected_id()
	var completed := Bank.transact(story, work, int(%Amount.value)) if is_bank else Counter.shop(visit, items, work, id, bargained)
	_list_items(id)
	if is_bank and not completed and work == Bank.Work.WITHDRAW:
		%Notice.text = texts.page(109, texts.service_messages)
	else:
		%Notice.text = get_meta("completed" if completed else "unavailable")
	if %Apply.disabled:
		%Work.focus_selection()


func close() -> void:
	hide()
	closed.emit()
