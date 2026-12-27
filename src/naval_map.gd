extends Control

const Deployment := preload("res://src/naval_deployment.gd")
const Art := preload("res://src/ui/sailing_ship_art.gd")
const Opening := preload("res://src/opening.gd")
const Turn := preload("res://src/naval_turn.gd")
const Voyage := preload("res://src/voyage.gd")
const SIDE_COLORS := [Color.LIGHT_SKY_BLUE, Color.CORAL, Color.LIGHT_GREEN, Color.GOLD]
const WATER := Color("#143d60")
const LAND := Color("#788668")
@export var contact_panel: NodePath
@onready var terrain_atlas := Opening.texture("res://assets/generated/combat/naval/terrain.png")
@onready var ship_atlas := Opening.texture(Art.ATLAS)
@onready var frame_size := Art.frame_size(ship_atlas, Voyage.HEADINGS.size())


func _draw() -> void:
	var plan: Dictionary = get_node(contact_panel).plan
	var tactics = %Tactics
	var turn = tactics.turn if tactics.visible else null
	if turn:
		plan = turn.plan
	if plan.is_empty():
		return
	var area := _map_area(plan, turn)
	var layout := _map_layout(area)
	var extent := Vector2(area.size) + Vector2(0, 0.5)
	var unit := layout.x.x
	var origin := layout.origin
	var bounds := Rect2(layout * Vector2(area.position), extent * unit)
	draw_rect(bounds, WATER)
	# MAIN 0x10430..0x10551 splits odd columns into two half-height blits.
	# The complete terrain is aligned by row, with the next row's top half
	# below the board. Only ship centers and selections are staggered.
	var side := terrain_atlas.get_width() if terrain_atlas else 0
	for y in range(area.position.y, area.end.y + 1):
		var row := mini(y, Deployment.SIZE.y - 1) * Deployment.SIZE.x
		var extent_y := 0.5 if y == area.end.y else 1.0
		for x in range(area.position.x, area.end.x):
			var tile: int = plan.terrain[row + x]
			var cell_rect := Rect2(origin + Vector2(x, y) * unit, Vector2(1.0, extent_y) * unit)
			var frame := tile & Deployment.TERRAIN_MASK
			if side > 0 and (frame + 1) * side <= terrain_atlas.get_height():
				draw_texture_rect_region(terrain_atlas, cell_rect, Rect2(0, frame * side, side, side * extent_y))
			elif tile & 0x80:
				draw_rect(cell_rect, LAND)
			else:
				draw_rect(cell_rect, WATER.lightened(0.025 if (x + y) & 1 else 0.0))
	if turn and tactics.phase in [tactics.Phase.ROUTE, tactics.Phase.CONFIRM_MOVE]:
		for cell: Vector2i in tactics.highlights:
			if not area.has_point(cell):
				continue
			var pos := Vector2(cell.x, cell.y + (cell.x & 1) * 0.5) * unit
			draw_rect(Rect2(origin + pos, Vector2.ONE * unit), Color("#428677"))
		var route := PackedVector2Array()
		for step in turn.path:
			var cell: Vector2i = step.cell
			route.append(origin + Vector2(cell.x + 0.5, cell.y + 0.5 + (cell.x & 1) * 0.5) * unit)
		if route.size() > 1:
			draw_polyline(route, Color.WHITE, 2)
	for ship in plan.ships:
		if ship.get("withdrawn", false) or ship.get("hull", 1) <= 0:
			continue
		var cell: Vector2i = ship.cell
		if not area.has_point(cell):
			continue
		var center := origin + Vector2(cell.x + 0.5, cell.y + 0.5 + (cell.x & 1) * 0.5) * unit
		var radius := unit * (0.65 if ship.flagship else 0.44)
		var side_color: Color = SIDE_COLORS[ship.side] if ship.crew > 0 else Color.GRAY
		if turn and ship == turn.actor:
			draw_arc(center, radius + 2, 0, TAU, 20, Color.WHITE, 1.5, true)
		var neighbor := Turn.neighbor(cell, int(ship.facing))
		var step := Vector2(neighbor - cell)
		step.y += float((neighbor.x & 1) - (cell.x & 1)) * 0.5
		var heading := posmod(roundi(Vector2.UP.angle_to(step) / (TAU / Voyage.HEADINGS.size())), Voyage.HEADINGS.size())
		var type_id := int(ship.get("type_id", -1))
		if frame_size > 0 and type_id >= 0 and type_id < Art.FAMILY_BY_TYPE.size():
			var miniature := Vector2.ONE * clampf(unit * (3.0 if ship.flagship else 2.5), 18.0, 55.0)
			draw_circle(center, radius, side_color.darkened(0.2))
			draw_texture_rect_region(ship_atlas, Rect2(center - miniature * Art.ANCHOR, miniature),
					Art.frame(frame_size, type_id, heading, ship.side % 2 == 1))
		else:
			draw_circle(center, radius, side_color)
			draw_line(center, center + step.normalized() * radius, Color.BLACK)
	if turn:
		for cell: Vector2i in tactics.map_choices():
			if not area.has_point(cell):
				continue
			var center := layout * Vector2(cell.x + 0.5, cell.y + 0.5 + (cell.x & 1) * 0.5)
			if tactics.phase == tactics.Phase.ROUTE:
				draw_rect(Rect2(center - Vector2.ONE * unit * 0.5, Vector2.ONE * unit), Color.GOLD, false)
			else:
				draw_arc(center, unit * 0.68, 0.0, TAU, 20, Color.GOLD, 2.0, true)


func _gui_input(event: InputEvent) -> void:
	var tactics = %Tactics
	if not tactics.visible or not tactics.turn:
		return
	var mouse := event as InputEventMouseButton
	if not mouse or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT:
		return
	var area := _map_area(tactics.turn.plan, tactics.turn)
	var layout := _map_layout(area)
	if layout.x.x <= 0.0:
		return
	var point := layout.affine_inverse() * mouse.position
	var column := floori(point.x)
	var cell := Vector2i(column, floori(point.y - (column & 1) * 0.5))
	if area.has_point(cell) and tactics.pick_cell(cell):
		accept_event()


func _map_layout(area: Rect2i) -> Transform2D:
	var extent := Vector2(area.size) + Vector2(0, 0.5)
	var unit := minf(size.x / extent.x, size.y / extent.y)
	var origin := (size - extent * unit) * 0.5 - Vector2(area.position) * unit
	return Transform2D(Vector2(unit, 0), Vector2(0, unit), origin)


func _map_area(plan: Dictionary, turn) -> Rect2i:
	var battlefield := Rect2i(Vector2i.ZERO, Deployment.SIZE)
	if turn:
		var area: Rect2i = turn.battle_window().grow(2)
		for step in turn.path:
			area = area.merge(Rect2i(step.cell, Vector2i.ONE))
		return area.intersection(battlefield)
	if plan.ships.is_empty():
		return battlefield
	var area := Rect2i(plan.ships[0].cell, Vector2i.ONE)
	for ship: Dictionary in plan.ships:
		area = area.expand(ship.cell)
	return area.grow(5).intersection(battlefield)
