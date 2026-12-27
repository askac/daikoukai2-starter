extends SceneTree

const Data := preload("res://src/player_data.gd")
const Cache := preload("res://src/steam_cache.gd")
const Slots := preload("res://src/save_slots.gd")
const Language := preload("res://src/game_language.gd")
const Settings := preload("res://src/settings_panel.tscn")
var failures := 0
var session: Node
var profile: String
var draft: String
var local_template: String
var shared: String
var legacy: String
var settings: String
var backup: String


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, reason: String) -> void:
	if not ok:
		printerr(reason)
		failures += 1


func write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func fixture() -> void:
	session.save_directory = profile
	session.language.directory = profile.path_join("translations")
	check(session.language.prepare_folder(), "No translation template")
	local_template = session.language.directory.path_join(Cache.TEMPLATE)
	draft = session.language.directory.path_join(Cache.DRAFT.get_file())
	write(draft, "{}")
	write(session.language.directory.path_join(Language.CHINESE), "{}")
	settings = profile.path_join(session.SETTINGS_FILE)
	session.modern_rules = true
	session.scroll_margin = 0
	session.save_settings()
	shared = profile.path_join(Slots.path_for(Slots.SHARED_BASE, Slots.SLOT_COUNT - 1))
	legacy = session.default_save_path("catalina")
	session.start_route("catalina")
	session.enter_port(Language.read(session.port_directory(session.route) + "port.json"))
	check(session.save_to(shared) and session.save_to(legacy), "Could not create both save formats")


func transfers() -> void:
	var out := Data.new(session)
	check(out.prepare_export(true, false) and out.export_to(profile), "Could not export template only")
	check(DirAccess.get_files_at(out.destination) == PackedStringArray([Cache.TEMPLATE]), "Unexpected private export")
	var raw := FileAccess.get_file_as_bytes(local_template)
	check(FileAccess.get_file_as_bytes(out.destination.path_join(Cache.TEMPLATE)) == raw, "Modified template content")
	var second := Data.new(session)
	check(second.prepare_export(true, true, session.settings_config()) and second.export_to(profile),
			"Could not export all selected categories: " + second.detail)
	backup = second.destination
	if backup.is_empty():
		return
	check(backup != out.destination and DirAccess.get_files_at(backup).size() == 4, "Wrong backup contents")
	check(second.saves == 2 and not FileAccess.file_exists(backup.path_join(draft.get_file())), "Wrong save selection")
	var previous := FileAccess.get_file_as_bytes(settings)
	session.modern_rules = false
	session.save_settings()
	var changed := FileAccess.get_file_as_bytes(settings)
	write(backup.path_join("unrelated.json"), "{}")
	var config := Data.new(session)
	check(config.prepare_restore(backup, false, true) and config.restore() and config.restart, "Settings restore failed")
	check(FileAccess.get_file_as_bytes(settings) == previous and not FileAccess.file_exists(profile.path_join("unrelated.json")),
			"Settings mismatch or unknown file was imported")
	check(FileAccess.get_file_as_bytes(config.destination.path_join(session.SETTINGS_FILE)) == changed, "No previous settings backup")
	var restore := Data.new(session)
	var saved := FileAccess.get_file_as_bytes(shared)
	session.story.gold = 1234
	session.save_to(shared)
	var before := FileAccess.get_file_as_bytes(shared)
	check(before != saved, "Unchanged test save")
	check(restore.prepare_restore(backup, true, false) and restore.restore() and not restore.restart, "Save restore failed")
	check(FileAccess.get_file_as_bytes(shared) == saved, "Incorrect restored save")
	check(FileAccess.get_file_as_bytes(restore.destination.path_join(shared.get_file())) == before, "Missing previous save")
	check(FileAccess.get_file_as_bytes(settings) == previous and session.story.gold == 1234, "Changed unrelated session data")
	var conflict := Data.new(session)
	check(conflict.prepare_restore(backup, true, true), "No restore plan")
	session.save_settings()
	check(not conflict.restore() and conflict.error == "changed", "Missed settings change during confirmation")
	for file in DirAccess.get_files_at(profile):
		check(not file.contains(".incoming-"), "Left an uncommitted player file")
	check(FileAccess.get_file_as_bytes(shared) == saved and FileAccess.get_file_as_bytes(settings) == changed,
			"Partial restore after a concurrent change")
	var bad := backup.path_join(session.SETTINGS_FILE)
	write(bad, changed.get_string_from_utf8().replace("scroll=0", "scroll=" + str(session.SCROLL_LIMIT + 1)))
	check(not Data.new(session).prepare_restore(backup, true, true), "Accepted out-of-range settings")
	write(bad, changed.get_string_from_utf8() + "\nunknown=true\n")
	check(not Data.new(session).prepare_restore(backup, false, true), "Accepted unknown fields")
	var corrupt := backup.path_join(shared.get_file())
	write(corrupt, JSON.stringify({"schema": session.SAVE_SCHEMA, "route": "catalina", "story": {}}))
	check(not Data.new(session).prepare_restore(backup, true, false), "Incomplete save accepted")
	check(FileAccess.get_file_as_bytes(shared) == saved and FileAccess.get_file_as_bytes(settings) == changed,
			"Invalid backup changed local data")


func ui_checks() -> void:
	for locale in [Language.JAPANESE, Language.CHINESE]:
		check(session.change_language(locale), "Cannot switch test language")
		var ui := Settings.instantiate()
		root.add_child(ui)
		ui.present(false)
		check(not ui.get_node("%DataActions").visible, "Data tools during gameplay")
		ui.present(true)
		var panel = ui.get_node("DataPanel")
		for name in ["ClearData", "ImportData", "ExportData", "ClearData"]:
			var button := ui.get_node("%" + name)
			check(button.is_visible_in_tree() and not button.text.is_empty(), "Missing title setting")
			button.pressed.emit()
			await process_frame
			await process_frame
			check(panel.visible and ui.get_global_rect().encloses(panel.get_global_rect()), "Data panel overflow")
			check(not panel.get_node("%Saves").button_pressed and not panel.get_node("%Settings").button_pressed,
					"Optional data preselected")
			check(panel.get_node("%Template").button_pressed == (name == "ExportData"), "Unexpected template default")
			check(panel.get_node("%Materials").button_pressed == (name == "ImportData"), "Unexpected cache default")
			if name == "ClearData":
				check(panel.get_node("%Proceed").disabled, "Empty clear enabled")
				panel.get_node("%Saves").button_pressed = true
				panel.get_node("%Proceed").pressed.emit()
				await process_frame
				await process_frame
				var dialog = panel.get_node("ToolKit")
				check(dialog.visible and dialog.get_cancel_button().has_focus(), "Destructive operation has focus")
				dialog.get_cancel_button().pressed.emit()
				await process_frame
				await process_frame
				check(not panel.busy and FileAccess.file_exists(shared), "Canceled clear affected files")
			panel.back()
			check(not panel.visible and button.has_focus(), "Did not return to the originating action")
		ui.queue_free()
		await process_frame


func cleanup_checks() -> void:
	var original := FileAccess.get_file_as_string(local_template)
	write(local_template, original + "\n")
	var edited := Data.new(session)
	check(edited.prepare_clear(false, true, false, false) and edited.skipped == 1 and edited.originals.is_empty(),
			"Edited template selected for deletion")
	write(local_template, original)
	var data := Data.new(session)
	check(data.prepare_clear(false, true, false, false) and data.originals.size() == 1, "Blank template missed")
	if OS.get_name() == "Windows":
		check(data.clear() and not FileAccess.file_exists(local_template), "Could not recycle the blank template")
		check(FileAccess.file_exists(shared) and FileAccess.file_exists(settings), "Unexpected save or config loss")
		var personal := Data.new(session)
		check(personal.prepare_clear(false, false, true, true) and personal.saves == 2 and personal.restart,
				"Wrong save cleanup plan")
		check(personal.clear() and not FileAccess.file_exists(settings) and not FileAccess.file_exists(shared)
				and not FileAccess.file_exists(legacy), "Optional data remained")
	check(FileAccess.get_file_as_string(draft) == "{}" and DirAccess.dir_exists_absolute(backup), "Draft or backup removed")


func cache_checks() -> void:
	# Exercise both receipt generations in a copy. Never alter the mounted pack.
	var source: String = session.steam_cache.directory
	if source.is_empty():
		return
	var base := profile.path_join(Cache.ROOT.trim_prefix("user://"))
	var pointer := base.path_join(Cache.ACTIVE.get_file())
	var active := "0123456789abcdef"
	var old := "fedcba9876543210"
	for name in [active, old]:
		var path := base.path_join(name)
		DirAccess.make_dir_recursive_absolute(path)
		for file in [Cache.PACK, Cache.TEMPLATE, Cache.RECEIPT]:
			check(DirAccess.copy_absolute(ProjectSettings.globalize_path(source.path_join(file)), path.path_join(file)) == OK,
					"Cannot make cache fixture")
	var receipt := base.path_join(old).path_join(Cache.RECEIPT)
	var info = JSON.parse_string(FileAccess.get_file_as_string(receipt))
	info.erase("revision")
	write(receipt, JSON.stringify(info))
	write(pointer, active)
	var data := Data.new(session)
	check(data.prepare_clear(true, false, false, false) and data.caches == 2 and data.restart, "Missed a cache generation")
	var extra := base.path_join(active).path_join(".keep.json")
	write(extra, "{}")
	check(not data.clear() and FileAccess.file_exists(pointer), "Removed a cache modified after confirmation")
	var safe := Data.new(session)
	check(safe.prepare_clear(true, false, false, false) and safe.caches == 1 and safe.skipped == 1 and not safe.restart,
			"Selected unknown cache files")
	if OS.get_name() == "Windows":
		check(safe.clear() and not DirAccess.dir_exists_absolute(base.path_join(old)), "Old cache not recycled")
	check(FileAccess.file_exists(pointer) and FileAccess.file_exists(extra) and FileAccess.file_exists(draft),
			"Cleared an unrelated file")


func _run() -> void:
	var temp := DirAccess.create_temp("starter-player")
	session = root.get_node("GameSession")
	if temp == null or Language.bindings.is_empty():
		printerr("Use a profile with imported assets and a writable temp directory")
		quit(1)
		return
	profile = temp.get_current_dir()
	fixture()
	if not failures:
		transfers()
	if not failures:
		await ui_checks()
		cleanup_checks()
		cache_checks()
	print("Player backup, validation, rollback, cleanup and title settings: %d failures" % failures)
	quit(1 if failures else 0)
