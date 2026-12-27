extends Node

const PortState := preload("res://src/port_state.gd")
const ScenarioEvent := preload("res://src/scenario_event.gd")
const Voyage := preload("res://src/voyage.gd")
const Diplomacy := preload("res://src/naval_diplomacy.gd")
const Prize := preload("res://src/naval_prize.gd")
const Bank := preload("res://src/bank_account.gd")
const Dock := preload("res://src/dock_storage.gd")
const SteamCache := preload("res://src/steam_cache.gd")
const Language := preload("res://src/game_language.gd")
const SAVE_SCHEMA := "native-session-v1"
const PERIODS_PER_HOUR := 3
const PERIODS_PER_DAY := 24 * PERIODS_PER_HOUR
# MAIN 0x1DAC2 uses the same four-hour lighting schedule in port and at sea.
const DAYLIGHT := ["night", "dawn", "day", "day", "dusk", "night"]
# The opening slice starts at the documented 08:40 street sample, before the first visit.
const JOAO_START_TIME := 8 * PERIODS_PER_HOUR + 2
const JOAO_INITIAL := {
	"route_block": 0, "route_subblock": 0, "time": JOAO_START_TIME, "gold": 0, "met_father": false, "visited_tavern": false,
	"received_funds": false, "received_gift": false, "ship_collected": false, "ship_template": -1, "navigator": -1,
	"carlota_contact": -1, "lucia_contact": -1, "backpack_slot_0": -1,
}
const VOYAGER_INITIAL := {"time": 8 * PERIODS_PER_HOUR, "route_block": 0, "route_subblock": 0, "gold": 0}
const ROUTES := {
	"joao": {"protagonist_id": 0, "port": "lisbon", "bank": "SNR1.MES", "facilities": ["manor", "tavern", "shipyard"],
			"dispatch": {"manor": [0, 7], "tavern": [0, 1], "shipyard": [0, 2]},
			"flag_fields": {0: "met_father", 1: "received_gift", 3: "ship_collected", 4: "visited_tavern", 5: "received_funds"},
			"save": "user://native-session-v1.json", "legacy_save": "user://native-port-v1.json",
			"initial": JOAO_INITIAL},
	"otto": {"protagonist_id": 2, "port": "london", "bank": "SNR3.MES", "facilities": ["palace", "shipyard", "dock", "tavern"],
			"dispatch": {"palace": [29, 5], "shipyard": [29, 2], "dock": [29, 3], "tavern": [29, 1]},
			"flag_fields": {0: "royal_commission", 1: "yard_event", 2: "tavern_invitation", 3: "visit_started", 10: "scouted"},
			"save": "user://native-session-v1-otto.json",
			"initial": {"time": 8 * PERIODS_PER_HOUR, "gold": 0, "royal_commission": false, "yard_event": false, "ship_collected": false, "visit_started": false, "scouted": false,
					"tavern_invitation": false, "ship_template": -1, "navigator": -1, "route_block": 0, "route_subblock": 0,
					"seville_flags": -1, "rank": 0, "backpack_slot_0": -1, "backpack_slot_1": -1, "backpack_slot_2": -1,
					"weapon_flags": 0, "armor_flags": 6, "crew": 0, "water": 0, "food": 0,
					"materials": 0, "ammo": 0, "matthew_role": 0}},
	"catalina": {"protagonist_id": 1, "port": "seville", "bank": "SNR2.MES", "facilities": ["dock"],
			# Initial facility dispatch keys are [port index, ZA_DAT slot].
			"dispatch": {"dock": [1, 3]}, "flag_fields": {0: "catalina_flag_0"},
			"save": "user://native-session-v1-catalina.json",
			# DATA1.LZW entry 15, verified against the new-game path.
			"initial": {"time": 8 * PERIODS_PER_HOUR, "route_block": 0, "route_subblock": 0, "gold": 0, "catalina_flag_0": false}},
	"ernst": {"protagonist_id": 3, "port": "amsterdam", "bank": "SNR4.MES", "flag_fields": {},
			"facilities": ["manor"], "save": "user://native-session-v1-ernst.json", "initial": VOYAGER_INITIAL},
	"pietro": {"protagonist_id": 4, "port": "genoa", "bank": "SNR5.MES", "flag_fields": {},
			"facilities": ["tavern"], "save": "user://native-session-v1-pietro.json", "initial": VOYAGER_INITIAL},
	"ali": {"protagonist_id": 5, "port": "istanbul", "bank": "SNR6.MES", "flag_fields": {},
			"facilities": ["shipyard"], "save": "user://native-session-v1-ali.json", "initial": VOYAGER_INITIAL},
}

enum AudienceStep { MISSION, ROUTE, COMMON, SERVICES }

var route := "joao"
var intro_seen := false
var save_directory := "user://"
var port: PortState
var story := JOAO_INITIAL.duplicate()
var other_sessions := {}
var port_ocean: Voyage
const MEDIA := "res://assets/generated/scenarios/media/"
const AUDIO := "res://assets/generated/audio/"
const MODERN_AUDIO := AUDIO + "modern/"
const MENU_TRACK := 3
# MAIN 0x1F708 selects by the trade region at market byte 0x21.
const PORT_TRACKS := [10, 10, 10, 11, 12, 11, 11, 11, 11, 12, 13, 14, 14]
const FANFARE := 21
const FADE_SECONDS := 0.32
var music: AudioStreamPlayer
var music_loops := {}
var _voice_loops := {}
var music_track := -1
var music_volume := 0.65
var modern_music := true
var modern_rules := false
var effect_volume := 0.75
# MAIN 0x257C7 bounds the pointer and sea scrolling settings independently.
const POINTER_LIMIT := 4
const SCROLL_LIMIT := 10
const SETTINGS_FILE := "audio.cfg"
var display_effects := true
var swap_instruments := false
var pointer_level := 2
var scroll_margin := 0
var _music_directory := AUDIO
var _previous: AudioStreamPlayer
var _transition: Tween
var _follow_up := -1
var _effects: AudioStreamPlayer
var ending_save_path := ""
var steam_cache := SteamCache.new()
var language := Language.new()


# The startup menu enters the tree before autoloads receive _ready().
func _enter_tree() -> void:
	steam_cache.restore()
	load_settings()
	get_tree().node_added.connect(language.translate_node)
	get_tree().auto_accept_quit = false
	get_tree().root.close_requested.connect(quit_game)


func use_materials(id: String, restore_language := false) -> bool:
	var selected := ""
	if restore_language:
		# The old cache could not be mounted at startup. Use the saved choice,
		# not the temporary language of the import screen.
		var settings := ConfigFile.new()
		if settings.load(save_directory.path_join(SETTINGS_FILE)) == OK:
			selected = settings.get_value("display", "language", "")
	if not steam_cache.activate(id):
		return false
	stop_music()
	music_loops.clear()
	_voice_loops.clear()
	ScenarioEvent.programs.clear()
	var draft = steam_cache.receipt.get("translation_file", "")
	if draft is String and not draft.is_empty():
		selected = draft
	language.configure(steam_cache, selected)
	if not language.prepare_folder():
		push_warning("Cannot create the local translation template. Retry from Settings.")
	_clear_text_cache()
	# Keep a saved preference when a draft needs review against new source text.
	if language.current == selected or (selected.is_empty() and FileAccess.file_exists(save_directory.path_join(SETTINGS_FILE))):
		save_settings()
	intro_seen = false
	return true


func _clear_text_cache() -> void:
	ScenarioEvent.people.clear()
	ScenarioEvent.Records.tables.clear()
	port_ocean = null


func change_language(id: String) -> bool:
	if not language.select(id):
		return false
	_clear_text_cache()
	return true


func quit_game() -> void:
	stop_music()
	if _effects:
		_effects.stop()
		_effects.stream = null
	# A scene timer can count the whole frame preceding the stop. Give the
	# audio thread two actual mix periods to retire stopped WAV playbacks.
	var mix_period := AudioServer.get_time_since_last_mix() + AudioServer.get_time_to_next_mix()
	var deadline := Time.get_ticks_msec() + ceili(2.0 * mix_period * 1000)
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	get_tree().quit()


func load_settings() -> void:
	var settings := ConfigFile.new()
	modern_rules = false
	if settings.load(save_directory.path_join(SETTINGS_FILE)) == OK:
		var modern = settings.get_value("gameplay", "modern_rules", false)
		modern_rules = modern is bool and modern
		modern_music = settings.get_value("audio", "modern_music", true)
		set_volume(settings.get_value("audio", "music", music_volume), settings.get_value("audio", "effects", effect_volume))
		display_effects = settings.get_value("display", "effects", true)
		swap_instruments = settings.get_value("display", "swap", false)
		pointer_level = clampi(settings.get_value("controls", "pointer", 2), 0, POINTER_LIMIT)
		scroll_margin = clampi(settings.get_value("controls", "scroll", 0), 0, SCROLL_LIMIT)
	language.configure(steam_cache, settings.get_value("display", "language", ""))


func settings_config() -> ConfigFile:
	var settings := ConfigFile.new()
	settings.set_value("gameplay", "modern_rules", modern_rules)
	settings.set_value("audio", "music", music_volume)
	settings.set_value("audio", "modern_music", modern_music)
	settings.set_value("audio", "effects", effect_volume)
	settings.set_value("display", "effects", display_effects)
	settings.set_value("display", "language", language.current)
	settings.set_value("display", "swap", swap_instruments)
	settings.set_value("controls", "pointer", pointer_level)
	settings.set_value("controls", "scroll", scroll_margin)
	return settings


func save_settings() -> void:
	if settings_config().save(save_directory.path_join(SETTINGS_FILE)) != OK:
		push_warning("Unable to save game settings.")


func place_instruments(left: Control, right: Control) -> void:
	# Flip the upper panels about the center without mirroring labels or artwork.
	if swap_instruments == (left.anchor_left == 1.0):
		return
	for panel in [left, right]:
		var edge: float = 1.0 - panel.anchor_left
		var start: float = -panel.offset_right
		var end: float = -panel.offset_left
		panel.anchor_left = edge
		panel.anchor_right = edge
		panel.offset_left = start
		panel.offset_right = end


func set_volume(background: float, effects: float) -> void:
	music_volume = clampf(background, 0.0, 1.0)
	effect_volume = clampf(effects, 0.0, 1.0)
	if music:
		_end_transition()
		music.volume_linear = music_volume
	if _effects:
		_effects.volume_linear = effect_volume


func play_effect(index: int) -> void:
	var path := AUDIO + "effect-%d.wav" % index
	if effect_volume <= 0.0 or not FileAccess.file_exists(path):
		return
	if not _effects:
		_effects = AudioStreamPlayer.new()
		add_child(_effects)
	_effects.volume_linear = effect_volume
	_effects.stream = AudioStreamWAV.load_from_file(path)
	_effects.play()


func _exit_tree() -> void:
	stop_music()


func _end_transition() -> void:
	if _transition:
		_transition.kill()
		_transition = null
	if is_instance_valid(_previous):
		_previous.stop()
		_previous.stream = null


func stop_music() -> void:
	_end_transition()
	music_track = -1
	_follow_up = -1
	if is_instance_valid(music):
		music.stop()
		music.stream = null


func play_port_music(index: int) -> void:
	if index < 0 or not load_port_world() or index >= port_ocean.world.ports.size():
		return
	var region := int(port_ocean.world.ports[index].get("trade_region", -1))
	if Voyage.is_supply_port(port_ocean.world.ports[index]):
		play_music(15)
	elif region >= 0 and region < PORT_TRACKS.size():
		play_music(PORT_TRACKS[region])


func play_sailing_music() -> void:
	# MAIN 0xC903 uses the protagonist ID, independent of menu order.
	play_music(4 + int(ROUTES[route].protagonist_id))


func _music_finished(player: AudioStreamPlayer) -> void:
	if player == music and _follow_up >= 0:
		play_music(_follow_up)


func music_path(stem: String) -> String:
	for extension in [".ogg", ".wav"]:
		var path: String = stem + extension
		if FileAccess.file_exists(path):
			return path
	return ""


func _music_clip(stem: String, loop_start: int) -> AudioStream:
	var path := music_path(stem)
	if path.is_empty():
		return null
	if path.get_extension() == "ogg":
		var compressed := AudioStreamOggVorbis.load_from_file(path)
		if compressed and loop_start >= 0:
			compressed.loop_offset = loop_start / compressed.packet_sequence.sampling_rate
			compressed.loop = true
		return compressed
	var stream := AudioStreamWAV.load_from_file(path)
	if stream and loop_start >= 0:
		stream.loop_begin = loop_start
		stream.loop_end = roundi(stream.get_length() * stream.mix_rate)
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	return stream


func _music_stream(track: int, directory: String) -> AudioStream:
	if _voice_loops.has(str(track)):
		var starts: Array = _voice_loops[str(track)]
		var voices := AudioStreamSynchronized.new()
		voices.stream_count = starts.size()
		for channel in starts.size():
			var voice := _music_clip(directory + "voice-%d-%d" % [track, channel], int(starts[channel]))
			if not voice:
				return null
			voices.set_sync_stream(channel, voice)
		return voices
	# MAIN 0x3621C disables looping for the fanfare.
	var start := -1 if track == FANFARE else int(music_loops[str(track)])
	return _music_clip(directory + "track-%d" % track, start)


func play_music(track: int, follow_up := -1, from_position := -1.0) -> void:
	if music and music.playing and music_track == track and from_position < 0.0:
		return
	if music_loops.is_empty():
		_music_directory = AUDIO if FileAccess.file_exists(AUDIO + "music.json") else MEDIA
		var path := _music_directory + "music.json"
		if not FileAccess.file_exists(path):
			return
		music_loops = JSON.parse_string(FileAccess.get_file_as_string(path))
		var voices_path := _music_directory + "voice-loops.json"
		if FileAccess.file_exists(voices_path):
			_voice_loops = JSON.parse_string(FileAccess.get_file_as_string(voices_path))
	if not music_loops.has(str(track)):
		# Older scenario-only imports omit several city and battle cues.
		stop_music()
		return
	var stream: AudioStream
	if modern_music and _music_directory == AUDIO:
		stream = _music_stream(track, MODERN_AUDIO)
	if not stream:
		stream = _music_stream(track, _music_directory)
	if not stream:
		return
	_end_transition()
	var idle := _previous
	_previous = music
	music = idle
	if not music:
		music = AudioStreamPlayer.new()
		music.finished.connect(_music_finished.bind(music))
		add_child(music)
	music.stream = stream
	music_track = track
	_follow_up = follow_up
	music.volume_linear = music_volume
	if _previous and _previous.playing and track != FANFARE:
		music.volume_linear = 0.0
		_transition = create_tween().set_parallel()
		_transition.tween_property(_previous, "volume_linear", 0.0, FADE_SECONDS)
		_transition.tween_property(music, "volume_linear", music_volume, FADE_SECONDS)
		_transition.chain().tween_callback(_end_transition)
	else:
		_end_transition()
	music.play(maxf(from_position, 0.0))


static func ending_checkpoint(save_path: String) -> String:
	return save_path.get_basename() + "-ending.json"


func default_save_path(id: String) -> String:
	return save_directory.path_join(ROUTES[id].save.get_file())


func begin_ending(save_path: String) -> void:
	ending_save_path = ending_checkpoint(save_path)
	get_tree().change_scene_to_file("res://src/ending.tscn")


func end_game() -> void:
	# Unlike switching captains from the street, MAIN 0x258F5 ends this run.
	if get_tree().change_scene_to_file("res://src/main.tscn") == OK:
		port = null
		story = ROUTES[route].initial.duplicate()


func has_active_route(id: String) -> bool:
	return port != null if route == id else other_sessions.get(id, {}).get("port") != null


func start_route(id: String, given: String = "", surname: String = "") -> bool:
	if has_active_route(id) or not select_route(id):
		return false
	# MAIN 0x1A216..0x1A26B saves and restores two separate sailor fields.
	# Only explicit edits override the localized defaults in this playthrough.
	var captain := str(ROUTES[id].protagonist_id)
	if not given.is_empty():
		ScenarioEvent.write_person(story, captain, "name", given)
	if not surname.is_empty():
		ScenarioEvent.write_person(story, captain, "surname", surname)
	return true


func select_route(id: String) -> bool:
	if not ROUTES.has(id):
		return false
	if id == route:
		return true
	stop_music()
	other_sessions[route] = {"port": port, "story": story}
	route = id
	if other_sessions.has(id):
		port = other_sessions[id].port
		story = other_sessions[id].story
		other_sessions.erase(id)
	else:
		port = null
		story = ROUTES[id].initial.duplicate()
	return true


func port_directory(id: String) -> String:
	return "res://assets/generated/ports/%s/" % ROUTES[id].port


func opening_directory(id: String) -> String:
	return "res://assets/generated/scenarios/%s/" % id


func enter_port(definition: Dictionary) -> PortState:
	if port == null:
		port = PortState.new(definition)
		story.discovery_seed = randi()
	return port


@warning_ignore("integer_division")
func lighting_phase() -> String:
	var period := posmod(int(story.time), PERIODS_PER_DAY)
	return DAYLIGHT[period * DAYLIGHT.size() / PERIODS_PER_DAY]


func time_label() -> String:
	var period := int(story.time) % PERIODS_PER_DAY
	return "%02d:%02d" % [floori(float(period) / PERIODS_PER_HOUR), (period % PERIODS_PER_HOUR) * 20]


func load_port_world() -> bool:
	if port_ocean:
		return true
	var ocean := Voyage.new()
	if not ocean.load_world():
		return false
	port_ocean = ocean
	return true


# Evaluate against a copy. The street commits a visit only after its final page.
static func _pending_visit(current: Dictionary) -> Dictionary:
	return {"story": current.duplicate(true), "messages": [], "layouts": [], "suppress_service": false, "route_event": false}


func visit(facility: String, entry: Dictionary, messages: Dictionary) -> Dictionary:
	var period := int(story.time) % PERIODS_PER_DAY
	if facility == "tavern" and period >= 4 * PERIODS_PER_HOUR and period < 8 * PERIODS_PER_HOUR:
		return {"closed": true, "opens_at": 8}
	# MAIN 0x1FA38: shipyard slot 2 shares slot 0's 04:00 to 20:00 hours.
	if facility in ["exchange", "shipyard", "palace", "guild", "bank"] and (period < 4 * PERIODS_PER_HOUR or period >= 20 * PERIODS_PER_HOUR):
		return {"closed": true, "opens_at": 4}
	if facility == "item_shop" and not (period >= 8 * PERIODS_PER_HOUR and period < 20 * PERIODS_PER_HOUR
			or period >= 2 * PERIODS_PER_HOUR and period < 3 * PERIODS_PER_HOUR):
		return {"closed": true, "opens_at": 2 if period < 2 * PERIODS_PER_HOUR or period >= 20 * PERIODS_PER_HOUR else 8}
	if facility == "church" and period < 4 * PERIODS_PER_HOUR:
		return {"closed": true, "opens_at": 4}
	if facility == "fortune_teller" and period < 16 * PERIODS_PER_HOUR:
		return {"closed": true, "opens_at": 16}
	var result := _pending_visit(story)
	# MAIN 0x1FAAE rolls on entry. The clock advances on returning to the street.
	result.duration = 2 + Voyage.GameRandom.service_roll(result.story, 3)
	result.common_event = false
	result.port = int(entry.dispatch[0])
	result.time_period = period
	var date := Voyage.date_at(story.time, PERIODS_PER_DAY)
	result.day_index = int(date.day) - 1
	result.year_index = int(date.year) - 1501
	result.month_index = int(date.month) - 1
	result.protagonist_id = ROUTES[route].get("protagonist_id", -1)
	result.pending_route = {"entry": entry, "messages": messages}
	result.inn = facility == "inn"
	if facility not in ["palace", "manor", "dock", "church"]:
		result.check_standing = true
	var common: Dictionary = entry.get("common", {})
	if not common.is_empty() and (story.get("common_block", 0) or story.get("common_subblock", 0)):
		common = ScenarioEvent.load_entry(ScenarioEvent.COMMON_BANK, story.get("common_block", 0), story.get("common_subblock", 0), entry.dispatch)
		if common.is_empty():
			return {}
	if result.story.has("common_bank"):
		result.story.common_bank.variables[ScenarioEvent.EVENT_VARIABLE] = 0
	if common.get("start", -1) >= 0:
		if not result.story.has("common_bank"):
			result.story.common_bank = ScenarioEvent.new_bank()
		result.execution = ScenarioEvent.new(common, {}, entry.common_text, result.story.common_bank, entry.records)
		_bind_world(result.execution, common)
	return result if advance_visit(result) else {}


func _bind_world(execution: ScenarioEvent, program: Dictionary, world := {}) -> void:
	execution.music_requested.connect(play_music)
	if world.is_empty():
		if not program.instructions.any(func(op): return int(op.get("group_id", -1)) in [0, 1, 8] or op.get("op") in ["commission_ship", "update_fleet_target", "read_free_cargo_space", "load_cargo", "unload_cargo"]):
			return
		if not port_ocean:
			port_ocean = Voyage.new()
			if not port_ocean.load_world():
				port_ocean = null
				return
		world = port_ocean.world
	execution.fleet_orders.world = world


func route_execution(program: Dictionary, messages: Dictionary, result: Dictionary, records := {}, world := {}) -> ScenarioEvent:
	var flags: Dictionary = ROUTES[route].flag_fields if result.story.get("route_block", 0) == 0 else {}
	var execution := ScenarioEvent.new(program, flags, messages, {}, records)
	if not result.story.has("route_bank"):
		result.story.route_bank = ScenarioEvent.new_bank()
	result.story.route_bank.variables[ScenarioEvent.EVENT_VARIABLE] = 0
	execution.bank = result.story.route_bank
	_bind_world(execution, program, world)
	return execution


func advance_visit(result: Dictionary) -> bool:
	if result.has("execution"):
		if not result.execution.advance(result):
			return false
		if result.has("execution"):
			return true # Waiting for the current bank's next page.
	if result.erase("guild_offer"):
		var block = result.story.common_bank.variables[6]
		if not ScenarioEvent._in_range(block, 65536):
			return false
		result.story.common_block = int(block) & 255
		result.story.common_subblock = 0
		result.suppress_service = false
		result.guild_board = result.story.common_block == 0
		return true
	if result.has("audience_step"):
		return _advance_audience(result)
	if result.has("pending_route"):
		var next: Dictionary = result.pending_route
		result.erase("pending_route")
		if not result.common_event:
			var program: Dictionary = next.entry.program
			var pending: Dictionary = result.story
			if pending.get("route_block", 0) > 0 or pending.get("route_subblock", 0) > 0:
				program = ScenarioEvent.load_entry(ROUTES[route].bank, pending.route_block, pending.route_subblock,
						next.entry.dispatch, pending.get("completed_route", -1) == result.protagonist_id)
				if program.is_empty():
					return false
			if program.start >= 0:
				result.execution = route_execution(program, next.messages, result, next.entry.get("records", {}))
				if not result.execution.advance(result):
					return false
				if result.has("execution"):
					return true
			elif pending.has("route_bank"):
				pending.route_bank.variables[ScenarioEvent.EVENT_VARIABLE] = 0
	if result.erase("check_standing"):
		if result.inn:
			result.suppress_service = false # MAIN 0x1FB26 still dispatches inn services after F8.
		if not result.suppress_service and not result.get("show_ending", false):
			_check_standing(result)
	return true


# MAIN 0x1FB38..0x1FBCB checks the current owner after both scenario banks.
@warning_ignore("integer_division")
func _check_standing(result: Dictionary) -> void:
	var pending: Dictionary = result.story
	if not load_port_world():
		return
	var world: Dictionary = port_ocean.world
	var captain := int(result.protagonist_id)
	if not ScenarioEvent._in_range(result.port, world.ports.size()) or not ScenarioEvent._in_range(captain, world.initial_standings.size()):
		return
	var owner := Voyage.Market.flags(pending, world.ports[result.port]) & 7
	if owner >= Diplomacy.STATELESS:
		return
	var standing: Array = pending.get("diplomacy", {}).get("standing", world.initial_standings[captain])
	var rating := int(standing[owner])
	if rating >= 80:
		return
	var rng := Voyage.GameRandom.new(Voyage.GameRandom.service_seed(pending))
	if rng.below(3) != 0 or rng.below(100) <= rating + 20:
		result.warning_country = owner
		result.entry_pages = [838]
	else:
		# MAIN 0x1F904..0x1F9F2. Even a successful escape ends the visit.
		result.suppress_service = true
		var strength := ScenarioEvent.captain_stat(pending, captain, "strength")
		var level := ScenarioEvent.captain_stat(pending, captain, "sword_level")
		if strength + strength * level / 100 >= rng.below(150):
			result.entry_pages = [839, 840, 842, 843]
		else:
			result.entry_pages = [839, 840, 841, 845]
			# The threefold product wraps before signed long division.
			var product := (int(pending.gold) * 3) & 0xffffffff
			if product >= 0x80000000:
				product -= 0x100000000
			pending.gold = (int(pending.gold) - product / 4) & 0xffffffff
			if not pending.has("diplomacy"):
				pending.diplomacy = Diplomacy.initial(world, pending, captain)
			pending.diplomacy.standing[owner] = rating + 20
	pending.scenario_seed = rng.state


# MAIN 0x3146F..0x31499 takes the job kind and its paired parameter.
const GUILD_OFFERS := 3

func begin_guild_offer(result: Dictionary, opening, index: int) -> bool:
	var pending: Dictionary = result.story
	if index < 0 or index >= GUILD_OFFERS or pending.get("common_block", 0) != 0:
		return false
	var bank: Dictionary = pending.common_bank
	var kind = bank.variables[index]
	if not ScenarioEvent._in_range(kind, ScenarioEvent.Records.guild_jobs.size()):
		return false
	var sub := int(kind) + 1
	var entry: Dictionary = opening.facilities.guild
	var program := ScenarioEvent.load_entry(ScenarioEvent.COMMON_BANK, 0, sub, entry.dispatch)
	if program.get("start", -1) < 0:
		return false
	pending.common_subblock = sub
	bank.variables[8] = bank.variables[GUILD_OFFERS + index]
	bank.variables[ScenarioEvent.EVENT_VARIABLE] = 0
	result.suppress_service = false
	result.guild_offer = true
	result.execution = ScenarioEvent.new(program, {}, opening.common_messages, bank, entry.records)
	_bind_world(result.execution, program)
	return advance_visit(result)


# MAIN 0x2CF87..0x2CFE3. Until the audience, another home dock can repeat the notice.
func dock_summons(result: Dictionary) -> Array:
	var pending: Dictionary = result.story
	if pending.get("common_block", 0) != 0 or not pending.has("common_bank"):
		return []
	var flags: Array = pending.common_bank.flags
	if flags[ScenarioEvent.ROYAL_MISSION] or not (flags[ScenarioEvent.SUMMONS_ELIGIBLE] or flags[ScenarioEvent.SUMMONS_HEARD]):
		return []
	var nation := _home_port_nation(result)
	if nation < 0:
		return []
	return [409, 410 + nation, 416]


# Return the player's nation only at one of its current ports.
func _home_port_nation(result: Dictionary) -> int:
	if not load_port_world():
		return -1
	var nation := Diplomacy.player_nation(port_ocean.world, result.story, int(result.protagonist_id))
	var city: Dictionary = port_ocean.world.ports[int(result.port)]
	return nation if nation != Diplomacy.STATELESS and nation == (Voyage.Market.flags(result.story, city) & 7) else -1


# MAIN 0x2F0FD: a rankless citizen needs a summons or an active royal mission.
func palace_admits(result: Dictionary) -> bool:
	if result.story.get("rank", 0) > 0:
		return true
	var home := _home_port_nation(result)
	if not port_ocean:
		return false
	if Diplomacy.player_nation(port_ocean.world, result.story, result.protagonist_id) == Diplomacy.STATELESS:
		return true
	if home < 0 or not result.story.has("common_bank"):
		return false
	var flags: Array = result.story.common_bank.flags
	return flags[ScenarioEvent.SUMMONS_HEARD] or flags[ScenarioEvent.ROYAL_MISSION]


func begin_audience(result: Dictionary, opening) -> bool:
	var pending: Dictionary = result.story
	if not pending.has("common_bank"):
		pending.common_bank = ScenarioEvent.new_bank()
	result.audience_opening = opening
	result.audience_step = AudienceStep.ROUTE
	if pending.common_bank.flags[ScenarioEvent.SUMMONS_HEARD] and _home_port_nation(result) >= 0:
		var mission = pending.common_bank.variables[ScenarioEvent.MISSION_BLOCK]
		if not ScenarioEvent._in_range(mission, 1 << 16):
			return false
		pending.common_block = int(mission) & 0xff
		pending.common_subblock = 0
		result.audience_step = AudienceStep.MISSION
	return _advance_audience(result)


# MAIN 0x2EBB2..0x2EBDB ignores the slot-5 return, then tests each slot-21 return.
func _advance_audience(result: Dictionary) -> bool:
	var opening = result.audience_opening
	var pending: Dictionary = result.story
	while true:
		var step: int = result.audience_step
		if step == AudienceStep.SERVICES or (step == AudienceStep.COMMON and result.suppress_service):
			result.audience_services = step == AudienceStep.SERVICES and not result.suppress_service
			result.erase("audience_opening")
			result.erase("audience_step")
			result.suppress_service = false
			return true
		result.suppress_service = false
		var common := step != AudienceStep.ROUTE
		var bank_id: String = ScenarioEvent.COMMON_BANK if common else ROUTES[route].bank
		var key: Array = opening.facilities.palace.dispatch if step == AudienceStep.MISSION else [result.port, 0x15]
		var program := ScenarioEvent.load_entry(bank_id,
				pending.get("common_block" if common else "route_block", 0),
				pending.get("common_subblock" if common else "route_subblock", 0), key,
				not common and pending.get("completed_route", -1) == result.protagonist_id)
		if program.is_empty():
			return false
		result.audience_step = step + 1
		var records: Dictionary = opening.facilities.palace.get("records", {})
		if common:
			pending.common_bank.variables[ScenarioEvent.EVENT_VARIABLE] = 0
		elif pending.has("route_bank"):
			pending.route_bank.variables[ScenarioEvent.EVENT_VARIABLE] = 0
		if program.start < 0:
			continue
		if common:
			Voyage.Cartography.restore_legacy_pickup(pending)
			result.execution = ScenarioEvent.new(program, {}, opening.common_messages, pending.common_bank, records)
			_bind_world(result.execution, program)
		else:
			result.execution = route_execution(program, opening.messages, result, records)
		if not result.execution.advance(result):
			return false
		if result.has("execution"):
			return true
	return false


func finish_visit(result: Dictionary) -> void:
	story = result.story
	advance_port_time(result.duration)


func advance_port_time(periods: int) -> void:
	while periods > 0:
		var period := int(story.time) % PERIODS_PER_DAY
		var step := mini(periods, PERIODS_PER_DAY - period)
		var new_month := 0
		if period + step == PERIODS_PER_DAY:
			var date := Voyage.date_at(int(story.time) + step, PERIODS_PER_DAY)
			if date.day == 1:
				new_month = date.month
		if (story.has("traffic") or period + step == PERIODS_PER_DAY) and not load_port_world():
			push_error("Missing world for port time advancement.")
			return
		if story.has("traffic"):
			for i in step:
				# MAIN 0x1F583..0x1F687 applies the end time to the whole batch.
				Voyage.Traffic.advance_distant(port_ocean, story, period + i, Rect2i(), port.port_id, period + step)
		story.time += step
		periods -= step
		if period + step == PERIODS_PER_DAY:
			Voyage.Market.settle_day(port_ocean.world, story)
			ScenarioEvent.advance_services(story)
		if new_month:
			Voyage.Market.settle_month(port_ocean.world, story, new_month, ROUTES[route].protagonist_id)



func save_to(path: String) -> bool:
	if not port or story.get("last_battle", {}).get("result") in [5, 7]:
		return false
	var data := {"schema": SAVE_SCHEMA, "route": route, "position": port.snapshot(), "story": story}
	return PortState.write_snapshot(path, data)


static func read_save(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(path)) != OK:
		return {}
	var data = parser.data
	if not data is Dictionary or data.get("schema") != SAVE_SCHEMA or not ROUTES.has(data.get("route")):
		return {}
	return data


func load_from(path: String, require_ending := false) -> bool:
	var data := read_save(path)
	return data.get("route") == route and _restore_save(data, require_ending)


func load_saved_game(path: String) -> bool:
	var data := read_save(path)
	return not data.is_empty() and _restore_save(data, false)


func _restore_save(data: Dictionary, require_ending: bool) -> bool:
	var saved_route: String = data.route
	var definition: Dictionary = ROUTES[saved_route]
	var protagonist: int = definition.protagonist_id
	var candidate = data.get("story")
	if not candidate is Dictionary or (require_ending and candidate.get("completed_route", -1) != protagonist):
		return false
	var restored := {}
	for field in ["trade_fame", "battle_fame", "adventure_fame"]:
		if candidate.has(field):
			if not ScenarioEvent._in_range(candidate[field], 1 << 16):
					return false
			restored[field] = int(candidate[field])
	if candidate.has("completed_route"):
		if candidate.completed_route != protagonist:
			return false
		restored.completed_route = int(candidate.completed_route)
	if candidate.has("cartography"):
		if not Voyage.Cartography.valid(candidate.cartography):
			return false
		restored.cartography = candidate.cartography
		restored.cartography.cells = candidate.cartography.cells.map(func(id): return int(id))
		restored.cartography.reported = int(candidate.cartography.reported)
	if candidate.has("discovery_seed"):
		if not ScenarioEvent._in_range(candidate.discovery_seed, 1 << 32):
			return false
		restored.discovery_seed = int(candidate.discovery_seed)
	if candidate.has("scenario_seed"):
		if not ScenarioEvent._in_range(candidate.scenario_seed, 1 << 32):
			return false
		restored.scenario_seed = int(candidate.scenario_seed)
	if candidate.has("common_block") or candidate.has("common_subblock"):
		var block = candidate.get("common_block", 0)
		var subblock = candidate.get("common_subblock", 0)
		if (not ScenarioEvent._in_range(block, 256) or not ScenarioEvent._in_range(subblock, 256)
				or ScenarioEvent.load_entry(ScenarioEvent.COMMON_BANK, int(block), int(subblock), [0xa2, 0]).is_empty()):
			return false
		restored.common_block = int(block)
		restored.common_subblock = int(subblock)
	if candidate.has("people"):
		if not ScenarioEvent.valid_people(candidate.people):
			return false
		# Before diplomacy is initialized, the player's nation indexes monthly income.
		var flags := int(candidate.people.get(str(protagonist), {}).get("flags", 0))
		if not candidate.has("diplomacy") and (flags & 15) > Diplomacy.STATELESS:
			return false
		restored.people = candidate.people
		for person in restored.people.values():
			for field in person:
				if field not in ScenarioEvent.PERSON_NAMES.values():
					person[field] = int(person[field])
	if candidate.has("port_names"):
		if not candidate.port_names is Dictionary:
			return false
		for key in candidate.port_names:
			var name_value = candidate.port_names[key]
			if (not key is String or str(int(key)) != key or not ScenarioEvent._in_range(int(key), ScenarioEvent.Records.PORT_COUNT)
					or not name_value is String or name_value.strip_edges().is_empty()):
				return false
		restored.port_names = candidate.port_names
	if candidate.has("record_overrides"):
		if not candidate.record_overrides is Dictionary:
			return false
		for key in candidate.record_overrides:
			if not ScenarioEvent.valid_record_override(key, candidate.record_overrides[key]):
				return false
		for id in ScenarioEvent.TAVERN_CONTACTS:
			if candidate.record_overrides.has(ScenarioEvent.CONTACT_ORDER % id) != candidate.record_overrides.has(ScenarioEvent.CONTACT_DAYS % id):
				return false
		restored.record_overrides = candidate.record_overrides
	for key in ["tavern_shared", "tavern_hired", "yard_refused"]:
		if candidate.has(key):
			if not candidate[key] is bool:
				return false
			restored[key] = candidate[key]
	if candidate.has("unsearched_villages"):
		if not candidate.unsearched_villages is Array or candidate.unsearched_villages.size() > ScenarioEvent.Records.RANDOM_VILLAGES:
			return false
		restored.unsearched_villages = []
		for id in candidate.unsearched_villages:
			if not ScenarioEvent._in_range(id, ScenarioEvent.Records.RANDOM_VILLAGES) or int(id) in restored.unsearched_villages:
				return false
			var key := "%d/%d/%d/8" % [Voyage.Shore.VILLAGE_GROUP, id, Voyage.Shore.VILLAGE_FLAGS]
			if not (int(restored.get("record_overrides", {}).get(key, 0)) & Voyage.Shore.CHARTED):
				return false
			restored.unsearched_villages.append(int(id))
	if candidate.has("account_word"):
		if not ScenarioEvent._in_range(candidate.account_word, 65536):
			return false
		restored.account_word = int(candidate.account_word)
	if candidate.has("bank_account"):
		if not Bank.valid(candidate.bank_account):
			return false
		Bank.restore(restored, candidate.bank_account)
	if candidate.has("navigators"):
		if not candidate.navigators is Array or candidate.navigators.size() > ScenarioEvent.ROSTER_SLOTS:
			return false
		restored.navigators = []
		for id in candidate.navigators:
			if id != 255 and not ScenarioEvent._in_range(id, 120):
				return false
			restored.navigators.append(int(id))
	if candidate.has("cargo"):
		if not Prize.valid_cargo(candidate.cargo):
			return false
		restored.cargo = candidate.cargo
	for i in Prize.Equipment.PACK_SLOTS:
		var key := "backpack_slot_%d" % i
		if candidate.has(key):
			if candidate[key] != -1 and not ScenarioEvent._in_range(candidate[key], 256):
				return false
			restored[key] = int(candidate[key])
	if candidate.has("equipment"):
		var catalog = Language.read("res://assets/generated/combat/combat.json")
		if not catalog is Dictionary or not catalog.get("items") is Array or not Prize.Equipment.valid(candidate, catalog.items):
			return false
		restored.equipment = {}
		for key in candidate.equipment:
			restored.equipment[key] = int(candidate.equipment[key])
	if candidate.has("morale"):
		var morale = candidate.morale
		if typeof(morale) not in [TYPE_FLOAT, TYPE_INT] or morale != floor(morale) or morale < 0 or morale > 100:
			return false
		restored.morale = int(morale)
	for key in ["common_bank", "route_bank"]:
		if candidate.has(key):
			var saved = candidate[key]
			if not ScenarioEvent.valid_bank(saved):
				return false
			# JSON numbers are floats. Restore word and address types before dispatch.
			for i in saved.variables.size():
				var word = saved.variables[i]
				saved.variables[i] = [int(word[0]), int(word[1]), int(word[2])] if word is Array else int(word)
			restored[key] = saved
	var initial: Dictionary = definition.initial.duplicate()
	for key in ["ship_collected", "ship_template", "navigator", "crew", "water", "food", "materials", "ammo", "rank", "weapon_flags", "armor_flags",
			"seville_flags", "matthew_role", "carlota_contact", "lucia_contact", "istanbul_contact", "scripted_hull", "scripted_max_hull", "flagship_status", "flagship_guns"]:
		if candidate.has(key) and not initial.has(key):
			initial[key] = JOAO_INITIAL.get(key, 0)
	for key in initial:
		var value = candidate.get(key)
		if key in ["route_block", "route_subblock"] and not candidate.has(key) and (key == "route_block" or saved_route != "otto"):
			value = 0 # Legacy opening saves have implicit chapter indices.
		if key in ["materials", "ammo"] and not candidate.has(key):
			value = 0 # The commissioned ship starts with empty stores of both.
		if key == "ship_collected" and not candidate.has(key):
			value = false # Earlier native-session-v1 saves predate ship collection.
		if typeof(initial[key]) == TYPE_BOOL:
			if typeof(value) != TYPE_BOOL:
				return false
			restored[key] = value
		else:
			if typeof(value) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(value) or value != floor(value):
				return false
			if key == "gold":
				if value < 0 or value > 0xffffffff: # Battle prizes use the full cash word pair.
					return false
			elif key == "time":
				if value < 0 or value > 9007199254740991: # Largest exact JSON integer.
					return false
			elif key in ["food", "water", "crew", "materials", "ammo"]:
				if value < 0 or value > 0xffff:
					return false
			elif key in ["route_block", "route_subblock"]:
				if value < 0 or value > 255:
					return false
			elif value < -1 or value > 255:
				return false
			restored[key] = int(value)
	if candidate.has("storm_guard_until"):
		@warning_ignore("integer_division")
		var limit := int(restored.time) / PERIODS_PER_DAY + Voyage.Conditions.OIL_DAYS + Voyage.Conditions.OIL_VARIATION
		if not ScenarioEvent._in_range(candidate.storm_guard_until, limit):
			return false
		restored.storm_guard_until = int(candidate.storm_guard_until)
	if restored.has("route_block") and ScenarioEvent.load_entry(definition.bank, restored.route_block,
			restored.route_subblock, [0xa0, 1], restored.has("completed_route")).is_empty():
		return false
	if restored.get("ship_collected", false) != candidate.has("flagship"):
		return false
	if candidate.has("crew_split"):
		if not candidate.has("flagship") or not Voyage.Stores.valid_duties(candidate):
			return false
		restored.crew_split = candidate.crew_split
	if candidate.has("flagship"):
		var ship = candidate.flagship
		var commissioned: bool = (saved_route == "joao" and (restored.get("met_father", false) or restored.route_block > 0)) or (saved_route == "otto" and
				(restored.royal_commission or restored.route_block > 0 or restored.route_subblock >= 2)) or saved_route not in ["otto", "joao"]
		if (not commissioned or restored.get("ship_template", -1) < 0 or not ship is Dictionary
				or ship.get("captain_id") != protagonist or ship.get("type_id") != restored.ship_template
				or not ship.get("name") is String or ship.name.strip_edges().is_empty()):
			return false
		restored.flagship = {"type_id": restored.ship_template, "captain_id": protagonist, "name": ship.name}
		if ship.has("figurehead"):
			if not ScenarioEvent._in_range(ship.figurehead, Voyage.Traffic.FIGUREHEADS + 1):
				return false
			restored.flagship.figurehead = int(ship.figurehead)
		if ship.has("layout"):
			restored.flagship.layout = ship.layout
		if ship.has("material"):
			restored.flagship.material = ship.material
		if ship.has("design_slot"):
			if not ScenarioEvent._in_range(ship.design_slot, ScenarioEvent.ScenarioShips.DESIGN_SLOTS):
				return false
			restored.flagship.design_slot = int(ship.design_slot)
		if ship.has("stock"):
			restored.flagship.stock = ship.stock
		if ship.has("source_fleet") or ship.has("source_slot") or ship.has("stock"):
			if not ship.get("source_fleet") is String or not ScenarioEvent._in_range(ship.get("source_slot"), Prize.FLEET_SLOTS):
				return false
			restored.flagship.merge({"source_fleet": ship.source_fleet, "source_slot": int(ship.source_slot)})
	var position = data.get("position")
	if not position is Dictionary or not position.get("port") is String:
		return false
	var target_port: PortState = port if saved_route == route else null
	if not target_port or position.port != target_port.port_id:
		if not position.port.is_valid_filename() or position.port.begins_with("."):
			return false
		target_port = arrival_port(position.port)
		if not target_port:
			return false
	var ocean := Voyage.new()
	var has_condition: bool = candidate.get("flagship", {}).has("condition")
	var has_layout: bool = restored.get("flagship", {}).has("layout")
	if (candidate.has("traffic") or candidate.has("voyage") or candidate.has("last_battle") or has_condition
			or has_layout or restored.get("flagship", {}).has("source_fleet") or restored.get("flagship", {}).has("material")):
		if not restored.has("flagship") or not ocean.load_world():
			return false
		var design := Voyage.Traffic.design(ocean.world, restored.flagship)
		if design.get("type_id", -1) != restored.flagship.type_id:
			return false
		if has_layout and (restored.get("crew", 0) > design.crew_capacity or Voyage.Stores.occupied(restored) > design.hold
				or restored.get("flagship_guns", 0) > restored.flagship.layout.mounts):
			return false
	if candidate.has("voyage_log"):
		if (ocean.world.is_empty() and not ocean.load_world()) or not Voyage.Logbook.valid(candidate.voyage_log, ocean.world):
			return false
		restored.voyage_log = candidate.voyage_log
	if candidate.has("escorts"):
		if not restored.has("flagship") or (ocean.world.is_empty() and not ocean.load_world()) or not Prize.valid_escorts(ocean.world, candidate):
			return false
		restored.escorts = candidate.escorts
	if candidate.has("formation"):
		var count := Voyage.Stores.FLEET_SLOTS
		if not restored.has("flagship") or not candidate.formation is Array or candidate.formation.size() != count:
			return false
		restored.formation = []
		for slot in candidate.formation:
			if not ScenarioEvent._in_range(slot, count) or int(slot) in restored.formation:
				return false
			restored.formation.append(int(slot))
	if candidate.has("used_ships"):
		if (ocean.world.is_empty() and not ocean.load_world()) or not Dock.Yard.valid_stock(ocean.world, candidate.used_ships):
			return false
		restored.used_ships = candidate.used_ships
	if candidate.has("prepared_ships"):
		if not candidate.prepared_ships is Dictionary or (ocean.world.is_empty() and not ocean.load_world()):
			return false
		var designs := {}
		var yards := {}
		if restored.has("flagship") and int(restored.get("flagship_status", 0x10)) & 0x10:
			designs[int(restored.flagship.get("design_slot", 0))] = true
		for key in restored.get("escorts", {}):
			var escort: Dictionary = restored.escorts[key]
			designs[int(escort.get("design_slot", int(key)))] = true
		for key in candidate.prepared_ships:
			var ship = candidate.prepared_ships[key]
			if (str(int(key)) != key or not ScenarioEvent._in_range(int(key), ScenarioEvent.ScenarioShips.DESIGN_SLOTS) or not ship is Dictionary
					or (int(key) >= Prize.FLEET_SLOTS and not ship.has_all(["port", "material", "layout"]))
					or not ScenarioEvent._in_range(ship.get("design_slot"), ScenarioEvent.ScenarioShips.DESIGN_SLOTS)
					or designs.has(int(ship.design_slot)) or candidate.get("escorts", {}).has(key)
					or not ScenarioEvent._in_range(ship.get("type_id"), ocean.world.ship_types.size())
					or (key == "0" and (ship.type_id != restored.ship_template or (restored.has("flagship") and int(restored.get("flagship_status", 0x10)) & 0x10)))):
				return false
			if ship.has("port") or ship.has("name") or ship.has("days") or ship.has("material") or ship.has("layout"):
				if (not ScenarioEvent._in_range(ship.get("port"), ScenarioEvent.Records.STREET_PORT_COUNT)
						or yards.has(int(ship.port)) or not ScenarioEvent._in_range(ship.get("days"), 255)
						or not ship.get("name") is String or ship.name.strip_edges().is_empty()):
					return false
				if (ship.has("material") and not ScenarioEvent._in_range(ship.material, ocean.world.shipyard.materials.size())
						or ship.has("layout") and Voyage.Traffic.design(ocean.world, ship).is_empty()):
					return false
				yards[int(ship.port)] = true
			designs[int(ship.design_slot)] = true
		restored.prepared_ships = candidate.prepared_ships
	if candidate.has("docked_ships"):
		if (not restored.has("flagship") or (ocean.world.is_empty() and not ocean.load_world())
				or not Dock.valid(ocean, restored, candidate.docked_ships)):
			return false
		restored.docked_ships = candidate.docked_ships
	if candidate.has("investments"):
		if not candidate.investments is Dictionary or (ocean.world.is_empty() and not ocean.load_world()):
			return false
		for street in candidate.investments:
			var city := ocean.harbor(street)
			var market = candidate.investments[street]
			if (not city.has("shares") or not market is Dictionary or not ScenarioEvent._in_range(market.get("pending"), Voyage.Market.INVESTMENT_CAP + 1)
					or not ScenarioEvent._in_range(market.get("commerce"), Voyage.Market.DEVELOPMENT_CAP + 1) or market.commerce < city.commercial_value
					or not market.get("shares") is Array or market.shares.size() != city.shares.size()):
				return false
			if market.has("industry") or market.has("industrial_pending"):
				if (not city.has("industry") or not ScenarioEvent._in_range(market.get("industry"), Voyage.Market.DEVELOPMENT_CAP + 1)
						or int(market.industry) < int(city.industry)
						or not ScenarioEvent._in_range(market.get("industrial_pending"), Voyage.Market.INVESTMENT_CAP + 1)):
					return false
				market.industry = int(market.industry)
				market.industrial_pending = int(market.industrial_pending)
			var total := 0
			for share in market.shares:
				if not ScenarioEvent._in_range(share, 101):
					return false
				total += int(share)
			if total > 100:
				return false
			market.shares = market.shares.map(func(v): return int(v))
			market.pending = int(market.pending)
			market.commerce = int(market.commerce)
		restored.investments = candidate.investments
	if candidate.has("market_seed"):
		if not ScenarioEvent._in_range(candidate.market_seed, 1 << 32):
			return false
		restored.market_seed = int(candidate.market_seed)
	if candidate.has("market_indices"):
		if not candidate.market_indices is Dictionary or (ocean.world.is_empty() and not ocean.load_world()):
			return false
		for street in candidate.market_indices:
			var base: Array = ocean.harbor(street).get("market_indices", [])
			var values = candidate.market_indices[street]
			if base.is_empty() or not values is Array or values.size() != base.size():
				return false
			for i in values.size():
				if not ScenarioEvent._in_range(values[i], 101):
					return false
				values[i] = int(values[i])
		restored.market_indices = candidate.market_indices
	if candidate.has("diplomacy"):
		if ((ocean.world.is_empty() and not ocean.load_world()) or not ocean.world.get("nations") is Array
				or not Diplomacy.valid(candidate.diplomacy, ocean.world.nations.size())):
			return false
		restored.diplomacy = candidate.diplomacy
	if candidate.has("last_battle") or candidate.has("captain_stats"):
		var result = candidate.get("last_battle")
		var stats = candidate.get("captain_stats")
		if (not has_condition or not result is Dictionary or not stats is Dictionary
				or not candidate.get("traffic") is Dictionary or ocean.world.is_empty()):
			return false
		var code = result.get("result")
		if not ScenarioEvent._in_range(code, 10) or int(code) not in [1, 2, 3, 4, 6, 8, 9]:
			return false
		if result.has("fleet"):
			if (not ScenarioEvent._in_range(result.get("admiral"), 120) or not ocean.world.fleets.has(result.fleet)
					or not candidate.traffic.get(result.fleet) is Dictionary or not candidate.traffic[result.fleet].has("ships")):
				return false
		elif not ocean.world.fleets.keys().any(func(id): return (ocean.world.fleets[id].admiral == result.get("admiral")
				and candidate.traffic.get(id) is Dictionary and candidate.traffic[id].has("ships"))):
			return false
		var fields := preload("res://src/duel.gd").CAPTAIN_STATS
		if stats.size() != fields.size():
			return false
		restored.captain_stats = {}
		for field in fields:
			if not ScenarioEvent._in_range(stats.get(field), 65536 if field == "sword_experience" else 101):
				return false
			restored.captain_stats[field] = int(stats[field])
		restored.last_battle = {"result": int(result.result), "admiral": int(result.admiral)}
		if result.has("fleet"):
			restored.last_battle.fleet = result.fleet
	if has_condition:
		var type_id := int(restored.flagship.type_id)
		if type_id < 0 or type_id >= ocean.world.ship_types.size():
			return false
		var spec := Voyage.Traffic.design(ocean.world, restored.flagship).duplicate()
		spec.max_hull = int(restored.get("scripted_max_hull", spec.max_hull))
		var condition = candidate.flagship.get("condition")
		if not Voyage.Traffic.valid_condition(condition, spec, true) or condition.size() != Voyage.Traffic.CONDITION.size():
			return false
		if not Voyage.Stores.has_hull(candidate):
			return false
		restored.flagship.condition = {}
		for field in Voyage.Traffic.CONDITION:
			restored.flagship.condition[field] = int(condition[field])
	if candidate.has("traffic"):
		if not Voyage.Traffic.valid(ocean, candidate.traffic):
			return false
		restored.traffic = candidate.traffic
	if candidate.has("sea_event_slots"):
		if (not restored.has("flagship") or (ocean.world.is_empty() and not ocean.load_world())
				or not Voyage.Encounters.valid_history(ocean.world.sea_events, candidate.sea_event_slots)):
			return false
		restored.sea_event_slots = candidate.sea_event_slots.map(func(slot): return int(slot))
	if candidate.has("mooring"):
		var berth = candidate.mooring
		if (candidate.has("voyage") or not berth is Dictionary or (ocean.world.is_empty() and not ocean.load_world())
				or not ScenarioEvent._in_range(berth.get("port"), ocean.world.ports.size())
				or not ScenarioEvent._in_range(berth.get("x"), ocean.dimensions.x)
				or not ScenarioEvent._in_range(berth.get("y"), ocean.dimensions.y)
				or not ScenarioEvent._in_range(berth.get("fx"), Voyage.FRACTIONS)
				or not ScenarioEvent._in_range(berth.get("fy"), Voyage.FRACTIONS)):
			return false
		var at := Vector2i(berth.x, berth.y)
		var city := ocean.arrival_at(at)
		if not ocean.can_sail_at(at) or city.get("id", -1) != berth.port or city.get("street") != position.port:
			return false
		restored.mooring = berth
	if candidate.has("voyage"):
		if not restored.has("flagship") or not restored.has("morale") or restored.get("crew", 0) <= 0:
			return false
		ocean.upgrade_shore_wait(candidate.voyage, restored)
		if not ocean.valid_state(candidate.voyage, restored):
			return false
		restored.voyage = candidate.voyage
		if candidate.voyage.has("passage") and not Voyage.AutoCourse.valid(ocean, restored, candidate.voyage.passage):
			return false
	if not target_port.restore(position):
		return false
	select_route(saved_route)
	port = target_port
	story = restored
	return true


func arrival_port(street: String) -> PortState:
	var data = Language.read("res://assets/generated/ports/%s/port.json" % street)
	if not data is Dictionary or data.get("id") != street or data.get("schema") != "native-port-v1":
		return null
	return PortState.new(data)
