extends "res://tests/test_opening.gd"

const Dialogue := preload("res://src/facility_dialogue.gd")


func check_shipyard(stage: Dialogue) -> void:
	walk_to("shipyard")
	press("ui_accept")
	var speech: Label = stage.get_node("Speech")
	for record in [125, 126, 127]:
		check(port.visit_result.messages.back() == record, "Unexpected first shipyard conversation")
		check(stage.room_portrait == stage.rooms.shipyard, "Shipwright disappeared during the exchange")
		var edge: float = stage.reading_area.position.x + stage.INSET.x + stage.rooms.shipyard.get_width()
		check(speech.position.x > edge, "Reply overlaps the shipwright")
		if record != 125:
			check(stage.right_slot == 2 and stage.layout.faces[2] == 0, "Captain disappeared from the right")
		if record != 127:
			press("ui_accept")
	press("ui_cancel")


func check_tavern(stage: Dialogue) -> void:
	walk_to("manor")
	press("ui_accept")
	for record in range(48, 68):
		check(port.visit_result.messages.back() == record, "Unexpected first manor conversation")
		press("ui_accept")
	if stage.visible:
		press("ui_cancel")
	walk_to("tavern")
	press("ui_accept")
	for record in range(8, 14):
		check(port.visit_result.messages.back() == record, "Unexpected first tavern conversation")
		if record in [10, 11]:
			check(stage.room_portrait == stage.rooms.tavern and stage.right_slot == 2,
					"Keeper and captain must share the exchange")
		elif record >= 12:
			check(not stage.room_portrait, "The keeper stayed after the conversation moved on")
		press("ui_accept")
	press("ui_cancel")


func check_alignment(stage: Dialogue, place: String, portrait: int, text: String, single := false) -> void:
	var speech: Label = stage.get_node("Speech")
	var faces := {1: portrait, 2: portrait}
	stage.show_page(place, {"active": 1, "faces": {1: portrait} if single else faces}, text)
	var first := speech.get_rect()
	var lines := speech.get_line_count()
	stage.show_page(place, {"active": 2, "faces": {2: portrait} if single else faces}, text)
	var second := speech.get_rect()
	check(not stage.room_portrait, "A previous attendant leaked into a portrait conversation")
	check(first.size == second.size and lines == speech.get_line_count(),
			"Speaker changed the text area from %s (%d lines) to %s (%d lines)" % [first, lines, second, speech.get_line_count()])
	check(first.position.x == stage.size.x - second.end.x, "Portrait spacing is asymmetric")
	check(second.size.x <= stage.PANEL.x, "Long replies must wrap near the speaking portrait")
	check(speech.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT, "Reply lines do not share a left edge")
	var next: Rect2 = stage.get_node("Next").get_rect()
	check(stage.reading_area.encloses(second) and stage.reading_area.encloses(next)
			and second.end.y <= next.position.y, "Reply extends into the footer or outside the dialogue")
	if lines == 1:
		var font := speech.get_theme_font("font")
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, speech.get_theme_font_size("font_size")).x
		check(absf(second.size.x - width) <= 1, "Empty space pushes a short reply away from its speaker")


func check_sides(stage: Dialogue, place: String, portrait: int, tag: String, speech: String) -> int:
	stage.speaker_names[portrait] = tag
	stage.show_page(place, {"active": 1, "faces": {1: portrait, 2: portrait}}, speech)
	check(stage.get_node("Speech").text == speech, "Caption changed the message body")
	var area := stage.reading_area
	var count := 0
	for slot in [stage.left_slot, stage.right_slot]:
		var caption: TextParagraph = stage.captions[slot]
		var side := SIDE_LEFT if slot == stage.left_slot else SIDE_RIGHT
		var extent := caption.get_size()
		var clearance := stage.INSET.x + (stage.FACE.x - extent.x) / 2
		check(clearance >= stage.FRAME.get_margin(side), "Caption crosses the side rail")
		var bottom := stage.INSET.y + stage.FACE.y + stage.CAPTION_GAP + extent.y
		check(bottom <= area.size.y - stage.FRAME.get_margin(SIDE_BOTTOM), "Caption crosses the bottom rail")
		for line in caption.get_line_count():
			check(caption.get_line_width(line) <= caption.width, "Glyphs spill beyond the caption column")
		var speech_area: Rect2 = stage.get_node("Speech").get_rect()
		var inset := stage.INSET.x + (stage.FACE.x + caption.width) / 2
		check(speech_area.position.x >= area.position.x + inset and speech_area.end.x <= area.end.x - inset,
				"Speech overlaps the portrait columns")
		check(caption.get_line_range(caption.get_line_count() - 1).y >= tag.length(), "Clipped caption")
		count = caption.get_line_count()
	return count


func _run() -> void:
	session = root.get_node("GameSession")
	var tags := 0
	var wrapped := 0
	var messages := 0
	for route in session.ROUTES:
		session.select_route(route)
		change_scene_to_file("res://src/port.tscn")
		await scene_changed
		port = current_scene
		var stage: Dialogue = port.get_node("%Dialogue")
		if not stage.art_ready or stage.backdrops.is_empty():
			push_error("Import the opening and regional backdrops for the caption test.")
			quit(1)
			return
		if route == "joao":
			check_shipyard(stage)
		elif route == "catalina":
			check_tavern(stage)
		stage.begin_conversation(session, port.opening)
		var place: String = stage.backdrops.keys().front()
		var actors: Dictionary = stage.get_meta("speaker_records")[route]
		for id in port.opening.messages:
			var tag := {}
			var speech: String = port.opening.page(int(id), null, tag)
			var actor = actors.find_key(int(id))
			var portrait := int(actor if actor != null else stage.ids.front())
			if not speech.is_empty():
				check_alignment(stage, place, portrait, speech)
				messages += 1
			if not tag.has("name"):
				continue
			var lines := check_sides(stage, place, portrait, tag.name, speech)
			if lines > 1:
				wrapped += 1
			tags += 1
		# A long unspaced name without a manual break must grow the frame.
		var lead := int(stage.ids.front())
		check_alignment(stage, place, lead, "Short reply.")
		check_alignment(stage, place, lead, "Only one portrait.", true)
		check_alignment(stage, place, lead, "First line.\nSecond, longer line.")
		check_alignment(stage, place, lead, "This reply should wrap on either side. ".repeat(4))
		var speech: Label = stage.get_node("Speech")
		check(speech.size.x == stage.PANEL.x and speech.get_line_count() > 1, "Long reply did not fill and wrap")
		check_alignment(stage, place, lead, "LongUnbrokenReply".repeat(4), true)
		check(speech.get_line_count() > 1, "A single portrait must also wrap long words")
		check(check_sides(stage, place, lead, "LongUnbrokenCaption".repeat(3), "") > 2, "Long caption was truncated")
		check(check_sides(stage, place, lead, "A", "") == 1, "Short caption kept stale lines")
		stage.show_page(place, {"active": 1, "faces": {}}, "")
		check(stage.captions.is_empty(), "Stale portrait label")
	check(tags > 0 and wrapped > 0, "No long scenario captions tested")
	print("Checked both columns for %d messages and %d tags, %d wrapped." % [messages, tags, wrapped])
	quit(int(failures > 0))
