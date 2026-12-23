extends PanelContainer

signal closed

const Voyage := preload("res://src/voyage.gd")
const Event := preload("res://src/scenario_event.gd")
const Contracts := preload("res://src/navigator_contract.gd")
const Maps := preload("res://src/cartography.gd")
const Contact := preload("res://src/tavern_contact.gd")
enum Work { HIRE, DISMISS, TOAST, INTERVIEW, CONTACT, GAMES }
const MAX_DRINKS := 50 # MAIN 0x2A582
var pending: Dictionary
var available := 0
var appeal: int
var commerce: int
var hired: int
var price := 0
var drink_price := 0
var city_id := -1
var captain: int
var inn: bool
var opening
var world: Dictionary
var elsewhere: bool
var proposal := {}
var contact: Contact
@onready var tavern_leave: String = %MapBack.text if has_node("%MapBack") else $GamesPanel/Back.text
@onready var crew_amount: String = $Rows/AmountLabel.text


func _ready() -> void:
	$Rows/Vessel.item_selected.connect(_select)
	$Rows/Vessel.item_activated.connect(func(_index): _focus_order())
	$Rows/People.item_selected.connect(func(_index): _describe_candidate())
	$Rows/People.item_activated.connect(func(_index): _focus_order())
	$Rows/Work.item_selected.connect(_choose_work)
	$Rows/Work.resized.connect(_fit_commands)
	$Rows/Work.visibility_changed.connect(_fit_commands)
	$Contact.closed.connect(_close_activity)
	$GamesPanel.closed.connect(_close_activity)
	$Rows/Quantity.setup($Rows/Hire, $Rows/Maximum, _focus_list)
	$Rows/Quantity.value_changed.connect(func(_amount): _preview())
	$Rows/Hire.pressed.connect(_apply)
	$Rows/Interview/Drink.pressed.connect(_interview.bind(true))
	$Rows/Interview/Information.pressed.connect(_interview.bind(false))


func _fit_commands() -> void:
	# Grow above the ledger so wrapping keeps both columns and their translation paths intact.
	var work: HFlowContainer = $Rows/Work
	var extra := maxf(0.0, work.size.y - $Rows/Leave.size.y) if work.is_visible_in_tree() else 0.0
	var shift := extra + offset_top
	if is_zero_approx(shift):
		return
	offset_top = -extra
	for field: Control in $Rows.get_children():
		if field not in [work, $Rows/Leave, $Rows/Inn]:
			field.offset_top += shift
			field.offset_bottom += shift


@warning_ignore("integer_division")
func begin(visit: Dictionary, source, charts: Dictionary, at_inn := false) -> bool:
	if not charts.has("captain_charm") or not Event._in_range(visit.port, charts.ports.size()):
		return false
	world = charts
	var city: Dictionary = world.ports[visit.port]
	if not city.has("commercial_value"):
		return false
	pending = visit.story
	opening = source
	captain = visit.protagonist_id
	city_id = visit.port
	inn = at_inn
	proposal = {}
	$Rows.show()
	$Contact.hide()
	$GamesPanel.hide()
	$Rows/Work.visible = not inn
	$Rows/Leave.text = $Rows/Leave.get_meta("inn") if inn else tavern_leave
	$Rows/Inn.text = opening.interview_label
	$Rows/Inn.visible = inn
	$Rows/Work.clear()
	$Rows/Vessel.clear()
	if inn:
		_select(-1)
		show()
		_focus_list()
		return true
	# MAIN 0x2BC73 and 0x29B70. The base offer uses charm, port commerce and rank.
	appeal = Event.captain_stat(pending, captain, "charm") / 3
	commerce = Voyage.Market.commerce(pending, city)
	hired = 0
	_refresh_offer()
	price = 5 + commerce / 20
	drink_price = Contracts.DRINK_PRICES[Contracts.drink_type(city_id)]
	contact = Contact.new(visit, source, charts)
	for i in Work.size():
		$Rows/Work.add_item(source.tavern_labels[i])
		$Rows/Work.get_child(i).add_theme_font_size_override("font_size", 13)
	$Rows/Work.set_item_disabled(Work.CONTACT, contact.id < 0)
	var fleet: bool = pending.has("flagship") and int(pending.get("flagship_status", 0x10)) & 0x10
	$Rows/Work.set_item_disabled(Work.HIRE, not fleet or pending.get("tavern_hired", false))
	$Rows/Work.set_item_disabled(Work.DISMISS, not fleet)
	for slot in Voyage.Stores.slots(pending) if fleet else []:
		if slot == 0:
			_add_ship(pending, "", int(Voyage.Traffic.design(world, pending.flagship).crew_capacity))
		else:
			var escort: Dictionary = pending.escorts[str(slot)]
			_add_ship(escort, str(slot), int(Voyage.Traffic.design(world, escort).crew_capacity))
	show()
	_return_to_work()
	return true


@warning_ignore("integer_division")
func _refresh_offer() -> void:
	available = maxi(0, mini(appeal * commerce / 500, appeal * (1 + int(pending.get("rank", 0)))) - hired)


func _choose_work(index: int) -> void:
	if index == Work.GAMES:
		$Rows.hide()
		$GamesPanel.begin(pending, opening)
		return
	if index == Work.CONTACT and contact.id >= 0:
		$Rows.hide()
		$Contact.begin(contact, get_parent())
		return
	_select($Rows/Vessel.selected)
	_focus_list()


func _return_to_work() -> void:
	$Rows.show()
	$Rows/Work.select(Work.TOAST if $Rows/Work.is_item_disabled(Work.HIRE) else Work.HIRE)
	_select($Rows/Vessel.selected)
	$Rows/Work.focus_selection()


func _close_activity() -> void:
	hide()
	$Rows.show()
	closed.emit()


func _add_ship(ship: Dictionary, slot: String, capacity: int) -> void:
	$Rows/Vessel.add_choice(_crew_label(ship, capacity), int(slot) if slot else 0, [slot, capacity])


func _crew_label(ship: Dictionary, capacity: int) -> String:
	var vessel: Dictionary = ship.get("flagship", ship)
	return $Rows/Vessel.get_meta("status") % [vessel.name, int(ship.get("crew", 0)), capacity]


func _focus_list() -> void:
	if $Rows/Hint.visible:
		$Rows/Quantity.get_line_edit().grab_focus()
		return
	var list: ItemList = $Rows/People if $Rows/People.visible else $Rows/Vessel
	if list.item_count > 0:
		list.grab_focus()
	elif inn:
		$Rows/Leave.grab_focus()
	else:
		$Rows/Work.focus_selection()


func _focus_order() -> void:
	if $Rows/Interview.visible:
		($Rows/Interview/Information if inn else $Rows/Interview/Drink).grab_focus()
		return
	if $Rows/Hire.disabled:
		return
	if $Rows/Quantity.visible:
		$Rows/Quantity.get_line_edit().grab_focus()
	else:
		$Rows/Hire.grab_focus()


func _preview() -> void:
	var work: int = $Rows/Work.selected
	var unit := price if work == Work.HIRE else (drink_price if work == Work.TOAST else 0)
	var cost := int($Rows/Quantity.value) * unit
	$Rows/Preview.text = $Rows/Preview.get_meta("cost") % [cost, int(pending.gold) - cost]
	if $Rows/Quantity.visible:
		$Rows/Hire.disabled = $Rows/Quantity.value <= 0


@warning_ignore("integer_division")
func _select(index: int) -> void:
	var work: int = Work.INTERVIEW if inn else $Rows/Work.selected
	$Rows/Interview.hide()
	$Rows/Hire.show()
	$Rows/People.visible = work == Work.INTERVIEW
	$Rows/Vessel.visible = work in [Work.HIRE, Work.DISMISS]
	$Rows/Hint.visible = work == Work.TOAST
	$Rows/Quantity.visible = work != Work.INTERVIEW
	$Rows/AmountLabel.text = $Rows/AmountLabel.get_meta("bottles") if work == Work.TOAST else crew_amount
	$Rows/Maximum.visible = $Rows/Quantity.visible
	$Rows/AmountLabel.visible = $Rows/Quantity.visible
	$Rows/Preview.visible = $Rows/Quantity.visible
	$Rows/Cash.text = $Rows/Cash.get_meta("format") % pending.gold
	if work == Work.INTERVIEW:
		_list_candidates()
		_describe_candidate()
		return
	var limit: int
	if work == Work.TOAST:
		limit = mini(MAX_DRINKS, int(pending.gold) / drink_price)
		$Rows/Quote.text = _message(19) % [get_meta("drink_names")[Contracts.drink_type(city_id)], drink_price]
		$Rows/Hint.text = $Rows/Hint.get_meta("offer") % available if not $Rows/Work.is_item_disabled(Work.HIRE) else ""
	else:
		var row: Array = $Rows/Vessel.get_detail(index)
		var ship: Dictionary = pending if row[0] == "" else pending.escorts[row[0]]
		var crew := int(ship.get("crew", 0))
		$Rows/Vessel.set_item_text(index, _crew_label(ship, int(row[1])))
		if work == Work.DISMISS:
			limit = maxi(0, crew - int(row[0] == ""))
			$Rows/Quote.text = $Rows/Quote.get_meta("dismiss") % [crew, int(row[1]), limit]
		else:
			limit = mini(available, mini(int(row[1]) - crew, int(pending.gold) / price))
			if pending.gold < 10: # MAIN 0x29AC4 checks the minimum cash before the quote.
				limit = 0
			$Rows/Quote.text = $Rows/Quote.get_meta("format") % [crew, int(row[1]), maxi(0, limit), price]
	$Rows/Hire.text = $Rows/Work.get_item_text($Rows/Work.selected)
	$Rows/Quantity.max_value = maxi(0, limit)
	$Rows/Quantity.value = mini(1, maxi(0, limit))
	$Rows/Hire.disabled = limit <= 0
	$Rows/Maximum.disabled = limit <= 0
	_preview()


@warning_ignore("integer_division")
func _apply() -> void:
	if not $Rows/Hire.is_visible_in_tree() or $Rows/Hire.disabled:
		return
	if $Rows/People.visible:
		_sign_navigator()
		return
	_focus_list()
	var work: int = $Rows/Work.selected
	var count := int($Rows/Quantity.value)
	var index := int($Rows/Vessel.selected)
	if count <= 0 or count > $Rows/Quantity.max_value:
		return
	if work == Work.TOAST:
		# MAIN 0x2A59B divides before applying charm. Only this visit's recruitment changes.
		var rounds := count * 200 / maxi(1, commerce)
		appeal = mini(100, appeal + rounds * Event.captain_stat(pending, captain, "charm") / 10)
		pending.gold -= count * drink_price
		_refresh_offer()
		_select(index)
		$Rows/Hint.text += "\n" + contact.toast(rounds)
		return
	var row: Array = $Rows/Vessel.get_detail(index)
	var ship: Dictionary = pending if row[0] == "" else pending.escorts[row[0]]
	var before := int(ship.get("crew", 0))
	if work == Work.DISMISS:
		ship.crew = before - count
		_select(index)
		return
	pending.gold -= count * price
	# MAIN 0x29FAA sets bit 0 after distribution. Keep the remaining offer for other ships here.
	pending.tavern_hired = true
	hired += count
	available -= count
	ship.crew = before + count
	# MAIN 0x29F6D weights new crew at morale 60.
	ship.morale = (before * int(ship.get("morale", 100)) + count * 60) / int(ship.crew)
	_select(index)


func _message(id: int) -> String:
	return opening.page(id, opening.service_messages)


func _list_candidates() -> void:
	$Rows/People.clear()
	var visitors := Contracts.visitors(pending, world, captain, city_id, inn)
	elsewhere = visitors.elsewhere
	for id in visitors.people:
		var sailor := Contracts.person(pending, id)
		$Rows/People.add_choice("%s・%s" % [sailor.name, sailor.surname], id)


func _describe_candidate(greet := true) -> void:
	var id: int = $Rows/People.get_selected_id()
	$Rows/Interview.hide()
	$Rows/Hire.hide()
	if id < 0:
		$Rows/Quote.text = _message((68 if elsewhere else 67) if inn else 39)
		return
	var sailor := Contracts.person(pending, id)
	var own: bool = id in Event._roster(pending) or sailor.fleet == Contracts.person(pending, captain).fleet
	var pirate := int(sailor.fleet) in range(Contracts.PIRATE_FLEET, Contracts.PIRATE_FLEET + 10)
	if greet and (own or pirate):
		var rng := Contracts.RandomSource.new(Contracts.RandomSource.service_seed(pending))
		var record := (69 if inn else 134) + rng.below(3) if own else 859 + rng.below(2)
		pending.scenario_seed = rng.state
		$Rows/Quote.text = _message(record)
	else:
		$Rows/Quote.text = $Rows/Quote.get_meta("profile") % [sailor.seamanship, sailor.knowledge, sailor.intuition,
				sailor.sailing_level, sailor.sword_level]
	if own or (pirate and inn):
		return
	var labels: Array = opening.inn_interview if inn else opening.tavern_interview
	$Rows/Interview/Drink.visible = not inn
	if not inn:
		var drink := Contracts.drink_type(city_id)
		$Rows/Interview/Drink.text = $Rows/Interview/Drink.get_meta("price") % [labels[0], Contracts.DRINK_PRICES[drink]]
	$Rows/Interview/Information.text = labels[int(not inn)]
	$Rows/Interview.show()
	$Rows/Hire.text = labels[1 + int(not inn)]
	$Rows/Hire.disabled = false
	$Rows/Hire.show()


func _receipt(text: String) -> void:
	$Rows/Cash.text = $Rows/Cash.get_meta("format") % pending.gold
	$Rows/Quote.text = text


# All three approaches can reach the same mission contact (MAIN 0x2A978, 0x2AAA7, 0x2AD13).
func _mission(id: int) -> bool:
	var offer := Maps.mission_map(pending, id)
	if not offer.is_empty():
		if offer.item in Event.Equipment.carried(pending):
			_receipt(_message(879))
		else:
			var treasure := Event.Records.display_name([17, offer.treasure, 0], pending)
			_prompt({"id": id}, _message(604) % treasure + "\n" + _message(605))
		return true
	var debt := Contracts.collect_debt(pending, captain, id)
	if debt.is_empty():
		return false
	var sailor := Contracts.person(pending, id)
	var greeting := _message(608) % [sailor.name, sailor.surname]
	if debt.escaped:
		_list_candidates()
		_prompt({"reply": 613}, greeting + "\n" + _message(610))
	else:
		_prompt({"reply": 614}, greeting + "\n" + _message(609) % debt.bars)
	return true


func _interview(drink: bool) -> void:
	if not $Rows/Interview.is_visible_in_tree() or (drink and inn):
		return
	var id: int = $Rows/People.get_selected_id()
	if id < 0:
		return
	if drink and not Contracts.buy_drink(pending, city_id):
		_receipt(_message(76))
		return
	if _mission(id):
		return
	if drink:
		var result := Contracts.treat(pending, captain, id)
		var reply := _message(result.message)
		if not result.talent.is_empty():
			reply += "\n" + _message(46) + _message(139) % get_meta("attributes")[result.talent]
		_receipt(reply)
		return
	var hint := Contracts.information(pending, city_id)
	if hint.has("drink"):
		_receipt(_message(hint.message) % get_meta("drink_names")[hint.drink])
	else:
		var city := Event.Records.display_name([12, hint.port, 4], pending)
		if hint.has("id"):
			_receipt(_message(hint.message) % [city, Event.Records.display_name([3, hint.id, 13], pending)])
		else:
			_receipt(_message(hint.message) % city)


func _prompt(offer: Dictionary, text: String) -> void:
	proposal = offer
	_receipt(text)
	$Rows/Interview.hide()
	$Rows/Work.hide()
	$Rows/People.focus_mode = Control.FOCUS_NONE
	$Rows/People.mouse_filter = Control.MOUSE_FILTER_IGNORE
	$Rows/Leave.visible = not offer.has("reply")
	$Rows/Leave.text = $Rows/Leave.get_meta("decline")
	$Rows/Hire.text = $Rows/Hire.get_meta("next" if offer.has("reply") else "accept")
	$Rows/Hire.grab_focus()


func _end_offer(text: String) -> void:
	proposal = {}
	$Rows/People.focus_mode = Control.FOCUS_ALL
	$Rows/People.mouse_filter = Control.MOUSE_FILTER_STOP
	$Rows/Work.visible = not inn
	$Rows/Leave.show()
	$Rows/Leave.text = $Rows/Leave.get_meta("inn") if inn else tavern_leave
	_describe_candidate(text.is_empty())
	if not text.is_empty():
		_receipt(text)
	_focus_list()


func cancel_offer() -> bool:
	if $GamesPanel.visible:
		$GamesPanel.back()
		return true
	if $Contact.visible:
		$Contact.back()
		return true
	if proposal.is_empty():
		return false
	_end_offer(_message(proposal.reply) if proposal.has("reply") else (_message(143) if proposal.has("salary") else ""))
	return true


func _sign_navigator() -> void:
	if not proposal.is_empty():
		if proposal.has("reply"):
			_end_offer(_message(proposal.reply))
		elif proposal.has("salary"):
			var signed := Contracts.sign(pending, captain, proposal)
			_end_offer(_message(144 if signed else 49))
		else:
			var lines := PackedStringArray()
			for record in Maps.buy_map(pending, proposal.id):
				lines.append(_message(record))
			_end_offer("\n".join(lines))
		return
	var id: int = $Rows/People.get_selected_id()
	if id < 0 or _mission(id):
		return
	var offer := Contracts.offer(pending, captain, id, inn)
	if offer.has("salary"):
		_prompt(offer, _message(offer.message) % offer.salary)
	else:
		_receipt(_message(offer.message))
