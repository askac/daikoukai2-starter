extends RefCounted

const Market := preload("res://src/port_market.gd")
const Records := preload("res://src/scenario_records.gd")
const RandomSource := preload("res://src/game_random.gd")
# Group 8 +29..+32 are four item slots, +33 the cargo and +36 funds in hundreds.
# MAIN 0x380F6..0x38125, 0x38332..0x3833D and 0x14665..0x1466C.
const ITEM_OFFSET := 29
const ITEM_SLOTS := 4
const FIRST_ITEM := 50
const ITEM_COUNT := 20
const FUNDS_OFFSET := 36
const COINS := 100
const FIRST_GOOD := 10
const GOOD_COUNT := 16
const MAX_CARGO := 1000

@warning_ignore_start("integer_division")
# MAIN 0x3817C. Half of the funds goes to the less developed branch,
# preferring industry on a tie. The other half buys national support.
static func _invest(story: Dictionary, state: Dictionary, city: Dictionary, nation: int) -> void:
	var funds := int(state.gold_units)
	if funds < 2 or nation >= Market.Diplomacy.STATELESS:
		return
	var market := Market._investment(story, city)
	var trade: bool = Market.industry(story, city) > market.commerce
	if (market.pending if trade else market.get("industrial_pending", 0)) == Market.INVESTMENT_CAP:
		trade = not trade
	var paid := (funds / 2) * COINS
	if trade:
		market.pending = mini(Market.INVESTMENT_CAP, int(market.pending) + paid)
	else:
		market.industry = Market.industry(story, city)
		market.industrial_pending = mini(Market.INVESTMENT_CAP, int(market.get("industrial_pending", 0)) + paid)
	state.gold_units = funds - funds / 2
	var shares: Array = market.shares
	var gain := mini(100 - int(shares[nation]), ((6 * int(state.gold_units)) & 0xffff) / 10)
	shares[nation] += gain
	# 0x382BD removes one point from each rival in turn. The player's
	# 0x2959C distribution can differ when one rival has a small share.
	while gain > 0:
		var before := gain
		for i in shares.size():
			if i != nation and shares[i] > 0:
				shares[i] -= 1
				gain -= 1
				if gain == 0:
					break
		if before == gain:
			break


# MAIN 0x382F8. NPC purchases use a regional resale price, even for
# commodities that the local exchange does not offer to the player.
static func _buy(world: Dictionary, story: Dictionary, state: Dictionary, city: Dictionary, random: RandomSource) -> void:
	var good := FIRST_GOOD + random.below(GOOD_COUNT)
	var category := int(world.goods[good].category)
	var base := int(world.trade_regions[city.trade_region].sell_prices[good])
	var indices: Array = story.get("market_indices", {}).get(city.street, city.market_indices).duplicate()
	var price := base * (int(indices[category]) + 50) / 100
	var money := int(state.gold_units) * COINS
	if price <= 0 or price > money:
		return
	var quantity := mini(MAX_CARGO, (money / price) & 0xffff) # MAIN 0x383AC keeps AX.
	indices[category] = mini(100, int(indices[category]) + 3 + random.below(3))
	Market.store_indices(story, city, indices)
	state.gold_units -= price * quantity / COINS
	state.cargo_type = good
	state.cargo_quantity = quantity


# MAIN 0x38071. Unload before replenishing items and taking a new
# allocation.
static func _resupply(world: Dictionary, story: Dictionary, slot: int, state: Dictionary, city: Dictionary,
		nation: int, random: RandomSource) -> void:
	var fleet: Dictionary = world.fleets[str(slot)]
	var good := int(state.get("cargo_type", fleet.cargo_type))
	if good != 255 and city.has("market_indices"):
		var category := int(world.goods[good].category) if good < world.goods.size() else 0
		var indices: Array = story.get("market_indices", {}).get(city.street, city.market_indices).duplicate()
		for i in indices.size():
			indices[i] = maxi(0, int(indices[i]) - random.below(3) - (2 if i == category else 0))
		Market.store_indices(story, city, indices)
	state.cargo_type = 255
	state.cargo_quantity = 0
	for index in ITEM_SLOTS:
		if random.below(2 * (index + 1)) != 0:
			break
		if not state.has("prize_items"):
			state.prize_items = []
			for i in ITEM_SLOTS:
				state.prize_items.append(int(Records.initial([8, slot, ITEM_OFFSET + i], 8, -1)))
		if state.prize_items[index] == 255:
			state.prize_items[index] = FIRST_ITEM + random.below(ITEM_COUNT)
	var income := int(story.get("record_overrides", {}).get(Records.COUNTRY_INCOME % nation, Records.initial([0, nation, 0], 16, -1)))
	state.gold_units = (1 + random.below(3) + Records.signed_word(income) / 10) & 0xffff


# MAIN 0x3842C dispatches only after 0x3805A decrements the wait to zero.
static func settle(world: Dictionary, story: Dictionary, slot: int, state: Dictionary, random: RandomSource) -> void:
	var fleet: Dictionary = world.fleets[str(slot)]
	var nation := int(fleet.nation)
	var port := int(state.get("target", fleet.return_port))
	var city: Dictionary = world.ports[port]
	var order := int(state.get("order", fleet.order))
	if order == 0:
		_resupply(world, story, slot, state, city, nation, random)
	elif order in [1, 2] and city.has("shares") and port != world.nations[nation].capital:
		if not state.has("gold_units"):
			state.gold_units = int(Records.initial([8, slot, FUNDS_OFFSET], 16, -1))
		if order == 1:
			_invest(story, state, city, nation)
		else:
			_buy(world, story, state, city, random)
@warning_ignore_restore("integer_division")
