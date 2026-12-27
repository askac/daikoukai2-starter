extends RefCounted

const OFFICER_REPLY := 851 # MAIN 0x28DEB
var posted: int
var minimum: int
var accept_at: int
var agreed := -1
var accountant_speaks := false
var speaker_skills: int
var accountant_skills: int


# MAIN 0x28D13..0x28D43 truncates the multiply to AX before dividing.
@warning_ignore("integer_division")
func _init(price: int, local_rank: int, captain_flags: int, accountant_flags: int) -> void:
	posted = price
	minimum = ((price * (19 - local_rank)) & 0xffff) / 20
	accept_at = (price - (((price - minimum) & 0xffff) >> 1)) & 0xffff
	speaker_skills = captain_flags
	accountant_skills = accountant_flags


# MESSAGE records and their numeric arguments, in original presentation order.
func offer(bid: int) -> Array:
	if bid <= 0 or bid > posted or agreed >= 0:
		return []
	if bid >= accept_at:
		agreed = bid
		return [[10]]
	var spread := (accept_at - minimum) & 0xffff
	if spread < 2:
		return [[11]]
	var counter := maxi(minimum, (posted - (spread >> 1)) & 0xffff)
	var pages := [[12, counter]]
	# MAIN 0x28DB4 keeps the last officer's record across a rejected offer.
	if not (speaker_skills & 1):
		if accountant_skills < 0:
			return pages
		speaker_skills = accountant_skills
		if not (speaker_skills & 2):
			return pages
		accountant_speaks = true
	agreed = minimum
	pages.append([OFFICER_REPLY, minimum])
	pages.append([852, minimum])
	return pages
