extends RefCounted

const Traffic := preload("res://src/fleet_traffic.gd")
const Contracts := preload("res://src/navigator_contract.gd")
const Event := preload("res://src/scenario_event.gd")
const Diplomacy := preload("res://src/naval_diplomacy.gd")
const Cartography := preload("res://src/cartography.gd")
const RandomSource := preload("res://src/game_random.gd")
# MAIN 0x1E925, 0x1EB3F and 0x1EC8C. Times are 20-minute periods.
const WATCH := 12
const DAY_START := 18
const DAY_END := 54
const FUNDS_LIMIT := 60000


static func daylight(period: int) -> bool:
	return period >= DAY_START and period < DAY_END


static func _strength(fleet: Dictionary, state: Dictionary) -> int:
	return int(state.get("fleet_status", fleet.fleet_status))


# MAIN 0x1EA49. Story changes can replace the admiral in an opening slot.
static func assigned(story: Dictionary, captain: int) -> int:
	var id := str(captain)
	var changed: Dictionary = story.get("people", {}).get(id, {})
	var person := Event.person_defaults(id)
	if not int(changed.get("flags", person.get("flags", 0))) & 0x20:
		return -1
	var slot := int(changed.get("fleet", person.get("fleet", Traffic.NO_ADMIRAL)))
	return -1 if slot == Traffic.NO_ADMIRAL else slot


# MAIN 0x1E7FF..0x1E923. Targets waiting in port cause an immediate recall.
@warning_ignore_start("integer_division")
static func reconsider(ocean, story: Dictionary, slot: int, state: Dictionary, period: int) -> void:
	var fleet: Dictionary = ocean.world.fleets[str(slot)]
	var member := slot % Traffic.FLEETS_PER_NATION
	if int(state.get("flags", fleet.flags)) & Traffic.SCENARIO_FLAG:
		return
	if slot <= Diplomacy.STATELESS * Traffic.FLEETS_PER_NATION and member < 5:
		return
	var order := int(state.get("order", fleet.order))
	if order not in [4, 5, 6, 8, 9] or (order in [8, 9] and period % WATCH != 0):
		return
	var admiral := int(state.get("admiral", fleet.admiral))
	var traits := Contracts.disposition(admiral, story)
	var random := Traffic._dispatch_random(story, state)
	var previous := random.state
	if order in [4, 5, 6]:
		var target := assigned(story, int(state.get("target", fleet.return_port)))
		var waiting: int = story.traffic.get(str(target), {}).get("port_wait", 0)
		var interval := 15 if member <= 6 else 30
		if waiting > 0 or random.below(interval * (2 if traits & 0x20 else 1)) == 0:
			Traffic._return_home(ocean.world, fleet, state)
	else:
		_guard(ocean, story, slot, state, traits, random)
	if random.state != previous:
		state.dispatch_seed = random.state


# MAIN 0x1E925..0x1E9BA visits every threat in slot order, including
# later ones after a successful reassignment. 0x37DC8 checks the quota.
static func _guard(ocean, story: Dictionary, slot: int, state: Dictionary, traits: int, random: RandomSource) -> void:
	var world: Dictionary = ocean.world
	var fleet: Dictionary = world.fleets[str(slot)]
	var group := Traffic._dispatch_group(slot)
	for index in world.nations.size() * Traffic.FLEETS_PER_NATION:
		if index == slot or not world.fleets.has(str(index)):
			continue
		var design: Dictionary = world.fleets[str(index)]
		var other: Dictionary = story.traffic.get(str(index), {})
		if not Traffic.active(other, design) or int(other.get("order", design.order)) not in [5, 6, 7]:
			continue
		var target := assigned(story, int(other.get("target", design.return_port)))
		if target < 0 or target / Traffic.FLEETS_PER_NATION != slot / Traffic.FLEETS_PER_NATION:
			continue
		if random.below(2 if traits & 0x80 else 1) != 0:
			continue
		var moored: bool = state.leg >= state.get("course", fleet.course).size()
		var point := Vector2i(state.x, state.y)
		if moored:
			point = Traffic.approach(ocean, point)
		if point.x < 0 or Traffic._quota_full(world, story, slot, group):
			var home := int(state.get("home_port", fleet.home_port))
			if moored and int(state.get("target", fleet.return_port)) != home:
				state.berth = int(state.get("target", fleet.return_port))
			state.merge({"order": 0, "target": home, "port_wait": Traffic.RETRY_DAYS}, true)
			continue
		var order := 5 if slot % Traffic.FLEETS_PER_NATION <= 6 else 6
		var destination := [other.get("x", design.position[0]), other.get("y", design.position[1])]
		var next := state.duplicate()
		next.x = point.x
		next.y = point.y
		Traffic._retarget(world, next, order, int(other.get("admiral", design.admiral)), destination, Traffic.STRATEGIC_ROUTE)
		if next.order == order:
			state.merge(next, true)
			state.erase("port_wait")
			state.erase("berth")


# MAIN 0x1EDCE checks sectors for distant ships. Nearby order 4
# checks the player only, while 5..7 require an exact cell (0x1EEDF).
static func contact(ocean, story: Dictionary, slot: int, state: Dictionary, window: Rect2i, period: int, nearby: bool) -> bool:
	var fleet: Dictionary = ocean.world.fleets[str(slot)]
	var order := int(state.get("order", fleet.order))
	if order < 4 or order > 7 or (nearby and order == 4):
		return false
	var target := int(state.get("target", fleet.return_port))
	if order != 4 and target == story.flagship.captain_id:
		return false
	var designated := assigned(story, target) if order != 4 else -1
	var candidates := range(Diplomacy.STATELESS * Traffic.FLEETS_PER_NATION) if order == 4 else [designated]
	var position := Vector2i(state.x, state.y)
	for index: int in candidates:
		var id := str(index)
		if index == slot or not ocean.world.fleets.has(id):
			continue
		var design: Dictionary = ocean.world.fleets[id]
		var other: Dictionary = story.traffic[id] if story.traffic.has(id) else Traffic.initial(design)
		if (not Traffic.active(other, design) or other.get("admiral", design.admiral) == story.flagship.captain_id
				or int(other.get("flags", design.flags)) & Traffic.SCENARIO_FLAG
				or other.leg >= other.get("course", design.course).size()):
			continue
		var at := Vector2i(other.x, other.y)
		if nearby:
			if position != at:
				continue
		elif position / Cartography.SECTOR != at / Cartography.SECTOR:
			continue
		if order == 4:
			if _strength(design, other) >= _strength(fleet, state):
				continue
			state.order = 5 # 0x1EE75 leaves the recorded target byte intact.
		if not daylight(period) or (not nearby and window.has_point(at)):
			return true
		var officer := int(other.get("admiral", design.admiral)) if order == 4 else target
		_resolve(ocean.world, story, slot, state, index, other, officer, nearby)
		return true
	return false


# MAIN 0x1EB02 snapshots both ratings before applying either side's losses.
static func _resolve(world: Dictionary, story: Dictionary, slot: int, state: Dictionary, victim: int,
		other: Dictionary, officer: int, nearby: bool) -> void:
	var fleet: Dictionary = world.fleets[str(slot)]
	var design: Dictionary = world.fleets[str(victim)]
	var random := Traffic._dispatch_random(story, state)
	var id := str(officer)
	var skill := int(story.get("people", {}).get(id, {}).get("seamanship", Event.person_defaults(id).seamanship))
	var escaped := not nearby and random.below(150) < skill
	if int(state.get("order", fleet.order)) != 7:
		Traffic._return_home(world, fleet, state)
	if not escaped:
		var attack := _strength(fleet, state) / 10
		var defense := _strength(design, other) / 10
		var lost := _damage(design, other, attack)
		for i in lost:
			_transfer(slot, fleet, state, victim, design, other)
		if not Traffic.active(other, design):
			_release(story, design, other, random)
			Traffic._return_home(world, fleet, state)
		story.traffic[str(victim)] = other
		_damage(fleet, state, defense)
		if not Traffic.active(state, fleet):
			_release(story, fleet, state, random)
		Diplomacy.fleet_clash(world, story, slot / Traffic.FLEETS_PER_NATION, victim / Traffic.FLEETS_PER_NATION, random)
	state.dispatch_seed = random.state


# MAIN 0x1EC25..0x1ED10 spends the budget from slot nine down to zero.
# Damage leaves repair limits and crew untouched, unlike a player battle.
static func _damage(fleet: Dictionary, state: Dictionary, amount: int) -> int:
	var ships := Traffic.surviving_ships(fleet, state)
	var count := ships.size()
	var total := 0
	state.ships = {}
	for i in range(count - 1, -1, -1):
		var ship: Dictionary = ships[i]
		var hull := int(ship.hull)
		if amount >= hull:
			amount -= hull
			continue
		var saved := Traffic.snapshot(ship)
		saved.hull -= amount
		amount = 0
		state.ships[str(int(ship.slot))] = saved
		total += int(saved.hull)
	state.fleet_status = Traffic.strength(total)
	if total == 0:
		state.flags = int(state.get("flags", fleet.flags)) & ~Traffic.ACTIVE_FLAG
	return count - state.ships.size()


# MAIN 0x1EC53 takes a fifth of the remaining cargo and funds after
# each defending ship sinks, even if the attacker cannot hold it all.
static func _transfer(slot: int, fleet: Dictionary, state: Dictionary, victim: int, design: Dictionary, other: Dictionary) -> void:
	var cargo := int(other.get("cargo_quantity", design.cargo_quantity))
	var funds := int(other.get("gold_units", Traffic.Records.initial([8, victim, Traffic.Trade.FUNDS_OFFSET], 16, -1)))
	var balance := int(state.get("gold_units", Traffic.Records.initial([8, slot, Traffic.Trade.FUNDS_OFFSET], 16, -1)))
	# 0x1EC5A divides signed cargo. Funds and 0x9214 use unsigned words.
	var amount := Traffic.Records.signed_word(cargo) / 5
	var held := int(state.get("cargo_quantity", fleet.cargo_quantity))
	other.cargo_quantity = (cargo - amount) & 0xffff
	other.gold_units = funds - funds / 5
	state.cargo_type = int(other.get("cargo_type", design.cargo_type))
	state.cargo_quantity = (held + mini((Traffic.Trade.MAX_CARGO - held) & 0xffff, amount & 0xffff)) & 0xffff
	state.gold_units = (balance + mini((FUNDS_LIMIT - balance) & 0xffff, funds / 5)) & 0xffff
@warning_ignore_restore("integer_division")


# MAIN 0x1EAB4. Officers in special service do not return to a random port.
static func _release(story: Dictionary, fleet: Dictionary, state: Dictionary, random: RandomSource) -> void:
	var id := str(int(state.get("admiral", fleet.admiral)))
	var person := Event.person_defaults(id)
	state.admiral = Traffic.NO_ADMIRAL
	Event.write_person(story, id, "role", 0)
	Event.write_person(story, id, "fleet", Traffic.NO_ADMIRAL)
	if not int(story.people[id].get("service_flags", person.service_flags)) & 0xc0 and random.below(10) != 0:
		Event.write_person(story, id, "port", random.below(42))
	else:
		Event.write_person(story, id, "port", 255)
		Event.write_person(story, id, "flags", int(story.people[id].get("flags", person.flags)) & ~0x20)
