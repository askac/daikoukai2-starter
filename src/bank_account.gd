extends RefCounted

enum Work { DEPOSIT, WITHDRAW, BORROW, REPAY }

const WALLET_LIMIT := 0xffffffff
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
static func store(story: Dictionary, balance: int, debt: int) -> void:
	story.bank_account = {"balance": balance, "debt": debt}
	var net := clampi(balance - debt, -0x8000 * COINS_PER_WORD, 0x8000 * COINS_PER_WORD - 1)
	var word := net / COINS_PER_WORD if net >= 0 else (net - (COINS_PER_WORD - 1)) / COINS_PER_WORD
	story.account_word = word & 0xffff


static func write_word(story: Dictionary, word: int) -> void:
	var old := account(story)
	var remainder := posmod(int(old.balance) - int(old.debt), COINS_PER_WORD)
	var total := _signed_word(word) * COINS_PER_WORD + remainder
	story.bank_account = {"balance": maxi(total, 0), "debt": maxi(-total, 0)}
	story.account_word = word


static func limit(story: Dictionary, work: Work) -> int:
	var cash := int(story.get("gold", 0))
	var ledger := account(story)
	match work:
		Work.DEPOSIT:
			return mini(cash, maxi(0, ACCOUNT_LIMIT - int(ledger.balance))) if int(ledger.debt) == 0 else 0
		Work.WITHDRAW:
			return mini(int(ledger.balance), WALLET_LIMIT - cash)
		Work.BORROW:
			if cash >= ACCOUNT_LIMIT or int(ledger.balance) > 0:
				return 0
			var rank := int(story.get("rank", 0))
			return maxi(0, BASE_CREDIT + rank * rank * RANK_CREDIT_FACTOR - int(ledger.debt))
		Work.REPAY:
			return mini(cash, int(ledger.debt))
	return 0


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
			story.gold += amount
			balance -= amount
		Work.BORROW:
			story.gold += amount
			debt += amount
		Work.REPAY:
			story.gold -= amount
			debt -= amount
	store(story, balance, debt)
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
