extends PanelContainer

signal closed
signal speaker_page(speaker: Dictionary, text: String, labels: PackedStringArray, actions: Array[Callable], cancel: Callable)
const Language := preload("res://src/game_language.gd")
const Voyage := preload("res://src/voyage.gd")
const Stores := preload("res://src/ship_stores.gd")
const Equipment := preload("res://src/equipment.gd")

const Bargain := preload("res://src/exchange_bargain.gd")
const Diplomacy := preload("res://src/naval_diplomacy.gd")

enum Mode { BUY, SELL, INVEST, PRICES }
# The world snapshot stores its third and fourth labels in the old UI order.
const WORLD_LABEL_ORDER := [0, 1, 3, 2]

var story: Dictionary
var world: Dictionary
var captain: int
var harbor: Dictionary
var region: Dictionary
var goods: Array
var name_width: int
var indices: Array
var ship: Dictionary
var hold: int
var people: Dictionary
var service_messages: Dictionary
var player_nation: int
var negotiation: Bargain
var accountant_id := -1
var replies: Array
var negotiated_price := -1


func _ready() -> void:
	%Mode.item_selected.connect(func(_i):
		_list_goods()
		_focus_goods())
	%Vessel.item_selected.connect(_select_ship)
	%Vessel.item_activated.connect(func(_i): _focus_goods())
	%Commodity.item_selected.connect(func(_i): _reset_quote())
	%Commodity.item_activated.connect(func(_i):
		if %Amount.visible and not %Apply.disabled:
			%Quantity.get_line_edit().grab_focus())
	%Quantity.value_changed.connect(func(_amount): _show_total())
	%Quantity.setup(%Apply, %Maximum, _focus_goods)
	%Bid.setup(%Offer)
	%Apply.pressed.connect(_settle)
	%Haggle.pressed.connect(_begin_bargain)
	%Offer.pressed.connect(_offer)
	%Continue.pressed.connect(_next_reply)
	%Done.pressed.connect(back)


func begin(pending: Dictionary, street: String, messages: Dictionary, protagonist := -1) -> bool:
	var ocean := Voyage.new()
	if not ocean.load_world():
		return false
	harbor = ocean.harbor(street)
	if not harbor.has("trade_region") or not ocean.world.has("trade_regions"):
		push_warning("Reimport world materials to open the exchange.")
		return false
	story = pending
	service_messages = messages
	world = ocean.world
	captain = int(pending.get("flagship", {}).get("captain_id", protagonist))
	player_nation = Diplomacy.player_nation(world, pending, captain) if captain >= 0 else -1
	goods = ocean.world.goods
	name_width = 0
	for item in goods:
		name_width = maxi(name_width, item.name.length())
	region = ocean.world.trade_regions[int(harbor.trade_region)]
	indices = story.get("market_indices", {}).get(street, harbor.market_indices).duplicate()
	%Mode.clear()
	for index in WORLD_LABEL_ORDER:
		%Mode.add_item(ocean.world.trade_labels[index])
	for button in %Mode.get_children():
		button.add_theme_stylebox_override("disabled", button.get_theme_stylebox("normal"))
	if %Mode.item_count > Mode.INVEST:
		%Mode.set_item_disabled(Mode.INVEST, not Voyage.Market.eligible(world, harbor, captain))
	%Vessel.clear()
	for slot in Stores.slots(story):
		if slot == 0:
			if story.has("flagship") and not (int(story.get("flagship_status", 0)) & 0x80):
				%Vessel.add_choice(story.flagship.name, 0, ["", Voyage.Traffic.design(world, story.flagship).hold])
			continue
		var escort: Dictionary = story.escorts[str(slot)]
		var spec := Voyage.Traffic.design(ocean.world, escort)
		if spec.has("hold"):
			%Vessel.add_choice(escort.name, slot, [str(slot), spec.hold])
	if %Vessel.item_count == 0:
		%Mode.set_item_disabled(Mode.BUY, true)
		%Mode.set_item_disabled(Mode.SELL, true)
		%Mode.select(Mode.PRICES)
	%Commodity.clear()
	_select_ship(%Vessel.selected)
	show()
	%Mode.focus_selection()
	return true


func _select_ship(index: int) -> void:
	ship = {}
	hold = 0
	if index >= 0:
		var slot: Array = %Vessel.get_detail(index)
		ship = story if slot[0] == "" else story.escorts[slot[0]]
		hold = int(slot[1])
		%ShipName.text = %Vessel.get_item_text(index)
	_list_goods(%Commodity.get_selected_id())


func _list_goods(prefer := -1) -> void:
	%Commodity.clear()
	var browsing: bool = %Mode.selected == Mode.PRICES
	var trading: bool = %Mode.selected in [Mode.BUY, Mode.SELL]
	%Apply.visible = not browsing
	%Amount.visible = not browsing
	%Total.visible = trading
	%Balance.visible = trading
	%Goods.visible = %Mode.selected != Mode.INVEST
	%Fleet.visible = trading and %Vessel.item_count > 1
	%Maximum.visible = trading
	%AmountLabel.text = %AmountLabel.get_meta("quantity" if trading else "investment")
	%ShipName.visible = trading
	if trading:
		%Maximum.text = %Maximum.get_meta("buy" if %Mode.selected == Mode.BUY else "sell")
	if %Goods.visible:
		%Heading.text = %Heading.get_meta("columns")[%Mode.selected]
		for list in [%Vessel, %Commodity]:
			list.focus_neighbor_top = list.get_path_to(%Mode.get_child(%Mode.selected))
	if browsing:
		for id in goods.size():
			_add_good(id, 0)
	elif %Mode.selected == Mode.BUY:
		for offer in region.offers:
			if int(offer.commerce) <= Voyage.Market.commerce(story, harbor):
				_add_good(int(offer.id), int(offer.price))
		var special: Dictionary = harbor.get("specialty", {})
		if not special.is_empty() and int(special.commerce) <= Voyage.Market.commerce(story, harbor):
			var id := int(special.id)
			if int(indices[int(goods[id].category)]) < 90:
				_add_good(id, int(special.price))
	elif %Mode.selected == Mode.SELL:
		for key in ship.get("cargo", {}):
			var id := int(key)
			if id >= 0 and id < goods.size() and int(ship.cargo[key]) > 0:
				_add_good(id, 0)
	var index: int = %Commodity.get_item_index(prefer) if prefer >= 0 else -1
	if index >= 0:
		%Commodity.select(index)
	%Commodity.ensure_current_is_visible()
	_reset_quote()


func _add_good(id: int, base: int) -> void:
	var entry: String
	var label: String = goods[id].name.rpad(name_width, %Commodity.get_meta("padding"))
	match %Mode.selected:
		Mode.PRICES:
			entry = %Commodity.get_meta("market_row") % [label, _listed_purchase(id), _sell_price(id)]
		Mode.SELL:
			entry = %Commodity.get_meta("sale_row") % [label, int(ship.cargo[str(id)]), _sell_price(id)]
		_:
			entry = %Commodity.get_meta("buy_row") % [label, _buy_price(id, base)]
	%Commodity.add_choice(entry, id, base)


func _focus_goods() -> void:
	if %Goods.visible and %Commodity.item_count > 0:
		%Commodity.grab_focus()
	elif %Fleet.visible:
		%Vessel.grab_focus()
	elif %Mode.selected == Mode.INVEST:
		%Quantity.get_line_edit().grab_focus()
	else:
		%Mode.focus_selection()


# MAIN 0x28A7D and 0x2928F. A specialty's local resale uses half the base.
@warning_ignore("integer_division")
func _sell_price(id: int) -> int:
	var factor := 50 + int(indices[int(goods[id].category)])
	var special: Dictionary = harbor.get("specialty", {})
	if int(special.get("id", -1)) == id:
		return int(special.price) * factor / 200
	return int(region.sell_prices[id]) * factor / 100


func _port_nation() -> int:
	return Voyage.Market.flags(story, harbor) & 7


@warning_ignore("integer_division")
func _buy_price(id: int, base: int) -> int:
	var nation := _port_nation()
	var exempt := nation < Diplomacy.STATELESS and (Voyage.Market.FIRST_TAX_PERMIT + nation) in Equipment.carried(story)
	var quote := base * (50 + int(indices[int(goods[id].category)])) / 100
	return ((quote * (10 if exempt else 12)) & 0xffff) / 10


func _unit_price() -> int:
	var id: int = %Commodity.get_selected_id()
	if %Mode.selected == Mode.SELL:
		return _sell_price(id)
	if negotiated_price >= 0:
		return negotiated_price
	return _buy_price(id, int(%Commodity.get_detail(%Commodity.selected)))


@warning_ignore("integer_division")
func _limit(price: int) -> int:
	var cargo: Dictionary = ship.get("cargo", {})
	if %Mode.selected == Mode.SELL:
		return int(cargo.get(str(%Commodity.get_selected_id()), 0))
	if price <= 0 or cargo.size() >= Stores.GOODS_SLOTS:
		return 0
	return mini(maxi(0, hold - Stores.occupied(ship)), int(story.gold) / price)


# MAIN 0x2977D and 0x29867 use a region slot to quote regional goods.
# The specialty fallback passes the item ID to that same slot-based routine.
func _listed_purchase(id: int) -> String:
	for offer in region.offers:
		if int(offer.id) == id:
			return str(_buy_price(id, int(offer.price)))
	var special: Dictionary = harbor.get("specialty", {})
	if int(special.get("id", -1)) != id:
		return "----"
	if id < region.offers.size():
		var slot: Dictionary = region.offers[id]
		return str(_buy_price(int(slot.id), int(slot.price)))
	return str(_buy_price(id, int(special.price)))


func _reset_quote() -> void:
	negotiation = null
	replies.clear()
	negotiated_price = -1
	_set_bargaining(false)
	_quote()


func _quote() -> void:
	%Haggle.visible = %Mode.selected == Mode.BUY
	if %Apply.visible and %Mode.selected >= 0:
		%Apply.text = %Mode.get_item_text(%Mode.selected)
	if %Mode.selected == Mode.INVEST:
		var market: Dictionary = story.get("investments", {}).get(harbor.street, {})
		%Stock.text = %Stock.get_meta("investment") % [
			story.gold, Voyage.Market.commerce(story, harbor), int(market.get("pending", 0))]
		var shares: Array = market.get("shares", harbor.shares)
		%Quote.text = (%Quote.get_meta("national_share") % int(shares[player_nation])
				if player_nation >= 0 and player_nation < shares.size() else %Quote.get_meta("no_nation"))
		var maximum := Voyage.Market.limit(story, harbor)
		%Quantity.max_value = maximum
		%Quantity.value = mini(1, maximum)
		%Apply.disabled = maximum == 0
		return
	if %Mode.selected == Mode.PRICES:
		var id: int = %Commodity.get_selected_id()
		%Stock.text = %Stock.get_meta("market") % (50 + int(indices[int(goods[id].category)]))
		%Quote.text = %Quote.get_meta("market_prices") % [_listed_purchase(id), _sell_price(id)]
		return
	var available: bool = %Commodity.selected >= 0
	var aboard := int(ship.get("cargo", {}).get(str(%Commodity.get_selected_id()), 0))
	var price := _unit_price() if available else 0
	var limit := _limit(price) if available else 0
	%Quote.text = (%Quote.get_meta("unit_price") % [price, aboard]
			if available else %Quote.get_meta("no_goods"))
	%Stock.text = %Stock.get_meta("cargo") % [story.gold, Stores.occupied(ship), hold]
	%Quantity.max_value = limit
	%Quantity.value = mini(1, limit)
	%Apply.disabled = limit == 0
	%Maximum.disabled = limit == 0
	# MAIN 0x290E7 checks half the posted quote before inviting an offer.
	%Haggle.disabled = negotiated_price >= 0 or not available or int(story.gold) < (price >> 1) or _limit(1) == 0
	_show_total()


func _show_total() -> void:
	if %Total.visible:
		var unit := _unit_price() if %Commodity.selected >= 0 and %Mode.selected in [Mode.BUY, Mode.SELL] else 0
		var total := unit * int(%Quantity.value)
		%Total.text = %Total.get_meta("format") % total
		var balance := int(story.gold) + (total if %Mode.selected == Mode.SELL else -total)
		%Balance.text = %Balance.get_meta("format") % (balance & 0xffffffff)


func _officer_field(id: int, key: String) -> int:
	return int(story.get("people", {}).get(str(id), {}).get(key, people[str(id)][key]))


func _set_bargaining(active: bool) -> void:
	%Trading.visible = not active
	%Negotiation.visible = active
	for section in [%Mode, %Fleet, %Goods]:
		section.mouse_behavior_recursive = MOUSE_BEHAVIOR_DISABLED if active else MOUSE_BEHAVIOR_INHERITED
		section.focus_behavior_recursive = FOCUS_BEHAVIOR_DISABLED if active else FOCUS_BEHAVIOR_INHERITED


func _begin_bargain() -> void:
	if %Mode.selected != Mode.BUY or %Haggle.disabled or negotiation != null:
		return
	if people.is_empty():
		var catalog = Language.read("res://assets/generated/combat/combat.json")
		if not catalog is Dictionary or not catalog.get("people", {}).get("0", {}).has("skill_flags"):
			%Quote.text = %Quote.get_meta("no_bargain_data")
			return
		people = catalog.people
	var accountant := -1
	accountant_id = -1
	# MAIN 0x9FAE takes the first roster member assigned to role 4.
	for member in story.get("navigators", [story.get("navigator", -1)]):
		var id := int(member)
		if id < 0 or id == 255:
			continue
		var role := _officer_field(id, "role")
		if id == 75:
			role = int(story.get("matthew_role", role))
		if role == 4:
			accountant = _officer_field(id, "skill_flags")
			accountant_id = id
			break
	var rank := int(story.get("rank", 0)) if player_nation == _port_nation() else 0
	negotiation = Bargain.new(_unit_price(), rank, _officer_field(captain, "skill_flags"), accountant)
	_set_bargaining(true)
	%ItemQuote.text = "%s    %d" % [goods[%Commodity.get_selected_id()].name, negotiation.posted]
	%Bid.max_value = negotiation.posted
	%Bid.value = negotiation.posted
	replies = [[6]]
	_next_reply()


func _offer() -> void:
	if negotiation == null or not %BidRow.is_visible_in_tree():
		return
	var bid := int(%Bid.value)
	if bid == 0:
		back()
		return
	replies = negotiation.offer(bid)
	_next_reply()


func _next_reply() -> void:
	if negotiation == null:
		return
	if replies.is_empty() and negotiation.agreed >= 0:
		negotiated_price = negotiation.agreed
		negotiation = null
		_set_bargaining(false)
		_quote()
		%Quantity.get_line_edit().grab_focus()
		return
	if not replies.is_empty():
		var page: Array = replies.pop_front()
		var lines: Array = service_messages[str(page[0])]
		var message := "\n".join(lines).replace("%u", "%d")
		%Reply.text = message if page.size() == 1 else message % int(page[1])
		# MAIN 0x28DB4 opens a separate portrait for the intervening officer.
		if page[0] == Bargain.OFFICER_REPLY:
			var id := accountant_id if negotiation.accountant_speaks else captain
			var officer := Voyage.Market.Contracts.person(story, id)
			var actions: Array[Callable] = [_next_reply]
			speaker_page.emit(officer, %Reply.text, [%Continue.text], actions, back)
			return
	%Continue.visible = not replies.is_empty() or negotiation.agreed >= 0
	%BidRow.visible = not %Continue.visible
	if %Continue.visible:
		%Continue.grab_focus()
	else:
		%Bid.get_line_edit().grab_focus()


func back() -> void:
	if negotiation != null or negotiated_price >= 0:
		_reset_quote()
		%Haggle.grab_focus()
	else:
		closed.emit()


# MAIN 0x28C10 and 0x29445. The wider sale receipt precedes both index reductions.
@warning_ignore("integer_division")
func _settle() -> void:
	if not is_visible_in_tree() or negotiation != null or %Mode.selected == Mode.PRICES:
		return
	if %Mode.selected == Mode.INVEST:
		if Voyage.Market.invest(world, story, harbor, captain, int(%Quantity.value)):
			_quote()
		return
	if %Commodity.selected < 0:
		return
	var id: int = %Commodity.get_selected_id()
	var price := _unit_price()
	var count := int(%Quantity.value)
	if count <= 0 or count > _limit(price):
		return
	var buying: bool = %Mode.selected == Mode.BUY
	var signum := 1 if buying else -1
	var gross := price * count
	if buying:
		Voyage.Logbook.record(story, Voyage.Logbook.Kind.PURCHASE, {"good": id, "price": price, "quantity": count})
	story.gold = (int(story.gold) - signum * gross) & 0xffffffff
	var cargo: Dictionary = ship.get("cargo", {})
	var key := str(id)
	cargo[key] = int(cargo.get(key, 0)) + signum * count
	if cargo[key] == 0:
		cargo.erase(key)
	ship.cargo = cargo
	var category := int(goods[id].category)
	var basis := (gross & 0xffff) if buying else gross
	var change := mini(10, basis / (Voyage.Market.commerce(story, harbor) + 500))
	indices[category] = clampi(int(indices[category]) + signum * change, 0, 100)
	if not buying:
		basis = (_unit_price() * count) & 0xffff
	var general := mini(3, basis / 1000)
	for i in indices.size():
		indices[i] = clampi(int(indices[i]) + signum * general, 0, 100)
	Voyage.Market.store_indices(story, harbor, indices)
	_list_goods(id)
	_focus_goods()
