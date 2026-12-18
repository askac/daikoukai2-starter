extends Control

const Voyage := preload("res://src/voyage.gd")
const Opening := preload("res://src/opening.gd")
# MESSAGE.DAT records 385 onward name the trade regions in world-table order.
const FIRST_REGION_NAME := 385

var harbor := {}
@onready var market := $Harbor/Market
@onready var captain_width: float = $Captain.size.x
@onready var name_width: float = $Captain/Name.size.x
@onready var name_size: int = $Captain/Name.get_theme_font_size("font_size")
@onready var title_size: int = $Harbor/Heading/Title.get_theme_font_size("font_size")


func _ready() -> void:
	var engraving := Opening.texture("res://src/ui/harbor-engravings.png")
	if engraving:
		var side := engraving.get_width()
		var panels := [$Calendar/Figurehead, $Row/MenuButton/Compass]
		for i in panels.size():
			var crop := AtlasTexture.new()
			crop.atlas = engraving
			crop.region = Rect2(0, i * side, side, side)
			panels[i].texture = crop


func load_harbor(session, street: String) -> void:
	if not session.port_ocean and FileAccess.file_exists(Voyage.DIRECTORY + "world.json"):
		var ocean := Voyage.new()
		if ocean.load_world():
			session.port_ocean = ocean
	if session.port_ocean:
		harbor = session.port_ocean.harbor(street)
	market.visible = harbor.has("commercial_value") and harbor.has("industry")
	if not market.visible:
		$Harbor.offset_bottom = $Harbor.offset_top + $Harbor/Heading.offset_bottom + $Harbor/Heading.offset_top


func _fit_label(label: Label, point_size: int, available: float) -> float:
	var font := label.get_theme_font("font")
	var minimum: int = $Harbor/Heading/Region.get_theme_font_size("font_size")
	var width := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size).x
	while width > available and point_size > minimum:
		point_size -= 1
		width = font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size).x
	label.add_theme_font_size_override("font_size", point_size)
	return ceilf(width)


func refresh(session, opening: Opening, city_index: int, city_name: String) -> void:
	var story: Dictionary = session.story
	var date := Voyage.date_at(story.time, session.PERIODS_PER_DAY)
	$Calendar/Year.text = "A.D.  %d" % date.year
	$Calendar/Date.text = "%02d.%02d" % [date.month, date.day]
	$Calendar/Time.text = session.time_label()
	var title: Label = $Harbor/Heading/Title
	title.text = story.get("port_names", {}).get(str(city_index), city_name)
	_fit_label(title, title_size, title.size.x)
	$Captain/Cash.text = str(int(story.gold))
	if market.visible:
		market.get_node("Commerce").text = str(Voyage.Market.commerce(story, harbor))
		market.get_node("Industry").text = str(Voyage.Market.industry(story, harbor))
		market.get_node("Investment").text = str(int(story.get("investments", {}).get(harbor.street, {}).get("pending", 0)))
	if opening:
		var id: int = session.ROUTES[session.route].protagonist_id
		var captain: Dictionary = story.get("people", {}).get(str(id), {})
		var label: Label = $Captain/Name
		label.text = "%s %s" % [captain.get("name", opening.given_name), captain.get("surname", opening.surname)]
		var limit := maxf(captain_width, $Row/Enter.position.x - $Captain.position.x * 2)
		var width := _fit_label(label, name_size, name_width + limit - captain_width)
		$Captain.size.x = clampf(captain_width + width - name_width, captain_width, limit)
		label.size.x = name_width + $Captain.size.x - captain_width
		$Captain/Cash.offset_right = label.offset_right
		if harbor.has("trade_region"):
			var record := FIRST_REGION_NAME + int(harbor.trade_region)
			if opening.service_messages.has(str(record)):
				$Harbor/Heading/Region.text = opening.page(record, opening.service_messages)
