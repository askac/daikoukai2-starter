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
		var menu: Button = $Row/MenuButton
		menu.custom_minimum_size.x = menu.get_minimum_size().x + $Row/MenuButton/Compass.offset_right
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


# MAIN 0xCA25..0xCA66 uses a twelve-hour clock only on the street.
@warning_ignore("integer_division")
func _street_time(session) -> String:
	var period: int = int(session.story.time) % session.PERIODS_PER_DAY
	var hour: int = period / session.PERIODS_PER_HOUR
	var minutes: int = (period % session.PERIODS_PER_HOUR) * 60 / session.PERIODS_PER_HOUR
	return "%d:%02d %s.M" % [(hour + 11) % 12 + 1, minutes, "A" if hour < 12 else "P"]


func refresh(session, opening: Opening, city_index: int, city_name: String) -> void:
	var story: Dictionary = session.story
	var date := Voyage.date_at(story.time, session.PERIODS_PER_DAY)
	$Calendar/Year.text = "A.D.  %d" % date.year
	$Calendar/Date.text = "%d.%2d" % [date.month, date.day]
	$Calendar/Time.text = _street_time(session)
	var title: Label = $Harbor/Heading/Title
	title.text = title.get_meta("format") % story.get("port_names", {}).get(str(city_index), city_name)
	_fit_label(title, title_size, title.size.x)
	# MAIN 0xCA7B..0xCAAB compares the three unsigned fame words.
	$Captain/Fame.text = str(maxi(int(story.get("trade_fame", 0)),
			maxi(int(story.get("battle_fame", 0)), int(story.get("adventure_fame", 0)))))
	var wallet := Voyage.Event.split_gold(int(story.gold))
	$Captain/Cash.text = str(wallet.coins)
	$Captain/Ingots.text = str(wallet.ingots)
	if market.visible:
		# MAIN 0xCB65..0xCBAE pairs each development value with its pending investment.
		var pending: Dictionary = story.get("investments", {}).get(harbor.street, {})
		market.get_node("Commerce").text = str(Voyage.Market.commerce(story, harbor))
		market.get_node("Investment").text = str(int(pending.get("pending", 0)))
		market.get_node("Industry").text = str(Voyage.Market.industry(story, harbor))
		market.get_node("IndustrialInvestment").text = str(int(pending.get("industrial_pending", 0)))
		market.get_node("AveragePrice").text = "%d%%" % Voyage.Market.average_price(story, harbor)
	if opening:
		var id: int = session.ROUTES[session.route].protagonist_id
		var captain: Dictionary = story.get("people", {}).get(str(id), {})
		var label: Label = $Captain/Name
		label.text = "%s %s" % [captain.get("name", opening.given_name), captain.get("surname", opening.surname)]
		var limit := maxf(captain_width, $Row/Enter.position.x - $Captain.position.x * 2)
		var width := _fit_label(label, name_size, name_width + limit - captain_width)
		$Captain.size.x = clampf(captain_width + width - name_width, captain_width, limit)
		label.size.x = name_width + $Captain.size.x - captain_width
		var region: Label = $Harbor/Heading/Region
		if harbor.has("trade_region"):
			var record := FIRST_REGION_NAME + int(harbor.trade_region)
			if opening.service_messages.has(str(record)):
				region.text = region.get_meta("format") % opening.page(record, opening.service_messages)
		elif city_index >= Voyage.Records.STREET_PORT_COUNT:
			region.text = region.get_meta("supply")
