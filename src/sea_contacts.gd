extends PanelContainer

const Contracts := preload("res://src/navigator_contract.gd")
const Deployment := preload("res://src/naval_deployment.gd")
const Traffic := preload("res://src/fleet_traffic.gd")
const Records := preload("res://src/scenario_records.gd")
const Maps := preload("res://src/cartography.gd")
const Equipment := preload("res://src/equipment.gd")
enum Stage {LIST, REPLY, MAP_OFFER, THREAT, DETAILS, CONFIRM_NATION, FORMATION, TACTICS, NOTICE}
# MAIN 0x244AC. Orders 5..7 share the same reply unless pursuing the player.
const HAIL_MESSAGES := [152, 153, 154, 155, 156, 157, 157, 157, 158, 159, 160, 161]
const PURSUING_PLAYER := 11

var sea
var battle := false
var stage := Stage.LIST
var selected := ""
var plan := {}
@onready var list_top := anchor_top


func _ready() -> void:
	%SelectFleet.pressed.connect(_select)
	%ContactsBack.pressed.connect(_back)
	%FleetList.item_activated.connect(func(_index): _select())
	%Tactics.closed.connect(_list)
	visibility_changed.connect(_sailing_hud)


func _sailing_hud() -> void:
	if not is_instance_valid(sea):
		return
	for path in ["Heading", "Navigation", "Stores", "Status"]:
		sea.get_node(path).visible = not visible


func open(sailing, for_battle: bool) -> void:
	var command: Button = sailing.get_node("%Opponents" if for_battle else "%Hail")
	if visible or not command.is_visible_in_tree() or command.disabled:
		return
	sea = sailing
	battle = for_battle
	sea.get_node("%Commands").hide()
	show()
	_list()


func _message(id: int) -> String:
	return "\n".join(sea.texts.service_messages[str(id)])


func _admiral(id: String) -> int:
	var state: Dictionary = sea.session.story.get("traffic", {}).get(id, {})
	return int(state.get("admiral", sea.ocean.world.fleets[id].admiral))


func _names(id: String) -> Array:
	var captain := _admiral(id)
	var story: Dictionary = sea.session.story
	return [Records.display_name([3, captain, 0], story), Records.display_name([3, captain, 13], story)]


func _list() -> void:
	var previous := selected
	plan = {}
	stage = Stage.LIST
	selected = ""
	var story: Dictionary = sea.session.story
	%FleetList.clear()
	var period := int(story.time) % int(sea.session.PERIODS_PER_DAY)
	if battle and (period < 15 or period >= 60):
		_notice(_message(781))
		return
	for id in Traffic.contacts(sea.ocean.world, story):
		var index: int = %FleetList.item_count
		%FleetList.add_item("・".join(_names(id)))
		%FleetList.set_item_metadata(index, id)
		if id == previous:
			%FleetList.select(index)
	if not %FleetList.item_count:
		_notice(_message(778 if battle else 225))
		return
	%ContactText.text = get_meta("choose_enemy" if battle else "choose_fleet")
	if %FleetList.get_selected_items().is_empty():
		%FleetList.select(0)
	%FleetList.ensure_current_is_visible()
	%SelectFleet.text = %SelectFleet.get_meta("inspect" if battle else "hail")
	_controls()
	%FleetList.grab_focus()


func _controls() -> void:
	# MAIN 0x24436, 0x24454 and 0x24497 open the selected admiral's portrait.
	var speaking := stage in [Stage.REPLY, Stage.MAP_OFFER, Stage.THREAT]
	if speaking:
		var admiral := Contracts.person(sea.session.story, _admiral(selected))
		%ContactPortrait.texture = %EventStage.person_portrait(admiral)
	else:
		%ContactPortrait.texture = null
	%ContactFrame.visible = %ContactPortrait.texture != null
	# Size a reply from its contents. Lists and formations keep the full window.
	anchor_top = anchor_bottom if speaking else list_top
	offset_top = 0
	%FleetList.visible = stage == Stage.LIST
	%SelectFleet.visible = stage in [Stage.LIST, Stage.MAP_OFFER, Stage.THREAT, Stage.DETAILS, Stage.CONFIRM_NATION, Stage.FORMATION]
	%Formation.visible = stage in [Stage.FORMATION, Stage.TACTICS]
	%ContactsBack.visible = stage != Stage.TACTICS
	%Formation.queue_redraw()
	if %SelectFleet.visible:
		%SelectFleet.grab_focus()
	elif %ContactsBack.visible:
		%ContactsBack.grab_focus()


func _notice(message: String) -> void:
	stage = Stage.NOTICE
	%ContactText.text = message
	_controls()


func _select() -> void:
	if not %SelectFleet.is_visible_in_tree():
		return
	var story: Dictionary = sea.session.story
	match stage:
		Stage.LIST:
			var selection: PackedInt32Array = %FleetList.get_selected_items()
			if selection.is_empty():
				return
			selected = %FleetList.get_item_metadata(selection[0])
			var fleet: Dictionary = sea.ocean.world.fleets[selected]
			if battle:
				stage = Stage.DETAILS
				var crew := 0
				var guns := 0
				var ships := Traffic.surviving_ships(fleet, story.get("traffic", {}).get(selected, {}))
				for ship in ships:
					crew += int(ship.crew)
					guns += int(ship.guns)
				%ContactText.text = get_meta("fleet_details") % ["・".join(_names(selected)), ships.size(), crew, guns]
				%SelectFleet.text = %SelectFleet.get_meta("formation")
				_controls()
			else:
				_hail(story, fleet)
		Stage.MAP_OFFER:
			stage = Stage.REPLY
			var pages := Maps.buy_map(story, _admiral(selected))
			%ContactText.text = "・".join(_names(selected)) + "\n" + "\n".join(pages.map(_message))
			sea._refresh()
			_controls()
		Stage.DETAILS:
			var nation := Deployment.Diplomacy.player_nation(sea.ocean.world, story)
			if nation != Deployment.Diplomacy.STATELESS and sea.ocean.world.fleets[selected].nation == nation:
				stage = Stage.CONFIRM_NATION
				%ContactText.text = _message(782)
				%SelectFleet.text = %SelectFleet.get_meta("formation")
				_controls()
			else:
				_formation()
		Stage.CONFIRM_NATION, Stage.THREAT:
			_formation()
		Stage.FORMATION:
			sea.start_battle(selected)


func _hail(story: Dictionary, fleet: Dictionary) -> void:
	var state: Dictionary = story.get("traffic", {}).get(selected, {})
	var admiral := _admiral(selected)
	var order := int(state.get("order", fleet.order))
	var target := int(state.get("target", fleet.return_port))
	stage = Stage.REPLY
	%ContactText.text = "・".join(_names(selected)) + "\n"
	var offer := Maps.mission_map(story, admiral)
	if not offer.is_empty():
		if offer.item in Equipment.carried(story):
			%ContactText.text += _message(879)
		else:
			stage = Stage.MAP_OFFER
			%SelectFleet.text = %Tactics.get_meta("accept")
			%ContactText.text += _message(604) % Records.display_name([17, offer.treasure, 0], story) + "\n" + _message(605)
		_controls()
		return
	if order in [5, 6, 7] and target == story.flagship.captain_id:
		order = PURSUING_PLAYER # Local dispatch only, never overwrite the sailing order.
	if order == 255 or order in [5, 6, 7]:
		var sailor := admiral if order == 255 else target
		var flags = story.get("people", {}).get(str(sailor), {}).get("flags", Records.initial([3, sailor, 49], 8, -1))
		var countries: Array = Records.guild_info.countries
		if flags == null or (int(flags) & 15) >= countries.size():
			_notice(_message(225))
			return
		var nation: String = countries[int(flags) & 15]
		%ContactText.text += _message(216 if order == 255 else HAIL_MESSAGES[order]) % [
				nation, Records.display_name([3, sailor, 0], story)]
	elif order in [1, 2]:
		%ContactText.text += _message(HAIL_MESSAGES[order]) % Records.display_name([12, target, 4], story)
	elif order >= 0 and order < HAIL_MESSAGES.size():
		%ContactText.text += _message(HAIL_MESSAGES[order])
		# 0x24546 clears the return flag. 0x24559 passes the other admiral first.
		if order in [3, 4, PURSUING_PLAYER]:
			stage = Stage.THREAT
			%SelectFleet.text = %SelectFleet.get_meta("formation")
	_controls()


func start_tactics(before: Dictionary, prepared, parley := true, interrupted := false) -> void:
	show()
	# Outgoing A1 can commit a chapter change without setting variable 63.
	# An incoming encounter still needs an actual opponent to offer terms.
	if prepared.plan.get("script_only", false) and prepared.plan.incoming and parley and not interrupted:
		sea.session.story = before
		sea._refresh()
		_notice(get_meta("no_enemy_ships"))
		return
	%Tactics.begin(sea, prepared, parley, interrupted)
	%Tactics.pre_battle_story = before
	stage = Stage.TACTICS
	_controls()


func _formation() -> void:
	plan = Deployment.prepare(sea.ocean, sea.session.story, selected, not battle)
	if plan.is_empty():
		_notice(get_meta("cannot_deploy"))
		return
	stage = Stage.FORMATION
	%SelectFleet.text = %SelectFleet.get_meta("start_turn" if battle else "start_encounter")
	if battle:
		%ContactText.text = get_meta("deployment") % [sea.session.story.flagship.name, "・".join(_names(selected))]
	for side in [2, 3]:
		if plan.sides[side] != "":
			var attacking: bool = side == (3 if plan.incoming else 2)
			%ContactText.text += "\n" + _message(780 if attacking else 779) % _names(plan.sides[side])
	_controls()


func intercepted(sailing, id: String) -> void:
	sea = sailing
	battle = true
	selected = id
	plan = Deployment.prepare(sea.ocean, sea.session.story, id, true)
	if plan.is_empty():
		return
	sea.get_node("%Commands").hide()
	show()
	stage = Stage.FORMATION
	%ContactText.text = get_meta("intercepted") % "・".join(_names(id))
	%SelectFleet.text = %SelectFleet.get_meta("start_encounter")
	_controls()


func _back() -> void:
	if not is_visible_in_tree():
		return
	if stage == Stage.TACTICS:
		%Tactics.back()
	elif stage in [Stage.NOTICE, Stage.LIST]:
		hide()
		sea.get_node("%Commands").show()
		get_viewport().gui_release_focus()
	else:
		_list()


func _input(action: InputEvent) -> void:
	if is_visible_in_tree() and action.is_action_pressed("ui_cancel") and not %TacticChoice.get_popup().visible:
		_back()
		get_viewport().set_input_as_handled()
