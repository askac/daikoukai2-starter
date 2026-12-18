extends RefCounted

enum Family { LATEEN, SQUARE, COG, GALLEON, GALLEY, DHOW, JUNK }

const ATLAS := "res://assets/generated/world/sailing-miniatures.png"
const ANCHOR := Vector2(0.5, 0.65)
const DISPLAY_SIZE := 56
const PENNANT_VARIANTS := 2

# Indexed by the native-world-v1 ship type ID, in the order of the ship-class
# records in the localization snapshot. Related ships share a model.
const FAMILY_BY_TYPE := [
	Family.SQUARE, Family.COG, Family.DHOW, Family.COG, Family.LATEEN,
	Family.LATEEN, Family.SQUARE, Family.SQUARE, Family.COG, Family.GALLEON,
	Family.GALLEON, Family.LATEEN, Family.SQUARE, Family.DHOW, Family.GALLEON,
	Family.GALLEON, Family.GALLEON, Family.JUNK, Family.GALLEY, Family.GALLEY,
	Family.GALLEY, Family.GALLEY, Family.JUNK, Family.JUNK, Family.JUNK,
]


static func frame_size(texture: Texture2D, headings: int) -> int:
	if not texture or texture.get_width() % headings != 0:
		return 0
	@warning_ignore("integer_division")
	var side := texture.get_width() / headings
	return side if texture.get_height() == side * Family.size() * PENNANT_VARIANTS else 0


static func frame(side: int, type_id: int, heading: int, other_fleet: bool) -> Rect2:
	var row: int = FAMILY_BY_TYPE[type_id] * PENNANT_VARIANTS + int(other_fleet)
	return Rect2(Vector2(heading, row) * side, Vector2.ONE * side)
