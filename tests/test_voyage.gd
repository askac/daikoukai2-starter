extends "res://tests/test_opening.gd"

const Voyage := preload("res://src/voyage.gd")
var sea
var grid := AStarGrid2D.new()


func confirm_entry() -> void:
	var before: Dictionary = session.story.voyage.duplicate(true)
	sea.get_node("%Anchor").pressed.emit()
	check(sea.event.has("entry") and sea.get_node("%ChoiceYes").has_focus(), "Missing arrival confirmation")
	press("ui_cancel")
	check(sea.event.is_empty() and session.story.voyage == before, "Cancelling entry altered the voyage")
	sea.get_node("%Anchor").pressed.emit()
	sea.get_node("%ChoiceYes").pressed.emit()


func depart() -> void:
	walk_to("dock")
	press("ui_accept")
	for i in 100:
		if not port.get_node("%Dialogue").visible or port.get_node("%DockServices").is_visible_in_tree():
			break
		press("ui_accept")
	if not port.get_node("%Depart").is_visible_in_tree() or port.get_node("%Depart").disabled:
		check(false, "Departure service unavailable")
		quit(1)
		return
	port.get_node("%Depart").pressed.emit()
	check(port.confirming_departure, "Missing departure confirmation")
	port.get_node("%Depart").pressed.emit()
	await scene_changed
	sea = current_scene


func step_ocean(heading: int) -> void:
	if heading < 0:
		sea.get_node("%Wait").pressed.emit()
	else:
		var dir: Vector2i = Voyage.HEADINGS[heading]
		var actions := []
		if dir.x:
			actions.append("ui_right" if dir.x > 0 else "ui_left")
		if dir.y:
			actions.append("ui_down" if dir.y > 0 else "ui_up")
		for action in actions:
			Input.action_press(action)
		sea._physics_process(1.0)
		for action in actions:
			Input.action_release(action)
		sea._physics_process(0.0)


func cross_to(street: String, coastal := false) -> void:
	var ocean: Voyage = sea.ocean
	var harbor := ocean.harbor(street)
	if not harbor.has("anchorage"):
		check(false, "Missing anchorage for " + street)
		return
	var target := Vector2i(harbor.anchorage[0], harbor.anchorage[1])
	var start := Vector2i(session.story.voyage.x, session.story.voyage.y)
	var chart := Rect2i(Vector2i.ZERO, ocean.dimensions)
	grid.region = Rect2i(65, 230, 155, 175)
	if coastal:
		# Place the chart seam opposite the shorter passage between the ports.
		var half_width := floori(chart.size.x * 0.5)
		target.x = start.x + posmod(target.x - start.x + half_width, chart.size.x) - half_width
		chart.position.x = floori((start.x + target.x) * 0.5) - half_width
		grid.region = Rect2i(start, Vector2i.ONE).expand(target).grow(30).intersection(chart)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	while true:
		grid.update()
		for y in range(grid.region.position.y, grid.region.end.y):
			for x in range(grid.region.position.x, grid.region.end.x):
				grid.set_point_solid(Vector2i(x, y), not ocean.can_sail_at(Vector2i(x, y)))
		if not coastal or not grid.get_id_path(start, target).is_empty():
			break
		# A route around a cape can extend beyond both ports.
		var wider := grid.region.grow(mini(grid.region.size.x, grid.region.size.y))
		wider = wider.intersection(chart)
		if wider == grid.region:
			check(false, "No sailing route to " + street)
			return
		grid.region = wider
	for i in range(1400):
		var ship: Dictionary = session.story.voyage
		var at := Vector2i(ship.x, ship.y)
		at.x = wrapi(at.x, chart.position.x, chart.end.x)
		if at == target:
			check(sea.arrival.get("street") == street, "Port did not recognize its anchorage")
			return
		if not grid.region.has_point(at):
			break
		if coastal:
			var contacts = sea.get_node("%Contacts")
			if contacts.visible and contacts.stage == contacts.Stage.FORMATION and contacts.plan.get("incoming", false):
				press("ui_cancel")
				press("ui_cancel")
			if sea.voyage_lost or contacts.visible or not sea.event.is_empty():
				break
		var path := grid.get_id_path(at, target)
		if path.size() < 2:
			break
		var next := Vector2(path[1]) + Vector2(0.5, 0.5)
		var here := Vector2(at) + Vector2(ship.fx, ship.fy) / Voyage.FRACTIONS
		var desired := next - here
		var drift: Vector2 = Vector2(Voyage.HEADINGS[(int(ship.current) >> 3) & 7]) * (int(ship.current) & 7)
		var best := -1.0e20
		var heading := -1
		for h in Voyage.HEADINGS.size():
			var v := Vector2(Voyage.HEADINGS[h]) * ocean._speed(session.story, h) + drift
			var future := here + v / Voyage.FRACTIONS
			if not ocean.can_sail_at(Vector2i(future.floor())):
				continue
			var merit := desired.length_squared() - future.distance_squared_to(next)
			if merit > best:
				best = merit
				heading = h
		step_ocean(heading)
		if not sea.event.is_empty():
			check(ship.days == 1, "Unexpected sea event")
			for record in range(77, 82):
				check(sea.event.messages.back() == record, "Wrong day-one sea dialogue")
				sea.get_node("%Next").pressed.emit()
	check(false, "Could not reach %s from %s" % [street, session.story.voyage])


func buy_supplies() -> void:
	for i in 100:
		if not port.get_node("%Dialogue").visible or port.get_node("%DockServices").is_visible_in_tree():
			break
		press("ui_accept")
	if not port.get_node("%Supply").is_visible_in_tree() or port.get_node("%Supply").disabled:
		check(false, "Dock supply button unavailable")
		return
	port.get_node("%Supply").pressed.emit()
	var panel = port.get_node("%DockSupplies")
	check(panel.is_visible_in_tree(), "Lisbon supply service unavailable")
	if not panel.visible:
		return
	var item = panel.get_node("%Resource")
	var before: Dictionary = session.story.duplicate(true)
	var pending: Dictionary = port.visit_result.story
	var water_max: int = panel.get_node("%Quantity").max_value
	check(water_max == 80 - floori(before.food / 10.0) - floori(before.water / 10.0), "Wrong hold capacity")
	check(panel.get_node("%Vessel") is ItemList, "Supply ship selection must be visible without a popup")
	panel.get_node("%Maximum").pressed.emit()
	check(panel.get_node("%Quantity").value == water_max and pending.water == before.water,
			"Maximum water must only preview the available capacity")
	panel.get_node("%Apply").pressed.emit()
	check(pending.water == before.water + 10 * water_max and pending.gold == before.gold, "Incorrect water cost or units")
	check(panel.get_node("%Apply").disabled, "Full hold allowed another purchase")
	panel.get_node("%Unload").button_pressed = true
	panel.get_node("%Quantity").value = water_max
	panel.get_node("%Apply").pressed.emit()
	check(pending.water == before.water, "Unload lost the partially filled barrel")
	panel.get_node("%Unload").button_pressed = false
	var expected_prices := [0, 20, 90, 122]
	for i in range(1, 4):
		item.select(i)
		item.item_selected.emit(i)
		var gold: int = pending.gold
		panel.get_node("%Apply").pressed.emit()
		check(pending.gold == gold - expected_prices[i], "Incorrect Lisbon price")
	check(pending.food == before.food + 10 and pending.materials == 1 and pending.ammo == 1, "Incorrect supply units")
	check(panel.get_node("%Apply").disabled, "Insufficient gold allowed a purchase")
	panel.get_node("%Unload").button_pressed = true
	panel.get_node("%Apply").pressed.emit()
	check(pending.ammo == 0 and pending.gold == 68, "Discarding shot incorrectly refunded the price")
	press("ui_cancel")
	check(session.story == before and port.get_node("%DockServices").visible, "Supply changes escaped the visit")
	port.get_node("%LeaveDock").pressed.emit()
	check(session.story.gold == 68 and session.story.materials == 1, "Dock failed to settle the supplies")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(1)
		return
	save_path = args[1]
	change_scene_to_file("res://src/main.tscn")
	await scene_changed
	choose_captain("otto")
	await scene_changed
	port = current_scene
	session = root.get_node("GameSession")
	port.save_path = save_path
	press("ui_cancel")
	port.get_node("%Load").pressed.emit()
	if args[0] in ["--land", "--buy", "--restocked", "--to-seville", "--chapter"]:
		var street := "seville" if args[0] in ["--land", "--chapter"] else "lisbon"
		if session.port.port_id != street:
			check(false, "Could not load the foreign port save")
			quit(1)
			return
		await scene_changed
		port = current_scene
		check(port.state.port_id == street and session.route == "otto" and session.story.navigator == 75
				and session.story.ship_collected, "Landing did not persist")
		if args[0] == "--chapter":
			check(session.story.route_block == 1 and session.story.route_subblock == 0
					and not session.story.scouted and session.story.gold == 68, "Chapter transition was lost")
		elif args[0] == "--to-seville":
			var berth: Dictionary = session.story.get("mooring", {})
			await depart()
			if not sea:
				return
			check(sea.arrival.street == "lisbon", "Departure used the route's home port")
			if not berth.is_empty():
				for field in ["x", "y", "fx", "fy"]:
					check(session.story.voyage[field] == berth[field], "Lost mooring field " + field)
			cross_to("seville")
			if sea.arrival.get("street") == "seville":
				confirm_entry()
				await scene_changed
				port = current_scene
				check(port.state.port_id == "seville" and port.state.cell == Vector2i(42,68)
						and session.story.gold == 68 and session.story.materials == 1, "Second arrival lost the fleet")
				check(session.story.route_block == 1 and session.story.route_subblock == 0
						and not session.story.scouted, "New chapter did not reset its flags")
				menu_snapshot("Save", save_path + ".chapter")
		else:
			walk_to("dock")
			press("ui_accept")
			check(not port.visit_result.is_empty(), "Could not reenter the dock after restarting")
			if args[0] == "--land":
				check(not port.get_node("%Supply").is_visible_in_tree(), "Unexpected supply menu on first Seville visit")
				port.get_node("%Supply").pressed.emit()
				port.get_node("%Depart").pressed.emit()
				check(not port.get_node("%DockSupplies").visible and not port.confirming_departure,
						"A hidden dock service could be invoked")
			elif args[0] == "--restocked":
				check(session.story.gold == 68 and session.story.materials == 1 and session.story.ammo == 0,
						"Reload did not retain supply transaction")
			else:
				buy_supplies()
				if failures == 0:
					menu_snapshot("Save", save_path + ".supplied")
	elif args[0] in ["--depart", "--midnight"]:
		if not session.story.ship_collected:
			check(false, "Could not load the commissioned London ship")
			quit(1)
			return
		press("ui_cancel")
		if args[0] == "--midnight":
			session.story.time = session.PERIODS_PER_DAY - 1
		var start_food: int = session.story.food
		var start_water: int = session.story.water
		var issue: int = session.story.crew + 1 # London fixture uses full rations.
		await depart()
		if not sea:
			return
		var ship: Dictionary = session.story.voyage
		check(ship.x == 180 and ship.y == 264 and ship.days == int(args[0] == "--midnight"), "Wrong London departure")
		while session.story.voyage.days == 0:
			step_ocean(-1)
		check(session.story.food == start_food - 2 * issue and session.story.water == start_water - 2 * issue,
				"Expected departure and midnight rations")
		for i in range(77, 82):
			check(sea.event.messages.back() == i, "Missing first day at sea")
			sea.get_node("%Next").pressed.emit()
		check(session.story.route_subblock == 2 and session.story.ship_collected, "Sea event lost ship ownership")
		if args[0] == "--depart":
			sea.save_path = save_path + ".sea"
			sea.get_node("%Save").pressed.emit()
	elif args[0] in ["--resume", "--to-lisbon", "--shortage"]:
		if not session.story.has("voyage"):
			check(false, "Could not load the voyage save")
			quit(1)
			return
		await scene_changed
		sea = current_scene
		check(session.story.voyage.days == 1 and session.story.route_subblock == 2, "Sea save did not resume")
		if args[0] == "--shortage":
			var full: Dictionary = session.story.duplicate(true)
			var repeated: Dictionary = full.duplicate(true)
			for i in session.PERIODS_PER_DAY:
				sea.ocean.advance(full, 2, session.PERIODS_PER_DAY)
				sea.ocean.advance(repeated, 2, session.PERIODS_PER_DAY)
			check(full == repeated, "Resuming a weather seed changed the voyage")
			session.story.food = 1
			session.story.water = 1
			session.story.time = session.PERIODS_PER_DAY * 2 - 1
			step_ocean(-1)
			check(session.story.crew == 20 and session.story.morale == 100 and session.story.food == 0,
					"A partial day's provisions incorrectly penalized morale")
			for i in session.PERIODS_PER_DAY * 10:
				if sea.voyage_lost:
					break
				step_ocean(-1)
			check(sea.voyage_lost and session.story.crew == 0 and not sea.get_node("%Commands").visible,
					"Depleted crew could still sail")
			sea.get_node("%Next").pressed.emit()
			await scene_changed
			check(current_scene.find_child("otto", true, false) != null and not session.story.has("voyage"),
					"Lost voyage remained active")
			if failures == 0:
				print("Sea ration exhaustion and loss checks passed.")
			quit(1 if failures else 0)
			return
		var time_before: int = session.story.time
		press("ui_cancel")
		step_ocean(2)
		check(session.story.time == time_before, "Menu navigation advanced the voyage")
		press("ui_cancel")
		var city := "lisbon" if args[0] == "--to-lisbon" else "seville"
		cross_to(city)
		if sea.arrival.get("street") == city:
			var left: int = session.story.food
			check(left > 0, "First crossing ran out of food")
			print("Arrived in %s on voyage day %d with %d food and %d water" % [
					city, session.story.voyage.days, left, session.story.water])
			var arrived: Dictionary = session.story.voyage
			confirm_entry()
			await scene_changed
			port = current_scene
			for field in ["x", "y", "fx", "fy"]:
				check(session.story.mooring[field] == arrived[field], "Lost position on entry " + field)
			var quay := Vector2i(54,68) if city == "lisbon" else Vector2i(42,68)
			check(port.state.port_id == city and port.state.cell == quay and port.opening != null,
					"Did not land on the destination street")
			walk_to("dock")
			press("ui_accept")
			check(not port.visit_result.is_empty(), "Destination dock event failed")
			press("ui_cancel")
			menu_snapshot("Save", save_path + (".lisbon" if city == "lisbon" else ".land"))
	else:
		check(false, "Unknown voyage test mode")
	if failures == 0:
		print("Native sailing checks passed ", args[0])
	quit(1 if failures else 0)
