extends Control

const Voyage := preload("res://src/voyage.gd")
const Maps := Voyage.Cartography
const Shore := preload("res://src/shore.gd")
var ocean := Voyage.new()
var dimensions := Vector2i.ZERO
var texture: ImageTexture
var location := Vector2.ZERO
var known_ports: Array[Vector2] = []
var known_villages: Array[Vector2] = []
@onready var session := get_node("/root/GameSession")


func load_chart(port_id: String) -> bool:
	if not ocean.load_world():
		return false
	dimensions = ocean.dimensions
	var coast := Image.load_from_file(Voyage.DIRECTORY + "coast.png")
	if not coast or coast.get_size() != dimensions:
		return false
	var story: Dictionary = session.story
	var current_port := ocean.harbor(port_id)
	if story.has("voyage"):
		location = Vector2(story.voyage.x, story.voyage.y)
		%Location.text = %Location.get_meta("at_sea") % [location.x, location.y]
	elif not current_port.is_empty():
		location = Vector2(current_port.position[0], current_port.position[1])
		var name_value: String = story.get("port_names", {}).get(str(int(current_port.id)), current_port.name)
		%Location.text = "%s   (%d, %d)" % [name_value, location.x, location.y]
	else:
		return false
	%Location.text += %Location.get_meta("coverage") % [mini(Maps.total(story), Maps.COMPLETE),
			Maps.COMPLETE, Maps.pending(story)]
	texture = ImageTexture.create_from_image(coast)
	known_ports.clear()
	for city: Dictionary in ocean.world.ports:
		if Voyage.Market.flags(story, city) & Voyage.PORT_ON_CHART:
			known_ports.append(Vector2(city.position[0], city.position[1]))
	known_villages.clear()
	var sites := Shore.villages(story)
	for point: Vector2i in sites:
		if Shore.flags(story, sites[point]) & Shore.CHARTED:
			known_villages.append(Vector2(point))
	queue_redraw()
	return true


func _ready() -> void:
	%Back.pressed.connect(_back)
	%Back.grab_focus()
	if not load_chart(session.port.port_id if session.port else ""):
		%Location.text = %Location.get_meta("materials")


func _back() -> void:
	get_tree().change_scene_to_file("res://src/sailing.tscn" if session.story.has("voyage") else "res://src/port.tscn")


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("port_context"):
		get_viewport().set_input_as_handled()
		_back()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#10243a"))
	if not texture:
		return
	var available := size - Vector2(16, %Bar.size.y + 16)
	var scale_factor := minf(available.x / dimensions.x, available.y / dimensions.y)
	var extent := Vector2(dimensions) * scale_factor
	var origin := Vector2((size.x - extent.x) / 2, %Bar.size.y + (size.y - %Bar.size.y - extent.y) / 2)
	var bounds := Rect2(origin, extent)
	draw_texture_rect(texture, bounds, false)
	var story: Dictionary = session.story
	if not Maps.finished(story):
		var unit := Vector2.ONE * Maps.SECTOR * scale_factor
		var initial := Maps.INITIAL
		var surveyed := Color("#56ded732")
		draw_rect(Rect2(origin + Vector2(initial.position) * unit, Vector2(initial.size) * unit), surveyed)
		if story.has("cartography"):
			var cells: Array = story.cartography.cells
			for i in cells.size():
				var corner := origin + Vector2(Maps.point(cells[i])) * unit
				draw_rect(Rect2(corner, unit), surveyed if i < story.cartography.reported else Color("#ffbf5666"))
	else:
		draw_rect(bounds, Color("#56ded732"))
	draw_rect(bounds.grow(2), Color("#b7975f"), false, 1.0)
	for point in known_ports:
		draw_circle(origin + point * scale_factor, 1.75, Color("#e9bb73"))
	for point in known_villages:
		draw_circle(origin + point * scale_factor, 1.5, Color("#8ed8c4"))
	var mark := origin + location * scale_factor
	draw_circle(mark, 4, Color.BLACK)
	draw_circle(mark, 2.5, Color.WHITE)
