extends SceneTree

const Update := preload("res://src/ui/update_panel.gd")
const Settings := preload("res://src/settings_panel.tscn")
const Language := preload("res://src/game_language.gd")
var failures := 0


func decline_tools(dialog) -> void:
	await process_frame
	check(dialog.visible and dialog.get_cancel_button().has_focus(), "Tool prompt should default to cancel")
	dialog.get_cancel_button().pressed.emit()


func _initialize() -> void:
	call_deferred("_run")


func check(ok: bool, reason: String) -> void:
	if not ok:
		printerr(reason)
		failures += 1


func release(version: String) -> Dictionary:
	var tag := "v" + version
	var name := "Daikoukai2-Starter-" + tag + "-windows-x64-base.zip"
	var asset := {"name": name, "state": "uploaded", "digest": "sha256:" + "test".sha256_text(), "size": 4,
			"browser_download_url": Update.DOWNLOADS + tag + "/" + name}
	return {"draft": false, "prerelease": false, "tag_name": tag, "assets": [asset]}


func response(panel, body: String, status := 200) -> void:
	var source := HTTPRequest.new()
	panel.add_child(source)
	panel.request = source
	panel._completed(HTTPRequest.RESULT_SUCCESS, status, PackedStringArray(), body.to_utf8_buffer(), source)


func _run() -> void:
	var valid := release("0.10.0")
	var mixed := valid.duplicate(true)
	for suffix in ["-tools.zip", ".zip", "-lite.zip"]:
		var other: Dictionary = valid.assets[0].duplicate()
		other.name = other.name.replace("-base.zip", suffix)
		other.browser_download_url = other.browser_download_url.replace("-base.zip", suffix)
		mixed.assets.push_front(other)
	var result := Update.candidate(mixed, "0.9.12")
	check(result.get("url", "") == valid.assets[0].browser_download_url, "Did not choose the Base ZIP")
	mixed.assets.pop_back()
	check(Update.candidate(mixed, "0.9.12").is_empty(), "Offered a tool or legacy ZIP for an update")
	check(result.get("newer", false) and result.bytes == 4, "A newer numeric version was missed")
	for version in ["0.10.0", "0.10.1", "1.0.0"]:
		check(Update.candidate(valid, version) == {"newer": false}, "Offered a downgrade or reinstall")
	for version in ["1.0.0-rc1", "0.1", "1.00.0", "1.0.0\n", "1.0.0/../x", "1.0.0.1"]:
		check(Update.candidate(release(version), "0.9.0").is_empty(), "Invalid version accepted")
	for field in ["draft", "prerelease"]:
		var data := valid.duplicate(true)
		data[field] = true
		check(Update.candidate(data, "0.9.0").is_empty(), "Offered a non-release build")
	for changes in [{"size": 0}, {"size": 0.5}, {"size": Update.MAX_PACKAGE + 1}, {"state": "open"},
			{"name": "other.zip"}, {"name": "Daikoukai2-Starter-v1.0.0-windows-x64-tools.zip"}, {"browser_download_url": "https://example.invalid/asset"},
			{"digest": null}, {"digest": "sha256:" + "z".repeat(64)}]:
		var data := valid.duplicate(true)
		data.assets[0].merge(changes, true)
		check(Update.candidate(data, "0.9.0").is_empty(), "Invalid asset accepted")
	valid.assets.append(valid.assets[0])
	check(Update.candidate(valid, "0.9.0").is_empty(), "Ambiguous release accepted")
	var temp := DirAccess.create_temp("starter-update")
	var session := root.get_node("GameSession")
	session.save_directory = temp.get_current_dir()
	session.language.directory = temp.get_current_dir()
	var draft := FileAccess.open(temp.get_current_dir().path_join(Language.CHINESE), FileAccess.WRITE)
	draft.store_string("{}")
	draft.close()
	for locale in [Language.JAPANESE, Language.CHINESE]:
		check(session.change_language(locale), "Could not select language")
		var settings := Settings.instantiate()
		root.add_child(settings)
		var button := settings.get_node("%CheckUpdate")
		var panel = settings.get_node("UpdatePanel")
		check(not panel.has_node("ToolKit"), "Base updates cannot require import tools")
		settings.present(false)
		check(not button.visible and not panel.request, "Checked for updates during gameplay")
		settings.present(true)
		check(button.visible == panel.supported() and not panel.request, "Update check ran automatically")
		button.show()
		await process_frame
		await process_frame
		var box: Control = settings.get_node("Panel")
		check(settings.get_global_rect().encloses(box.get_global_rect()) and box.size.y <= 400, "Settings overflow")
		var key := "UI/settings_panel/Panel/Margin/Rows/CheckUpdate:text"
		var lang := "zh-TW" if locale == Language.CHINESE else Language.JAPANESE
		check(button.text == session.language.extra_text[key][lang] and not session.language.template.has(key),
				"Supplemental update text did not follow the selected language")
		var kit = preload("res://src/ui/tool_kit.tscn").instantiate()
		root.add_child(kit)
		check(kit.title == session.language.extra_text["UI/tool_kit:@heading"][lang], "Wrong tool prompt language")
		decline_tools(kit)
		check(not await kit._ask(kit.get_meta("download") % 12.3, "get_tools", "cancel"), "Unexpected download consent")
		decline_tools(kit)
		check(not await kit._ask(kit.get_meta("recycle") % 40.0, "remove", "keep"), "Unexpected cleanup consent")
		kit.queue_free()
		box.hide()
		panel.show()
		var action: Button = panel.get_node("%Action")
		var back: Button = panel.get_node("%Cancel")
		for code in [404, 403, 500]:
			response(panel, "{}", code)
			check(not action.visible and not panel.verified, "HTTP error enabled installation")
		response(panel, "<invalid>")
		check(not action.visible, "Invalid response offered a download")
		response(panel, JSON.stringify(release(ProjectSettings.get_setting("application/config/version"))))
		check(not action.visible, "Current version offered a download")
		var next := JSON.stringify(release("100.0.0"))
		var path := temp.get_current_dir().path_join("download.zip")
		for content in ["partial", "fake", "test"]:
			response(panel, next)
			check(action.visible and back.has_focus(), "Missing release offer or unsafe default focus")
			var file := FileAccess.open(path, FileAccess.WRITE)
			file.store_string(content)
			file.close()
			panel.downloaded = path
			response(panel, "")
			check(panel.verified == (content == "test") and action.visible == panel.verified, "Wrong download verdict")
		check(back.has_focus(), "Exit and update must require explicit confirmation")
		settings.close()
		check(not panel.visible and box.visible and button.has_focus() and not FileAccess.file_exists(path),
				"Cancel did not clear the pending update or restore focus")
		settings.queue_free()
		await process_frame
	print("Update metadata, languages, confirmation and cancellation: ", failures, " failures")
	if failures:
		quit(1)
	else:
		await session.quit_game()
