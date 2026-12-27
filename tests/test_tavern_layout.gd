extends "res://tests/test_opening.gd"


func _run() -> void:
	var scene := preload("res://src/port.tscn").instantiate()
	var panel = scene.get_node("%RecruitPanel")
	panel.get_parent().remove_child(panel)
	scene.free()
	root.add_child(panel)
	var rows := panel.get_node("Rows") as Control
	var work = rows.get_node("Work")
	for i in panel.Work.size():
		work.add_item(str(i))
	panel.show()
	await process_frame
	await process_frame
	var initial: Rect2 = panel.get_rect()
	var vessel: ItemList = rows.get_node("Vessel")
	vessel.add_item("A")
	vessel.add_item("W".repeat(60))
	vessel.add_item("B")
	vessel.set_item_tooltip(2, "Custom hint")
	await process_frame
	await process_frame
	check(not vessel.is_item_tooltip_enabled(0) and vessel.is_item_tooltip_enabled(1)
			and vessel.is_item_tooltip_enabled(2), "Only clipped captions and explicit hints should have tooltips")
	vessel.set_item_text(1, "C")
	await process_frame
	await process_frame
	check(not vessel.is_item_tooltip_enabled(1), "A replaced caption retained a redundant tooltip")
	var ledger := vessel.get_global_rect()
	var quote: Label = rows.get_node("Quote")
	check(absf(ledger.size.x - rows.size.x * vessel.anchor_right) < 1.0, "First layout collapsed the ledger")
	check(quote.position.x > vessel.get_rect().end.x and quote.get_rect().end.x == rows.size.x,
			"First layout lost the right column")
	var leave: Button = rows.get_node("Leave")
	var gap := ledger.position.y - leave.get_global_rect().end.y
	var button: Button = work.get_child(0)
	var width := button.get_combined_minimum_size().x
	work.set_item_disabled(0, true)
	check(button.get_combined_minimum_size().x == width, "Disabling a command changed the row width")
	# Force wrapping independently of the installed fonts and language.
	for command in work.get_children():
		command.custom_minimum_size.x = work.size.x / (work.item_count - 1)
	await process_frame
	await process_frame
	check(work.get_line_count() > 1, "The command strip did not wrap")
	check(panel.position.y >= 0 and panel.get_rect().end == initial.end, "Wrapping moved the panel off screen")
	for name in ["Vessel", "People", "Hint", "Cash"]:
		var field: Control = rows.get_node(name)
		check(field.get_global_rect().position.y == ledger.position.y, "Wrapping shifted " + name)
		check(field.position.y >= work.get_rect().end.y + gap, "Commands overlap " + name)
	for _cycle in 2:
		work.hide()
		await process_frame
		check(panel.get_rect() == initial, "A hidden command strip still takes extra space")
		work.show()
		await process_frame
		check(rows.get_node("Vessel").get_global_rect() == ledger, "The ledger drifted after reopening")
	var exits := []
	panel.closed.connect(func(): exits.append(work.selected))
	for index in [panel.Work.GAMES, panel.Work.CONTACT]:
		panel.show()
		work.select(index)
		rows.hide()
		var activity: Control = panel.get_node("GamesPanel" if index == panel.Work.GAMES else "Contact")
		activity.show()
		check(panel.cancel_offer(), "The active tavern submenu did not handle cancellation")
		check(not activity.visible and not panel.visible and rows.visible, "The detail panel did not reset on exit")
		check(work.selected == index, "Exiting a tavern submenu changed the selected command")
	check(exits == [panel.Work.GAMES, panel.Work.CONTACT], "A submenu failed to close exactly once")
	panel.free()
	print("Tavern command wrapping and ledger alignment: ", failures, " failures")
	quit(int(failures > 0))
