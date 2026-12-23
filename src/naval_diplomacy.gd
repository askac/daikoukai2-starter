extends RefCounted

const Traffic := preload("res://src/fleet_traffic.gd")
const RandomSource := preload("res://src/game_random.gd")
const Records := preload("res://src/scenario_records.gd")
const STATELESS := 6
const FIRST_PERMIT := 29 # MAIN 0x13FA8, item ID minus issuing nation.
const FAME_CAP := 50000
const STANDING_CAP := 200
# MAIN 0x148AF and 0x14B30 index these effects by privateering status (0..6).
const FAME_FACTOR := [1, 1, 2, 3, 4, 1, 1]
const TARGET_PENALTY := [30, 30, 10, 6, 3, 90, 60]
const HOME_CHANGE := [1, 1, 2, 3, 4, -1, -1]


static func player_nation(world: Dictionary, story: Dictionary, captain := -1) -> int:
	if story.has("diplomacy"):
		return int(story.diplomacy.nation)
	if captain < 0:
		captain = int(story.flagship.captain_id)
	var person: Dictionary = story.get("people", {}).get(str(captain), {})
	return int(person.get("flags", world.captain_nations[captain])) & 15


static func target_nation(world: Dictionary, story: Dictionary, home: int, captain := -1) -> int:
	var target := int(story.get("record_overrides", {}).get(Records.COUNTRY_TARGET % home, world.nations[home].target))
	return player_nation(world, story, captain) if target == world.nations.size() else target


static func initial(world: Dictionary, story: Dictionary, captain := -1) -> Dictionary:
	if captain < 0:
		captain = int(story.flagship.captain_id)
	var relations := []
	for country in world.nations:
		relations.append(country.relations.duplicate())
	return {"nation": player_nation(world, story, captain), "relations": relations,
			"standing": world.initial_standings[captain].duplicate()}


static func valid(state: Variant, count: int) -> bool:
	if not state is Dictionary or not Traffic._within(state.get("nation"), count):
		return false
	var matrix = state.get("relations")
	var standing = state.get("standing")
	if not matrix is Array or matrix.size() != count or not standing is Array or standing.size() != count:
		return false
	for i in count:
		if not Traffic._within(standing[i], STANDING_CAP + 1) or not matrix[i] is Array or matrix[i].size() != count:
			return false
		for j in count:
			# MAIN 0x1ED6D skips the pirate row on fleet contact.
			if not Traffic._within(matrix[i][j], 101) or (j < i and i != STATELESS and matrix[i][j] != matrix[j][i]):
				return false
	return true


# MAIN 0x1ED20..0x1EDC8. Use both pre-battle slots. DS:C05A can still
# name the last port dispatch (0x3844B) and +44 becomes 255 on defeat.
static func fleet_clash(world: Dictionary, story: Dictionary, home: int, target: int, random: RandomSource) -> void:
	if home == STATELESS and target == STATELESS:
		return
	if not story.has("diplomacy"):
		story.diplomacy = initial(world, story)
	var relations: Array = story.diplomacy.relations
	var amount := 2 + random.below(2)
	if home != STATELESS:
		relations[home][target] = maxi(0, int(relations[home][target]) - amount)
		if target != STATELESS:
			relations[target][home] = relations[home][target]
	else:
		relations[target][home] = maxi(0, int(relations[target][home]) - amount)


# MAIN 0x1BF7D..0x1C095. The six nations minimize weighted relations,
# while the pirate fleet maximizes the low word of the hostile score.
@warning_ignore("integer_division")
static func update_targets(world: Dictionary, story: Dictionary, captain: int, income: Array, random: RandomSource) -> void:
	if not story.has("record_overrides"):
		story.record_overrides = {}
	var state: Dictionary = story.get("diplomacy", {})
	var standing: Array = state.get("standing", world.initial_standings[captain])
	for home in income.size():
		var relations: Array = state.relations[home] if state.has("relations") else world.nations[home].relations
		var pirate: bool = home == STATELESS
		var best := 0 if pirate else 0xffff
		var target := 0 if pirate else income.size()
		for other in (STATELESS if pirate else income.size()):
			if other == home:
				continue
			var relation := int(relations[other])
			var score := ((100 - relation) * int(income[other])) & 0xffff if pirate else (relation * Records.signed_word(income[other]) / 100) & 0xffff
			if (score > best if pirate else score < best):
				best = score
				target = other
		# Poor standing can redirect the order to the player (index 7).
		var spread := 50 if pirate else 180 - int(Records.initial([0, home, 9], 8, -1))
		if 100 + random.below(spread) < absi(STANDING_CAP - int(standing[home])):
			target = income.size()
		story.record_overrides[Records.COUNTRY_INCOME % home] = income[home]
		story.record_overrides[Records.COUNTRY_TARGET % home] = target
	# MAIN 0x1C0E6 rolls policies only after all seven target choices.
	# 0x1C0C8 overwrites the preliminary player/pirate policy with 4 or 5.
	var rules: Dictionary = world.national_rules
	for home in STATELESS:
		var target := target_nation(world, story, home, captain)
		var ours := Records.signed_word(income[home])
		var theirs := Records.signed_word(income[target])
		var limit := int(rules.weaker_roll if theirs < ours else rules.other_roll)
		var policy := 4 if theirs > ours else 5
		if random.below(limit) >= int(Records.initial([0, home, 9], 8, -1)):
			policy = random.below(int(rules.passive_count))
		story.record_overrides[Records.COUNTRY_POLICY % home] = policy
	var pursues_player: bool = story.record_overrides[Records.COUNTRY_TARGET % STATELESS] == income.size()
	story.record_overrides[Records.COUNTRY_POLICY % STATELESS] = 7 if pursues_player else 8


# MAIN 0x1CD5E, after the month-end income update. The two balances
# saturate after byte addition, but the number of ships only wraps.
@warning_ignore("integer_division")
static func accrue_aid(world: Dictionary, story: Dictionary, captain: int) -> void:
	var ratings: Array = story.get("diplomacy", {}).get("standing", world.initial_standings[captain])
	var records: Dictionary = story.record_overrides
	for nation in STATELESS:
		if ratings[nation] < 70:
			records[Records.AID_FUNDS % nation] = 0
			records[Records.AID_SUPPLIES % nation] = 0
			records[Records.AID_TYPE % nation] = 255
			records[Records.AID_SHIPS % nation] = 0
		elif ratings[nation] >= 130:
			var amount := Records.signed_word(records[Records.COUNTRY_INCOME % nation]) * int(story.get("rank", 0))
			var funds := Records.AID_FUNDS % nation
			var supplies := Records.AID_SUPPLIES % nation
			var ships := Records.AID_SHIPS % nation
			records[funds] = mini(Records.AID_CAP, (int(records.get(funds, 0)) + amount / 3000) & 255)
			records[supplies] = mini(Records.AID_CAP, (int(records.get(supplies, 0)) + amount / 1000) & 255)
			records[Records.AID_TYPE % nation] = mini(Records.LAST_AID_TYPE, amount / 4000)
			records[ships] = (int(records.get(ships, 0)) + mini(10, amount / 4000)) & 255


# MAIN 0x13FF3..0x14041, later status assignments take precedence.
static func status(nations: Array, home: int, target: int, relation: int, licensed: bool, overrides := {}) -> int:
	if not licensed:
		return 0
	if int(overrides.get("0/%d/%d/8" % [home, 18 + target], nations[home].flags[target])) & 0x20:
		return 6
	if relation >= 60:
		return 5
	if int(overrides.get(Records.COUNTRY_TARGET % home, nations[home].target)) == target:
		return 4
	if int(overrides.get("0/%d/%d/8" % [target, 18 + home], nations[target].flags[home])) & 0x10:
		return 3
	return 2 if relation <= 40 else 1


# MAIN 0x14784 settles fame before 0x14A8F changes diplomatic relations.
static func award_fame(world: Dictionary, story: Dictionary, target: int, level: int,
		outcome_factor: int, licensed: bool) -> void:
	if not story.has("diplomacy"):
		story.diplomacy = initial(world, story)
	var state: Dictionary = story.diplomacy
	var home := int(state.nation)
	var relation := int(state.relations[home][target])
	var pre := status(world.nations, home, target, relation, licensed, story.get("record_overrides", {}))
	var factor := 3 if home == STATELESS else int(FAME_FACTOR[pre])
	var award := 200 + mini(level, 15) * mini(level, 30) * factor * outcome_factor
	story.battle_fame = mini(FAME_CAP, (int(story.get("battle_fame", 0)) + award) & 0xffff)


# Return the original notice ID for a lost rank or nationality.
@warning_ignore("integer_division")
static func update_relations(world: Dictionary, story: Dictionary, target: int, licensed: bool, random: RandomSource) -> int:
	var state: Dictionary = story.diplomacy
	var home := int(state.nation)
	var relation := maxi(0, int(state.relations[home][target]) - (3 + random.below(5)))
	state.relations[home][target] = relation
	state.relations[target][home] = relation
	var post := status(world.nations, home, target, relation, licensed, story.get("record_overrides", {}))
	var standing: Array = state.standing
	if target != STATELESS:
		var penalty := (10 + random.below(5)) * int(TARGET_PENALTY[post]) / 30
		standing[target] = maxi(0, int(standing[target]) - penalty)
	if home == STATELESS:
		return -1
	if home != target:
		var change := (5 + random.below(5)) * int(HOME_CHANGE[post])
		standing[home] = clampi(int(standing[home]) + change, 0, STANDING_CAP)
		return -1
	standing[home] = maxi(0, int(standing[home]) - (10 + random.below(5)))
	if standing[home] <= 40:
		state.nation = STATELESS
		story.rank = 0
		story.erase("common_block")
		story.erase("common_subblock")
		return 568
	if standing[home] <= 70 and story.get("rank", 0) != 0:
		story.rank = 0
		story.erase("common_block")
		story.erase("common_subblock")
		return 569
	return -1
