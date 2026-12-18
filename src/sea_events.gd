extends RefCounted

const Management := preload("res://src/fleet_management.gd")
const Event := preload("res://src/scenario_event.gd")
const Contracts := preload("res://src/navigator_contract.gd")
const Shore := preload("res://src/shore.gd")
const Stores := preload("res://src/ship_stores.gd")

# MAIN 0x35284 indexes a separate handler table. A rejected handler
# still consumes its location, skipping both dialogue and the lookout.
enum Kind { SIRENS, SQUID, MIST, RAY, LIGHTS, FIREBIRD, TORNADO, DRAGON, WHALES, GHOST_SHIP }
const NONE := -1
const SILENT := -2
const FIRST_MESSAGE := 510 # MAIN 0x35323 doubles (255 + event ID).
const PAGES := 2


static func valid_table(ocean, table: Variant) -> bool:
	if (not table is Dictionary or not table.get("points") is Array or not table.get("warning") is String
			or not Event._in_range(table.get("slots"), table.points.size() + 1) or table.slots == 0):
		return false
	for row in table.points:
		if (not row is Array or row.size() != 3 or not Event._in_range(row[0], ocean.dimensions.x)
				or not Event._in_range(row[1], ocean.dimensions.y) or not Event._in_range(row[2], Kind.size())
				or not ocean.can_sail_at(Vector2i(row[0], row[1]))):
			return false
	return true


# Only the order of consumed slots is needed to replay the global
# MONSTER.DAT cursor. Each of the final blank records retires one slot.
static func valid_history(table: Dictionary, history: Variant) -> bool:
	if not history is Array or history.size() > table.points.size():
		return false
	var retired := []
	for i in history.size():
		if not Event._in_range(history[i], table.slots) or int(history[i]) in retired:
			return false
		if i + table.slots >= table.points.size():
			retired.append(int(history[i]))
	return true


# MAIN 0x34FE9..0x35283. Effects reference the current sailing order,
# including when the admiral's vessel is no longer first in that order.
@warning_ignore("integer_division")
static func _apply(story: Dictionary, kind: int) -> bool:
	var captain := int(story.flagship.captain_id)
	match kind:
		Kind.SIRENS:
			for ship in Shore._active_ships(story):
				ship.crew -= int(ship.crew) / 4
		Kind.SQUID:
			for sailor in [captain] + Event._roster(story):
				if sailor != 255:
					var lead: bool = sailor == captain
					var courage := maxi(0, int(Contracts.person(story, sailor, lead).courage) - 10)
					Event.write_person(story, str(int(sailor)), "courage", courage)
					if lead and story.has("captain_stats"):
						story.captain_stats.courage = courage
		Kind.MIST, Kind.FIREBIRD, Kind.WHALES:
			var slots := Stores.slots(story)
			slots.erase(0)
			if slots.is_empty():
				return false
			var slot := int(slots.back())
			var escort: Dictionary = story.escorts[str(slot)]
			if kind == Kind.MIST:
				Management.discard(story, slot)
			elif kind == Kind.FIREBIRD:
				escort.drive = int(escort.drive) >> 1
			else:
				escort.hull = int(escort.hull) >> 1
				if escort.hull == 0:
					# Native active escorts require positive hull.
					Management.discard(story, slot)
		Kind.RAY:
			pass # 0x350AD returns success without changing any ship.
		Kind.LIGHTS, Kind.DRAGON:
			var change := 10 if kind == Kind.LIGHTS else -10
			for ship in Shore._active_ships(story):
				ship.morale = clampi(int(ship.get("morale", 60)) + change, 0, 100)
		Kind.TORNADO:
			for ship in Shore._active_ships(story):
				ship.erase("cargo")
		Kind.GHOST_SHIP:
			var luck := Event.captain_stat(story, captain, "challenge_stat")
			Event.write_person(story, str(captain), "challenge_stat", maxi(0, luck - 30))
	return true


# MAIN 0x353B2..0x35489 matches both coordinates exactly. The last
# consumption of each slot determines which replacement is active.
static func check(story: Dictionary, table: Dictionary) -> int:
	var ship: Dictionary = story.voyage
	if ship.has("shore_wait"):
		return NONE
	var history: Array = story.get("sea_event_slots", [])
	for slot in int(table.slots):
		var last := history.rfind(slot)
		var index := slot if last < 0 else int(table.slots) + last
		if index >= table.points.size():
			continue
		var row: Array = table.points[index]
		if ship.x == row[0] and ship.y == row[1]:
			history.append(slot)
			story.sea_event_slots = history
			return int(row[2]) if _apply(story, row[2]) else SILENT
	return NONE
