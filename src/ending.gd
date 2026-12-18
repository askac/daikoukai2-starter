extends Control

const Language := preload("res://src/game_language.gd")
@onready var session := get_node("/root/GameSession")
var route: int
var pages: Array = []
var page := -1
var textures := {}
var backdrop: Texture2D
var animation: Array = []
var elapsed := 0.0
var saved := false


func _ready() -> void:
	route = int(session.story.completed_route)
	$Next.pressed.connect(advance)
	$Next.grab_focus()
	var path: String = session.MEDIA + "end-%d.json" % route
	if not FileAccess.file_exists(path):
		$Next.text = $Next.get_meta("back")
		$Text.text = $Text.get_meta("missing_materials")
		return
	var data = Language.read(path)
	if not data is Dictionary or not data.has("animations"):
		$Next.text = $Next.get_meta("back")
		$Text.text = $Text.get_meta("invalid_sequence")
		return
	var opening: Dictionary = Language.read(session.opening_directory(session.route) + "opening.json")
	var person: Dictionary = session.story.get("people", {}).get(str(route), {})
	var given: String = person.get("name", opening.given_name)
	var surname: String = person.get("surname", opening.surname)
	var speakers := {}
	for i in data.dialogue.size():
		var line: String = data.dialogue[i].replace("{given}", given).replace("{surname}", surname)
		var cue := {"art": _frame(56), "text": line, "at": Vector2.ZERO}
		if i < data.speakers.size():
			var speaker := int(data.speakers[i])
			var upper := speaker > 0
			speakers[upper] = session.MEDIA + "face-%d.png" % (absi(speaker) - 1)
			cue.faces = speakers.duplicate()
			cue.upper = upper
		pages.append(cue)
	for i in data.memories.size():
		var memory: Array = data.memories[i]
		var art := "res://assets/generated/scenarios/programs/SNR%d/%d.png" % [int(memory[0]), int(memory[1])]
		pages.append({"art": _frame(7), "at": Vector2(0, 30), "inset": art, "position": Vector2(208, 100), "memory": true, "seconds": 3.0})
		pages.append({"art": _frame(7), "at": Vector2(0, 30), "text": "\n".join(data.recap[i]).strip_edges(), "recap": true})
	for i in 6:
		pages.append({"art": _frame(int(data.backdrop)), "at": Vector2.ZERO if route == 3 else Vector2(0, 30),
				"inset": _frame(i), "position": Vector2(392, 50), "gallery": true, "seconds": 4.0})
	for id in [54, 55]:
		pages.append({"art": _frame(id), "at": Vector2(200, 32), "seconds": 5.0})
	pages.append({"art": _frame(57), "at": Vector2(216, 80), "inset": _frame(58), "position": Vector2(184, 200)})
	for layer in data.animations:
		var frames: Array = []
		for id in layer.frames:
			frames.append(_texture(_frame(int(id))))
		animation.append({"frames": frames, "at": Vector2(layer.position[0], layer.position[1])})
	advance()


func _frame(id: int) -> String:
	return session.MEDIA + "end-%d-%d.png" % [route, id]


func _texture(path: String) -> Texture2D:
	if not textures.has(path):
		textures[path] = preload("res://src/opening.gd").texture(path)
	return textures[path]


func advance() -> void:
	if not saved:
		saved = session.save_to(session.ending_save_path)
		if not saved:
			$Text.text = $Text.get_meta("save_failed")
			return
		if not pages.is_empty():
			session.play_music(0)
	page += 1
	if page == pages.size():
		session.stop_music()
		get_tree().change_scene_to_file("res://src/sailing.tscn" if session.story.has("voyage") else "res://src/port.tscn")
		return
	var current: Dictionary = pages[page]
	backdrop = _texture(current.art)
	$Text.text = current.get("text", "")
	$Text.visible_ratio = 0.0 if current.has("recap") else 1.0
	$Text.position = Vector2(192, 32) if current.get("upper", false) else Vector2(248, 192)
	$Text.size = Vector2(200, 112)
	if not current.has("faces"):
		$Text.position = Vector2(208, 100) if current.has("recap") else Vector2(176, 228)
		$Text.size = Vector2(392, 226) if current.has("recap") else Vector2(300, 140)
	$Text.position += _composition_origin()
	if current.has("memory") and (page == 0 or not pages[page - 1].has("recap")):
		session.play_music(1)
	elapsed = 0
	queue_redraw()


func _process(delta: float) -> void:
	if page < 0 or page >= pages.size():
		return
	var previous := int(elapsed * 4)
	elapsed += delta
	var current: Dictionary = pages[page]
	var seconds := float(current.get("seconds", 0.0))
	if current.has("recap"):
		seconds = $Text.get_total_character_count() / 20.0 + 2.0
	if seconds > 0.0 and elapsed >= seconds:
		advance()
		return
	if current.has("recap"):
		$Text.visible_characters = mini($Text.get_total_character_count(), int(elapsed * 20))
	if current.has("gallery") and previous != int(elapsed * 4):
		queue_redraw()


func _composition_origin() -> Vector2:
	return ((size - Vector2(get_window().content_scale_size)) / 2).floor()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color.BLACK)
	if not backdrop or page >= pages.size():
		return
	draw_set_transform(_composition_origin())
	var current: Dictionary = pages[page]
	draw_texture(backdrop, current.at)
	if current.has("inset"):
		var inset := _texture(current.inset)
		if inset:
			draw_texture(inset, current.position)
	for upper in current.get("faces", {}):
		var position := Vector2(120, 32) if upper else Vector2(176, 192)
		draw_rect(Rect2(position - Vector2(12, 12), Vector2(308, 140)), Color("292024"))
		var face := _texture(current.faces[upper])
		if face:
			draw_texture(face, position)
	if current.has("gallery"):
		for layer in animation:
			var sprite: Texture2D = layer.frames[int(elapsed * 4) % layer.frames.size()]
			if sprite:
				draw_texture(sprite, layer.at)
