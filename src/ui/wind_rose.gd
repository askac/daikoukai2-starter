@tool
extends Control

const BRASS := Color("#b58246")
const GOLD := Color("#f0cb84")
const ENAMEL := Color("#132f3b")
const TICKS := 8

@export var needle_color := GOLD

var direction := Vector2.ZERO


func show_bearing(heading: Vector2i) -> void:
	var next := Vector2(heading).normalized()
	if direction != next:
		direction = next
		queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	var radius := minf(size.x, size.y) * 0.46
	if radius < 1.0:
		return

	draw_circle(center + Vector2(0, 0.7), radius, Color("#35201863"), true, -1.0, true)
	draw_circle(center, radius, Color("#473020"), true, -1.0, true)
	draw_circle(center, radius * 0.95, BRASS, true, -1.0, true)
	draw_arc(center, radius * 0.91, deg_to_rad(193), deg_to_rad(332), 24, GOLD, 0.8, true)
	draw_circle(center, radius * 0.83, ENAMEL, true, -1.0, true)

	for tick in TICKS:
		var ray := Vector2.UP.rotated(tick * TAU / TICKS)
		draw_line(center + ray * radius * (0.60 if tick == 0 else 0.71), center + ray * radius * 0.79,
				GOLD if tick == 0 else Color("#9c805c"), 0.85, true)

	if not direction.is_zero_approx():
		_draw_needle(center, radius)
	draw_circle(center, radius * 0.11, Color("#392719"), true, -1.0, true)
	draw_circle(center, radius * 0.085, GOLD, true, -1.0, true)


func _draw_needle(center: Vector2, radius: float) -> void:
	var tip := center + direction * radius * 0.78
	var tail := center - direction * radius * 0.38
	var wing := direction.orthogonal() * radius * 0.25
	var left := center - wing
	var right := center + wing
	draw_colored_polygon(PackedVector2Array([left, tail, right]), Color("#764e33"))
	draw_colored_polygon(PackedVector2Array([tip, left, center]), needle_color.lightened(0.38))
	draw_colored_polygon(PackedVector2Array([tip, center, right]), needle_color)
