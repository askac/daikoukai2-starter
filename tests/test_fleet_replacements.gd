extends "res://tests/test_voyage.gd"

const Traffic := Voyage.Traffic
const Battle := preload("res://src/naval_turn.gd")
const Event := Voyage.Event
const RandomSource := Voyage.GameRandom
var ocean: Voyage


func defeated(slot: String) -> Dictionary:
	var fleet: Dictionary = ocean.world.fleets[slot]
	var id := str(int(fleet.admiral))
	var state := Traffic.initial(fleet)
	state.merge({"flags": 0, "admiral": Traffic.NO_ADMIRAL, "ships": {}, "fleet_status": 0}, true)
	return {"time": 35, "market_seed": 3, "flagship": {"captain_id": 1}, "traffic": {slot: state},
			"people": {id: {"fleet": Traffic.NO_ADMIRAL, "port": 255, "role": 0, "flags": int(fleet.nation)}}}


func check_month() -> void:
	var story := defeated("1")
	var original: Dictionary = ocean.world.fleets["1"].duplicate(true)
	Voyage.Market.settle_month(ocean.world, story, 2)
	var state: Dictionary = story.traffic["1"]
	if not ocean.world.has("replacements"):
		check(state.ships.is_empty(), "Partial replacement using a legacy cache")
		return
	check(state.ships.size() >= 5, "No replacement ships assigned at month end")
	check(ocean.world.fleets["1"] == original, "Month end modified the shared fleet template")
	check(Traffic.valid(ocean, story.traffic), "Invalid replacement fleet")


func restored(slot: String, draw: int, income := 0, vacant := true) -> Dictionary:
	var story := defeated(slot)
	if not vacant:
		story.people.clear()
	story.record_overrides = {}
	for home in ocean.world.nations.size():
		story.record_overrides[Traffic.Records.COUNTRY_INCOME % home] = income if home == 0 else 1000
	Traffic.Replacements.settle(ocean.world, story, RandomSource.new(draw))
	return story


func check_schema() -> void:
	var world: Dictionary = ocean.world.duplicate()
	var data: Dictionary = world.replacements.duplicate(true)
	world.replacements = data
	data.groups[0].divisor = 0
	check(not Voyage.Market.valid_rules(world), "Zero replacement divisor accepted")
	data.groups[0].divisor = ocean.world.replacements.groups[0].divisor
	data.groups[1].types[0][0] = world.ship_types.size()
	check(not Voyage.Market.valid_rules(world), "Missing ship design accepted")
	data.groups = ocean.world.replacements.groups
	data.names[0].pop_back()
	check(not Voyage.Market.valid_rules(world), "Partial name table accepted")
	world.erase("replacements")
	check(Voyage.Market.valid_rules(world), "Previous chart format no longer loads")


func check_assignment() -> void:
	# No free generation slot. The hulls wait even though a sailor is available.
	var waiting := restored("1", 1, 0, false)
	var reserve: Dictionary = waiting.traffic["1"]
	check(not Traffic.active(reserve) and reserve.ships.size() == 5, "Empty search activated a fleet")
	var veteran := restored("1", 0)
	check(veteran.traffic["1"].admiral == 83, "Missed the first free officer")
	var story := restored("11", 1)
	var state: Dictionary = story.traffic["11"]
	check(Traffic.active(state) and state.ships.size() == 5 and state.gold_units in range(101, 104),
			"Mixed the shared hull budget with the local commissioning funds")
	if not Traffic.active(state):
		return
	var id := str(int(state.admiral))
	var officer: Dictionary = story.people[id]
	check(officer.fleet == 11 and officer.role == 1 and officer.port == 255 and officer.flags == 33,
			"Replacement officer not assigned to the new command")
	check(state.port_wait in range(5, 15) and state.home_port == ocean.world.nations[1].capital,
			"Recommissioned outside the capital or with an invalid wait")
	check(Traffic.valid(ocean, story.traffic) and Event.valid_people(story.people), "Invalid recommission")
	for unit in Traffic.surviving_ships(ocean.world.fleets["11"], state):
		check(unit.gun_type in range(4, 7) and unit.type_id in [7, 8]
				and unit.max_hull == ocean.world.ship_types[int(unit.type_id)].design_hull, "Incorrect merchant stock")
	var larger := restored("1", 0, 500)
	check(larger.traffic["1"].ships.size() == Traffic.Supplies.FLEET_SLOTS, "Budget failed to fill reserve")
	var military := restored("5", 0)
	check(military.traffic["5"].ships.size() == 5, "Wrong naval allocation")
	var patrol := restored("7", 0)
	check(patrol.traffic["7"].ships.size() == Traffic.Supplies.FLEET_SLOTS, "Patrol counted ships instead of fleets")
	for record in patrol.traffic["7"].ships.values():
		check(record.stock.gun_type in range(1, 4), "Incorrect naval armament")
	var former := defeated("1")
	former.people["6"].flags = 32
	check(Traffic.Replacements._officer(former, ocean.world.replacements, 0, RandomSource.new(0)) == 6,
			"Available home officer was not recalled")
	former.people["6"].disposition = 2
	check(Traffic.Replacements._officer(former, ocean.world.replacements, 6, RandomSource.new(0)) == 6,
			"Pirate search ignored officer disposition")

	former.navigators = [6]
	check(Traffic.Replacements._officer(former, ocean.world.replacements, 0, RandomSource.new(0)) != 6,
			"Reassigned a player navigator in a legacy save")
	# An active slot without its first ship can only receive that ship.
	var active := Traffic.initial(ocean.world.fleets["1"])
	active.ships = {}
	var left := Traffic.Replacements._supply(ocean.world.fleets["1"], active, [8], 5, true, RandomSource.new(0))
	check(left == 4 and active.ships.keys() == ["0"], "Ignored the active slot limit")

	# This draw would duplicate an existing name. Changing the display
	# language must not influence the second pair or subsequent draws.
	var names: Dictionary = ocean.world.replacements
	check(int(names.initial["66"]) == 589, "Missing initial pair")
	Traffic.Replacements._generate(former, names, "6", 2, 0, RandomSource.new(191))
	check(former.people["6"].name_pair == 573, "Duplicate name or wrong retry order")
	var invalid: Dictionary = story.traffic.duplicate(true)
	invalid["11"].ships["0"].stock.type_id = ocean.world.ship_types.size()
	check(not Traffic.valid(ocean, invalid), "Unrecognized replacement type accepted")
	invalid["11"].ships["0"].stock = {"type_id": 1, "gun_type": 0}
	check(not Traffic.valid(ocean, invalid), "Invalid replacement weapon accepted")
	var invalid_people: Dictionary = story.people.duplicate(true)
	invalid_people[id].name_pair = Traffic.Replacements.NAME_PAIRS
	check(not Event.valid_people(invalid_people), "Invalid generated name accepted")


func check_capture() -> void:
	var raised := restored("1", 1)
	var state: Dictionary = raised.traffic["1"]
	if not Traffic.active(state):
		check(false, "Missing admiral")
		return
	var home: String = session.ROUTES[session.route].port
	session.port = session.arrival_port(home)
	var story: Dictionary = session.story
	story.merge({"time": 35, "route_subblock": 2, "ship_collected": true, "ship_template": 10,
			"flagship": {"captain_id": 1, "type_id": 10, "name": "Rebellion"}, "navigators": [72],
			"crew": 60, "morale": 100, "food": 200, "water": 200, "ammo": 5, "materials": 0,
			"people": raised.people, "traffic": raised.traffic}, true)
	if not ocean.start(story, home):
		check(false, "Cannot start voyage")
		return
	story.voyage.weather_seed = 7
	state.merge({"x": 140, "y": 374, "leg": 0}, true)
	state.erase("port_wait")
	var formation := Battle.Deployment.prepare(ocean, story, "1")
	var battle := Battle.new()
	var catalog: Dictionary = Event.Language.read("res://assets/generated/combat/combat.json")
	if formation.is_empty() or not battle.begin(formation, ocean.world, story, catalog):
		check(false, "Replacement fleet failed to deploy")
		return
	var opponent: Dictionary = battle.plan.ships.filter(func(unit): return unit.fleet == "1").front()
	check(opponent.level == raised.people["6"].sailing_level and opponent.skill == raised.people["6"].seamanship,
			"Recalled commander used the opening admiral's abilities")
	check(battle.people["6"].name_pair == raised.people["6"].name_pair and not catalog.people["6"].has("name_pair"),
			"Battle retained a former officer or changed the shared catalog")
	var prize := Battle.Prize.new()
	prize.collect(battle.plan.ships, Rect2i(Vector2i.ZERO, Battle.Deployment.SIZE),
			ocean.world.fleets["1"], "1", battle.combat.random, state)
	if not prize.capture(story, opponent, 72, "Prize"):
		check(false, "Cannot take a replacement ship as a prize")
		return
	check(Battle.Prize.valid_escorts(ocean.world, story), "Captured replacement did not validate")
	Traffic.Encounter._damage(ocean.world.fleets["1"], state, 2)
	Traffic._repair(ocean.world.fleets["1"], state)
	check(state.ships["0"].has("stock"), "Repair removed a replacement design")
	story.erase("voyage")
	check(Battle.Management._move_flag(story, ocean.world, 1), "Cannot promote a rebuilt ship")
	var temporary := FileAccess.create_temp(FileAccess.READ_WRITE, "fleet-stock", "json")
	save_path = temporary.get_path_absolute()
	temporary.close()
	check(session.save_to(save_path) and session.load_from(save_path), "Replacement flagship failed to reload")
	var spec := Traffic.design(ocean.world, session.story.flagship)
	check(spec.type_id == opponent.type_id and spec.gun_type == opponent.gun_type and spec.max_hull == opponent.max_hull,
			"Captured hull reverted to its original slot template")
	check(session.story.people["6"].name_pair == raised.people["6"].name_pair, "Officer identity changed on reload")


func _run() -> void:
	session = root.get_node("GameSession")
	session.select_route("catalina")
	check(session.load_port_world(), "Missing world data")
	ocean = session.port_ocean
	check_month()
	if ocean.world.has("replacements"):
		check_schema()
		check_assignment()
		check_capture()
	print("Fleet replacements: ", failures, " failures")
	quit(int(failures > 0))
