extends RefCounted

const Parts := preload("res://src/portrait_parts.gd")
const RandomSource := preload("res://src/game_random.gd")
enum Game { BLACKJACK, DICE }
enum Phase { INVITATION, BET, RAISE, CARDS, ROLL, RESULT }
# MAIN 0x32626, 0x328BF and 0x33EDF use the same stake range.
const MINIMUM := 10
const MAXIMUM := 500
const SUIT_SIZE := 13
const DECK_SIZE := SUIT_SIZE * 4
const CARD_LIMIT := 7 # 0x32D5C, next deck index 8 with index 1 reserved.
const DEALER_LIMIT := 6
const TARGET := 21
const DICE := 5
const SIDES := 6
const ROLLS := 3
const PLAYER := 2
const SEATS := PLAYER + 1
const PAIRS := [0, 1, 2, 3, 4, 6, 10]
var story: Dictionary
var game: Game
var phase: Phase
var starting_cash: int
var before: int
var stake: int
var proposal: int
var speech: int
var deck: Array
var player: Array
var dealer: Array
var hands: Array
var held: Array
var rolls: int
var first: int
var speaker: int
var opponents: Array[Vector2i] = []


func _init(pending: Dictionary, selection: Game) -> void:
	story = pending
	game = selection
	starting_cash = story.gold
	speech = 979 if game == Game.BLACKJACK else 1001
	# MAIN 0x32E93 and 0x3318F draw a face code, then 0xBFFA draws its bank.
	if starting_cash >= MINIMUM:
		for i in 1 if game == Game.BLACKJACK else PLAYER:
			var code := _draw(Parts.VARIANTS) | Parts.COMPOSITE
			opponents.append(Vector2i(_draw(Parts.BANKS), code))


func _draw(bound: int) -> int:
	var rng := RandomSource.new(RandomSource.service_seed(story))
	var result := rng.below(bound)
	story.scenario_seed = rng.state
	return result


func maximum() -> int:
	return mini(story.gold, MAXIMUM)


func goodbye() -> Array:
	var gain := int(story.gold) - starting_cash
	if story.gold == 0 or absi(gain) <= 500:
		return []
	if game == Game.BLACKJACK:
		return [982 if gain > 0 else 983]
	return [1006, 1007] if gain > 0 else [1008, 1009]


func start() -> void:
	if phase not in [Phase.INVITATION, Phase.RESULT] or maximum() < MINIMUM:
		return
	before = story.gold
	stake = 0
	proposal = 0
	speech = 962
	phase = Phase.BET
	if game == Game.BLACKJACK:
		# MAIN 0x3263E..0x3269E makes four passes, always drawing from the whole deck.
		deck = range(DECK_SIZE)
		for i in DECK_SIZE * 4:
			var index := i % DECK_SIZE
			var other := _draw(DECK_SIZE)
			var card: int = deck[index]
			deck[index] = deck[other]
			deck[other] = card
		player = [deck[0]]
		dealer = [deck[1]]
	else:
		hands = [[], [], []]
		rolls = 0
		held = []
		speaker = _draw(PLAYER)


@warning_ignore("integer_division")
func bet(amount: int) -> void:
	if phase != Phase.BET or amount < MINIMUM or amount > maximum():
		return
	stake = amount
	if game == Game.BLACKJACK:
		story.gold -= stake
		speech = 963 if stake < 20 else (964 if stake > 200 else 965)
		phase = Phase.CARDS
		hit()
		return
	# 0x33C49..0x33DE2. The proposed increase is rounded before the original is added.
	if stake < 200 and _draw(4) != 0:
		proposal = stake + stake * (1 + _draw(10 if stake < 100 else 5)) / 10
		speech = 985
		phase = Phase.RAISE
	else:
		speech = 993
		_start_dice()


@warning_ignore("integer_division")
func answer(accept: bool) -> void:
	if phase != Phase.RAISE:
		return
	if accept:
		stake = proposal
		speech = 986
	elif _draw(3) == 0:
		speech = 991
	elif _draw(2) != 0:
		stake = proposal
		speech = 988
	else:
		stake = (stake + proposal) / 2
		speech = 989
	stake = mini(stake, maximum())
	_start_dice()


# MAIN 0x327C6 and 0x3299E. One ace may count as eleven.
static func total(hand: Array) -> int:
	var ace := false
	var count := 0
	for card in hand:
		var rank := int(card) % SUIT_SIZE + 1
		count += mini(10, rank)
		ace = ace or rank == 1
	return count + 10 if ace and count <= 11 else count


# The lookup returns the winnings multiplier and the player's message ID.
# The dealer has a parallel set of six messages starting at 972.
static func award(hand: Array, points: int) -> Array:
	if points == TARGET:
		if hand.size() == 2:
			if 0 in hand and 10 in hand:
				return [5, 966]
			if int(hand[0]) % SUIT_SIZE > 9 or int(hand[1]) % SUIT_SIZE > 9:
				return [2, 967]
		if hand.size() == 3:
			var cards := hand.duplicate()
			cards.sort()
			if cards[0] % SUIT_SIZE == cards[1] % SUIT_SIZE and cards[1] % SUIT_SIZE == cards[2] % SUIT_SIZE:
				return [3, 969]
			if cards[0] + 1 == cards[1] and cards[1] + 1 == cards[2]:
				return [3, 970]
	if points > 0 and hand.size() >= 5:
		return [3, 971]
	return [1, 968]


func hit() -> void:
	if phase != Phase.CARDS:
		return
	player.append(deck[player.size() + 1])
	if total(player) > TARGET or player.size() == CARD_LIMIT:
		stand()


func stand() -> void:
	if phase != Phase.CARDS:
		return
	while total(dealer) < 17 and dealer.size() < DEALER_LIMIT:
		dealer.append(deck[player.size() + dealer.size()])
	# MAIN 0x329DC, 0x32B0C. A bust counts as zero and the dealer wins ties.
	var mine := total(player)
	var theirs := total(dealer)
	if mine > TARGET:
		mine = 0
	if theirs > TARGET:
		theirs = 0
	var won := mine > theirs
	var result := award(player if won else dealer, mine if won else theirs)
	story.gold = maxi(0, before + (1 if won else -1) * stake * int(result[0]))
	speech = int(result[1]) + (0 if won else 6)
	phase = Phase.RESULT


# MAIN 0x33A2B sorts the holds together with the dice. A hold survives
# both later throws. Opponents keep every repeated face (0x332A0).
func _throw(dice: Array, locks: Array) -> void:
	var pairs := []
	for i in DICE:
		var value: int = dice[i] if locks.has(i) else _draw(SIDES)
		pairs.append([value, i])
	pairs.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var previous := locks.duplicate()
	dice.clear()
	locks.clear()
	for pair in pairs:
		if pair[1] in previous:
			locks.append(dice.size())
		dice.append(pair[0])


func _opponent(seat: int) -> void:
	var dice: Array = hands[seat]
	var locks := []
	for turn in ROLLS:
		_throw(dice, locks)
		for i in DICE:
			if i not in locks and dice.count(dice[i]) > 1:
				locks.append(i)


func _start_dice() -> void:
	story.gold -= stake
	phase = Phase.ROLL
	for seat in range(first, PLAYER):
		_opponent(seat)
	roll([])


func roll(keep: Array) -> void:
	if phase != Phase.ROLL:
		return
	var locked := held.duplicate()
	for index in keep:
		if not index is int or index < 0 or index >= DICE:
			return
		if index not in locked:
			locked.append(index)
	if locked.size() == DICE:
		settle()
		return
	held = locked
	_throw(hands[PLAYER], held)
	rolls += 1
	if rolls == ROLLS:
		settle()


# 0x3331E counts equal pairs, so a full house beats three of a kind.
# MAIN maps face index zero to six only after sorting (0x33FEC).
# In a two-pair tie it compares the first repeated index before the second.
static func score(dice: Array) -> Array:
	var pairs := 0
	var first_pair := 0
	var second_pair := 0
	var triplet := 0
	for value in SIDES:
		var count := dice.count(value)
		@warning_ignore("integer_division")
		pairs += count * (count - 1) / 2
		if count < 2:
			continue
		var rank := value if value else SIDES
		if count >= 3:
			triplet = rank
		if not first_pair:
			first_pair = rank
		else:
			second_pair = rank
	if triplet:
		return [pairs, triplet, second_pair if triplet == first_pair else first_pair]
	return [pairs, first_pair, second_pair]


static func winners(table: Array) -> Array:
	var best := []
	var result := []
	var scores := table.map(score)
	for seat in table.size():
		var points: Array = scores[seat]
		if result.is_empty() or points > best:
			result = [seat]
			best = points
		elif points == best:
			result.append(seat)
	# 0x3394E gives the last opponent an exact three-way one-pair tie.
	if result.size() == SEATS and best[0] == 1:
		return [1]
	if scores.size() == SEATS and scores.all(func(hand): return hand[0] == 2):
		var left: Array = scores[0]
		var right: Array = scores[1]
		var own: Array = scores[PLAYER]
		# 0x33824..0x3383E skips the second pair when both opponents
		# outrank the player's first pair by the same amount.
		if left[1] == right[1] and own[1] < left[1]:
			return [0, 1]
		# 0x338DD..0x338F4 compares against the second opponent but
		# writes result 1 (the first opponent) on a lost tiebreak.
		if left[1] < own[1] and own[1] == right[1] and own[2] < right[2]:
			return [0]
	return result


@warning_ignore("integer_division")
func settle() -> void:
	if phase != Phase.ROLL:
		return
	for seat in first:
		_opponent(seat)
	var result := winners(hands)
	if PLAYER not in result:
		speech = 998
		if result.size() == 1:
			first = result[0]
		elif first == PLAYER:
			first = 0
	else:
		# MAIN 0x340BC..0x341BF returns all, half or a third of the pot.
		story.gold += stake * SEATS / result.size()
		if result.size() == 1:
			speech = 997
			first = PLAYER
		elif result.size() == SEATS:
			speech = 999
		else:
			speech = 1000
			if first not in result:
				first = PLAYER if first == 1 else 1
	speaker = _draw(PLAYER) # 0x34290 chooses the speaker before the next hand.
	phase = Phase.RESULT
