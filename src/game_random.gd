extends RefCounted

var state: int


func _init(seed_value: int) -> void:
	state = seed_value & 0xffffffff


static func service_seed(story: Dictionary) -> int:
	return int(story.scenario_seed) if story.has("scenario_seed") else randi()


# MAIN 0x9226 and 0x9258. A zero limit leaves the generator untouched.
func below(limit: int) -> int:
	if limit == 0:
		return 0
	state = (state * 0x41c64e6d + 0x3039) & 0xffffffff
	return ((state >> 16) & 0x7fff) % limit
