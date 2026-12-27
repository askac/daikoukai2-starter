extends PanelContainer

signal closed
signal speaker_page(speaker: Dictionary, text: String, labels: PackedStringArray, actions: Array[Callable], cancel: Callable)

const Voyage := preload("res://src/voyage.gd")
const Event := preload("res://src/scenario_event.gd")
const Management := preload("res://src/fleet_management.gd")
const Contracts := preload("res://src/navigator_contract.gd")
const Maps := preload("res://src/cartography.gd")
const Contact := preload("res://src/tavern_contact.gd")
const CommandStrip := preload("res://src/ui/command_strip.gd")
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
var visitor_id := -1
var contact: Contact
@onready var tavern_leave: String = %MapBack.text if has_node("%MapBack") else $GamesPanel/Back.text
@onready var crew_amount: String = $Rows/AmountLabel.text


func _ready() -> void:
	$Rows/Vessel.item_selected.connect(_select)
	$Rows/Vessel.item_activated.connect(func(_index): _focus_order())
	$Rows/People.item_activated.connect(_talk)
	$Rows/People.item_clicked.connect(func(row, _position, button):
		if button == MOUSE_BUTTON_LEFT:
			_talk(row))
	$Rows/Work.item_selected.connect(_choose_work)
	$Rows/Work.resized.connect(_fit_commands)
	$Rows/Work.sort_children.connect(_link_focus)
	$Rows/Work.visibility_changed.connect(_fit_commands)
	$Contact.closed.connect(_close_activity)
	$GamesPanel.closed.connect(_close_activity)
	$Rows/Quantity.setup($Rows/Hire, $Rows/Maximum, _back_from_amount)
	$Rows/Quantity.value_changed.connect(func(_amount): _preview())
	$Rows/Hire.pressed.connect(_apply)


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
	visitor_id = -1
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
		$GamesPanel.begin(pending, opening, get_parent(), Contracts.person(pending, captain))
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


func _back_from_amount() -> void:
	if $Rows/Vessel.visible:
		$Rows/Vessel.grab_focus()
	else:
		$Rows/Work.focus_selection()


func _link_focus() -> void:
	var work: CommandStrip = $Rows/Work
	var home: Button = $Rows/Leave if inn or work.selected < 0 else work.get_child(work.selected)
	var list: ItemList = $Rows/People if $Rows/People.visible else $Rows/Vessel
	var field: LineEdit = $Rows/Quantity.get_line_edit()
	var action: Button = $Rows/Hire
	var maximum: Button = $Rows/Maximum
	CommandStrip.link_rows(work, $Rows/Leave, list if list.visible else field)
	if list.visible:
		CommandStrip.link(list, list, action if list == $Rows/People else field, home, list)
	if list == $Rows/People:
		CommandStrip.link(action, list, action, home, action)
		return
	var previous: Control = list if list.visible else home
	var keypad: Button = $Rows/Quantity.keypad
	var next: Control = maximum if not maximum.disabled else field
	if keypad and not keypad.disabled:
		CommandStrip.link(keypad, field, next, home, action if not action.disabled else keypad)
		next = keypad
	CommandStrip.link(field, previous, next, home, field)
	CommandStrip.link(maximum, field, maximum, home, action if not action.disabled else maximum)
	CommandStrip.link(action, previous, action, field, action)


func _focus_list() -> void:
	if $Rows/Hint.visible:
		$Rows/Quantity.get_line_edit().grab_focus()
		return
	var list: ItemList = $Rows/People if $Rows/People.visible else $Rows/Vessel
	if list.item_count > 0:
		list.grab_focus()
	elif $Rows/People.visible:
		_no_visitors()
	else:
		$Rows/Work.focus_selection()


func _focus_order() -> void:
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
		_link_focus()


@warning_ignore("integer_division")
func _select(index: int) -> void:
	var work: int = Work.INTERVIEW if inn else $Rows/Work.selected
	$Rows/Hire.show()
	$Rows/People.visible = work == Work.INTERVIEW
	$Rows/Quote.visible = work != Work.INTERVIEW
	$Rows/Vessel.visible = work in [Work.HIRE, Work.DISMISS]
	$Rows/Hint.visible = work == Work.TOAST
	$Rows/Quantity.visible = work != Work.INTERVIEW
	$Rows/AmountLabel.text = $Rows/AmountLabel.get_meta("bottles") if work == Work.TOAST else crew_amount
	$Rows/Maximum.visible = $Rows/Quantity.visible
	$Rows/AmountLabel.visible = $Rows/Quantity.visible
	$Rows/Preview.visible = $Rows/Quantity.visible
	$Rows/Cash.text = $Rows/Cash.get_meta("format") % pending.gold
	if work == Work.INTERVIEW:
		$Rows/Quote.text = ""
		_list_candidates()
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
		_talk($Rows/People.selected)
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


# MAIN 0x2AEDB and 0x2D25A use list 0x86. Its row at 0x1848F prints only the name.
func _list_candidates() -> void:
	$Rows/People.clear()
	var visitors := Contracts.visitors(pending, world, captain, city_id, inn)
	elsewhere = visitors.elsewhere
	for id in visitors.people:
		var sailor := Contracts.person(pending, id)
		$Rows/People.add_choice("%s・%s" % [sailor.name, sailor.surname], id)
	$Rows/Hire.visible = $Rows/People.get_selected_id() >= 0
	$Rows/Hire.text = opening.interview_label if inn else $Rows/Work.get_item_text(Work.INTERVIEW)
	$Rows/Hire.disabled = false
	_link_focus()


# MAIN 0x2AEAB and 0x2D080 use an attendant for a tip, otherwise a crew report.
func _no_visitors() -> void:
	var tip := elsewhere if inn else appeal >= 50
	var record := (68 if tip else 67) if inn else (38 if tip else 39)
	var speaker := {}
	if not tip:
		# MAIN 0xD3FE searches the roster by post.
		for post in Management.POSTS + [Management.Role.CAPTAIN, Management.Role.SAILOR]:
			var id := Management.holder(pending, post)
			if id >= 0:
				speaker = Contracts.person(pending, id)
				break
	var actions: Array[Callable] = [_close_activity]
	speaker_page.emit(speaker, _message(record), [$Rows/Hire.get_meta("next")], actions, _close_activity)


func in_interview() -> bool:
	return visitor_id >= 0


func _speak(text: String, labels: PackedStringArray, actions: Array[Callable], player := false,
		cancel := Callable()) -> void:
	$Rows/Cash.text = $Rows/Cash.get_meta("format") % pending.gold
	var speaker := Contracts.person(pending, captain if player else visitor_id)
	speaker_page.emit(speaker, text, labels, actions, cancel if cancel.is_valid() else _finish_interview)


func _continue_with(text: String, action: Callable, player := false, cancel := Callable()) -> void:
	_speak(text, [$Rows/Hire.get_meta("next")], [action], player, cancel)


func _finish_interview() -> void:
	visitor_id = -1
	_focus_list()


# MAIN 0x2AF06 and 0x2D27D open a portrait only after confirming the list entry.
func _talk(row: int) -> void:
	if in_interview() or not $Rows/People.is_visible_in_tree() or row < 0:
		return
	visitor_id = $Rows/People.get_item_id(row)
	var sailor := Contracts.person(pending, visitor_id)
	var own: bool = visitor_id in Event._roster(pending) or sailor.fleet == Contracts.person(pending, captain).fleet
	var pirate := int(sailor.fleet) in range(Contracts.PIRATE_FLEET, Contracts.PIRATE_FLEET + Voyage.Stores.FLEET_SLOTS)
	if own or pirate:
		var rng := Contracts.RandomSource.new(Contracts.RandomSource.service_seed(pending))
		var record := (69 if inn else 134) + rng.below(3) if own else 859 + rng.below(2)
		pending.scenario_seed = rng.state
		var greeting := _message(record)
		_continue_with(greeting, _finish_interview if own or inn else _orders.bind(greeting))
	else:
		_continue_with(_message(72 if inn else 41), _introduce)


# MAIN 0x2A67F and 0x2D15C share the fleet split but use different message and menu banks.
@warning_ignore("integer_division")
func _introduce() -> void:
	var sailor := Contracts.person(pending, visitor_id)
	var fleet := int(sailor.fleet)
	var nation := fleet / Voyage.Stores.FLEET_SLOTS
	var countries: Array = Event.Records.guild_info.countries
	var text := _message(75 if inn else 43)
	if Event._in_range(nation, countries.size()):
		var slot := fleet % Voyage.Stores.FLEET_SLOTS
		var group := 0 if slot == 0 else (1 if slot < Event.CONTACT_GROUPS[1] else 2)
		var fleets: Array = opening.inn_fleets if inn else opening.guest_fleets
		var role := int(sailor.role)
		var fields := [countries[nation], fleets[group]]
		if role != Management.Role.ADMIRAL:
			var roles: PackedStringArray = %FleetManifest.get_node("%Book").get_meta("roles")
			fields.append(roles[role] if Event._in_range(role, roles.size()) else roles[0])
		fields.append(sailor.name)
		text = ("" if inn else _message(42)) + _message((73 if inn else 137) + int(role != Management.Role.ADMIRAL)) % fields
	if inn:
		_orders(text)
	else:
		_continue_with(text, _orders.bind(text))


func _orders(text: String) -> void:
	var labels := PackedStringArray(opening.inn_interview if inn else opening.tavern_interview)
	labels.resize(2 if inn else 3)
	var actions: Array[Callable] = [_interview.bind(false), _invite, _finish_interview]
	if not inn:
		# Preserve the original catalog path for existing translations.
		labels[0] = $Rows/Interview/Drink.get_meta("price") % [labels[0], drink_price]
		actions.push_front(_interview.bind(true))
	labels.append(tavern_leave)
	_speak(text, labels, actions)


# MAIN 0x2AE81 loops at the tavern. The inn returns to the list at 0x2D251.
func _receipt(text: String, done := false) -> void:
	_continue_with(text, _finish_interview if inn or done else _orders.bind(text))


func _question(text: String, accept: Callable, reject: Callable) -> void:
	_speak(text, [$Rows/Hire.get_meta("accept"), $Rows/Leave.get_meta("decline")], [accept, reject], false, reject)


# All three approaches can reach the same mission contact (MAIN 0x2A978, 0x2AAA7, 0x2AD13).
func _mission(id: int) -> bool:
	var offer := Maps.mission_map(pending, id)
	if not offer.is_empty():
		if offer.item in Event.Equipment.carried(pending):
			_receipt(_message(879))
		else:
			var treasure := Event.Records.display_name([17, offer.treasure, 0], pending)
			_continue_with(_message(604) % treasure, _offer_map)
		return true
	var bars := Contracts.debt_bars(pending, id)
	if bars < 0:
		return false
	var sailor := Contracts.person(pending, id)
	var greeting := _message(608) % [sailor.name, sailor.surname]
	_continue_with(greeting, _debt_reply.bind(bars), true)
	return true


func _offer_map() -> void:
	_question(_message(605), _buy_map, _finish_interview if inn else _orders.bind(""))


func _buy_map() -> void:
	var records := Maps.buy_map(pending, visitor_id)
	if records.size() > 1:
		_continue_with(_message(records[0]), _receipt.bind(_message(records[1])))
	else:
		_receipt(_message(records[0]))


func _debt_reply(bars: int) -> void:
	var escaped := Contracts.debtor_escapes(pending, captain)
	var reply := _message(610) if escaped else _message(609) % bars
	var cancel := _settle_debt.bind(escaped, true)
	var last := _continue_with.bind(_message(613 if escaped else 614), _settle_debt.bind(escaped), true, cancel)
	_continue_with(reply, last, false, cancel)


func _settle_debt(escaped: bool, leave := false) -> void:
	Contracts.settle_debt(pending, visitor_id, escaped)
	if escaped:
		_list_candidates()
	if inn or escaped or leave:
		_finish_interview()
	else:
		_orders("")


func _interview(drink: bool) -> void:
	var id := visitor_id
	if drink and not Contracts.buy_drink(pending, city_id):
		_receipt(_message(76))
		return
	if _mission(id):
		return
	if drink:
		var result := Contracts.treat(pending, captain, id)
		var reply := _message(result.message)
		if not result.talent.is_empty():
			var ability := _message(46) + _message(139) % get_meta("attributes")[result.talent]
			_continue_with(reply, _receipt.bind(ability))
		else:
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


func cancel_offer() -> bool:
	if $GamesPanel.visible:
		$GamesPanel.back()
		return true
	if $Contact.visible:
		$Contact.back()
		return true
	return false


func _invite() -> void:
	if not _mission(visitor_id):
		# MAIN 0x2AD5F. The protagonist asks before the recruit replies.
		_continue_with(_message(48), _negotiate, true)


func _negotiate() -> void:
	var offer := Contracts.offer(pending, captain, visitor_id, inn)
	if offer.has("salary"):
		_question(_message(offer.message) % offer.salary, _sign_navigator.bind(offer), _receipt.bind(_message(143)))
	else:
		_receipt(_message(offer.message))


func _sign_navigator(offer: Dictionary) -> void:
	var signed := Contracts.sign(pending, captain, offer)
	_receipt(_message(144 if signed else 49), signed)
