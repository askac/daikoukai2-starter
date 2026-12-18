extends HBoxContainer

const Turn := preload("res://src/naval_turn.gd")
const Contracts := preload("res://src/navigator_contract.gd")
enum Page { FLEET, PERSON, SHIP, OTHER_FLEET, OTHER_PERSON, OTHER_SHIP, ORDERS }
var panel
var turn: Turn
var story: Dictionary
var page: int
var visible_ships: Array
var escorts: Array


func _ready() -> void:
	%ReportList.item_selected.connect(_describe)


# MAIN 0x0F4BC..0x0F568. The other fleets include reinforcements on
# either side. Only the individual ship selector uses the battle window.
func begin(tactics) -> void:
	panel = tactics
	turn = panel.turn
	story = panel.sea.session.story
	var area := turn.battle_window()
	visible_ships = turn.plan.ships.filter(func(unit):
		return unit.fleet != "player" and Turn.Opponent._active(unit) and area.has_point(unit.cell))
	escorts = turn.active_escorts()
	for id in Page.values():
		var enabled: bool = (id != Page.OTHER_SHIP or not visible_ships.is_empty()) and (id != Page.ORDERS or not escorts.is_empty())
		panel._add(panel.sea.texts.naval_info_labels[id], id, enabled)
	display(Page.FLEET)


func _name(captain: int) -> String:
	var person := Contracts.person(story, captain)
	return get_meta("person") % [person.name, person.surname]


func _admiral(side: int) -> int:
	if side == 0:
		return int(turn.flagship.captain)
	var id: String = turn.plan.sides[side]
	return int(story.get("traffic", {}).get(id, {}).get("admiral", panel.sea.ocean.world.fleets[id].admiral))


func _add_ship(unit: Dictionary) -> void:
	%ReportList.add_choice(panel._ship_name(unit), %ReportList.item_count, unit)


# MAIN 0x0F0BF uses the whole player roster, while 0x0F1DD lists only
# admirals for non-player fleets. Use live battle data before settlement.
func display(index: int) -> void:
	if %TacticChoice.is_item_disabled(index):
		return
	page = %TacticChoice.get_item_metadata(index)
	%ReportList.clear()
	%ReportDetails.visible = page != Page.ORDERS
	match page:
		Page.FLEET, Page.OTHER_FLEET, Page.OTHER_PERSON:
			for side in turn.plan.sides.size():
				if (side == 0) != (page == Page.FLEET) or turn.plan.sides[side].is_empty():
					continue
				var id := _admiral(side)
				%ReportList.add_choice(_name(id), id if page == Page.OTHER_PERSON else side)
		Page.PERSON:
			var lead := _admiral(0)
			%ReportList.add_choice(_name(lead), lead)
			for id in Turn.Event._roster(story):
				if id != 255 and id != lead and not turn.deserters.has(int(id)):
					%ReportList.add_choice(_name(id), id)
		Page.SHIP:
			for unit in turn.plan.ships:
				if unit.fleet == "player" and not unit.get("withdrawn", false):
					_add_ship(unit)
		Page.OTHER_SHIP:
			for unit in visible_ships:
				_add_ship(unit)
		Page.ORDERS:
			%ReportList.add_choice(panel._ship_name(turn.flagship) + "　" + get_meta("command"), 0, turn.flagship)
			for unit in escorts:
				%ReportList.add_choice(_orders(unit), unit.ship, unit)
	_describe(%ReportList.selected)


func _describe(index: int) -> void:
	%ReportDetails.text = ""
	if index < 0:
		return
	match page:
		Page.FLEET, Page.OTHER_FLEET:
			%ReportDetails.text = _fleet(%ReportList.get_item_id(index))
		Page.PERSON, Page.OTHER_PERSON:
			%ReportDetails.text = _person(%ReportList.get_item_id(index))
		Page.SHIP, Page.OTHER_SHIP:
			%ReportDetails.text = _ship(%ReportList.get_detail(index))


func _fleet(side: int) -> String:
	var ships := 0
	var active := 0
	var crew := 0
	var hull := 0
	var limit := 0
	var guns := 0
	var ammo := 0
	for unit in turn.plan.ships:
		if unit.side != side:
			continue
		ships += 1
		if not Turn.Opponent._active(unit):
			continue
		active += 1
		crew += int(unit.crew)
		hull += int(unit.hull)
		limit += int(unit.max_hull)
		guns += int(unit.guns)
		ammo += int(unit.ammo)
	return get_meta("fleet") % [_name(_admiral(side)), ships, active, crew, hull, limit, guns, ammo]


func _person(id: int) -> String:
	var stats := Contracts.person(story, id)
	stats.merge(turn.player_stats if id == turn.flagship.captain else turn.changed_officers.get(str(id), {}), true)
	var skills := PackedStringArray()
	var labels: PackedStringArray = get_meta("skills")
	for i in labels.size():
		if int(stats.skill_flags) & (1 << i):
			skills.append(labels[i])
	return get_meta("profile") % [_name(id), stats.leadership, stats.seamanship, stats.intuition, stats.knowledge,
			stats.courage, stats.strength, stats.sailing_level, stats.sailing_experience, stats.sword_level,
			stats.sword_experience, "、".join(skills) if not skills.is_empty() else get_meta("none")]


func _ship(unit: Dictionary) -> String:
	var spec: Dictionary = panel.sea.ocean.world.ship_types[int(unit.type_id)]
	return get_meta("ship") % [get_meta("flagship" if unit.flagship else "escort"), spec.get("type_name", ""),
			_name(unit.captain), unit.cell, unit.crew, unit.crew_capacity, unit.hull, unit.max_hull,
			unit.turning, unit.drive, unit.guns, unit.ammo]


# MAIN 0x0F31E..0x0F4BB gives withdrawal precedence over gathering.
func _orders(unit: Dictionary) -> String:
	var flags := int(unit.signal_flags)
	var movement := "withdraw" if flags & 8 else ("gather" if flags & 4 else "scatter")
	var target: Dictionary = unit.get("ordered_target", {})
	var aim: String = panel._ship_name(target) if not target.is_empty() else get_meta("delegate")
	return get_meta("orders") % [panel._ship_name(unit), get_meta(movement),
			get_meta("offensive" if flags & 1 else "defensive"), get_meta("attack" if flags & 2 else "evade"),
			get_meta("guns" if unit.prefer_guns else "board"), aim]
