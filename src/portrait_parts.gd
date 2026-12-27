extends RefCounted

const FILE := "combat/portrait-parts.bin"
const SIZE := Vector2i(64, 80)
const BANKS := 7
const COLORS := 8
const PALETTE_BYTES := COLORS * 3
const COMPOSITE := 0xc000
const VARIANTS := 0x3fff
# MAIN 0xBEFE..0xBFB3. Destination row, height, bit shift and variant count.
# The first two bands cover the face. The other three are ORed into it.
const LAYERS := [
	Vector4i(0, 33, 0, 8), Vector4i(33, 47, 3, 8), Vector4i(21, 18, 8, 8),
	Vector4i(29, 24, 6, 4), Vector4i(45, 19, 11, 8),
]
var data := PackedByteArray()
var palette: Array[Color] = []
var bank_size := _bank_size()


static func _bank_size() -> int:
	var size := 0
	for layer: Vector4i in LAYERS:
		size += layer.y * layer.w * SIZE.x
	return size


static func valid(blob: PackedByteArray) -> bool:
	if blob.size() != PALETTE_BYTES + BANKS * _bank_size():
		return false
	for i in range(PALETTE_BYTES, blob.size()):
		if blob[i] >= COLORS:
			return false
	return true


func _init() -> void:
	var path := "res://assets/generated/" + FILE
	if not FileAccess.file_exists(path):
		return
	data = FileAccess.get_file_as_bytes(path)
	if not valid(data):
		data.clear()
		push_error("Invalid portrait parts. Reimport the game materials.")
		return
	for i in COLORS:
		palette.append(Color8(data[3 * i], data[3 * i + 1], data[3 * i + 2]))


@warning_ignore("integer_division")
func compose(bank: int, code: int) -> Texture2D:
	if data.is_empty() or bank < 0 or bank >= BANKS:
		return null
	var pixels := PackedByteArray()
	pixels.resize(SIZE.x * SIZE.y)
	var offset := PALETTE_BYTES + bank * bank_size
	for layer: Vector4i in LAYERS:
		var length := layer.y * SIZE.x
		var start := offset + ((code >> layer.z) & (layer.w - 1)) * length
		var dest := layer.x * SIZE.x
		for i in length:
			pixels[dest + i] |= data[start + i]
		offset += layer.w * length
	var image := Image.create_empty(SIZE.x, SIZE.y, false, Image.FORMAT_RGB8)
	for i in pixels.size():
		image.set_pixel(i % SIZE.x, i / SIZE.x, palette[pixels[i]])
	return ImageTexture.create_from_image(image)
