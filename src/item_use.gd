extends RefCounted

const Clock := preload("res://src/game_session.gd")
const Maps := preload("res://src/cartography.gd")
const Event := Maps.Event
const Conditions := preload("res://src/sea_conditions.gd")
const RandomSource := preload("res://src/game_random.gd")
# MAIN 0x2E04C branches on the low nibble of group 17 byte 19 first.
enum Kind { INSTRUMENT = 7, TOOL, CONSUMABLE, MAP = 12 }
const WATCH := 23
const RAT_POISON := 41
const HOLY_OIL := 42
const LIME_JUICE := 43


static func _draw(story: Dictionary, limit: int, battle) -> int:
	if battle:
		return battle.combat.random.below(limit)
	var at_sea := story.has("voyage")
	var rng := RandomSource.new(story.voyage.weather_seed if at_sea else RandomSource.service_seed(story))
	var roll := rng.below(limit)
	if at_sea:
		story.voyage.weather_seed = rng.state
	else:
		story.scenario_seed = rng.state
	return roll


# MAIN 0x2DEA3..0x2E03F. An untrained captain using the instrument alone
# makes one error shared by both axes, after rounding to the graduation.
static func _measure(story: Dictionary, step: int, surveyor: int, battle) -> Dictionary:
	if not story.has("voyage"):
		return {"message": 756}
	var lead := int(story.flagship.captain_id)
	var trained := Maps.skilled(story, lead, Maps.SURVEYOR)
	if not trained and surveyor < 0:
		return {"message": 757, "choose": true}
	if not trained and surveyor != lead:
		if surveyor == 255 or surveyor not in Event._roster(story) or not Maps.skilled(story, surveyor, Maps.SURVEYOR):
			return {"message": 755, "choose": true}
		trained = true
	var location := Maps.coordinates(story.voyage.x, story.voyage.y, step)
	if not trained:
		var error := _draw(story, 100, battle) + 1
		location.latitude += error
		location.longitude += error
	return {"coordinates": location, "estimate": not trained}


# MAIN 0x221A3..0x22254 draws a two-by-two sector chart around the
# selected map's own site. Meridians wrap at the edge of the world.
@warning_ignore("integer_division")
static func _map(story: Dictionary, id: int) -> Dictionary:
	var site := Maps._map_village(story, id)
	if site.is_empty():
		return {"note": "unusable"}
	var x := int(Maps.Records.initial([Maps.Patron.Shore.VILLAGE_GROUP, site.id, 0], 16, -1))
	var y := int(Maps.Records.initial([Maps.Patron.Shore.VILLAGE_GROUP, site.id, 2], 16, -1))
	var left := posmod(x / Maps.SECTOR - int(x % Maps.SECTOR < Maps.SECTOR / 2), Maps.GRID.x)
	var top := clampi(y / Maps.SECTOR - int(y % Maps.SECTOR < Maps.SECTOR / 2), 0, Maps.GRID.y - 2)
	return {"chart": Vector2i(left, top) * Maps.SECTOR, "site": Vector2i(x, y)}


@warning_ignore("integer_division")
static func apply(story: Dictionary, items: Array, id: int, surveyor := -1, battle = null) -> Dictionary:
	if not Event._in_range(id, items.size()) or id not in Event.Equipment.carried(story):
		return {}
	var period := int(battle.period) if battle else int(story.time) % Clock.PERIODS_PER_DAY
	var item: Dictionary = items[id]
	match int(item.kind):
		Kind.INSTRUMENT:
			if item.power > 0:
				return _measure(story, int(item.power), surveyor, battle)
		Kind.TOOL:
			match id:
				WATCH: return {"hour": period / Clock.PERIODS_PER_HOUR, "minute": period % Clock.PERIODS_PER_HOUR * (60 / Clock.PERIODS_PER_HOUR)}
				Conditions.CAT: return {"note": "cat"}
				24, 26, 27, 28: return {"note": "farther"}
		Kind.MAP:
			return _map(story, id)
		Kind.CONSUMABLE:
			# 0x2DE86..0x2DE9E removes the first copy even on no effect.
			Event.Equipment.remove_first(story, id)
			var ship: Dictionary = story.get("voyage", {})
			var flags := int(ship.get("conditions", 0))
			match id:
				RAT_POISON:
					Conditions.clear(ship, Conditions.RATS)
					return {"note": "rats" if flags & Conditions.RATS else "unchanged"}
				HOLY_OIL:
					story.storm_guard_until = (int(story.time) / Clock.PERIODS_PER_DAY
							+ Conditions.OIL_DAYS + _draw(story, Conditions.OIL_VARIATION, battle))
					if (flags & Conditions.WEATHER) != Conditions.STORM:
						return {"note": "unchanged"}
					Conditions.clear(ship, Conditions.WEATHER)
					return {"note": "storm_day" if period >= 12 and period < 60 else "storm_night"}
				LIME_JUICE:
					Conditions.clear(ship, Conditions.SCURVY)
					return {"note": "cured" if flags & Conditions.SCURVY else "juice"}
	return {"note": "unusable"}
