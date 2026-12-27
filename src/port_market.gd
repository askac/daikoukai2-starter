extends RefCounted

const Diplomacy := preload("res://src/naval_diplomacy.gd")
const Equipment := preload("res://src/equipment.gd")
const RandomSource := preload("res://src/game_random.gd")
const Records := preload("res://src/scenario_records.gd")
const Traffic := preload("res://src/fleet_traffic.gd")
const Bank := preload("res://src/bank_account.gd")
const Contracts := preload("res://src/navigator_contract.gd")
const FIRST_TAX_PERMIT := 35 # MAIN 0x28A51 checks this item ID plus the port's nation.
const ALLIED_SHARE := 75 # MAIN 0x30D83 selects an owner at this share.
# MAIN 0x1D951..0x1D9AB marks new overseas alliances until commerce reaches 150.
const OVERSEAS_BONUS := 8
const OVERSEAS_COMMERCE := 150
# MAIN 0x296D8 and 0x1BD62.
const INVESTMENT_CAP := 50000
const GOLD_PER_POINT := 300
const DEVELOPMENT_CAP := 1000
const FLAGS_RECORD := "12/%d/21/8"


static func valid_rules(world: Dictionary) -> bool:
	var rules = world.get("national_rules")
	var count := Diplomacy.STATELESS + 1
	if (not rules is Dictionary or not world.get("nations") is Array or world.nations.size() != count
			or rules.get("port_count") != Records.STREET_PORT_COUNT
			or not world.get("ports") is Array or world.ports.size() < Records.STREET_PORT_COUNT
			or not rules.get("selectors") is Array or rules.selectors.size() != count
			or not rules.get("dispatch_orders") is Array or rules.dispatch_orders.size() != count + 2
			or not rules.get("income_divisors") is Array or rules.income_divisors.size() != 8
			or not rules.get("port_range") is Array or rules.port_range.size() != 2):
		return false
	for key in ["regional_industry", "weaker_roll", "other_roll", "port_roll", "passive_count"]:
		if not Traffic._within(rules.get(key), 65536) or rules[key] == 0:
			return false
	for order in rules.dispatch_orders:
		if not Traffic._within(order, 65536):
			return false
	for divisor in rules.income_divisors:
		if not Traffic._within(divisor, 256) or divisor == 0:
			return false
	for port in rules.port_range:
		if not Traffic._within(port, Records.STREET_PORT_COUNT):
			return false
	if rules.passive_count != 3 or rules.port_range[0] > rules.port_range[1]:
		return false
	# A fallback chain must end at the unconditional range, even if the
	# player has changed every port's owner since the last settlement.
	for start in count:
		var index: int = start
		for step in count:
			var row = rules.selectors[index]
			if not row is Dictionary:
				return false
			if row.get("filter") == "range":
				if row.get("fallback") != -1:
					return false
				break
			if (row.get("filter") not in ["neutral", "home", "player", "target"]
					or not Traffic._within(row.get("fallback"), count) or step == count - 1):
				return false
			index = int(row.fallback)
	return Traffic.Replacements.valid(world)


static func commerce(story: Dictionary, city: Dictionary) -> int:
	return int(story.get("investments", {}).get(city.street, {}).get("commerce", city.commercial_value))


static func industry(story: Dictionary, city: Dictionary) -> int:
	return int(story.get("investments", {}).get(city.street, {}).get("industry", city.industry))


# MAIN 0x1F79C averages the ten category bytes before adding the 50% base
# at 0xCB95. The shipyard at 0x2FE21 uses the same whole percentage.
@warning_ignore("integer_division")
static func average_price(story: Dictionary, city: Dictionary) -> int:
	var indices: Array = story.get("market_indices", {}).get(city.street, city.market_indices)
	var total := 0
	for value in indices:
		total += int(value)
	return 50 + total / indices.size()


static func industrial_limit(story: Dictionary, city: Dictionary) -> int:
	if not city.has("industry") or industry(story, city) >= DEVELOPMENT_CAP:
		return 0
	var pending := int(story.get("investments", {}).get(city.street, {}).get("industrial_pending", 0))
	var room := (DEVELOPMENT_CAP - industry(story, city)) * GOLD_PER_POINT
	return mini(int(story.gold), maxi(0, mini(INVESTMENT_CAP, room) - pending))


static func invest_in_industry(world: Dictionary, story: Dictionary, city: Dictionary, captain: int, amount: int) -> bool:
	if not eligible(world, city, captain) or amount <= 0 or amount > industrial_limit(story, city):
		return false
	var market := _investment(story, city)
	market.industry = industry(story, city)
	market.industrial_pending = int(market.get("industrial_pending", 0)) + amount
	story.gold -= amount
	return true


static func flags(story: Dictionary, city: Dictionary) -> int:
	if city.get("street") == "seville" and int(story.get("seville_flags", -1)) >= 0:
		return int(story.seville_flags)
	return int(story.get("record_overrides", {}).get(FLAGS_RECORD % int(city.id), city.flags))


static func set_flags(story: Dictionary, city: Dictionary, value: int) -> void:
	var record := FLAGS_RECORD % int(city.id)
	if city.get("street") == "seville" and int(story.get("seville_flags", -1)) >= 0:
		story.seville_flags = value
		if not story.get("record_overrides", {}).has(record):
			return
	if not story.has("record_overrides"):
		story.record_overrides = {}
	story.record_overrides[record] = value


static func store_indices(story: Dictionary, city: Dictionary, indices: Array) -> void:
	if not story.has("market_indices"):
		story.market_indices = {}
	story.market_indices[city.street] = indices


# MAIN 0x1D9B0 scans all street ports, including those the player has
# never visited. Unlike a personal investment, this awards no fame.
static func settle_day(world: Dictionary, story: Dictionary) -> void:
	var random := RandomSource.new(int(story.get("market_seed", story.time)))
	for city in world.ports:
		if not city.has("shares"):
			continue
		var current := flags(story, city)
		var updated := current
		var shares: Array = story.get("investments", {}).get(city.street, {}).get("shares", city.shares)
		for nation in shares.size():
			if shares[nation] >= ALLIED_SHARE:
				if (updated & 7) != nation:
					updated = (updated & ~7) | nation
					if city.id >= Contracts.FIRST_DISTANT_PORT and commerce(story, city) < OVERSEAS_COMMERCE:
						updated |= OVERSEAS_BONUS
			elif (updated & 7) == nation:
				updated = (updated & ~(7 | OVERSEAS_BONUS)) | Diplomacy.STATELESS
		if updated & OVERSEAS_BONUS and commerce(story, city) >= OVERSEAS_COMMERCE:
			updated &= ~OVERSEAS_BONUS
			var indices: Array = story.get("market_indices", {}).get(city.street, city.market_indices).duplicate()
			for i in indices.size():
				indices[i] = mini(100, int(indices[i]) + 10 + random.below(5))
			store_indices(story, city, indices)
			story.market_seed = random.state
		if current != updated:
			set_flags(story, city, updated)


static func limit(story: Dictionary, city: Dictionary) -> int:
	var pending := int(story.get("investments", {}).get(city.street, {}).get("pending", 0))
	return mini(int(story.gold), INVESTMENT_CAP - pending)


# MAIN 0x2959C distributes losses across other nonzero national shares.
@warning_ignore("integer_division")
static func _change_shares(shares: Array, nation: int, gain: int) -> void:
	if nation != Diplomacy.STATELESS:
		gain = mini(gain, 100 - int(shares[nation]))
		shares[nation] += gain
	else:
		gain = mini(100, gain)
	var rivals := []
	for i in shares.size():
		if i != nation and shares[i] > 0:
			rivals.append(i)
	if rivals.is_empty():
		return
	var each := gain / rivals.size()
	for i in rivals:
		var loss := mini(each, int(shares[i]))
		shares[i] -= loss
		gain -= loss
	while gain > 0:
		var before := gain
		for i in rivals:
			if gain > 0 and shares[i] > 0:
				shares[i] -= 1
				gain -= 1
		if gain == before:
			break


static func is_capital(world: Dictionary, city: Dictionary) -> bool:
	return not city.is_empty() and world.get("nations", []).slice(0, Diplomacy.STATELESS).any(
			func(n): return n.capital == city.id)


static func eligible(world: Dictionary, city: Dictionary, captain: int) -> bool:
	return captain >= 0 and city.has("shares") and not is_capital(world, city)


@warning_ignore("integer_division")
static func _investment(story: Dictionary, city: Dictionary) -> Dictionary:
	if not story.has("investments"):
		story.investments = {}
	if not story.investments.has(city.street):
		story.investments[city.street] = {"commerce": int(city.commercial_value), "pending": 0, "shares": city.shares.map(func(v): return int(v))}
	return story.investments[city.street]


@warning_ignore("integer_division")
static func invest(world: Dictionary, story: Dictionary, city: Dictionary, captain: int, amount: int) -> bool:
	if not eligible(world, city, captain) or amount <= 0 or amount > limit(story, city):
		return false
	var market := _investment(story, city)
	var nation := Diplomacy.player_nation(world, story, captain)
	story.gold -= amount
	market.pending += amount
	_change_shares(market.shares, nation, amount / int(market.commerce))
	# MAIN 0x30D83 preserves the other city flags and selects the last share >= 75.
	var previous := flags(story, city)
	var owner := Diplomacy.STATELESS
	for i in market.shares.size():
		if market.shares[i] >= ALLIED_SHARE:
			owner = i
	var former := previous & 7
	if former == owner:
		return true
	set_flags(story, city, (previous & ~7) | owner)
	if not story.has("diplomacy"):
		story.diplomacy = Diplomacy.initial(world, story, captain)
	var standing: Array = story.diplomacy.standing
	if former != Diplomacy.STATELESS and former != nation:
		standing[former] = maxi(0, int(standing[former]) - 5)
	if owner == nation:
		var fame := int(story.get("trade_fame", 0))
		story.trade_fame = fame + mini((Diplomacy.FAME_CAP - fame) & 0xffff, int(market.commerce) + industry(story, city))
		story.trade_fame &= 0xffff
		standing[nation] = mini(Diplomacy.STANDING_CAP, int(standing[nation]) + 5)
	return true


static func area_id(city: Dictionary) -> int:
	return int(Records.initial([13, int(city.id), 28], 8, -1))


static func regional_totals(world: Dictionary, story: Dictionary) -> Dictionary:
	# MAIN 0x1BDE4 indexes DS:A552 by market byte +28, independently
	# of the commodity price region at +33.
	var divisors: Array = world.national_rules.income_divisors
	var trade := []
	var yards := []
	for country in Diplomacy.STATELESS:
		var regions := []
		regions.resize(divisors.size())
		regions.fill(0)
		trade.append(regions)
		yards.append(regions.duplicate())
	for city in world.ports:
		if not city.has("street"):
			continue
		var status := flags(story, city)
		var owner := status & 7
		if owner >= Diplomacy.STATELESS:
			continue
		var area := area_id(city)
		var value := commerce(story, city) * (2 if status & OVERSEAS_BONUS else 1)
		trade[owner][area] = (trade[owner][area] + value) & 0xffff
		yards[owner][area] = (yards[owner][area] + industry(story, city)) & 0xffff
	return {"trade": trade, "yards": yards}


# MAIN 0x1BEAA and 0x2E6D3 share the same route requirements.
# Only the monthly calculation counts Europe unconditionally.
static func connected(yards: Array, area: int, minimum: int) -> bool:
	if yards[area] < minimum:
		return false
	if area == 3:
		return maxi(yards[2], yards[4]) >= minimum
	for link in range(4, area):
		if yards[link] < minimum:
			return false
	return true


@warning_ignore("integer_division")
static func _national_income(world: Dictionary, story: Dictionary) -> Array:
	var totals := regional_totals(world, story)
	var trade: Array = totals.trade
	var divisors: Array = world.national_rules.income_divisors
	var minimum := int(world.national_rules.regional_industry)
	var income := []
	var total := 0
	for country in trade.size():
		var sum := int(trade[country][0]) / int(divisors[0])
		for area in range(1, divisors.size()):
			if connected(totals.yards[country], area, minimum):
				sum += int(trade[country][area]) / int(divisors[area])
		income.append(sum & 0xffff)
		total += Records.signed_word(sum & 0xffff)
	income.append((total / Diplomacy.STATELESS) & 0xffff)
	return income


# MAIN 0x1C16A..0x1C23E filters ordinary ports in record order. Only the
# neutral and fixed-region searches include capitals.
static func _select_port(world: Dictionary, owners: Array, home: int, target: int, player: int,
		policy: int, random: RandomSource) -> int:
	var rules: Dictionary = world.national_rules
	var candidates := []
	while candidates.is_empty():
		var selector: Dictionary = rules.selectors[policy]
		var country := home
		if selector.filter == "target":
			country = target
		elif selector.filter == "player":
			country = player
		for city in owners.size():
			match selector.filter:
				"neutral":
					if owners[city] == Diplomacy.STATELESS:
						candidates.append(city)
				"range":
					if city >= rules.port_range[0] and city <= rules.port_range[1]:
						candidates.append(city)
				"home", "target", "player":
					if owners[city] == country and city != world.nations[country].capital:
						candidates.append(city)
		# 0x1C2D6 changes the local selector only when no port qualifies.
		policy = int(selector.fallback)
	# An unlucky pass repeats from the first eligible port.
	var index := 0
	while random.below(int(rules.port_roll)) != 0:
		index = (index + 1) % candidates.size()
	return candidates[index]


static func _update_ports(world: Dictionary, story: Dictionary, captain: int, random: RandomSource) -> void:
	var owners := []
	for id in int(world.national_rules.port_count):
		owners.append(flags(story, world.ports[id]) & 7)
	var player := Diplomacy.player_nation(world, story, captain)
	for home in Diplomacy.STATELESS:
		var target := Diplomacy.target_nation(world, story, home, captain)
		var policy := int(story.record_overrides[Records.COUNTRY_POLICY % home])
		story.record_overrides[Records.COUNTRY_PORT % home] = _select_port(world, owners, home, target, player, policy, random)


# MAIN 0x1D370..0x1D374 settles investments before updating national targets.
@warning_ignore("integer_division")
static func settle_month(world: Dictionary, story: Dictionary, new_month: int, captain := -1) -> int:
	Bank.settle_month(story)
	# MAIN 0x1BC14..0x1BC85 clears national tax permits at the end of March and September.
	if new_month in [4, 10]:
		for slot in Equipment.PACK_SLOTS:
			var key := "backpack_slot_%d" % slot
			var id := int(story.get(key, -1))
			if id >= FIRST_TAX_PERMIT and id < FIRST_TAX_PERMIT + Diplomacy.STATELESS:
				story[key] = 0xff
	for market in story.get("investments", {}).values():
		market.commerce = mini(DEVELOPMENT_CAP, int(market.commerce) + int(market.pending) / GOLD_PER_POINT)
		market.pending = 0
		if market.has("industry"):
			market.industry = mini(DEVELOPMENT_CAP, int(market.industry) + int(market.industrial_pending) / GOLD_PER_POINT)
			market.industrial_pending = 0 if int(market.industry) == DEVELOPMENT_CAP else int(market.industrial_pending) % GOLD_PER_POINT
	var random := RandomSource.new(int(story.get("market_seed", story.time)))
	if not story.has("market_indices"):
		story.market_indices = {}
	for city in world.ports:
		if not city.has("market_indices"):
			continue
		var indices: Array = story.market_indices.get(city.street, city.market_indices).duplicate()
		for i in indices.size():
			var delta := 1 + random.below(5)
			indices[i] = int(indices[i]) + (-delta if indices[i] > 50 else delta)
		story.market_indices[city.street] = indices
	if captain < 0:
		captain = int(story.flagship.captain_id)
	Diplomacy.update_targets(world, story, captain, _national_income(world, story), random)
	_update_ports(world, story, captain, random)
	Traffic.Replacements.settle(world, story, random)
	Diplomacy.accrue_aid(world, story, captain)
	story.market_seed = random.state
	return Contracts.settle_month(story, captain)
