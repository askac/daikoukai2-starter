extends RefCounted

# Keys follow the imported SNR1..SNR6 block and subblock dispatch.
# These read-only notes never run a script, reveal a random roll or change a flag.
const Records := preload("res://src/scenario_records.gd")
const Market := preload("res://src/port_market.gd")
const Event := preload("res://src/scenario_event.gd")
const FAME := {
	"joao_1_0": 2000, "joao_2_0": 8000, "joao_3_0": 16000, "joao_3_1": 16000,
	"joao_4_0": 30000, "joao_5_0": 40000,
	"catalina_1_0": 1, "catalina_2_0": 1500, "catalina_2_1": 2000, "catalina_3_0": 2000,
	"catalina_4_1": 8000, "catalina_6_0": 15000,
	"otto_2_0": 5000, "otto_3_0": 20000, "otto_4_0": 30000, "otto_5_0": 30000,
	"ernst_1_0": 1000, "ernst_2_0": 5000, "ernst_3_0": 20000, "ernst_4_0": 40000,
	"pietro_2_0": 10000, "pietro_3_0": 40000, "ali_5_0": 40000
}
# A0 dispatch uses the exact day since departure, after any prerequisite visits.
const DAYS := {
	"joao_0_0": 1, "joao_0_1": 3, "joao_1_2": 1, "joao_2_1": 1, "joao_2_2": 1, "joao_3_0": 5,
	"catalina_0_2": 1, "catalina_3_1": 1, "catalina_3_2": 1, "catalina_4_0": 3, "catalina_7_0": 5,
	"otto_0_1": 1, "otto_0_3": 1, "otto_4_8": 5, "ali_0_2": 1, "ali_1_0_depart": 1,
	"ali_2_0_next": 1, "ali_2_3": 5
}
# SNR5 and SNR6 compare the number of entire gold ingots, before payment.
const GOLD_PER_INGOT := 10000
const INGOTS := {
	"pietro_1_0": 1, "ali_1_0_tavern": 1, "ali_1_0_dock": 2, "ali_1_0_bank": 2,
	"ali_1_0_yard": 1, "ali_2_0": 100, "ali_3_3_bank": 40
}


static func next_step(route: String, info: Dictionary, story: Dictionary, world: Dictionary) -> Dictionary:
	if story.get("completed_route", -1) == info.protagonist_id:
		return {"id": "complete"}
	var block := int(story.get("route_block", 0))
	var stage := "%s_%d_%d" % [route, block, story.get("route_subblock", 0)]
	var bank: Dictionary = story.get("route_bank", Event.new_bank())
	var flags: Array = bank.flags.duplicate()
	if block == 0:
		for i in info.flag_fields:
			flags[i] = story.get(info.flag_fields[i], false)
	var hint := {"id": stage + _phase(stage, flags)}
	if FAME.has(stage):
		var kind := "adventure_fame"
		if route in ["catalina", "otto"]:
			kind = "battle_fame"
		elif route == "ali":
			kind = "trade_fame"
		hint.fame = kind
		hint.target = FAME[stage]
	if DAYS.has(hint.id):
		hint.day = DAYS[hint.id]
	if INGOTS.has(hint.id):
		hint.cost = INGOTS[hint.id] * GOLD_PER_INGOT
	# The tavern and fortune teller write destinations into the route bank.
	var word := -1
	match stage:
		"catalina_4_3", "catalina_4_4", "catalina_4_5", "catalina_4_6", "catalina_4_7", "catalina_4_8":
			word = 16
		"pietro_2_1":
			if flags[0]:
				word = 18 if flags[1] else 16
		"ali_3_0", "ali_4_0":
			if not world.is_empty():
				var count := 0
				for i in Records.STREET_PORT_COUNT:
					if (Market.flags(story, world.ports[i]) & 7) == 2:
						count += 1
				hint.allies = count
				hint.target = 30 if stage == "ali_3_0" else 50
		"ali_5_2":
			if flags[1] and Event._in_range(bank.variables[21], 10001):
				hint.cost = int(bank.variables[21]) * GOLD_PER_INGOT
	if word >= 0:
		if Event._in_range(bank.variables[word], Records.STREET_PORT_COUNT):
			hint.port = int(bank.variables[word])
		else:
			return {"id": "unknown"}
	return hint


# Only distinguish states that change the next action. In particular,
# scripted choices depend on flags, not the language of the answer.
static func _phase(stage: String, flags: Array) -> String:
	match stage:
		"joao_0_0":
			if not flags[0]: return "_home"
			if not flags[5]: return "_funds"
			if not flags[3]: return "_ship"
			if not flags[2]: return "_church"
			if not flags[1]: return "_gift"
			if not flags[10]: return "_dock"
		"joao_1_1":
			if not flags[1]: return "_yard" if flags[0] else "_rumor"
		"joao_1_2":
			if flags[3]: return "" if flags[4] else "_dock"
			if not flags[5]: return "_home"
			if not flags[2]: return "_palace"
			return "_return"
		"joao_2_1", "joao_2_2":
			if flags[2]: return ""
			return "_dock" if flags[1] else "_rumor"
		"joao_5_3":
			if flags[0]: return "_tavern"
		"catalina_0_0":
			if not flags[0]: return "_home"
			if not flags[4]: return "_tavern"
		"catalina_0_1":
			if not flags[5]: return "_tavern"
		"catalina_3_1", "catalina_3_2":
			if not flags[0]: return "_land"
		"catalina_3_4":
			if flags[0]: return "_dock"
		"catalina_6_2":
			if flags[0]: return "_dock"
			if flags[3]: return "_tavern"
		"otto_0_0":
			if not flags[0]: return "_palace"
			if not flags[1]: return "_yard"
			if not flags[2]: return "_dock"
		"otto_0_2":
			if flags[2] or flags[10]: return "_dock"
		"otto_2_1":
			if not flags[0]: return "_market"
		"otto_4_1":
			if not flags[0]: return "_palace"
		"otto_5_3":
			if flags[5]: return "_battle"
		"ernst_4_0", "ernst_4_2":
			if flags[0]: return "_again"
		"pietro_0_0", "pietro_0_1", "pietro_2_0":
			if not flags[0]: return "_start"
		"pietro_2_1":
			if flags[0]: return "_map" if flags[1] else "_fortune"
		"pietro_3_1":
			if flags[0]: return "_nagasaki"
			if flags[1]: return "_sakai"
		"ali_0_1", "ali_1_0":
			var facilities := ["_tavern", "_dock", "_bank", "_yard"]
			for i in (3 if stage == "ali_0_1" else facilities.size()):
				if not flags[i]: return facilities[i]
			if stage == "ali_1_0" and flags[4]: return "_depart"
		"ali_0_2":
			if not flags[3]: return "_yard"
		"ali_2_0", "ali_2_1", "ali_3_0", "ali_3_2", "ali_4_0", "ali_5_0":
			if flags[0]: return "_next"
		"ali_2_3", "ali_2_4", "ali_3_1":
			if flags[0]: return "_return"
		"ali_3_3":
			if flags[1]: return "_bank"
			if flags[0]: return "_sakai"
		"ali_5_2":
			if flags[1]: return "_pay"
			if flags[0]: return "_bank"
	return ""
