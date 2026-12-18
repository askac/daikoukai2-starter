extends PanelContainer

signal closed

const Voyage := preload("res://src/voyage.gd")
const Pilot := Voyage.AutoCourse
const Stores := Voyage.Stores
const Traffic := Voyage.Traffic
const Records := Voyage.Records
const Contracts := preload("res://src/navigator_contract.gd")
enum Command { PORT, STOP, FORMATION, WATCH }
var sea
var story: Dictionary
var command: int
var chosen: Array[int] = []


func _ready() -> void:
	%Orders.item_selected.connect(_select)
	%Targets.item_activated.connect(func(_index): _apply())
	%Targets.item_selected.connect(_describe)
	%Apply.pressed.connect(_apply)
	%Undo.pressed.connect(_undo)
	%Back.pressed.connect(cancel)
	%Watch.draw.connect(_draw_watch)
	%Watch.gui_input.connect(_map_input)


func begin(sailing) -> void:
	sea = sailing
	story = sea.session.story
	var labels: Array = sea.texts.stopped_labels if story.voyage.get("stopped", false) else sea.texts.navigation_labels
	%Orders.clear()
	%Orders.add_item(labels[0], Command.PORT)
	%Orders.add_item(labels[1], Command.STOP)
	%Orders.add_item(sea.texts.sailing_labels[3], Command.FORMATION)
	%Orders.add_item(sea.texts.sailing_labels[0], Command.WATCH)
	for id in [Command.PORT, Command.STOP]:
		%Orders.set_item_disabled(id, story.voyage.has("shore_wait"))
	%Orders.select(Command.FORMATION if story.voyage.has("shore_wait") else Command.PORT)
	show()
	_select(%Orders.selected)
	%Orders.focus_selection()


func _message(id: int) -> String:
	return sea.texts.page(id, sea.texts.service_messages)


func _select(index: int) -> void:
	if %Orders.is_item_disabled(index):
		return
	command = %Orders.get_selected_id()
	chosen.clear()
	%Targets.clear()
	%Targets.hide()
	%Watch.visible = command == Command.WATCH
	%Apply.hide()
	%Undo.hide()
	%Reply.text = ""
	%Apply.text = %Orders.get_item_text(index)
	match command:
		Command.PORT:
			if not Pilot.qualified(story):
				%Prompt.text = _message(856)
				return
			%Prompt.text = get_meta("destination")
			for city in sea.ocean.world.ports:
				var id := int(city.id)
				if Pilot.known(sea.ocean, story, id):
					var name_value: String = story.get("port_names", {}).get(str(id), city.name)
					%Targets.add_choice(name_value, id)
			if %Targets.item_count > 0:
				%Targets.show()
				%Apply.show()
				_describe(0)
			else:
				%Prompt.text = get_meta("no_ports")
		Command.STOP:
			%Prompt.text = get_meta("resume" if story.voyage.get("stopped", false) else "stop")
			%Apply.show()
		Command.FORMATION:
			_formation()
		Command.WATCH:
			_watch()
	if %Targets.visible:
		%Targets.grab_focus()
	elif %Apply.visible:
		%Apply.grab_focus()


func _describe(index: int) -> void:
	if command == Command.PORT:
		var city: Dictionary = sea.ocean.world.ports[%Targets.get_item_id(index)]
		%Reply.text = get_meta("supply_port" if Voyage.is_supply_port(city) else "regular_port") % city.position
	elif command == Command.WATCH:
		%Reply.text = ""
		%Watch.queue_redraw()


func _name(slot: int) -> String:
	if slot == 0:
		return get_meta("flagship") % story.flagship.name
	return story.escorts[str(slot)].name


# MAIN 0x24850..0x249A2 builds the order one ship at a time. Backing up
# restores the last ship to the list. Only the confirmation commits it.
func _formation() -> void:
	var slots := Stores.slots(story)
	if slots.size() < 2:
		%Prompt.text = _message(217)
		return
	var complete := chosen.size() == slots.size()
	%Prompt.text = _message(219) if complete else _message(218) % (chosen.size() + 1)
	%Targets.clear()
	var names := PackedStringArray()
	for slot in chosen:
		names.append(_name(slot))
	%Reply.text = " → ".join(names)
	for slot in slots:
		if slot not in chosen:
			%Targets.add_choice(_name(slot), slot)
	%Targets.visible = not complete
	%Undo.visible = not chosen.is_empty()
	%Apply.text = get_meta("confirm" if complete else "pick")
	%Apply.show()
	(%Apply if complete else %Targets).grab_focus()


func _undo() -> void:
	if command == Command.FORMATION and not chosen.is_empty():
		chosen.pop_back()
		_formation()


func _apply() -> void:
	if not %Apply.is_visible_in_tree():
		return
	var ship: Dictionary = story.voyage
	match command:
		Command.PORT:
			if not sea.pilot.begin(sea.ocean, story, %Targets.get_selected_id()):
				%Reply.text = get_meta("no_route")
				return
		Command.STOP:
			# MAIN 0x2518F cancels automatic navigation on stopping.
			ship.erase("passage")
			if ship.get("stopped", false) and not ship.has("heading"):
				ship.erase("stopped")
			else:
				ship.stopped = not ship.get("stopped", false)
			sea.speed_knots = 0
		Command.FORMATION:
			if %Targets.visible:
				var id: int = %Targets.get_selected_id()
				if id >= 0 and id not in chosen:
					chosen.append(id)
					_formation()
				return
			if not Stores.arrange(story, chosen):
				return
		Command.WATCH:
			_inspect()
			return
	cancel()


func cancel() -> void:
	hide()
	closed.emit()


# MAIN 0x24082..0x24188 inspects charted ports before fleets in the same cell.
# The native list lets the player inspect several admirals at one position.
func _watch() -> void:
	var window: Rect2i = sea.ocean.watch_window(story.voyage)
	var ports := {}
	for city in sea.ocean.world.ports:
		var cell := Vector2i(city.position[0], city.position[1])
		if window.has_point(cell) and Voyage.Market.flags(story, city) & Voyage.PORT_ON_CHART:
			ports[cell] = true
			%Targets.add_choice(Records.display_name([12, city.id, 4], story), %Targets.item_count,
					{"cell": cell, "port": int(city.id)})
	for id in sea.ocean.world.fleets:
		var fleet: Dictionary = sea.ocean.world.fleets[id]
		var state: Dictionary = story.get("traffic", {}).get(id, Traffic.initial(fleet))
		var cell := Vector2i(state.x, state.y)
		var admiral := int(state.get("admiral", fleet.admiral))
		if (not window.has_point(cell) or ports.has(cell) or not Traffic.active(state, fleet)
				or admiral == story.flagship.captain_id or state.leg >= state.get("course", fleet.course).size()):
			continue
		var name_value := "・".join([Records.display_name([3, admiral, 0], story), Records.display_name([3, admiral, 13], story)])
		%Targets.add_choice(name_value, %Targets.item_count, {"cell": cell, "fleet": id, "admiral": admiral})
	%Prompt.text = get_meta("watch") if %Targets.item_count else _message(215)
	%Targets.show()
	%Apply.visible = %Targets.item_count > 0
	%Watch.queue_redraw()


func _draw_watch() -> void:
	var map: Control = %Watch
	var area: Rect2i = sea.ocean.watch_window(story.voyage)
	var scale_xy := map.size / Vector2(area.size)
	var center := scale_xy * 0.5
	map.draw_texture_rect_region(sea.coast, Rect2(Vector2.ZERO, map.size), Rect2(area))
	var player := Vector2i(story.voyage.x, story.voyage.y)
	map.draw_circle(Vector2(player - area.position) * scale_xy + center, 5, Color.WHITE)
	for i in %Targets.item_count:
		var entry: Dictionary = %Targets.get_detail(i)
		var point := Vector2(entry.cell - area.position) * scale_xy + center
		map.draw_circle(point, 3, Color.GOLD if entry.has("port") else Color.CORAL)
		if i == %Targets.selected:
			map.draw_arc(point, 7, 0, TAU, 24, Color.WHITE, 1.5)


func _map_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT:
		return
	var area: Rect2i = sea.ocean.watch_window(story.voyage)
	var cell := area.position + Vector2i(event.position * Vector2(area.size) / %Watch.size)
	for i in %Targets.item_count:
		if %Targets.get_detail(i).cell == cell:
			%Targets.select(i)
			%Targets.ensure_current_is_visible()
			%Targets.grab_focus()
			%Watch.queue_redraw()
			_inspect()
			return
	%Reply.text = _message(215)


# MAIN 0x241BC..0x243E3. Pirates other than fleet 60 can be recognized
# from the highest knowledge among the roster, excluding the protagonist.
@warning_ignore("integer_division")
func _inspect() -> void:
	if %Targets.selected < 0:
		return
	var entry: Dictionary = %Targets.get_detail(%Targets.selected)
	if entry.has("port"):
		%Reply.text = get_meta("port") % [Records.display_name([12, entry.port, 4], story), entry.cell.x, entry.cell.y]
		return
	var id := int(entry.fleet)
	var fleet: Dictionary = sea.ocean.world.fleets[entry.fleet]
	var state: Dictionary = story.get("traffic", {}).get(entry.fleet, Traffic.initial(fleet))
	var admiral := int(entry.admiral)
	var nation := int(Contracts.person(story, admiral).flags) & 15
	if nation == Voyage.Event.Diplomacy.STATELESS:
		nation = admiral % Voyage.Event.Diplomacy.STATELESS
	var kind := 0 if id % 10 == 0 else 1 + (id % 10) / 5
	var country: String = Records.guild_info.countries[nation]
	var label: String = sea.texts.watch_labels[kind]
	var ships := Traffic.surviving_ships(fleet, state)
	var speed := Traffic._speed(sea.ocean, fleet, story.voyage, state.heading, ships) if not ships.is_empty() else 0
	var names := PackedStringArray()
	for vessel in ships:
		var spec: Dictionary = sea.ocean.world.ship_types[int(vessel.type_id)]
		names.append(spec.get("type_name", get_meta("ship_type") % vessel.type_id))
	%Reply.text = get_meta("fleet") % [country, label, sea.texts.compass_labels[int(state.heading)], speed / 2, "、".join(names)]
	if id > Contracts.PIRATE_FLEET:
		var knowledge := 0
		for sailor in Voyage.Event._roster(story):
			if sailor != 255:
				knowledge = maxi(knowledge, int(Contracts.person(story, sailor).knowledge))
		var random := Voyage.GameRandom.new(story.voyage.weather_seed)
		if random.below(90) < knowledge:
			%Reply.text += "\n" + _message(766) % [country, label]
		story.voyage.weather_seed = random.state
