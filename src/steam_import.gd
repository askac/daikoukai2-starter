extends Control

const Cache := preload("res://src/steam_cache.gd")
const Install := preload("res://src/steam_install.gd")
const LOCALES := ["zh-TW", "ja", "en"]
const Language := preload("res://src/game_language.gd")
const RENDERER := "ym2203-render"
const IMPORTER := "import_steam.py"
const STAGES := ["source", "text", "title", "scenarios", "world", "ports", "audio", "arrange", "verify"]

@onready var session := get_node("/root/GameSession")
var locale: String
var preferences := ConfigFile.new()
var folder := ""
var selected_by_user := false
var notice := ""
var notice_args: Array = []
var notice_owner: Node
var process := {}
var translation := ""
var pending := ""
var diagnostics := ""
var returning := false
var reuse_language := false


func _ready() -> void:
	set_process(false)
	returning = FileAccess.file_exists(Cache.CATALOG) and not session.steam_cache.invalid
	%Choose.pressed.connect(_confirm)
	%Browse.pressed.connect(_browse)
	%GameFolder.dir_selected.connect(_select_folder)
	%SelectText.pressed.connect(func(): %TextFile.popup_centered_ratio())
	%TextFile.file_selected.connect(select_text)
	%Japanese.pressed.connect(select_text.bind(""))
	%Back.pressed.connect(_leave)
	%Reveal.visible = not session.steam_cache.directory.is_empty()
	%Reveal.pressed.connect(_reveal)
	if FileAccess.file_exists(Cache.DRAFT):
		%TextFile.current_dir = ProjectSettings.globalize_path(Cache.DRAFT.get_base_dir())
	preferences.load(_preference_file())
	# A player can clear the materials while retaining a translation choice.
	# The saved language may be unavailable until a fresh cache is mounted.
	var game: String = session.language.current
	if not returning:
		var saved := ConfigFile.new()
		if saved.load(session.save_directory.path_join(session.SETTINGS_FILE)) == OK:
			var choice = saved.get_value("display", "language", "")
			if choice is String and not choice.is_empty():
				game = choice
	reuse_language = returning or session.steam_cache.outdated or game != Language.JAPANESE
	var preferred = preferences.get_value("import", "language", "")
	if preferred not in LOCALES:
		preferred = default_locale(game, OS.get_locale_language())
	for i in LOCALES.size():
		%Languages.get_child(i).pressed.connect(_localize.bind(i, true))
	_localize(LOCALES.find(preferred))
	_detect()


func _preference_file() -> String:
	return session.save_directory.path_join(Install.PREFERENCES)


static func default_locale(game: String, system: String) -> String:
	if game == Language.CHINESE or game.begins_with("zh-TW-") or system == "zh":
		return "zh-TW"
	return "ja" if system == "ja" else "en"


func _remember(field: String, value: String) -> void:
	if preferences.get_value("import", field, "") == value:
		return
	preferences.set_value("import", field, value)
	if preferences.save(_preference_file()) != OK:
		push_warning("Could not save import preferences.")


# Import prompts must work before a personal translation can be loaded.
func _localize(index: int, remember := false) -> void:
	locale = LOCALES[index]
	for i in LOCALES.size():
		%Languages.get_child(i).set_pressed_no_signal(i == index)
	if remember:
		_remember("language", locale)
	for item in session.language.extra_text.values():
		if item.id.begins_with("UI/import_prompt:@") or item.id.begins_with("UI/steam_import:@"):
			set_meta(item.id.get_slice(":@", 1), item[locale])
		elif item.id.begins_with("UI/tool_kit:@"):
			$ToolKit.set_meta(item.id.get_slice(":@", 1), item[locale])
	$ToolKit.title = $ToolKit.get_meta("heading")
	%Heading.text = get_meta("heading")
	%Browse.text = get_meta("browse")
	%GameFolder.title = get_meta("folder_title")
	%TextFile.title = get_meta("draft_title")
	%SelectText.text = get_meta("select_text")
	%Japanese.text = get_meta("reset_text")
	%Reveal.text = get_meta("reveal")
	%Back.text = get_meta("back" if returning else "quit")
	%AudioNote.visible = FileAccess.file_exists($ToolKit.MANIFEST) or not FileAccess.file_exists(_renderer())
	%AudioNote.text = get_meta("tool_info" if FileAccess.file_exists($ToolKit.MANIFEST) else "silent")
	_refresh()


func _message(key: String, args: Array = [], source: Node = null) -> void:
	notice = key
	notice_args = args
	notice_owner = source
	_refresh()


func _refresh() -> void:
	%Guide.text = get_meta("missing" if folder.is_empty() else ("manual" if selected_by_user else "found"))
	%Folder.visible = not folder.is_empty()
	%Folder.text = folder.replace("/", "\\") if OS.get_name() == "Windows" else folder
	%Folder.tooltip_text = %Folder.text
	%Choose.text = get_meta("find" if folder.is_empty() else ("again" if returning else "begin"))
	%Selected.text = get_meta("reused" if reuse_language else "original") \
			if translation.is_empty() else get_meta("personal") % translation.get_file()
	%Selected.tooltip_text = translation
	%Japanese.visible = not translation.is_empty()
	if not notice.is_empty():
		var caption: String = (notice_owner if notice_owner else self).get_meta(notice)
		%Status.text = caption if notice_args.is_empty() else caption % notice_args
	elif session.steam_cache.outdated:
		%Status.text = get_meta("outdated")
	elif session.steam_cache.invalid:
		%Status.text = get_meta("invalid")
	else:
		%Status.text = get_meta("installed" if returning else "first")
	%Status.tooltip_text = %Status.text


func _detect() -> void:
	var previous = preferences.get_value("import", "folder", "")
	folder = Install.find(Install.roots(), previous if previous is String else "")
	selected_by_user = not folder.is_empty() and folder == previous
	_message("")
	%Choose.grab_focus()


func _browse() -> void:
	if not folder.is_empty():
		%GameFolder.current_dir = folder
	%GameFolder.popup_centered_ratio()


func _select_folder(path: String) -> void:
	if not Install.available(path):
		_message("wrong_folder")
		%Browse.grab_focus()
		return
	folder = path
	selected_by_user = true
	_message("")
	%Choose.grab_focus()


func _confirm() -> void:
	if folder.is_empty():
		_detect()
	else:
		start_import(folder)


func _reveal() -> void:
	var template := ""
	if not Language.bindings.is_empty():
		if not session.language.prepare_folder():
			_message("draft_error")
			return
		template = session.language.directory.path_join(Cache.TEMPLATE)
	if not session.steam_cache.prepare_draft(template):
		_message("draft_error")
		return
	var path := ProjectSettings.globalize_path(Cache.DRAFT.get_base_dir())
	%TextFile.current_dir = path
	_message("draft")
	if OS.shell_open(path) != OK:
		%Status.text = path


func select_text(path: String) -> void:
	translation = path
	_message("")
	%Choose.grab_focus()


func _leave() -> void:
	if not process.is_empty() or $ToolKit.busy:
		return
	if returning:
		get_tree().change_scene_to_file(Cache.MENU)
	else:
		session.quit_game()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and not %GameFolder.visible and not %TextFile.visible:
		get_viewport().set_input_as_handled()
		_leave()


func _tools() -> String:
	if FileAccess.file_exists($ToolKit.MANIFEST):
		return OS.get_environment("DAIKOUKAI2_PYTHON").get_base_dir()
	var local := ProjectSettings.globalize_path("res://tools")
	if OS.has_feature("editor") or FileAccess.file_exists(local.path_join(IMPORTER)):
		return local
	return OS.get_executable_path().get_base_dir().path_join("tools")


func _renderer() -> String:
	var name := RENDERER + (".exe" if OS.get_name() == "Windows" else "")
	var path := _tools().path_join(name)
	if OS.has_feature("editor") and not FileAccess.file_exists(path):
		return ProjectSettings.globalize_path("res://build/audio/").path_join(name)
	return path


func start_import(path: String) -> void:
	if not process.is_empty() or $ToolKit.busy:
		return
	if not Install.available(path):
		folder = ""
		_message("wrong_folder")
		return
	folder = path
	if FileAccess.file_exists($ToolKit.MANIFEST):
		_disable_buttons(true)
		if not await $ToolKit.prepare_tools(%Status):
			_message($ToolKit.failure, [$ToolKit.detail] if $ToolKit.failure == "problem" else [], $ToolKit)
			_disable_buttons(false)
			return
	var script := _tools().path_join(IMPORTER)
	if not FileAccess.file_exists(script):
		_disable_buttons(false)
		_message("no_tools")
		return
	# Use the application tools only. Never search the selected game folder for commands.
	pending = Crypto.new().generate_random_bytes(8).hex_encode()
	var output := ProjectSettings.globalize_path(Cache.ROOT + pending)
	var args := PackedStringArray(["-E", "-s", "-B", "-X", "utf8", "-u", script, "--steam", folder, "--output", output])
	if not translation.is_empty():
		args.append_array(["--translation", translation, "--translations", ProjectSettings.globalize_path(session.language.directory)])
	var audio := _renderer()
	if FileAccess.file_exists(audio):
		args.append_array(["--renderer", audio])
	var soundfont := OS.get_environment("DAIKOUKAI2_SOUNDFONT")
	if not soundfont.is_empty():
		args.append_array(["--soundfont", soundfont])
	var python := OS.get_environment("DAIKOUKAI2_PYTHON")
	if not python.is_empty():
		if not python.is_absolute_path() or not FileAccess.file_exists(python):
			_busy(false)
			_message("no_python")
			return
	elif OS.get_name() == "Windows":
		var launcher := OS.get_environment("SystemRoot").path_join("py.exe")
		if FileAccess.file_exists(launcher):
			python = launcher
			# Let the Windows launcher select an active virtual environment.
			if OS.get_environment("VIRTUAL_ENV").is_empty():
				args.insert(0, "-3")
		else:
			python = "python.exe"
	else:
		python = "python3"
	process = OS.execute_with_pipe(python, args, false)
	if process.is_empty():
		_busy(false)
		_message("no_python")
		return
	diagnostics = ""
	%Status.text = get_meta("source")
	%Progress.value = 0
	_busy(true)


func _busy(active: bool) -> void:
	set_process(active)
	%Progress.visible = active
	_disable_buttons(active)


func _disable_buttons(active: bool) -> void:
	for button in [%Choose, %Browse, %SelectText, %Japanese, %Reveal, %Back] + %Languages.get_children():
		button.disabled = active
	if not active:
		%Choose.grab_focus()


func _process(_delta: float) -> void:
	var running := OS.is_process_running(process.pid)
	var stdout: FileAccess = process.stdio
	var stderr: FileAccess = process.stderr
	var messages := stdout.get_buffer(4096).get_string_from_utf8()
	diagnostics += stderr.get_buffer(4096).get_string_from_utf8()
	for line in messages.split("\n", false):
		var parts := line.strip_edges().split(" ", false)
		if parts.is_empty() or not parts[0] in STAGES:
			continue
		var stage := STAGES.find(parts[0])
		var step := float(stage)
		var label: String = get_meta(parts[0])
		if parts[0] == "ports" and parts.size() == 3 and parts[2].to_int() > 0:
			step += parts[1].to_float() / parts[2].to_float()
			label = label % [parts[1], parts[2]]
		%Status.text = label
		%Progress.value = step / STAGES.size()
	if running:
		return
	var code := OS.get_process_exit_code(process.pid)
	process = {}
	if code != 0:
		_busy(false)
		if diagnostics.is_empty():
			_message("no_python")
		else:
			_message("failed", [diagnostics.strip_edges().right(200)])
	elif session.use_materials(pending, translation.is_empty()):
		if selected_by_user:
			_remember("folder", folder)
		set_process(false)
		%Progress.value = 1.0
		await $ToolKit.offer_cleanup(%Status)
		get_tree().change_scene_to_file(Cache.MENU)
	else:
		_busy(false)
		_message("invalid")
