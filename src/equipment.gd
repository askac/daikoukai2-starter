extends RefCounted

const PACK_SLOTS := 20 # MAIN 0x17042 counts the carried items.
const LEGACY_FLAGS := {1: "weapon_flags", 16: "armor_flags"}


static func category(kind: int) -> String:
	if kind < 4:
		return "weapon"
	if kind < 6:
		return "secondary" # Types 4 and 5 share a slot and are absent from the material snapshot.
	return "armor" if kind == 6 else ""


static func carried(story: Dictionary) -> Array[int]:
	var ids: Array[int] = []
	for i in PACK_SLOTS:
		var id := int(story.get("backpack_slot_%d" % i, -1))
		if id not in [-1, 255]:
			ids.append(id)
	return ids


static func remove_first(story: Dictionary, id: int) -> bool:
	for slot in PACK_SLOTS:
		var key := "backpack_slot_%d" % slot
		if story.get(key, -1) == id:
			story[key] = 255
			return true
	return false


static func equipped(story: Dictionary, items: Array) -> Dictionary:
	if story.has("equipment"):
		return story.equipment.duplicate()
	var selected := {}
	for id in carried(story):
		if LEGACY_FLAGS.has(id) and int(story.get(LEGACY_FLAGS[id], 0)) & 16 and id < items.size():
			selected[category(int(items[id].kind))] = id
	return selected


# MAIN 0x2DB60 toggles equipped state; 0x2DC1B..0x2DC75 permits one per group.
static func toggle(selected: Dictionary, id: int, items: Array) -> bool:
	if id < 0 or id >= items.size():
		return false
	var group := category(int(items[id].kind))
	if group.is_empty():
		return false
	if selected.get(group, -1) == id:
		selected.erase(group)
	else:
		selected[group] = id
	return true


static func valid(story: Dictionary, items: Array) -> bool:
	if not story.equipment is Dictionary:
		return false
	var ids := carried(story)
	for key in story.equipment:
		var id = story.equipment[key]
		if (typeof(id) not in [TYPE_INT, TYPE_FLOAT] or id != floor(id) or int(id) not in ids
				or id < 0 or id >= items.size() or key != category(int(items[int(id)].kind)) or key == ""):
			return false
	return true
