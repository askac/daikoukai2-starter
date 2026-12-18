extends "res://tests/test_opening.gd"


func _run() -> void:
	session = root.get_node("GameSession")
	session.save_directory = "user://audio-test"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(session.save_directory))
	# A pre-upgrade volume file must opt into the modern soundtrack.
	var legacy := ConfigFile.new()
	legacy.set_value("audio", "music", 0.6)
	check(legacy.save(session.save_directory.path_join("audio.cfg")) == OK, "Cannot write audio fixture")
	session.modern_music = false
	session.load_settings()
	check(session.modern_music and is_equal_approx(session.music_volume, 0.6), "Legacy audio settings did not migrate")
	change_scene_to_file("res://src/main.tscn")
	await scene_changed
	var menu := current_scene
	check(session.music_track == 0 and session.music.playing, "Prologue music missing")
	press("ui_accept")
	check(session.music_track == 3, "Menu cue missing")
	var menu_stream: AudioStreamWAV = session.music.stream
	var arranged_menu := FileAccess.file_exists(session.MODERN_AUDIO + "track-3.wav")
	if arranged_menu:
		check(menu_stream.data == AudioStreamWAV.load_from_file(session.MODERN_AUDIO + "track-3.wav").data,
				"Modern title music fell back to the native mix")
	var settings := menu.get_node("%VolumePanel")
	menu.get_node("%Audio").pressed.emit()
	check(settings.get_node("%MusicVolume").has_focus(), "Missing keyboard focus on music volume")
	var modern := settings.get_node("%ModernMusic") as CheckBox
	var native := settings.get_node("%NativeMusic") as CheckBox
	var installed := arranged_menu or FileAccess.file_exists(session.MODERN_AUDIO + "track-10.wav")
	check(session.music_track == (10 if installed and not arranged_menu else 3) and modern.button_pressed == installed,
			"Incorrect preview default")
	if arranged_menu:
		check(session.music.stream == menu_stream, "Settings restarted the menu arrangement")
	check(modern.disabled != installed, "Incorrect availability")
	if installed:
		await create_timer(0.5).timeout
		var preview: AudioStreamWAV = session.music.stream
		var position: float = session.music.get_playback_position()
		native.grab_focus()
		press("ui_accept")
		await process_frame
		check(not session.modern_music and not modern.button_pressed, "Native selection failed")
		check(preview.data != session.music.stream.data, "Preview did not switch audio")
		check(position > 0.0 and session.music.get_playback_position() >= position - 0.05, "Preview restarted")
		if arranged_menu:
			check(session.music_track == 3 and session.music.stream.loop_begin == preview.loop_begin
					and session.music.stream.loop_end == preview.loop_end, "Title loop changed between versions")
			check(session.music.stream.data == AudioStreamWAV.load_from_file(session.AUDIO + "track-3.wav").data,
					"Native title music was not restored")
	settings.get_node("%MusicVolume").value = 0
	settings.get_node("%EffectVolume").grab_focus()
	settings.get_node("%EffectVolume").value = 42
	check(is_zero_approx(session.music.volume_linear), "Music mute did not apply immediately")
	press("ui_cancel")
	check(menu.get_node("%Audio").has_focus(), "Audio menu did not restore focus")
	check(session.music_track == 3, "Menu music did not resume")
	session.modern_music = true
	session.set_volume(1.0, 1.0)
	session.load_settings()
	check(session.music_volume == 0.0 and is_equal_approx(session.effect_volume, 0.42), "Volume did not persist")
	if installed:
		check(not session.modern_music, "Native preference did not persist")
		_check_replay(menu, session.AUDIO)
		menu.get_node("%Audio").pressed.emit()
		check(native.button_pressed, "Native preference not reflected in menu")
		modern.grab_focus()
		press("ui_accept")
		press("ui_cancel")
		if arranged_menu:
			check(session.music_track == 3 and session.music.stream.data == menu_stream.data, "Lost the menu arrangement")
		session.modern_music = false
		session.load_settings()
		check(session.modern_music, "Modern preference did not persist")
		_check_replay(menu, session.MODERN_AUDIO)
	session.set_volume(0.5, 0.5)
	for modern_enabled in [false, true]:
		session.modern_music = modern_enabled
		_check_tracks()
	for index in range(8):
		session.play_effect(index)
		check(session._effects.playing and session._effects.stream.mix_rate == 44100, "Effect missing")
	session.stop_music()
	session.play_music(21, 17)
	await create_timer(3.4).timeout
	check(session.music_track == 17 and session.music.playing, "Victory cue did not follow the fanfare")
	session.play_music(21, 17)
	session.play_music(3)
	await create_timer(0.5).timeout
	check(session.music_track == 3 and session._previous.stream == null, "Fanfare was not cancelled")
	check(is_equal_approx(session.music.volume_linear, 0.5), "Transition did not finish at the configured volume")
	for id in ["joao", "catalina", "otto", "ernst", "pietro", "ali"]:
		session.select_route(id)
		session.play_sailing_music()
		check(session.music_track == 4 + int(session.ROUTES[id].protagonist_id), "Wrong sailing theme")
	session.select_route("joao")
	session.play_port_music(100)
	check(session.music_track == 15, "Missing supply port theme")
	change_scene_to_file("res://src/port.tscn")
	await scene_changed
	port = current_scene
	check(session.music_track == 10, "Lisbon theme missing")
	walk_to("tavern")
	press("ui_accept")
	check(session.music_track == 19, "Tavern theme missing")
	port._close_dialogue()
	check(session.music_track == 10, "Street theme did not resume")
	session.stop_music()
	check(session.music.stream == null and session._previous.stream == null, "Music references not released")
	# Close during the first frame after a slow load, while both tracks and an
	# effect are live. The load time must not count toward future audio mixes.
	await process_frame
	var period := AudioServer.get_time_since_last_mix() + AudioServer.get_time_to_next_mix()
	OS.delay_msec(ceili(3.0 * period * 1000))
	await process_frame
	session.play_music(16)
	session.play_music(10)
	session.play_effect(0)
	var tracks := [weakref(session.music.stream), weakref(session._previous.stream), weakref(session._effects.stream)]
	var start := Time.get_ticks_usec()
	await session.quit_game()
	check(Time.get_ticks_usec() - start >= int(period * 1000000), "Shutdown skipped the next audio mix")
	check(tracks.all(func(track): return not track.get_ref()), "Stopped audio still retained on close")
	print("Music versions, effects and volume checks: ", failures, " failures")
	quit(int(failures > 0))


func _check_replay(menu: Node, directory: String) -> void:
	var intro := directory + "track-0.wav"
	var title := directory + "track-3.wav"
	if not FileAccess.file_exists(intro):
		intro = session.AUDIO + "track-0.wav"
	if not FileAccess.file_exists(title):
		title = session.AUDIO + "track-3.wav"
	menu.get_node("%Replay").pressed.emit()
	check(session.music_track == 0 and session.music.stream.loop_mode == AudioStreamWAV.LOOP_DISABLED
			and session.music.stream.data == AudioStreamWAV.load_from_file(intro).data,
			"Replay ignored the music selection")
	press("ui_accept")
	check(session.music_track == 3 and session.music.stream.loop_mode == AudioStreamWAV.LOOP_FORWARD
			and session.music.stream.data == AudioStreamWAV.load_from_file(title).data,
			"Returning from the prologue changed the music selection")


func _check_tracks() -> void:
	for track in range(22):
		session.play_music(track)
		var stream: AudioStream = session.music.stream
		check(session.music_track == track and session.music.playing, "Missing YM2203 cue %d" % track)
		var parts: Array[AudioStreamWAV] = []
		if track in [14, 19]:
			var group := stream as AudioStreamSynchronized
			check(group != null and group.stream_count == 4, "Missing independent parts")
			if group:
				for channel in group.stream_count:
					parts.append(group.get_sync_stream(channel))
				if track == 14:
					check(parts[2].loop_begin > parts[0].loop_begin, "FM3 lost its short repeat")
				else:
					check(parts[2].loop_end < parts[0].loop_end and parts[0].loop_end < parts[3].loop_end, "Tavern loops flattened")
		else:
			parts.append(stream)
		for channel in parts.size():
			var part := parts[channel]
			var file := "track-%d.wav" % track if parts.size() == 1 else "voice-%d-%d.wav" % [track, channel]
			var directory: String = session.AUDIO
			if session.modern_music and FileAccess.file_exists(session.MODERN_AUDIO + file):
				directory = session.MODERN_AUDIO
			check(part.data == AudioStreamWAV.load_from_file(directory + file).data, "Wrong audio source for " + file)
			check(part.mix_rate == 44100, "Wrong sample rate")
			check(part.loop_mode == (AudioStreamWAV.LOOP_DISABLED if track == 21 else AudioStreamWAV.LOOP_FORWARD), "Wrong loop mode")
			if track != 21:
				check(part.loop_begin >= 0 and part.loop_begin < part.loop_end, "Invalid loop bounds")
		session.play_music(track)
		check(session.music.stream == stream, "Same track restarted")
