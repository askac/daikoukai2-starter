extends PanelContainer

signal closed

const Language := preload("res://src/game_language.gd")
const Equipment := preload("res://src/equipment.gd")
const Use := preload("res://src/item_use.gd")
var story: Dictionary
var items: Array
var texts
var battle
var chosen: int
var chart: Dictionary
var coast: ImageTexture


func _ready() -> void:
	%Item.item_selected.connect(func(_index): _describe())
	%Equip.pressed.connect(_equip)
	%Use.pressed.connect(_use)
	%Surveyor.item_activated.connect(func(_index): _use())
	%Map.draw.connect(_draw_map)
	%Back.pressed.connect(close)


func begin(pending: Dictionary, source, turn = null, item := -1) -> bool:
	var catalog = Language.read("res://assets/generated/combat/combat.json")
	if not catalog is Dictionary or not catalog.get("items") is Array:
		return false
	story = pending
	items = catalog.items
	texts = source
	battle = turn
	chosen = item
	%Use.text = texts.item_labels[1]
	%Surveyor.hide()
	%Map.hide()
	%Item.visible = not battle
	%Equip.visible = not battle
	%Use.show()
	_list_items()
	show()
	if battle:
		%Use.grab_focus()
	elif %Item.item_count > 0:
		%Item.grab_focus()
	else:
		%Back.grab_focus()
	return true


func _list_items() -> void:
	%Item.clear()
	var carried := Equipment.carried(story)
	var counts := {}
	for id in carried:
		if id >= 0 and id < items.size():
			counts[id] = int(counts.get(id, 0)) + 1
	for id: int in counts:
		%Item.add_choice(items[id].name if counts[id] == 1 else get_meta("stack") % [items[id].name, counts[id]], id)
	%Bag.text = items[chosen].name if battle else get_meta("capacity") % [carried.size(), Equipment.PACK_SLOTS]
	var index: int = %Item.get_item_index(chosen)
	if index >= 0:
		%Item.select(index)
	_describe()


func _describe() -> void:
	if not battle:
		chosen = %Item.get_selected_id()
	var id := chosen
	%Equip.disabled = true
	%Use.disabled = id < 0 or id not in Equipment.carried(story)
	if id < 0:
		%Details.text = get_meta("empty")
		return
	var item: Dictionary = items[id]
	if Equipment.category(int(item.kind)).is_empty():
		%Details.text = get_meta("carried")
		return
	%Use.disabled = true
	var active := id in Equipment.equipped(story, items).values()
	%Details.text = get_meta("equipped" if active else "unequipped") % int(item.power)
	%Equip.text = get_meta("remove" if active else "equip")
	%Equip.disabled = false


func _equip() -> void:
	if not is_visible_in_tree() or %Equip.disabled:
		return
	var selected := Equipment.equipped(story, items)
	if Equipment.toggle(selected, %Item.get_selected_id(), items):
		story.equipment = selected
		_describe()


func _message(id: int) -> String:
	return texts.page(id, texts.service_messages)


func _surveyors() -> void:
	%Surveyor.clear()
	var lead := int(story.flagship.captain_id)
	for id in Use.Event._roster(story):
		if id == 255 or id == lead:
			continue
		%Surveyor.add_choice("・".join([Use.Maps.Records.display_name([3, id, 0], story),
				Use.Maps.Records.display_name([3, id, 13], story)]), id)
	%Surveyor.add_choice(get_meta("estimate"), lead)
	%Item.hide()
	%Equip.hide()
	%Surveyor.show()
	%Surveyor.grab_focus()


func _use() -> void:
	if not %Use.is_visible_in_tree() or %Use.disabled:
		return
	var id: int = %Surveyor.get_selected_id() if %Surveyor.visible else -1
	var result := Use.apply(story, items, chosen, id, battle)
	if result.is_empty():
		return
	if result.has("choose"):
		%Details.text = _message(result.message)
		if not %Surveyor.visible:
			_surveyors()
		else:
			%Surveyor.grab_focus()
		return
	%Surveyor.hide()
	%Item.visible = not battle
	%Equip.visible = not battle
	if result.has("coordinates"):
		var location: Dictionary = result.coordinates
		%Details.text = _message(127 if location.south else 126) % location.latitude
		%Details.text += _message(129 if location.west else 128) % location.longitude
		if result.estimate:
			%Details.text = _message(760) + %Details.text
	elif result.has("hour"):
		%Details.text = get_meta("watch") % [result.hour, result.minute]
	elif result.has("chart"):
		chart = result
		if not coast:
			coast = ImageTexture.create_from_image(Image.load_from_file(Use.Clock.Voyage.DIRECTORY + "coast.png"))
		%Bag.text = items[chosen].name
		%Details.text = get_meta("treasure")
		%Item.hide()
		%Equip.hide()
		%Use.hide()
		%Map.show()
		%Map.queue_redraw()
		%Back.grab_focus()
		return
	elif result.has("message"):
		%Details.text = _message(result.message)
	else:
		if int(items[chosen].kind) == Use.Kind.CONSUMABLE:
			_list_items()
			if not battle:
				(%Item if %Item.item_count else %Back).grab_focus()
		%Details.text = get_meta(result.note)
	if battle and %Use.disabled:
		%Back.grab_focus()
	elif not get_viewport().gui_get_focus_owner():
		%Use.grab_focus()


func _draw_map() -> void:
	var corner: Vector2i = chart.chart
	var side := Use.Maps.SECTOR * 2
	var panel: Control = %Map
	var scale_px := minf(panel.size.x, panel.size.y) / side
	var origin := (panel.size - Vector2.ONE * side * scale_px) / 2
	var point: Vector2i = chart.site - corner
	point.x = posmod(point.x, coast.get_width())
	var first := mini(side, coast.get_width() - corner.x)
	panel.draw_texture_rect_region(coast, Rect2(origin, Vector2(first, side) * scale_px), Rect2i(corner, Vector2i(first, side)))
	if first < side:
		var extent := Vector2(side - first, side)
		panel.draw_texture_rect_region(coast, Rect2(origin + Vector2.RIGHT * first * scale_px, extent * scale_px),
				Rect2(Vector2(0, corner.y), extent))
	var mark := origin + (Vector2(point) + Vector2.ONE * 0.5) * scale_px
	panel.draw_circle(mark, 5, Color.BLACK)
	panel.draw_circle(mark, 3, Color.GOLD)


func close() -> void:
	if %Map.visible or %Surveyor.visible:
		%Map.hide()
		%Surveyor.hide()
		%Item.visible = not battle
		%Equip.visible = not battle
		%Use.show()
		_list_items()
		%Use.grab_focus()
		return
	hide()
	battle = null
	closed.emit()
