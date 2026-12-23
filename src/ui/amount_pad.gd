extends ColorRect

const OrderAmount := preload("res://src/ui/order_amount.gd")

# MAIN 0x099F2 keeps separate sums and products, with an eight-digit display.
enum Op { NONE, ADD, SUBTRACT, MULTIPLY, DIVIDE, EQUALS }
const SIGNS := ["", "+", "−", "×", "÷", "="]
const DISPLAY_MAX := 99_999_999 # MAIN 0x09B80 and 0x09BFB.
const LONG_MAX := 0x7fffffff # MAIN 0x098E4 returns a signed 32-bit product.

var field: OrderAmount
var draft := 0
var replace := true
var confirm: Button
var total := 0
var term := 0
var addition := Op.NONE
var product := Op.NONE


func setup(rooms: Control, maximum: String, cancel: String, accept: String) -> void:
	for input in rooms.find_children("*", "SpinBox"):
		if input is OrderAmount:
			input.add_keypad(self)
	%Display.add_theme_stylebox_override("panel", %Display.get_theme_stylebox("normal", "LineEdit"))
	%Scale.gui_input.connect(_scale_input)
	# MAIN DS:8B22. Keep Cancel beside the original confirmation key.
	for first in [7, 4, 1]:
		for digit in range(first, first + 3):
			_key(str(digit), _append.bind(digit))
		match first:
			7:
				_operator(Op.MULTIPLY)
				_key(maximum, _maximum)
			4:
				_operator(Op.DIVIDE)
				_key("C", _clear)
			1:
				_operator(Op.SUBTRACT)
				_key("←", _erase)
	_key("0", _append.bind(0))
	_operator(Op.EQUALS)
	_operator(Op.ADD)
	_key(cancel, _close)
	confirm = _key(accept, _accept)
	# Directional navigation and Tab must stay inside the modal keypad.
	var keys := %Keys.get_children()
	var columns: int = %Keys.columns
	for i in keys.size():
		var key: Button = keys[i]
		key.focus_previous = key.get_path_to(keys[i - 1])
		key.focus_next = key.get_path_to(keys[(i + 1) % keys.size()])
		key.focus_neighbor_left = key.get_path_to(keys[i - 1] if i % columns else key)
		key.focus_neighbor_right = key.get_path_to(keys[i + 1] if (i + 1) % columns else key)
		key.focus_neighbor_top = key.get_path_to(keys[i - columns] if i >= columns else key)
		key.focus_neighbor_bottom = key.get_path_to(keys[i + columns] if i + columns < keys.size() else key)


func _key(caption: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = caption
	button.custom_minimum_size = Vector2(52, 34)
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	button.add_theme_font_override("font", %Keys.get_theme_font("font"))
	button.pressed.connect(callback)
	%Keys.add_child(button)
	return button


func _operator(op: Op) -> void:
	_key(SIGNS[op], _calculate.bind(op))


func present(amount: OrderAmount) -> void:
	if visible or not amount.is_visible_in_tree() or not amount.editable or amount.max_value <= 0:
		return
	field = amount
	_reset()
	draft = int(field.value)
	replace = true
	%Limit.text = "%d – %d" % [field.min_value, field.max_value]
	_refresh()
	show()
	%Keys.get_child(0).grab_focus()


func _reset() -> void:
	total = 0
	term = 0
	addition = Op.NONE
	product = Op.NONE


# MAIN 0x098C4. Division truncates toward zero and leaves a zero
# divisor's dividend intact. Keep large products from wrapping into cash.
@warning_ignore("integer_division")
static func _apply(left: int, op: Op, right: int) -> int:
	match op:
		Op.ADD: return left + right
		Op.SUBTRACT: return left - right
		Op.MULTIPLY: return clampi(left * right, -LONG_MAX - 1, LONG_MAX)
		Op.DIVIDE: return left / right if right else left
	return right


func _result() -> int:
	var value := _apply(term, product, draft)
	return clampi(_apply(total, addition, value), -DISPLAY_MAX, DISPLAY_MAX)


func _calculate(op: Op) -> void:
	if op in [Op.MULTIPLY, Op.DIVIDE]:
		term = _apply(term, product, draft)
		product = op
	else:
		var value := _result()
		_reset()
		if op == Op.EQUALS:
			draft = value
		else:
			total = value
			addition = op
	if op != Op.EQUALS:
		draft = 0
	replace = true
	_refresh()


func _refresh() -> void:
	var op := product if product != Op.NONE else addition
	var number := draft
	if replace and op != Op.NONE:
		number = term if product != Op.NONE else total
	var expression := ""
	if addition != Op.NONE and (not replace or product != Op.NONE):
		expression = "%d %s" % [total, SIGNS[addition]]
	if product != Op.NONE and not replace:
		expression += " %d %s" % [term, SIGNS[product]]
	%Operator.text = expression.strip_edges()
	%Value.text = "%d %s" % [number, SIGNS[op]] if replace and op != Op.NONE else str(number)
	%Scale.value = 100.0 * number / field.max_value
	var amount := _result()
	confirm.disabled = amount < field.min_value or amount > field.max_value
	%Value.modulate = Color("#ff9c84") if confirm.disabled and (not replace or op == Op.NONE) else Color.WHITE


func _append(digit: int) -> void:
	if replace:
		draft = 0
		replace = false
	draft = mini(DISPLAY_MAX, draft * 10 + digit)
	_refresh()


# MAIN 0x09A58..0x09A9A scales the upper bound by a whole percentage.
@warning_ignore("integer_division")
func _scale_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
			return
	elif not event is InputEventMouseMotion or not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		return
	var percent := clampi(roundi(100.0 * event.position.x / %Scale.size.x), 0, 100)
	draft = int(field.max_value) * percent / 100
	replace = product == Op.NONE and addition == Op.NONE
	_refresh()


func _maximum() -> void:
	draft = int(field.max_value)
	replace = product == Op.NONE and addition == Op.NONE
	_refresh()


func _clear() -> void:
	_reset()
	draft = 0
	replace = false
	_refresh()


@warning_ignore("integer_division")
func _erase() -> void:
	draft /= 10
	replace = false
	_refresh()


func _accept() -> void:
	# Evaluate any pending term so confirmation cannot drop the last operand.
	var amount := _result()
	if amount >= field.min_value and amount <= field.max_value:
		field.value = amount
		_close()


func _close() -> void:
	hide()
	field.get_line_edit().grab_focus()
	field.get_line_edit().select_all()
	field = null


func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("port_context"):
		_close()
	elif event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.keycode
		if code in [KEY_KP_MULTIPLY, KEY_ASTERISK] or event.unicode == KEY_ASTERISK:
			_calculate(Op.MULTIPLY)
		elif code in [KEY_KP_DIVIDE, KEY_SLASH]:
			_calculate(Op.DIVIDE)
		elif code in [KEY_KP_ADD, KEY_PLUS] or event.unicode == KEY_PLUS:
			_calculate(Op.ADD)
		elif code in [KEY_KP_SUBTRACT, KEY_MINUS]:
			_calculate(Op.SUBTRACT)
		elif code == KEY_EQUAL:
			_calculate(Op.EQUALS)
		elif code >= KEY_0 and code <= KEY_9:
			_append(code - KEY_0)
		elif code >= KEY_KP_0 and code <= KEY_KP_9:
			_append(code - KEY_KP_0)
		elif code == KEY_END:
			_maximum()
		elif code == KEY_HOME or code == KEY_DELETE:
			_clear()
		elif code == KEY_BACKSPACE:
			_erase()
		elif code == KEY_KP_ENTER:
			_accept()
		else:
			return
		if visible and not confirm.disabled:
			confirm.grab_focus()
	else:
		return
	get_viewport().set_input_as_handled()
