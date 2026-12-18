extends RefCounted

const Event := preload("res://src/scenario_event.gd")
# MAIN 0x22595 shifts out the oldest of 48 entries. Keep IDs, not rendered lines.
const LIMIT := 48
enum Kind { ARRIVAL, DEPARTURE, BATTLE, DISCOVERY = 9, PURCHASE = 12 }


static func record(story: Dictionary, kind: Kind, fields: Dictionary) -> void:
	if not story.has("voyage_log"):
		story.voyage_log = []
	if story.voyage_log.size() == LIMIT:
		story.voyage_log.pop_front()
	fields.kind = kind
	fields.time = int(story.time)
	story.voyage_log.append(fields)


@warning_ignore("integer_division")
static func depart(story: Dictionary, city: Dictionary) -> void:
	var days := mini(story.water, story.food) / int(story.crew)
	record(story, Kind.DEPARTURE, {"port": int(city.id), "days": days})


static func arrive(story: Dictionary, city: Dictionary) -> void:
	# Backing out of a supply port keeps the same visit open at anchor.
	var entries: Array = story.get("voyage_log", [])
	if story.voyage.has("credited_days") and not entries.is_empty():
		var last: Dictionary = entries.back()
		if last.kind == Kind.ARRIVAL and last.port == city.id and last.time == story.time:
			return
	record(story, Kind.ARRIVAL, {"port": int(city.id), "days": int(story.voyage.days)})


static func valid(entries: Variant, world: Dictionary) -> bool:
	if not entries is Array or entries.size() > LIMIT:
		return false
	for entry in entries:
		if not entry is Dictionary or not Event._in_range(entry.get("time"), 1 << 53) or not Event._in_range(entry.get("kind"), 256):
			return false
		match int(entry.kind):
			Kind.ARRIVAL, Kind.DEPARTURE:
				if not Event._in_range(entry.get("port"), world.ports.size()) or not Event._in_range(entry.get("days"), 1 << 53):
					return false
			Kind.DISCOVERY:
				if not Event._in_range(entry.get("port"), world.ports.size()):
					return false
			Kind.BATTLE:
				if (not Event._in_range(entry.get("fleet"), world.fleets.size()) or not world.fleets.has(str(int(entry.fleet)))
						or not Event._in_range(entry.get("outcome"), 3)):
					return false
			Kind.PURCHASE:
				if (not Event._in_range(entry.get("good"), world.goods.size()) or not Event._in_range(entry.get("price"), 1 << 32)
						or not Event._in_range(entry.get("quantity"), 65536) or entry.quantity == 0):
					return false
			_:
				return false
	return true
