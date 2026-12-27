extends "res://tests/test_voyage.gd"

const Pilot := Voyage.AutoCourse
const Stores := Voyage.Stores
const Management := Pilot.Management
const Yard := Management.Yard
const Deployment := preload("res://src/naval_deployment.gd")
var panel
var actions
var targets
var apply


func open_sea() -> void:
	change_scene_to_file("res://src/sailing.tscn")
	await scene_changed
	sea = current_scene
	sea.set_physics_process(false)
	panel = sea.get_node("%SeaOrders")
	actions = panel.get_node("%Orders")
	targets = panel.get_node("%Targets")
	apply = panel.get_node("%Apply")


func setup() -> void:
	session = root.get_node("GameSession")
	check(session.load_port_world(), "Missing sea materials")
	session.port = session.arrival_port("lisbon")
	var story: Dictionary = session.story
	story.merge({"met_father": true, "time": 26, "route_block": 1, "gold": 60000, "ship_collected": true,
			"ship_template": 5, "flagship": {"captain_id": 0, "type_id": 5, "name": "Hermes"},
			"navigators": [69, 255, 70, 71], "crew": 22, "morale": 60, "food": 360, "water": 360,
			"ammo": 0, "materials": 0, "people": {"69": {"role": 6, "fleet": 0, "port": 255}}}, true)
	check(session.port_ocean.start(story, session.port.port_id), "Missing departure")
	story.voyage.weather_seed = 13
	session.port_ocean.update_weather(story, session.PERIODS_PER_DAY, true)
	await open_sea()


func select_order(index: int) -> void:
	if not panel.visible:
		sea.get_node("%Steer").pressed.emit()
	check(not actions.is_item_disabled(index), "Blocked order %d" % index)
	actions.get_child(index).pressed.emit()


func choose(id: int) -> void:
	var index: int = targets.get_item_index(id)
	check(index >= 0, "Missing target %d" % id)
	if index < 0:
		return
	targets.select(index)
	targets.item_selected.emit(index)
	apply.pressed.emit()


func check_order() -> void:
	var saved: Dictionary = session.story.duplicate(true)
	var story: Dictionary = session.story
	var world: Dictionary = sea.ocean.world
	select_order(panel.Command.FORMATION)
	check(not apply.visible and not targets.visible, "Single ship could be reordered")
	press("ui_cancel")
	check(Yard.add_escort(story, world, 5, 70, "South") and Yard.add_escort(story, world, 5, 71, "North"),
			"Could not order test ships")
	story.escorts["3"] = story.escorts["2"]
	story.escorts.erase("2")
	story.escorts["3"].merge({"crew": 10, "water": 91, "food": 83, "crew_split": [30, 45]}, true)
	story.escorts["1"].crew = 3
	var before := story.duplicate(true)
	select_order(panel.Command.FORMATION)
	choose(3)
	check(targets.get_item_index(3) < 0, "Selected ship was still available")
	panel.get_node("%Undo").pressed.emit()
	check(targets.item_count == 3, "Undo lost a ship")
	choose(3)
	choose(0)
	choose(1)
	check(not targets.visible and story == before, "Order changed before confirmation")
	press("ui_cancel")
	check(story == before, "Cancel changed order")
	select_order(panel.Command.FORMATION)
	choose(3)
	choose(1)
	choose(0)
	apply.pressed.emit()
	check(Stores.slots(story) == [3, 1, 0] and story.flagship.name == "Hermes" and story.escorts["3"].captain == 71,
			"Failed to apply the full formation")
	for bad in [[3, 3, 0], [3, 2, 0], [3, 1], [3.5, 1, 0]]:
		check(not Stores.arrange(story, bad) and Stores.slots(story) == [3, 1, 0], "Accepted malformed order")
	check(Yard.fleet(story, world)[0].name == "North" and Management.Dock.active_ship(story, world, 0).name == "Hermes",
			"Leading escort confused with the admiral")
	var fleet := Deployment.prepare(sea.ocean, story, "1")
	var units := []
	for ship in fleet.ships:
		if ship.fleet == "player":
			units.append(ship.ship)
	check(units == [0, 3, 1], "Battle deployment ignored escort order")
	Stores.scenario_cargo(story, world, "load_cargo", 15, 4)
	check(story.escorts["3"].cargo == {"15": 4} and not story.has("cargo"), "Scenario filled the wrong hold")
	check(Voyage.Shore.treat(story) and story.escorts["3"].food == 63, "First suitable ship did not supply the food")
	check(session.save_to(save_path) and session.load_from(save_path) and Stores.slots(session.story) == [3, 1, 0],
			"Formation did not survive a save")
	for bad in [[3, 1], [0, 1, 2, 3, 4, 5, 6, 7, 8, 8], [0, 1, 2, 3, 4, 5, 6, 7, 8, 10]]:
		var invalid: Dictionary = session.read_save(save_path)
		invalid.story.formation = bad
		check(not session._restore_save(invalid, false), "Invalid saved formation accepted")
	story = session.story
	check(Management.change_captain(story, world, 0, 71) and Stores.slots(story) == [0, 1, 3]
			and story.flagship.name == "North" and story.water == 91 and story.crew_split[0] == 30,
			"Formation positions followed officers instead of ships")
	session.story = saved
	sea._refresh()


func check_watch() -> void:
	var story: Dictionary = session.story
	var ship: Dictionary = story.voyage
	var fleets: Dictionary = sea.ocean.world.fleets
	var window: Rect2i = sea.ocean.watch_window(ship)
	story.traffic = {}
	for id in ["61", "62", "63"]:
		var other := Voyage.Traffic.initial(fleets[id])
		other.x = window.end.x - int(id != "63")
		other.y = ship.y
		other.flags = 1
		other.leg = 0
		other.course = [[ship.x, ship.y]]
		story.traffic[id] = other
	story.people["69"].knowledge = 90
	select_order(panel.Command.WATCH)
	var found := []
	for i in targets.item_count:
		var target: Dictionary = targets.get_detail(i)
		if target.has("fleet"):
			found.append(target.fleet)
			if target.fleet == "61":
				var old_seed: int = ship.weather_seed
				choose(i)
				check(old_seed != ship.weather_seed and panel.get_node("%Reply").text.contains(sea.ocean.world.ship_types[int(fleets["61"].ships[0].type_id)].type_name),
						"Missing inspection or pirate check")
	check("61" in found and "62" in found and "63" not in found and "61" not in Voyage.Traffic.contacts(sea.ocean.world, story),
			"Watch did not separate the chart window from hailing distance")
	press("ui_cancel")
	story.people["69"].erase("knowledge")
	story.erase("traffic")


func check_hail() -> void:
	var saved: Dictionary = session.story.duplicate(true)
	var story: Dictionary = session.story
	var contacts = sea.get_node("%Contacts")
	var list: ItemList = sea.get_node("%FleetList")
	var face: TextureRect = sea.get_node("%ContactPortrait")
	var send: Button = sea.get_node("%SelectFleet")
	var back: Button = sea.get_node("%ContactsBack")
	story.traffic = {}
	for id in ["1", "3"]:
		var ship := Voyage.Traffic.initial(sea.ocean.world.fleets[id])
		ship.merge({"x": story.voyage.x + 1, "y": story.voyage.y, "order": 0}, true)
		story.traffic[id] = ship
	sea.get_node("%Hail").pressed.emit()
	check(list.has_focus() and not face.is_visible_in_tree(), "Portrait appeared on the fleet list")
	for id in ["1", "3"]:
		for row in list.item_count:
			if list.get_item_metadata(row) == id:
				list.select(row)
		send.pressed.emit()
		check(contacts.selected == id and face.is_visible_in_tree() and face.texture != null
				and back.has_focus(), "Missing hail portrait or return action")
		check((face.texture is AtlasTexture) == (id == "1"), "Wrong admiral portrait type")
		back.pressed.emit()
		check(list.has_focus() and list.get_item_metadata(list.get_selected_items()[0]) == id
				and not face.is_visible_in_tree(), "Lost fleet when returning from a hail")
	story.traffic["3"].order = 3
	send.pressed.emit()
	check(contacts.stage == contacts.Stage.THREAT and face.is_visible_in_tree(), "Threat lost its speaker")
	send.pressed.emit()
	check(contacts.stage == contacts.Stage.FORMATION and not face.is_visible_in_tree(), "Portrait covered formation")
	back.pressed.emit()
	back.pressed.emit()
	session.story = saved
	sea._refresh()


func check_sightings() -> void:
	var saved: Dictionary = session.story.duplicate(true)
	var story: Dictionary = session.story
	var ocean: Voyage = sea.ocean
	var ship: Dictionary = story.voyage
	var at := Vector2i(ship.x, ship.y)
	var city: Dictionary = ocean.world.ports[42]
	var distant := {at + Vector2i(7, 1): city}
	var supply: Dictionary = ocean.world.ports[Voyage.Records.STREET_PORT_COUNT]
	var village: Dictionary = sea.chart_villages.values()[0]
	story.adventure_fame = 0
	story.record_overrides = {village.key: Voyage.Shore.HIDDEN}
	ship.weather_seed = 1
	story.crew = 7
	check(Voyage.lookout(story) == 2, "No minimum sight distance")
	story.escorts = {"2": {"crew": 18}, "3": {"crew": 17}}
	check(Voyage.lookout(story) == 4, "Pooled lookout crews")
	story.backpack_slot_19 = 27
	check(Voyage.lookout(story) == 4, "Wrong item extended sight")
	story.backpack_slot_19 = Voyage.SPYGLASS
	check(Voyage.lookout(story) == 8, "Spyglass did not double sight")
	story.escorts["2"].crew = 80
	check(Voyage.lookout(story) == 24, "Applied lookout cap after spyglass")
	check(ocean.observe(story, {at + Vector2i(13, 0): city}, {at: village}).is_empty() and ship.weather_seed == 1,
			"Sighted beyond the chart window or through a hidden flag")
	# MAIN 0x354D7 tries both axes within two before 0x35366 vetoes
	# the long-distance check, even with a fully staffed watch and spyglass.
	for phase in [Voyage.Conditions.PENDING, Voyage.Conditions.FIRST_DAY, 0]:
		var mist := story.duplicate(true)
		mist.voyage.conditions = Voyage.Conditions.FOG | phase
		var edge := Voyage.NEAR_SIGHT
		var outside := {at + Vector2i(edge + 1, 0): city}
		check(ocean.observe(mist, outside, {}).is_empty() and mist.voyage.weather_seed == 1,
				"Detected a distant port or consumed a roll in fog")
		var close := {at + Vector2i(-edge, edge): city}
		check(ocean.observe(mist, close, {}).get("port") == city.id and mist.voyage.weather_seed == 1,
				"Fog prevented guaranteed close discovery")
	story.erase("escorts")
	story.crew = 16
	story.navigators = [69, 255]
	story.people["0"] = {"intuition": 10}
	story.people["69"].intuition = 38
	story.record_overrides[village.key] = 0
	# Starting at 1, the first MAIN draw below 200 is 38.
	check(ocean.observe(story, distant, {at: village}).is_empty() and ship.weather_seed == 0x41c67ea6,
			"Failed distant roll continued scanning or used an inclusive threshold")
	story.people["69"].intuition = 39
	ship.weather_seed = 1
	var result := ocean.observe(story, distant, {at: village})
	check(result.get("port") == city.id and story.adventure_fame == 25 and Pilot.known(ocean, story, city.id),
			"Officer intuition, market area or port priority")
	var seed_before := int(ship.weather_seed)
	var near := {at + Vector2i(-2, 2): village}
	result = ocean.observe(story, distant, near)
	check(result.get("port") == -1 and story.adventure_fame == 75 and ship.weather_seed == seed_before
			and story.unsearched_villages == [village.id] and Voyage.Shore.flags(story, village) == Voyage.Shore.CHARTED,
			"Wrong near village reward, flags or RNG")
	check(ocean.observe(story, distant, near).is_empty() and not Voyage.Shore.survey(story, village)
			and story.voyage_log.size() == 2, "Duplicate fame or non-port discovery logged")
	story.adventure_fame = 49999
	Voyage.Market.set_flags(story, supply, Voyage.PORT_HIDDEN)
	check(ocean.observe(story, {at: supply}, {}).is_empty(), "Revealed a hidden port")
	Voyage.Market.set_flags(story, supply, 0)
	result = ocean.observe(story, {at: supply}, {})
	check(result.get("reward") == 50 and story.adventure_fame == 50000 and ship.weather_seed == seed_before,
			"Supply port fame or close sighting RNG")
	session.story = saved.duplicate(true)
	story = session.story
	story.voyage.x = city.anchorage[0]
	story.voyage.y = city.anchorage[1]
	story.port_names = {str(int(city.id)): "New Harbor"}
	sea._refresh()
	step_ocean(-1)
	check(sea.get_node("%Sighting").visible and story.voyage_log.back().kind == Voyage.Logbook.Kind.DISCOVERY
			and story.voyage_log.back().port == city.id and story.voyage_log.back().time == story.time, "Missing in-game discovery")
	check(session.save_to(save_path) and session.load_from(save_path), "Discovery reload")
	var invalid: Dictionary = session.read_save(save_path)
	invalid.story.voyage_log.back().port = Voyage.Records.PORT_COUNT
	check(not session._restore_save(invalid, false), "Invalid discovery port")
	sea.get_node("%FleetCommand").pressed.emit()
	var manifest = sea.get_node("%FleetManifest")
	manifest.get_node("%Info").pressed.emit()
	var book = manifest.get_node("%Book")
	var menu = book.get_node("%Commands")
	menu.get_child(menu.get_item_index(book.Info.LOG)).pressed.emit()
	check(book.get_node("%Entries").get_item_text(0).contains("New Harbor"), "Missing name in discovery log")
	manifest.close()
	manifest.close()
	session.story = saved
	sea._refresh()


func point_key(code: Key) -> void:
	var input := InputEventKey.new()
	input.keycode = code
	input.pressed = true
	root.push_input(input, true)
	input.pressed = false
	root.push_input(input, true)


func check_nearby_course() -> void:
	var previous: Dictionary = session.story.duplicate(true)
	var story: Dictionary = session.story
	var ship: Dictionary = story.voyage
	var selector = sea.get_node("%SeaTarget")
	var start := Vector2i(138, 374)
	var finish := Vector2i(132, 377)
	ship.merge({"x": start.x, "y": start.y, "fx": 0, "fy": 0, "wind": 0, "current": 0}, true)
	sea._refresh()
	var before := story.duplicate(true)
	point_key(KEY_KP_5)
	check(selector.visible and selector.window == sea.ocean.watch_window(ship), "Missing nearby course selector")
	if not selector.visible:
		return
	for i in selector.window.size.x - Voyage.HULL_WIDTH + 1:
		press("ui_left")
	check(selector.cell + selector.window.position == start, "Selector did not wrap at the hull boundary")
	sea._physics_process(1.0)
	press("ui_cancel")
	check(not selector.visible and story == before, "Cancelling a map selection advanced time")
	var area: Rect2i = selector.window
	check(not Pilot.begin_point(sea.ocean, story, area, area.end - Vector2i.ONE), "Accepted a clipped hull")
	check(not Pilot.qualified(story), "Expected an unqualified crew for manual selection")
	point_key(KEY_5)
	for i in start.x - finish.x:
		point_key(KEY_KP_4)
	for i in finish.y - start.y:
		press("ui_down")
	press("ui_accept")
	check(not selector.visible and ship.get("passage", {}).get("point") == [finish.x, finish.y]
			and story.time == before.time, "Selecting a nearby course consumed a sailing period")
	if not ship.has("passage"):
		return
	check(Pilot.valid(sea.ocean, story, ship.passage), "A nearby course required a qualified deputy")
	for bad in [{"point": [0, 0]}, {"point": [1]}, {"point": [start.x, "0"]}, {"port": 1},
			{"window": [-1, 0]}, {"window": []}, {"origin": [start.x, start.y]}, {"leg": 0}]:
		var invalid: Dictionary = ship.passage.duplicate(true)
		invalid.merge(bad, true)
		check(not Pilot.valid(sea.ocean, story, invalid), "Accepted an invalid nearby course")
	sea.get_node("%FleetCommand").pressed.emit()
	sea.get_node("%FleetManifest").close()
	check(ship.has("passage"), "Closing the roster erased manual steering")
	sea._physics_process(1.0)
	check(ship.has("passage") and session.save_to(save_path) and session.load_from(save_path),
			"Cannot reload a nearby course")
	story = session.story
	ship = story.voyage
	for i in session.PERIODS_PER_DAY:
		if selector.visible or not ship.has("passage"):
			break
		sea._physics_process(1.0)
		check(sea.ocean.can_sail_at(Vector2i(ship.x, ship.y)), "Nearby course crossed a blocked hull position")
	check(selector.visible and Vector2i(ship.x, ship.y) == finish, "Failed to round the Seville headland")
	point_key(KEY_KP_0)
	check(ship.get("stopped", false) and not ship.has("passage"), "Did not stop after selecting the final point")
	point_key(KEY_5)
	press("ui_right")
	press("ui_accept")
	sea.sail(2)
	check(not ship.has("passage"), "Manual command did not override a selected point")
	session.story = previous
	ship = previous.voyage
	sea._refresh()
	var city: Dictionary = sea.ocean.harbor("lisbon")
	point_key(KEY_5)
	selector._select(Pilot._point(city.position) - selector.window.position)
	press("ui_accept")
	for i in session.PERIODS_PER_DAY:
		if sea.event.has("entry") or not ship.has("passage"):
			break
		sea._physics_process(1.0)
	check(sea.event.get("entry", false) and sea.arrival.id == city.id, "Selecting a harbor skipped its entry prompt")
	press("ui_cancel")
	check(ship.get("stopped", false) and not ship.has("passage"), "Declining entry did not stop a nearby course")
	sea._refresh()


func check_pilot() -> void:
	var story: Dictionary = session.story
	var ship: Dictionary = story.voyage
	var seville: Dictionary = sea.ocean.harbor("seville")
	var destination := int(seville.id)
	var supply: Dictionary = sea.ocean.world.ports[Voyage.Records.STREET_PORT_COUNT]
	select_order(panel.Command.PORT)
	check(not targets.visible and not apply.visible, "Selected a destination without a deputy")
	check(Management.appoint(story, Management.Role.DEPUTY, 69), "Could not appoint a deputy")
	story.people["69"].skill_flags = 0
	select_order(panel.Command.PORT)
	check(not targets.visible and not sea.pilot.begin(sea.ocean, story, 0), "Unqualified deputy set a course")
	story.people["69"].erase("skill_flags")
	Voyage.Market.set_flags(story, supply, Voyage.Market.flags(story, supply) & ~Voyage.PORT_ON_CHART)
	select_order(panel.Command.PORT)
	check(targets.visible and targets.get_item_index(supply.id) < 0 and not sea.pilot.begin(sea.ocean, story, supply.id),
			"Uncharted supply port listed")
	Voyage.chart_port(story, supply)
	Voyage.chart_port(story, seville)
	select_order(panel.Command.PORT)
	check(targets.get_item_index(supply.id) >= 0, "Missing known supply port")
	choose(destination)
	check(ship.has("passage") and not panel.visible, "Did not start passage")
	var initial := int(story.time)
	press("ui_cancel")
	sea._physics_process(1.0)
	check(initial == story.time, "Advancing while controls have focus")
	press("ui_cancel")
	sea._physics_process(1.0)
	check(initial + 1 == story.time and ship.has("heading"), "Did not steer when focus returned")
	select_order(panel.Command.STOP)
	apply.pressed.emit()
	sea._physics_process(1.0)
	check(ship.get("stopped", false) and not ship.has("passage") and initial + 1 == story.time, "Stop did not cancel passage")
	step_ocean(-1)
	check(initial + 2 == story.time and ship.stopped, "Stopped crew could not wait")
	select_order(panel.Command.STOP)
	apply.pressed.emit()
	sea._physics_process(1.0)
	check(initial + 3 == story.time and not ship.get("stopped", true), "Did not resume heading")
	select_order(panel.Command.PORT)
	choose(destination)
	step_ocean(2)
	check(not ship.has("stopped") and not ship.has("passage") and ship.heading == 2, "Steering did not override course")
	select_order(panel.Command.PORT)
	choose(destination)
	sea.get_node("%FleetCommand").pressed.emit()
	check(Management.appoint(story, Management.Role.NAVIGATOR, 69), "Could not reassign deputy")
	sea.get_node("%FleetManifest").close()
	check(not ship.has("passage"), "Lost deputy still steering")
	check(Management.appoint(story, Management.Role.DEPUTY, 69), "Could not restore deputy")
	select_order(panel.Command.PORT)
	choose(destination)
	for i in 4:
		sea._physics_process(1.0)
	var expected: int = sea.pilot.heading(sea.ocean, story)
	check(session.save_to(save_path), "Could not save underway")
	for field in ["port", "leg", "origin", "stopped", "role", "waypoint", "approach", "new_leg",
			"error", "chart_count", "other_port", "missing_target", "blocked_bend"]:
		var invalid: Dictionary = session.read_save(save_path)
		match field:
			"origin":
				invalid.story.voyage.passage.origin = [0, -1]
			"stopped":
				invalid.story.voyage.stopped = true
			"error":
				invalid.story.voyage.passage.error = "0"
			"chart_count":
				invalid.story.voyage.chart_count = -1
			"role":
				invalid.story.people["69"].role = 6
			"other_port":
				invalid.story.voyage.passage.approach = sea.ocean.harbor("lisbon").anchorage
			"missing_target":
				invalid.story.voyage.passage.new_leg = false
				invalid.story.voyage.passage.erase("waypoint")
			_:
				invalid.story.voyage.passage[field] = -1
		check(not session._restore_save(invalid, false), "Accepted invalid passage " + field)
	var legacy: Dictionary = session.read_save(save_path)
	var old: Dictionary = legacy.story.voyage
	old.erase("chart_count")
	old.passage = {"port": destination, "origin": old.passage.origin, "leg": 0}
	check(session._restore_save(legacy, false), "Rejected a previous short passage")
	var resumed := Pilot.new()
	var location := Vector2i(old.x, old.y)
	check(resumed.heading(sea.ocean, session.story) >= 0
			and Pilot._point(session.story.voyage.passage.origin) == location, "Legacy passage did not resume in place")
	check(session.load_from(save_path), "Could not resume passage")
	await open_sea()
	check(sea.pilot.heading(sea.ocean, session.story) == expected, "Different bearing after reload")
	for i in 500:
		if not session.story.has("voyage") or not session.story.voyage.has("passage"):
			break
		if sea.event.has("entry"):
			check(sea.get_node("%ChoiceYes").has_focus() and sea.arrival.id == destination, "Missing entry prompt")
			var docked_time: int = session.story.time
			press("ui_cancel")
			check(session.story.voyage.get("stopped", false) and not session.story.voyage.has("passage")
					and session.story.time == docked_time and sea.event.is_empty(), "Declined automatic entry advanced time")
			sea.get_node("%Anchor").pressed.emit()
			sea.get_node("%ChoiceYes").pressed.emit()
		elif not sea.event.is_empty():
			sea.get_node("%Next").pressed.emit()
		else:
			sea._physics_process(1.0)
	if not session.story.has("voyage"):
		await scene_changed
	check(not session.story.has("voyage") and session.port.port_id == "seville"
			and session.story.voyage_log.back().kind == Voyage.Logbook.Kind.ARRIVAL
			and session.story.voyage_log.back().port == destination, "Did not enter Seville")
	check(session.save_to(save_path), "Could not save mooring")
	var moored: Dictionary = session.read_save(save_path)
	moored.story.mooring.port = int(session.port_ocean.harbor("lisbon").id)
	check(not session._restore_save(moored, false), "Loaded a mooring belonging to another harbor")
	check(session.load_from(save_path) and session.story.mooring.port == destination, "Lost mooring on reload")


func _run() -> void:
	var temporary := FileAccess.create_temp(FileAccess.READ_WRITE, "sea-orders", "json")
	save_path = temporary.get_path_absolute()
	temporary.close()
	await setup()
	var original: Dictionary = session.story.duplicate(true)
	check_nearby_course()
	session.story = original
	sea._refresh()
	check_hail()
	check_order()
	check_watch()
	check_sightings()
	await check_pilot()
	print("Sea orders failures: ", failures)
	quit(int(failures != 0))
