extends RefCounted

const Event := preload("res://src/scenario_event.gd")
const Market := preload("res://src/port_market.gd")
const Fleets := preload("res://src/scenario_fleets.gd")
const RandomSource := preload("res://src/game_random.gd")
const Diplomacy := Event.Diplomacy
const Records := Event.Records
const Ships := Event.ScenarioShips
const Bank := Event.Bank

enum Service { AUDIENCE, OATH, FUNDS, SHIP }
enum Audience { REPORT, PRIVATEER, TAX }
# MAIN 0x2ED77 and 0x2EB31 express the two prices in different units.
const FUND_UNIT := 1000
const TAX_UNIT := 10000
const PRIVATEER_FAME := 1000
const FIRST_REGION := 465 # MESSAGE.DAT 465..472 in group 13 area order.

var world: Dictionary
var story: Dictionary
var captain: int
var port: int
var owner: int


func _init(visit: Dictionary, ocean: Dictionary) -> void:
	world = ocean
	story = visit.story
	captain = visit.protagonist_id
	port = visit.port
	owner = Market.flags(story, world.ports[port]) & 7


func home() -> int:
	return Diplomacy.player_nation(world, story, captain)


func _state() -> Dictionary:
	if not story.has("diplomacy"):
		story.diplomacy = Diplomacy.initial(world, story, captain)
	return story.diplomacy


# MAIN 0x2F0C8 checks even a rating of 80 before the rank check.
@warning_ignore("integer_division")
func interception() -> Array:
	if owner >= Diplomacy.STATELESS:
		return []
	var ratings: Array = story.get("diplomacy", {}).get("standing", world.initial_standings[captain])
	if ratings[owner] > 80:
		return []
	var rng := RandomSource.new(RandomSource.service_seed(story))
	var roll := rng.below(100)
	story.scenario_seed = rng.state
	if roll <= ratings[owner]:
		return []
	var strength := Event.captain_stat(story, captain, "strength")
	var skill := Event.captain_stat(story, captain, "sword_level")
	roll = rng.below(150)
	story.scenario_seed = rng.state
	if strength + strength * skill / 100 >= roll:
		return [443, 446, 448]
	# 0x2EFCD uses signed division on the wrapped fourfold cash value.
	var product := (int(story.gold) * 4) & 0xffffffff
	if product >= 0x80000000:
		product -= 0x100000000
	story.gold = (int(story.gold) - product / 5) & 0xffffffff
	var account := Bank.account(story)
	var net := int(account.balance) - int(account.debt)
	net -= net * 4 / 5
	Bank.store(story, maxi(net, 0), maxi(-net, 0))
	_state().standing[owner] = 100
	return [443, 445, 449, 450, 451, 452]


# MAIN 0x2F1A8. Common word 6 is the mission kind, not the block ID.
func allowed(service: int) -> bool:
	if service == Service.AUDIENCE:
		return true
	if owner >= Diplomacy.STATELESS:
		return false
	if service in [Service.FUNDS, Service.SHIP]:
		return owner == home()
	if service != Service.OATH or owner == home():
		return false
	var bank: Dictionary = story.get("common_bank", {})
	if bank.is_empty():
		return int(story.get("common_block", 0)) in [0, 255]
	if bank.flags[Event.SUMMONS_HEARD] or bank.flags[Event.ROYAL_MISSION]:
		return false
	var kind = bank.variables[6]
	return int(story.get("common_block", 0)) in [0, 255] or (Event._in_range(kind, 65536) and Records.signed_word(kind) < 6)


# MAIN 0x2EC92..0x2ED3E preserves rank, high person flags and the
# destination's ship count. It clears only group 0 bytes 5 through 7.
func pledge() -> bool:
	if not allowed(Service.OATH):
		return false
	var state := _state()
	var former := int(state.nation)
	var flags := Event.captain_stat(story, captain, "flags")
	Event.write_person(story, str(captain), "flags", (flags & 0xf0) | owner)
	state.nation = owner
	if state.standing[former] >= 30:
		state.standing[former] -= 30
	state.standing[owner] = clampi(int(state.standing[owner]) + 10, 100, Diplomacy.STANDING_CAP)
	var fleet := str(Event.captain_stat(story, captain, "fleet"))
	if story.has("flagship") and world.fleets.has(fleet):
		var orders := Fleets.new()
		orders.world = world
		orders.write(story, fleet, "home_port", port)
	if not story.has("record_overrides"):
		story.record_overrides = {}
	for field in [Records.AID_FUNDS, Records.AID_SUPPLIES, Records.AID_TYPE]:
		story.record_overrides[field % owner] = 0
	return true


func funds() -> Dictionary:
	var key := Records.AID_FUNDS % owner
	var amount := int(story.get("record_overrides", {}).get(key, 0))
	if not allowed(Service.FUNDS) or amount == 0:
		return {"message": 461}
	var total := (int(story.gold) + amount * FUND_UNIT) & 0xffffffff
	if total > Event.MAX_GOLD and total < 0x80000000:
		return {"message": 530}
	story.gold = total
	story.record_overrides[key] = 0
	return {"message": 462, "amount": amount}


# MAIN 0x2EDDD checks berth, potential captain and local orders in order.
func ship_offer() -> Dictionary:
	var records: Dictionary = story.get("record_overrides", {})
	var type_id := int(records.get(Records.AID_TYPE % owner, 0))
	if not allowed(Service.SHIP) or not records.get(Records.AID_SHIPS % owner, 0) or not Event._in_range(type_id, world.ship_types.size()):
		return {"message": 461}
	var active := story.has("flagship") and (int(story.get("flagship_status", 0x10)) & 0x30) != 0
	if Ships.next_design(story) >= Ships.DESIGN_SLOTS or ((active or story.get("prepared_ships", {}).has("0")) and Ships.free_escort_slot(story) < 0):
		return {"message": 531}
	if active and Ships.available_captains(story).is_empty():
		return {"message": 532}
	if Ships.yard_slot(story, port) >= 0:
		return {"message": 461}
	return {"message": 464, "type_id": type_id}


func accept_ship(ship_name: String) -> bool:
	var offer := ship_offer()
	if not offer.has("type_id") or ship_name.strip_edges().is_empty():
		return false
	if not Ships.prepare(story, offer.type_id, {"port": port, "name": ship_name.strip_edges(), "days": 0}):
		return false
	story.record_overrides[Records.AID_SHIPS % owner] -= 1
	return true


# MAIN 0x2E8D8 and 0x2E9E9 keep the last free inventory slot.
func permit(kind: int) -> Dictionary:
	var privateer := kind == Audience.PRIVATEER
	if owner >= Diplomacy.STATELESS or (privateer and owner != home()) or kind not in [Audience.PRIVATEER, Audience.TAX]:
		return {}
	var item := (Diplomacy.FIRST_PERMIT if privateer else Market.FIRST_TAX_PERMIT) + owner
	var slot := -1
	for i in Event.Equipment.PACK_SLOTS:
		var id := int(story.get("backpack_slot_%d" % i, -1))
		if id == item:
			return {"message": 864 if privateer else 872}
		if id in [-1, 255]:
			slot = i
	if slot < 0:
		return {"message": 865}
	var units := 0
	if privateer:
		var fame := int(story.get("battle_fame", 0))
		if fame < PRIVATEER_FAME:
			return {"message": 867}
		if fame < maxi(int(story.get("trade_fame", 0)), int(story.get("adventure_fame", 0))):
			return {"message": 868}
	else:
		var rank := int(story.get("rank", 0))
		if owner != home():
			units = maxi(0, 11 - rank)
		elif rank < 6:
			units = 7 - rank
	return {"item": item, "slot": slot, "units": units}


func issue(kind: int) -> int:
	var request := permit(kind)
	if not request.has("item"):
		return int(request.get("message", -1))
	var fee := int(request.units) * TAX_UNIT
	if fee > int(story.gold):
		return 878
	story.gold -= fee
	story["backpack_slot_%d" % request.slot] = request.item
	return 871


# MAIN 0x2E819 and 0x2E50B count all 100 street ports by their current
# owner. The area selector uses group 13 +28, not the commodity region.
func allies(area := -1) -> Array:
	var result := []
	for id in Records.STREET_PORT_COUNT:
		var city: Dictionary = world.ports[id]
		if (Market.flags(story, city) & 7) == owner and (area < 0 or Market.area_id(city) == area):
			result.append(city)
	return result


@warning_ignore("integer_division")
func report(area: int) -> Dictionary:
	var rows := []
	for city in allies(area):
		var shares: Array = story.get("investments", {}).get(city.street, {}).get("shares", city.shares)
		rows.append([Records.display_name([12, int(city.id), 4], story), int(shares[owner]),
				Market.industry(story, city), Market.commerce(story, city)])
	if rows.is_empty():
		return {"rows": rows, "message": 455}
	var totals := Market.regional_totals(world, story)
	var rules: Dictionary = world.national_rules
	if not Market.connected(totals.yards[owner], area, rules.regional_industry):
		return {"rows": rows, "message": 456}
	return {"rows": rows, "message": 457, "income": int(totals.trade[owner][area]) / int(rules.income_divisors[area])}
