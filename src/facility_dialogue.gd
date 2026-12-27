extends Control

# Logical pixels measured in the PC-98 port's 384x384 activity area.
const FIELD := Vector2(384, 384)
const PANEL := Vector2(312, 144)
const UPPER := Vector2(8, 8)
const LOWER := Vector2(64, 168)
const INSET := Vector2(16, 16)
const Parts := preload("res://src/portrait_parts.gd")
const FACE := Vector2(Parts.SIZE)
const FRAME := preload("res://src/ui/brass_frame.tres")
const Opening := preload("res://src/opening.gd")
const ART_DIRECTORY := "res://art/rooms/"
const READING_MARGIN := 20.0
const READING_FOOTER := 44.0
const CAPTION_SIZE := 12
const CAPTION_GAP := 4.0
# The brass trim extends beyond the attendant's picture.
const SERVICE_MARGIN := INSET.y - CAPTION_GAP
const LISTENING := Color(0.70, 0.69, 0.67)

var ships: Texture2D
var portraits: Texture2D
var parts: Parts
var ids: Array
var art_ready := false
var rooms := {}
var room_portrait: Texture2D
var backdrops := {}
var previous_scale_mode := -1
var reading_area := Rect2()
var left_slot := -1
var right_slot := -1
var speaker_names := {}
var cast_names := {}
var captions := {}
var facility := ""
var layout := {}
var illustration: Texture2D
var illustration_path := ""
var on_stage := false
var services: Container
@onready var backdrop := get_node_or_null("Backdrop") as TextureRect


func _ready() -> void:
	if backdrop:
		visibility_changed.connect(_update_resolution)
		tree_exiting.connect(_restore_resolution)
	if has_node("RoomHeader"):
		for row in [$RoomServices, $DockServices, $GuildServices, $PalaceServices, $ShopServices]:
			row.visibility_changed.connect(_service_visibility.bind(row))
			row.minimum_size_changed.connect(_reflow_services)
		$RoomHeader.minimum_size_changed.connect(_reflow_services)


func _service_visibility(row: Container) -> void:
	if row.visible:
		services = row
	elif row == services:
		services = null
	$RoomHeader.visible = services != null


func _reflow_services() -> void:
	if is_node_ready() and services and not layout.is_empty():
		_position_controls()
		queue_redraw()


func prepare(opening, texture: Callable, at_sea := false) -> void:
	ids = opening.portrait_ids
	if not opening.has_artwork:
		return
	ships = texture.call("ships.png")
	if not ids.is_empty():
		portraits = texture.call("portraits.png")
		if not portraits or portraits.get_size() != Vector2(FACE.x * ids.size(), FACE.y):
			push_error("Invalid dialogue portraits. Reimport the opening materials.")
			return
	if not ships:
		push_error("Incomplete dialogue artwork. Reimport the opening materials.")
		return
	for key in ([] if at_sea else opening.facilities.keys()):
		rooms[key] = texture.call(key + ".png")
		if not rooms[key]:
			push_error("Missing dialogue facility artwork.")
			return
	art_ready = true


func fixed_portrait(id: int) -> Texture2D:
	var index := ids.find(id)
	if index < 0 or not portraits:
		return null
	var face := AtlasTexture.new()
	face.atlas = portraits
	face.region = Rect2(Vector2(index * FACE.x, 0), FACE)
	return face


func composite_portrait(bank: int, code: int) -> Texture2D:
	if not parts:
		parts = Parts.new()
	return parts.compose(bank, code)


# MAIN 0xC06F tests the high two bits before interpreting the portrait word.
func person_portrait(person: Dictionary) -> Texture2D:
	var code := int(person.portrait) | (int(person.service_flags) << 8)
	if code & Parts.COMPOSITE:
		return composite_portrait(int(person.flags) & 15, code)
	return fixed_portrait(code)


func begin_conversation(session, opening: Opening) -> void:
	speaker_names.clear()
	cast_names.clear()
	if backdrops.is_empty():
		return
	# A KAO index can be shared by unrelated characters. Resolve the six
	# leads from the roster and use the current route's introductions for NPCs.
	var portrait_field: int = Opening.ScenarioEvent.PERSON_BYTES.find_key("portrait")
	for route in session.ROUTES.values():
		var id: int = route.protagonist_id
		var portrait = Opening.ScenarioEvent.Records.initial([3, id, portrait_field], 8, -1)
		if portrait != null:
			cast_names[portrait] = Opening.ScenarioEvent.Records.display_name([3, id, 0], session.story)
	var entries: Dictionary = get_meta("speaker_records").get(session.route, {})
	for portrait in entries:
		var record: int = entries[portrait]
		if opening.messages.has(str(record)):
			var tag := {}
			opening.page(record, null, tag)
			if tag.has("name"):
				cast_names[portrait] = tag.name


func load_backdrops(region: int) -> void:
	backdrops.clear()
	# The local port import chooses the region. Only load a full painting
	# when the player enters its facility, then reuse it on later pages.
	for place in rooms:
		var path := ART_DIRECTORY.path_join(str(region)).path_join(str(place) + ".webp")
		backdrops[place] = path if FileAccess.file_exists(path) else ships


func _backdrop(place: String) -> Texture2D:
	var art = backdrops.get(place)
	if art is String:
		var image := Image.new()
		if image.load_webp_from_buffer(FileAccess.get_file_as_bytes(art)) == OK:
			art = ImageTexture.create_from_image(image)
		else:
			art = ships
		backdrops[place] = art
	return art


func _update_resolution() -> void:
	# Draw the full-size painting directly at window resolution. Restore the
	# pixel grid when returning to the street or leaving this scene.
	if is_visible_in_tree() and backdrop.texture:
		if previous_scale_mode < 0:
			var window := get_window()
			previous_scale_mode = window.content_scale_mode
			window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	else:
		_restore_resolution()


func _restore_resolution() -> void:
	if previous_scale_mode >= 0:
		get_window().content_scale_mode = previous_scale_mode
		previous_scale_mode = -1


func show_page(place: String, page: Dictionary, speech: String) -> void:
	facility = place
	layout = page
	var path: String = page.get("image", {}).get("path", "")
	if path != illustration_path:
		illustration_path = path
		illustration = null if path.is_empty() else Opening.texture(path)
	on_stage = art_ready and not layout.is_empty()
	if backdrop:
		backdrop.texture = _backdrop(place) if on_stage else null
		var tile := backdrop.texture != null and backdrop.texture == ships
		backdrop.stretch_mode = TextureRect.STRETCH_TILE if tile else TextureRect.STRETCH_KEEP_ASPECT_COVERED
		backdrop.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED if tile else CanvasItem.TEXTURE_REPEAT_DISABLED
		_update_resolution()
	$Speech.text = speech
	_position_controls()
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and is_node_ready():
		_position_controls()


func _origin() -> Vector2:
	return ((size - FIELD) / 2).floor()


func _panel(slot: int) -> Vector2:
	return _origin() + (LOWER if slot == 2 else UPPER)


func _position_controls() -> void:
	captions.clear()
	room_portrait = null
	$Speech.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if services or (on_stage and backdrops.has(facility)):
		_position_reading_area()
	elif on_stage:
		var slot: int = layout.active
		var start := _panel(slot)
		var indent := FACE.x + 8 if layout.faces.has(slot) else 0.0
		$Speech.position = start + INSET + Vector2(indent, 0)
		$Speech.size = Vector2(PANEL.x - INSET.x * 2 - indent, PANEL.y - 42)
		$Next.position = start + Vector2((PANEL.x + indent) / 2 - 22, PANEL.y - 32)
		$Next.size = Vector2(44, 24)
	else:
		$Speech.position = Vector2(20, size.y - 127)
		$Speech.size = Vector2(size.x - 40, 90)
		$Next.position = Vector2(size.x / 2 - 22, size.y - 35)
		$Next.size = Vector2(44, 24)


func _position_reading_area() -> void:
	# The lower original window stays on the right even when it speaks first.
	var slots: Array = layout.faces.keys()
	slots.sort()
	if slots.size() > 2 and layout.active in slots:
		slots.erase(layout.active)
		slots = [layout.active, slots.back()]
		slots.sort()
	left_slot = -1
	right_slot = -1
	if slots.size() >= 2:
		left_slot = slots.front()
		right_slot = slots.back()
	elif not slots.is_empty():
		if slots.front() == 2:
			right_slot = slots.front()
		else:
			left_slot = slots.front()
	# GRAPH contains the attendant as part of the room, outside the KAO sheet.
	var attendant: bool = layout.active == 0 and not layout.faces.has(0)
	if layout.has("speaker"):
		room_portrait = layout.speaker
	elif slots.is_empty() or attendant or (left_slot < 0 and layout.get("facility_open", false)):
		room_portrait = rooms.get(facility)
		if room_portrait and left_slot >= 0:
			if right_slot < 0:
				right_slot = left_slot
			left_slot = -1
	var side := READING_MARGIN + INSET.x
	var left := side
	var right := size.x - side
	if left_slot >= 0:
		left += FACE.x + INSET.x
	elif room_portrait:
		left += room_portrait.get_width() + INSET.x
	if right_slot >= 0:
		right -= FACE.x + INSET.x
	# Measure once for either speaker. Keep the lines left-aligned and move
	# the whole block next to the speaking portrait.
	var speech: Label = $Speech
	var font := speech.get_theme_font("font")
	var font_size := speech.get_theme_font_size("font_size")
	var width := 0.0
	for line in speech.text.split("\n"):
		width = maxf(width, ceilf(font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x))
	width = minf(width, right - left)
	# Limit spoken lines to one dialogue panel, even on wide screens.
	if not services and (layout.faces.has(layout.active) or (attendant and room_portrait)):
		width = minf(width, PANEL.x)
	if right_slot >= 0 and layout.active == right_slot:
		left = right - width
	# A wrapped Label recalculates its minimum height after the width changes.
	speech.size.x = width
	speech.size.y = speech.get_minimum_size().y
	var top := INSET.y
	var height := maxf(PANEL.y, speech.size.y + INSET.y + READING_FOOTER)
	if services:
		# Keep the exit beside the topics as translated commands wrap.
		var column := right - left
		if %RoomTopic.visible:
			var exit_width: float = %LeaveRoom.get_combined_minimum_size().x + services.get_theme_constant("h_separation")
			%RoomTopic.custom_minimum_size.x = maxf(0.0, column - exit_width)
		services.size = Vector2(column, 0)
		$RoomHeader.size = Vector2(column, 0)
		var gap := FRAME.get_margin(SIDE_TOP)
		top += $RoomHeader.size.y + gap
		var message := speech.size.y + gap if speech.visible else 0.0
		height = maxf(PANEL.y, top + message + services.size.y + SERVICE_MARGIN)
	for slot in [left_slot, right_slot]:
		if slot < 0:
			continue
		var portrait: int = layout.faces[slot]
		var name_tag: String = speaker_names.get(portrait, cast_names.get(portrait, ""))
		if name_tag.is_empty():
			continue
		var caption := _caption(slot, name_tag)
		captions[slot] = caption
		height = maxf(height, INSET.y + FACE.y + CAPTION_GAP + caption.get_size().y + FRAME.get_margin(SIDE_BOTTOM))
	reading_area = Rect2(READING_MARGIN, size.y - height - FRAME.get_margin(SIDE_BOTTOM),
			size.x - 2 * READING_MARGIN, height)
	speech.position = Vector2(left, reading_area.position.y + top)
	if services:
		$RoomHeader.position = Vector2(left, reading_area.position.y + INSET.y)
		services.position = Vector2(left, reading_area.end.y - SERVICE_MARGIN - services.size.y)
	$Next.position = Vector2(floorf(size.x / 2) - 22, reading_area.end.y - READING_FOOTER + 4)
	$Next.size = Vector2(44, 28)


func _caption(slot: int, text: String) -> TextParagraph:
	var font: Font = $Speech.get_theme_font("font")
	var margin := FRAME.get_margin(SIDE_LEFT if slot == left_slot else SIDE_RIGHT)
	var caption := TextParagraph.new()
	caption.alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	caption.width = FACE.x + 2 * (INSET.x - margin)
	caption.add_string(text, font, CAPTION_SIZE)
	return caption


func room_portrait_rect() -> Rect2:
	var picture := Rect2(reading_area.position + INSET, room_portrait.get_size())
	if layout.has("speaker"):
		picture.position.y = floorf(reading_area.get_center().y - picture.size.y / 2)
	elif services:
		picture.position.y = reading_area.end.y - INSET.y - picture.size.y
	return picture


func _draw_backdrop() -> void:
	draw_style_box(FRAME.trim, Rect2(Vector2.ZERO, size))
	if illustration:
		var origin := ((Vector2(size.x, reading_area.position.y) - illustration.get_size()) / 2).floor()
		draw_style_box(FRAME, Rect2(origin, illustration.get_size()).grow(FRAME.get_margin(SIDE_TOP)))
		draw_texture(illustration, origin)
	if layout.active < 0:
		return
	draw_style_box(FRAME, reading_area)
	var start := reading_area.position + INSET
	if room_portrait:
		var picture := room_portrait_rect()
		draw_texture(room_portrait, picture.position, LISTENING if right_slot == layout.active else Color.WHITE)
		draw_style_box(FRAME.trim, picture.grow(CAPTION_GAP))
	if services:
		var header: Rect2 = $RoomHeader.get_rect()
		var rule := Vector2(header.position.x, header.end.y + CAPTION_GAP)
		draw_line(rule, rule + Vector2(header.size.x, 0), Color("#9c693a"))
	# Retain portrait positions between alternating lines. Only the speaker
	# is at full brightness, including pauses where the words do not change.
	for slot in [left_slot, right_slot]:
		if slot < 0:
			continue
		var index := ids.find(layout.faces[slot])
		if index < 0:
			continue
		var pos := start
		if slot == right_slot:
			pos.x = reading_area.end.x - INSET.x - FACE.x
		var tint := Color.WHITE if slot == layout.active else LISTENING
		draw_texture_rect_region(portraits, Rect2(pos, FACE), Rect2(Vector2(index * FACE.x, 0), FACE), tint)
		if captions.has(slot):
			var caption: TextParagraph = captions[slot]
			var origin := pos + Vector2((FACE.x - caption.width) / 2, FACE.y + CAPTION_GAP)
			var ink := Color("#42220e") if slot == layout.active else Color("#5e5145")
			caption.draw(get_canvas_item(), origin, ink)


func _draw() -> void:
	if services or (on_stage and backdrops.has(facility)):
		_draw_backdrop()
		return
	if not on_stage:
		draw_style_box(FRAME, Rect2(8, size.y - 144, size.x - 16, 136))
		return
	# Anchor the repeating pattern to the original stage across the full width.
	var stage := Rect2(_origin(), FIELD)
	var edge := FRAME.get_margin(SIDE_TOP)
	var surround := Rect2(Vector2(edge, stage.position.y), Vector2(size.x - 2 * edge, FIELD.y))
	draw_rect(Rect2(Vector2.ZERO, size), Color("#101927"))
	draw_texture_rect_region(ships, surround, Rect2(surround.position - stage.position, surround.size),
			Color.WHITE, false, false)
	draw_style_box(FRAME.trim, surround.grow(edge))
	if rooms.has(facility):
		draw_texture(rooms[facility], _origin() + UPPER)
	if illustration:
		draw_texture(illustration, _origin() + Vector2(layout.image.position))
	for slot in [0, 1, 2]:
		if slot != layout.active and not layout.faces.has(slot):
			continue
		var start := _panel(slot)
		draw_style_box(FRAME, Rect2(start, PANEL))
		if layout.faces.has(slot):
			var index := ids.find(layout.faces[slot])
			if index < 0:
				continue
			draw_texture_rect_region(portraits, Rect2(start + INSET, FACE), Rect2(Vector2(index * FACE.x, 0), FACE))
