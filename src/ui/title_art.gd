extends Control

signal finished

const Opening := preload("res://src/opening.gd")
const DIRECTORY := "res://assets/generated/title/"
const FRAME := preload("res://src/ui/brass_frame.tres")
# OPGRAPH entry 13 indices, shared by the prologue and the route picker.
const BIOGRAPHY := {"otto": 1, "catalina": 2, "ernst": 3, "pietro": 4, "ali": 5, "joao": 8}
const LAST := 9
const NARRATION := {0: "opening", 6: "companions", 7: "rivals", LAST: "closing"}
const TITLE := -1
const MENU := -2
const INK := Color("#070f1c")
const GOLD := Color("#d7a25b")
const PAPER := Color("#f8ead6")
const CARD_MARGIN := 28.0
const CARD_GAP := 10.0
const CARD_FONT := 17
const MIN_CARD_FONT := 11
const BIOGRAPHY_FONT_OFFSETS := [5, -2, 0]
const FADE := 0.35
const TITLE_SECONDS := 2.5
const BIOGRAPHY_SECONDS := 9.0
const CARD_SECONDS := 5.0
const TURN_SECONDS := 1.2
const BLINK_SECONDS := 0.065
const BLINK_INTERVAL := 2.8
const BLINK := [1, 2, 1]

var images := {}
var card_widths := {}
var cards := {}
var paragraphs: Array[TextParagraph] = []
var caption_height := 0.0
var motion := {}
var page := MENU
var playing := false
var elapsed := 0.0
var page_scale := 1.0


func _ready() -> void:
	var keys := ["title", "subtitle"]
	var path := DIRECTORY + "motion.json"
	if FileAccess.file_exists(path):
		var cues = JSON.parse_string(FileAccess.get_file_as_string(path))
		if cues is Dictionary:
			motion = cues
	for key in motion:
		if motion[key].has("pose"):
			keys.append("pose-" + key)
		for index in motion[key].eyes.size():
			for step in [1, 2]:
				keys.append("eye-%s-%d-%d" % [key, index, step])
	for index in LAST + 1:
		keys.append("card-%d" % index)
		if index in [0, LAST]:
			keys.append(_sea_key(index))
		else:
			keys.append("cast-%d" % index)
	for key in keys:
		var texture := Opening.texture(DIRECTORY + key + ".png")
		if not texture:
			images.clear()
			hide()
			return
		images[key] = texture
		if key.begins_with("card-"):
			card_widths[key] = texture.get_image().get_used_rect().end.x
	resized.connect(_layout_card)


static func _sea_key(index: int) -> String:
	# The second frame moves the ships along with the water. Use a still
	# illustration on both sea cards and reuse the first one on the menu.
	return "sea-%d-0" % (0 if index == MENU else index)


func play_intro(duration: float) -> void:
	# Fit one performance without changing the blinking rate.
	var seconds := TITLE_SECONDS + BIOGRAPHY.size() * BIOGRAPHY_SECONDS + (LAST + 1 - BIOGRAPHY.size()) * CARD_SECONDS
	page_scale = duration / seconds if duration > 0 else 1.0
	present(TITLE)


func present(index: int, autoplay := true) -> void:
	page = index
	elapsed = 0.0
	playing = autoplay and index != MENU
	set_process(playing or motion.has(str(index)))
	modulate.a = 0.0 if playing else 1.0
	_layout_card()
	queue_redraw()


func preview(route: String) -> void:
	present(BIOGRAPHY[route], false)


func _process(delta: float) -> void:
	if images.is_empty():
		return
	elapsed += delta
	if playing:
		var seconds := TITLE_SECONDS if page == TITLE else (BIOGRAPHY_SECONDS if page in BIOGRAPHY.values() else CARD_SECONDS)
		seconds *= page_scale
		if elapsed >= seconds:
			if page == LAST:
				finished.emit()
			else:
				present(page + 1)
			return
		modulate.a = minf(1.0, minf(elapsed, seconds - elapsed) / FADE)
	if motion.has(str(page)):
		queue_redraw()


func _center(texture: Texture2D, y: float) -> void:
	draw_texture(texture, Vector2(floorf((size.x - texture.get_width()) / 2), y))


func _rule(y: float) -> void:
	draw_line(Vector2(0, y), Vector2(size.x, y), GOLD)
	draw_line(Vector2(0, y + 2), Vector2(size.x, y + 2), Color("#814b2f"))


func _title(center: float, max_width: float) -> void:
	var dimensions: Vector2 = images.title.get_size()
	dimensions *= minf(1.0, max_width / dimensions.x)
	draw_texture_rect(images.title, Rect2(Vector2(size.x / 2, center) - dimensions / 2, dimensions), false)


func _draw_motion(origin: Vector2, cue: Dictionary) -> void:
	if cue.has("pose"):
		if elapsed < TURN_SECONDS:
			return
		_patch(origin, cue.pose, images["pose-%d" % page])
	for index in cue.eyes.size():
		var offset: float = index * BLINK_INTERVAL / cue.eyes.size()
		var step := int(fmod(elapsed + offset + BLINK_INTERVAL / 2, BLINK_INTERVAL) / BLINK_SECONDS)
		if step < BLINK.size():
			_patch(origin, cue.eyes[index], images["eye-%d-%d-%d" % [page, index, BLINK[step]]])


func _patch(origin: Vector2, offset: Array, texture: Texture2D) -> void:
	var pos := origin + Vector2(offset[0], offset[1])
	draw_rect(Rect2(pos, texture.get_size()), INK)
	draw_texture(texture, pos)


func _inset() -> float:
	return maxf(CARD_MARGIN, floorf((size.x - 736) / 2))


func _sea_band() -> Rect2:
	var sea: Texture2D = images[_sea_key(page)]
	var horizon := floorf(size.y / 2) + (13 if page == MENU else -26)
	return Rect2(0, horizon - sea.get_height() / 2.0, size.x, sea.get_height())


func _layout_card() -> void:
	# Shape text only when the page or window changes, never on each blink.
	paragraphs.clear()
	caption_height = 0.0
	if page < 0 or images.is_empty():
		return
	var key: String = NARRATION.get(page, BIOGRAPHY.find_key(page))
	var text: String = cards.get(key, "")
	if text.is_empty():
		return
	var sea := page in [0, LAST]
	var width := size.x - 2 * CARD_MARGIN if sea else floorf(size.x / 2) - _inset()
	var height: float = size.y - _sea_band().end.y if sea else images["cast-%d" % page].get_height()
	height -= 2 * CARD_GAP
	var font := get_theme_font("font")
	var fields := PackedStringArray([text])
	if BIOGRAPHY.has(key):
		var parts := text.split("\n", true, BIOGRAPHY_FONT_OFFSETS.size() - 1)
		if parts.size() == BIOGRAPHY_FONT_OFFSETS.size():
			fields = parts
	for points in range(CARD_FONT, MIN_CARD_FONT - 1, -1):
		paragraphs.clear()
		caption_height = (fields.size() - 1) * CARD_GAP
		for index in fields.size():
			var block := TextParagraph.new()
			block.alignment = HORIZONTAL_ALIGNMENT_CENTER if sea else HORIZONTAL_ALIGNMENT_LEFT
			block.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
			block.width = width
			var adjustment: int = BIOGRAPHY_FONT_OFFSETS[index] if fields.size() > 1 else 0
			block.add_string(fields[index], font, maxi(MIN_CARD_FONT, points + adjustment))
			caption_height += block.get_size().y
			paragraphs.append(block)
		if caption_height <= height:
			return
		# Reclaim the heading space before shortening unusually long text.
		if points == MIN_CARD_FONT + 1:
			fields = PackedStringArray([text])
	var body := paragraphs.front() as TextParagraph
	# Fallback fonts may give individual lines different heights.
	caption_height = 0.0
	var visible_lines := 0
	for line in body.get_line_count():
		var line_height := body.get_line_size(line).y
		if caption_height + line_height > height:
			break
		caption_height += line_height
		visible_lines += 1
	body.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	body.max_lines_visible = maxi(1, visible_lines)


func _draw_caption(x: float, center: float) -> void:
	var pos := Vector2(x, floorf(center - caption_height / 2))
	for index in paragraphs.size():
		var block := paragraphs[index]
		block.draw(get_canvas_item(), pos, GOLD if index == 1 else PAPER)
		pos.y += block.get_size().y + CARD_GAP


func _cast(edge: float) -> void:
	var art: Texture2D = images["cast-%d" % page]
	var key := "card-%d" % page
	var card: Texture2D = images[key]
	var on_left := page in [1, 3, 5, 7]
	var inset := _inset()
	var x := inset if on_left else size.x - inset - art.get_width()
	var top := edge - art.get_height()
	draw_texture(art, Vector2(x, top))
	if motion.has(str(page)):
		_draw_motion(Vector2(x, top), motion[str(page)])
	# The source text canvases contain different amounts of blank padding.
	# Fade only the part of the illustration that reaches the actual text.
	var width: float = card_widths[key] if paragraphs.is_empty() else paragraphs[0].width
	var text_x := size.x - inset - width if on_left else inset
	var boundary := text_x - 6 if on_left else text_x + width + 6
	var outer := size.x if on_left else 0.0
	var inner := boundary + (-56 if on_left else 56)
	var clear := Color(INK, 0)
	draw_polygon(PackedVector2Array([Vector2(inner, top), Vector2(boundary, top),
			Vector2(boundary, edge), Vector2(inner, edge)]), PackedColorArray([clear, INK, INK, clear]))
	draw_rect(Rect2(minf(outer, boundary), top, absf(outer - boundary), art.get_height()), INK)
	if paragraphs.is_empty():
		draw_texture(card, Vector2(text_x, top + floorf((art.get_height() - card.get_height()) / 2)))
	else:
		_draw_caption(text_x, (top + edge) / 2)
	_rule(edge)


func _draw() -> void:
	if images.is_empty():
		return
	draw_rect(Rect2(Vector2.ZERO, size), INK)
	var middle := floorf(size.y / 2)
	if page == TITLE:
		_title(middle - 26, size.x - 48)
		_center(images.subtitle, middle + 64)
	elif page in [MENU, 0, LAST]:
		var sea: Texture2D = images[_sea_key(page)]
		var scale_factor := maxf(1.0, size.x / sea.get_width())
		var band := _sea_band()
		var region := Rect2(Vector2.ZERO, band.size / scale_factor)
		region.position.y = sea.get_height() - region.size.y
		draw_texture_rect_region(sea, band, region)
		_rule(band.position.y - 3)
		_rule(band.end.y)
		if page == MENU:
			_title(band.position.y / 2, (band.position.y - 24) * images.title.get_width() / images.title.get_height())
		elif not paragraphs.is_empty():
			_draw_caption(CARD_MARGIN, (band.end.y + size.y) / 2)
		else:
			_center(images["card-%d" % page], band.end.y + 24)
	else:
		_cast(middle + (140 if playing else 112))
	draw_style_box(FRAME.trim, Rect2(Vector2.ZERO, size))
