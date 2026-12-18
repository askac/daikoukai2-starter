extends RefCounted

const Event := preload("res://src/scenario_event.gd")
const Logbook := preload("res://src/voyage_log.gd")
const Management := preload("res://src/fleet_management.gd")
const Deployment := preload("res://src/naval_deployment.gd")
const Opponent := preload("res://src/naval_opponent.gd")
const Combat := preload("res://src/naval_combat.gd")
const Duel := preload("res://src/duel.gd")
const Prize := preload("res://src/naval_prize.gd")
# Original result byte DS:9CBD for player-initiated sea battles.
const RESULTS := {"nightfall": 1, "enemy_withdrew": 2, "player_withdrew": 3,
		"enemy_flagship_lost": 4, "player_flagship_lost": 5, "duel_won": 6, "duel_lost": 7, "scenario_interrupted": 8,
		"surrendered": 9, "merchant_released": 2}
# MENU.DAT record 50, dispatched at MAIN 0xFBA8.
enum Command {MOVE, ATTACK, INFO, SIGNAL, ORDERS, STOP, ITEMS, WITHDRAW}
const WINDOW := Vector2i(13, 12)
const TURN_THRESHOLD := 50
const MAX_HELM := 100
# MAIN DS:9CC8, deltas for an even column, clockwise from north.
const HEX := [Vector2i.UP, Vector2i(1, -1), Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i(-1, -1)]

var plan: Dictionary
var combat: Combat
var order: Array[Dictionary] = []
var index := 0
var period: int
var round_number := 1
var outcome := ""
var settled := false
var finalized := false
var enemy_hull_sum := 0
var victory_experience := 0
var prize_gold := 0
var prize := Prize.new()
var items: Array
var equipped: Dictionary
var equipment_changed := false
var people: Dictionary
var enemy_admiral_level := 0
var licensed := false
var diplomacy_notice := -1
var last_duelist := -1
var duel_balance := Duel.EVEN
var deserters := {}
var changed_officers := {}
var player_stats: Dictionary
var officers: Array[Dictionary] = []
var flagship: Dictionary
var actor: Dictionary:
	get: return order[index]
var path: Array[Dictionary] = []
var inventory: Array[String] = []
var allowance := 0


@warning_ignore_start("integer_division")
func begin(formation: Dictionary, world: Dictionary, story: Dictionary, catalog: Dictionary) -> bool:
	var type_id := int(story.flagship.type_id)
	if type_id < 0 or type_id >= world.ship_types.size() or catalog.get("schema") != "native-combat-v1":
		return false
	var spec := Deployment.Traffic.design(world, story.flagship)
	if not spec.has("design_hull") or not spec.has("commissioned_hull") or not catalog.has("items") or not catalog.has("people"):
		return false
	period = posmod(int(story.time), preload("res://src/game_session.gd").PERIODS_PER_DAY)
	plan = formation.duplicate(true)
	combat = Combat.new(plan.battle_seed)
	if not world.get("nations") is Array or not world.get("initial_standings") is Array:
		push_error("Missing country relations. Rebuild the world materials.")
		return false
	if not world.fleets[plan.sides[1]].has_all(["prize_gold", "prize_item", "cargo_type", "cargo_quantity"]):
		push_error("Missing fleet prize data. Rebuild the world materials.")
		return false
	items = catalog.items
	people = catalog.people
	var nation := Deployment.Diplomacy.player_nation(world, story)
	for item_id in Prize.Equipment.carried(story):
		if item_id < 0 or item_id >= items.size() or not items[item_id].has("name"):
			return false
		inventory.append(items[item_id].name)
		if item_id == Deployment.Diplomacy.FIRST_PERMIT + nation:
			licensed = true
	equipped = Prize.Equipment.equipped(story, items)
	var fleets := []
	for side in plan.sides:
		fleets.append([])
	for ship in plan.ships:
		var captain := int(story.flagship.captain_id)
		var multiplier := 3
		if ship.fleet == "player" and not ship.flagship:
			var saved: Dictionary = story.escorts[str(int(ship.ship))]
			var design := Deployment.Traffic.design(world, saved)
			captain = int(saved.captain)
			if design.is_empty() or not people.has(str(captain)) or not people[str(captain)].has("sailing_level"):
				return false
			ship.merge(design)
			ship.merge(saved, true)
			ship.design_hull = maxi(int(world.ship_types[int(design.type_id)].design_hull), int(saved.get("scripted_max_hull", 0)))
			ship.fighting_percent = Prize.Supplies.duties(saved)[2]
			ship.prefer_guns = design.sail_only and int(ship.ammo) > 0
			ship.retreating = false
		elif ship.fleet == "player":
			ship.merge({"drive": int(spec.drive),
					"turning": int(spec.turning), "hull": int(story.get("scripted_hull", spec.commissioned_hull)), "guns": int(story.get("flagship_guns", 0)),
					"gun_type": int(story.get("flagship_status", 0)) & 7, "max_hull": int(story.get("scripted_max_hull", spec.commissioned_hull)), "design_hull": maxi(int(spec.design_hull), int(story.get("scripted_max_hull", 0))),
					"ammo": int(story.get("ammo", 0)), "fighting_percent": Prize.Supplies.duties(story)[2]})
			ship.merge(story.flagship.get("condition", {}), true)
		else:
			var fleet: Dictionary = world.fleets[ship.fleet]
			captain = int(story.get("traffic", {}).get(ship.fleet, {}).get("admiral", fleet.admiral))
			ship.skill = int(fleet.skill)
			ship.level = int(fleet.level)
			var roster := Deployment.Traffic.surviving_ships(fleet, story.get("traffic", {}).get(ship.fleet, {}))
			for record in roster:
				if int(record.slot) == ship.ship:
					var design: Dictionary = world.ship_types[int(record.type_id)]
					if not design.has("ammo_roll") or not design.has("design_hull") or not record.has_all(["crew_capacity", "hold"]):
						return false
					ship.merge(record)
					ship.design_hull = int(design.design_hull)
					# MAIN 0x133E0..0x13435. Naval and pirate slots receive the fixed
					# sail-only allotment in addition to the ship type's ammunition roll.
					var merchant := int(ship.fleet) % 10 in range(1, 5)
					var roll := int(design.ammo_roll)
					ship.ammo = combat.random.below(roll) + (roll if not merchant and record.sail_only else 0)
					ship.prefer_guns = not ship.flagship and record.sail_only and ship.ammo > 0
					ship.retreating = not ship.flagship and merchant and int(ship.fleet) / 10 != 6
					ship.fighting_percent = 25 if record.sail_only else 50
					multiplier = 3 if record.slot == fleet.ships[0].slot else 2
					if int(ship.side) % 2 == 1:
						enemy_hull_sum += int(ship.max_hull)
					break
		if not catalog.people.has(str(captain)):
			return false
		var person: Dictionary = catalog.people[str(captain)].duplicate()
		person.merge(story.get("people", {}).get(str(captain), {}), true)
		ship.captain = captain
		ship.signal_flags = 3
		if not person.has_all(["leadership", "gunnery", "challenge_stat", "service_flags", "loyalty"]):
			return false
		ship.base_strength = int(person.strength)
		ship.strength = ship.base_strength
		ship.leadership = int(person.leadership)
		ship.challenge_stat = int(person.challenge_stat)
		ship.gunnery = (int(person.skill_flags) & 4) != 0 if person.has("skill_flags") else person.gunnery
		ship.combat_level = int(person.sword_level)
		ship.captain_level = ship.combat_level
		if ship.side == 1 and ship.flagship:
			enemy_admiral_level = ship.captain_level
		if ship.fleet == "player":
			ship.level = int(person.sailing_level)
		if ship.fleet == "player" and not ship.flagship:
			ship.skill = int(person.seamanship)
			ship.captain_stats = person
		if ship.fleet == "player" and ship.flagship:
			flagship = ship
			ship.crew_capacity = int(spec.get("crew_capacity", story.crew))
			if not person.has_all(["seamanship", "knowledge", "intuition", "courage", "sword_experience"]):
				return false
			player_stats = person.duplicate()
			player_stats.merge(story.get("captain_stats", {}), true)
			player_stats.merge(story.get("people", {}).get(str(captain), {}), true)
			# MAIN 0x115B3, 0x11619 and 0x1166E consult both assigned officers.
			for post in [Management.Role.DEPUTY, Management.Role.NAVIGATOR]:
				var mate := Management.holder(story, post)
				if mate < 0:
					continue
				var mate_id := str(mate)
				if not catalog.people.has(mate_id):
					return false
				var officer: Dictionary = catalog.people[mate_id].duplicate()
				officer.merge(story.get("people", {}).get(mate_id, {}), true)
				officers.append(officer)
				if int(officer.get("skill_flags", 0)) & 4:
					ship.gunnery = true
			_refresh_player_stats(ship)
		ship.boarding_power = (ship.base_strength / 2 + ship.base_strength * ship.captain_level / 100) * multiplier / 3
		ship.helm = 0
		if ship.crew > 0 and ship.hull > 0:
			fleets[ship.side].append(ship)
	# MAIN 0x13F26 traverses a ship from each side per pass.
	var depth := 0
	for fleet in fleets:
		depth = maxi(depth, fleet.size())
	for slot in depth:
		for side in ([1, 0, 3, 2] if plan.get("incoming", false) else [0, 1, 2, 3]):
			var fleet: Array = fleets[side]
			if slot < fleet.size():
				order.append(fleet[slot])
	if order.is_empty() or flagship.is_empty():
		return false
	start_path()
	return true


# MAIN 0x1C5FD rounds each fleet's surviving hull total up to fifths.
func strengths() -> Vector2i:
	var totals := {}
	for unit in plan.ships:
		totals[unit.fleet] = int(totals.get(unit.fleet, 0)) + int(unit.hull)
	var sides := Vector2i.ZERO
	for i in plan.sides.size():
		sides[i % 2] += ((int(totals.get(plan.sides[i], 0)) + 4) / 5) & 255
	return sides


# MAIN 0x13993 checks the two fleets before tactics. 0x149EE repeats the
# loyalty test after retreat or surrender, independent of relative strength.
func check_desertion(after_retreat := false) -> void:
	var power := strengths()
	if not after_retreat and power.y < power.x + 20:
		return
	var current := actor
	for unit in plan.ships.duplicate():
		if unit.fleet != "player" or unit.flagship or unit.hull <= 0 or unit.captain_stats.loyalty >= 40:
			continue
		deserters[int(unit.captain)] = {"slot": str(int(unit.ship)), "port": 3 + combat.random.below(54)}
		order.erase(unit)
		plan.ships.erase(unit)
	index = order.find(current) if order.has(current) else order.find(flagship)


func pirate_opponent() -> bool:
	return int(plan.sides[1]) >= 60 or (int(people[str(int(plan.admiral))].flags) & 15) == Deployment.Diplomacy.STATELESS


func merchant_offer() -> bool:
	var power := strengths()
	return not pirate_opponent() and int(plan.sides[1]) % 10 in range(1,5) and power.x > power.y * 3 / 2


# MAIN 0x13C92..0x13DBB. The original writes the retained amounts back.
func surrender(story: Dictionary) -> int:
	var pirate := pirate_opponent()
	var cash := int(story.gold)
	var message := 825
	if pirate:
		var signed_cash := cash - 0x100000000 if cash >= 0x80000000 else cash
		if signed_cash < 1000:
			story.gold = (cash + 1000) & 0xffffffff
			message = 827
		elif signed_cash < 10000:
			message = 828
		else:
			story.gold = 5000
			message = 829
	else:
		var doubled := (cash * 2) & 0xffffffff
		if doubled >= 0x80000000:
			doubled -= 0x100000000
		story.gold = (doubled / 3) & 0xffffffff
	for vessel in [story] + story.get("escorts", {}).values():
		var manifest: Dictionary = vessel.get("cargo", {})
		for id in manifest.keys():
			var remaining := 0 if pirate else (int(manifest[id]) * 2) / 3
			if remaining > 0:
				manifest[id] = remaining
			else:
				manifest.erase(id)
	outcome = "surrendered"
	return message


func start_path() -> void:
	# MAIN 0x11911, retaining the truncation before the level bonus.
	var base := (20 + int(actor.drive) * int(plan.strength) * 8 / 150) * int(actor.skill) / 100
	allowance = clampi(base + base * int(actor.level) / 15, 10, 25)
	path.assign([{"cell": actor.cell, "facing": actor.facing, "helm": actor.helm, "points": allowance}])


static func neighbor(origin: Vector2i, facing: int) -> Vector2i:
	var delta: Vector2i = HEX[facing]
	if delta.x != 0:
		delta.y += origin.x & 1
	return origin + delta


func pivots() -> Array[int]:
	var choices: Array[int] = []
	for change in [-1, 1]:
		var facing := posmod(int(actor.facing) + change, HEX.size())
		if Rect2i(Vector2i.ZERO, Deployment.SIZE).has_point(neighbor(actor.cell, facing)):
			choices.append(change)
	return choices


# MAIN 0x11C97 tests the prospective helm before each paid step.
func steps(state: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var helm := next_helm(int(state.helm))
	for turn in [-1, 0, 1]:
		if turn != 0 and helm < TURN_THRESHOLD:
			continue
		var facing := posmod(int(state.facing) + turn, HEX.size())
		var cell := neighbor(state.cell, facing)
		if not Rect2i(Vector2i.ZERO, Deployment.SIZE).has_point(cell) or plan.terrain[cell.y * Deployment.SIZE.x + cell.x] & 0x80:
			continue
		if occupied(cell):
			continue
		var diff := absi(facing - int(plan.wind))
		var factor := 1 + mini(diff, HEX.size() - diff)
		var cost := 5 + int(actor.drive) * factor / 100
		if turn != 0:
			cost = 10 - 5 * int(actor.turning) / 100 if factor >= 3 else 5
		if cost <= state.points:
			result.append({"cell": cell, "facing": facing, "points": state.points - cost, "helm": helm if turn == 0 else 0})
	return result


# MAIN 0x127C0 leaves a crewless hull obstructing its hex.
func occupied(cell: Vector2i) -> bool:
	return plan.ships.any(func(ship): return ship.cell == cell and ship.hull > 0 and not ship.get("withdrawn", false))


func next_helm(current: int) -> int:
	var gain := int(actor.turning) * int(actor.skill) / 200
	return mini(MAX_HELM, current + gain + gain * int(actor.level) / 15)


func reachable(state: Dictionary) -> Dictionary:
	var cells := {}
	for step in steps(state):
		cells[step.cell] = true
		cells.merge(reachable(step))
	return cells


func step_to(cell: Vector2i) -> bool:
	for next in steps(path.back()):
		if next.cell == cell:
			path.append(next)
			return true
	return false


func commit_move() -> bool:
	if path.size() < 2:
		return false
	var end: Dictionary = path.back()
	actor.cell = end.cell
	actor.facing = end.facing
	actor.helm = end.helm
	return true


func targets() -> Array[Dictionary]:
	var enemies: Array[Dictionary] = []
	for ship in plan.ships:
		if (int(ship.side) & 1) == (int(actor.side) & 1) or ship.crew <= 0 or ship.hull <= 0 or ship.get("withdrawn", false):
			continue
		if Combat.distance(actor.cell, ship.cell) == 1 or (actor.get("guns", 0) > 0 and Combat.can_fire(actor, actor.cell, ship.cell, actor.facing)):
			enemies.append(ship)
	return enemies


func can_withdraw() -> bool:
	var at: Vector2i = actor.cell
	var edge := at.x in [0, Deployment.SIZE.x - 1] or at.y in [0, Deployment.SIZE.y - 1]
	return edge and not (plan.terrain[at.y * Deployment.SIZE.x + at.x] & 0x80)


func battle_window() -> Rect2i:
	var origin: Vector2i = (actor.cell - Vector2i(6, 6)).clamp(Vector2i.ZERO, Deployment.SIZE - WINDOW)
	return Rect2i(origin, WINDOW)


func commands() -> Array:
	var view := battle_window()
	var escorts := active_escorts()
	return [true, not targets().is_empty(), true, not escorts.is_empty(),
			escorts.any(func(ship): return view.has_point(ship.cell)), true, not inventory.is_empty(),
			can_withdraw()]


func active_escorts() -> Array:
	return order.filter(func(ship): return ship.fleet == actor.fleet and not ship.flagship and ship.crew > 0 and ship.hull > 0 and not ship.get("withdrawn", false))


# MAIN 0xF697..0xF748 broadcasts the three flagship switches to its own fleet.
func signal_fleet(mask: int) -> void:
	actor.signal_flags ^= mask
	for unit in active_escorts():
		unit.signal_flags = (int(actor.signal_flags) & 13) | ((int(actor.signal_flags) & 1) << 1)
		unit.retreating = (int(unit.signal_flags) & 8) != 0


func play_opponent() -> Dictionary:
	if (actor.fleet == "player" and actor.flagship) or not outcome.is_empty():
		return {}
	start_path()
	return Opponent.new().play(self)


# MAIN 0xEF1F uses the captain's +0x23 byte for the challenge roll.
func can_reach_admiral(target: Dictionary) -> bool:
	return actor.crew + combat.random.below(actor.challenge_stat) >= target.crew


# MAIN 0x16A81 retains the balance against the same captain. Store it from
# the player's perspective even when the opponent starts the exchange.
func opening_balance(opponent: Dictionary) -> int:
	return duel_balance if last_duelist == opponent.captain else Duel.EVEN


func _refresh_player_stats(ship: Dictionary) -> void:
	ship.skill = int(player_stats.seamanship)
	ship.base_strength = int(player_stats.strength)
	ship.captain_level = int(player_stats.sword_level)
	# Boarding power (+0x16) is cached at deployment by 0x1349E.
	ship.strength = ship.base_strength
	ship.leadership = int(player_stats.leadership)
	ship.combat_level = ship.captain_level
	for officer in officers:
		ship.strength = maxi(ship.strength, int(officer.strength))
		ship.leadership = maxi(ship.leadership, int(officer.leadership))
		ship.combat_level = maxi(ship.combat_level, int(officer.sword_level))


func resolve_duel(opponent: Dictionary, balance: int) -> int:
	last_duelist = opponent.captain
	duel_balance = balance
	var award := Duel.award_naval_experience(player_stats, opponent.captain_level, opponent.base_strength,
			balance == Duel.MAX_BALANCE, combat.random)
	_refresh_player_stats(flagship)
	if balance != 0 and balance != Duel.MAX_BALANCE:
		return award
	# 0x16B02 clears the defending reinforcement's crew on either extreme
	# of a player-initiated duel. Other decisive duels set result 6 or 7.
	if actor.fleet == "player" and opponent.side == 3:
		opponent.crew = 0
	else:
		outcome = "duel_won" if balance == Duel.MAX_BALANCE else "duel_lost"
	return award


# MAIN 0x129CF and 0x12AFB award the acting player's captain after the hit.
func attack(target: Dictionary) -> bool:
	var distance := Combat.distance(actor.cell, target.cell)
	var hit := combat.board(actor, target, distance) if distance == 1 else combat.fire(actor, target, actor.cell, target.cell, actor.facing)
	if hit and actor.fleet == "player":
		_award_captain(actor, 10 * int(target.max_hull) if target.crew == 0 or target.hull == 0 else 10)
	return hit


func _award_captain(unit: Dictionary, award: int) -> void:
	var stats: Dictionary = player_stats if unit.flagship else unit.captain_stats
	var promotions := Duel.add_experience(stats, award, combat.random)
	for i in promotions:
		stats.courage = mini(100, int(stats.courage) + combat.random.below(3))
		stats.strength = mini(100, int(stats.strength) + combat.random.below(2))
	if unit.flagship:
		_refresh_player_stats(unit)
	else:
		changed_officers[str(int(unit.captain))] = stats
		unit.strength = int(stats.strength)
		unit.base_strength = unit.strength
		unit.leadership = int(stats.leadership)
		unit.captain_level = int(stats.sword_level)
		unit.combat_level = unit.captain_level
		unit.skill = int(stats.seamanship)


# 0x13F75 advances the battle clock and stops at period 63.
func finish() -> bool:
	if not outcome.is_empty():
		return false
	for ship in plan.ships:
		if ship.flagship and ship.side < 2 and (ship.crew <= 0 or ship.hull <= 0 or ship.get("withdrawn", false)):
			var fleet := "player" if ship.side == 0 else "enemy"
			outcome = fleet + ("_withdrew" if ship.get("withdrawn", false) else "_flagship_lost")
			return false
	# MAIN 0x132C4 and 0x0E6C6 retain a vacant flagship slot for a scripted fleet
	# and check it, along with the occupied slots, after each completed action.
	if plan.get("script_only", false):
		outcome = "enemy_flagship_lost"
		return false
	for offset in range(1, order.size() + 1):
		var next := (index + offset) % order.size()
		if next == 0:
			period += 1
			if period >= 63:
				outcome = "nightfall"
				return false
			round_number += 1
		var ship := order[next]
		if ship.crew > 0 and ship.hull > 0 and not ship.get("withdrawn", false):
			index = next
			return true
	return false


# 0x13F75 advances the same-day clock, 0x14D23 restores player ammunition.
# Only a terminal result may commit the private battle state to the voyage.
func settle(story: Dictionary, world: Dictionary, offer_prizes := false) -> bool:
	if settled or not RESULTS.has(outcome):
		return false
	var player := flagship
	var result := int(RESULTS[outcome])
	var opponent: Dictionary = world.fleets[plan.sides[1]]
	var victory := result in [RESULTS.enemy_withdrew, RESULTS.enemy_flagship_lost, RESULTS.duel_won]
	var retreat := result in [RESULTS.player_withdrew, RESULTS.surrendered]
	if victory:
		victory_experience = 0 if outcome == "merchant_released" else enemy_hull_sum / 5
		for unit in plan.ships: # MAIN 0x14D52 scans the player slots in order.
			if unit.fleet == "player" and unit.hull > 0:
				_award_captain(unit, victory_experience)
		Deployment.Diplomacy.award_fame(world, story, int(opponent.nation), enemy_admiral_level,
				1 if result == RESULTS.enemy_withdrew else 3, licensed)
		if result in [RESULTS.enemy_flagship_lost, RESULTS.duel_won]:
			var state: Dictionary = story.get("traffic", {}).get(plan.sides[1], {})
			prize_gold = prize.award(story, opponent, items, state)
			prize.collect(plan.ships, battle_window(), opponent, plan.sides[1], combat.random, state)
	# Subsequent scenario reads see the newly settled captain level.
	for id in changed_officers:
		for key in Duel.CAPTAIN_STATS:
			Event.write_person(story, id, key, int(changed_officers[id][key]))
	var overrides: Dictionary = story.get("people", {}).get(str(int(player.captain)), {})
	for key in Duel.CAPTAIN_STATS:
		if overrides.has(key):
			overrides[key] = int(player_stats[key])
	story.captain_stats = {}
	for key in Duel.CAPTAIN_STATS:
		story.captain_stats[key] = int(player_stats[key])
	story.flagship.condition = {}
	for key in Deployment.Traffic.CONDITION:
		story.flagship.condition[key] = int(player[key])
	story.crew = int(player.crew)
	story.ammo = int(player.ammo)
	if equipment_changed:
		story.equipment = equipped.duplicate()
		for id in Prize.Equipment.LEGACY_FLAGS:
			var key: String = Prize.Equipment.LEGACY_FLAGS[id]
			if story.has(key):
				story[key] = (int(story[key]) & ~16) | (16 if id in equipped.values() else 0)
	for unit in plan.ships:
		if unit.fleet != "player" or unit.flagship:
			continue
		var slot := str(int(unit.ship))
		var escort: Dictionary = story.escorts[slot]
		if unit.hull <= 0:
			story.escorts.erase(slot)
			Event.write_person(story, str(int(unit.captain)), "role", 0)
			if unit.captain == 75:
				story.matthew_role = 0
		else:
			for key in Deployment.Traffic.CONDITION + ["crew", "ammo"]:
				escort[key] = int(unit[key])
	if retreat:
		check_desertion(true)
	for captain in deserters:
		var lost: Dictionary = deserters[captain]
		story.escorts.erase(lost.slot)
		Event.write_person(story, str(captain), "role", 0)
		Event.write_person(story, str(captain), "fleet", 255)
		Event.write_person(story, str(captain), "port", lost.port)
		if story.has("navigators"):
			var slot: int = story.navigators.find(captain)
			if slot >= 0:
				story.navigators[slot] = 255
		if story.get("navigator", -1) == captain:
			story.navigator = -1
		if captain == 75:
			story.matthew_role = 0
	story.time += period - posmod(int(story.time), preload("res://src/game_session.gd").PERIODS_PER_DAY)
	# MAIN 0x14792 skips interrupted encounters. Only the three recorded
	# result classes index MENU.DAT group 53.
	if victory or retreat or result == RESULTS.nightfall:
		var category := 0 if victory else (2 if retreat else 1)
		Logbook.record(story, Logbook.Kind.BATTLE, {"fleet": int(plan.sides[1]), "outcome": category})
	story.last_battle = {"result": result, "admiral": int(plan.get("admiral", story.get("traffic", {}).get(plan.sides[1], {}).get("admiral", opponent.admiral)))}
	if story.last_battle.admiral != opponent.admiral:
		story.last_battle.fleet = plan.sides[1]
	settled = true
	if not offer_prizes or prize.stock.is_empty():
		finish_settlement(story, world)
	return true


func finish_settlement(story: Dictionary, world: Dictionary) -> void:
	if not settled or finalized:
		return
	var result := int(story.last_battle.result)
	if result % 2 == 0: # MAIN 0x14A97 includes the A1 interruption (8).
		if not story.has("diplomacy"):
			story.diplomacy = Deployment.Diplomacy.initial(world, story)
		var opponent: Dictionary = world.fleets[plan.sides[1]]
		diplomacy_notice = Deployment.Diplomacy.update_relations(world, story, int(opponent.nation), licensed, combat.random)
	if not story.has("traffic"):
		story.traffic = {}
	for id in plan.sides:
		if id in ["", "player"]:
			continue
		var fleet: Dictionary = world.fleets[id]
		var state: Dictionary = story.traffic.get(id, Deployment.Traffic.initial(fleet))
		if result == RESULTS.scenario_interrupted and not int(state.get("flags", fleet.flags)) & Deployment.Traffic.ACTIVE_FLAG:
			state.ships = {}
			story.traffic[id] = state
			continue
		var ships := {}
		var flagship_lost: bool = id == plan.sides[1] and plan.get("script_only", false) and result == RESULTS.enemy_flagship_lost
		var hull_total := 0
		for unit in plan.ships:
			if unit.fleet != id:
				continue
			if unit.crew <= 0 or unit.hull <= 0:
				flagship_lost = flagship_lost or unit.flagship
				continue
			hull_total += int(unit.hull)
			var saved := {"crew": int(unit.crew)}
			for key in Deployment.Traffic.CONDITION:
				saved[key] = int(unit[key])
			ships[str(int(unit.ship))] = saved
		# 0x14DE4..0x14E27 removes fleets whose flagship was lost;
		# a decisive player duel disbands the participating NPC fleets.
		state.fleet_status = ((hull_total + 4) / 5) & 255
		if result == RESULTS.duel_won or flagship_lost:
			ships.clear()
			var admiral := str(int(state.get("admiral", fleet.admiral)))
			state.admiral = Deployment.Traffic.NO_ADMIRAL
			state.fleet_status = 0
			state.flags = int(state.get("flags", fleet.get("flags", 1))) & ~1
			# MAIN 0x14069..0x1408E releases the admiral before A2 reads their fleet.
			Event.write_person(story, admiral, "fleet", 255)
			Event.write_person(story, admiral, "role", 0)
			Event.write_person(story, admiral, "port", combat.random.below(42))
			var person: Dictionary = people[admiral]
			if int(person.service_flags) & 0xc0:
				Event.write_person(story, admiral, "flags", int(story.people[admiral].get("flags", person.flags)) & ~0x20)
		if result == RESULTS.surrendered and id == plan.sides[1] and not (int(state.get("flags", fleet.flags)) & 0x40) and int(state.get("order", fleet.order)) != 7:
			var home_port := int(state.get("home_port", fleet.home_port))
			var home: Array = world.ports[home_port].position
			state.order = 0
			state.target = home_port
			state.destination_x = int(home[0])
			state.destination_y = int(home[1])
			state.course = preload("res://src/fleet_course.gd").plot(world, Vector2i(state.x, state.y), Vector2i(home[0], home[1]))
			state.leg = 0
			state.new_leg = true
			state.error = 0
		state.ships = ships
		story.traffic[id] = state
	story.voyage.weather_seed = combat.random.state
	finalized = true
@warning_ignore_restore("integer_division")
