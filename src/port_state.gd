extends RefCounted

const SAVE_SCHEMA := "native-port-save-v1"
const FACINGS := [&"north", &"east", &"south", &"west"]

var port_id: String
var doors: Dictionary
var rows: Array
var cell: Vector2i
var facing := &"south"


func _init(port: Dictionary) -> void:
	port_id = port.id
	doors = port.get("doors", {})
	rows = port.walk
	cell = Vector2i(port.spawn[0], port.spawn[1])


func can_stand(at: Vector2i) -> bool:
	return at.y >= 0 and at.y < rows.size() and at.x >= 0 and at.x < rows[at.y].length() and rows[at.y][at.x] == "1"


func step(direction: Vector2i) -> bool:
	if direction == Vector2i.ZERO:
		return false
	if absi(direction.x) > 1 or absi(direction.y) > 1:
		return false
	if direction.y:
		facing = &"south" if direction.y > 0 else &"north"
	else:
		facing = &"east" if direction.x > 0 else &"west"
	var target := cell + direction
	if not can_stand(target):
		return false
	if direction.x and direction.y:
		if not can_stand(cell + Vector2i(direction.x, 0)) or not can_stand(cell + Vector2i(0, direction.y)):
			return false
	cell = target
	return true


func snapshot() -> Dictionary:
	return {"schema": SAVE_SCHEMA, "port": port_id, "x": cell.x, "y": cell.y, "facing": facing}


func restore(data: Variant) -> bool:
	if not data is Dictionary or data.get("schema") != SAVE_SCHEMA or data.get("port") != port_id:
		return false
	if data.get("facing") not in FACINGS:
		return false
	for key in ["x", "y"]:
		var number = data.get(key)
		if typeof(number) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(number) or number != floor(number):
			return false
		if number < 0 or number >= (rows.size() if key == "y" else rows[0].length()):
			return false
	var target := Vector2i(data.x, data.y)
	if not can_stand(target):
		return false
	cell = target
	facing = data.facing
	return true


func save_to(path: String) -> bool:
	return write_snapshot(path, snapshot())


static func write_snapshot(path: String, data: Dictionary) -> bool:
	var temporary := "%s.%d.tmp" % [path, OS.get_process_id()]
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if not file:
		return false
	var payload := JSON.stringify(data)
	var stored := file.store_string(payload)
	file.close()
	if stored and FileAccess.get_file_as_string(temporary) == payload:
		if DirAccess.rename_absolute(temporary, path) == OK:
			return true
	DirAccess.remove_absolute(temporary)
	return false


func load_from(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	return restore(JSON.parse_string(FileAccess.get_file_as_string(path)))
