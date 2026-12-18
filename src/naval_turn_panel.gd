extends HBoxContainer

signal closed
const Language := preload("res://src/game_language.gd")
const Turn := preload("res://src/naval_turn.gd")
const CMD := Turn.Command
enum Phase {COMMAND, ROUTE, CONFIRM_MOVE, PIVOT, STOP, INFO, ITEMS, TARGET, CHALLENGE, DUEL, WITHDRAW, COMPLETE, CAPTURE, TRANSFER, SIGNAL, ESCORT, ORDERS, ORDER_TARGET, PARLEY}
var phase := Phase.COMMAND
var turn: Turn
var sea
var moved := false
var has_next := false
var report := {}
var pre_battle_story := {}
var opponent := {}
var labels: Array
var highlights := {}
var quantity := SpinBox.new()
var ship_name := LineEdit.new()
var selected_prize := {}
var selected_escort := {}
var store_field := ""
var choosing_stores := false


func _ready() -> void:
	add_child(quantity)
	add_child(ship_name)
	quantity.hide()
	ship_name.hide()
	%TacticChoice.item_selected.connect(func(_index): _transfer_limit())
	%TacticChoice.item_selected.connect(func(index):
		if phase == Phase.INFO:
			%NavalReport.display(index))
	%TacticCommands.item_selected.connect(_command)
	%TacticSelect.pressed.connect(_select)
	%TacticBack.pressed.connect(back)
	%SeaDuel.resolved.connect(_end_duel)


func prepare(sailing, formation: Dictionary) -> Turn:
	var catalog = Language.read("res://assets/generated/combat/combat.json")
	var fresh := Turn.new()
	if (sailing.texts.naval_labels.size() != CMD.size() or sailing.texts.naval_info_labels.size() != %NavalReport.Page.size()
			or not catalog is Dictionary):
		return null
	if not fresh.begin(formation, sailing.ocean.world, sailing.session.story, catalog):
		return null
	return fresh


func begin(sailing, prepared: Turn, parley: bool, interrupted: bool) -> void:
	sea = sailing
	choosing_stores = false
	if not interrupted:
		sea.session.play_music(16)
	turn = prepared
	turn.player_stats.merge(sea.session.story.get("people", {}).get(str(int(turn.flagship.captain)), {}), true)
	turn._refresh_player_stats(turn.flagship)
	labels = sea.texts.naval_labels
	moved = false
	report = {}
	opponent = {}
	show()
	has_next = turn.plan.get("incoming", false)
	if parley and (has_next or turn.merchant_offer()):
		_show_phase(Phase.PARLEY)
	else:
		if not interrupted:
			turn.check_desertion()
		_show_phase(Phase.COMPLETE if has_next else Phase.COMMAND)


func _add(label: String, value: Variant, enabled := true) -> void:
	var i: int = %TacticChoice.item_count
	%TacticChoice.add_item(label)
	%TacticChoice.set_item_metadata(i, value)
	%TacticChoice.set_item_disabled(i, not enabled)


func _ship_name(ship: Dictionary) -> String:
	if ship.fleet == "player":
		if int(ship.ship) == 0:
			return sea.session.story.flagship.name
		var escort: Dictionary = sea.session.story.get("escorts", {}).get(str(int(ship.ship)), {})
		return str(ship.get("name", escort.get("name", get_meta("escort_name"))))
	return get_meta("enemy_ship_name") % [sea.ocean.world.fleets[ship.fleet].name, ship.ship + 1]


func _prize_name(field: String) -> String:
	if field == "cargo":
		var goods: Array = sea.ocean.world.get("goods", [])
		var id := turn.prize.cargo_id
		return str(goods[id].name) if id >= 0 and id < goods.size() else get_meta("cargo_number") % id
	var index := Turn.Prize.Supplies.STORES.find(field)
	var names: Array = sea.texts.supply_labels
	return str(names[index]) if index >= 0 and index < names.size() else get_meta("supplies")


func _show_phase(next: Phase) -> void:
	phase = next
	highlights = {}
	%TacticChoice.clear()
	%TacticCommands.clear()
	%TacticCommands.visible = phase == Phase.COMMAND
	%Formation.visible = phase != Phase.INFO
	%NavalReport.visible = phase == Phase.INFO
	%TacticSelect.disabled = false
	quantity.visible = phase == Phase.TRANSFER
	ship_name.visible = phase == Phase.CAPTURE
	%TacticSelect.text = %TacticSelect.get_meta("select")
	%TacticBack.text = %TacticBack.get_meta("back")
	var ship := turn.actor
	var heading := "%s   %s" % [_ship_name(ship), ship.cell]
	match phase:
		Phase.PARLEY:
			if turn.plan.incoming:
				var power := turn.strengths()
				heading = "\n".join(sea.texts.service_messages["820" if power.x * 3 < power.y * 2 else "821"])
				for i in sea.texts.encounter_labels.size():
					_add(sea.texts.encounter_labels[i], i)
			else:
				heading = "\n".join(sea.texts.service_messages["815"])
				_add(get_meta("accept"), 0)
				_add(get_meta("fight"), 1)
		Phase.COMMAND:
			heading += get_meta("round") % [turn.round_number, turn.allowance, turn.plan.wind, turn.plan.strength]
			var enabled := turn.commands()
			for i in enabled.size():
				%TacticCommands.add_item(labels[i])
				%TacticCommands.set_item_disabled(i, not enabled[i])
		Phase.ROUTE:
			var state: Dictionary = turn.path.back()
			heading = get_meta("route_points") % [_ship_name(ship), state.cell, state.points, turn.allowance]
			highlights = turn.reachable(state)
			for step in turn.steps(state):
				_add(get_meta("movement_cost") % [step.cell, state.points - step.points], step.cell)
			if turn.path.size() > 1:
				_add(get_meta("finish_route"), "finish")
				_add(get_meta("undo_step"), "undo")
			elif not turn.pivots().is_empty():
				_add(get_meta("pivot"), "pivot")
		Phase.CONFIRM_MOVE:
			heading = get_meta("move_confirm") % [sea.texts.service_messages["768"][0],
					turn.path.back().cell, turn.path.back().points]
			%TacticSelect.text = %TacticSelect.get_meta("confirm")
		Phase.PIVOT:
			heading = sea.texts.service_messages["769"][0]
			for change in turn.pivots():
				_add(get_meta("turn_left" if change < 0 else "turn_right"), change)
		Phase.STOP, Phase.WITHDRAW:
			heading = sea.texts.service_messages["775" if phase == Phase.STOP else "776"][0]
			%TacticSelect.text = %TacticSelect.get_meta("confirm")
		Phase.INFO:
			%NavalReport.begin(self)
		Phase.SIGNAL:
			var flags := int(ship.signal_flags)
			_add(get_meta("cancel_withdraw" if flags & 8 else "fleet_withdraw"), 8)
			_add(get_meta("disperse" if flags & 4 else "rally"), 4)
			_add(get_meta("defend" if flags & 1 else "attack_stance"), 1)
		Phase.ESCORT:
			for escort in turn.active_escorts():
				if turn.battle_window().has_point(escort.cell):
					_add(_ship_name(escort), escort)
		Phase.ORDERS:
			heading = _ship_name(selected_escort)
			_add(get_meta("evade" if int(selected_escort.signal_flags) & 2 else "attack"), 2)
			_add(get_meta("prefer_boarding" if selected_escort.prefer_guns else "prefer_guns"), 16)
			_add(get_meta("choose_target"), 128)
		Phase.ORDER_TARGET:
			_add(get_meta("delegate_target"), null)
			for enemy in turn.order:
				if int(enemy.side) % 2 and enemy.crew > 0 and enemy.hull > 0 and not enemy.get("withdrawn", false) and turn.battle_window().has_point(enemy.cell):
					_add(_ship_name(enemy), enemy)
		Phase.ITEMS:
			heading = get_meta("equip_prompt")
			for id in Turn.Prize.Equipment.carried(sea.session.story):
				var item: Dictionary = turn.items[id]
				_add(get_meta("equipped") % item.name if id in turn.equipped.values() else item.name, id)
		Phase.TARGET:
			heading = sea.texts.service_messages["772"][0]
			for enemy in turn.targets():
				_add("%s  %s" % [_ship_name(enemy), enemy.cell], enemy)
		Phase.CHALLENGE:
			heading = "\n".join(sea.texts.service_messages["770"])
			_add(get_meta("duel"), true)
			_add(get_meta("board"), false)
		Phase.CAPTURE:
			heading = get_meta("capture_prompt")
			ship_name.text = _ship_name(selected_prize)
			for captain in Turn.Prize.captains(sea.session.story):
				_add(turn.people[str(captain)].name, captain)
		Phase.TRANSFER:
			heading = get_meta("transfer_prompt")
			_add(sea.session.story.flagship.name, 0)
			for slot in sea.session.story.get("escorts", {}):
				_add(sea.session.story.escorts[slot].name, int(slot))
		Phase.COMPLETE:
			heading = _report_text()
			if report.has("experience"):
				heading += get_meta("duel_experience") % report.experience
			if turn.victory_experience:
				heading += get_meta("victory_experience") % turn.victory_experience
			if report.has("experience") or turn.victory_experience:
				heading += get_meta("level") % [turn.player_stats.sword_level, turn.player_stats.sword_experience]
			match turn.outcome:
				"nightfall": heading += "\n" + sea.texts.service_messages["563"][0]
				"player_withdrew": heading += "\n" + sea.texts.service_messages["564"][0]
				"enemy_withdrew": heading += "\n" + sea.texts.service_messages["565"][0]
				"player_flagship_lost": heading += get_meta("player_flagship_lost")
				"enemy_flagship_lost": heading += get_meta("enemy_flagship_lost")
			if turn.prize_gold:
				heading += get_meta("prize_gold") % turn.prize_gold
			if not turn.prize.item_name.is_empty():
				heading += "\n" + turn.prize.item_name
			if turn.settled and not turn.prize.stock.is_empty():
				_add(get_meta("finish_settlement"), null)
				if (not choosing_stores and not turn.prize.hulls.is_empty() and not Turn.Prize.captains(sea.session.story).is_empty()
						and sea.session.story.get("escorts", {}).size() < Turn.Prize.FLEET_SLOTS - 1):
					for unit in turn.prize.hulls:
						_add(get_meta("capture") % [_ship_name(unit), unit.hull, unit.crew], unit)
					_add(get_meta("take_supplies"), true)
				else:
					choosing_stores = true
					for field in turn.prize.stock:
						if turn.prize.stock[field] > 0:
							_add(get_meta("take") % [_prize_name(field), turn.prize.stock[field]], field)
			if has_next:
				heading += get_meta("next_ship") % [_ship_name(ship), ship.cell]
			if has_next or turn.settled:
				%TacticSelect.text = %TacticSelect.get_meta("continue")
			%TacticBack.text = %TacticBack.get_meta("leave")
	%ContactText.text = heading
	%TacticChoice.visible = %TacticChoice.item_count > 0
	%TacticSelect.visible = phase not in [Phase.INFO, Phase.COMMAND] and (phase != Phase.COMPLETE or has_next or turn.settled)
	%TacticBack.visible = not turn.settled or phase in [Phase.CAPTURE, Phase.TRANSFER]
	if %TacticCommands.visible:
		%TacticCommands.focus_selection()
	elif %TacticChoice.visible:
		%TacticChoice.select(0)
		_transfer_limit()
		%TacticChoice.grab_focus()
	elif %TacticSelect.visible:
		%TacticSelect.grab_focus()
	else:
		%TacticBack.grab_focus()
	%Formation.queue_redraw()


func _report_text() -> String:
	if report.is_empty():
		return get_meta("round_done")
	if report.has("message"):
		return "\n".join(sea.texts.service_messages[str(report.message)])
	if report.action == "duel_unavailable":
		return get_meta("duel_unavailable")
	if report.action == "duel":
		if turn.outcome == "duel_won":
			return get_meta("duel_won")
		if turn.outcome == "duel_lost":
			return get_meta("duel_lost")
		if opponent.crew == 0:
			return get_meta("reinforcement_lost")
		return get_meta("duel_timeout") % turn.duel_balance
	if report.action == "challenge_blocked":
		return "\n".join(sea.texts.service_messages["771"]) + (get_meta("board_blocked") % _ship_name(opponent))
	var name := _ship_name({"fleet": report.fleet, "ship": report.slot})
	var text: String = get_meta("ship_movement") % [name, report.from, report.to, report.facing]
	match report.action:
		"board", "fire":
			var victim := _ship_name({"fleet": report.target, "ship": report.target_slot})
			text += get_meta("board_damage" if report.action == "board" else "gun_damage") % [
					victim, report.crew_loss, report.hull_loss]
		"withdraw": text += get_meta("withdrew")
	return text


func _command(command: int) -> void:
	if phase != Phase.COMMAND or not %TacticCommands.is_visible_in_tree():
		return
	match command:
		CMD.MOVE: _show_phase(Phase.ROUTE)
		CMD.ATTACK: _show_phase(Phase.TARGET)
		CMD.INFO: _show_phase(Phase.INFO)
		CMD.SIGNAL: _show_phase(Phase.SIGNAL)
		CMD.ORDERS: _show_phase(Phase.ESCORT)
		CMD.STOP: _show_phase(Phase.STOP)
		CMD.ITEMS: _show_phase(Phase.ITEMS)
		CMD.WITHDRAW: _show_phase(Phase.WITHDRAW)


func map_choices() -> Dictionary:
	var cells := {}
	if phase not in [Phase.ROUTE, Phase.TARGET, Phase.ESCORT, Phase.ORDER_TARGET] or not %TacticChoice.visible:
		return cells
	for i in %TacticChoice.item_count:
		if %TacticChoice.is_item_disabled(i):
			continue
		var choice: Variant = %TacticChoice.get_item_metadata(i)
		if choice is Vector2i:
			cells[choice] = i
		elif choice is Dictionary:
			cells[choice.cell] = i
	return cells


func pick_cell(cell: Vector2i) -> bool:
	var cells := map_choices()
	if not cells.has(cell):
		return false
	%TacticChoice.select(cells[cell])
	_select()
	return true


func _select() -> void:
	if not %TacticSelect.is_visible_in_tree():
		return
	var choice: Variant
	if %TacticChoice.visible:
		var i: int = %TacticChoice.selected
		if i < 0 or %TacticChoice.is_item_disabled(i):
			return
		choice = %TacticChoice.get_item_metadata(i)
	match phase:
		Phase.PARLEY:
			if turn.plan.incoming:
				match choice:
					1:
						var captain: Dictionary = turn.player_stats
						if int(captain.challenge_stat) + int(captain.sailing_level) > turn.combat.random.below(150):
							turn.outcome = "player_withdrew"
							report = {"message": 822}
						else:
							report = {"message": 824}
					2:
						sea.session.story = sea.session.story.duplicate(true)
						report = {"message": turn.surrender(sea.session.story)}
			elif choice == 0:
				turn.outcome = "merchant_released"
			if turn.outcome.is_empty():
				turn.check_desertion()
				_show_phase(Phase.COMPLETE if turn.plan.incoming else Phase.COMMAND)
			else:
				_finish()
		Phase.ROUTE:
			if choice is Vector2i:
				if turn.step_to(choice):
					_show_phase(Phase.ROUTE)
			elif choice == "undo":
				turn.path.pop_back()
				_show_phase(Phase.ROUTE)
			elif choice == "pivot":
				_show_phase(Phase.PIVOT)
			else:
				_show_phase(Phase.CONFIRM_MOVE)
		Phase.CONFIRM_MOVE:
			if turn.commit_move():
				_after_move()
		Phase.PIVOT:
			turn.actor.facing = posmod(turn.actor.facing + int(choice), Turn.HEX.size())
			turn.actor.helm = 0
			_after_move()
		Phase.SIGNAL:
			turn.signal_fleet(int(choice))
			_show_phase(Phase.SIGNAL)
		Phase.ITEMS:
			if Turn.Prize.Equipment.toggle(turn.equipped, int(choice), turn.items):
				turn.equipment_changed = true
				_show_phase(Phase.ITEMS)
			else:
				sea.use_battle_item(choice)
		Phase.ESCORT:
			selected_escort = choice
			_show_phase(Phase.ORDERS)
		Phase.ORDERS:
			if choice == 128:
				_show_phase(Phase.ORDER_TARGET)
			else:
				if choice == 2:
					selected_escort.signal_flags ^= 3
				else:
					selected_escort.prefer_guns = not selected_escort.prefer_guns
				_show_phase(Phase.ORDERS)
		Phase.ORDER_TARGET:
			if choice == null:
				selected_escort.erase("ordered_target")
			else:
				selected_escort.ordered_target = choice
			_show_phase(Phase.ORDERS)
		Phase.TARGET:
			opponent = choice
			if Turn.Combat.distance(turn.actor.cell, opponent.cell) > 1:
				var crew := int(opponent.crew)
				var hull := int(opponent.hull)
				if turn.attack(opponent):
					report = {"action": "fire", "fleet": turn.actor.fleet, "slot": turn.actor.ship,
							"from": turn.actor.cell, "to": turn.actor.cell, "facing": turn.actor.facing,
							"target": opponent.fleet, "target_slot": opponent.ship,
							"crew_loss": crew - int(opponent.crew), "hull_loss": hull - int(opponent.hull)}
					_finish()
			elif opponent.flagship:
				_show_phase(Phase.CHALLENGE)
			else:
				_board()
		Phase.CHALLENGE:
			if choice and turn.can_reach_admiral(opponent):
				_start_duel()
			else:
				if choice:
					report = {"action": "challenge_blocked"}
				_board()
		Phase.STOP:
			_finish()
		Phase.WITHDRAW:
			turn.actor.withdrawn = true
			_finish()
		Phase.COMPLETE:
			if turn.settled:
				if choice is Dictionary:
					selected_prize = choice
					_show_phase(Phase.CAPTURE)
				elif choice is bool:
					choosing_stores = true
					_show_phase(Phase.COMPLETE)
				elif choice is String:
					store_field = choice
					_show_phase(Phase.TRANSFER)
				else:
					back()
			elif has_next and (turn.actor.fleet != "player" or not turn.actor.flagship):
				report = turn.play_opponent()
				if report.action == "duel":
					opponent = turn.actor
					_start_duel()
				else:
					_finish()
			elif has_next:
				report = {}
				moved = false
				turn.start_path()
				_show_phase(Phase.COMMAND)
		Phase.CAPTURE:
			if turn.prize.capture(sea.session.story, selected_prize, int(choice), ship_name.text):
				_show_phase(Phase.COMPLETE)
		Phase.TRANSFER:
			var stores := _stores(int(choice))
			if turn.prize.take(stores, _hold(int(choice)), store_field, int(quantity.value)):
				_show_phase(Phase.COMPLETE)


func return_from_item() -> void:
	turn.inventory.clear()
	for id in Turn.Prize.Equipment.carried(sea.session.story):
		turn.inventory.append(turn.items[id].name)
	_show_phase(Phase.COMMAND if turn.inventory.is_empty() else Phase.ITEMS)


func _stores(slot: int) -> Dictionary:
	return sea.session.story if slot == 0 else sea.session.story.escorts[str(slot)]


func _hold(slot: int) -> int:
	if slot == 0:
		return int(Turn.Deployment.Traffic.design(sea.ocean.world, sea.session.story.flagship).hold)
	return int(Turn.Deployment.Traffic.design(sea.ocean.world, _stores(slot)).hold)


func _transfer_limit() -> void:
	if phase != Phase.TRANSFER or %TacticChoice.selected < 0:
		return
	var slot := int(%TacticChoice.get_item_metadata(%TacticChoice.selected))
	quantity.min_value = 0
	quantity.max_value = turn.prize.transfer_limit(_stores(slot), _hold(slot), store_field)
	quantity.min_value = mini(1, int(quantity.max_value))
	quantity.value = quantity.max_value
	%TacticSelect.disabled = quantity.max_value == 0


func _after_move() -> void:
	moved = true
	if turn.targets().is_empty():
		_finish()
	else:
		_show_phase(Phase.TARGET)


func _finish() -> void:
	if report.get("action") == "fire":
		sea.session.play_effect(0)
		if report.get("hull_loss", 0) or report.get("crew_loss", 0):
			get_tree().create_timer(0.3).timeout.connect(_impact)
	has_next = turn.finish()
	if not turn.outcome.is_empty() and not turn.settled:
		sea.session.story = sea.session.story.duplicate(true)
		turn.settle(sea.session.story, sea.ocean.world, true)
		if turn.outcome in ["enemy_flagship_lost", "duel_won", "enemy_withdrew"]:
			sea.session.play_music(sea.session.FANFARE, 17)
		elif turn.outcome in ["player_flagship_lost", "duel_lost"]:
			sea.session.play_music(20)
	_show_phase(Phase.COMPLETE)


func _impact() -> void:
	if visible:
		sea.session.play_effect(1)


func _board() -> void:
	if turn.attack(opponent):
		_finish()


func _start_duel() -> void:
	var player: Dictionary = turn.flagship
	var story: Dictionary = sea.session.story.duplicate()
	story.equipment = turn.equipped
	if not %SeaDuel.begin(player.captain, opponent.captain, story, turn.combat.random,
			turn.actor.fleet != "player", turn.opening_balance(opponent), turn.player_stats):
		report = {"action": "duel_unavailable"}
		has_next = false
		_show_phase(Phase.COMPLETE)
		return
	phase = Phase.DUEL
	%ContactRows.hide()


func _end_duel(balance: int) -> void:
	report = {"action": "duel", "experience": turn.resolve_duel(opponent, balance)}
	%ContactRows.show()
	_finish()


func back() -> void:
	if not is_visible_in_tree() or %TacticChoice.get_popup().visible:
		return
	match phase:
		Phase.INFO:
			_show_phase(Phase.COMMAND)
		Phase.CAPTURE, Phase.TRANSFER:
			_show_phase(Phase.COMPLETE)
		Phase.ORDER_TARGET:
			_show_phase(Phase.ORDERS)
		Phase.ORDERS:
			_show_phase(Phase.ESCORT)
		Phase.COMMAND, Phase.COMPLETE, Phase.PARLEY:
			hide()
			var opponent_fleet: String = turn.plan.sides[1] if turn.settled else ""
			if turn.settled:
				turn.finish_settlement(sea.session.story, sea.ocean.world)
			var diplomacy_notice := turn.diplomacy_notice
			turn = null
			highlights = {}
			if not opponent_fleet.is_empty():
				sea.finish_battle(opponent_fleet, pre_battle_story, diplomacy_notice)
				pre_battle_story = {}
			else:
				sea.session.story = pre_battle_story
				pre_battle_story = {}
				sea.session.play_sailing_music()
				closed.emit()
		Phase.CONFIRM_MOVE, Phase.PIVOT:
			_show_phase(Phase.ROUTE)
		Phase.CHALLENGE:
			_board()
		Phase.TARGET:
			if moved:
				_finish()
			else:
				_show_phase(Phase.COMMAND)
		_:
			turn.start_path()
			_show_phase(Phase.COMMAND)
