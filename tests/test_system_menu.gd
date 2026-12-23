extends "res://tests/test_sea_orders.gd"


func _run() -> void:
	var temp := DirAccess.create_temp("game-menu")
	session = root.get_node("GameSession")
	session.save_directory = temp.get_current_dir()
	session.load_settings()
	check(not session.modern_rules, "Fresh settings did not default to the original rules")
	session.scroll_margin = 0
	session.display_effects = true
	session.swap_instruments = false
	await setup()
	var track: int = session.music_track
	var system = sea.get_node("%GameMenu")
	var slots = sea.get_node("%SaveSlots")
	sea.get_node("%System").pressed.emit()
	check(system.visible and system.get_node("%Settings").has_focus(), "Missing system controls")
	var before: Dictionary = session.story.duplicate(true)
	press("ui_accept")
	var settings = system.get_node("SettingsPanel")
	check(settings.visible and settings.get_node("%MusicVolume").has_focus() and session.music_track == track,
			"In-game settings changed the sea cue or did not focus the volume")
	check(settings.get_node("%OriginalRules").button_pressed and not settings.get_node("%ModernRules").button_pressed,
			"Gameplay options did not reflect the original rules")
	settings.get_node("%ModernRules").grab_focus()
	press("ui_accept")
	check(settings.get_node("%ModernRules").button_pressed and not settings.get_node("%OriginalRules").button_pressed,
			"Gameplay options were not mutually exclusive")
	sea.sail(2)
	settings.get_node("%DisplayEffects").button_pressed = false
	settings.get_node("%Swap").button_pressed = true
	settings.get_node("%Pointer").value = 4
	settings.get_node("%Scroll").value = 3
	press("ui_cancel")
	check(system.visible and system.get_node("%Settings").has_focus() and not settings.visible,
			"Cancel did not return to the system menu")
	check(sea.get_node("Heading").anchor_left == 1 and sea.get_node("Navigation").anchor_left == 0
			and not sea.is_processing(), "Layout or display setting did not apply")
	session.modern_rules = false
	session.pointer_level = 0
	session.scroll_margin = 0
	session.load_settings()
	check(session.modern_rules and session.pointer_level == 4 and session.scroll_margin == 3, "Settings did not persist")
	var guide: Button = system.get_node("%Guide")
	guide.grab_focus()
	press("ui_accept")
	check(system.get_node("%More").has_focus() and system.get_node("%Notes").is_visible_in_tree()
			and not system.get_node("%Steps").visible, "Missing optional sailing guide")
	press("ui_accept")
	check(system.get_node("%Steps").is_visible_in_tree(), "Cannot expand the sailing guide")
	press("ui_cancel")
	check(guide.has_focus() and session.story == before, "Sailing guide advanced the voyage or lost focus")
	sea._track_ship(Vector2(8, -100))
	check(sea.tracking_offset == Vector2(8, -3 * sea.SEA_TILE_SIZE), "Scroll margin did not clamp independently")
	sea._track_ship(Vector2(-8, 3 * sea.SEA_TILE_SIZE))
	check(sea.tracking_offset == Vector2.ZERO, "Tracking did not return to the center")
	system.get_node("%End").pressed.emit()
	check(system.get_node("%Cancel").has_focus(), "End must default to continuing play")
	press("ui_cancel")
	check(system.get_node("%End").has_focus(), "Cancel left the wrong action selected")
	system.get_node("%Load").pressed.emit()
	check(slots.visible and not slots.writing, "Load did not open the shared slots")
	press("ui_cancel")
	check(system.visible and system.get_node("%Load").has_focus(), "Load cancellation did not restore focus")
	check(before == session.story, "A system operation advanced the voyage")
	system.get_node("%Save").pressed.emit()
	slots.buttons[0].pressed.emit()
	check(not system.visible and not slots.visible and sea.get_node("%Commands").visible,
			"Saving did not restore the voyage controls")
	sea.get_node("%System").pressed.emit()
	system.get_node("%End").pressed.emit()
	system.get_node("%Title").pressed.emit()
	await scene_changed
	var title := current_scene
	check(session.port == null and not session.story.has("voyage"), "End retained the active voyage")
	press("ui_accept")
	title.get_node("%Audio").pressed.emit()
	var preferences = title.get_node("%VolumePanel")
	check(preferences.get_node("%Scroll").value == 3 and preferences.get_node("%Swap").button_pressed
			and preferences.get_node("%ModernRules").button_pressed,
			"The title and in-game settings differ")
	press("ui_cancel")
	choose_captain("joao")
	await scene_changed
	port = current_scene
	check(port.get_node("Bar/Calendar").anchor_left == 1, "Port did not load the chosen layout")
	press("ui_cancel")
	system = port.get_node("%GameMenu")
	port.get_node("%System").pressed.emit()
	system.get_node("%Settings").pressed.emit()
	settings = system.get_node("SettingsPanel")
	settings.get_node("%OriginalRules").button_pressed = true
	settings.get_node("%Swap").button_pressed = false
	settings.get_node("%DisplayEffects").button_pressed = true
	settings.get_node("%Scroll").value = 0
	settings.get_node("%AudioBack").pressed.emit()
	check(port.get_node("Bar/Calendar").anchor_left == 0 and session.display_effects, "Port layout was not restored")
	press("ui_cancel")
	check(port.menu.visible and port.get_node("%System").has_focus(), "Street menu did not resume")
	port.get_node("%System").pressed.emit()
	system.get_node("%Load").pressed.emit()
	port.get_node("%SaveSlots").buttons[0].pressed.emit()
	await scene_changed
	sea = current_scene
	check(session.story.has("voyage") and session.story.time == before.time and session.story.gold == before.gold
			and not session.modern_rules and session.scroll_margin == 0 and not session.swap_instruments, "Slot failed to restore at sea or replaced preferences")
	print("System menu and settings failures: ", failures)
	quit(int(failures != 0))
