extends ConfirmationDialog

signal decided(accept: bool)

const MANIFEST := "res://.runtime/base.json"
const HELPER := "res://.runtime/win-base/kit.ps1"
const MIB := 1024 * 1024
# kit.ps1 reserves this exit code for missing or incomplete managed files.
const INCOMPLETE := 2

var busy := false
var detail := ""
var result := -1
var failure := ""


func _ready() -> void:
	title = get_meta("heading")
	get_label().add_theme_color_override("font_color", Color(1, 0.96, 0.84))
	get_label().add_theme_font_size_override("font_size", 14)
	for button in [get_ok_button(), get_cancel_button()]:
		button.theme = preload("res://src/ui/port_buttons.tres")
	confirmed.connect(func(): decided.emit(true), CONNECT_DEFERRED)
	canceled.connect(func(): decided.emit(false), CONNECT_DEFERRED)


func _ask(message: String, accept: String, decline: String) -> bool:
	dialog_text = message
	ok_button_text = get_meta(accept)
	cancel_button_text = get_meta(decline)
	popup_centered()
	get_cancel_button().grab_focus()
	return await decided


func _run(action: String) -> bool:
	var shell := OS.get_environment("SystemRoot").path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	var args := PackedStringArray(["-NoLogo", "-NoProfile", "-NonInteractive", "-ExecutionPolicy",
			"Bypass", "-File", ProjectSettings.globalize_path(HELPER), "-Action", action])
	var job := OS.execute_with_pipe(shell, args, false)
	detail = ""
	result = -1
	if job.is_empty():
		return false
	var output: FileAccess = job.stdio
	var errors: FileAccess = job.stderr
	while OS.is_process_running(job.pid):
		output.get_buffer(4096)
		detail += errors.get_buffer(4096).get_string_from_utf8()
		await get_tree().process_frame
	detail += errors.get_buffer(4096).get_string_from_utf8()
	detail = detail.strip_edges().right(140)
	result = OS.get_process_exit_code(job.pid)
	return result == 0


func inventory() -> Dictionary:
	if not FileAccess.file_exists(MANIFEST) or not FileAccess.file_exists(HELPER):
		return {}
	var data = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
	if not data is Dictionary or not data.get("kit") is Dictionary:
		return {}
	var kit: Dictionary = data.kit
	for key in ["folder", "asset", "sha256"]:
		if not kit.get(key) is String or not kit[key].is_valid_filename():
			return {}
	if not kit.has("bytes") or not kit.has("unpacked"):
		return {}
	return kit


func installed(kit: Dictionary) -> bool:
	return not kit.is_empty() and DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(MANIFEST.get_base_dir().path_join(kit.folder)))


func _prepare(kit: Dictionary, status: Label) -> bool:
	if kit.is_empty():
		detail = MANIFEST
		return false
	var repair := installed(kit)
	if repair:
		status.text = get_meta("checking")
		if await _run("Check"):
			return true
		if result != INCOMPLETE:
			return false
	var path := ProjectSettings.globalize_path("res://").path_join("../").path_join(kit.asset).simplify_path()
	var archive := FileAccess.file_exists(path)
	var local: bool = archive and FileAccess.get_sha256(path) == kit.sha256
	var prompt: String = get_meta("local") if local else get_meta("download") % (float(kit.bytes) / MIB)
	if archive and not local:
		prompt = get_meta("bad_zip") + "\n" + prompt
	if repair:
		prompt = get_meta("incomplete") + "\n" + prompt
	if not await _ask(prompt, "install" if local else "get_tools", "cancel"):
		failure = "stopped"
		return false
	status.text = get_meta("checking" if local else "fetching")
	return await _run("Local" if local else "Download")


func prepare_tools(status: Label) -> bool:
	if not FileAccess.file_exists(MANIFEST):
		return true
	busy = true
	failure = ""
	var ready := await _prepare(inventory(), status)
	if not ready:
		if failure.is_empty():
			failure = "problem"
		status.text = get_meta("problem") % detail if failure == "problem" else get_meta(failure)
	busy = false
	return ready


func recycle(status: Label, after_import := true) -> bool:
	busy = true
	status.text = get_meta("cleaning")
	var removed := await _run("Recycle")
	if not removed and after_import:
		dialog_text = get_meta("retained") % detail
		ok_button_text = get_meta("ok")
		get_cancel_button().hide()
		popup_centered()
		await decided
		get_cancel_button().show()
	busy = false
	return removed


func offer_cleanup(status: Label) -> void:
	var kit := inventory()
	if not installed(kit):
		return
	busy = true
	var prompt: String = get_meta("recycle") % (float(kit.unpacked) / MIB)
	if await _ask(prompt, "remove", "keep"):
		await recycle(status)
	busy = false
