extends "res://tests/test_room_layout.gd"

const Bank := preload("res://src/bank_account.gd")


func key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	if code >= KEY_0 and code <= KEY_9:
		event.unicode = code
	event.pressed = true
	root.push_input(event, true)
	event.pressed = false
	root.push_input(event, true)


func click(button: Control) -> void:
	var event := InputEventMouseButton.new()
	event.position = button.get_global_rect().get_center()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	root.push_input(event, true)
	event.pressed = false
	root.push_input(event, true)


func check_bank_limits() -> void:
	var data := {"gold": 1000, "rank": 0}
	check(Bank.limit(data, Bank.Work.DEPOSIT) == 0 and not Bank.transact(data, Bank.Work.DEPOSIT, 1),
			"Deposit opened below the cash threshold")
	data.gold += 1
	check(Bank.limit(data, Bank.Work.DEPOSIT) == 1001, "Cash above the threshold must all be available")
	Bank.store(data, Bank.ACCOUNT_LIMIT - 1, 0)
	check(Bank.limit(data, Bank.Work.DEPOSIT) == 1 and Bank.transact(data, Bank.Work.DEPOSIT, 1),
			"Lost the final coin of deposit capacity")
	data.gold = Bank.MAX_GOLD - Bank.COINS_PER_WORD + 1
	check(Bank.limit(data, Bank.Work.WITHDRAW) == 0, "Withdrawal ignored the initial cash check")
	data.gold -= 1
	var before := data.duplicate(true)
	check(not Bank.transact(data, Bank.Work.WITHDRAW, 101) and data == before, "An excessive withdrawal changed cash")
	check(Bank.transact(data, Bank.Work.WITHDRAW, 100) and data.gold == Bank.MAX_GOLD, "Cannot reach the cash cap")
	data = {"gold": Bank.ACCOUNT_LIMIT, "rank": 0}
	check(Bank.limit(data, Bank.Work.BORROW) == 1000, "The large-wallet reminder refused a loan")
	data.gold = 0
	check(Bank.transact(data, Bank.Work.BORROW, 900) and Bank.limit(data, Bank.Work.BORROW) == 0,
			"An exact hundred lost the counter's negative account word")
	var loaded := {"account_word": data.account_word}
	Bank.restore(loaded, data.bank_account)
	check(loaded.account_word == data.account_word and Bank.limit(loaded, Bank.Work.BORROW) == 0,
			"Reload changed the credit decision at an exact hundred")
	Bank.write_word(loaded, 0)
	check(Bank.account(loaded).balance == 100, "Script writes must keep the counter remainder")
	check(Bank.transact(data, Bank.Work.REPAY, 1) and Bank.limit(data, Bank.Work.BORROW) == 101,
			"Partial repayment did not release credit")
	check(Bank.transact(data, Bank.Work.REPAY, 899) and data.account_word == 0, "Repayment did not clear the account")
	data.rank = 1
	check(Bank.transact(data, Bank.Work.BORROW, 10901) and Bank.limit(data, Bank.Work.BORROW) == 0,
			"Credit check used the exact balance instead of the account word")


func _run() -> void:
	check_bank_limits()
	session = root.get_node("GameSession")
	check(session.load_port_world(), "Missing world data")
	await arrive("seville")
	enter("bank")
	var counter = port.get_node("%PortCounter")
	var pad = port.get_node("%AmountPad")
	var amount = counter.get_node("%Amount")
	var maximum: Button = counter.get_node("%Maximum")
	var work = counter.get_node("%Work")
	var edit: LineEdit = amount.get_line_edit()
	var story: Dictionary = port.visit_result.story
	var initial := story.duplicate(true)
	press("ui_accept")
	await process_frame
	await process_frame
	check(edit.has_focus() and amount.keypad.is_visible_in_tree(), "Missing bank input")
	check(edit.get_selected_text() == edit.text, "Default amount was not selected")
	key(KEY_1)
	key(KEY_5)
	key(KEY_0)
	press("ui_accept")
	check(amount.value == 150 and counter.get_node("%Apply").has_focus(), "Direct input failed")
	click(amount.keypad)
	await process_frame
	check(pad.visible and pad.draft == 150, "Cannot open the keypad with the pointer")
	if not pad.visible:
		quit(1)
		return
	var keys = pad.get_node("%Keys")
	click(keys.get_child(0))
	click(keys.get_child(3 * keys.columns))
	click(keys.get_child(3 * keys.columns))
	check(pad.draft == 700 and amount.value == 150, "Pointer entry did not replace the draft")
	click(keys.get_child(keys.columns - 1))
	check(pad.draft == amount.max_value and amount.value == 150, "Maximum changed the source field")
	key(KEY_END)
	check(pad.draft == Bank.limit(story, Bank.Work.DEPOSIT), "Keypad used the wrong deposit limit")
	for code in [KEY_HOME, KEY_6, KEY_5, KEY_5, KEY_3, KEY_6, KEY_KP_MULTIPLY, KEY_6, KEY_5, KEY_5, KEY_3, KEY_6, KEY_EQUAL]:
		key(code)
	check(pad.draft == pad.DISPLAY_MAX and pad.confirm.disabled, "A 32-bit product wrapped into the order")
	click(pad.get_node("%Scale"))
	check(pad.draft == 30000 and amount.value == 150, "Did not scale the limit by half")
	for code in [KEY_HOME, KEY_2, KEY_KP_ADD, KEY_3, KEY_KP_MULTIPLY, KEY_4, KEY_EQUAL]:
		key(code)
	check(pad.draft == 14, "Calculator lost multiplication precedence")
	for code in [KEY_KP_SUBTRACT, KEY_5, KEY_KP_DIVIDE, KEY_2, KEY_EQUAL]:
		key(code)
	check(pad.draft == 12, "Calculator did not truncate division")
	for code in [KEY_SLASH, KEY_0, KEY_EQUAL]:
		key(code)
	check(pad.draft == 12, "Division by zero changed the dividend")
	for code in [KEY_3, KEY_MINUS, KEY_5, KEY_EQUAL]:
		key(code)
	check(pad.draft == -2 and pad.confirm.disabled, "Accepted a negative deposit")
	click(keys.get_child(0))
	click(keys.get_child(3))
	click(keys.get_child(1))
	click(keys.get_child(3 * keys.columns + 1))
	check(pad.draft == 56 and amount.value == 150, "Pointer calculation changed the bank field")
	click(counter.get_node("%Apply"))
	check(story == initial and pad.visible, "Clicked through the keypad")
	press("ui_cancel")
	check(edit.has_focus() and amount.value == 150 and not pad.visible, "Cancel changed the input or closed the bank")
	press("ui_right")
	check(amount.keypad.has_focus(), "Cannot navigate to the keypad")
	press("ui_accept")
	await process_frame
	check(pad.visible and pad.is_ancestor_of(root.gui_get_focus_owner()), "Keypad did not take focus")
	if not pad.visible:
		quit(1)
		return
	for action in ["ui_left", "ui_up", "ui_focus_prev", "ui_focus_next"]:
		press(action)
		check(pad.is_ancestor_of(root.gui_get_focus_owner()), "Focus escaped the keypad")
	key(KEY_HOME)
	check(pad.draft == 0 and pad.confirm.disabled, "Allowed a zero deposit")
	press("ui_focus_prev")
	check(pad.is_ancestor_of(root.gui_get_focus_owner()), "Focus escaped with a disabled confirmation")
	key(KEY_KP_6)
	for i in 4:
		key(KEY_0)
	key(KEY_1)
	key(KEY_KP_ENTER)
	check(pad.visible and pad.confirm.disabled and amount.value == 150, "Accepted an excessive deposit")
	key(KEY_BACKSPACE)
	check(pad.draft == amount.max_value and not pad.confirm.disabled, "Backspace did not restore a valid value")
	key(KEY_HOME)
	key(KEY_2)
	key(KEY_0)
	key(KEY_0)
	key(KEY_KP_ADD)
	key(KEY_KP_5)
	key(KEY_0)
	click(pad.confirm)
	check(not pad.visible and amount.value == 250 and edit.has_focus(), "Keypad did not return the amount")
	press("ui_right")
	press("ui_right")
	check(maximum.has_focus(), "Cannot reach Maximum from the input")
	click(maximum)
	check(amount.value == Bank.limit(story, Bank.Work.DEPOSIT) and story == initial, "Maximum settled the order")
	work.get_child(work.get_item_index(Bank.Work.WITHDRAW)).pressed.emit()
	check(maximum.disabled and amount.keypad.disabled and not amount.editable, "Empty account allowed a withdrawal")
	work.get_child(work.get_item_index(Bank.Work.DEPOSIT)).pressed.emit()
	check(not maximum.disabled and not amount.keypad.disabled and amount.editable, "Failed to restore deposit controls")
	var notice = counter.get_node("%Notice")
	var staged := story.duplicate(true)
	counter.story = staged
	staged.gold = Bank.ACCOUNT_LIMIT
	work.get_child(work.get_item_index(Bank.Work.BORROW)).pressed.emit()
	check(not maximum.disabled and amount.max_value == Bank.BASE_CREDIT and not notice.text.is_empty(),
			"The loan reminder blocked the keypad or failed to appear")
	staged.gold = Bank.MAX_GOLD - Bank.COINS_PER_WORD
	Bank.store(staged, 200, 0)
	work.get_child(work.get_item_index(Bank.Work.WITHDRAW)).pressed.emit()
	click(maximum)
	check(amount.value == 200, "Withdrawal did not offer the full balance")
	var prior := staged.duplicate(true)
	click(counter.get_node("%Apply"))
	check(staged == prior and notice.text == counter.texts.page(109, counter.texts.service_messages),
			"The bank must refuse a withdrawal above the cash limit after amount entry")
	counter.story = story
	press("ui_cancel")
	press("ui_cancel")
	check(session.story.gold == initial.gold, "A cancelled order changed the wallet")
	session.story.time = 12 * session.PERIODS_PER_HOUR
	enter("exchange")
	press("ui_accept")
	await process_frame
	await process_frame
	var goods = port.get_node("%Exchange").get_node("%Quantity")
	var order: Dictionary = port.visit_result.story.duplicate(true)
	check(goods.is_visible_in_tree() and goods.max_value > 0, "Missing exchange order")
	click(goods.keypad)
	await process_frame
	check(pad.visible and pad.field == goods, "Missing quantity keypad")
	key(KEY_END)
	key(KEY_ENTER)
	check(not pad.visible and goods.value == goods.max_value and goods.get_line_edit().has_focus(),
			"Enter did not return the maximum quantity")
	check(port.visit_result.story == order, "Keypad bought goods without confirmation")
	press("ui_cancel")
	press("ui_cancel")
	await arrive("port-27")
	enter("church")
	port.get_node("%RoomExtra").pressed.emit()
	await check_layout()
	pad = port.get_node("%AmountPad")
	amount = port.get_node("%DonationAmount")
	click(amount.keypad)
	await process_frame
	check(pad.visible, "Cannot open the donation keypad")
	key(KEY_5)
	key(KEY_KP_ENTER)
	check(amount.value == 5 and not pad.visible, "Keypad did not apply the donation amount")
	press("ui_cancel")
	check(port.visit_result.story.gold == session.story.gold and not amount.visible, "Keypad submitted the donation")
	print("Direct amounts, keypad input, limits, focus and cancellation: ", failures, " failures")
	quit(int(failures > 0))
