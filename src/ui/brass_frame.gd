@tool
extends StyleBox

@export var paper_color := Color("#ffeeddcc")
var trim := StyleBoxTexture.new()


func _init() -> void:
	trim.texture = preload("res://src/opening.gd").texture("res://src/ui/brass-frame.png")
	trim.draw_center = false
	trim.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	trim.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
	# Each corner plate fits in a 12-pixel square on the 64-pixel artwork.
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		trim.set_texture_margin(side, 12)


func _draw(canvas_item: RID, rect: Rect2) -> void:
	# Inset the paper to meet the rails, leaving the recessed outer edge clear.
	RenderingServer.canvas_item_add_rect(canvas_item, rect.grow(-3), paper_color)
	trim.draw(canvas_item, rect)
