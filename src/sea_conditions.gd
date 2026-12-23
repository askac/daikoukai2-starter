extends RefCounted

const Event := preload("res://src/scenario_event.gd")
const Contracts := preload("res://src/navigator_contract.gd")
const RandomSource := preload("res://src/game_random.gd")
const Shore := preload("res://src/shore.gd")
const Management := preload("res://src/fleet_management.gd")
# MAIN 0x1D6D4, 0x1D7B2 and 0x1E345 share DS:0x0CFB.
const WEATHER := 0x0f
const STORM := 1
const CALM := 2
const FOG := 3
const RATS := 0x10
const SCURVY := 0x20
const PENDING := 0x40 # MAIN 0x1DD0A, takes effect at the next weather tick.
const FIRST_DAY := 0x80 # MAIN 0x1E340, cleared at midnight (0x1DA90).
# WINDCUR.DAT, high bits of the seasonal wind and current bytes.
const HAZARDOUS := 0x80
const LOSSES := 0x40
const ZONE := 0xc0
const STORM_ZONE := 0x40
const CALM_ZONE := 0x80
const FOG_ZONE := 0xc0
const CAT := 25 # MAIN 0x0C8A5
const OIL_DAYS := 10 # MAIN 0x2DE15 adds a draw in [0, 6).
const OIL_VARIATION := 6


static func valid(value: Variant) -> bool:
	if not Event._in_range(value, 256) or (int(value) & WEATHER) > FOG:
		return false
	var phase := int(value) & (PENDING | FIRST_DAY)
	return phase == 0 or (phase != (PENDING | FIRST_DAY) and (int(value) & WEATHER) != 0)


static func clear(ship: Dictionary, mask: int) -> void:
	if mask & WEATHER:
		mask |= PENDING | FIRST_DAY
	var remaining := int(ship.get("conditions", 0)) & ~mask
	if remaining == 0:
		ship.erase("conditions")
	else:
		ship.conditions = remaining


# MAIN 0x1DBB1, 0x1E05B and 0x0A0AB. A protected captain stays aboard as
# a sailor. Other captains leave a vacant position in the original roster.
static func _lose_escort(story: Dictionary, slot: int, person: Dictionary, notices: Array, missing: bool) -> void:
	var ship: Dictionary = story.escorts[str(slot)]
	var id := int(ship.captain)
	var loss := {"message": 336 if missing else 358, "ship": ship.name}
	if int(person.service_flags) & 0xc0:
		var roster := Event._roster(story)
		var index := roster.find(id)
		if index >= 0:
			roster[index] = 255
			story.navigators = roster
			if story.get("navigator", -1) == id:
				story.navigator = -1
			Event.write_person(story, str(id), "port", 255)
			Event.write_person(story, str(id), "flags", int(person.flags) & ~Contracts.AVAILABLE)
	else:
		loss.rescued = id
	Management.discard(story, slot)
	notices.append(loss)


# MAIN 0x1DF2A..0x1E172. Damage is rolled for each active vessel in turn.
@warning_ignore("integer_division")
static func _storm(story: Dictionary, world: Dictionary, random: RandomSource, notices: Array) -> void:
	if story.voyage.has("shore_wait"):
		return
	for vessel in Shore.Yard.fleet(story, world):
		var condition: Dictionary = vessel.condition
		var flagship: bool = vessel.slot == 0
		var id := int(story.flagship.captain_id if flagship else condition.captain)
		var captain := Contracts.person(story, id, flagship)
		var damage := random.below(2) + mini(10, (100 - int(captain.seamanship)) / (int(captain.sailing_level) / 5 + 3) + 1)
		if not vessel.design.storm_resistant:
			damage *= 5
		condition.max_hull = maxi(int(vessel.design.design_hull) >> 2, int(condition.max_hull) - 1)
		condition.hull = clampi(int(condition.hull) - damage, 0, int(condition.max_hull))
		for part in ["turning", "drive"]:
			condition[part] = maxi(0, int(condition[part]) - damage / 2)
		if flagship:
			story.flagship.condition = condition
			if condition.hull == 0:
				return
		elif condition.hull == 0:
			_lose_escort(story, vessel.slot, captain, notices, false)


# MAIN 0x1DDF2 gates the zone roll by the best luck among three posts,
# then by the fleet's average figurehead. Only officers can issue a warning.
@warning_ignore("integer_division")
static func _forecast(story: Dictionary, base: int, day: int, random: RandomSource, notices: Array) -> void:
	if not base & HAZARDOUS:
		return
	var luck := Event.captain_stat(story, story.flagship.captain_id, "challenge_stat")
	var observer := -1
	var intuition := -1
	for post in [Management.Role.DEPUTY, Management.Role.NAVIGATOR]:
		var id := Management.holder(story, post)
		if id < 0:
			continue
		var officer := Contracts.person(story, id)
		luck = maxi(luck, int(officer.challenge_stat))
		if officer.intuition >= intuition:
			observer = id
			intuition = int(officer.intuition)
	if random.below(155) <= luck + 50:
		return
	var active := Shore._active_ships(story)
	var sum := 0
	for stores in active:
		sum += int(stores.get("flagship", stores).get("figurehead", 0))
	if active.is_empty() or random.below(Management.Yard.Traffic.FIGUREHEADS + 1) <= sum / active.size():
		return
	if base & LOSSES:
		for slot in Shore.Stores.slots(story):
			if slot == 0:
				continue
			var captain := Contracts.person(story, int(story.escorts[str(slot)].captain))
			if random.below(100) > captain.challenge_stat and (int(captain.service_flags) & 0xc0):
				_lose_escort(story, slot, captain, notices, true)
				break
	var ship: Dictionary = story.voyage
	var strength := int(ship.wind) & 7
	var kind := 0
	match int(ship.current) & ZONE:
		STORM_ZONE:
			if random.below(7) + 3 >= strength and day >= int(story.get("storm_guard_until", 0)):
				kind = STORM
		CALM_ZONE:
			if random.below(6) >= strength:
				kind = CALM
		FOG_ZONE:
			if random.below(10) == 0 and random.below(6) >= strength:
				kind = FOG
	if kind == 0:
		return
	ship.conditions = int(ship.get("conditions", 0)) | PENDING | kind
	# MAIN 0x1DC71..0x1DD56. A tie favors the navigator.
	if observer >= 0 and random.below(100) <= intuition:
		var page := 340 + (kind - 1) * 4
		if Contracts.person(story, observer).knowledge < 70:
			page += 2
		notices.append({"message": page + int(bool(Contracts.disposition(observer, story) & 8))})


# A storm sinking the admiral ends play at 0x1E15D even if other ships survive.
static func weather(story: Dictionary, world: Dictionary, base: int, day: int, random: RandomSource, notices: Array) -> bool:
	var ship: Dictionary = story.voyage
	var flags := int(ship.get("conditions", 0))
	var kind := flags & WEATHER
	if flags & PENDING:
		ship.conditions = (flags & ~PENDING) | FIRST_DAY
		notices.append({"message": 352 + (kind - 1) * 2})
	var can_end := not (flags & (PENDING | FIRST_DAY))
	var ended := false
	match kind:
		STORM:
			_storm(story, world, random, notices)
			if not ship.has("shore_wait") and story.flagship.get("condition", {}).get("hull", 1) == 0:
				return true
			ship.wind = int(ship.wind) | 7
			ended = can_end and (random.below(8) == 0 or not base & HAZARDOUS)
		CALM:
			ended = can_end and random.below(20) == 0 and (base & 7) != 0
			ship.wind = int(ship.wind) & ~7
		FOG:
			ended = can_end and (random.below(30) == 0 or not base & HAZARDOUS)
	if ended:
		clear(ship, WEATHER)
		notices.append({"message": 360 + (kind - 1) * 2})
	if kind == 0 or ended:
		_forecast(story, base, day, random, notices)
	return false


# MAIN 0x1D78F and 0x1D879 apply the loss on the very day of the first
# occurrence. A cat prevents an outbreak but does not clear existing rats.
@warning_ignore("integer_division")
static func daily(story: Dictionary) -> void:
	var ship: Dictionary = story.voyage
	clear(ship, FIRST_DAY)
	var flags := int(ship.get("conditions", 0))
	if ship.days <= 30 and not flags & (RATS | SCURVY):
		return
	var captain := int(story.flagship.captain_id)
	var luck := Event.captain_stat(story, captain, "challenge_stat")
	var random := RandomSource.new(ship.weather_seed)
	if not flags & RATS and ship.days > 30 and CAT not in Event.Equipment.carried(story):
		var level := Event.captain_stat(story, captain, "sailing_level")
		if random.below(level / 5 + 2) == 0 and random.below(105) > luck:
			flags |= RATS
	if flags & RATS:
		for stores in Shore._active_ships(story):
			stores.food = maxi(0, int(stores.food) - 10)
	if not flags & SCURVY and ship.days > 60 and random.below(105) > luck:
		flags |= SCURVY
	if flags & SCURVY:
		for stores in Shore._active_ships(story):
			var id := int(stores.get("captain", captain))
			var knowledge := Event.captain_stat(story, captain, "knowledge") if id == captain else int(Contracts.person(story, id).knowledge)
			var loss := (100 - knowledge) / 5 + random.below(2)
			stores.crew = maxi(0, int(stores.crew) - loss)
	if flags:
		ship.conditions = flags
	ship.weather_seed = random.state
