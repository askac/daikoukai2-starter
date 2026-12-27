extends RefCounted

const Diplomacy := preload("res://src/naval_diplomacy.gd")
const GameRandom := preload("res://src/game_random.gd")
const Traffic := preload("res://src/fleet_traffic.gd")
const SIZE := Vector2i(52, 48)
const PATCH := 8
const TERRAIN_MASK := 0x1f # MAIN 0x10434, low five bits select an HDAT frame.
const LAND := 0x84

# MAIN 0x12F09 projects a six by six sample around the defending fleet.
@warning_ignore_start("integer_division")
static func battlefield(ocean, center: Vector2i, random: GameRandom) -> PackedByteArray:
	var sample := PackedByteArray()
	for y in 6:
		for x in 6:
			var p := center + Vector2i(x - 2, y - 2)
			# MAIN 0x12F60 reads the final sailing tile, including blocked shore shapes.
			sample.append(int(not ocean.water_at(p)))
	var cells := PackedByteArray()
	cells.resize(SIZE.x * SIZE.y)
	for y in SIZE.y:
		for x in range(2, SIZE.x - 2):
			cells[y * SIZE.x + x] = sample[(y / PATCH) * 6 + (x - 2) / PATCH] * LAND
	for row in 6:
		for col in 6:
			if sample[row * 6 + col]:
				continue
			for y in range(maxi(0, row * PATCH - 4), mini(SIZE.y, row * PATCH + 12)):
				for x in range(2 + maxi(0, col * PATCH - 4), 2 + mini(SIZE.y, col * PATCH + 12)):
					var i: int = (y / PATCH) * 6 + x / PATCH
					cells[y * SIZE.x + x] = 0 if i < sample.size() and sample[i] and random.below(2) else 1
	for y in SIZE.y:
		var row := y * SIZE.x
		cells[row] = cells[row + 2]
		cells[row + 1] = cells[row + 2]
		cells[row + SIZE.x - 1] = cells[row + SIZE.x - 3]
		cells[row + SIZE.x - 2] = cells[row + SIZE.x - 3]
	_shape_coast(cells)
	return cells


# MAIN 0x12CD2..0x12F08 reads the eight neighbors in row order, with
# northwest as bit 7. A set bit denotes water. All variants retain bit 7.
static func _shape_coast(cells: PackedByteArray) -> void:
	for y in SIZE.y:
		for x in SIZE.x:
			var i := y * SIZE.x + x
			if not (cells[i] & 0x80):
				continue
			var mask := 0
			for dy in range(-1, 2):
				var row := clampi(y + dy, 0, SIZE.y - 1) * SIZE.x
				for dx in range(-1, 2):
					if dx != 0 or dy != 0:
						var neighbor := cells[row + clampi(x + dx, 0, SIZE.x - 1)]
						mask = (mask << 1) | int(not (neighbor & 0x80))
			match mask:
				0xd0, 0xd4, 0xf0, 0xf4: cells[i] = 0x85
				0x40, 0x60, 0xc0, 0xe0: cells[i] = 0x86
				0x68, 0x69, 0xe8, 0xe9: cells[i] = 0x87
				0x10, 0x14, 0x90, 0x94: cells[i] = 0x88
				0x08, 0x09, 0x28, 0x29: cells[i] = 0x89
				0x16, 0x17, 0x96, 0x97: cells[i] = 0x8a
				0x02, 0x03, 0x06, 0x07: cells[i] = 0x8b
				0x01, 0x04, 0x0b, 0x0f, 0x20, 0x2b, 0x2f, 0x80: cells[i] = 0x8c


static func participants(world: Dictionary, story: Dictionary, target: String, incoming := false) -> Array:
	var nation := Diplomacy.player_nation(world, story)
	var sides := ["player", target, "", ""]
	if nation == Diplomacy.STATELESS:
		return sides
	# MAIN 0x14FFF checks the defender first when both sides share a nation.
	var priority := [2, 3] if incoming else [3, 2]
	for id in Traffic.contacts(world, story):
		if id == target or int(id) % 10 < 5:
			continue
		var faction: int = world.fleets[id].nation
		for side in priority:
			if sides[side] == "" and faction == (nation if side == 2 else world.fleets[target].nation):
				sides[side] = id
				break
	return sides


static func _place(base: Vector2i, spread: int, exact: bool, cells: PackedByteArray, occupied: Dictionary,
		random: GameRandom) -> Vector2i:
	var bounds := Rect2i(Vector2i.ZERO, SIZE)
	# Guard a fully obstructed formation without consuming an unbounded draw loop.
	var possible := false
	for y in range(base.y - spread, base.y + spread):
		for x in range(base.x - spread, base.x + spread):
			var p := Vector2i(x, y)
			if bounds.has_point(p) and not occupied.has(p) and not (cells[y * SIZE.x + x] & 0x80):
				possible = true
				break
		if possible:
			break
	if not possible:
		return Vector2i(-1,-1)
	var pos := base
	while not exact or not bounds.has_point(pos) or occupied.has(pos) or (cells[pos.y * SIZE.x + pos.x] & 0x80):
		pos = base + Vector2i(random.below(spread * 2) - spread, random.below(spread * 2) - spread)
		exact = true
	occupied[pos] = true
	return pos


static func prepare(ocean, story: Dictionary, target: String, incoming := false) -> Dictionary:
	var states: Dictionary = story.get("traffic", {})
	var defender: Dictionary = states.get(target, Traffic.initial(ocean.world.fleets[target]))
	var center := Vector2i(defender.x, defender.y)
	if incoming:
		center = Vector2i(story.voyage.x, story.voyage.y)
	var random := GameRandom.new(story.voyage.weather_seed)
	var cells := battlefield(ocean, center, random)
	var wind_strength := random.below(8) + 1
	var wind_heading := random.below(8) * 5 / 7
	var counters := []
	var occupied := {}
	var script_only := false
	var sides := participants(ocean.world, story, target, incoming)
	var side_order := [1, 0, 3, 2] if incoming else [0, 1, 2, 3]
	for side in side_order:
		var id: String = sides[side]
		if id.is_empty():
			continue
		var at: Dictionary = story.voyage
		var ships := [{"slot": 0, "crew": story.crew, "type_id": story.flagship.type_id}]
		var flagship := 0
		if id == "player":
			for slot in preload("res://src/ship_stores.gd").slots(story):
				if slot == 0:
					continue
				var escort: Dictionary = story.escorts[str(slot)]
				ships.append({"slot": slot, "crew": escort.crew, "type_id": Traffic.design(ocean.world, escort).get("type_id", -1)})
		else:
			var fleet: Dictionary = ocean.world.fleets[id]
			at = states.get(id, Traffic.initial(fleet))
			ships = Traffic.surviving_ships(fleet, at)
			if ships.is_empty():
				# A1 can run on either an interception or a player-selected ally.
				if id == target and fleet.ships.is_empty() and Traffic.active(at, fleet):
					script_only = true
					continue
				return {}
			for i in range(1, ships.size()):
				if ships[i].max_hull > ships[flagship].max_hull:
					flagship = i
		var delta := (Vector2i(at.x, at.y) - center + Vector2i(2,2)).clampi(0,4)
		var anchor := Vector2i(10 + PATCH * delta.x, PATCH * (delta.y + 1))
		var order := [flagship]
		for i in ships.size():
			if i != flagship:
				order.append(i)
		for i in order:
			var lead: bool = i == flagship
			var cell := _place(anchor, 8 if lead else 4, lead, cells, occupied, random)
			if cell.x < 0:
				return {}
			if lead:
				anchor = cell
			counters.append({"side": side, "fleet": id, "ship": int(ships[i].slot), "cell": cell, "flagship": lead,
					"facing": int(at.get("heading", 0)) * 5 / 7, "crew": int(ships[i].crew), "type_id": int(ships[i].type_id)})
	return {"terrain": cells, "ships": counters, "sides": sides, "wind": wind_heading, "strength": wind_strength,
			"battle_seed": random.state, "incoming": incoming, "script_only": script_only,
			"admiral": int(defender.get("admiral", ocean.world.fleets[target].admiral))}
@warning_ignore_restore("integer_division")
