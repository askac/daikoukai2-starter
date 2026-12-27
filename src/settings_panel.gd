extends CenterContainer

signal closed

const Language := preload("res://src/game_language.gd")
@onready var session := get_node("/root/GameSession")
var language_changed := false


func _ready() -> void:
	%AudioBack.pressed.connect(close)
	%ClearData.pressed.connect(_manage.bind("clear", %ClearData))
	%ImportData.pressed.connect(_manage.bind("import", %ImportData))
	%ExportData.pressed.connect(_manage.bind("export", %ExportData))
	$DataPanel.closed.connect(func(button):
		$Panel.show()
		button.grab_focus())
	%CheckUpdate.pressed.connect(func():
		$Panel.hide()
		$UpdatePanel.check_release())
	$UpdatePanel.closed.connect(func():
		$Panel.show()
		%CheckUpdate.grab_focus())
	$UpdatePanel.confirmed.connect(_install_update)
	%Language.get_popup().about_to_popup.connect(_languages.bind(true))
	%Language.item_selected.connect(func(_index): language_changed = true)
	%Translations.pressed.connect(_open_translations)
	%ModernMusic.pressed.connect(_select_music.bind(true))
	%NativeMusic.pressed.connect(_select_music.bind(false))
	%Pointer.max_value = session.POINTER_LIMIT
	%Scroll.max_value = session.SCROLL_LIMIT
	%MusicVolume.value_changed.connect(_adjust_volume)
	%EffectVolume.value_changed.connect(_adjust_volume)
	%Pointer.value_changed.connect(func(value):
		session.pointer_level = int(value)
		_refresh())
	%Scroll.value_changed.connect(func(value):
		session.scroll_margin = int(value)
		_refresh())


func present(preview := false) -> void:
	language_changed = false
	%DataActions.visible = preview
	%CheckUpdate.visible = preview and $UpdatePanel.supported()
	%LanguageStatus.hide()
	if Language.bindings.is_empty():
		%LanguageStatus.text = get_meta("no_index")
		%LanguageStatus.show()
	_languages()
	# Keep the title music running while comparing versions. Older packs
	# only arranged SSG parts, so use a port cue for their preview.
	var track: int = session.MENU_TRACK
	if session.music_path(session.MODERN_AUDIO + "track-%d" % track).is_empty():
		track = session.PORT_TRACKS[0]
	%ModernMusic.disabled = session.music_path(session.MODERN_AUDIO + "track-%d" % track).is_empty() \
			or not FileAccess.file_exists(session.AUDIO + "music.json")
	if preview and not %ModernMusic.disabled:
		session.play_music(track)
	if session.modern_music and not %ModernMusic.disabled:
		%ModernMusic.button_pressed = true
	else:
		%NativeMusic.button_pressed = true
	%MusicVolume.set_value_no_signal(roundi(session.music_volume * 100))
	%EffectVolume.set_value_no_signal(roundi(session.effect_volume * 100))
	%Pointer.set_value_no_signal(session.pointer_level)
	%Scroll.set_value_no_signal(session.scroll_margin)
	(%ModernRules if session.modern_rules else %OriginalRules).button_pressed = true
	%DisplayEffects.button_pressed = session.display_effects
	%Swap.button_pressed = session.swap_instruments
	_refresh()
	show()
	%MusicVolume.grab_focus()


func _languages(opening := false) -> void:
	var language = session.language
	var selected: String = %Language.get_selected_metadata() if language_changed else language.current
	%Language.clear()
	var options := {Language.JAPANESE: %Language.get_meta("japanese")}
	var files: PackedStringArray = language.files()
	if Language.CHINESE in files:
		options[Language.CHINESE] = %Language.get_meta("traditional")
	if language.initial == Language.IMPORTED:
		options[Language.IMPORTED] = get_meta("imported")
	for file in files:
		if file != Language.CHINESE:
			options[file] = file.get_basename()
	if not options.has(selected):
		language_changed = false
		selected = language.current
	for id in options:
		var index: int = %Language.item_count
		%Language.add_item(options[id])
		%Language.set_item_metadata(index, id)
		if id == selected:
			%Language.select(index)
	if opening:
		# Rebuilding the file list clears the keyboard cursor in the popup.
		%Language.get_popup().set_focused_item(%Language.selected)


func _open_translations() -> void:
	if not session.language.prepare_folder() or OS.shell_open(ProjectSettings.globalize_path(session.language.directory)) != OK:
		%LanguageStatus.text = get_meta("folder_error")
		%LanguageStatus.show()


func _refresh() -> void:
	%MusicVolumeValue.text = "%d%%" % %MusicVolume.value
	%EffectVolumeValue.text = "%d%%" % %EffectVolume.value
	%PointerValue.text = "%d/%d" % [%Pointer.value, %Pointer.max_value]
	%ScrollValue.text = "%d/%d" % [%Scroll.value, %Scroll.max_value]


func _select_music(modern: bool) -> void:
	if modern == session.modern_music:
		return
	session.modern_music = modern
	if session.music and session.music.playing:
		session.play_music(session.music_track, -1, session.music.get_playback_position())


func _adjust_volume(_value: float) -> void:
	session.set_volume(%MusicVolume.value / 100.0, %EffectVolume.value / 100.0)
	if %EffectVolume.has_focus():
		session.play_effect(5)
	_refresh()


func _save() -> bool:
	if language_changed:
		if not session.change_language(%Language.get_selected_metadata()):
			%LanguageStatus.text = get_meta("language_error") % session.language.error
			%LanguageStatus.show()
			language_changed = false
			_languages()
			return false
	session.modern_rules = %ModernRules.button_pressed
	session.display_effects = %DisplayEffects.button_pressed
	session.swap_instruments = %Swap.button_pressed
	session.save_settings()
	return true


func _manage(action: String, button: Button) -> void:
	# Include changes visible on this panel without saving them on cancel.
	var config: ConfigFile = session.settings_config()
	config.set_value("gameplay", "modern_rules", %ModernRules.button_pressed)
	config.set_value("display", "effects", %DisplayEffects.button_pressed)
	config.set_value("display", "swap", %Swap.button_pressed)
	config.set_value("display", "language", %Language.get_selected_metadata())
	$Panel.hide()
	$DataPanel.present(action, button, config)


func _install_update() -> void:
	if not _save():
		$UpdatePanel.cancel()
		%Language.grab_focus()
	elif $UpdatePanel.launch():
		session.quit_game()


func close() -> void:
	if $DataPanel.visible:
		$DataPanel.back()
		return
	if $UpdatePanel.visible:
		$UpdatePanel.cancel()
		return
	if not _save():
		%Language.grab_focus()
		return
	hide()
	if language_changed:
		# Session state lives in the autoload. Rebuild only the current scene.
		get_tree().reload_current_scene()
		return
	closed.emit()


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and not %Language.get_popup().visible and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()
