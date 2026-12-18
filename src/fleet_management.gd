extends RefCounted

const Dock := preload("res://src/dock_storage.gd")
const Yard := Dock.Yard
const Event := Yard.Event
# Group 3, byte 46. MAIN 0x22A8D scans the roster for the three staff posts.
enum Role { NONE, ADMIRAL, CAPTAIN, DEPUTY, ACCOUNTANT, NAVIGATOR, SAILOR }
const POSTS := [Role.DEPUTY, Role.ACCOUNTANT, Role.NAVIGATOR]


static func role(story: Dictionary, id: int) -> int:
	if id == story.get("flagship", {}).get("captain_id"):
		return Role.ADMIRAL
	var job := int(story.get("people", {}).get(str(id), {}).get("role", Role.SAILOR))
	return int(story.get("matthew_role", job)) if id == 75 else job


# MAIN 0x09FAE returns the first match, skipping vacant roster positions.
static func holder(story: Dictionary, post: int) -> int:
	for member in Event._roster(story):
		if member != 255 and role(story, member) == post:
			return int(member)
	return -1


static func captain_slot(story: Dictionary, id: int) -> int:
	if id == story.get("flagship", {}).get("captain_id"):
		return 0
	for slot in story.get("escorts", {}):
		if story.escorts[slot].captain == id:
			return int(slot)
	return -1


# MAIN 0x22F6C..0x22FC1. A captain must first hand over command.
static func appoint(story: Dictionary, post: int, id: int) -> bool:
	var roster := Event._roster(story)
	if post not in POSTS or id == 255 or id not in roster or captain_slot(story, id) >= 0 or role(story, id) <= Role.CAPTAIN:
		return false
	for member in roster:
		if member != 255 and member != id and role(story, member) == post:
			Yard.assign_role(story, member, Role.SAILOR)
	Yard.assign_role(story, id, post)
	return true


# The native save keeps the admiral in slot zero. Move the complete hull and
# its stores together when MAIN 0x22C88 exchanges commands with the admiral.
static func _move_flag(story: Dictionary, world: Dictionary, slot: int) -> bool:
	var next := Dock.active_ship(story, world, slot)
	if next.is_empty() or (story.has("voyage") and next.crew == 0) or not Dock.can_park_flagship(story, world):
		return false
	var spec := Dock.Traffic.design(world, next)
	if spec.is_empty():
		return false
	var previous := Dock.active_ship(story, world, 0)
	previous.captain = next.captain
	previous.design_slot = previous.get("design_slot", 0)
	next.design_slot = next.get("design_slot", slot)
	next.morale = next.get("morale", 60)
	Dock._select_flagship(story, next, spec)
	story.escorts[str(slot)] = previous
	var order := Yard.Stores.slots(story)
	var first := order.find(0)
	var second := order.find(slot)
	order[first] = slot
	order[second] = 0
	Yard.Stores.arrange(story, order)
	return true


# MAIN 0x22C0F..0x22CBC swaps two captains or releases the former captain.
static func change_captain(story: Dictionary, world: Dictionary, slot: int, id: int) -> bool:
	var old := captain_slot(story, id)
	if id == 255 or old == slot or (old != 0 and id not in Event._roster(story)):
		return false
	if slot == 0:
		return old > 0 and _move_flag(story, world, old)
	var ship := Dock.active_ship(story, world, slot)
	if ship.is_empty():
		return false
	if old == 0:
		return _move_flag(story, world, slot)
	if old > 0:
		story.escorts[str(old)].captain = ship.captain
	else:
		if id not in Yard.Ships.available_captains(story):
			return false
		Yard.assign_role(story, ship.captain, Role.SAILOR)
		Yard.assign_role(story, id, Role.CAPTAIN)
	ship.captain = id
	return true


# MAIN 0x230E3..0x231FA mixes morale only on the receiving side. The
# unassigned crew keep their own count and morale until the order ends.
@warning_ignore("integer_division")
static func assign_crew(ship: Dictionary, berths: int, pool: Dictionary, count: int) -> bool:
	var aboard := int(ship.crew)
	var spare := int(pool.get("crew", 0))
	if count < 0 or count > mini(berths, aboard + spare) or count == aboard:
		return false
	var remaining := spare + aboard - count
	if count > aboard:
		ship.morale = (aboard * int(ship.morale) + (count - aboard) * int(pool.morale)) / count
	else:
		pool.morale = (spare * int(pool.get("morale", 0)) + (aboard - count) * int(ship.morale)) / remaining
		if count == 0:
			ship.morale = 0
	ship.crew = count
	if remaining > 0:
		pool.crew = remaining
	else:
		pool.clear()
	return true


# MAIN 0x23747..0x23781 and 0x0A0AB discard the stores and release the captain.
static func discard(story: Dictionary, slot: int) -> bool:
	if slot <= 0 or not story.get("escorts", {}).has(str(slot)):
		return false
	Yard.assign_role(story, story.escorts[str(slot)].captain, Role.SAILOR)
	story.escorts.erase(str(slot))
	if story.escorts.is_empty():
		story.erase("escorts")
	return true
