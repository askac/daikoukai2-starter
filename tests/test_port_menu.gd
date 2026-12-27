extends "res://tests/test_room_layout.gd"


func check_street() -> void:
	var saved: Dictionary = session.story
	var story := saved.duplicate(true)
	session.story = story
	var captain = port.get_node("Bar/Captain")
	var market = port.get_node("Bar/Harbor/Market")
	var clock = port.get_node("Bar/Calendar/Time")
	story.time = 8 * session.PERIODS_PER_HOUR
	story.gold = 0
	port._refresh_street()
	check(clock.text == "8:00 A.M" and captain.get_node("Fame").text == "0", "Wrong morning or fame")
	check(market.get_node("Commerce").text == "780" and market.get_node("Industry").text == "770"
			and market.get_node("Investment").text == "0" and market.get_node("IndustrialInvestment").text == "0"
			and market.get_node("AveragePrice").text == "100%", "Wrong initial Lisbon market")
	var fame := 0
	for wallet in [[0, 0, 0], [9999, 9999, 0], [10000, 0, 1], [60000, 0, 6], [2642211, 2211, 264],
			[600000000, 0, 60000]]:
		story.gold = wallet[0]
		port._refresh_street()
		check(captain.get_node("Cash").text == str(wallet[1]) and captain.get_node("Ingots").text == str(wallet[2])
				and story.gold == wallet[0], "Wrong coin/ingot display at %d" % wallet[0])
	for field in ["trade_fame", "battle_fame", "adventure_fame"]:
		fame += 123
		story[field] = fame
		port._refresh_street()
		check(captain.get_node("Fame").text == str(fame), "Street did not use the highest fame")
	story.trade_fame = 50000
	story.gold = 2642211
	story.time = 17 * session.PERIODS_PER_HOUR
	story.investments = {"lisbon": {"commerce": 801, "pending": 91, "industry": 852, "industrial_pending": 50000}}
	story.market_indices = {"lisbon": [51, 50, 49, 48, 47, 46, 45, 44, 43, 42]}
	var snapshot := story.duplicate(true)
	port._refresh_street()
	check(clock.text == "5:00 P.M" and captain.get_node("Fame").text == "50000", "Wrong evening or fame")
	check(market.get_node("Commerce").text == "801" and market.get_node("Investment").text == "91"
			and market.get_node("Industry").text == "852" and market.get_node("IndustrialInvestment").text == "50000"
			and market.get_node("AveragePrice").text == "96%", "Wrong investments or rounded price index")
	check(story == snapshot, "Drawing the street changed the save")
	await process_frame
	await process_frame
	var bottom := 0.0
	for key in ["Commerce", "Investment", "Industry", "IndustrialInvestment", "AveragePrice"]:
		var label: Label = market.get_node(key)
		var rect := label.get_rect()
		check(rect.position.y >= bottom and market.size.y >= rect.end.y, "Crowded or misplaced " + key)
		bottom = rect.end.y
	session.story = saved
	port._refresh_street()


func check_panel() -> void:
	await process_frame
	await process_frame
	var panel: Control = port.get_node("Menu/Panel")
	var area := panel.get_global_rect()
	check(port.get_global_rect().encloses(area) and not area.has_point(port.size / 2),
			"City commands cover the player or escape the street")
	check(area.end.x == port.get_node("Bar/Row/MenuButton").get_global_rect().end.x,
			"City commands are not aligned with the menu button")
	check(not area.intersects(port.get_node("Bar/Harbor").get_global_rect()), "City commands obscure the harbor")
	for key in ["%Doors", "%Save", "%Load", "%Status"]:
		check(not port.get_node(key).is_visible_in_tree(), "Redundant city command " + key)
	for key in ["%Information", "%Management", "%FleetCommand", "%Items", "%Wait", "%System",
			"%Browser", "%Resume", "%Chart", "%LocalMap"]:
		var button: Button = port.get_node(key)
		check(button.is_visible_in_tree() and not button.text.is_empty() and area.encloses(button.get_global_rect()),
				"Missing city command " + key)


func _run() -> void:
	session = root.get_node("GameSession")
	var scratch := DirAccess.create_temp("port-menu")
	session.save_directory = scratch.get_current_dir()
	await arrive("lisbon")
	await check_street()
	var fleet = port.get_node("%FleetManifest")
	var book = fleet.get_node("%Book")
	var before: Dictionary = session.story.duplicate(true)
	press("ui_cancel")
	await check_panel()
	check(port.get_node("Menu/Panel/Actions").columns == 1, "Unnecessary break in the regular street menu")
	port.get_node("%ReplayEnding").show()
	port.get_node("%Legacy").show()
	port._fit_street_menu()
	await check_panel()
	port.get_node("%Legacy").hide()
	port._refresh_commands()
	await check_panel()
	for key in ["%Information", "%Management", "%FleetCommand"]:
		var command: Button = port.get_node(key)
		command.grab_focus()
		press("ui_accept")
		check(fleet.visible and not port.menu.visible and not port.get_node("Bar").visible,
				"Opening a fleet section left the street controls visible")
		check(book.visible == (key != "%FleetCommand"), "Wrong starting page for " + key)
		if book.visible:
			check(book.management == (key == "%Management"), "Wrong ledger")
			if book.management:
				var commands = book.get_node("%Commands")
				for i in commands.item_count:
					commands.get_child(i).pressed.emit()
					await process_frame
					await process_frame
					for action in book.get_node("Page/Actions").get_children():
						if action.visible:
							check(action.get_global_rect().end.y == book.get_node("%Back").get_global_rect().end.y,
									"Fleet action is not aligned with Back: " + str(i))
		else:
			await process_frame
			await process_frame
			check(fleet.get_node("%Back").get_global_rect().end.y == fleet.get_node("Rows").get_global_rect().end.y,
					"Transfer commands are not at the bottom")
		press("ui_cancel")
		check(not fleet.visible and port.menu.visible and command.has_focus(), "Lost focus after " + key)
	port.get_node("%LocalMap").pressed.emit()
	await process_frame
	check(port.get_node("%PortMap").is_visible_in_tree() and not port.get_node("Bar").visible,
			"Street labels show through the map")
	press("ui_cancel")
	check(port.get_node("%LocalMap").has_focus() and port.get_node("Bar").visible, "Map did not restore the menu")
	check(session.story == before, "Browsing city commands changed the visit")
	port.get_node("%Resume").pressed.emit()
	check(not port.menu.visible and not port.get_node("Bar/Row/MenuButton").disabled, "Cannot resume walking")
	session.story.erase("flagship")
	press("ui_cancel")
	check(port.get_node("%Management").disabled and port.get_node("%FleetCommand").disabled,
			"Shipless captain can dispatch ship orders")
	press("ui_accept")
	check(book.is_visible_in_tree() and not book.management, "Shipless captain cannot open information")
	press("ui_cancel")
	check(port.get_node("%Information").has_focus(), "Did not restore the information command")
	print("City menu, map and direct ledger navigation: ", failures, " failures")
	quit(int(failures != 0))
