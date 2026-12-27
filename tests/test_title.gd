extends "res://tests/test_opening.gd"


func check_still(art) -> void:
	# Sample after the fade, across the previous sea frame change.
	var processing: bool = art.is_processing()
	art.set_process(false)
	art._process(0.60)
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var pixels := root.get_texture().get_image().get_data()
		art._process(0.47)
		await RenderingServer.frame_post_draw
		check(root.get_texture().get_image().get_data() == pixels, "Ship illustration moved on page %d" % art.page)
	art.set_process(processing)


func check_cards(art) -> void:
	var saved: Dictionary = art.cards
	var names := ["opening", "otto", "catalina", "ernst", "pietro", "ali", "companions", "rivals", "joao", "closing"]
	for page in names.size():
		var key: String = names[page]
		check(saved.has(key), "Missing language key for card " + key)
		art.cards = {key: "The wind has turned."}
		art.present(page)
		check(art.paragraphs.size() == 1 and art.playing, "Wrong prologue card for " + key)
		if art.BIOGRAPHY.has(key):
			art.preview(key)
			check(art.paragraphs.size() == 1 and not art.playing, "Preview lost the caption for " + key)
		art.present((page + 1) % names.size())
		check(art.paragraphs.is_empty(), "Previous caption leaked into an untranslated card")
	art.cards = {"opening": "\n" + "Sail east.\n".repeat(120)}
	art.present(0)
	check(art.paragraphs.size() == 1 and art.paragraphs[0].max_lines_visible > 0,
			"Long narration does not fit the sea band at %s, measured height %s" % [art.size, art.caption_height])
	check(art.caption_height > 0 and art.caption_height + 2 * art.CARD_GAP <= art.size.y - art._sea_band().end.y,
			"Narration exceeds the space below the ship illustration")
	art.cards = saved
	art.present(art.MENU)
	check(art.paragraphs.is_empty(), "Title menu retained the last caption")


func _run() -> void:
	session = root.get_node("GameSession")
	change_scene_to_file("res://src/main.tscn")
	await scene_changed
	var menu := current_scene
	var art = menu.get_node("%Artwork")
	var routes := menu.get_node("%Routes")
	var start := menu.get_node("%ChooseCaptain")
	check(art.playing and not start.is_visible_in_tree(), "The prologue must own input on first launch")
	if session.music_track == 0:
		var cue: AudioStream = session.music.stream
		check((cue is AudioStreamWAV and cue.loop_mode == AudioStreamWAV.LOOP_DISABLED)
				or (cue is AudioStreamOggVorbis and not cue.loop), "The prologue must not restart the score")
		var span: float = art.TITLE_SECONDS
		for i in art.LAST + 1:
			span += art.BIOGRAPHY_SECONDS if i in art.BIOGRAPHY.values() else art.CARD_SECONDS
		check(is_equal_approx(span * art.page_scale, cue.get_length()), "Cards do not fit the music")
	else:
		check(art.page_scale == 1.0, "Silent prologue changed its original timing")
	press("ui_right")
	check(art.page == art.TITLE, "Right must not advance the prologue")
	art._process(10.0)
	press("ui_left")
	check(art.page == 0, "The first card must appear automatically and ignore Left")
	press("ui_accept")
	check(start.has_focus() and not routes.visible and not art.playing, "Skip must not choose a captain")
	check(not art.is_processing(), "Ship illustration must be idle on the title menu")
	await check_still(art)
	check_cards(art)
	menu.get_node("%Replay").pressed.emit()
	for page in range(art.TITLE, art.LAST + 1):
		check(art.playing and art.is_processing() and art.page == page, "Prologue page order mismatch")
		if page in [0, art.LAST]:
			await check_still(art)
		art._process(10.0)
	check(start.has_focus() and not art.playing, "The last card must return to the menu")
	press("ui_accept")
	await process_frame
	check(routes.visible and routes.get_child_count() == session.ROUTES.size(), "Missing captain choices")
	for route in session.ROUTES:
		var button: Button = routes.get_node(route)
		button.grab_focus()
		check(art.page == art.BIOGRAPHY[route] and not art.playing, "Incorrect captain preview")
		if art.motion.has(str(art.page)):
			check(art.is_processing(), "Captain preview lost its motion")
	check(session.route == "joao", "Preview must not switch sessions")
	press("ui_cancel")
	check(start.has_focus() and art.page == art.MENU, "Return must restore the title")
	menu.get_node("%Materials").pressed.emit()
	check(menu.get_node("%Browser").visible, "The material browser must remain accessible")
	press("ui_cancel")
	menu.get_node("%Replay").pressed.emit()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = start.get_global_rect().get_center()
	click.pressed = true
	root.push_input(click, true)
	click.pressed = false
	root.push_input(click, true)
	check(start.has_focus() and not routes.visible, "Mouse skip must not activate the menu")
	menu.get_node("%Replay").pressed.emit()
	click.button_index = MOUSE_BUTTON_RIGHT
	click.pressed = true
	root.push_input(click, true)
	click.pressed = false
	root.push_input(click, true)
	check(start.has_focus() and not art.playing, "Right click must skip the prologue")
	for key in [KEY_ENTER, KEY_SPACE]:
		menu.get_node("%Replay").pressed.emit()
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = true
		root.push_input(event, true)
		event.pressed = false
		root.push_input(event, true)
		check(start.has_focus() and not routes.visible, "Keyboard skip must not activate the menu")
	menu.get_node("%Replay").pressed.emit()
	var confirm := InputEventJoypadButton.new()
	confirm.button_index = JOY_BUTTON_A
	confirm.pressed = true
	root.push_input(confirm, true)
	confirm.pressed = false
	root.push_input(confirm, true)
	check(start.has_focus() and not routes.visible, "Controller skip must not activate the menu")
	change_scene_to_file("res://src/main.tscn")
	await scene_changed
	check(not current_scene.get_node("%Artwork").playing, "Returning to the title must skip the prologue")
	print("Title, prologue and route preview checks: ", failures, " failures")
	if failures:
		quit(1)
	else:
		current_scene.get_node("%Exit").pressed.emit()
