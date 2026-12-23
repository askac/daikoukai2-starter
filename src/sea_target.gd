extends Control

# MAIN 0x197F1 and 0x35584. The cursor covers the whole hull, so a
# 24-cell chart has 23 legal cursor origins along each axis.
signal closed(accepted: bool, point: Vector2i)

var window: Rect2i
var cell: Vector2i
var tile: int
var hull: int
var step_time: float
var repeat_left := 0.0
var axis := Vector2i.ZERO


func _ready() -> void:
	%PointConfirm.pressed.connect(_finish.bind(true))
	%PointCancel.pressed.connect(_finish.bind(false))
	set_physics_process(false)


func begin(area: Rect2i, here: Vector2i, side: int, width: int, interval: float) -> void:
	window = area
	tile = side
	hull = width
	step_time = interval
	axis = Vector2i.ZERO
	repeat_left = 0.0
	get_viewport().gui_release_focus()
	show()
	_select(here - window.position)
	set_physics_process(true)


func _finish(accepted: bool) -> void:
	set_physics_process(false)
	hide()
	closed.emit(accepted, cell + window.position)


func _select(value: Vector2i) -> void:
	var count := window.size - Vector2i.ONE * (hull - 1)
	cell = Vector2i(posmod(value.x, count.x), posmod(value.y, count.y))
	var point := cell + window.position
	%PointCoordinates.text = "%d, %d" % [point.x, point.y]
	queue_redraw()


func _step(direction: Vector2i) -> void:
	axis = direction
	repeat_left = step_time
	_select(cell + direction)


func _physics_process(delta: float) -> void:
	var direction := Vector2i(Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down").round())
	repeat_left = maxf(0.0, repeat_left - delta)
	if direction == Vector2i.ZERO:
		axis = direction
	elif direction != axis or repeat_left == 0.0:
		_step(direction)


func handle_action(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_finish(false)
	elif event.is_action_pressed("ui_accept"):
		_finish(true)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_0, KEY_KP_0: _finish(false)
			KEY_8, KEY_KP_8: _step(Vector2i.UP)
			KEY_2, KEY_KP_2: _step(Vector2i.DOWN)
			KEY_4, KEY_KP_4: _step(Vector2i.LEFT)
			KEY_6, KEY_KP_6: _step(Vector2i.RIGHT)
	elif event is InputEventAction and event.pressed:
		match event.action:
			"ui_up": _step(Vector2i.UP)
			"ui_down": _step(Vector2i.DOWN)
			"ui_left": _step(Vector2i.LEFT)
			"ui_right": _step(Vector2i.RIGHT)


func _map() -> Rect2:
	var extent := Vector2(window.size * tile)
	return Rect2(((size - extent) * 0.5).floor(), extent)


func _gui_input(event: InputEvent) -> void:
	if not event is InputEventMouse:
		return
	var area := _map()
	var inside := area.has_point(event.position)
	if inside:
		# 0x1968D subtracts one cell before signed division.
		var point := Vector2i((event.position - area.position) / tile - Vector2.ONE)
		_select(point.clamp(Vector2i.ZERO, window.size - Vector2i.ONE * hull))
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_finish(inside)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_finish(false)
	accept_event()


func _draw() -> void:
	if not visible:
		return
	var area := _map()
	var shade := Color("#0c1825e8")
	var gold := Color("#f6cc78")
	for rect in [Rect2(0, 0, area.position.x, size.y), Rect2(area.end.x, 0, size.x - area.end.x, size.y),
			Rect2(area.position.x, 0, area.size.x, area.position.y),
			Rect2(area.position.x, area.end.y, area.size.x, size.y - area.end.y)]:
		draw_rect(rect, shade)
	draw_rect(area.grow(2), gold, false, 1.0)
	var cursor := Rect2(area.position + Vector2(cell * tile), Vector2.ONE * (hull * tile))
	draw_rect(cursor, Color("#162137"), false, 4.0)
	draw_rect(cursor, gold, false, 2.0)
	for corner in [cursor.position, cursor.end, Vector2(cursor.position.x, cursor.end.y), Vector2(cursor.end.x, cursor.position.y)]:
		draw_circle(corner, 2.5, Color.WHITE)
