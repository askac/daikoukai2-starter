extends RefCounted

const Event := preload("res://src/scenario_event.gd")
const Voyage := preload("res://src/voyage.gd")
const BEFORE := 0xa1
const AFTER := 0xa2

# MAIN 0x14E36 runs common A2 then protagonist A2, even when the common
# event returns a nonzero value. The caller owns the pending voyage until both finish.
static func begin(story: Dictionary, world: Dictionary, common_text: Dictionary, route_text: Dictionary,
		records: Dictionary, flag_fields: Dictionary, periods_per_day: int, trigger := AFTER, opponent := -1) -> Dictionary:
	var protagonist := int(story.flagship.captain_id)
	var admiral := int(story.last_battle.admiral) if trigger == AFTER else opponent
	var date := Voyage.date_at(story.time, periods_per_day)
	var event := {"protagonist_id": protagonist, "port": 255, "year_index": int(date.year) - 1501,
			"month_index": int(date.month) - 1, "day_index": int(date.day) - 1,
			"time_period": int(story.time) % periods_per_day, "story": story, "messages": [], "layouts": [],
			"route_event": false, "banks": []}
	# 0x13E39 consults the protagonist first for A1. A2 reverses the order.
	for common in ([false, true] if trigger == BEFORE else [true, false]):
		var prefix := "common" if common else "route"
		var field := prefix + "_bank"
		var block := int(story.get(prefix + "_block", 0))
		var subblock := int(story.get(prefix + "_subblock", 0))
		var name := Event.COMMON_BANK if common else "SNR%d.MES" % (protagonist + 1)
		var program := Event.load_entry(name, block, subblock, [trigger, admiral],
				not common and story.get("completed_route", -1) == protagonist)
		if program.is_empty():
			return {}
		if not story.has(field):
			story[field] = Event.new_bank()
		var bank: Dictionary = story[field]
		bank.variables[Event.BATTLE_OPPONENT] = admiral
		bank.variables[Event.EVENT_VARIABLE] = 0
		if program.start >= 0:
			var interpreter := Event.new(program, flag_fields if not common and block == 0 else {},
					common_text if common else route_text, bank if common else {}, records)
			interpreter.bank = bank
			interpreter.fleet_orders.world = world
			event.banks.append(interpreter)
	return event
