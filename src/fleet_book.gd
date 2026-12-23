extends HBoxContainer

signal closed

const Voyage := preload("res://src/voyage.gd")
const Logbook := Voyage.Logbook
const Management := preload("res://src/fleet_management.gd")
const Contracts := preload("res://src/navigator_contract.gd")
const Patron := preload("res://src/discovery_patron.gd")
const Stores := preload("res://src/ship_stores.gd")
const Event := Contracts.Event
const Combat := preload("res://src/naval_combat.gd")
# MENU.DAT groups 26 and 27. The parent page also offers direct transfers.
enum Info { FLEET, SHIP, PERSON, PLAYER, HOLD, CARGO, DISCOVERIES, LOG = 8 }
enum Work { CAPTAIN, POST, CREW, DUTIES, DISCARD, CARGO }
var story: Dictionary
var world: Dictionary
var opening
var management: bool
var lead: int
var vessels: Array
var roster: Array
var command: int
var changes := {}
var pool := {}
var fractions := {}
var confirming := false


func _ready() -> void:
	%Commands.item_selected.connect(_select)
	%Subject.item_selected.connect(func(_index): _refresh())
	%Officer.item_selected.connect(func(_index): _refresh())
	%Amount.setup(%Apply, %Maximum, func(): (%Officer if %Officer.visible else %Subject).grab_focus())
	%Amount.value_changed.connect(func(_value): _check_amount())
	%Entries.item_activated.connect(func(_index):
		if %Allocation.visible:
			%Amount.get_line_edit().grab_focus())
	%Empty.pressed.connect(func():
		%Amount.value = 0
		%Apply.grab_focus())
	%Finish.pressed.connect(_finish_allocation)
	%Apply.pressed.connect(_apply)
	%Back.pressed.connect(closed.emit)
	for i in get_meta("duties").size():
		var label := Label.new()
		label.size_flags_horizontal = SIZE_EXPAND_FILL
		label.add_theme_font_override("font", %Duties.get_theme_font("font"))
		%Duties.add_child(label)
		for delta in [-1, 1]:
			var button := Button.new()
			button.text = "−" if delta < 0 else "+"
			button.custom_minimum_size.x = 44
			button.pressed.connect(_adjust.bind(i, delta))
			%Duties.add_child(button)


func popup_open() -> bool:
	return %Subject.get_popup().visible or %Officer.get_popup().visible


func begin(pending: Dictionary, charts: Dictionary, source, manage: bool) -> void:
	story = pending
	world = charts
	opening = source
	management = manage
	var session := get_node("/root/GameSession")
	lead = int(story.get("flagship", {}).get("captain_id", session.ROUTES[session.route].protagonist_id))
	roster = Event._roster(story)
	vessels = Management.Yard.fleet(story, world)
	%Commands.clear()
	for id in (Work.values() if management else Info.values()):
		var labels: Array = opening.management_labels if management else opening.information_labels
		%Commands.add_item(labels[id], id)
		if management and id in [Work.CREW, Work.CARGO]:
			var button := %Commands.get_child(%Commands.get_item_index(id))
			button.focus_neighbor_right = button.get_path_to(%Subject)
		if not management and vessels.is_empty() and id in [Info.FLEET, Info.SHIP, Info.HOLD, Info.CARGO]:
			%Commands.set_item_disabled(%Commands.get_item_index(id), true)
	%Commands.select(%Commands.get_item_index(Info.PLAYER) if vessels.is_empty() else 0)
	show()
	_select(%Commands.selected)
	%Commands.focus_selection()


func _name(id: int) -> String:
	var sailor := Contracts.person(story, id)
	var job := Management.Role.ADMIRAL if id == lead else Management.role(story, id)
	var roles: PackedStringArray = get_meta("roles")
	return get_meta("name") % [sailor.name, sailor.surname, roles[job] if job in range(roles.size()) else roles[0]]


func _select(_index: int) -> void:
	if not changes.is_empty():
		(%Back if confirming else %Subject).grab_focus()
		return
	command = %Commands.get_selected_id()
	%Subject.clear()
	%Officer.clear()
	if management:
		if command == Work.POST:
			for post in Management.POSTS:
				%Subject.add_item(get_meta("roles")[post], post)
		else:
			_list_ships()
		if command in [Work.CAPTAIN, Work.POST]:
			_list_people(%Officer, command == Work.CAPTAIN)
	else:
		match command:
			Info.SHIP, Info.HOLD:
				_list_ships()
			Info.PERSON:
				_list_people(%Subject, true)
	%Subject.visible = %Subject.item_count > 0
	%Officer.visible = %Officer.item_count > 0
	%Duties.visible = management and command == Work.DUTIES
	%Allocation.visible = management and command in [Work.CREW, Work.CARGO]
	%Subject.focus_neighbor_bottom = %Subject.get_path_to(%Amount.get_line_edit()) if %Allocation.visible and command == Work.CREW else NodePath()
	%Officer.focus_neighbor_right = %Officer.get_path_to(%Amount.get_line_edit()) if %Allocation.visible else NodePath()
	%Finish.visible = %Allocation.visible
	%Apply.visible = management and command != Work.DUTIES
	_refresh()


func _list_ships() -> void:
	for i in vessels.size():
		%Subject.add_item(vessels[i].name, i)


func _list_people(selector: OptionButton, include_player: bool) -> void:
	if include_player:
		selector.add_item(_name(lead), lead)
	for id in roster:
		if id != 255 and id != lead:
			selector.add_item(_name(id), id)


func _refresh() -> void:
	%Entries.clear()
	%Reply.text = ""
	var id: int = %Subject.get_selected_id()
	if management:
		_manage(id)
	else:
		match command:
			Info.FLEET: _overview()
			Info.SHIP: _ship(id)
			Info.PERSON: _profile(id)
			Info.PLAYER: _profile(lead)
			Info.HOLD: _cargo(id)
			Info.CARGO: _cargo(-1)
			Info.DISCOVERIES: _discoveries()
			Info.LOG: _logbook()
	%Entries.visible = %Entries.item_count > 0
	$Page/Actions.size_flags_vertical = SIZE_FILL if %Entries.visible else SIZE_EXPAND | SIZE_SHRINK_END


func _profile(id: int) -> void:
	var sailor := Contracts.person(story, id, id == lead)
	var skills := PackedStringArray()
	var names: PackedStringArray = get_meta("skills")
	for bit in names.size():
		if int(sailor.skill_flags) & (1 << bit):
			skills.append(names[bit])
	var lines := [_name(id), get_meta("profile") % [sailor.leadership, sailor.seamanship, sailor.knowledge,
			sailor.intuition, sailor.courage, sailor.strength, sailor.charm, sailor.challenge_stat,
			sailor.sailing_level, sailor.sailing_experience, sailor.sword_level, sailor.sword_experience,
			"、".join(skills) if not skills.is_empty() else get_meta("none")]]
	if id == lead:
		var rank := int(story.get("rank", 0))
		var title: String = opening.rank_titles[rank - 1] if rank > 0 and rank <= opening.rank_titles.size() else get_meta("none")
		var nation := Event.Diplomacy.player_nation(world, story, lead)
		lines.append(get_meta("fame") % [Event.Records.guild_info.countries[nation], title, story.gold,
				story.get("trade_fame", 0), story.get("battle_fame", 0), story.get("adventure_fame", 0)])
	else:
		lines.append(get_meta("pay") % [Contracts.salary(story, roster.find(id)), sailor.loyalty])
	%Summary.text = "\n".join(lines)


func _stores(index: int) -> Dictionary:
	var slot := int(vessels[index].slot)
	return story if slot == 0 else story.escorts[str(slot)]


# MAIN 0x21630..0x2184D ranks ships for the overview. It indexes
# DS:075E with a type ID instead of a rig. The next 17 bytes are the
# direction components at DS:079E/07A6 and the first goods pointer's
# low byte (DS:07AE). This ranking never changes actual sailing speed.
@warning_ignore("integer_division")
static func _factor(chart: Dictionary, diff: int, type_id: int) -> int:
	var sides := Voyage.HEADINGS.size()
	var index := sides * diff + type_id
	if index < sides * sides:
		return int(chart.wind_factor[index / sides][index % sides])
	index -= sides * sides
	if index < 2 * sides:
		return int(Voyage.HEADINGS[index % sides][index / sides]) & 0xff
	return 0x42


@warning_ignore("integer_division")
func _rating(ship: Dictionary, vessel: Dictionary, diff: int) -> int:
	var spec: Dictionary = vessel.design
	var id := int(ship.get("captain", lead))
	var sailor := Contracts.person(story, id, id == lead)
	var speed := _factor(world, diff, spec.type_id) * int(vessel.condition.drive)
	var sailing := mini(100, int(ship.get("crew", 0)) * Stores.duties(ship)[0] / int(spec.minimum_crew))
	var cargo := Event.Records.signed_word((100 * Stores.cargo_total(ship)) & 0xffff) / int(spec.capacity)
	speed = Event.Records.signed_word((speed * sailing) & 0xffff) / 100
	speed = ((speed * mini(150, 180 - mini(180, cargo))) & 0xffff) / 100
	speed = mini(30, speed + speed * int(sailor.sailing_level) / 10)
	return mini(40, speed * int(sailor.seamanship) / 75)


# MAIN 0x21748..0x217AE credits up to 300 deck hands per ship.
@warning_ignore("integer_division")
func totals() -> Dictionary:
	var voyage: Dictionary = story.get("voyage", {})
	var diff := absi(((int(voyage.get("wind", 0)) >> 3) & 7) - int(voyage.get("heading", 0)))
	var result := {"crew": 0, "occupied": 0, "capacity": 0, "guns": 0, "strength": 0, "hull": 100}
	var slowest := 41
	for i in vessels.size():
		var ship := _stores(i)
		var vessel: Dictionary = vessels[i]
		var crew := int(ship.get("crew", 0))
		var deck := mini(300, crew * Stores.duties(ship)[2] / 100)
		var kind := int(vessel.design.gun_type)
		var guns := int(vessel.design.guns)
		var factor := 2 * int(Combat.RANGES[kind]) + int(Combat.GUN_POWER[kind])
		result.crew += crew
		result.occupied += Stores.occupied(ship)
		result.capacity += int(vessel.design.hold)
		result.guns += guns
		result.strength += 2 * int(vessel.condition.hull) + deck + mini(guns, deck) * factor / 10
		result.hull = mini(result.hull, int(vessel.condition.hull))
		var speed := _rating(ship, vessel, diff)
		if speed < slowest:
			slowest = speed
			result.turning = int(vessel.condition.turning)
			result.drive = int(vessel.condition.drive)
	return result


func _overview() -> void:
	for i in vessels.size():
		var ship := _stores(i)
		var vessel: Dictionary = vessels[i]
		%Entries.add_choice(get_meta("vessel") % [vessel.name, ship.get("crew", 0), vessel.condition.hull,
				vessel.condition.max_hull, ship.get("morale", world.initial_morale)], vessel.slot)
	var stats := totals()
	var admiral := Contracts.person(story, lead, true)
	%Summary.text = get_meta("ships") % [admiral.name, admiral.sailing_level, admiral.sword_level,
			vessels.size(), stats.crew, stats.occupied, stats.capacity, stats.turning, stats.drive, stats.hull, stats.guns, stats.strength]


func _ship(index: int) -> void:
	var ship := _stores(index)
	var vessel: Dictionary = vessels[index]
	var condition: Dictionary = vessel.condition
	var spec: Dictionary = vessel.design
	var hull: Dictionary = story.flagship if vessel.slot == 0 else ship
	var figure: String = Management.Yard.LABELS.get_meta("figureheads")[int(hull.get("figurehead", 0))]
	var part: String = Management.Yard.LABELS.get_meta("armaments")[int(spec.gun_type)]
	var type_name: String = world.ship_types[int(vessel.design.type_id)].get("type_name", "")
	var occupied := Stores.occupied(ship)
	%Summary.text = get_meta("details") % [_name(ship.get("captain", lead)), type_name, condition.hull, condition.max_hull,
			condition.turning, spec.turning, condition.drive, spec.drive, ship.get("crew", 0), spec.crew_capacity,
			ship.get("morale", world.initial_morale), figure, part, spec.guns, Management.Yard.mountings(spec),
			occupied, spec.hold, occupied + int(spec.guns) + int(ship.get("crew", 0)), spec.capacity]
	%Summary.text += "\n" + get_meta("stores") % [ship.get("water", 0) / 10.0, ship.get("food", 0) / 10.0,
			ship.get("materials", 0), ship.get("ammo", 0)]
	%Summary.text += "\n" + "\n".join(_duty_rows(ship))


# MAIN 0x21263..0x212BF combines matching goods in first-seen order.
func _cargo(index: int) -> void:
	var goods := {}
	var amounts := []
	amounts.resize(Stores.STORES.size())
	amounts.fill(0)
	for i in vessels.size():
		if index >= 0 and i != index:
			continue
		var ship := _stores(i)
		for field in Stores.STORES.size():
			amounts[field] += int(ship.get(Stores.STORES[field], 0))
		for key in ship.get("cargo", {}):
			if int(key) >= world.goods.size() or ship.cargo[key] <= 0:
				continue
			goods[key] = int(goods.get(key, 0)) + int(ship.cargo[key])
	for field in amounts.size():
		amounts[field] /= float(Stores.UNITS[field])
	%Summary.text = get_meta("stores") % amounts
	for key in goods:
		%Entries.add_choice(get_meta("cargo") % [world.goods[int(key)].name, goods[key]], int(key), goods[key])
	if goods.is_empty():
		%Summary.text += "\n" + str(get_meta("empty"))


# MAIN 0x226C2..0x22842 prints dates followed by event-specific data.
@warning_ignore("integer_division")
func _logbook() -> void:
	var entries: Array = story.get("voyage_log", [])
	%Summary.text = get_meta("log_count") % [entries.size(), Logbook.LIMIT]
	var session := get_node("/root/GameSession")
	for i in range(entries.size() - 1, -1, -1):
		var row: Dictionary = entries[i]
		var date := Voyage.date_at(row.time, session.PERIODS_PER_DAY)
		var line := ""
		match int(row.kind):
			Logbook.Kind.ARRIVAL, Logbook.Kind.DEPARTURE, Logbook.Kind.DISCOVERY:
				var city := int(row.port)
				var harbor: String = story.get("port_names", {}).get(str(city), world.ports[city].name)
				if row.kind == Logbook.Kind.DISCOVERY:
					line = opening.page(381, opening.service_messages) % harbor
				else:
					line = opening.page(366 + int(row.kind), opening.service_messages) % [row.days, harbor]
			Logbook.Kind.PURCHASE:
				var format_text: String = opening.page(384, opening.service_messages)
				line = format_text.replace("%ld", "%d") % [world.goods[int(row.good)].name, row.price, row.quantity]
			Logbook.Kind.BATTLE:
				var fleet := int(row.fleet)
				var slot := fleet % 10
				var kind := 0 if slot == 0 or fleet >= Contracts.PIRATE_FLEET else (1 if slot < 5 else 2)
				line = opening.page(837, opening.service_messages) % [Event.Records.guild_info.countries[fleet / 10],
						opening.fleet_kinds[kind], opening.battle_results[int(row.outcome)]]
		%Entries.add_choice("%d.%02d.%02d  %s" % [date.year, date.month, date.day, line], i)


func _discoveries() -> void:
	# MAIN 0x213C4 includes reported finds. Keep the same legacy eligibility as the manor.
	for id in Patron.findings(story, true):
		var name_value := Event.Records.display_name([18, id, 0], story)
		var status = get_meta("pending" if Patron._available(story, id) else "reported")
		%Entries.add_choice(get_meta("discovery") % [name_value, Patron.Shore.rating(story, id), status], id)
	%Summary.text = get_meta("found") % %Entries.item_count


@warning_ignore("integer_division")
func _duty_rows(ship: Dictionary) -> Array[String]:
	var split := Stores.duties(ship)
	var names: PackedStringArray = get_meta("duties")
	var crew := int(ship.get("crew", 0))
	var remaining := crew
	var rows: Array[String] = []
	for i in split.size():
		var count := remaining if i == split.size() - 1 else crew * split[i] / 100
		remaining -= count
		rows.append(get_meta("duty") % [names[i], split[i], count])
	return rows


func _adjust(duty: int, delta: int) -> void:
	if %Duties.is_visible_in_tree():
		Stores.adjust_duty(_stores(%Subject.get_selected_id()), duty, delta)
		_refresh()


func _manage(id: int) -> void:
	var candidate: int = %Officer.get_selected_id()
	%Apply.disabled = true
	%Apply.text = opening.management_labels[command]
	match command:
		Work.CREW, Work.CARGO:
			_allocation(id)
		Work.POST:
			var member := Management.holder(story, id)
			var holder: String = Contracts.person(story, member).name if member >= 0 else get_meta("none")
			var post: String = get_meta("roles")[id]
			%Summary.text = get_meta("post") % [post, holder]
			if candidate < 0:
				%Reply.text = opening.page(229, opening.service_messages)
			elif Management.captain_slot(story, candidate) >= 0 or Management.role(story, candidate) == Management.Role.CAPTAIN:
				%Reply.text = opening.page(227, opening.service_messages) % [Contracts.person(story, candidate).name, post]
			else:
				%Apply.disabled = Management.role(story, candidate) in [Management.Role.NONE, id]
		Work.CAPTAIN:
			var slot := int(vessels[id].slot)
			var old := Management.captain_slot(story, candidate)
			%Summary.text = get_meta("captain") % _name(_stores(id).get("captain", lead))
			if old == slot:
				return
			if slot == 0 and old < 0:
				%Reply.text = opening.page(226, opening.service_messages)
				return
			if slot == 0 or old == 0:
				var next: Dictionary = story.escorts[str(maxi(slot, old))]
				if story.has("voyage") and next.crew == 0:
					%Reply.text = get_meta("crew_required")
					return
			if old < 0 and candidate not in Management.Yard.Ships.available_captains(story):
				return
			if old >= 0:
				%Reply.text = get_meta("swap") % (story.flagship.name if old == 0 else story.escorts[str(old)].name)
			else:
				%Reply.text = get_meta("replacement") % _name(candidate)
			%Apply.disabled = false
		Work.DUTIES:
			%Summary.text = get_meta("duty_note")
			var rows := _duty_rows(_stores(id))
			for i in rows.size():
				%Duties.get_child(i * %Duties.columns).text = rows[i]
		Work.DISCARD:
			var vessel: Dictionary = vessels[id]
			if vessel.slot == 0:
				%Summary.text = opening.page(233, opening.service_messages)
				return
			_cargo(id)
			%Summary.text = opening.page(234, opening.service_messages) % vessel.name + "\n" + %Summary.text
			%Reply.text = get_meta("discard") % _stores(id).crew
			%Apply.text = get_meta("confirm")
			%Apply.disabled = false


func _stock_name(key: String) -> String:
	var i := Stores.STORES.find(key)
	if i >= 0:
		return get_parent().get_meta("supplies")[i]
	return world.goods[int(key)].name if int(key) < world.goods.size() else get_meta("unknown") % int(key)


func _stock_list(ship: Dictionary) -> String:
	var previous: String = %Officer.get_item_metadata(%Officer.selected) if %Officer.selected >= 0 else ""
	%Officer.clear()
	var keys: Array = Stores.STORES + ship.get("cargo", {}).keys()
	for key in pool:
		if key not in keys:
			keys.append(key)
	for key in keys:
		%Officer.add_item(get_meta("stock") % [_stock_name(key), Stores.units(ship, key), pool.get(key, 0)])
		%Officer.set_item_metadata(%Officer.item_count - 1, key)
		if key == previous:
			%Officer.select(%Officer.item_count - 1)
	%Officer.show()
	return %Officer.get_item_metadata(%Officer.selected)


# The list doubles as the loss statement before committing group 27/5.
func _list_unassigned() -> void:
	for key in pool:
		%Entries.add_choice(get_meta("waiting") % [_stock_name(key), pool[key]], %Entries.item_count)
	for key in fractions:
		var lost := float(fractions[key]) / int(Stores.UNITS[Stores.STORES.find(key)])
		%Entries.add_choice(get_meta("fraction") % [_stock_name(key), lost], %Entries.item_count)


func _allocation(index: int) -> void:
	var ship: Dictionary = changes.get(index, _stores(index))
	var spec: Dictionary = vessels[index].design
	var aboard: int
	var limit: int
	%Apply.text = get_meta("adjust")
	%Finish.text = get_meta("done")
	%Finish.disabled = changes.is_empty()
	%Back.text = get_meta("back") if changes.is_empty() else get_meta("cancel")
	if command == Work.CREW:
		aboard = int(ship.get("crew", 0))
		limit = mini(int(spec.crew_capacity), aboard + int(pool.get("crew", 0)))
		%Summary.text = get_meta("crew_order") % [aboard, ship.get("morale", world.initial_morale),
				pool.get("crew", 0), pool.get("morale", 0)]
		%Reply.text = opening.page(230, opening.service_messages) % [vessels[index].name, limit]
		for i in changes:
			if vessels[i].slot == 0 and story.has("voyage") and changes[i].crew == 0:
				%Finish.disabled = true
				%Reply.text = get_meta("minimum_crew")
	else:
		var key := _stock_list(ship)
		aboard = Stores.units(ship, key)
		limit = aboard + mini(int(pool.get(key, 0)), Stores.load_limit(ship, spec.hold, key))
		%Summary.text = get_meta("cargo_order") % [Stores.occupied(ship), spec.hold, pool.size(), Stores.pool_slots()]
		_list_unassigned()
	%Amount.max_value = limit
	%Amount.set_value_no_signal(aboard)
	_check_amount()


func _check_amount() -> void:
	var index: int = %Subject.get_selected_id()
	var ship: Dictionary = changes.get(index, _stores(index))
	var aboard := int(ship.get("crew", 0))
	var full := false
	if command == Work.CARGO:
		var key: String = %Officer.get_item_metadata(%Officer.selected)
		aboard = Stores.units(ship, key)
		full = pool.size() == Stores.pool_slots() and not pool.has(key)
		%Reply.text = get_meta("full") if full and aboard > 0 else ""
	%Empty.disabled = full or aboard == 0
	%Maximum.disabled = %Amount.max_value == aboard
	%Apply.disabled = %Amount.value == aboard or full
	%Amount.action = %Finish if %Apply.disabled else %Apply


func _stage(index: int) -> void:
	if %Amount.get_line_edit().has_focus():
		%Amount.apply()
	var count := int(%Amount.value)
	var original := _stores(index)
	var draft: Dictionary = changes.get(index, {})
	var spec: Dictionary = vessels[index].design
	if command == Work.CREW:
		if draft.is_empty():
			draft = {"crew": original.get("crew", 0), "morale": original.get("morale", world.initial_morale)}
		if not Management.assign_crew(draft, spec.crew_capacity, pool, count):
			return
	else:
		if draft.is_empty():
			draft.cargo = original.get("cargo", {}).duplicate()
			for field in Stores.STORES:
				draft[field] = int(original.get(field, 0))
		var key: String = %Officer.get_item_metadata(%Officer.selected)
		if not Stores.allocate(draft, spec.hold, pool, key, count):
			return
		if not changes.has(index):
			for i in Stores.STORES.size():
				var field: String = Stores.STORES[i]
				var lost := int(original.get(field, 0)) % int(Stores.UNITS[i])
				if lost:
					fractions[field] = int(fractions.get(field, 0)) + lost
	changes[index] = draft
	for i in %Commands.item_count:
		%Commands.set_item_disabled(i, i != %Commands.selected)
	_refresh()
	%Subject.grab_focus()


func _confirm_loss(active: bool) -> void:
	confirming = active
	%Subject.visible = not active
	%Officer.visible = not active and command == Work.CARGO
	%Allocation.visible = not active
	%Apply.visible = not active
	%Back.focus_neighbor_right = %Back.get_path_to(%Finish) if active else NodePath()
	if active:
		%Back.text = get_meta("continue")
		var message := 231 if command == Work.CREW else 211
		%Reply.text = opening.page(219 if pool.is_empty() else message, opening.service_messages)
		%Finish.text = get_meta("abandon_crew" if command == Work.CREW else "abandon_cargo")
		%Back.grab_focus()
	else:
		_refresh()
		%Subject.grab_focus()


func _clear_allocation() -> void:
	changes.clear()
	pool.clear()
	fractions.clear()
	for i in %Commands.item_count:
		%Commands.set_item_disabled(i, false)
	_confirm_loss(false)


func _finish_allocation() -> void:
	if %Finish.disabled or changes.is_empty():
		return
	if not confirming and (not pool.is_empty() or not fractions.is_empty()):
		_confirm_loss(true)
		return
	for i in changes:
		_stores(i).merge(changes[i], true)
	_clear_allocation()
	%Reply.text = get_meta("accepted")


func cancel_allocation() -> bool:
	if confirming:
		_confirm_loss(false)
	elif not changes.is_empty():
		_clear_allocation()
	else:
		return false
	return true


func _apply() -> void:
	if not %Apply.is_visible_in_tree() or %Apply.disabled:
		return
	var id: int = %Subject.get_selected_id()
	var candidate: int = %Officer.get_selected_id()
	var result := ""
	match command:
		Work.CREW, Work.CARGO:
			_stage(id)
			return
		Work.POST:
			if not Management.appoint(story, id, candidate):
				return
			result = opening.page(228, opening.service_messages) % [Contracts.person(story, candidate).name, get_meta("roles")[id]]
		Work.CAPTAIN:
			if not Management.change_captain(story, world, vessels[id].slot, candidate):
				return
			result = get_meta("changed")
		Work.DISCARD:
			if not Management.discard(story, vessels[id].slot):
				return
			result = get_meta("discarded") % vessels[id].name
	vessels = Management.Yard.fleet(story, world)
	_select(%Commands.selected)
	if command == Work.POST:
		%Subject.select(%Subject.get_item_index(id))
		%Officer.select(%Officer.get_item_index(candidate))
		_refresh()
	%Reply.text = result
	%Subject.grab_focus()
