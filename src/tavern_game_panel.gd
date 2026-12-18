extends Control

signal closed

const Table := preload("res://src/tavern_game.gd")
const Game := Table.Game
const Phase := Table.Phase
const Opening := preload("res://src/opening.gd")
const VALUES := ["A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K"]
const CARD := Vector2(32, 48)
const DIE := Vector2(24, 24)
var story: Dictionary
var opening
var table: Table
var cards: Texture2D
var dice: Texture2D


func _ready() -> void:
	%Stake.setup(%Apply, %Maximum)
	%Blackjack.pressed.connect(_play.bind(Game.BLACKJACK))
	%Dice.pressed.connect(_play.bind(Game.DICE))
	%Back.pressed.connect(back)
	%Apply.pressed.connect(_apply)
	%Other.pressed.connect(_other)
	%Hands.draw.connect(_draw_hands)
	for i in Table.DICE:
		var die := Button.new()
		die.toggle_mode = true
		die.custom_minimum_size = Vector2(46, 40)
		die.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		die.tooltip_text = get_meta("hold")
		%Keep.add_child(die)


func _message(id: int) -> String:
	return opening.page(id, opening.service_messages)


func begin(pending: Dictionary, source) -> void:
	story = pending
	opening = source
	var session := get_node("/root/GameSession")
	var path: String = session.opening_directory(session.route)
	if not cards:
		cards = Opening.texture(path + "cards.png")
		dice = Opening.texture(path + "dice.png")
	show()
	_menu([])


func _menu(replies: Array) -> void:
	table = null
	var lines := PackedStringArray()
	for id in replies:
		lines.append(_message(id))
	if story.gold < Table.MINIMUM:
		lines.append(_message(1010) if story.gold == 0 else get_meta("short"))
	%Title.text = opening.tavern_labels[-1]
	%Cash.text = get_meta("cash") % story.gold
	%Speech.text = "\n".join(lines)
	%Games.show()
	%Blackjack.disabled = story.gold < Table.MINIMUM
	%Dice.disabled = story.gold < Table.MINIMUM
	%Actions.hide()
	%Bet.hide()
	%Hands.hide()
	%Keep.hide()
	%Back.show()
	(%Back if story.gold < Table.MINIMUM else %Blackjack).grab_focus()


func _play(game: Game) -> void:
	if story.gold < Table.MINIMUM:
		return
	table = Table.new(story, game)
	%Games.hide()
	%Title.text = %Blackjack.text if game == Game.BLACKJACK else %Dice.text
	_refresh()


func _refresh() -> void:
	%Actions.show()
	%Bet.visible = table.phase == Phase.BET
	%Back.visible = table.phase not in [Phase.CARDS, Phase.ROLL, Phase.RAISE]
	%Keep.visible = table.phase == Phase.ROLL
	%Hands.visible = table.phase != Phase.INVITATION
	%Hands.queue_redraw()
	%Other.hide()
	%Apply.text = get_meta("accept")
	var line := _message(table.speech)
	%Cash.text = get_meta("cash") % story.gold
	if table.stake > 0:
		%Cash.text += get_meta("wager") % table.stake
	match table.phase:
		Phase.BET:
			%Stake.max_value = table.maximum()
			%Stake.value = Table.MINIMUM
			%Limit.text = _message(995).replace("%3ld", "%d") % table.maximum()
		Phase.RAISE:
			line = line % table.proposal
			%Other.text = get_meta("refuse")
			%Other.show()
		Phase.CARDS:
			%Apply.text = get_meta("hit")
			%Other.text = get_meta("stand")
			%Other.show()
		Phase.ROLL:
			if table.speech in [988, 989, 991]:
				line = line % table.stake
			line += "　" + get_meta("rolls") % [table.rolls, Table.ROLLS]
			%Apply.text = get_meta("roll")
			%Other.text = get_meta("settle")
			%Other.show()
			for i in Table.DICE:
				var die: Button = %Keep.get_child(i)
				die.disabled = i in table.held
				die.set_pressed_no_signal(die.disabled)
				var value: int = table.hands[Table.PLAYER][i]
				die.text = str(value + 1) if not dice else ""
				if dice:
					var face := AtlasTexture.new()
					face.atlas = dice
					face.region = Rect2(Vector2(value * DIE.x, 0), DIE)
					die.icon = face
		Phase.RESULT:
			var more: bool = story.gold >= Table.MINIMUM
			var next := (981 if more else 980) if table.game == Game.BLACKJACK else (1005 if more else 1004)
			line += "　" + _message(next)
			%Apply.text = get_meta("again" if more else "leave")
	%Speech.text = line
	if %Bet.visible:
		%Stake.get_line_edit().grab_focus()
	else:
		%Apply.grab_focus()


func _apply() -> void:
	if not table or not %Actions.is_visible_in_tree():
		return
	match table.phase:
		Phase.INVITATION, Phase.RESULT:
			if story.gold < Table.MINIMUM:
				back()
				return
			table.start()
		Phase.BET:
			%Stake.apply()
			table.bet(int(%Stake.value))
		Phase.RAISE: table.answer(true)
		Phase.CARDS: table.hit()
		Phase.ROLL:
			var keep := []
			for i in Table.DICE:
				if %Keep.get_child(i).button_pressed:
					keep.append(i)
			table.roll(keep)
	_refresh()


func _other() -> void:
	match table.phase:
		Phase.CARDS: table.stand()
		Phase.ROLL: table.settle()
		Phase.RAISE: table.answer(false)
	_refresh()


func back() -> void:
	if not table:
		hide()
		closed.emit()
	elif %Back.visible:
		_menu(table.goodbye())


func _label(point: Vector2, caption: String, color := Color("291f14")) -> void:
	%Hands.draw_string(%Title.get_theme_font("font"), point, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, color)


@warning_ignore("integer_division")
func _cards(hand: Array, y: int, title: String, concealed: bool) -> void:
	_label(Vector2(4, y + 28), title)
	for i in hand.size():
		var card: int = Table.DECK_SIZE if concealed else int(hand[i])
		var point := Vector2(96 + 46 * i, y)
		if cards:
			%Hands.draw_texture_rect_region(cards, Rect2(point, CARD),
					Rect2(Vector2(card / Table.SUIT_SIZE * CARD.x, 0), CARD))
		else:
			%Hands.draw_rect(Rect2(point, CARD), Color("faf0dc"))
		if not concealed:
			var rank: String = VALUES[card % Table.SUIT_SIZE]
			if not cards:
				rank += get_meta("suits")[card / Table.SUIT_SIZE]
			_label(point + Vector2(2, 15), rank, Color.BLACK)
	if not concealed:
		_label(Vector2(436, y + 28), _message(978) % Table.total(hand))


func _draw_hands() -> void:
	if not table:
		return
	if table.game == Game.BLACKJACK:
		_cards(table.dealer, 0, get_meta("dealer"), table.phase != Phase.RESULT)
		_cards(table.player, 58, get_meta("player"), false)
	elif table.phase in [Phase.ROLL, Phase.RESULT]:
		for seat in table.hands.size():
			var hand: Array = table.hands[seat]
			var top := 40 * seat
			_label(Vector2(4, top + 22), get_meta("seats")[seat])
			if hand.is_empty() or (seat == Table.PLAYER and table.phase == Phase.ROLL):
				continue
			for i in hand.size():
				var point := Vector2(107 + 50 * i, top + 3)
				if dice:
					%Hands.draw_texture_rect_region(dice, Rect2(point, DIE), Rect2(Vector2(hand[i] * DIE.x, 0), DIE))
				else:
					_label(point + Vector2(0, 19), str(hand[i] + 1))
			var rank := Table.PAIRS.find(Table.score(hand)[0])
			_label(Vector2(366, top + 22), get_meta("ranks")[rank])
