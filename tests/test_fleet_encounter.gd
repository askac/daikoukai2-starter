extends "res://tests/test_voyage.gd"

const Traffic := Voyage.Traffic
var ocean: Voyage


func fleet_at(id: String, x: int, strength: int) -> Dictionary:
	var fleet: Dictionary = ocean.world.fleets[id]
	var state := Traffic.initial(fleet)
	state.merge({"x": x, "y": 374, "fleet_status": strength, "dispatch_seed": 42, "course": [[142, 374]],
			"destination_x": 142, "destination_y": 374}, true)
	return state


func pair(order := 7, actor := "35", other := "21") -> Dictionary:
	var a := fleet_at(actor, 138, 100)
	var b := fleet_at(other, 140, 60)
	a.order = order
	a.target = int(ocean.world.fleets[other].admiral)
	return {"time": 35, "flagship": {"captain_id": 1}, "traffic": {actor: a, other: b}}


func check_losses() -> void:
	var story := pair()
	var a: Dictionary = story.traffic["35"]
	var b: Dictionary = story.traffic["21"]
	a.merge({"cargo_quantity": 990, "gold_units": 59999})
	b.merge({"cargo_type": 18, "cargo_quantity": 90, "gold_units": 200, "ships": {}})
	for ship in ocean.world.fleets["21"].ships:
		b.ships[str(int(ship.slot))] = {"hull": 3 if ship.slot == 6 else (4 if ship.slot == 5 else 50),
				"max_hull": 50, "turning": ship.turning, "drive": ship.drive, "crew": ship.crew}
	check(Traffic.valid(ocean, story.traffic), "Invalid traffic fixture")
	Traffic.advance_distant(ocean, story, 35, Rect2i())
	check(a.x == 138 and a.order == 7, "Engaging fleets moved during contact")
	check(b.ships.size() == 5 and b.ships["4"].hull == 47 and b.fleet_status == 50,
			"Damage was not applied in descending ship order")
	check(a.get("ships", {}).get("6", {}).get("hull") == 74 and a.fleet_status == 81,
			"Return fire missed the initial defending strength")
	check(a.get("cargo_type") == 18 and a.cargo_quantity == 1000 and a.gold_units == 60000
			and b.cargo_quantity == 58 and b.gold_units == 128, "Wrong prize transfer or cap")
	check(story.has("diplomacy") and story.diplomacy.relations[2][3] == 52, "Wrong diplomatic effect")
	check(Traffic.valid(ocean, story.traffic), "Invalid traffic after exchange")


func check_commissioned_hull() -> void:
	# Two DATA1 fleets have an escort commissioned ten points over its limit.
	for id in ["2", "12"]:
		var fleet: Dictionary = ocean.world.fleets[id]
		var before: Dictionary = fleet.ships[5]
		var state := Traffic.initial(fleet)
		Traffic.Encounter._damage(fleet, state, int(fleet.ships.back().hull) + 1)
		var after: Dictionary = state.ships["5"]
		check(before.hull > before.max_hull and after.hull == before.hull - 1 and after.max_hull == before.max_hull,
				"Exchange capped a commissioned hull")
		check(Traffic.valid(ocean, JSON.parse_string(JSON.stringify({id: state}))), "Damaged commissioned hull did not load")
		after.hull = before.hull + 1
		check(not Traffic.valid(ocean, {id: state}), "Accepted a hull above its commissioned value")


func check_contact() -> void:
	# At sea the distant slot runs after the clock advances. In port
	# all slots in an elapsed block see the block's end instead.
	for period in [17, 18, 53, 54]:
		var story := pair()
		var a: Dictionary = story.traffic["35"]
		Traffic.advance_distant(ocean, story, 35, Rect2i(), "", period)
		check(a.x == 138 and a.has("ships") == (period in [18, 53]), "Wrong daylight boundary")
	var story := pair()
	var a: Dictionary = story.traffic["35"]
	var b: Dictionary = story.traffic["21"]
	Traffic.advance_distant(ocean, story, 35, Rect2i(140, 374, 1, 1))
	check(a.x == 138 and not b.has("ships"), "Distant attack crossed into the local window")
	a.x = 23
	a.y = 356
	b.x = 24
	b.y = 356
	check(not Traffic.Encounter.contact(ocean, story, 35, a, Rect2i(), 18, false), "Attack crossed a sector boundary")
	a.x = 138
	a.y = 374
	b.x = 140
	b.y = 374
	b.flags = Traffic.ACTIVE_FLAG | Traffic.SCENARIO_FLAG
	check(not Traffic.Encounter.contact(ocean, story, 35, a, Rect2i(), 18, false), "Attacked a scripted fleet")
	b.flags = Traffic.ACTIVE_FLAG
	check(not Traffic.Encounter.contact(ocean, story, 35, a, Rect2i(), 18, true), "Nearby attack missed the cell check")
	b.x = a.x
	b.leg = b.course.size()
	check(not Traffic.Encounter.contact(ocean, story, 35, a, Rect2i(), 18, true), "Attacked a moored fleet")
	b.leg = 0
	a.dispatch_seed = 1
	check(Traffic.Encounter.contact(ocean, story, 35, a, Rect2i(), 18, true) and b.has("ships"),
			"Nearby attack rolled for distant escape")

	# A patrol takes the first weaker fleet in slot order, even when
	# a lower-strength candidate was inserted in the dictionary first.
	story = pair(4)
	a = story.traffic["35"]
	a.target = 1
	story.traffic["19"] = fleet_at("19", 139, 80)
	story.traffic["17"] = fleet_at("17", 141, 100)
	Traffic.advance_distant(ocean, story, 35, Rect2i(), "", 54)
	check(a.order == 5 and a.target == 1 and a.x == 138, "Patrol changed the recorded target or kept moving")
	a.order = 4
	a.dispatch_seed = 42
	Traffic.advance_distant(ocean, story, 35, Rect2i())
	check(story.traffic["19"].has("ships") and not story.traffic["21"].has("ships")
			and a.order == 0, "Patrol chose the wrong fleet or failed to return")


func check_recall() -> void:
	# Only order 7 keeps up pursuit after the target escapes.
	for order in [5, 7]:
		var story := pair(order)
		var a: Dictionary = story.traffic["35"]
		a.dispatch_seed = 1
		Traffic.advance_distant(ocean, story, 35, Rect2i())
		check(a.order == (7 if order == 7 else 0) and a.x == 138 and not story.has("diplomacy"),
				"Escape moved a fleet or changed diplomatic relations")
	for flags in [Traffic.ACTIVE_FLAG, Traffic.ACTIVE_FLAG | Traffic.SCENARIO_FLAG]:
		var story := pair(5)
		var a: Dictionary = story.traffic["35"]
		a.flags = flags
		var b: Dictionary = story.traffic["21"]
		b.merge({"x": 352, "y": 344, "leg": b.course.size(), "port_wait": 3}, true)
		Traffic.advance_distant(ocean, story, 35, Rect2i())
		check(a.order == (0 if flags == Traffic.ACTIVE_FLAG else 5), "Wrong moored-target recall")
	var story := pair(6)
	var a: Dictionary = story.traffic["35"]
	a.dispatch_seed = 24
	Traffic.advance_distant(ocean, story, 35, Rect2i())
	check(a.order == 0 and not story.has("diplomacy"), "Recall draw came after a battle")


func check_guard() -> void:
	var story := pair(9)
	var a: Dictionary = story.traffic["35"]
	var b: Dictionary = story.traffic["21"]
	var capital: Array = ocean.world.ports[29].position
	a.merge({"x": capital[0], "y": capital[1], "target": 29, "leg": a.course.size(), "dispatch_seed": 1}, true)
	b.order = 5
	b.target = ocean.world.fleets["35"].admiral
	var guard := a.duplicate(true)
	story.traffic["36"] = guard
	Traffic.advance_distant(ocean, story, 35, Rect2i(), "", 35)
	check(a.order == 9 and a.dispatch_seed == 1, "Guard acted before its watch")
	Traffic.advance_distant(ocean, story, 35, Rect2i())
	check(a.order == 5 and a.target == ocean.world.fleets["21"].admiral and not a.has("port_wait"),
			"Guard missed a threat to a friendly ship")
	Traffic.advance_distant(ocean, story, 36, Rect2i(), "", 36)
	check(guard.order == 0 and guard.get("port_wait") == Traffic.RETRY_DAYS - 1, "Guard ignored departure quota")
	check(Traffic.valid(ocean, story.traffic), "Invalid guard assignment")


func check_release() -> void:
	var story := pair()
	for id in story.traffic:
		var ship: Dictionary = ocean.world.fleets[id].ships.front()
		story.traffic[id].ships = {"0": {"crew": ship.crew, "hull": 6, "max_hull": ship.max_hull,
				"turning": ship.turning, "drive": ship.drive}}
	Traffic.advance_distant(ocean, story, 35, Rect2i())
	for id in ["21", "35"]:
		var state: Dictionary = story.traffic[id]
		check(not Traffic.active(state) and state.ships.is_empty() and state.admiral == Traffic.NO_ADMIRAL,
				"Fleet survived losing its last hull")
	if not story.has("people"):
		check(false, "Officers were not released")
		return
	var officer: Dictionary = story.people["24"]
	check(officer.port == 255 and not int(officer.flags) & 0x20 and officer.fleet == 255 and officer.role == 0,
			"Officer in special service returned to a port")
	check(story.people["37"].port < 42 and story.people["37"].role == 0, "Missing reassignment after mutual loss")
	var player := Traffic.Diplomacy.initial(ocean.world, story)
	check(story.diplomacy.standing == player.standing and story.diplomacy.relations[1] == player.relations[1]
			and story.diplomacy.relations[2][3] < player.relations[2][3], "Fleet loss penalized another nation or player")
	check(Traffic.valid(ocean, story.traffic), "Invalid fleet losses")

	var pirate := pair(7, "61")
	Traffic.advance_distant(ocean, pirate, 61, Rect2i(), "", 18)
	check(pirate.diplomacy.relations[6] == player.relations[6] and pirate.diplomacy.relations[2][6] == 67,
			"Pirate battle changed both sides")
	session.port = session.arrival_port(session.ROUTES[session.route].port)
	session.story.merge({"route_subblock": 2, "ship_collected": true, "ship_template": 10,
			"flagship": {"captain_id": 1, "type_id": 10, "name": "Rebellion"}, "navigators": [72],
			"crew": 120, "morale": 100, "food": 1000, "water": 1000, "ammo": 50, "materials": 0,
			"people": story.people, "diplomacy": pirate.diplomacy, "traffic": story.traffic}, true)
	var temporary := FileAccess.create_temp(FileAccess.READ_WRITE, "fleet-contact", "json")
	save_path = temporary.get_path_absolute()
	temporary.close()
	check(session.save_to(save_path) and session.load_from(save_path), "Fleet losses failed a save round trip")
	check(session.story.people["24"].port == 255 and session.story.traffic["35"].ships.is_empty()
			and session.story.diplomacy.relations[2][6] == 67, "Reload lost fleet contact results")
	var corrupt: Dictionary = session.story.diplomacy.duplicate(true)
	corrupt.relations[2][3] -= 1
	check(not Traffic.Diplomacy.valid(corrupt, ocean.world.nations.size()), "Accepted asymmetric national relations")


func _run() -> void:
	session = root.get_node("GameSession")
	session.select_route("catalina")
	check(session.load_port_world(), "Missing world data")
	ocean = session.port_ocean
	check_losses()
	check_commissioned_hull()
	check_contact()
	check_recall()
	check_guard()
	check_release()
	print("Fleet contact: ", failures, " failures")
	quit(int(failures > 0))
