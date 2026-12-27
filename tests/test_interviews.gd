extends "res://tests/test_room_layout.gd"

const Tavern := preload("res://src/tavern_crew.gd")
const Contracts := Tavern.Contracts
const Event := Tavern.Event
const Table := preload("res://src/tavern_game.gd")
const Parts := preload("res://src/portrait_parts.gd")
const SHIPMATE := 70
const FREE := 94
const OFFICER := 8
const ADMIRAL := 9
const PIRATE := 101

var panel
var list
var menu
var stage
var speech
var inn_return: String


func check_menu() -> void:
	await process_frame
	await process_frame
	var enabled := []
	for button: Button in menu.get_children():
		if button.disabled:
			check(button.focus_mode == Control.FOCUS_NONE, "Inactive service accepts focus")
		else:
			enabled.append(button)
	check(menu.get_child(Tavern.Work.CONTACT).disabled, "Expected the unavailable Seville contact")
	enabled.front().grab_focus()
	for i in enabled.size():
		check(enabled[i].has_focus(), "Wrong tavern focus at command %d" % i)
		press("ui_right")
	check(enabled.back().has_focus(), "Right arrow escaped to the street")
	for i in range(enabled.size() - 1, -1, -1):
		check(enabled[i].has_focus(), "Wrong reverse focus at command %d" % i)
		press("ui_left")
	check(enabled.front().has_focus(), "Left arrow escaped to the street")
	# Force two buttons per row without relying on any particular translation.
	for button: Button in menu.get_children():
		button.custom_minimum_size.x = (menu.size.x - menu.get_theme_constant("h_separation")) / 2
	await process_frame
	await process_frame
	var first: Button = menu.get_child(Tavern.Work.HIRE)
	var toast: Button = menu.get_child(Tavern.Work.TOAST)
	var interview: Button = menu.get_child(Tavern.Work.INTERVIEW)
	var games: Button = menu.get_child(Tavern.Work.GAMES)
	check(toast.position.y > first.position.y, "Expected wrapped services")
	press("ui_down")
	check(toast.has_focus(), "Down arrow missed the next row")
	press("ui_up")
	check(first.has_focus(), "Up arrow missed the previous row")
	interview.grab_focus()
	press("ui_right")
	check(games.has_focus(), "Wrapped navigation selected an unavailable service")
	press("ui_left")
	check(interview.has_focus(), "Cannot return to the interview command")


func open_interviews(inn: bool) -> void:
	await arrive("seville")
	session.story.time = 12 * session.PERIODS_PER_HOUR
	session.story.gold = 0
	session.story.scenario_seed = 1
	for id in [SHIPMATE, FREE, OFFICER, ADMIRAL, PIRATE]:
		Event.write_person(session.story, str(id), "disposition", 0 if inn else Contracts.AT_TAVERN)
		Event.write_person(session.story, str(id), "port", port.city_index)
	for row in [[OFFICER, 15, 2], [ADMIRAL, 11, 1], [PIRATE, Contracts.PIRATE_FLEET, 1], [FREE, 255, 0]]:
		Event.write_person(session.story, str(row[0]), "fleet", row[1])
		Event.write_person(session.story, str(row[0]), "role", row[2])
	Event.write_person(session.story, str(FREE), "loyalty", 100)
	Event.write_person(session.story, str(FREE), "sailing_level", 0)
	Event.write_person(session.story, str(FREE), "sword_level", 0)
	panel = port.get_node("%RecruitPanel")
	list = panel.get_node("Rows/People")
	menu = port.get_node("%ShopServices")
	stage = port.get_node("%Dialogue")
	speech = port.get_node("%Speech")
	enter("inn" if inn else "tavern")
	if port.get_node("%Next").is_visible_in_tree():
		press("ui_accept")
	if inn:
		inn_return = speech.text
		port.get_node("%RoomInterview").pressed.emit()
	else:
		await check_menu()
		press("ui_accept")
	await process_frame
	await process_frame
	check(list.has_focus() and not panel.in_interview(), "The list started a conversation by itself")
	var work = panel.get_node("Rows/Work")
	var back = panel.get_node("Rows/Leave")
	press("ui_up")
	check((back if inn else work.get_child(Tavern.Work.INTERVIEW)).has_focus(), "List lost its command")
	if not inn:
		press("ui_right")
		check(work.get_child(Tavern.Work.GAMES).has_focus(), "Ledger selected the unavailable contact")
		press("ui_right")
		press("ui_right")
		check(back.has_focus(), "The ledger lost focus to the street")
	press("ui_down")
	check(list.has_focus(), "Cannot return to the list")
	press("ui_right")
	check(panel.get_node("Rows/Hire").has_focus(), "Cannot confirm the chosen visitor")
	press("ui_left")
	check(list.has_focus(), "Cannot return from the interview button")


func select_person(id: int) -> void:
	var row: int = list.get_item_index(id)
	check(row >= 0, "Missing visitor " + str(id))
	if row >= 0:
		list.select(row)
		list.item_selected.emit(row)
		var sailor := Contracts.person(panel.pending, id)
		var quote: Label = panel.get_node("Rows/Quote")
		check(list.get_item_text(row) == "%s・%s" % [sailor.name, sailor.surname]
				and not quote.visible and quote.text.is_empty(), "Browsing revealed a profile or retained a quote")


func page(id: int, choices: int) -> void:
	var sailor := Contracts.person(panel.pending, id)
	check(not panel.visible and panel.in_interview() and stage.room_portrait != null, "Missing interview portrait")
	check(port.get_node("%RoomTitle").text == "%s・%s" % [sailor.name, sailor.surname], "Wrong speaker")
	check(menu.is_visible_in_tree() and menu.get_child_count() == choices and menu.get_child(0).has_focus(),
			"Incorrect interview choices or focus")
	check(speech.is_visible_in_tree() and not speech.text.is_empty(), "Missing speech")


func back_at(id: int) -> void:
	check(list.has_focus() and list.get_selected_id() == id and not panel.in_interview()
			and not menu.visible and not speech.visible, "Interview did not restore the selection")


func check_crew() -> void:
	var seed_before := int(panel.pending.scenario_seed)
	select_person(FREE)
	if panel.inn:
		select_person(SHIPMATE)
	check(panel.pending.scenario_seed == seed_before, "Browsing drew a greeting")
	var rng := Contracts.RandomSource.new(seed_before)
	var greeting := (69 if panel.inn else 134) + rng.below(3)
	if panel.inn:
		press("ui_accept")
	else:
		var click := InputEventMouseButton.new()
		click.position = list.global_position + list.get_item_rect(list.get_item_index(SHIPMATE)).get_center()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		root.push_input(click, true)
		click.pressed = false
		root.push_input(click, true)
	await process_frame
	await process_frame
	page(SHIPMATE, 1)
	check(panel.pending.scenario_seed == rng.state and speech.text == panel._message(greeting), "Wrong crew greeting")
	check(stage.room_portrait_rect().end.x < speech.position.x and speech.get_rect().end.y < menu.position.y
			and menu.get_rect().end.y == stage.reading_area.end.y - stage.SERVICE_MARGIN, "Crowded dialogue")
	press("ui_accept")
	back_at(SHIPMATE)
	check(panel.pending.scenario_seed == rng.state, "Returning drew a second greeting")


func check_visitors() -> void:
	for id in [ADMIRAL, OFFICER, FREE]:
		select_person(id)
		press("ui_accept")
		page(id, 1)
		check(speech.text == panel._message(72 if panel.inn else 41), "Missing first greeting")
		press("ui_accept")
		if id == FREE:
			check(speech.text == panel._message(75 if panel.inn else 43), "Missing independent navigator introduction")
		else:
			check(stage.room_portrait is ImageTexture and speech.text.contains(Contracts.person(panel.pending, id).name)
					and speech.text.contains(Event.Records.guild_info.countries[1]), "Wrong fleet or composite face")
		if not panel.inn:
			page(id, 1)
			press("ui_accept")
		page(id, 3 if panel.inn else 4)
		press("ui_cancel")
		back_at(id)
	select_person(PIRATE)
	press("ui_accept")
	page(PIRATE, 1)
	press("ui_accept")
	if not panel.inn:
		page(PIRATE, 4)
		menu.get_child(3).pressed.emit()
	back_at(PIRATE)


func check_talent() -> void:
	var state: Dictionary = panel.pending.duplicate(true)
	# Different temperaments grant six points for one drink.
	Event.write_person(state, str(panel.captain), "disposition", 0)
	Event.write_person(state, str(FREE), "disposition", 1)
	for skill in Contracts.ATTRIBUTES.slice(0, 5):
		Event.write_person(state, str(FREE), skill, 75)
	for example in [[24, 76, ""], [25, 75, ""], [25, 76, "seamanship"]]:
		Event.write_person(state, str(FREE), "loyalty", example[0])
		Event.write_person(state, str(FREE), "seamanship", example[1])
		var result := Contracts.treat(state, panel.captain, FREE)
		check(result.talent == example[2], "Wrong threshold for the drink hint")


func check_orders() -> void:
	select_person(FREE)
	panel.get_node("Rows/Hire").pressed.emit()
	press("ui_accept")
	if not panel.inn:
		press("ui_accept")
		press("ui_accept")
		check(speech.text == panel._message(76) and panel.pending.gold == 0, "Charged an unaffordable drink")
		press("ui_accept")
		panel.pending.gold = panel.drink_price
		press("ui_accept")
		check(panel.pending.gold == 0 and session.story.gold == 0, "Drink was not charged exactly once")
		for line in 2:
			if menu.get_child_count() == 1:
				press("ui_accept")
		page(FREE, 4)
	else:
		press("ui_accept")
		page(FREE, 1)
		press("ui_accept")
		back_at(FREE)
		press("ui_accept")
		press("ui_accept")
	var hire := 1 if panel.inn else 2
	for accept in [false, true]:
		menu.get_child(hire).pressed.emit()
		page(panel.captain, 1)
		press("ui_accept")
		page(FREE, 2)
		press("ui_accept" if accept else "ui_cancel")
		check((FREE in Event._roster(panel.pending)) == accept and panel.pending.gold == 0, "Wrong contract outcome")
		press("ui_accept")
		if not accept and panel.inn:
			back_at(FREE)
			press("ui_accept")
			press("ui_accept")
	back_at(FREE)
	press("ui_accept")
	page(FREE, 1)
	press("ui_accept")
	back_at(FREE)


func check_debt() -> void:
	await open_interviews(false)
	var story: Dictionary = panel.pending
	story.common_block = 1
	story.common_bank = Event.new_bank()
	var words: Array = story.common_bank.variables
	words[6] = 5
	words[17] = FREE
	words[19] = 1
	Event.write_person(story, str(panel.captain), "challenge_stat", 0)
	for seed_value in [1, 3]:
		words[18] = 1
		story.scenario_seed = seed_value
		var before := int(story.gold)
		select_person(FREE)
		for step in 3:
			press("ui_accept")
		menu.get_child(1).pressed.emit()
		page(panel.captain, 1)
		check(story.scenario_seed == seed_value and story.gold == before, "Debt resolved during the greeting")
		if seed_value == 1:
			press("ui_cancel")
			back_at(FREE)
			check(story.scenario_seed == seed_value and words[18] == 1, "Cancelled greeting collected the debt")
			for step in 3:
				press("ui_accept")
			menu.get_child(1).pressed.emit()
		press("ui_accept")
		page(FREE, 1)
		press("ui_accept")
		page(panel.captain, 1)
		check(words[18] == 1 and story.gold == before and Contracts.person(story, FREE).port == panel.city_id,
				"Debt changed the roster or balance before the last reply")
		if seed_value == 1:
			press("ui_accept")
			check(story.gold == before + 50000 and words[18] == 0, "Wrong debt payment")
			press("ui_cancel")
			back_at(FREE)
		else:
			press("ui_cancel")
			check(story.gold == before and words[18] == 1 and list.has_focus() and list.get_item_index(FREE) == -1,
					"Escaped debtor left a stale entry or a payment")
	press("ui_cancel")
	press("ui_cancel")


func check_empty_room(inn: bool) -> void:
	await arrive("seville")
	session.story.time = 12 * session.PERIODS_PER_HOUR
	for id in Event.person_catalog():
		Event.write_person(session.story, id, "disposition", Contracts.AT_TAVERN if inn else 0)
	enter("inn" if inn else "tavern")
	if port.get_node("%Next").is_visible_in_tree():
		press("ui_accept")
	var commands := port.get_node("%ShopServices") as Control
	var button: Button = port.get_node("%RoomInterview") if inn else commands.get_child(Tavern.Work.INTERVIEW)
	button.pressed.emit()
	check(port.reply_panel != null and commands.get_child_count() == 1 and not port.get_node("%RecruitPanel").visible,
			"Empty roster exposed a blank ledger")
	press("ui_accept")
	if not inn:
		button = commands.get_child(Tavern.Work.INTERVIEW)
	check(button.has_focus() and port.reply_panel == null, "Empty roster did not return to the service menu")
	press("ui_cancel")


func check_tables() -> void:
	await arrive("seville")
	session.story.time = 12 * session.PERIODS_PER_HOUR
	enter("tavern")
	if port.get_node("%Next").is_visible_in_tree():
		press("ui_accept")
	port.get_node("%ShopServices").get_child(Tavern.Work.GAMES).pressed.emit()
	var game = port.get_node("%RecruitPanel/GamesPanel")
	for kind in ["Blackjack", "Dice"]:
		var rng := Table.RandomSource.new(int(game.story.scenario_seed))
		game.get_node("%" + kind).pressed.emit()
		check(game.faces.size() == (2 if kind == "Blackjack" else Table.SEATS), "Missing players at the table")
		for seat in game.table.opponents.size():
			var code := rng.below(Parts.VARIANTS) | Parts.COMPOSITE
			var bank := rng.below(Parts.BANKS)
			check(game.table.opponents[seat] == Vector2i(bank, code) and game.faces[seat] != null, "Wrong opponent")
		game.get_node("%Hands").queue_redraw()
		await process_frame
		check(game.story.scenario_seed == rng.state, "Redraw changed the next deal")
		press("ui_cancel")
	press("ui_cancel")
	press("ui_cancel")


func check_bargain() -> void:
	await arrive("seville")
	session.story.time = 12 * session.PERIODS_PER_HOUR
	enter("exchange")
	press("ui_accept")
	var shop = port.get_node("%Exchange")
	var goods = shop.get_node("%Commodity")
	for row in goods.item_count:
		goods.select(row)
		goods.item_selected.emit(row)
		if shop._unit_price() >= 100 and not shop.get_node("%Haggle").disabled:
			break
	var price: int = shop._unit_price()
	var gold: int = shop.story.gold
	for id in [shop.captain, SHIPMATE]:
		Event.write_person(shop.story, str(shop.captain), "skill_flags", int(id == shop.captain))
		Event.write_person(shop.story, str(SHIPMATE), "role", Tavern.Management.Role.ACCOUNTANT)
		Event.write_person(shop.story, str(SHIPMATE), "skill_flags", 2)
		shop.get_node("%Haggle").pressed.emit()
		check(shop.negotiation != null, "No negotiation available")
		if not shop.negotiation:
			return
		shop.get_node("%Bid").value = 1
		shop.get_node("%Offer").pressed.emit()
		shop.get_node("%Continue").pressed.emit()
		var officer := Contracts.person(shop.story, id)
		check(port.reply_panel == shop and port.get_node("%RoomTitle").text == "%s・%s" % [officer.name, officer.surname],
				"Missing counteroffer speaker")
		if id == SHIPMATE:
			press("ui_accept")
			check(shop.visible and shop.get_node("%Continue").has_focus(), "Missing merchant reply")
			press("ui_accept")
			check(shop._unit_price() < price, "Negotiated price was lost")
		press("ui_cancel")
		check(shop.visible and shop.story.gold == gold and shop._unit_price() == price,
				"Merely speaking changed the purchase")
	press("ui_cancel")
	press("ui_cancel")


func _run() -> void:
	session = root.get_node("GameSession")
	check(session.load_port_world(), "Missing world data")
	var parts := FileAccess.get_file_as_bytes("res://assets/generated/" + Parts.FILE)
	check(Parts.valid(parts) and not Parts.valid(parts.slice(1)), "Incorrect portrait bank length")
	if not parts.is_empty():
		parts[Parts.PALETTE_BYTES] = Parts.COLORS
		check(not Parts.valid(parts), "Invalid palette index accepted")
	for inn in [false, true]:
		await open_interviews(inn)
		if not inn:
			check_talent()
		await check_crew()
		check_visitors()
		check_orders()
		press("ui_cancel")
		if inn:
			check(port.get_node("%RoomInterview").has_focus() and speech.text == inn_return, "Lost the inn message")
		else:
			check(menu.get_child(Tavern.Work.INTERVIEW).has_focus(), "Lost the tavern command")
		press("ui_cancel")
		await check_empty_room(inn)
	await check_debt()
	await check_tables()
	await check_bargain()
	print("Navigator portraits, greetings, actions, cancellation and hiring: ", failures, " failures")
	quit(int(failures > 0))
