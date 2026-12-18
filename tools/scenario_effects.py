"""Decode SNR commands for game effects, scenario progression and jumps."""

from scenario_format import decode_command


# Original MAIN.EXE file offsets: the 64-word dispatch table starts at
# 0x374B1. Handlers at 0x37666..0x37792 consume u8 via 0x36B75 and
# big-endian u16 via 0x36B81. Unlisted slots enter the error arm at 0x37531.
EFFECTS = {
    # 0x36482 and 0x36585 walk active fleet ships and their five cargo slots.
    # Unloading also writes back to the supplied quantity variable.
    0xE2: ('load_cargo', 'BB', ('goods_variable', 'quantity_variable')),
    0xE3: ('unload_cargo', 'BB', ('goods_variable', 'quantity_variable')),
    # 0x3664E/0x3668A sign-extend the 16-bit variable before replacing
    # or adding to 32-bit cash. Both compare against the upper cap 600000000.
    0xE4: ('set_gold', 'B', ('amount_variable',)),
    0xE6: ('add_gold', 'B', ('amount_variable',)),
    0xE7: ('subtract_gold', 'B', ('amount_variable',)),
    # 0x36719 resolves the opponent's character record; 0x16A10 enters
    # the duel sequence, which loads the IAP*.LZW and IAE1.LZW sprites.
    0xE8: ('duel', 'B', ('opponent_id',)),
    # 0x367A3 calls the two-choice input routine. Its false arm ANDs the
    # stored flag byte with (0xFE << bit), as distinct from clearing one bit.
    0xE9: ('store_choice_flag', 'B', ('flag',)),
    0xEA: ('read_gold_in_ten_thousands', 'B', ('destination_variable',)),
    # 0x36814 stores the PRNG output modulo the bound (zero for bound zero).
    # 0x36868 seeds from a variable shifted left by eight; 0x36886 reads
    # the shifted-back 16-bit word into a variable.
    0xEB: ('random_below', 'BH', ('destination_variable', 'upper_bound')),
    0xEC: ('seed_random', 'B', ('seed_variable',)),
    0xED: ('read_random_seed_word', 'B', ('destination_variable',)),
    0xEE: ('read_free_cargo_space', 'B', ('destination_variable',)),
    # These two set latches. On event exit 0x377F4..0x3783B processes F0
    # first, then F1 (next block, reset subblock and the first four flag bytes).
    0xF0: ('queue_next_subblock', '', ()),
    0xF1: ('queue_next_block', '', ()),
    0xF2: ('end', '', ()),
    # 0x3771A passes the selector to 0x1B992. The six protagonist banks
    # supply 0..5 at their endings; the original routine also has other modes.
    0xF4: ('run_outcome_sequence', 'B', ('sequence_id',)),
    0xF8: ('set_event_result_zero', '', ()),
    # Both bytes are fetched. 0x37746 restores the first as the ship type
    # before the call; 0x37755 replaces the preceding byte with a MES ID.
    0xF9: ('prepare_ship', 'BB', ('ship_type', 'unused_byte')),
    0xFA: ('commission_ship', 'BH', ('unused_byte', 'message_id')),
    0xFB: ('recruit_navigator', 'B', ('navigator_id',)),
    # 0x36B4D adds the amount to record +0x0F, capped at 100.
    0xFC: ('increase_tavern_contact', 'BB', ('contact_id', 'amount')),
    0xFE: ('jump', 'H', ('target_offset',)),
    0xFF: ('nop', '', ()),
}


def decode(data, pos, end):
    return decode_command(data, pos, end, EFFECTS)
