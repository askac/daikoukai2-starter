extends PanelContainer

signal resolved(balance: int)
const Language := preload("res://src/game_language.gd")
const Duel := preload("res://src/duel.gd")
const DIRECTORY := "res://assets/generated/combat/"
var duel: Duel
var catalog: Dictionary
var moves: Array[Button] = []
var hit := false


func _ready() -> void:
	%Pictures.entered.connect(_finish_entry)
	%Pictures.impact.connect(_impact)
	%Pictures.completed.connect(_finish_move)
	for child in %Moves.get_children():
		child.pressed.connect(_choose.bind(moves.size()))
		moves.append(child)


func begin(player_id: int, opponent_id: int, story: Dictionary, generator: Duel.GameRandom = null,
		opponent_first := false, opening_balance := Duel.EVEN, player_stats: Dictionary = {}) -> bool:
	var document = Language.read(DIRECTORY + "combat.json")
	if not document is Dictionary or document.get("schema") != "native-combat-v1":
		return false
	catalog = document
	if not catalog.people.has(str(player_id)) or not catalog.people.has(str(opponent_id)):
		return false
	var player: Dictionary = catalog.people[str(player_id)].duplicate()
	player.merge(story.get("captain_stats", {}), true)
	player.merge(story.get("people", {}).get(str(player_id), {}), true)
	player.merge(player_stats, true)
	player.weapon = 0
	player.weapon_kind = 0
	player.armor = 0
	for item_id in preload("res://src/equipment.gd").equipped(story, catalog.items).values():
		var item: Dictionary = catalog.items[item_id]
		if item.kind == 6:
			player.armor += int(item.power)
		elif item.kind < 4:
			player.weapon_kind = int(item.kind)
			player.weapon = int(item.power)
	var opponent: Dictionary = catalog.people[str(opponent_id)].duplicate()
	opponent.merge(story.get("people", {}).get(str(opponent_id), {}), true)
	%Fighters.text = "%s   /   %s" % [opponent.name, player.name]
	duel = Duel.new(player, opponent, generator if generator else Duel.GameRandom.new(randi()), opponent_first, opening_balance)
	if not %Pictures.prepare(DIRECTORY, catalog, player_id, duel, story.has("voyage")):
		return false
	show()
	_refresh()
	for button in moves:
		button.disabled = true
	return true


func _finish_entry() -> void:
	for button in moves:
		button.disabled = false
	moves[0].grab_focus()


func _show_balance(turn: int) -> void:
	%Balance.value = duel.balance
	%Round.text = %Round.get_meta("format") % [1 + (turn >> 1), Duel.LIMIT >> 1, duel.balance]


func _refresh() -> void:
	_show_balance(duel.turn)
	var choices: Array = catalog.attacks if duel.attacking_side == 0 else catalog.defenses
	for i in moves.size():
		moves[i].text = choices[i]


func _choose(index: int) -> void:
	if not visible or not duel or duel.finished() or %Pictures.playing:
		return
	var attacker := duel.attacking_side
	var other := duel.cpu_move(1)
	var previous_balance := duel.balance
	if attacker == 0:
		duel.play(index, other)
	else:
		duel.play(other, index)
	hit = duel.balance != previous_balance
	%Pictures.play(duel, attacker, hit)


func _impact() -> void:
	_show_balance(duel.turn - 1)
	get_node("/root/GameSession").play_effect(2 if hit else 3)


func _finish_move() -> void:
	if duel.finished():
		hide()
		resolved.emit(duel.balance)
	else:
		_refresh()
