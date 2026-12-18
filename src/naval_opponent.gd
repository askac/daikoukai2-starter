extends RefCounted

const Combat := preload("res://src/naval_combat.gd")
const Deployment := preload("res://src/naval_deployment.gd")
var turn
var ship: Dictionary
var enemies: Array[Dictionary] = []
var cells := {}
var best_route: Array[Dictionary] = []
var fewest_turns := 0
var destination: Vector2i


func _cell(at: Vector2i) -> Dictionary:
	if not cells.has(at):
		cells[at] = {"stop": false, "facing": -1, "score": 0}
	return cells[at]


func _score_attacks(at: Vector2i, facing: int) -> void:
	# MAIN 0x11F74 scores the opposing ship's combat values. Equal byte
	# scores replace the stored facing and clear the movement marker.
	var cell := _cell(at)
	for target in enemies:
		var distance := Combat.distance(at, target.cell)
		var score := -1
		if distance == 1:
			score = int(target.boarding_power) * (1 if ship.prefer_guns else 2)
		elif Combat.can_fire(ship, at, target.cell, facing):
			var gun := int(target.gun_type)
			score = 0
			if distance <= Combat.RANGES[gun]:
				score = (12 - distance) * int(Combat.GUN_POWER[gun]) * (2 if ship.prefer_guns else 1)
		if score >= 0 and (score & 255) >= cell.score:
			cell.score = score & 255
			cell.facing = facing
			cell.stop = false


func _mark_steps(state: Dictionary) -> void:
	for next in turn.steps(state):
		_score_attacks(next.cell, next.facing)
		# MAIN 0x12160 marks the cell being left, including after scoring a child.
		_cell(state.cell).stop = true
		_mark_steps(next)


func _reserve_passages() -> void:
	# MAIN 0x121A3 leaves a friendly bow clear, as well as the sole gap
	# around a ship with five obstructed neighbors.
	var bounds := Rect2i(Vector2i.ZERO, Deployment.SIZE)
	for ally in turn.plan.ships:
		if int(ally.side) % 2 != int(ship.side) % 2 or not _active(ally):
			continue
		var blocked := 0
		var gap: Vector2i
		for heading in turn.HEX.size():
			var at: Vector2i = turn.neighbor(ally.cell, heading)
			if not bounds.has_point(at):
				continue
			if at != ship.cell and (turn.occupied(at) or turn.plan.terrain[at.y * Deployment.SIZE.x + at.x] & 0x80):
				blocked += 1
			else:
				gap = at
			if heading == ally.facing:
				_clear_stop(at)
		if blocked == 5:
			_clear_stop(gap)


func _clear_stop(at: Vector2i) -> void:
	if cells.has(at) and cells[at].stop:
		cells[at].stop = false
		cells[at].facing = -1


static func _active(unit: Dictionary) -> bool:
	return unit.crew > 0 and unit.hull > 0 and not unit.get("withdrawn", false)


@warning_ignore_start("integer_division")
func _ordered_stops() -> Array:
	var ordered := cells.keys().filter(func(at): return cells[at].stop)
	ordered.sort_custom(func(a: Vector2i, b: Vector2i): return a.y < b.y or (a.y == b.y and a.x < b.x))
	return ordered


func _choose_destination(target: Vector2i, gather_defensively := false) -> Vector2i:
	# MAIN 0xE25D scans rows then columns. Distances inside gun range
	# tie. Score comparisons scale the incumbent and round to tens.
	var best := Vector2i.ZERO
	var best_distance := 255
	var best_score := 0
	var best_travel := 0
	for at: Vector2i in _ordered_stops():
		var cell: Dictionary = cells[at]
		var distance := Combat.distance(at, target)
		if not gather_defensively:
			distance = maxi(distance, Combat.RANGES[int(ship.gun_type)])
		var travel := Combat.distance(ship.cell, at)
		var factor := mini(distance, 10) if gather_defensively else 12 - mini(distance, 10)
		var scaled := (factor * best_score / 10) & 255
		var threshold := ((scaled + 9) / 10 * 10) & 255
		if distance < best_distance or (distance == best_distance and (
				cell.score > threshold or (cell.score == threshold and travel > best_travel))):
			best = at
			best_distance = distance
			best_score = cell.score
			best_travel = travel
	return best


# MAIN 0xE50A scans row-major, preferring the lowest score then greatest travel.
func _defensive_destination() -> Vector2i:
	var best: Vector2i = ship.cell
	var lowest := 255
	var travel := 0
	for at: Vector2i in _ordered_stops():
		var distance := Combat.distance(ship.cell, at)
		var score := int(cells[at].score)
		if score < lowest or (score == lowest and distance > travel):
			lowest = score
			travel = distance
			best = at
	return best


func _escape_destination() -> Vector2i:
	# MAIN 0xE17F prefers the most distant reachable water edge.
	var last := Deployment.SIZE - Vector2i.ONE
	var mid := Deployment.SIZE / 2
	var landmarks := [Vector2i.ZERO, Vector2i(last.x, 0), Vector2i(0, last.y), last,
			Vector2i(mid.x - 1, 0), Vector2i(mid.x, 0), Vector2i(0, mid.y - 1), Vector2i(0, mid.y),
			Vector2i(last.x, mid.y - 1), Vector2i(last.x, mid.y), Vector2i(mid.x - 1, last.y), Vector2i(mid.x, last.y)]
	var nearest := 255
	var farthest := 0
	var course := Vector2i.ZERO
	var edge := Vector2i.ZERO
	for at: Vector2i in _ordered_stops():
		if at.x in [0, last.x] or at.y in [0, last.y]:
			var travel := Combat.distance(ship.cell, at)
			if travel > farthest:
				edge = at
				farthest = travel
			continue
		for mark: Vector2i in landmarks:
			# 0xDF03 uses x * pitch + y for these twelve fixed probes.
			# The four east probes beyond terrain land in unused player
			# ship slots in the supported single-ship opening.
			var probe := mark.x * Deployment.SIZE.x + mark.y
			if probe < turn.plan.terrain.size() and turn.plan.terrain[probe] & 0x80:
				continue
			var distance := Combat.distance(at, mark)
			if distance < nearest:
				nearest = distance
				course = at
	return edge if farthest else course


func _find_route(route: Array[Dictionary], turns: int) -> void:
	var state := route[-1]
	if state.cell == destination:
		var facing: int = cells.get(destination, {}).get("facing", -1)
		# MAIN 0x123E9 keeps the last matching attack facing, or the
		# first route with the fewest heading changes for an ordinary stop.
		if (facing == state.facing) or (facing < 0 and turns < fewest_turns):
			fewest_turns = turns
			best_route = route.duplicate()
		return
	for next in turn.steps(state):
		route.append(next)
		_find_route(route, turns + int(next.facing != state.facing))
		route.pop_back()


func _pivot(target: Vector2i) -> void:
	var facing: int = cells.get(ship.cell, {}).get("facing", -1)
	if facing < 0:
		var closest := 255
		for delta in [-1, 0, 1]:
			var heading := posmod(int(ship.facing) + delta, turn.HEX.size())
			var distance := Combat.distance(turn.neighbor(ship.cell, heading), target)
			if distance < closest:
				facing = heading
				closest = distance
	# MAIN 0xE67F only resets helm on a turn made while translating.
	ship.facing = facing
	ship.helm = turn.next_helm(ship.helm)


func play(battle) -> Dictionary:
	turn = battle
	ship = turn.actor
	var lead: Dictionary
	for other in turn.plan.ships:
		if other.side == ship.side and other.flagship:
			lead = other
		elif int(other.side) % 2 != int(ship.side) % 2 and _active(other):
			enemies.append(other)
	var report := {"fleet": ship.fleet, "slot": ship.ship, "from": ship.cell, "to": ship.cell,
			"action": "maneuver", "route": [], "facing": ship.facing}
	# MAIN 0xDE60 checks the fleet flagship, including on an escort's turn.
	if lead.get("withdrawn", false) or lead.crew <= int(lead.crew_capacity) * 4 / 10 or lead.hull <= int(lead.max_hull) * 4 / 10:
		ship.retreating = true
	if ship.retreating and turn.can_withdraw():
		ship.withdrawn = true
		report.action = "withdraw"
		return report
	var target: Vector2i = enemies[0].cell # Opposing main flagship heads the list.
	var flags := int(ship.get("signal_flags", 3))
	var assigned: Dictionary = ship.get("ordered_target", {})
	if not assigned.is_empty() and _active(assigned):
		target = assigned.cell
	if flags & 4:
		target = lead.cell
	_cell(ship.cell).stop = true
	for delta in [-1, 0, 1]:
		_score_attacks(ship.cell, posmod(int(ship.facing) + delta, turn.HEX.size()))
	_mark_steps(turn.path[0])
	_reserve_passages()
	if ship.retreating:
		destination = _escape_destination()
	elif (flags & 6) == 0:
		destination = _defensive_destination()
	else:
		destination = _choose_destination(target, (flags & 6) == 4)
	if destination == ship.cell:
		_pivot(target)
	else:
		fewest_turns = 255
		_find_route(turn.path.duplicate(), 0)
		if not best_route.is_empty():
			turn.path = best_route
			turn.commit_move()
			for state in best_route.slice(1):
				report.route.append(state.cell)
	report.to = ship.cell
	report.facing = ship.facing
	# MAIN 0xE619 gates the attack on the final tile's attack mark.
	if cells.get(ship.cell, {}).get("facing", -1) >= 0:
		_attack(report)
	return report


func _attack(report: Dictionary) -> void:
	for target in enemies:
		var distance := Combat.distance(ship.cell, target.cell)
		var action := ""
		if distance == 1:
			action = "board"
		elif Combat.can_fire(ship, ship.cell, target.cell, ship.facing):
			action = "fire"
		else:
			continue
		report.target = target.fleet
		report.target_slot = target.ship
		var crew := int(target.crew)
		var hull := int(target.hull)
		if action == "board":
			# MAIN 0x12A61 branches to a sea duel only against the player's flagship.
			if ship.flagship and target.fleet == "player" and target.flagship:
				if ship.strength + turn.combat.random.below(15) >= target.base_strength and ship.challenge_stat >= turn.combat.random.below(crew):
					report.action = "duel"
					return
		turn.attack(target)
		report.action = action
		report.crew_loss = crew - int(target.crew)
		report.hull_loss = hull - int(target.hull)
		return
@warning_ignore_restore("integer_division")
