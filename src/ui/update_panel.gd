extends PanelContainer

signal closed
signal confirmed

const REPO := "askac/daikoukai2-starter"
const LATEST := "https://api.github.com/repos/" + REPO + "/releases/latest"
const DOWNLOADS := "https://github.com/" + REPO + "/releases/download/"
const HELPER := "res://tools/update.ps1"
const MIB := 1024 * 1024
const MAX_PACKAGE := 256 * MIB
const CHECK_SECONDS := 30
const DOWNLOAD_SECONDS := 600

var release := {}
var request: HTTPRequest
var downloaded := ""
var verified := false
@onready var back: String = %Cancel.text


func _ready() -> void:
	set_process(false)
	%Cancel.pressed.connect(cancel)
	%Action.pressed.connect(_action)


func supported() -> bool:
	return OS.get_name() == "Windows" and FileAccess.file_exists(HELPER) \
			and FileAccess.file_exists("res://.runtime/base.json") \
			and FileAccess.file_exists(ProjectSettings.globalize_path("res://").path_join("../update.json").simplify_path())


# Only the stable, exact Windows asset of this repository may be handed off.
static func candidate(data: Variant, current: String) -> Dictionary:
	if not data is Dictionary or data.get("draft") != false or data.get("prerelease") != false \
			or not data.get("tag_name") is String or not data.get("assets") is Array:
		return {}
	var tag: String = data.tag_name
	var pattern := RegEx.create_from_string(r"^v(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}\z")
	if not pattern.search(tag) or not pattern.search("v" + current):
		return {}
	var number := tag.substr(1)
	var parts := number.split(".")
	var installed := current.split(".")
	for i in parts.size():
		if parts[i].to_int() > installed[i].to_int():
			break
		if parts[i].to_int() < installed[i].to_int() or i == parts.size() - 1:
			return {"newer": false}
	var name := "Daikoukai2-Starter-" + tag + "-windows-x64-base.zip"
	var url := DOWNLOADS + tag + "/" + name
	var result := {}
	for asset in data.assets:
		if not asset is Dictionary or asset.get("name") != name:
			continue
		if not result.is_empty() or asset.get("state") != "uploaded" or asset.get("browser_download_url") != url \
				or not asset.get("digest") is String or not RegEx.create_from_string(r"^sha256:[0-9a-f]{64}\z").search(asset.digest) \
				or typeof(asset.get("size")) not in [TYPE_INT, TYPE_FLOAT] or asset.size <= 0 or asset.size > MAX_PACKAGE \
				or int(asset.size) != asset.size:
			return {}
		result = {"newer": true, "version": number, "url": url, "digest": asset.digest.trim_prefix("sha256:"), "bytes": int(asset.size)}
	return result


func check_release() -> void:
	show()
	%Current.text = get_meta("current") % ProjectSettings.get_setting("application/config/version")
	%Status.text = get_meta("checking")
	%Action.hide()
	%Cancel.grab_focus()
	_start(LATEST)


func _start(url: String) -> void:
	request = HTTPRequest.new()
	add_child(request)
	request.request_completed.connect(_completed.bind(request))
	request.use_threads = true
	request.accept_gzip = false
	request.body_size_limit = MIB if downloaded.is_empty() else release.bytes
	request.timeout = CHECK_SECONDS if downloaded.is_empty() else DOWNLOAD_SECONDS
	request.download_file = downloaded
	%Cancel.text = get_meta("cancel")
	var headers := PackedStringArray(["User-Agent: Daikoukai2-Starter"])
	if request.request(url, headers) != OK:
		_fail()
		return
	set_process(not downloaded.is_empty())


func _process(_delta: float) -> void:
	%Status.text = get_meta("downloading") % [release.version, int(100.0 * request.get_downloaded_bytes() / release.bytes)]


func _stop() -> void:
	set_process(false)
	if request:
		request.cancel_request()
		request.queue_free()
		request = null
	%Cancel.text = back


func _discard() -> void:
	if not downloaded.is_empty() and FileAccess.file_exists(downloaded):
		DirAccess.remove_absolute(downloaded)
	downloaded = ""
	verified = false
	release = {}


func _exit_tree() -> void:
	if request:
		request.cancel_request()
	_discard()


func _fail() -> void:
	_stop()
	%Status.text = get_meta("failed" if downloaded.is_empty() else "invalid")
	%Action.hide()
	_discard()
	%Cancel.grab_focus()


func cancel() -> void:
	_stop()
	_discard()
	hide()
	closed.emit()


func _completed(result: int, status: int, _headers: PackedStringArray, body: PackedByteArray, source: HTTPRequest) -> void:
	if source != request:
		return
	_stop()
	if result != HTTPRequest.RESULT_SUCCESS or status != 200:
		_fail()
		return
	if downloaded.is_empty():
		var parser := JSON.new()
		if parser.parse(body.get_string_from_utf8()) != OK:
			_fail()
			return
		release = candidate(parser.data, ProjectSettings.get_setting("application/config/version"))
		if release.is_empty():
			_fail()
			return
		if not release.newer:
			%Status.text = get_meta("latest")
			return
		%Status.text = get_meta("available") % [release.version, float(release.bytes) / MIB]
		%Action.text = get_meta("download")
	else:
		var file := FileAccess.open(downloaded, FileAccess.READ)
		var size_on_disk := file.get_length() if file else -1
		if file:
			file.close()
		if size_on_disk != release.bytes or FileAccess.get_sha256(downloaded) != release.digest:
			_fail()
			return
		verified = true
		%Status.text = get_meta("ready") % release.version
		%Action.text = get_meta("apply")
	%Action.show()
	%Cancel.grab_focus()


func _action() -> void:
	if verified:
		confirmed.emit()
	elif release.get("newer", false) and not request:
		%Action.hide()
		%Cancel.grab_focus()
		var path := ProjectSettings.globalize_path("res://.runtime/update-%d.zip" % OS.get_process_id())
		var directory := DirAccess.open(path.get_base_dir())
		if not directory or directory.file_exists(path) or directory.is_link(path):
			%Status.text = get_meta("invalid")
			return
		downloaded = path
		_start(release.url)


func launch() -> bool:
	if not verified or not supported():
		return false
	var shell := OS.get_environment("SystemRoot").path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	var args := PackedStringArray(["-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
			ProjectSettings.globalize_path(HELPER), "-WaitFor", str(OS.get_process_id()),
			"-Version", release.version, "-Digest", release.digest])
	if OS.create_process(shell, args, true) <= 0:
		%Status.text = get_meta("launch_failed")
		return false
	verified = false
	downloaded = ""
	%Action.hide()
	%Cancel.disabled = true
	return true
