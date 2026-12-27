extends Control

const Voyage := preload("res://src/voyage.gd")
const Event := preload("res://src/scenario_event.gd")
const BattleEvent := preload("res://src/battle_event.gd")
const Opening := preload("res://src/opening.gd")
const ShipArt := preload("res://src/ui/sailing_ship_art.gd")
const Shore := preload("res://src/shore.gd")
const Conditions := Voyage.Conditions
const VIEW := Vector2i(80, 40)
const WAKE_SEGMENTS := 12
const WAKE_LIFETIME := 1.5
const FIRST_SETTLEMENT_TILE := 116
const HIDDEN_FLEET := 0x10 # MAIN 0xB46A, fleet header +41.
const PALETTE_MAX := 15 # MAIN 0xDCCD uses four bits per color component.
const FOG_STEPS := 8.0 # Largest daylight to fog channel difference, DS:A684 and DS:A6E4.
# Perspective at the waterline, with a fixed north-up course.
const WATER_ZOOM := 1.13
const WATER_TILT := 0.88
const DEPTH_FALLOFF := 0.18
@export var perspective := true
# A nautical mile corresponds to one minute of latitude on the chart.
const HALF_MERIDIAN_MINUTES := 180.0 * 60.0
# MAIN 0xB4EF indexes DS:8BD6 by the fleet's eight-way heading.
const SHIP_FACING := [0, 1, 1, 1, 2, 3, 3, 3]
@export_range(0.03, 1.0) var repeat_seconds := 0.12
@onready var session := get_node("/root/GameSession")
@onready var ships_layer: Node2D = $Ships
var ocean := Voyage.new()
var pilot := Voyage.AutoCourse.new()
var coast: ImageTexture
var sea_tiles: Texture2D
var original_tiles: Texture2D
var previous_tiles: Texture2D
var light_phase := ""
var light_time := -1
var light_step := PALETTE_MAX
var light_weather := 0
var ship_sprites: Texture2D
var ship_atlas: Texture2D
var ship_frame_size := 0
var ship_light := Color.WHITE
var scenery: PackedByteArray
var chart_ports := {}
var chart_villages := {}
var surface: ShaderMaterial
var chart_texture: ImageTexture
var chart_image: Image
var hidden_sites := {}
var wave_phase := 0.0
var surface_wind := Vector2.ZERO
var target_surface_wind := Vector2.ZERO
var surface_age := 0.0
var fog_strength := 0.0
var fog_blend := 0.0
var fog_offset := Vector2.ZERO
var wake: Array[Dictionary] = []
var wake_vectors := PackedVector4Array()
var wake_ages := PackedFloat32Array()
const SEA_TILE_SIZE := 16 # DATA1 entry 11 planar terrain tile width.
const FOG_DRIFT_SPEED := SEA_TILE_SIZE * Voyage.HULL_WIDTH # One hull length per second in full wind.
@onready var anchor_format: String = %Anchor.text
@onready var actions: HFlowContainer = $Commands/Actions
@onready var command_padding: Vector2 = %Commands.get_theme_stylebox("panel").get_minimum_size()
var store_readings: Array[Label] = []
var texts := Opening.new()
var event := {}
var hold_time := 0.0
var last_direction := Vector2i.ZERO
var speed_knots := 0
var save_path: String
var arrival := {}
var landings := {}
var voyage_lost := false
var tracking_offset := Vector2.ZERO


func _ready() -> void:
	set_process(false)
	%Save.pressed.connect(_save)
	%Load.pressed.connect(_open_save_slots.bind(false))
	%CourseRose.gui_input.connect(func(input):
		if input is InputEventMouseButton and input.pressed and input.button_index == MOUSE_BUTTON_LEFT:
			_choose_point())
	%SeaTarget.closed.connect(_point_selected)
	%System.pressed.connect(func():
		%Commands.hide()
		%GameMenu.present(%SaveSlots, ocean))
	%GameMenu.settings_changed.connect(_apply_settings)
	%GameMenu.closed.connect(func():
		%Commands.show()
		%System.grab_focus())
	%SaveSlots.closed.connect(_return_from_slots)
	%SaveSlots.saved.connect(func():
		%GameMenu.hide()
		%Status.text = %Status.get_meta("saved")
		_return_from_slots())
	%SaveSlots.loaded.connect(func():
		get_tree().change_scene_to_file("res://src/sailing.tscn" if session.story.has("voyage") else "res://src/port.tscn"))
	%Chart.pressed.connect(func(): get_tree().change_scene_to_file("res://src/world_chart.tscn"))
	%Items.pressed.connect(func():
		if %Equipment.begin(session.story, texts):
			_show_sailing_hud(false))
	%Equipment.closed.connect(func():
		if %Tactics.visible:
			%Contacts.show()
			%Tactics.return_from_item()
			return
		_show_sailing_hud(true)
		_refresh()
		get_viewport().gui_release_focus())
	%FleetCommand.pressed.connect(func():
		if %FleetManifest.begin(session.story, ocean.world, texts):
			%Commands.hide())
	%FleetManifest.closed.connect(func():
		%Commands.show()
		get_viewport().gui_release_focus()
		if session.story.voyage.get("passage", {}).has("port") and not Voyage.AutoCourse.qualified(session.story):
			session.story.voyage.erase("passage")
			%Status.text = texts.page(856, texts.service_messages)
		_refresh())
	%Steer.pressed.connect(func():
		_show_sailing_hud(false)
		%SeaOrders.begin(self))
	%SeaOrders.closed.connect(func():
		_show_sailing_hud(true)
		hold_time = repeat_seconds
		get_viewport().gui_release_focus()
		%Status.text = ""
		_refresh())
	%Hail.pressed.connect(%Contacts.open.bind(self, false))
	%Opponents.pressed.connect(%Contacts.open.bind(self, true))
	%Anchor.pressed.connect(_request_entry)
	%SupplyPort.updated.connect(_refresh)
	%SupplyPort.closed.connect(func():
		_show_sailing_hud(true)
		get_viewport().gui_release_focus()
		_refresh())
	%Land.pressed.connect(_land)
	%Shore.landed.connect(func():
		speed_knots = 0
		%Status.text = "")
	%Shore.updated.connect(_refresh)
	%Shore.closed.connect(_leave_shore)
	%Next.pressed.connect(_advance_event)
	%EventStage.get_node("Next").pressed.connect(_advance_event)
	%ChoiceYes.pressed.connect(_answer.bind(true))
	%ChoiceNo.pressed.connect(_answer.bind(false))
	%ScenarioOptions.selected.connect(_answer)
	%Wait.pressed.connect(sail.bind(-1))
	_setup_stores()
	# Keep the compact deck insets when the port theme changes the button face.
	var plate := actions.get_theme_stylebox("normal", "Button")
	for state in ["hover", "pressed", "disabled"]:
		var face := actions.get_theme_stylebox(state, "Button").duplicate() as StyleBox
		face.content_margin_left = plate.content_margin_left
		face.content_margin_right = plate.content_margin_right
		actions.theme.set_stylebox(state, "Button", face)
	for button: Button in actions.get_children():
		button.custom_minimum_size.y = %Commands.size.y - command_padding.y
	actions.pre_sort_children.connect(_fit_commands)
	$Stores.resized.connect(_fit_commands)
	resized.connect(_fit_commands)
	%NoticeTimer.timeout.connect(%Sighting.hide)
	save_path = session.default_save_path(session.route)
	if not ocean.load_world() or not session.story.has("voyage") or not texts.load_for(session):
		%Status.text = %Status.get_meta("missing_materials")
		set_physics_process(false)
		return
	%EventStage.prepare(texts, _art_texture, true)
	# Reserve the widest localized weather label even in clear skies.
	var weather: Label = %Weather
	var font := weather.get_theme_font("font")
	var font_size := weather.get_theme_font_size("font_size")
	for caption in %Conditions.get_meta("weather"):
		var width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		weather.custom_minimum_size.x = maxf(weather.custom_minimum_size.x, ceilf(width))
	%Hail.visible = not ocean.world.fleets.is_empty()
	%Opponents.visible = %Hail.visible
	coast = ImageTexture.create_from_image(Image.load_from_file(Voyage.DIRECTORY + "coast.png"))
	_index_chart_sites()
	if not ocean.scenery.is_empty():
		scenery = ocean.scenery
		if scenery.size() == ocean.terrain.size():
			sea_tiles = Opening.texture(Voyage.DIRECTORY + "sea-tiles.png")
			if sea_tiles:
				$WaterAndLand.draw.connect(_draw_terrain)
				var mask := Opening.texture(Voyage.DIRECTORY + "sea-water-mask.png")
				var depths := Opening.texture(Voyage.DIRECTORY + "sea-shore-depth.png")
				if mask and depths:
					surface = $WaterAndLand.material
					surface.set_shader_parameter("water_mask", mask)
					surface.set_shader_parameter("shore_depth", depths)
					surface.set_shader_parameter("chart_pixels", Vector2(ocean.dimensions * SEA_TILE_SIZE))
					surface.set_shader_parameter("land_atlas", sea_tiles)
					surface.set_shader_parameter("terrain_grid", sea_tiles.get_size() / SEA_TILE_SIZE)
					surface.set_shader_parameter("settlement_start", float(FIRST_SETTLEMENT_TILE))
					if perspective:
						chart_image = Image.create_from_data(ocean.dimensions.x, ocean.dimensions.y, false, Image.FORMAT_R8, scenery)
						chart_texture = ImageTexture.create_from_image(chart_image)
						surface.set_shader_parameter("chart", chart_texture)
					wake_vectors.resize(WAKE_SEGMENTS)
					wake_ages.resize(WAKE_SEGMENTS)
				else:
					$WaterAndLand.material = null
	ship_sprites = Opening.texture(Voyage.DIRECTORY + "sailing-ships.png")
	ship_atlas = Opening.texture(ShipArt.ATLAS)
	ship_frame_size = ShipArt.frame_size(ship_atlas, Voyage.HEADINGS.size())
	ships_layer.draw.connect(_draw_ships)
	_refresh()
	surface_wind = target_surface_wind
	_apply_settings()
	session.play_sailing_music()
	if session.story.voyage.erase("day_event_pending"):
		_start_day_event()


func _apply_settings() -> void:
	session.place_instruments($Heading, $Navigation)
	_track_ship(Vector2.ZERO)
	if session.display_effects:
		$WaterAndLand.material = surface
		if surface:
			surface.set_shader_parameter("palette_delta", -1.0)
			surface.set_shader_parameter("land_atlas", sea_tiles)
	else:
		_update_lighting()
	set_process(surface != null and session.display_effects)
	if surface and not session.display_effects:
		wake.clear()
		surface.set_shader_parameter("wake_count", 0)
	queue_redraw()


func _track_ship(movement: Vector2) -> void:
	# MAIN 0x35F38..0x35FA6 leaves a margin on both sides of the center.
	# Keep the instrument margin in whole chart cells even on resized views.
	var limit := Vector2.ONE * float(session.scroll_margin * SEA_TILE_SIZE)
	limit = limit.min((size * 0.25 / SEA_TILE_SIZE).floor() * SEA_TILE_SIZE)
	tracking_offset = (tracking_offset + movement).clamp(-limit, limit)


func _setup_stores() -> void:
	for caption in %FleetManifest.get_meta("supplies"):
		var label := Label.new()
		label.text = caption
		label.custom_minimum_size.y = 32 # MAIN 0xC6FB and 0xC737 use a 32-pixel row stride.
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		%Stats.add_child(label)

		var value := Label.new()
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		%Stats.add_child(value)
		store_readings.append(value)


func _fit_commands() -> void:
	# Keep the supplies fixed. Wrap only the port or landing action above
	# the usual orders when the translated row would reach the left panel.
	var gap := actions.get_theme_constant("h_separation")
	var width := command_padding.x - gap
	for button: Button in actions.get_children():
		if button.visible:
			width += button.get_combined_minimum_size().x + gap
	var space: float = size.x + %Commands.offset_right - $Stores.get_rect().end.x - $Stores.offset_left
	%Commands.custom_minimum_size.x = minf(width, space)
	var context: Button = %Anchor if %Anchor.visible else %Land
	if context.visible:
		var target := 0 if width <= space else actions.get_child_count() - 1
		if context.get_index() != target:
			actions.move_child(context, target)


func _art_texture(filename: String) -> Texture2D:
	var path: String = session.opening_directory(session.route) + filename
	return texts.texture(path)


func _sea_page(layout: Dictionary, records: Array, choice := false) -> void:
	%Page.text = texts.pages(records, event.execution.messages, event.execution.bank.variables, event.story)
	%EventStage.show_page("", layout, %Page.text)
	%EventStage.show()
	%EventStage.get_node("Next").visible = not choice
	%Message.visible = choice
	%Page.visible = not choice
	if choice:
		%Message.anchor_bottom = 1.0
		%Message.anchor_top = 0.82
	else:
		%EventStage.get_node("Next").grab_focus()


func _clear_stage() -> void:
	%EventStage.hide()
	%Page.show()
	%Message.anchor_top = 0.34
	%Message.anchor_bottom = 0.7


func _save() -> void:
	if not %Save.is_visible_in_tree():
		return
	if save_path == session.default_save_path(session.route):
		_open_save_slots(true)
		return
	%Status.text = %Status.get_meta("saved" if session.save_to(save_path) else "save_failed")


func _open_save_slots(writing: bool) -> void:
	if not coast or not %Commands.is_visible_in_tree():
		return
	%Commands.hide()
	%SaveSlots.present(writing)


func _return_from_slots() -> void:
	if %GameMenu.visible:
		%GameMenu.resume()
		return
	%Commands.show()
	if %SaveSlots.writing:
		%Save.grab_focus()
	else:
		%Load.grab_focus()


func use_battle_item(id: int) -> void:
	# The no-prelude path still points at the rollback snapshot.
	if is_same(session.story, %Tactics.pre_battle_story):
		session.story = session.story.duplicate(true)
	if %Equipment.begin(session.story, texts, %Tactics.turn, id):
		%Contacts.hide()
		_show_sailing_hud(false)


func start_battle(id: String) -> void:
	var before: Dictionary = session.story
	var prepared = %Tactics.prepare(self, %Contacts.plan)
	if not prepared:
		%Contacts._notice(%Contacts.get_meta("missing_combat"))
		return
	var admiral := int(before.get("traffic", {}).get(id, {}).get("admiral", ocean.world.fleets[id].admiral))
	var dock: Dictionary = texts.facilities.get("dock", {})
	event = BattleEvent.begin(before.duplicate(true), ocean.world, texts.common_messages, texts.messages, dock.get("records", {}),
			session.ROUTES[session.route].flag_fields, session.PERIODS_PER_DAY, BattleEvent.BEFORE, admiral)
	if event.is_empty():
		%Contacts._notice(%Contacts.get_meta("missing_prelude"))
		return
	if event.banks.is_empty():
		event = {}
		%Contacts.start_tactics(before, prepared)
		return
	event.story.voyage.weather_seed = prepared.combat.random.state
	event.pre_battle_story = before
	event.before_battle = true
	event.deployment = prepared
	%Contacts.hide()
	%Message.show()
	%Next.grab_focus()
	_advance_event()


func _answer(value: Variant) -> void:
	if not event.get("choice_pending", false):
		return
	event.answer = value
	%ScenarioOptions.hide()
	%ChoiceYes.hide()
	%ChoiceNo.hide()
	%Next.show()
	if event.has("entry"):
		var automatic: bool = event.entry
		event = {}
		%Message.hide()
		_clear_stage()
		_show_sailing_hud(true)
		get_viewport().gui_release_focus()
		if value:
			_enter_port()
		elif automatic:
			session.story.voyage.erase("passage")
			session.story.voyage.stopped = true
			speed_knots = 0
			_refresh()
		else:
			%Anchor.grab_focus()
		return
	%Next.grab_focus()
	_advance_event()


func finish_battle(opponent_fleet: String, pre_battle_story: Dictionary, diplomacy_notice := -1) -> void:
	# Both Hail (MAIN 0x25157) and Battle (0x25165) return to 0x1F5F0..0x1F5FF.
	# The opponent attacks first on a hostile hail, but only an interception already spent a period.
	var player_command: bool = not %Contacts.plan.is_empty() and (not %Contacts.battle or not %Contacts.plan.incoming)
	# A hail at 23:40 can end a round at period 72. A2 still sees that period
	# on the old date. The sailing loop (0x1F64B..0x1F6BD) then starts day + 1 at zero.
	var story: Dictionary = session.story
	var midnight: bool = player_command and story.time > pre_battle_story.time and int(story.time) % session.PERIODS_PER_DAY == 0
	if midnight:
		story.time -= 1 # Let the pending sail(-1) perform the daily settlement once.
	%Contacts.hide()
	%Contacts.plan = {}
	_refresh()
	%Commands.hide()
	_clear_stage()
	%Message.show()
	%Next.grab_focus()
	if session.story.last_battle.result in [5, 7]:
		voyage_lost = true
		session.play_music(20)
		%Page.text = %Page.get_meta("voyage_ended")
		return
	var dock: Dictionary = texts.facilities.get("dock", {})
	event = BattleEvent.begin(story, ocean.world, texts.common_messages, texts.messages,
			dock.get("records", {}), session.ROUTES[session.route].flag_fields, session.PERIODS_PER_DAY)
	var failed := event.is_empty()
	if midnight:
		event.time_period = session.PERIODS_PER_DAY
	event.pre_battle_story = pre_battle_story
	event.opponent_fleet = opponent_fleet
	event.advance_after_battle = player_command
	if failed:
		_battle_event_error()
		return
	if diplomacy_notice >= 0:
		%Page.text = "\n".join(texts.service_messages[str(diplomacy_notice)])
	else:
		_advance_event()


func _battle_event_error() -> void:
	_clear_stage()
	%Message.show()
	session.story = event.pre_battle_story
	_refresh()
	event = {"notice": true}
	%Page.text = %Page.get_meta("battle_event_failed")


# MAIN 0x14E4C..0x14EDF selects MESSAGE 830..832 or the retreat versions 834..836.
func _victory_message(story: Dictionary, fleet: int) -> int:
	if story.common_bank.variables[Event.EVENT_VARIABLE] != 0 or story.route_bank.variables[Event.EVENT_VARIABLE] != 0:
		return -1
	if story.last_battle.result not in [2, 4, 6]:
		return -1
	var message := 831
	if fleet >= 60:
		message = 830
	elif fleet % 10 in range(1, 5):
		message = 832
	return message + (4 if story.last_battle.result == 2 else 0)


# MAIN 0x1E3F6..0x1E41C schedules a weather change before 0x1F525.
# The clock alone starts a fade on the next period. A forecast hides
# other fleets immediately, but leaves the current palette in place.
func _update_lighting() -> void:
	if not sea_tiles:
		return
	var moment := int(session.story.time)
	var next := light_time >= 0 and moment == light_time + 1
	var flags := int(session.story.voyage.get("conditions", 0))
	var weather := 0 if flags & Conditions.PENDING else flags & Conditions.WEATHER
	if surface and (moment != light_time or weather != light_weather):
		var goal := float(weather == Conditions.FOG)
		fog_strength = move_toward(fog_strength, goal, 1.0 / FOG_STEPS) if next else goal
		if not next or not session.display_effects:
			fog_blend = fog_strength
			surface.set_shader_parameter("fog_strength", fog_blend)
	var phase: String = session.lighting_phase()
	if flags & Conditions.PENDING and (next or moment == light_time):
		phase = light_phase
	elif weather == Conditions.STORM:
		phase = "night"
	elif weather == Conditions.FOG:
		phase = "fog"
	if phase != light_phase:
		previous_tiles = original_tiles
		light_phase = phase
		original_tiles = Opening.texture(Voyage.DIRECTORY + "sea-tiles-%s.png" % phase)
		if surface and phase == "fog":
			# Keep the fog inks bound through the fade back to clear weather.
			surface.set_shader_parameter("fog_atlas", original_tiles)
		light_step = PALETTE_MAX
		if next and previous_tiles and original_tiles and surface:
			light_step = int(weather != 0 or light_weather != 0)
	elif moment != light_time:
		light_step = mini(light_step + 1, PALETTE_MAX) if next else PALETTE_MAX
	light_time = moment
	light_weather = weather
	if session.display_effects:
		return
	$WaterAndLand.material = surface if light_step < PALETTE_MAX else null
	if light_step < PALETTE_MAX:
		surface.set_shader_parameter("land_atlas", previous_tiles)
		surface.set_shader_parameter("palette_delta", float(light_step) / PALETTE_MAX)


func _refresh() -> void:
	_update_lighting()
	var ship: Dictionary = session.story.voyage
	var date := Voyage.date_at(session.story.time, session.PERIODS_PER_DAY)
	var wind_heading := (int(ship.wind) >> 3) & 7
	var wind_strength := int(ship.wind) & 7
	var wind_direction: Vector2i = Voyage.HEADINGS[wind_heading]
	var current_heading := (int(ship.current) >> 3) & 7
	var current_strength := int(ship.current) & 7
	var flags := int(ship.get("conditions", 0))
	var weather := 0 if flags & Conditions.PENDING else flags & Conditions.WEATHER
	var course := int(ship.get("heading", -1))
	%WindRose.show_bearing(wind_direction if wind_strength > 0 else Vector2i.ZERO)
	%CurrentRose.show_bearing(Voyage.HEADINGS[current_heading] if current_strength > 0 else Vector2i.ZERO)
	%CourseRose.show_bearing(Voyage.HEADINGS[course] if course >= 0 else Vector2i.ZERO)
	%Wind.text = str(wind_strength)
	%Current.text = str(current_strength)
	%Course.text = str(course) if course >= 0 else %Course.get_meta("unset")
	%Travel.text = %Travel.get_meta("format") % [speed_knots, ship.days]
	if %Status.text.is_empty():
		if ship.get("passage", {}).has("point"):
			%Status.text = %Status.get_meta("direct") % ship.passage.point
		elif ship.has("passage"):
			var city := int(ship.passage.port)
			%Status.text = %Status.get_meta("automatic") % session.story.get("port_names", {}).get(str(city), ocean.world.ports[city].name)
		elif ship.has("stopped"):
			%Status.text = %Status.get_meta("stopped") if ship.stopped else %Status.get_meta("cruising") % texts.compass_labels[course]
	%Coordinates.text = %Coordinates.get_meta("format") % [ship.x, ship.y]
	if surface:
		target_surface_wind = Vector2(wind_direction).normalized() * (float(wind_strength) / 7.0)
		surface.set_shader_parameter("fog_wind", target_surface_wind)
		var day_fraction: float = float(int(session.story.time) % session.PERIODS_PER_DAY) / session.PERIODS_PER_DAY
		var daylight := smoothstep(-0.12, 0.38, -cos(TAU * day_fraction))
		surface.set_shader_parameter("daylight", daylight)
		surface.set_shader_parameter("storm", weather == Conditions.STORM)
		ship_light = Color("#8196ad").lerp(Color.WHITE, daylight)
		if weather == Conditions.STORM:
			ship_light *= Color("#aabed2")
	%Title.text = session.story.flagship.name
	%Calendar.text = "%d.%02d.%02d　%s" % [date.year, date.month, date.day, session.time_label()]
	# Slot zero leaves the weather field empty while a forecast is pending.
	%Weather.text = %Conditions.get_meta("weather")[weather]
	var warnings := PackedStringArray()
	if flags & Conditions.RATS:
		warnings.append(%Conditions.get_meta("rats"))
	if flags & Conditions.SCURVY:
		warnings.append(%Conditions.get_meta("scurvy"))
	%Conditions.text = "　".join(warnings)
	%Conditions.visible = not warnings.is_empty()
	%FleetStatus.refresh(session.story, Voyage.Traffic.design(ocean.world, session.story.flagship))
	var totals := Voyage.supply_totals(session.story)
	for i in totals.size():
		store_readings[i].text = str(totals[i])
	arrival = {} if ship.has("shore_wait") else ocean.arrival_at(Vector2i(ship.x, ship.y))
	%Anchor.visible = not arrival.is_empty()
	landings = Shore.landings(ocean, ship, scenery, chart_villages, session.story) if arrival.is_empty() else {}
	%Land.visible = not landings.is_empty() or ship.has("shore_wait")
	%Land.text = %Land.get_meta("resume" if ship.has("shore_wait") else "land")
	if not arrival.is_empty():
		%Anchor.text = anchor_format % session.story.get("port_names", {}).get(str(int(arrival.id)), arrival.name)
	queue_redraw()


func _process(delta: float) -> void:
	# Ease the visual wind while the simulation can update it in a single tick.
	surface_wind = surface_wind.lerp(target_surface_wind, 1.0 - exp(-3.0 * delta))
	wave_phase = fposmod(wave_phase + delta * (0.65 + surface_wind.length()), TAU)
	surface.set_shader_parameter("surface_wind", surface_wind)
	surface.set_shader_parameter("wave_phase", wave_phase)
	surface_age += delta
	# Ease each weather step over one steering interval, even while waiting.
	if fog_blend != fog_strength:
		fog_blend = move_toward(fog_blend, fog_strength, delta / (FOG_STEPS * repeat_seconds))
		surface.set_shader_parameter("fog_strength", fog_blend)
	if fog_blend > 0.0:
		# MAIN 0xC3DE uses the downwind bearing. Follow it immediately, even
		# while the waves are still easing out of the previous wind.
		fog_offset += target_surface_wind * (FOG_DRIFT_SPEED * delta)
		surface.set_shader_parameter("fog_offset", fog_offset)
	if not wake.is_empty():
		_update_wake()


func _weather_alerts() -> PackedStringArray:
	var alerts := PackedStringArray()
	for notice in ocean.weather_notices:
		var message: String = texts.page(notice.message, texts.service_messages)
		if notice.has("ship"):
			var name := str(notice.ship)
			message = message % (name.trim_suffix(%ShoreText.get_meta("ship_suffix")) if notice.message == 358 else name)
		if notice.has("rescued"):
			message += texts.page(809, texts.service_messages) % Voyage.Records.display_name([3, notice.rescued, 0], session.story)
		alerts.append(message)
	return alerts


func sail(heading: int, automatic := false) -> void:
	if not coast or voyage_lost or not event.is_empty() or _panel_open():
		return
	if heading >= 0 and session.story.voyage.has("shore_wait"):
		return
	if not automatic and heading >= 0:
		# MAIN 0x25298: steering by hand overrides stop and automatic course.
		session.story.voyage.erase("passage")
		session.story.voyage.erase("stopped")
	var days: int = session.story.voyage.days
	var flags := int(session.story.voyage.get("conditions", 0))
	var previous := _sailing_position()
	var previous_waterline := _waterline(session.story.voyage)
	var payroll := ocean.advance(session.story, heading, session.PERIODS_PER_DAY)
	if ocean.flagship_lost or not Voyage.Stores.has_hull(session.story):
		var date := Voyage.date_at(session.story.time, session.PERIODS_PER_DAY)
		var id := int(session.story.flagship.captain_id)
		var given := Voyage.Records.display_name([3, id, 0], session.story)
		var surname := Voyage.Records.display_name([3, id, 13], session.story)
		_end_voyage(texts.page(1014, texts.service_messages).replace("%w", "%s") % [
				"%02d" % (date.year % 100), date.month, date.day, given, surname, given, surname])
		return
	var alerts := _weather_alerts()
	var new_flags := int(session.story.voyage.get("conditions", 0)) & ~flags
	if new_flags & Conditions.RATS:
		alerts.append(texts.page(473, texts.service_messages))
	if new_flags & Conditions.SCURVY:
		alerts.append(texts.page(474, texts.service_messages))
	var sighting := ocean.observe(session.story, chart_ports, chart_villages) if ocean.encounter == Voyage.Encounters.NONE else {}
	if not sighting.is_empty():
		var notice: String = %Sighting.get_meta("village")
		if sighting.port >= 0:
			var city := int(sighting.port)
			notice = texts.page(381, texts.service_messages) % session.story.get("port_names", {}).get(str(city), ocean.world.ports[city].name)
		if sighting.reward > 0:
			notice += "\n" + texts.page(476, texts.service_messages) % sighting.reward
		alerts.append(notice)
	if not alerts.is_empty():
		%Sighting.text = "\n".join(alerts)
		%Sighting.show()
		%NoticeTimer.start()
	var travel := _wrapped_offset(_sailing_position() - previous)
	var miles_per_pixel := HALF_MERIDIAN_MINUTES / (ocean.dimensions.y * SEA_TILE_SIZE)
	speed_knots = roundi(travel.length() * miles_per_pixel * session.PERIODS_PER_HOUR)
	var position := _waterline(session.story.voyage)
	var movement := _wrapped_offset(position - previous_waterline)
	_track_ship(movement)
	if surface and session.display_effects and heading >= 0 and not movement.is_zero_approx():
		if wake.size() == WAKE_SEGMENTS:
			wake.pop_front()
		var end := position
		if ship_frame_size > 0:
			# Keep the foam behind the larger hull, using the heading when it was made.
			var course := Vector2(Voyage.HEADINGS[heading]).normalized()
			end -= course * (ShipArt.DISPLAY_SIZE * 0.25)
		wake.append({"end": end, "movement": movement, "created": surface_age})
	%Status.text = ""
	# MAIN 0x1D303..0x1D334 reports the monthly payroll at sea.
	if payroll != 0:
		%Status.text = texts.page(572, texts.service_messages) if payroll < 0 else texts.page(574, texts.service_messages).replace("%ld", "%d") % payroll
	_refresh()
	var midnight: bool = days != int(session.story.voyage.days)
	if ocean.encounter >= 0:
		# MAIN 0x35301..0x35347 opens with a warning and two service pages.
		event = {"encounter": ocean.encounter, "page": 0, "midnight": midnight}
		%Commands.hide()
		%Message.anchor_bottom = 0.88
		%Message.anchor_top = 0.57
		session.play_effect(5) # MAIN 0x352BB and 0x352E0 use DS:0C77 twice.
		%Page.text = ocean.world.sea_events.warning
		%Message.show()
		%Next.grab_focus()
	else:
		_after_step(midnight)


func _after_step(midnight: bool) -> void:
	if midnight:
		_start_day_event()
	elif not ocean.attacker.is_empty():
		%Contacts.intercepted(self, ocean.attacker)


func _sailing_position() -> Vector2:
	var ship: Dictionary = session.story.voyage
	return (Vector2(ship.x, ship.y) + Vector2(ship.fx, ship.fy) / Voyage.FRACTIONS) * SEA_TILE_SIZE


func _waterline(ship: Dictionary) -> Vector2:
	# MAIN 0x0B2EA..0x0B37D and 0x0B446..0x0B529 draw from the integer
	# northwest cell. Only movement and speed use the fractional position.
	return (Vector2(ship.x, ship.y) + Vector2.ONE * (Voyage.HULL_WIDTH * 0.5)) * SEA_TILE_SIZE


func _wrapped_offset(offset: Vector2) -> Vector2:
	var width := float(ocean.dimensions.x * SEA_TILE_SIZE)
	offset.x = wrapf(offset.x, -width * 0.5, width * 0.5)
	return offset


func _update_wake() -> void:
	while not wake.is_empty() and surface_age - float(wake[0].created) >= WAKE_LIFETIME:
		wake.pop_front()
	surface.set_shader_parameter("wake_count", wake.size())
	if wake.is_empty():
		return
	var position := _waterline(session.story.voyage) - tracking_offset
	var center := (size * 0.5).floor()
	var bounds := Rect2(center, Vector2.ZERO)
	for i in wake.size():
		var segment := wake[i]
		var end := center + _wrapped_offset(Vector2(segment.end) - position)
		var start := end - Vector2(segment.movement)
		bounds = bounds.expand(start).expand(end)
		wake_vectors[i] = Vector4(start.x, start.y, end.x, end.y)
		wake_ages[i] = (surface_age - float(segment.created)) / WAKE_LIFETIME
	surface.set_shader_parameter("wake_segments", wake_vectors)
	surface.set_shader_parameter("wake_ages", wake_ages)
	surface.set_shader_parameter("wake_bounds", Vector4(bounds.position.x, bounds.position.y, bounds.end.x, bounds.end.y))


func _end_voyage(message: String) -> void:
	voyage_lost = true
	session.play_music(20)
	_show_sailing_hud(false)
	%Sighting.hide()
	ships_layer.hide()
	%Message.show()
	%Page.text = message
	%Next.grab_focus()


func _start_day_event() -> void:
	# MAIN 0x1D890 ends the voyage when the last crew is gone.
	if session.story.crew == 0:
		_end_voyage(texts.page(442, texts.service_messages))
		return
	var program := Event.load_entry(session.ROUTES[session.route].bank, session.story.route_block,
			session.story.route_subblock, [0xa0, session.story.voyage.days],
			session.story.get("completed_route", -1) == session.ROUTES[session.route].protagonist_id)
	if program.get("start") == -1 and session.story.has("route_bank"):
		session.story.route_bank.variables[Event.EVENT_VARIABLE] = 0
	if not program.is_empty() and program.start >= 0:
		var date := Voyage.date_at(session.story.time, session.PERIODS_PER_DAY)
		event = {"story": session.story.duplicate(true), "messages": [], "layouts": [], "route_event": false,
				"protagonist_id": int(session.story.flagship.captain_id), "port": 255, "year_index": int(date.year) - 1501,
				"month_index": int(date.month) - 1, "day_index": int(date.day) - 1, "time_period": int(session.story.time) % session.PERIODS_PER_DAY}
		event.execution = session.route_execution(program, texts.messages, event, texts.facilities.get("dock", {}).get("records", {}), ocean.world)
		%Commands.hide()
		%Message.show()
		%Next.grab_focus()
		_advance_event()


func _advance_event() -> void:
	if voyage_lost:
		session.port = null
		session.story = session.ROUTES[session.route].initial.duplicate(true)
		get_tree().change_scene_to_file("res://src/main.tscn")
		return
	if event.is_empty():
		return
	if event.has("encounter"):
		if event.page < Voyage.Encounters.PAGES:
			if event.page == 0:
				session.play_effect(5)
			var page := Voyage.Encounters.FIRST_MESSAGE + Voyage.Encounters.PAGES * int(event.encounter) + int(event.page)
			%Page.text = texts.page(page, texts.service_messages)
			event.page += 1
			return
		var midnight: bool = event.midnight
		event = {}
		%Message.hide()
		_clear_stage()
		%Commands.show()
		get_viewport().gui_release_focus()
		_after_step(midnight)
		return
	while event.has("execution") or not event.get("banks", []).is_empty():
		if not event.has("execution"):
			event.execution = event.banks.pop_front()
			event.execution.music_requested.connect(session.play_music)
		if not event.execution.advance(event):
			if event.has("pre_battle_story"):
				_battle_event_error()
			else:
				%Page.text = %Page.get_meta("sea_event_failed")
			return
		if event.has("execution"):
			if event.get("choice_pending", false):
				if event.has("prompt_messages"):
					_sea_page(event.prompt_layout, event.prompt_messages, true)
				else:
					%Message.show()
					if %EventStage.visible:
						%EventStage.get_node("Next").hide()
						%Page.hide()
						%Message.anchor_bottom = 1.0
						%Message.anchor_top = 0.82
				%Next.hide()
				var options: PackedStringArray = event.get("option_labels", PackedStringArray())
				%ChoiceYes.visible = options.is_empty()
				%ChoiceNo.visible = options.is_empty()
				%ScenarioOptions.present(options)
				if options.is_empty():
					%ChoiceYes.grab_focus()
				return
			var layout: Dictionary = event.layouts.back()
			_sea_page(layout, layout.get("preceding", []) + [event.messages.back()])
			return
		if event.has("before_battle") and event.get("suppress_service", false):
			event.banks.clear()
	_clear_stage()
	%Message.show()
	if event.has("story"):
		session.story = event.story
	if event.get("show_ending", false):
		session.begin_ending(save_path)
		return
	if event.has("before_battle"):
		var before: Dictionary = event.pre_battle_story
		var interrupted: bool = event.get("suppress_service", false)
		var parley: bool = not interrupted and not session.story.route_bank.variables[Event.EVENT_VARIABLE] and not session.story.common_bank.variables[Event.EVENT_VARIABLE]
		var prepared = event.deployment
		prepared.combat.random.state = int(session.story.voyage.weather_seed)
		event = {}
		%Message.hide()
		%Contacts.start_tactics(before, prepared, parley, interrupted)
		if interrupted and %Tactics.turn:
			%Tactics.turn.outcome = "scenario_interrupted"
			%Tactics._finish()
			%Tactics.back()
		return
	var advance_after_battle: bool = event.get("advance_after_battle", false)
	if event.has("opponent_fleet"):
		var message := _victory_message(session.story, int(event.opponent_fleet))
		if message >= 0:
			event = {"notice": true, "advance_after_battle": advance_after_battle}
			%Page.text = "\n".join(texts.service_messages[str(message)])
			return
	event = {}
	%Message.hide()
	session.play_sailing_music()
	%Commands.show()
	get_viewport().gui_release_focus()
	if advance_after_battle:
		sail(-1)
	else:
		_refresh()


func _show_sailing_hud(enabled: bool) -> void:
	for panel in [$Heading, $Navigation, $Stores, %Commands, %Status]:
		panel.visible = enabled


# MAIN 0x202CD and 0x202A0 use the same confirmation for both commands.
func _request_entry(automatic := false) -> void:
	if not %Anchor.is_visible_in_tree() or arrival.is_empty() or not event.is_empty():
		return
	event = {"entry": automatic, "choice_pending": true}
	_show_sailing_hud(false)
	_clear_stage()
	%Message.anchor_top = 0.6
	%Message.anchor_bottom = 0.96
	var label: String = session.story.get("port_names", {}).get(str(int(arrival.id)), arrival.name)
	%Page.text = texts.page(365, texts.service_messages) % label
	%Next.hide()
	%ChoiceYes.show()
	%ChoiceNo.show()
	%Message.show()
	%ChoiceYes.grab_focus()


func _enter_port() -> void:
	if %Anchor.is_visible_in_tree() and not arrival.is_empty() and event.is_empty():
		if Voyage.is_supply_port(arrival):
			if %SupplyPort.begin(arrival, ocean, texts):
				session.story.voyage.erase("passage")
				session.story.voyage.erase("stopped")
				%Status.text = ""
				Voyage.Logbook.arrive(session.story, arrival)
				Voyage.credit_arrival(session.story)
				speed_knots = 0
				_show_sailing_hud(false)
				_refresh()
			return
		var street = session.arrival_port(arrival.street)
		if street:
			Voyage.Logbook.arrive(session.story, arrival)
			Voyage.credit_arrival(session.story)
			Voyage.chart_port(session.story, arrival)
			session.Dock.Yard.arrive(session.story, ocean.world, arrival)
			var ship: Dictionary = session.story.voyage
			session.story.mooring = {"port": int(arrival.id), "x": ship.x, "y": ship.y, "fx": ship.fx, "fy": ship.fy}
			session.story.erase("voyage")
			session.port = street
			get_tree().change_scene_to_file("res://src/port.tscn")


func _land() -> void:
	if not %Land.is_visible_in_tree() or not event.is_empty() or %Contacts.visible:
		return
	_show_sailing_hud(false)
	$Stores.show()
	%Shore.begin(self, landings)


func _leave_shore() -> void:
	_show_sailing_hud(true)
	_refresh()
	if session.story.voyage.has("shore_wait"):
		%Wait.grab_focus()
	else:
		get_viewport().gui_release_focus()


# MAIN 0x252B4, DS:ABB0 entry 8. The center of the compass and key 5
# open the same 2x2 selector. Keep the current order until confirmation.
func _choose_point() -> void:
	if not coast or not sea_tiles or voyage_lost or not event.is_empty() or _panel_open():
		return
	var ship: Dictionary = session.story.voyage
	if ship.has("shore_wait"):
		return
	var scroll := Vector2i((tracking_offset / SEA_TILE_SIZE).round())
	_show_sailing_hud(false)
	%Sighting.hide()
	%SeaTarget.begin(ocean.watch_window(ship, scroll), Vector2i(ship.x, ship.y),
			SEA_TILE_SIZE, ocean.HULL_WIDTH, repeat_seconds)
	queue_redraw()


func _point_selected(accepted: bool, point: Vector2i) -> void:
	_show_sailing_hud(true)
	if accepted:
		Voyage.AutoCourse.begin_point(ocean, session.story, %SeaTarget.window, point)
		%Status.text = ""
		hold_time = repeat_seconds
	_refresh()


func _input(action: InputEvent) -> void:
	if %SeaTarget.visible:
		if not action is InputEventMouse:
			%SeaTarget.handle_action(action)
			get_viewport().set_input_as_handled()
		return
	if event.has("entry") and action.is_action_pressed("ui_cancel"):
		_answer(false)
		get_viewport().set_input_as_handled()
		return
	if %SaveSlots.visible or %GameMenu.visible:
		return
	if %SeaOrders.visible:
		if action.is_action_pressed("ui_cancel"):
			%SeaOrders.cancel()
			get_viewport().set_input_as_handled()
		return
	if %SupplyPort.visible:
		if action.is_action_pressed("ui_cancel"):
			%SupplyPort.cancel()
			get_viewport().set_input_as_handled()
		return
	if %FleetManifest.visible:
		if action.is_action_pressed("ui_cancel"):
			if %FleetManifest.popup_open():
				return
			%FleetManifest.close()
			get_viewport().set_input_as_handled()
		return
	if %Equipment.visible:
		if action.is_action_pressed("ui_cancel"):
			%Equipment.close()
			get_viewport().set_input_as_handled()
		return
	if %Shore.visible:
		if action.is_action_pressed("ui_cancel"):
			if %Hold.get_popup().visible:
				return
			%Shore.cancel()
			get_viewport().set_input_as_handled()
		return
	if not coast or voyage_lost or not event.is_empty() or %Contacts.visible:
		return
	if action is InputEventKey and action.pressed and not action.echo and action.keycode in [KEY_5, KEY_KP_5]:
		_choose_point()
		get_viewport().set_input_as_handled()
	elif action.is_action_pressed("ui_cancel"):
		if get_viewport().gui_get_focus_owner():
			get_viewport().gui_release_focus()
		else:
			%Wait.grab_focus()
		get_viewport().set_input_as_handled()
	elif action.is_action_pressed("ui_accept") and not get_viewport().gui_get_focus_owner():
		if %Anchor.visible:
			%Anchor.grab_focus()
		else:
			%Wait.grab_focus()
		get_viewport().set_input_as_handled()


func _physics_process(delta: float) -> void:
	if voyage_lost or _panel_open() or not event.is_empty() or get_viewport().gui_get_focus_owner():
		return
	var axis := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	var direction := Vector2i(roundi(axis.x), roundi(axis.y))
	hold_time = maxf(0, hold_time - delta)
	if direction != Vector2i.ZERO and (last_direction != direction or hold_time == 0):
		sail(Voyage.HEADINGS.find(direction))
		hold_time = repeat_seconds
	elif direction == Vector2i.ZERO and hold_time == 0:
		var ship: Dictionary = session.story.voyage
		if ship.has("passage"):
			# MAIN 0x35A95 attempts entry on reaching the selected port.
			var heading := pilot.heading(ocean, session.story)
			if heading == Voyage.AutoCourse.ARRIVED:
				if not arrival.is_empty() and arrival.id == ship.passage.get("port", arrival.id):
					_request_entry(true)
					return
				# 0x35AC5 prompts for the next nearby point away from a harbor.
				if ship.passage.has("point"):
					ship.erase("passage")
					ship.stopped = true
					speed_knots = 0
					%Status.text = ""
					_choose_point()
					return
			if heading < 0:
				ship.erase("passage")
				ship.stopped = true
				speed_knots = 0
				%Status.text = %Status.get_meta("blocked")
				_refresh()
				return
			sail(heading, true)
			hold_time = repeat_seconds
		elif not ship.get("stopped", true):
			sail(int(ship.heading), true)
			hold_time = repeat_seconds
	last_direction = direction


func _panel_open() -> bool:
	return (%SeaTarget.visible or %Contacts.visible or %Shore.visible or %SupplyPort.visible or %Equipment.visible
			or %FleetManifest.visible or %SeaOrders.visible or %SaveSlots.visible or %GameMenu.visible)


func _draw() -> void:
	if not coast:
		return
	if sea_tiles:
		$WaterAndLand.queue_redraw()
		ships_layer.queue_redraw()
		return
	var ship: Dictionary = session.story.voyage
	var center := Vector2i(ship.x, ship.y)
	var origin := center - VIEW / 2 - Vector2i((tracking_offset / SEA_TILE_SIZE).round())
	var scale_factor := minf(size.x / VIEW.x, (size.y - 110) / VIEW.y)
	var extent := Vector2(VIEW) * scale_factor
	var offset := Vector2((size.x - extent.x) / 2, (size.y - extent.y) / 2)
	draw_rect(Rect2(offset, extent), Color("#204c69"))
	for wrap in [-1, 0, 1]:
		var bounds := Rect2i(Vector2i(wrap * ocean.dimensions.x, 0), ocean.dimensions)
		var part := bounds.intersection(Rect2i(origin, VIEW))
		if part.has_area():
			var region := Rect2(Vector2(part.position - bounds.position), Vector2(part.size))
			draw_texture_rect_region(coast, Rect2(offset + Vector2(part.position - origin) * scale_factor,
					Vector2(part.size) * scale_factor), region)
	for harbor in ocean.world.ports:
		var p := Vector2i(harbor.position[0], harbor.position[1])
		if Rect2i(origin, VIEW).has_point(p) and harbor.has("anchorage") and _site_visible(p, session.story):
			draw_rect(Rect2(offset + Vector2(p - origin) * scale_factor, Vector2.ONE * scale_factor), Color.GOLD)
	for entry in _visible_ships():
		var p := Vector2i(entry.ship.x, entry.ship.y)
		var mark := offset + (Vector2(p - origin) + Vector2.ONE * 0.5) * scale_factor
		if entry.id < 0:
			draw_circle(mark, scale_factor, Color.WHITE)
			draw_circle(mark, scale_factor / 2, Color("#28353e"))
		else:
			draw_circle(mark, scale_factor * 0.65, Color.CORAL)


# MAIN 0x27534..0x275A6 draws ports and villages only after their map bit is set.
func _index_chart_sites() -> void:
	for city in ocean.world.ports:
		var cell := Vector2i(city.position[0], city.position[1])
		chart_ports[cell] = city
	chart_villages = Shore.villages(session.story)


func _site_visible(cell: Vector2i, story: Dictionary) -> bool:
	var village: Dictionary = chart_villages.get(cell, {})
	if not village.is_empty():
		return (Shore.flags(story, village) & Shore.CHARTED) != 0
	var city: Dictionary = chart_ports.get(cell, {})
	return city.is_empty() or (Voyage.Market.flags(story, city) & Voyage.PORT_ON_CHART) != 0


# The chart texture stores the original one-byte tile IDs. Only the 2x2
# settlement footprints can change while sailing as discoveries are recorded.
func _refresh_chart() -> void:
	var changed := false
	for sites in [chart_ports, chart_villages]:
		for cell: Vector2i in sites:
			var hidden := not _site_visible(cell, session.story)
			if hidden_sites.has(cell) == hidden:
				continue
			if hidden:
				hidden_sites[cell] = true
			else:
				hidden_sites.erase(cell)
			for y in 2:
				for x in 2:
					var point := cell + Vector2i(x, y)
					if not Rect2i(Vector2i.ZERO, ocean.dimensions).has_point(point):
						continue
					var tile := scenery[point.y * ocean.dimensions.x + point.x]
					if tile >= FIRST_SETTLEMENT_TILE:
						var shown := _concealed_tile(cell) if hidden else tile
						chart_image.set_pixelv(point, Color(shown / 255.0, 0, 0))
						changed = true
	if changed:
		chart_texture.update(chart_image)


@warning_ignore("integer_division")
func _concealed_tile(cell: Vector2i) -> int:
	if chart_villages.has(cell) and Shore.desert_village(cell, scenery, ocean.dimensions.x):
		return Shore.DRY_TILE
	var band := cell.y / Voyage.Cartography.SECTOR
	return 0x51 if band == 0 or band == Voyage.Cartography.GRID.y - 1 else (0x41 if band >= 14 and band <= 30 else 0x49)


func _camera(flagship: Vector2) -> Vector2:
	if %SeaTarget.visible:
		return Vector2(%SeaTarget.window.get_center() * SEA_TILE_SIZE)
	return flagship - tracking_offset


func _projection() -> Vector3:
	# MAIN 0x0733A and 0x0777E use the same pixel grid for tiles and
	# native ship frames. The 2x2 course selector also uses this grid.
	if not session.display_effects or ship_frame_size == 0 or %SeaTarget.visible:
		return Vector3(1.0, 1.0, 0.0)
	# The shader inverts this transform to sample terrain and foam on the same plane.
	return Vector3(WATER_ZOOM, WATER_TILT, DEPTH_FALLOFF / (size.y * 0.5))


func _draw_terrain() -> void:
	var side := SEA_TILE_SIZE
	var center := (size * 0.5).floor()
	var position_px := _camera(_waterline(session.story.voyage))
	if surface:
		surface.set_shader_parameter("flagship_position", _waterline(session.story.voyage))
	if chart_texture and session.display_effects:
		_refresh_chart()
		surface.set_shader_parameter("camera_origin", position_px - center)
		surface.set_shader_parameter("screen_center", center)
		surface.set_shader_parameter("projection", _projection())
		$WaterAndLand.draw_rect(Rect2(Vector2.ZERO, size), Color.WHITE)
		return
	if surface:
		surface.set_shader_parameter("camera_origin", position_px.floor() - center)
	var cell := Vector2i((position_px / side).floor())
	var origin := center - (position_px.floor() - Vector2(cell * side))
	var radius := Vector2i((size * 0.5 / side).ceil()) + Vector2i.ONE
	@warning_ignore("integer_division")
	var columns := sea_tiles.get_width() / side
	var atlas := original_tiles if original_tiles and not session.display_effects else sea_tiles
	for y in range(-radius.y, radius.y + 1):
		var row := cell.y + y
		for x in range(-radius.x, radius.x + 1):
			var tile := 0
			if row >= 0 and row < ocean.dimensions.y:
				var col := posmod(cell.x + x, ocean.dimensions.x)
				tile = scenery[row * ocean.dimensions.x + col]
				if tile >= FIRST_SETTLEMENT_TILE and not _site_visible(Vector2i(col & ~1, row & ~1), session.story):
					tile = _concealed_tile(Vector2i(col & ~1, row & ~1))
			@warning_ignore("integer_division")
			var source := Vector2i(tile % columns, tile / columns) * side
			$WaterAndLand.draw_texture_rect_region(atlas, Rect2(origin + Vector2(x, y) * side, Vector2.ONE * side), Rect2(source, Vector2i.ONE * side))


# MAIN 0xB2D7 tests the low nibble, including forecast periods. 0xB42C
# draws complete hulls in row order, then in ascending fleet slot order.
func _visible_ships() -> Array:
	var story: Dictionary = session.story
	var captain := int(story.flagship.captain_id)
	var player_slot := Event.captain_stat(story, captain, "fleet")
	var visible_ships := [{"id": -1, "slot": player_slot, "ship": story.voyage}]
	if (int(story.voyage.get("conditions", 0)) & Conditions.WEATHER) not in [0, Conditions.CALM]:
		return visible_ships
	var scroll := Vector2i((tracking_offset / SEA_TILE_SIZE).round())
	var window := ocean.watch_window(story.voyage, scroll)
	window.size -= Vector2i.ONE * (Voyage.HULL_WIDTH - 1)
	var states: Dictionary = story.get("traffic", {})
	for id in ocean.world.fleets:
		var fleet: Dictionary = ocean.world.fleets[id]
		var state: Dictionary = states[id] if states.has(id) else Voyage.Traffic.initial(fleet)
		var at := Vector2i(state.x, state.y)
		if not window.has_point(at) or int(id) == player_slot or int(state.get("admiral", fleet.admiral)) == captain:
			continue
		var flags := int(state.get("flags", fleet.get("flags", Voyage.Traffic.ACTIVE_FLAG)))
		if not Voyage.Traffic.active(state, fleet) or flags & HIDDEN_FLEET or not ocean.can_sail_at(at):
			continue
		visible_ships.append({"id": int(id), "slot": int(id), "ship": state})
	visible_ships.sort_custom(func(a, b): return a.ship.y < b.ship.y if a.ship.y != b.ship.y else a.slot < b.slot)
	return visible_ships


func _draw_ships() -> void:
	var camera := _camera(_waterline(session.story.voyage))
	for entry in _visible_ships():
		var ship: Dictionary = entry.ship
		var projected := _project_ship(_waterline(ship), camera)
		if projected.z <= 0.0:
			continue
		var position := Vector2(projected.x, projected.y)
		if entry.id < 0:
			var type_id := int(session.story.flagship.type_id)
			var design: Dictionary = ocean.world.ship_types[type_id]
			# A saved voyage may be anchored before it has taken its first heading.
			var anchored := Voyage.HEADINGS.find(Vector2i.LEFT) if session.display_effects and ship_frame_size > 0 else 0
			_draw_ship(position, int(ship.get("heading", anchored)), type_id, design.sail_only, -1, projected.z)
		else:
			var fleet: Dictionary = ocean.world.fleets[str(entry.id)]
			var ships := Voyage.Traffic.surviving_ships(fleet, ship)
			if not ships.is_empty():
				_draw_ship(position, int(ship.heading), int(ships[0].type_id), bool(ships[0].get("sail_only", false)), entry.id, projected.z)


func _project_ship(waterline: Vector2, camera: Vector2) -> Vector3:
	var center := (size * 0.5).floor()
	var position := center + _wrapped_offset(waterline.floor() - camera.floor())
	var scale_factor := 1.0
	if chart_texture:
		var lens := _projection()
		var offset := _wrapped_offset(waterline - camera)
		offset.y *= lens.y
		var depth := 1.0 - offset.y * lens.x * lens.z
		if depth <= 0.0:
			return Vector3.ZERO
		scale_factor = 1.0 / depth
		position = center + offset * lens.x * scale_factor
	return Vector3(position.x, position.y, scale_factor)


func _draw_ship(position: Vector2, heading: int, type_id: int, sail_only: bool, fleet_id := -1, scale_factor := 1.0) -> void:
	if session.display_effects and ship_frame_size > 0 and type_id >= 0 and type_id < ShipArt.FAMILY_BY_TYPE.size():
		var frame := ShipArt.frame(ship_frame_size, type_id, heading, fleet_id >= 0)
		var size_px := Vector2.ONE * ShipArt.DISPLAY_SIZE * scale_factor
		if chart_texture:
			var angle := Vector2(Voyage.HEADINGS[heading]).angle()
			ships_layer.draw_set_transform(position + Vector2(1, 2) * scale_factor, angle, Vector2(1.0, 0.36))
			ships_layer.draw_circle(Vector2.ZERO, size_px.x * 0.23, Color(0.01, 0.06, 0.09, 0.35))
			ships_layer.draw_set_transform(Vector2.ZERO)
		var destination := Rect2(position - size_px * ShipArt.ANCHOR, size_px)
		ships_layer.draw_texture_rect_region(ship_atlas, destination, frame, ship_light)
		return
	if not ship_sprites:
		ships_layer.draw_circle(position, SEA_TILE_SIZE * 0.5 * scale_factor, Color.IVORY)
		return
	# Player and NPC share the same native frame size. MAIN 0xB4E4 adds
	# the NPC bank, and 0xB4FE alternates the pair by fleet index and time.
	var phase := (int(session.story.time) + maxi(0, fleet_id)) & 1
	var index: int = 16 * int(fleet_id >= 0) + 8 * int(sail_only) + SHIP_FACING[heading] * 2 + phase
	var side := ship_sprites.get_width()
	var source := Rect2(0, index * side, side, side)
	var extent := Vector2.ONE * side * scale_factor
	ships_layer.draw_texture_rect_region(ship_sprites, Rect2(position - extent * 0.5, extent), source)
