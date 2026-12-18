extends Control

signal impact
signal entered
signal completed

const Duel := preload("res://src/duel.gd")
# MAIN 0x15461 moves the stage by one eight-pixel column per 20 points.
const COLUMN := 8
const BALANCE_STEP := 20
@export_range(0.01, 0.1, 0.001) var tick_seconds := 1.0 / 30.0

var motion: Dictionary
var stage: Array[Texture2D] = []
var fighters := []
var frames := []
var frame := 0
var elapsed := 0.0
var shift := 0
var entering := false
var first_update := false
var playing: bool:
	get: return not frames.is_empty()


func _ready() -> void:
	set_process(false)
	visibility_changed.connect(_visibility_changed)


func _visibility_changed() -> void:
	if not is_visible_in_tree():
		frames.clear()
		entering = false
		set_process(false)


func _load_stage(directory: String, at_sea: bool) -> void:
	stage.clear()
	for part in (["deck", "deck-left", "deck-right"] if at_sea else ["port"]):
		var path := directory + "duel/%s.png" % part
		if not FileAccess.file_exists(path):
			stage.clear() # Older combat imports only contain the fighters.
			return
		var image := Image.load_from_file(path)
		if not image:
			stage.clear()
			return
		stage.append(ImageTexture.create_from_image(image))


func prepare(directory: String, catalog: Dictionary, player_id: int, duel: Duel, at_sea: bool) -> bool:
	if not catalog.get("duel_animation") is Dictionary:
		push_error("Rebuild the combat artwork with tools/import_combat.py.")
		return false
	motion = catalog.duel_animation
	custom_minimum_size = Vector2(motion.size[0], motion.size[1])
	_load_stage(directory, at_sea)
	frames.clear()
	set_process(false)
	fighters.clear()
	for group in ["IAP%d" % (player_id + 1), "IAE1"]:
		var side := fighters.size()
		var kind := int(duel.fighters[side].weapon_kind)
		var poses: Array = catalog.poses.get(group, [])
		if (kind < 0 or kind >= motion.variants or poses.size() != (motion.actions.size() + 1) * (motion.variants + 1)):
			return false
		var image := Image.load_from_file(directory + "duel/%s.png" % group)
		if not image:
			return false
		fighters.append({"atlas": ImageTexture.create_from_image(image), "poses": poses,
				"overlay": kind + 1, "action": 0})
	shift = _stage_shift(duel.balance)
	_approach()
	return true


func _stage_shift(balance: int) -> int:
	return (floori(float(Duel.MAX_BALANCE - balance) / BALANCE_STEP) - floori(float(Duel.EVEN) / BALANCE_STEP)) * COLUMN


func _approach() -> void:
	# MAIN 0x15BD6 draws each half separately. The more distant fighter
	# walks alone until both have the same distance to the meeting point.
	var right := int(motion.size[0]) >> 1
	var left := -right
	var player := 0
	var opponent := 0
	while left < shift and right > shift:
		var pair := [Vector3i(right + COLUMN, 0, player), Vector3i(left - COLUMN, 0, opponent)]
		frames.append({"pair": pair, "shift": 0, "ticks": motion.pose_ticks})
		var difference := (right - shift) - (shift - left)
		if difference >= 0:
			right -= COLUMN
			player ^= 1
		if difference <= 0:
			left += COLUMN
			opponent ^= 1
	frames.append({"pair": [Vector3i(0, 0, player), Vector3i(0, 0, opponent)], "shift": shift, "ticks": motion.pose_ticks})
	_stance(motion.pose_ticks)
	_start(true)


func _stance(last_ticks: int) -> void:
	# 0x15CA9 and 0x168F0 use the same poses with a different final hold.
	for step in 3:
		var pose := step % 2
		var pair := [Vector3i(-COLUMN, 0, pose), Vector3i(COLUMN, 0, pose)]
		frames.append({"pair": pair, "shift": shift, "ticks": last_ticks if step == 2 else motion.pose_ticks})


func play(duel: Duel, attacker: int, hit: bool) -> void:
	var defender := 1 - attacker
	for side in fighters.size():
		var move := int(duel.previous[side])
		fighters[side].action = move + (motion.actions.size() >> 1 if side == defender else 0)
	# MAIN 0x16091 draws both actors on one clock. A hit replaces the
	# defender's fourth frame and branches to the recoil sequence.
	var actions: Array = motion.actions
	for step in actions.front().size():
		var pair := []
		for side in fighters.size():
			var pose: Array = actions[fighters[side].action][step]
			var x := int(pose[1]) * (1 if side == 0 else -1)
			pair.append(Vector3i(x, 0, int(pose[0])))
		if hit and step == motion.impact:
			pair[defender] = Vector3i(pair[defender].x, motion.lift, 2)
		frames.append({"pair": pair, "shift": shift, "ticks": motion.move_ticks})
		if hit and step == motion.impact:
			_recoil(duel, attacker, pair)
			break
	# 0x168DF skips the timeout sequence even on a decisive last move.
	if duel.turn == Duel.LIMIT and duel.balance not in [0, Duel.MAX_BALANCE]:
		_stance(Duel.LIMIT)
	_start(false)


func _start(entry: bool) -> void:
	entering = entry
	frame = 0
	elapsed = 0.0
	first_update = true
	set_process(true)
	queue_redraw()


func _recoil(duel: Duel, attacker: int, pair: Array) -> void:
	# MAIN 0x15EC9 and 0x15D89 use the six base poses for recovery,
	# a fall and the winner's two alternating poses.
	var decisive := duel.balance in [0, Duel.MAX_BALANCE]
	var target := _stage_shift(duel.balance)
	var direction := -COLUMN if attacker == 0 else COLUMN
	@warning_ignore("integer_division")
	var steps := int(motion.fall_frames) if decisive else absi(target - shift) / COLUMN
	var defender := 1 - attacker
	for step in steps:
		pair = pair.duplicate()
		pair[attacker].z = step % 2
		var lift := 1 + mini(step, steps - 1 - step) if decisive else step % 2
		pair[defender].y = int(motion.lift) * lift
		frames.append({"pair": pair, "shift": shift + step * direction, "ticks": motion.pose_ticks})
	shift += steps * direction
	pair = pair.duplicate()
	pair[attacker].z = 0
	pair[defender] = Vector3i(pair[defender].x, 0, 3)
	frames.append({"pair": pair, "shift": shift, "ticks": int(motion.pose_ticks) * (1 if decisive else 4)})
	if decisive:
		for step in int(motion.win_frames):
			pair = pair.duplicate()
			pair[attacker].z = 4 + step % 2
			frames.append({"pair": pair, "shift": shift, "ticks": motion.pose_ticks})


func _process(delta: float) -> void:
	# The first delta can include loading the stage before the first draw.
	if first_update:
		first_update = false
		return
	advance(delta)


func advance(delta: float) -> void:
	if not playing:
		return
	# Keep every pose visible for at least one render even on slow frames.
	var duration: float = frames[frame].ticks * tick_seconds
	elapsed += minf(delta, duration)
	if elapsed < duration:
		return
	elapsed -= duration
	frame += 1
	queue_redraw()
	if frame == frames.size():
		set_process(false)
		frames.clear()
		if entering:
			entering = false
			entered.emit()
		else:
			completed.emit()
	elif not entering and frame == motion.impact:
		impact.emit()


func _draw() -> void:
	if fighters.size() != 2:
		return
	var corner := Vector2.ZERO
	if not stage.is_empty():
		corner = ((size - stage[0].get_size()) / 2).floor()
		draw_texture(stage[0], corner)
	var origin := ((size - custom_minimum_size) / 2).floor()
	origin.x += frames[frame].shift if playing else shift
	for side in fighters.size():
		var person: Dictionary = fighters[side]
		# x/y are pixel offsets, z is the pose number in MAIN's move row.
		var pose := Vector3i(-COLUMN if side == 0 else COLUMN, 0, 0)
		if playing:
			pose = frames[frame].pair[side]
		var group := 0
		if pose.z >= motion.idle_count:
			group = (int(person.action) + 1) * (int(motion.variants) + 1)
			pose.z -= int(motion.idle_count)
		for layer in [group, group + int(person.overlay)]:
			var part: Dictionary = person.poses[layer][pose.z]
			var rect: Array = part.rect
			var point := origin + Vector2(part.origin[0] + pose.x, part.origin[1] + pose.y)
			var source := Rect2(rect[0], rect[1], rect[2], rect[3])
			draw_texture_rect_region(person.atlas, Rect2(point, source.size), source)
	# 0x157D2 restores the onlookers in front of the moving fighters.
	if stage.size() == 3:
		draw_texture(stage[1], corner)
		draw_texture(stage[2], corner + Vector2(stage[0].get_width() - stage[2].get_width(), 0))
