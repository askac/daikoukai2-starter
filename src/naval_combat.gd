extends RefCounted

const GameRandom := preload("res://src/game_random.gd")
# MAIN DS:0872 and DS:0882, indexed by the ship slot's three-bit gun type.
const RANGES := [0, 3, 2, 2, 5, 5, 2, 5]
const GUN_POWER := [0, 20, 14, 10, 10, 4, 4, 20]
# MAIN 0x12885 and 0x128ED select hull, drive and turning damage bits.
const HIT_MASK := [1, 1, 1, 1, 2, 2, 2, 2, 4, 4, 4, 4, 3, 3, 5, 5, 6, 6, 7]
const HEAVY_MASK := [3, 3, 5, 5, 6, 6, 7]
var random: GameRandom


func _init(seed_value: int) -> void:
	random = GameRandom.new(seed_value)


@warning_ignore_start("integer_division")
# MAIN 0x116D4 uses offset columns on a hexagonal battle grid.
static func distance(a: Vector2i, b: Vector2i) -> int:
	var dx := absi(a.x - b.x)
	var dy := absi(2 * (a.y - b.y) + (a.x & 1) - (b.x & 1))
	return (dx + maxi(dx, dy)) / 2


# MAIN 0x11984 checks broadside arcs in doubled vertical coordinates.
static func can_fire(ship: Dictionary, origin: Vector2i, target: Vector2i, facing: int) -> bool:
	var tiles := distance(origin, target)
	if tiles < 2 or tiles > RANGES[int(ship.gun_type)] or facing < 0 or facing >= 6:
		return false
	if ship.ammo <= 0 or ship.guns <= 0 or ship.crew <= 0 or ship.hull <= 0:
		return false
	var dx := origin.x - target.x
	var dy := 2 * (origin.y - target.y) + (origin.x & 1) - (target.x & 1)
	if facing % 3 == 0:
		return absi(dy) <= absi(dx)
	return absi(dy) >= absi(dx) and (dx * dy >= 0 if facing % 3 == 1 else dx * dy <= 0)


# MAIN 0x11B57 computes damage at the supplied range. 0x12838 resolves the hit.
func fire(ship: Dictionary, target: Dictionary, origin: Vector2i, destination: Vector2i, facing: int) -> bool:
	if not can_fire(ship, origin, destination, facing) or target.crew <= 0 or target.hull <= 0:
		return false
	var guns := mini(int(ship.guns) >> 1, (int(ship.crew) * int(ship.fighting_percent) / 100) >> 1)
	var range_factor := 12 - distance(origin, destination) # MAIN 0x13381, ranges 2..5.
	var power := guns * range_factor * int(GUN_POWER[int(ship.gun_type)]) / 10
	var scale := 20 if ship.gunnery else 40
	var aim := (int(ship.leadership) >> 1) + int(ship.leadership) * int(ship.combat_level) / 100
	var hit := aim * ((power + scale - 1) / scale) / 100
	hit = hit * (50 + random.below(int(ship.strength) >> 1)) / 100
	hit = clampi(hit, 1, 50 + random.below(int(ship.captain_level) >> 1))
	var mask := 0
	if hit >= 10 or random.below(5) == 0:
		mask = HIT_MASK[random.below(HIT_MASK.size())]
	if hit >= 20:
		mask = HEAVY_MASK[random.below(HEAVY_MASK.size())]
	if hit >= 40:
		mask = 7
	target.hull = mini(maxi(0, int(target.hull) - hit), target.max_hull)
	target.crew = maxi(0, int(target.crew) - (hit >> 1) - random.below(3))
	if mask & 1:
		target.max_hull = maxi(int(target.design_hull) >> 2, int(target.max_hull) - 1)
	if mask & 2:
		target.drive = maxi(0, int(target.drive) - (hit >> 1) - random.below(3))
	if mask & 4:
		target.turning = maxi(0, int(target.turning) - (hit >> 1) - random.below(3))
	ship.ammo -= 1
	return true


func _boarding_loss(ship: Dictionary) -> int:
	var men := (int(ship.crew) + random.below(10)) * int(ship.fighting_percent) / 100
	var attack := int(ship.boarding_power) * men / 100
	return clampi(attack * (50 + random.below(int(ship.strength) >> 1)) / 100, 1, 50)


# MAIN 0x12A22 applies the first loss before calculating the counterattack.
func board(ship: Dictionary, target: Dictionary, tiles: int) -> bool:
	if tiles != 1 or mini(ship.crew, target.crew) <= 0 or mini(ship.hull, target.hull) <= 0:
		return false
	target.crew = maxi(0, int(target.crew) - _boarding_loss(ship))
	ship.crew = maxi(0, int(ship.crew) - _boarding_loss(target))
	return true
@warning_ignore_restore("integer_division")
