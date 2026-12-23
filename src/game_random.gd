extends RefCounted

var state: int


func _init(seed_value: int) -> void:
	state = seed_value & 0xffffffff


static func service_seed(story: Dictionary) -> int:
	return int(story.scenario_seed) if story.has("scenario_seed") else randi()


# Port visits and services use the same stream, including rejected draws.
static func service_roll(story: Dictionary, limit: int) -> int:
	if limit == 0:
		return 0
	var generator = new(service_seed(story))
	var value: int = generator.below(limit)
	story.scenario_seed = generator.state
	return value


# MAIN 0x9226 and 0x9258. A zero limit leaves the generator untouched.
func below(limit: int) -> int:
	if limit == 0:
		return 0
	state = (state * 0x41c64e6d + 0x3039) & 0xffffffff
	return ((state >> 16) & 0x7fff) % limit
