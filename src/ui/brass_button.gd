@tool
extends StyleBox

enum State { NORMAL, HOVER, PRESSED, DISABLED, FOCUS }

const INK := Color("#28150d")
const GOLD := Color("#ffe3a0")
const BRASS := Color("#c28c44")
const ENAMEL := [Color("#25495a"), Color("#356d75"), Color("#853d27"), Color("#414242")]
const SHADE := [Color("#102634"), Color("#173848"), Color("#461e18"), Color("#292e30")]

@export var state := State.NORMAL


func _init() -> void:
	# Keep the same text area in every state, including compact ledger commands.
	content_margin_left = 7
	content_margin_right = 7
	content_margin_top = 2
	content_margin_bottom = 2


func _band(canvas: RID, rect: Rect2, top: Color, bottom: Color) -> void:
	var a := rect.position
	var b := rect.end
	var corners := PackedVector2Array([a, Vector2(b.x, a.y), b, Vector2(a.x, b.y)])
	RenderingServer.canvas_item_add_polygon(canvas, corners, PackedColorArray([top, top, bottom, bottom]))


func _draw(canvas: RID, rect: Rect2) -> void:
	if rect.size.x < 8 or rect.size.y < 8:
		return
	var focused := state == State.FOCUS
	var muted := state == State.DISABLED
	var metal := Color("#837767") if muted else BRASS
	var gleam := Color("#b4aca0") if muted else GOLD
	if focused:
		# Keep the selection inside the button so it cannot bridge adjacent fields.
		RenderingServer.canvas_item_add_rect(canvas, rect.grow(-2), Color("#ffb32e30"))
		for side in [rect.position.y + 1, rect.end.y - 3]:
			RenderingServer.canvas_item_add_rect(canvas, Rect2(rect.position.x + 1, side, rect.size.x - 2, 2), Color("#ffcc53"))
		for side in [rect.position.x + 1, rect.end.x - 3]:
			RenderingServer.canvas_item_add_rect(canvas, Rect2(side, rect.position.y + 1, 2, rect.size.y - 2), Color("#ffcc53"))
			var stud := Vector2(side + 1, rect.get_center().y)
			var tip := Vector2(0, 5)
			var wing := Vector2(2, 0)
			RenderingServer.canvas_item_add_polygon(canvas, PackedVector2Array([stud - tip, stud + wing, stud + tip, stud - wing]),
					PackedColorArray([GOLD, BRASS, GOLD, BRASS]))
	else:
		RenderingServer.canvas_item_add_rect(canvas, rect, INK)
		_band(canvas, rect.grow(-1), metal.lightened(0.28), metal.darkened(0.34))
		RenderingServer.canvas_item_add_rect(canvas, rect.grow(-2), INK)
		_band(canvas, rect.grow(-3), ENAMEL[state], SHADE[state])
	# Mirror the corner mounts and their inset rivets around the label.
	for direction in [Vector2.ONE, Vector2(-1, 1), Vector2(-1, -1), Vector2(1, -1)]:
		var corner: Vector2 = rect.get_center() - direction * (rect.size / 2 - Vector2.ONE)
		var points := PackedVector2Array([corner, corner + direction * Vector2(8, 0),
				corner + direction * Vector2(4, 4), corner + direction * Vector2(0, 8)])
		RenderingServer.canvas_item_add_polygon(canvas, points, PackedColorArray([gleam, metal, metal.darkened(0.5), metal]))
		RenderingServer.canvas_item_add_circle(canvas, corner + direction * 2.6, 1.0, gleam)
