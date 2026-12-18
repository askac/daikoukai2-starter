@tool
extends StyleBox

const WOOD := Color("#432819")
const BRASS := Color("#c2914d")
const GOLD := Color("#ffe3a0")

@export var studs := false


func _draw(canvas_item: RID, rect: Rect2) -> void:
	# Nested bevels keep the gold edges one logical pixel wide on short labels.
	RenderingServer.canvas_item_add_rect(canvas_item, rect, WOOD)
	RenderingServer.canvas_item_add_rect(canvas_item, rect.grow(-1), BRASS)
	var face := rect.grow(-2)
	var top := face.position
	var bottom := face.end
	var vertices := PackedVector2Array([top, Vector2(bottom.x, top.y), bottom, Vector2(top.x, bottom.y)])
	var light := Color("#304969")
	var dark := Color("#0b2038")
	RenderingServer.canvas_item_add_polygon(canvas_item, vertices, PackedColorArray([light, light, dark, dark]))
	RenderingServer.canvas_item_add_line(canvas_item, top, Vector2(bottom.x, top.y), GOLD)
	if studs:
		for x in [top.x + 7, bottom.x - 7]:
			var center := Vector2(x, face.get_center().y)
			var wing := Vector2(4, 0)
			var tip := Vector2(0, 6)
			var star := PackedVector2Array([center - tip, center + wing, center + tip, center - wing])
			RenderingServer.canvas_item_add_polygon(canvas_item, star, PackedColorArray([GOLD, BRASS, GOLD, BRASS]))
			RenderingServer.canvas_item_add_circle(canvas_item, center, 1.6, Color("#205c68"))
