extends RefCounted

enum Work { DEPOSIT, WITHDRAW, BORROW, REPAY }

const WALLET_LIMIT := 0xffffffff # Also accept legacy unsigned balances in saves.
const MAX_GOLD := 600000000 # MAIN 0x2D619 and 0x3668A.
const DEPOSIT_THRESHOLD := 1000 # MAIN 0x2D443 requires strictly more cash.
# MAIN 0x1BC8D and 0x2D425 store the signed account in hundreds and a remainder byte.
const COINS_PER_WORD := 100
const ACCOUNT_LIMIT := 1000000
const DEPOSIT_RATE := 3
const DEBT_RATE := 10
# MAIN 0x2D71D uses rank squared and deducts outstanding debt from the credit limit.
const BASE_CREDIT := 1000
const RANK_CREDIT_FACTOR := 10000


static func valid(ledger: Variant) -> bool:
	if not ledger is Dictionary or ledger.size() != 2:
		return false
	for field in ["balance", "debt"]:
		var value = ledger.get(field)
		if typeof(value) not in [TYPE_INT, TYPE_FLOAT] or value != floor(value) or value < 0 or value > WALLET_LIMIT:
			return false
	return true


static func account(story: Dictionary) -> Dictionary:
	if story.has("bank_account"):
		return story.bank_account
	var total := _signed_word(int(story.get("account_word", 0))) * COINS_PER_WORD
	return {"balance": maxi(total, 0), "debt": maxi(-total, 0)}


static func _signed_word(word: int) -> int:
	return word if word < 0x8000 else word - 0x10000


@warning_ignore("integer_division")
static func store(story: Dictionary, balance: int, debt: int, at_counter := false) -> void:
	story.bank_account = {"balance": balance, "debt": debt}
	var net := clampi(balance - debt, -0x8000 * COINS_PER_WORD, 0x8000 * COINS_PER_WORD - 1)
	var word := net / COINS_PER_WORD if net >= 0 else (net - (COINS_PER_WORD - 1)) / COINS_PER_WORD
	# MAIN 0x2D7CB and 0x2D8D6 subtract one even on exact hundreds.
	# In that case the counter stores a remainder of 100. Midnight uses 0x1BD24 instead.
	if at_counter and net < 0 and net % COINS_PER_WORD == 0:
		word -= 1
	story.account_word = word & 0xffff


static func restore(story: Dictionary, ledger: Dictionary) -> void:
	var net := int(ledger.balance) - int(ledger.debt)
	var word := _signed_word(int(story.get("account_word", 0)))
	store(story, int(ledger.balance), int(ledger.debt), net < 0 and net == (word + 1) * COINS_PER_WORD)


static func write_word(story: Dictionary, word: int) -> void:
	var old := account(story)
	var net := int(old.balance) - int(old.debt)
	var remainder := net - _signed_word(int(story.get("account_word", 0))) * COINS_PER_WORD
	if remainder < 0 or remainder > COINS_PER_WORD:
		remainder = posmod(net, COINS_PER_WORD)
	var total := _signed_word(word) * COINS_PER_WORD + remainder
	story.bank_account = {"balance": maxi(total, 0), "debt": maxi(-total, 0)}
	story.account_word = word


# MAIN 0x2D43A..0x2D87A. A reminder can still lead to the calculator.
static func quote(story: Dictionary, work: Work) -> Dictionary:
	var cash := int(story.get("gold", 0))
	var ledger := account(story)
	var balance := int(ledger.balance)
	var debt := int(ledger.debt)
	match work:
		Work.DEPOSIT:
			if cash <= DEPOSIT_THRESHOLD:
				return {"limit": 0, "message": 100}
			if balance >= ACCOUNT_LIMIT:
				return {"limit": 0, "message": 101}
			if debt > 0:
				return {"limit": 0, "message": 102}
			return {"limit": mini(cash, ACCOUNT_LIMIT - balance)}
		Work.WITHDRAW:
			if balance == 0:
				return {"limit": 0, "message": 104}
			if cash > MAX_GOLD - COINS_PER_WORD:
				return {"limit": 0, "message": 107}
			return {"limit": balance}
		Work.BORROW:
			if balance > 0:
				return {"limit": 0, "message": 111}
			var rank := int(story.get("rank", 0))
			var credit := BASE_CREDIT + rank * rank * RANK_CREDIT_FACTOR
			# 0x2D6F2 compares only the signed hundreds. 0x2D73A includes the remainder.
			var word := _signed_word(int(story.get("account_word", 0)))
			if -word * COINS_PER_WORD >= credit or debt >= credit:
				return {"limit": 0, "message": 113}
			if cash >= ACCOUNT_LIMIT:
				return {"limit": credit - debt, "message": 112}
			return {"limit": credit - debt}
		Work.REPAY:
			if debt == 0:
				return {"limit": 0, "message": 118}
			return {"limit": mini(cash, debt)}
	return {"limit": 0}


static func limit(story: Dictionary, work: Work) -> int:
	return quote(story, work).limit


static func transact(story: Dictionary, work: Work, amount: int) -> bool:
	if amount <= 0 or amount > limit(story, work):
		return false
	var ledger := account(story)
	var balance := int(ledger.balance)
	var debt := int(ledger.debt)
	match work:
		Work.DEPOSIT:
			story.gold -= amount
			balance += amount
		Work.WITHDRAW:
			# MAIN 0x2D5FC offers the full balance, then checks cash after entry at 0x2D619.
			if int(story.gold) + amount > MAX_GOLD:
				return false
			story.gold += amount
			balance -= amount
		Work.BORROW:
			story.gold += amount
			debt += amount
		Work.REPAY:
			story.gold -= amount
			debt -= amount
	store(story, balance, debt, true)
	return true


@warning_ignore("integer_division")
static func settle_month(story: Dictionary) -> void:
	var ledger := account(story)
	var balance := int(ledger.balance)
	var debt := int(ledger.debt)
	if balance == 0 and debt == 0:
		return
	# Keep existing balances from the older save schema if they exceed the original cap.
	var interest := mini(maxi(0, ACCOUNT_LIMIT - balance), balance * DEPOSIT_RATE / 100)
	var charges := mini(maxi(0, ACCOUNT_LIMIT - debt), debt * DEBT_RATE / 100)
	store(story, balance + interest, debt + charges)
