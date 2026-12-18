extends Control

const Cache := preload("res://src/steam_cache.gd")
const Language := preload("res://src/game_language.gd")
const RENDERER := "ym2203-render"
const IMPORTER := "import_steam.py"
const STAGES := ["source", "text", "title", "scenarios", "world", "ports", "audio", "arrange", "verify"]

@onready var session := get_node("/root/GameSession")
@onready var original_text: String = %Selected.text
var process := {}
var translation := ""
var pending := ""
var diagnostics := ""
var returning := false


func _ready() -> void:
	set_process(false)
	returning = FileAccess.file_exists(Cache.CATALOG) and not session.steam_cache.invalid
	%Choose.pressed.connect(func(): %GameFolder.popup_centered_ratio())
	%GameFolder.dir_selected.connect(start_import)
	%SelectText.pressed.connect(func(): %TextFile.popup_centered_ratio())
	%TextFile.file_selected.connect(select_text)
	%Japanese.pressed.connect(select_text.bind(""))
	%Back.pressed.connect(_leave)
	%Back.text = get_meta("back" if returning else "quit")
	%Reveal.visible = not session.steam_cache.directory.is_empty()
	%Reveal.pressed.connect(_reveal)
	if FileAccess.file_exists(Cache.DRAFT):
		%TextFile.current_dir = ProjectSettings.globalize_path(Cache.DRAFT.get_base_dir())
	if session.steam_cache.invalid:
		%Status.text = get_meta("invalid")
	elif %Reveal.visible:
		%Status.text = get_meta("installed") % int(session.steam_cache.receipt.translated)
	if not FileAccess.file_exists(_renderer()):
		%AudioNote.show()
	%Choose.grab_focus()


func _reveal() -> void:
	var template := ""
	if not Language.bindings.is_empty():
		if not session.language.prepare_folder():
			%Status.text = get_meta("draft_error")
			return
		template = session.language.directory.path_join(Cache.TEMPLATE)
	if not session.steam_cache.prepare_draft(template):
		%Status.text = get_meta("draft_error")
		return
	var path := ProjectSettings.globalize_path(Cache.DRAFT.get_base_dir())
	%TextFile.current_dir = path
	%Status.text = get_meta("draft")
	if OS.shell_open(path) != OK:
		%Status.text = path


func select_text(path: String) -> void:
	translation = path
	%Selected.text = original_text if path.is_empty() else get_meta("personal") % path.get_file()
	%Japanese.visible = not path.is_empty()
	%Choose.grab_focus()


func _leave() -> void:
	if not process.is_empty():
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
	if OS.has_feature("editor"):
		return ProjectSettings.globalize_path("res://tools")
	return OS.get_executable_path().get_base_dir().path_join("tools")


func _renderer() -> String:
	var name := RENDERER + (".exe" if OS.get_name() == "Windows" else "")
	var path := _tools().path_join(name)
	if OS.has_feature("editor") and not FileAccess.file_exists(path):
		return ProjectSettings.globalize_path("res://build/audio/").path_join(name)
	return path


func start_import(folder: String) -> void:
	if not process.is_empty():
		return
	if not FileAccess.file_exists(folder.path_join("Daikoukai2.exe")):
		%Status.text = get_meta("wrong_folder")
		return
	var script := _tools().path_join(IMPORTER)
	if not FileAccess.file_exists(script):
		%Status.text = get_meta("no_tools")
		return
	# Use the application tools only. Never search the selected game folder for commands.
	pending = Crypto.new().generate_random_bytes(8).hex_encode()
	var output := ProjectSettings.globalize_path(Cache.ROOT + pending)
	var args := PackedStringArray(["-E", "-s", "-B", "-X", "utf8", "-u", script, "--steam", folder, "--output", output])
	if not translation.is_empty():
		args.append_array(["--translation", translation])
	var audio := _renderer()
	if FileAccess.file_exists(audio):
		args.append_array(["--renderer", audio])
	var soundfont := OS.get_environment("DAIKOUKAI2_SOUNDFONT")
	if not soundfont.is_empty():
		args.append_array(["--soundfont", soundfont])
	var python := OS.get_environment("DAIKOUKAI2_PYTHON")
	if not python.is_empty():
		if not python.is_absolute_path() or not FileAccess.file_exists(python):
			%Status.text = get_meta("no_python")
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
		%Status.text = get_meta("no_python")
		return
	diagnostics = ""
	%Status.text = get_meta("source")
	%Progress.value = 0
	_busy(true)


func _busy(active: bool) -> void:
	set_process(active)
	%Progress.visible = active
	for button in [%Choose, %SelectText, %Japanese, %Reveal, %Back]:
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
	_busy(false)
	if code != 0:
		%Status.text = get_meta("failed") % diagnostics.strip_edges().right(200) if not diagnostics.is_empty() else get_meta("no_python")
	elif session.use_materials(pending):
		get_tree().change_scene_to_file(Cache.MENU)
	else:
		%Status.text = get_meta("invalid")
