extends RefCounted

const Contracts := preload("res://src/navigator_contract.gd")
const Traffic := preload("res://src/fleet_traffic.gd")
const Records := preload("res://src/scenario_records.gd")
const RandomSource := preload("res://src/game_random.gd")
const Event := preload("res://src/scenario_event.gd")
const Diplomacy := preload("res://src/naval_diplomacy.gd")
# MAIN 0x1C932..0x1C97D indexes sixteen given and family names per country.
const NAME_COUNT := 16
const NAME_PAIRS := Diplomacy.STATELESS * NAME_COUNT * NAME_COUNT
const FIRST_OFFICER := 6 # MAIN 0x1CBBF skips the six protagonists.
const GROUPS := [Vector2i(1, 4), Vector2i(5, 6), Vector2i(7, 9)]


# An earlier world-v1 cache may omit the whole set, never part of it.
static func valid(world: Dictionary) -> bool:
	if not world.has("replacements"):
		return true
	var data = world.replacements
	if (not data is Dictionary or not data.get("names") is Array or data.names.size() != Diplomacy.STATELESS
			or not data.get("initial") is Dictionary or not Traffic._within(data.get("bracket"), 65536)
			or data.bracket == 0 or not data.get("groups") is Array or data.groups.size() != GROUPS.size()
			or not world.get("ship_types") is Array or world.ship_types.size() != Records.count(11)):
		return false
	for names in data.names:
		if not names is Array or names.size() != NAME_COUNT:
			return false
		for row in names:
			if not row is Array or row.size() != 2 or not row[0] is String or not row[1] is String:
				return false
	for id in data.initial:
		if (not id is String or not id.is_valid_int() or str(int(id)) != id
				or not Traffic._within(int(id), Records.count(3)) or not Traffic._within(data.initial[id], NAME_PAIRS)):
			return false
	for rule in data.groups:
		if (not rule is Dictionary or not Traffic._within(rule.get("divisor"), 65536) or rule.divisor == 0
				or not rule.get("types") is Array or rule.types.size() != world.nations.size() * 3):
			return false
		for row in rule.types:
			if not row is Array or row.size() != 3:
				return false
			for kind in row:
				if not Traffic._within(kind, world.ship_types.size()):
					return false
	return true


# MAIN 0x1C59C uses the permanent designs at the end of group 10,
# the full hull from group 11, all gun mounts and the full crew.
static func ship(slot: int, stock: Variant) -> Dictionary:
	var types := Records.count(11)
	if (not stock is Dictionary or stock.size() != 2 or not Traffic._within(stock.get("type_id"), types)
			or not Traffic._within(stock.get("gun_type"), 7) or stock.gun_type == 0):
		return {}
	var kind := int(stock.type_id)
	var index := Records.count(10) - types + kind
	if index < 0 or Records.initial([10, index, 15], 8, -1) != kind:
		return {}
	var hull := int(Records.initial([11, kind, 1], 8, -1))
	var crew := int(Records.initial([10, index, 18], 16, -1))
	return {"slot": slot, "stock": stock, "type_id": kind, "gun_type": int(stock.gun_type),
			"crew": crew, "crew_capacity": crew, "hull": hull, "max_hull": hull,
			"turning": int(Records.initial([11, kind, 2], 8, -1)), "drive": int(Records.initial([11, kind, 3], 8, -1)),
			"guns": int(Records.initial([10, index, 17], 8, -1)), "hold": int(Records.initial([10, index, 20], 16, -1)),
			"sail_only": bool(int(Records.initial([10, index, 16], 8, -1)) & 16)}


@warning_ignore_start("integer_division")
# MAIN 0x1C6F8, 0x1C7ED and 0x1C8D6 stop after the first slot of an
# active fleet. A disabled fleet can fill all vacant slots in order.
static func _supply(fleet: Dictionary, state: Dictionary, options: Array, budget: int,
		merchant: bool, random: RandomSource) -> int:
	var enabled := (int(state.get("flags", fleet.flags)) & Traffic.ACTIVE_FLAG) != 0
	var ships := Traffic.surviving_ships(fleet, state)
	var hulls := 0
	var slots := {}
	for unit in ships:
		hulls += int(unit.hull)
		slots[str(int(unit.slot))] = Traffic.snapshot(unit)
	var initial := budget
	for index in (1 if enabled else Traffic.Supplies.FLEET_SLOTS):
		if budget == 0:
			break
		if slots.has(str(index)):
			continue
		var stock := {"type_id": int(options[random.below(options.size())]),
				"gun_type": (4 if merchant else 1) + random.below(3)}
		var unit := ship(index, stock)
		slots[str(index)] = Traffic.snapshot(unit)
		hulls += int(unit.hull)
		budget -= 1
	if budget != initial or not enabled:
		state.ships = slots
	state.fleet_status = Traffic.strength(hulls)
	return budget


# MAIN 0x1C90B. Compare the identity of the original pair, independently
# of the current language. A new officer keeps the previous level floor.
static func _generate(story: Dictionary, data: Dictionary, id: String, country: int, kind: int, random: RandomSource) -> void:
	var taken := {}
	for key in data.initial:
		taken[key] = int(data.initial[key])
	for key in story.get("people", {}):
		var changed: Dictionary = story.people[key]
		if changed.has("name_pair"):
			taken[key] = int(changed.name_pair)
		elif changed.has("name") or changed.has("surname"):
			taken.erase(key)
	taken.erase(id)
	var names: Array = data.names[country]
	var person := Contracts.person(story, int(id))
	while true:
		var first := random.below(names.size())
		var last := random.below(names.size())
		var pair := (country * names.size() + first) * names.size() + last
		if pair in taken.values():
			continue
		Event.write_person(story, id, "name_pair", pair)
		Event.write_person(story, id, "name", names[first][0])
		Event.write_person(story, id, "surname", names[last][1])
		break
	Event.write_person(story, id, "age", 20 + random.below(16))
	for field in Contracts.ATTRIBUTES:
		Event.write_person(story, id, field, 60 + random.below(35))
	for field in ["sailing_level", "sword_level"]:
		var minimum := 8 + random.below(5)
		var next := int(person[field]) + 2 + random.below(4)
		Event.write_person(story, id, field, clampi(next, minimum, 100))
	Event.write_person(story, id, "sailing_experience", 0)
	Event.write_person(story, id, "sword_experience", 0)
	Event.write_person(story, id, "disposition", (random.below(16) << 4) | kind)
	Event.write_person(story, id, "skill_flags", random.below(16))
	Event.write_person(story, id, "flags", country | Contracts.AVAILABLE)
	var face := random.below(0x3fff) | 0xc000
	Event.write_person(story, id, "portrait", face & 0xff)
	Event.write_person(story, id, "service_flags", face >> 8)


# MAIN 0x1CB88. The two searches do not fall back to each other.
static func _officer(story: Dictionary, data: Dictionary, home: int, random: RandomSource) -> int:
	var generate := random.below(2) != 0
	var crew := Event._roster(story)
	for index in range(FIRST_OFFICER, Records.count(3)):
		if index in crew:
			continue # Older saves may have a roster entry without the fleet byte.
		var id := str(index)
		var sailor := Contracts.person(story, index)
		var flags := int(sailor.flags)
		if generate:
			if flags & Contracts.AVAILABLE:
				continue
			if home == Diplomacy.STATELESS:
				_generate(story, data, id, random.below(Diplomacy.STATELESS), 2, random)
			else:
				_generate(story, data, id, home, random.below(2), random)
			return index
		if not flags & Contracts.AVAILABLE or sailor.fleet != Traffic.NO_ADMIRAL:
			continue
		if home == Diplomacy.STATELESS:
			if (Contracts.disposition(index, story) & 3) >= 2:
				return index
		elif not flags & 0x10 and (flags & 15) == home:
			return index
	return Traffic.NO_ADMIRAL


# MAIN 0x1CAD6. The new command waits at the capital with a fresh cargo account.
static func _commission(world: Dictionary, story: Dictionary, slot: int, state: Dictionary,
		officer: int, random: RandomSource) -> void:
	var home := slot / Traffic.FLEETS_PER_NATION
	var port := int(world.nations[home].capital)
	var at: Array = world.ports[port].position
	var income := Records.signed_word(int(story.record_overrides[Records.COUNTRY_INCOME % home]))
	var funds := (random.below(3) + income / 10 + 1) & 0xffff
	var items := []
	items.resize(Traffic.Trade.ITEM_SLOTS)
	items.fill(255)
	var wait := 5 + random.below(10)
	var ships: Dictionary = state.ships
	var strength := int(state.fleet_status)
	var fresh := {"fx": state.fx, "fy": state.fy, "heading": state.heading, "error": 0, "new_leg": true}
	state.clear()
	state.merge(fresh)
	state.merge({"ships": ships, "fleet_status": strength, "admiral": officer, "flags": Traffic.ACTIVE_FLAG,
			"order": 0, "target": port, "home_port": port, "x": int(at[0]), "y": int(at[1]), "course": [at],
			"leg": 1, "destination_x": int(at[0]), "destination_y": int(at[1]), "route_cursor": Traffic.STRATEGIC_ROUTE,
			"port_wait": wait, "dispatch_seed": random.state, "gold_units": funds, "prize_items": items,
			"cargo_type": 255, "cargo_quantity": 0}, true)
	Event.write_person(story, str(officer), "fleet", slot)
	Event.write_person(story, str(officer), "port", 255)
	Event.write_person(story, str(officer), "role", 1)


# MAIN 0x1CE30. The three supply loops keep the original country-zero
# income pointer. 0x1CAD6 separately looks up the commissioning nation.
static func settle(world: Dictionary, story: Dictionary, random: RandomSource) -> void:
	if not story.has("traffic") or not world.has("replacements"):
		return # Cached charts before the table import do not have these records.
	var data: Dictionary = world.replacements
	var income := Records.signed_word(int(story.record_overrides[Records.COUNTRY_INCOME % 0]))
	for group in GROUPS.size():
		var rule: Dictionary = data.groups[group]
		var levels: int = rule.types.size() / world.nations.size()
		var bracket := clampi(income / int(data.bracket), 0, levels - 1)
		var span: Vector2i = GROUPS[group]
		for home in world.nations.size():
			var options: Array = rule.types[home * levels + bracket]
			var budget := income / int(rule.divisor) + 5
			for index in range(span.x, span.y + 1):
				# 0x1C8F5 counts fleets rather than individual ships.
				if group == 2:
					budget -= 1
				if budget == 0:
					break
				var id := str(home * Traffic.FLEETS_PER_NATION + index)
				if not world.fleets.has(id):
					continue
				var fleet: Dictionary = world.fleets[id]
				var state: Dictionary = story.traffic[id] if story.traffic.has(id) else Traffic.initial(fleet)
				var left := _supply(fleet, state, options, Traffic.Supplies.FLEET_SLOTS if group == 2 else budget,
						group == 0, random)
				if group != 2:
					budget = left
				story.traffic[id] = state
	# 0x1CCE2 checks inactive slots in order after all three groups finish.
	for slot in world.nations.size() * Traffic.FLEETS_PER_NATION:
		var id := str(slot)
		if slot % Traffic.FLEETS_PER_NATION == 0 or not world.fleets.has(id):
			continue
		var fleet: Dictionary = world.fleets[id]
		var state: Dictionary = story.traffic[id] if story.traffic.has(id) else Traffic.initial(fleet)
		if int(state.get("flags", fleet.flags)) & Traffic.ACTIVE_FLAG or 4 + random.below(2) > state.get("ships", {}).size():
			continue
		var officer := _officer(story, data, slot / Traffic.FLEETS_PER_NATION, random)
		if officer != Traffic.NO_ADMIRAL:
			_commission(world, story, slot, state, officer, random)
@warning_ignore_restore("integer_division")
