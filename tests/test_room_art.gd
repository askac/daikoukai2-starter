extends "res://tests/test_opening.gd"

const Language := preload("res://src/game_language.gd")
const Dialogue := preload("res://src/facility_dialogue.gd")


func _run() -> void:
	var world = Language.read(Language.ROOT + "world/world.json")
	var panel := Dialogue.new()
	var pictures := {}
	var cities := 0
	var facilities := 0
	for city in world.ports:
		if not city.has("street") or city.street.is_empty():
			continue
		var data = Language.read(Language.ROOT + "ports/%s/port.json" % city.street)
		panel.rooms = data.doors
		panel.load_backdrops(int(data.region))
		cities += 1
		for key in data.doors:
			facilities += 1
			var path = panel.backdrops.get(key)
			check(path is String, "No room for %s/%s" % [city.street, key])
			if not path is String or pictures.has(path):
				continue
			var background := panel._backdrop(key)
			check(background != null and background.get_width() >= 1280 and background.get_height() >= 720,
					"Unreadable or low resolution room: " + path)
			check(panel._backdrop(key) == background, "Loaded the same painting twice")
			pictures[path] = true
	check(cities == 100 and facilities == 859 and pictures.size() == 78, "Unexpected Japanese room layout")
	panel.free()
	print("Checked ", cities, " streets, ", facilities, " doors and ", pictures.size(), " paintings: ", failures, " failures")
	quit(int(failures > 0))
