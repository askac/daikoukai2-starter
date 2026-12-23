extends "res://tests/test_room_layout.gd"

const Bank := preload("res://src/bank_account.gd")
const Counter := preload("res://src/port_counter.gd")
const Yard := preload("res://src/shipyard.gd")
const Exchange := preload("res://src/exchange.gd")
const Tavern := preload("res://src/tavern_crew.gd")
const DEPOSIT := 150


func check_shop(place: String, path: String, orders: Array, unavailable := []) -> void:
	var before: Dictionary = session.story.duplicate(true)
	var menu: Control = port.get_node("%ShopServices")
	var panel = port.get_node(path)
	enter(place)
	if port.get_node("%Next").is_visible_in_tree():
		press("ui_accept")
	await check_layout("%ShopServices")
	check(port.shop_panel == panel and not panel.visible, "Expected the shop entrance first: " + place)
	if not menu.visible or not port.shop_commands:
		return
	var pending: Dictionary = port.visit_result
	var story: Dictionary = pending.story
	var commands = port.shop_commands
	var first: int = commands.get_child(0).get_instance_id()
	check(menu.get_child_count() == commands.item_count + 1, "Unexpected command count: " + place)
	for i in commands.item_count:
		var button: Button = menu.get_child(i)
		check(button.text == commands.get_item_text(i) and button.disabled == commands.is_item_disabled(i),
				"Entrance and detail commands differ: " + place)
	for id in unavailable:
		var blocked: Button = menu.get_child(commands.get_item_index(id))
		check(blocked.disabled and not blocked.has_focus(), "A shipless captain can use " + blocked.text)
		blocked.pressed.emit()
		check(menu.visible and not panel.visible, "A disabled command opened a detail panel")
	for id in orders:
		var index: int = commands.get_item_index(id)
		var choice: Button = menu.get_child(index)
		check(not choice.disabled, "Unavailable shop fixture: " + choice.text)
		choice.grab_focus()
		press("ui_accept")
		check(panel.is_visible_in_tree() and not menu.visible and commands.get_selected_id() == id,
				"Wrong detail command: " + place)
		check(not port.get_node("%Dialogue/RoomHeader").visible and port.get_node("%Dialogue").layout.active < 0,
				"Shop entrance covers the detail panel: " + place)
		await process_frame
		await process_frame
		if panel == port.get_node("%PortCounter") or panel == port.get_node("%ShipyardPanel"):
			var apply: Button = panel.get_node("%Apply")
			# BoxContainer distributes whole logical pixels within fractional anchors.
			var rows: Control = panel.get_node("Rows")
			var bottom := rows.global_position.y + floorf(rows.size.y)
			check(is_equal_approx(apply.get_global_rect().end.y, bottom),
					"Misaligned confirmation in %s: %s vs %s" % [place, apply.get_global_rect().end.y, bottom])
		if place == "bank":
			var amount: SpinBox = panel.get_node("%Amount")
			check(amount.get_line_edit().has_focus(), "The bank amount did not take focus")
			amount.value = DEPOSIT
			if id == Bank.Work.DEPOSIT:
				panel.get_node("%Apply").pressed.emit()
				panel.get_node("%Back").pressed.emit()
			else:
				press("ui_cancel")
		else:
			if place == "tavern" and id == Tavern.Work.GAMES:
				check(panel.get_node("GamesPanel").is_visible_in_tree(), "The games submenu did not open")
			press("ui_cancel")
		await check_layout("%ShopServices")
		check(not panel.visible and menu.get_child(index).has_focus(), "Lost command focus: " + place)
		check(is_same(port.visit_result, pending) and is_same(port.visit_result.story, story)
				and commands.get_child(0).get_instance_id() == first, "A detail panel restarted the visit: " + place)
		check(session.story == before, "A detail panel settled the visit early: " + place)
		check(port.get_node("%RoomCash").text == port.get_node("%PortCounter").get_meta("cash") % story.gold,
				"Stale wallet at the shop entrance: " + place)
		if place == "bank":
			check(story.gold == before.gold - DEPOSIT and Bank.account(story).balance == DEPOSIT,
					"Deposit or cancelled withdrawal changed the pending balance")
	if place == "bank":
		menu.get_child(commands.item_count).pressed.emit()
	else:
		press("ui_cancel")
	check(not port.get_node("%Dialogue").visible and port.visit_result.is_empty(), "Cannot leave " + place)
	check(session.story.time == before.time + pending.duration, "Expected exactly one visit duration: " + place)
	if place == "bank":
		check(session.story.gold == before.gold - DEPOSIT and Bank.account(session.story).balance == DEPOSIT,
				"Leaving the bank did not settle the deposit exactly once")


func check_yard_rules() -> void:
	var original: bool = session.modern_rules
	for modern in [false, true]:
		session.modern_rules = modern
		await arrive("seville")
		session.story.time = 12 * session.PERIODS_PER_HOUR
		enter("shipyard")
		if port.get_node("%Next").is_visible_in_tree():
			press("ui_accept")
		var yard = port.get_node("%ShipyardPanel")
		var data: Dictionary = yard.story
		var design: Dictionary = Yard.fleet(data, yard.world)[0].design
		var cap := int(design.max_hull) - 2
		data.flagship.condition = {"max_hull": cap, "hull": cap - 5, "turning": design.turning - 1,
				"drive": design.drive - 2}
		var menu = port.get_node("%ShopServices")
		menu.get_child(yard.get_node("%Work").get_item_index(Yard.Work.REPAIR)).pressed.emit()
		var sub = yard.get_node("%SubWork")
		check(sub.visible == modern and sub.item_count == (2 if modern else 0), "Wrong repair menu")
		var before := data.duplicate(true)
		check(not Yard.service(data, yard.world, 0, Yard.Work.OVERHAUL) and data == before,
				"Original rules allowed a direct overhaul")
		var apply: Button = yard.get_node("%Apply")
		apply.pressed.emit()
		check(data.gold == before.gold - 8 * Yard.REPAIR_PER_POINT and data.flagship.condition.max_hull == cap
				and data.flagship.condition.hull == cap and data.flagship.condition.drive == design.drive
				and data.flagship.condition.turning == design.turning, "Repair changed the hull ceiling or cost")
		if modern:
			sub.get_child(sub.get_item_index(Yard.Work.OVERHAUL)).pressed.emit()
			apply.pressed.emit()
			check(data.gold == before.gold - 8 * Yard.REPAIR_PER_POINT - 2 * Yard.OVERHAUL_PER_POINT
					and data.flagship.condition.max_hull == design.max_hull, "Modern overhaul did not restore the ceiling")
		press("ui_cancel")
		press("ui_cancel")
	session.modern_rules = original


func check_ship_sale() -> void:
	await arrive("seville")
	session.story.time = 12 * session.PERIODS_PER_HOUR
	enter("shipyard")
	if port.get_node("%Next").is_visible_in_tree():
		press("ui_accept")
	var yard = port.get_node("%ShipyardPanel")
	var data: Dictionary = yard.story
	var menu = port.get_node("%ShopServices")
	var sale := int(yard.get_node("%Work").get_item_index(Yard.Work.SELL))
	menu.get_child(sale).pressed.emit()
	var apply: Button = yard.get_node("%Apply")
	check(apply.disabled, "Can sell the last ship")
	press("ui_cancel")
	check(Yard.add_escort(data, yard.world, 5, 69, "Second"), "Could not add a successor")
	if not data.has("escorts"):
		return
	data.escorts["1"].water = 9
	menu.get_child(sale).pressed.emit()
	var subject = yard.get_node("%Subject")
	var stages := [201, 209, 210, 211, 212, 213]
	check(yard.sale == stages, "Flagship sale omitted a decision")
	var before := data.duplicate(true)
	for stop in range(1, stages.size()):
		for i in stop:
			apply.pressed.emit()
			check(yard.sale[0] == stages[i + 1] and data == before, "Sale changed the fleet before the quote")
		press("ui_cancel")
		check(yard.visible and yard.sale == stages and data == before, "Cancellation lost a ship or its stores")
	subject.select(1)
	subject.item_selected.emit(1)
	check(yard.sale == [201, 213], "A partial barrel counted as cargo or an empty sale skipped its quote")
	apply.pressed.emit()
	check(data == before and yard.sale == [213], "Empty escort sold before accepting the price")
	data.escorts["1"].water = 10
	subject.item_selected.emit(1)
	check(yard.sale == [201, 211, 213], "Full barrel did not count as cargo")
	data.escorts["1"].crew = 10
	data.escorts["1"].water = 0
	subject.item_selected.emit(1)
	check(yard.sale == [201, 212, 213], "Crew dismissal is not independent of cargo")
	subject.select(0)
	subject.item_selected.emit(0)
	var proceeds := Yard.quote(yard.vessels[0], Yard.Work.SELL, data, yard.harbor)
	for step in stages:
		check(yard.sale[0] == step and yard.get_node("%Assignment").visible == (step == 210), "Wrong successor prompt")
		apply.pressed.emit()
	check(not data.has("escorts") and data.flagship.name == "Second" and data.crew == 10
			and data.gold == before.gold + proceeds and apply.disabled, "Sale failed to preserve the successor or pay once")
	press("ui_cancel")
	press("ui_cancel")


func _run() -> void:
	session = root.get_node("GameSession")
	check(session.load_port_world(), "Missing world data")
	await arrive("seville")
	session.story.time = 12 * session.PERIODS_PER_HOUR
	await check_shop("bank", "%PortCounter", [Bank.Work.DEPOSIT, Bank.Work.WITHDRAW])
	await check_shop("item_shop", "%PortCounter", [Counter.Shopping.BUY, Counter.Shopping.SELL])
	await check_shop("shipyard", "%ShipyardPanel", [Yard.Work.REPAIR, Yard.Work.NEW])
	await check_shop("exchange", "%Exchange", [Exchange.Mode.BUY, Exchange.Mode.PRICES])
	await check_shop("tavern", "%RecruitPanel", [Tavern.Work.HIRE, Tavern.Work.GAMES, Tavern.Work.TOAST])
	await arrive("seville")
	for key in ["flagship", "ship_collected", "crew"]:
		session.story.erase(key)
	await check_shop("exchange", "%Exchange", [Exchange.Mode.PRICES], [Exchange.Mode.BUY, Exchange.Mode.SELL])
	await check_shop("tavern", "%RecruitPanel", [Tavern.Work.TOAST], [Tavern.Work.HIRE, Tavern.Work.DISMISS])
	await check_yard_rules()
	await check_ship_sale()
	print("Shop entrances, repeat orders, shipless captains and settlement: ", failures, " failures")
	quit(int(failures > 0))
