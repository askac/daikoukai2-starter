extends CenterContainer

signal landed
signal updated
signal closed

const Shore := preload("res://src/shore.gd")
enum Question { TREAT, RAID, WATER, DISCARD, LAND }

var story: Dictionary
var world: Dictionary
var choices: Dictionary
var direction: int
var site: Dictionary
var texts
var dry := false
var at_village := false
var spring := false
var goodwill := 0
var question: Question
var vessels: Array
var food_left := 0


func _ready() -> void:
	%Survey.pressed.connect(_survey)
	%Search.pressed.connect(_search)
	%Treat.pressed.connect(_ask.bind(Question.TREAT))
	%Raid.pressed.connect(_ask.bind(Question.RAID))
	for index in Shore.EDGES.size():
		var button := Button.new()
		button.add_theme_font_override("font", %LandingPoints.get_theme_font("font"))
		button.add_theme_font_size_override("font_size", 14)
		button.add_theme_color_override("font_disabled_color", %LandingPoints.get_theme_color("font_color", "Label"))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(_select_landing.bind(index))
		%LandingPoints.add_child(button)
	%CancelLanding.pressed.connect(_leave)
	%ConfirmShore.pressed.connect(_answer.bind(true))
	%CancelShore.pressed.connect(_answer.bind(false))
	%Hold.item_selected.connect(_select_hold)
	%Barrels.setup(%Stow)
	%Stow.pressed.connect(_stow)
	%StopLoading.pressed.connect(_stop_loading)
	%FieldRepair.pressed.connect(_begin_repair)
	%RepairShip.item_selected.connect(_show_repairs)
	%RepairPart.item_selected.connect(_show_repairs)
	%Materials.setup(%ApplyRepair)
	%ApplyRepair.pressed.connect(_repair)
	%EndRepair.pressed.connect(_end_repair)
	%StandBy.pressed.connect(_wait)
	%Relaunch.pressed.connect(_leave)


func begin(helm, options: Dictionary) -> void:
	story = helm.session.story
	world = helm.ocean.world
	texts = helm.texts
	choices = options
	direction = int(story.voyage.get("shore_direction", -1))
	show()
	if story.voyage.has("shore_wait"):
		if direction >= 0:
			_arrive(choices[direction])
		else:
			var ship: Dictionary = story.voyage
			var village := {}
			if ship.shore_wait == Shore.WAIT_VILLAGE:
				village = Shore.legacy_village(helm.chart_villages, Vector2i(ship.x, ship.y), helm.ocean.dimensions.x)
			_arrive({"site": village, "dry": ship.shore_wait == Shore.WAIT_DRY})
		return
	var edges: PackedStringArray = %LandingPoints.get_meta("edges")
	var places: PackedStringArray = %LandingPoints.get_meta("places")
	for index in Shore.EDGES.size():
		var button: Button = %LandingPoints.get_child(index)
		button.disabled = not choices.has(index)
		if button.disabled:
			button.text = edges[index] + "　—"
			continue
		var choice: Dictionary = choices[index]
		var kind := 2 if Shore.is_village(story, choice.site) else int(choice.dry)
		button.text = %LandingPoints.get_meta("format") % [edges[index], places[kind], choice.point.x, choice.point.y]
		if direction < 0:
			direction = index
	_show_points()


func _show_points() -> void:
	%ShoreActions.hide()
	%ShoreText.text = %LandingPoints.get_meta("prompt")
	%LandingPoints.show()
	%CancelLanding.show()
	%LandingPoints.get_child(direction).grab_focus()


func _select_landing(index: int) -> void:
	if not %LandingPoints.is_visible_in_tree() or not choices.has(index):
		return
	direction = index
	%LandingPoints.hide()
	%CancelLanding.hide()
	_ask(Question.LAND)


func _arrive(choice: Dictionary) -> void:
	site = choice.site
	dry = choice.dry
	for key in ["passage", "stopped", "shore_wait", "shore_direction"]:
		story.voyage.erase(key)
	spring = Shore.spring(story, dry)
	goodwill = 0
	at_village = Shore.is_village(story, site)
	if at_village:
		Shore.survey(story, site)
	%LandingPoints.hide()
	%CancelLanding.hide()
	%ShoreActions.show()
	%Search.text = texts.village_labels[0]
	%Treat.text = texts.village_labels[1]
	%Raid.text = texts.village_labels[2]
	%Survey.text = texts.coast_labels[2]
	%FieldRepair.text = texts.coast_labels[1]
	%StandBy.text = texts.village_labels[4] if at_village else texts.coast_labels[3]
	%Search.visible = at_village
	%Treat.visible = at_village
	%Raid.visible = at_village
	%Survey.visible = not at_village
	%FieldRepair.visible = not at_village
	%ShoreText.text = _location()
	landed.emit()
	_refresh()
	%Relaunch.grab_focus()


func _location() -> String:
	return %ShoreText.get_meta("village" if at_village else "landed")


func _refresh() -> void:
	%FieldRepair.disabled = not story.has("flagship")
	updated.emit()


func _survey() -> void:
	if not %Survey.is_visible_in_tree() or _take_treasure():
		return
	_find_water()


func _take_treasure() -> bool:
	var id := Shore.collect(story, site)
	if id < 0:
		return false
	%ShoreText.text = _page(431) % Shore.Records.display_name([17, id, 0], story)
	_refresh()
	return true


func _page(id: int) -> String:
	return texts.page(id, texts.service_messages)


func _search() -> void:
	if not %Search.is_visible_in_tree() or %Search.disabled:
		return
	var result := Shore.discover(story, site, goodwill)
	if result.is_empty():
		return
	var message := _page(result.message)
	if result.has("kind"):
		message = message % %ShoreText.get_meta("kinds")[result.kind]
		if result.message == 430:
			message += _page(427) % result.lost
		message += "\n" + Shore.Records.display_name([18, result.id, 0], story)
	%ShoreText.text = message
	_refresh()
	%Relaunch.grab_focus()


func _ask(kind: Question) -> void:
	question = kind
	if kind == Question.LAND:
		var village := Shore.is_village(story, choices[direction].site)
		%ShoreText.text = (_page(439) if village else "") + _page(440)
	else:
		%ShoreText.text = _page([433, 436, 424, 211][kind])
	%ConfirmShore.text = %ConfirmShore.get_meta("answers")[kind]
	if kind == Question.TREAT:
		%ConfirmShore.text = %ConfirmShore.text % Shore.GIFT_BARRELS
	%ShoreActions.hide()
	%ShoreLoad.hide()
	%ShoreChoice.show()
	%ConfirmShore.grab_focus()


func _answer(confirmed: bool) -> void:
	if not %ShoreChoice.is_visible_in_tree():
		return
	%ShoreChoice.hide()
	if question == Question.LAND:
		if confirmed:
			_arrive(choices[direction])
		else:
			_show_points()
		return
	if not confirmed and question == Question.DISCARD:
		%ShoreLoad.show()
		_select_hold(%Hold.selected)
		%Hold.grab_focus()
		return
	%ShoreActions.show()
	%ShoreText.text = _location()
	var button: Button = [%Treat, %Raid, %Survey, %Raid][question]
	button.grab_focus()
	if not confirmed:
		return
	match question:
		Question.TREAT:
			if Shore.treat(story):
				goodwill += Shore.GOODWILL
				%ShoreText.text = _page(434) % goodwill
			else:
				%ShoreText.text = _page(435)
		Question.RAID:
			var result := Shore.raid(story)
			goodwill = 0
			var notice := _page(437) % result.food
			if result.hostile:
				notice += "\n" + _page(438) + _page(427) % result.lost
			_begin_loading(result.food, notice)
		Question.WATER:
			%ShoreText.text = _page(425)
		Question.DISCARD:
			food_left = 0
	_refresh()


func _find_water() -> void:
	if dry:
		_ask(Question.WATER)
	elif spring:
		_begin_loading(0, _page(426))
	else:
		%ShoreText.text = _page(425)


func _begin_loading(food: int, notice: String) -> void:
	food_left = food
	vessels = Shore.Yard.fleet(story, world)
	if vessels.is_empty():
		food_left = 0
		%ShoreText.text = notice + "\n" + _page(422)
		return
	%Hold.clear()
	for vessel in vessels:
		%Hold.add_item(vessel.name)
	%ShoreActions.hide()
	%ShoreLoad.show()
	_select_hold(0)
	%ShoreText.text = notice + "\n" + %ShoreText.text
	%Hold.grab_focus()


func _select_hold(index: int) -> void:
	var vessel: Dictionary = vessels[index]
	var space := Shore.room(story, vessel)
	var limit := mini(space, food_left) if food_left > 0 else space
	%Barrels.max_value = limit
	%Barrels.value = limit
	%Barrels.editable = limit > 0
	%Stow.disabled = limit == 0
	if food_left > 0:
		%ShoreText.text = %ShoreText.get_meta("remaining") % [food_left, space]
	else:
		var label := str(vessel.name).trim_suffix(%ShoreText.get_meta("ship_suffix"))
		%ShoreText.text = _page(423) % [label, space] if space > 0 else _page(422)


func _stow() -> void:
	if not %ShoreLoad.is_visible_in_tree() or %Stow.disabled:
		return
	if %Barrels.get_line_edit().has_focus():
		%Barrels.apply()
	var amount := int(%Barrels.value)
	if food_left > 0 and amount > food_left:
		return
	if not Shore.stow(story, vessels[%Hold.selected], amount, food_left > 0):
		return
	updated.emit()
	if food_left > 0:
		food_left -= amount
		if food_left == 0:
			_stop_loading()
			return
	_select_hold(%Hold.selected)
	%Hold.grab_focus()


func _stop_loading() -> void:
	if food_left > 0:
		_ask(Question.DISCARD)
		return
	%ShoreLoad.hide()
	%ShoreActions.show()
	%ShoreText.text = _location()
	%Relaunch.grab_focus()


func _begin_repair() -> void:
	if not %FieldRepair.is_visible_in_tree():
		return
	vessels = Shore.Yard.fleet(story, world)
	if vessels.is_empty():
		return
	%RepairShip.clear()
	for vessel in vessels:
		%RepairShip.add_item(vessel.name)
	%RepairPart.clear()
	for label in %RepairPart.get_meta("parts"):
		%RepairPart.add_item(label)
	%ShoreActions.hide()
	%ShoreRepair.show()
	_show_repairs()
	%RepairShip.grab_focus()


func _show_repairs(_index := 0) -> void:
	var vessel: Dictionary = vessels[%RepairShip.selected]
	var part: String = Shore.PARTS[%RepairPart.selected]
	var limit := Shore.repair_limit(story, vessel, part)
	var readings := PackedStringArray()
	var damaged := false
	for i in Shore.PARTS.size():
		var field: String = Shore.PARTS[i]
		var current := int(vessel.condition[field])
		var cap := Shore.part_limit(vessel, field)
		readings.append("%s %d/%d" % [%RepairPart.get_item_text(i), current, cap])
		damaged = damaged or current < cap
	var prompt := _page(421) % limit if limit else _page(419)
	if not damaged:
		prompt = _page(418)
	elif vessel.condition[part] >= Shore.part_limit(vessel, part):
		prompt = _page(420)
	%ShoreText.text = "   ".join(readings) + "\n" + prompt
	%Materials.max_value = limit
	%Materials.value = limit
	%Materials.editable = limit > 0
	%ApplyRepair.disabled = limit == 0


func _repair() -> void:
	if not %ShoreRepair.is_visible_in_tree() or %ApplyRepair.disabled:
		return
	if %Materials.get_line_edit().has_focus():
		%Materials.apply()
	var part: String = Shore.PARTS[%RepairPart.selected]
	if Shore.repair(story, vessels[%RepairShip.selected], part, int(%Materials.value)):
		_show_repairs()
		updated.emit()
		%RepairPart.grab_focus()


func _end_repair() -> void:
	%ShoreRepair.hide()
	%ShoreActions.show()
	%ShoreText.text = _location()
	%FieldRepair.grab_focus()


func _wait() -> void:
	var mode := Shore.WAIT_DRY if dry else Shore.WAIT_COAST
	if at_village:
		mode = Shore.WAIT_VILLAGE
	if direction >= 0:
		story.voyage.shore_direction = direction
	story.voyage.shore_wait = mode
	_leave()


func cancel() -> void:
	if %ShoreChoice.visible:
		_answer(false)
	elif %ShoreLoad.visible:
		_stop_loading()
	elif %ShoreRepair.visible:
		_end_repair()
	else:
		_leave()


func _leave() -> void:
	hide()
	closed.emit()
