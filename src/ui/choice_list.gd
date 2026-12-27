extends ItemList

var selected: int:
	get:
		var rows := get_selected_items()
		return -1 if rows.is_empty() else rows[0]


func _draw() -> void:
	# ItemList repeats every caption on hover. Keep explicit hints and clipped rows.
	for row in item_count:
		var clipped := get_item_rect(row, false).size.x > get_item_rect(row).size.x
		set_item_tooltip_enabled(row, clipped or not get_item_tooltip(row).is_empty())


func add_choice(caption: String, id: int, detail: Variant = null) -> void:
	var row := add_item(caption)
	set_item_metadata(row, {"id": id, "detail": detail})
	if row == 0:
		select(row)


func get_item_id(row: int) -> int:
	return get_item_metadata(row).id


func get_item_index(id: int) -> int:
	for row in item_count:
		if get_item_id(row) == id:
			return row
	return -1


func get_selected_id() -> int:
	var row := selected
	return -1 if row < 0 else get_item_id(row)


func get_detail(row: int) -> Variant:
	return get_item_metadata(row).detail
