extends RefCounted

const GameRandom := preload("res://src/game_random.gd")
const Records := preload("res://src/scenario_records.gd")
# MAIN 0x1686E initializes both previous moves to the middle stance.
const LIMIT := 20
const MAX_BALANCE := 200
const EVEN := MAX_BALANCE >> 1
const GENERAL_STATS := ["leadership", "seamanship", "knowledge", "intuition"]
const CAPTAIN_STATS := ["sword_level", "sword_experience", "strength", "courage"] + GENERAL_STATS
const ATTACK_WEIGHTS := [Vector2i(3, 6), Vector2i(6, 7), Vector2i(2, 7), Vector2i(2, 3)]
var previous := [1, 1]
var turn := 0
var balance: int
var first_side: int
var attacking_side: int:
	get: return (first_side + turn) % 2
var fighters: Array
var random: GameRandom


func _init(player: Dictionary, opponent: Dictionary, generator: GameRandom, opponent_first := false, opening_balance := EVEN) -> void:
	fighters = [player, opponent]
	random = generator
	first_side = int(opponent_first)
	balance = opening_balance


func finished() -> bool:
	return turn >= LIMIT or balance == 0 or balance == MAX_BALANCE


# MAIN 0x1695A awards only naval duels. 0x1FEDC spends experience on all
# eligible levels, then rolls the four general attributes once per settlement.
static func award_naval_experience(player: Dictionary, enemy_level: int, enemy_strength: int,
		won: bool, generator: GameRandom) -> int:
	var award := enemy_level * (10 if won else 3)
	var promotions := add_experience(player, award, generator)
	if promotions or enemy_strength >= int(player.strength):
		for stat in ["strength", "courage"]:
			player[stat] = mini(100, int(player[stat]) + generator.below(3))
	return award


# MAIN 0x1FEC4 is also called by the fortune teller at 0x317D0 and 0x317F4.
static func experience_threshold(level: int) -> int:
	var basis := mini(level, 18)
	return 30 * basis * basis


# MAIN 0x1FEDC uses the same word addition and signed comparison for both skills.
static func add_experience(player: Dictionary, award: int, generator: GameRandom, sailing := false) -> int:
	var level_key := "sailing_level" if sailing else "sword_level"
	var experience_key := "sailing_experience" if sailing else "sword_experience"
	var level := int(player[level_key])
	var experience := (int(player[experience_key]) + award) & 0xffff
	while true:
		var threshold := experience_threshold(level)
		if Records.signed_word(experience) < threshold:
			break
		if level >= 100:
			experience = 0
			break
		experience -= threshold
		level += 1
	var promotions := level - int(player[level_key])
	player[level_key] = level
	player[experience_key] = experience
	if promotions:
		for stat in GENERAL_STATS:
			player[stat] = mini(100, int(player[stat]) + generator.below(3))
		# The arrival notice at 0x1FFB1..0x1FFFB rolls the first three again.
		if sailing:
			for stat in GENERAL_STATS.slice(0, 3):
				player[stat] = mini(100, int(player[stat]) + generator.below(3))
	return promotions


func cpu_move(side: int) -> int:
	var fighter: Dictionary = fighters[side]
	var weights: Vector2i
	if side == attacking_side:
		weights = ATTACK_WEIGHTS[int(fighter.weapon_kind)]
	elif fighter.armor >= 60:
		weights = Vector2i(6, 7)
	elif fighter.armor >= 20:
		weights = Vector2i(2, 7)
	else:
		weights = Vector2i(2, 3)
	var roll: int = random.below(10)
	return 0 if roll < weights.x else (2 if roll > weights.y else 1)


# MAIN 0x153E2 and 0x16241. Keep the source's word truncation before division
# and its unsigned minimum after the signed defense calculation.
@warning_ignore_start("integer_division")
func play(attack: int, defense: int) -> bool:
	if finished() or attack < 0 or attack > 2 or defense < 0 or defense > 2:
		return false
	var side := attacking_side
	var attacker: Dictionary = fighters[side]
	var defender: Dictionary = fighters[1 - side]
	var power := int(attacker.weapon)
	var strength := int(attacker.sword_level) * int(attacker.strength) / 50 + (int(attacker.strength) >> 1)
	var weight := attack * 25 + (50 if power > 0 else 0)
	if int(attacker.weapon_kind) == attack + 1:
		weight += power
	var swing := (((power + strength) * (4 - int(previous[side]))) & 0xffff) >> 2
	swing = ((swing * weight) & 0xffff) / 100
	var reduction := int(defender.armor) + mini(int(defender.sword_level), 20) + (2 - defense) * 5
	var product := ((100 - reduction) * swing) & 0xffff
	if product >= 0x8000:
		product -= 0x10000
	var damage: int = mini((product / 100) & 0xffff, 50) + random.below(int(attacker.sword_level) >> 1)
	var block := ((defense * 2 + 5) * (4 - int(previous[1 - side])) * 2 - (int(defender.armor) >> 1)) & 0xffff
	if block >= random.below(100):
		damage = 0
	balance = clampi(balance + (damage if side == 0 else -damage), 0, MAX_BALANCE)
	previous[side] = attack
	previous[1 - side] = defense
	turn += 1
	return true
@warning_ignore_restore("integer_division")
