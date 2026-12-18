extends GridContainer

enum Gauge { TURNING, DRIVE, HULL, CREW, MORALE }

@export var gauge_labels: PackedStringArray

var bars: Array[ProgressBar] = []
var readings: Array[Label] = []


func _ready() -> void:
	for caption in gauge_labels:
		var label := Label.new()
		label.text = caption
		add_child(label)

		var bar := ProgressBar.new()
		bar.show_percentage = false
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.custom_minimum_size = Vector2(28, 7)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		bars.append(bar)
		add_child(bar)

		var value := Label.new()
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		readings.append(value)
		add_child(value)


func refresh(story: Dictionary, design: Dictionary) -> void:
	var condition: Dictionary = story.flagship.get("condition", {})
	var turning := int(condition.get("turning", design.turning))
	var drive := int(condition.get("drive", design.drive))
	var hull := int(condition.get("hull", story.get("scripted_hull", design.commissioned_hull)))
	var max_hull := int(condition.get("max_hull", story.get("scripted_max_hull", design.commissioned_hull)))
	var crew := int(story.crew)
	var crew_capacity := int(design.crew_capacity)
	var morale := int(story.morale)
	_set_gauge(Gauge.TURNING, turning, 100, str(turning))
	_set_gauge(Gauge.DRIVE, drive, 100, str(drive))
	_set_gauge(Gauge.HULL, hull, max_hull, "%d/%d" % [hull, max_hull])
	_set_gauge(Gauge.CREW, crew, crew_capacity, "%d/%d" % [crew, crew_capacity])
	_set_gauge(Gauge.MORALE, morale, 100, "%d%%" % morale)


func _set_gauge(index: int, amount: int, limit: int, caption: String) -> void:
	bars[index].max_value = maxi(1, limit)
	bars[index].value = amount
	readings[index].text = caption
