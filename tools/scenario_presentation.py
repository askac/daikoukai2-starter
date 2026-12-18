"""Decode the dialogue and record-address commands of PC-98 SNDT scripts."""

from scenario_format import decode_command


# MAIN.EXE 0x374B1 maps command bytes to handlers. 0x36B75 reads a byte,
# 0x36B81 reads a big-endian word. Unlisted slots use the error handler.
# Each layout preserves the inputs in the order fetched at 0x37542..0x37663.
COMMANDS = {
    0xc0: ('select_window', 'B', ('window_id',)),
    0xc3: ('close_top_window', '', ()),
    0xc4: ('close_all_windows', '', ()),
    0xc5: ('activate_open_window', 'B', ('window_id',)),
    0xc7: ('wait_for_advance', '', ()),
    0xc8: ('show_message', 'H', ('message_id',)),
    # 0x36D72 puts each line of this single MES record into the choice list.
    0xc9: ('choose_message_option', 'BH', ('destination_variable', 'message_id')),
    0xca: ('play_music', 'B', ('track_id',)),
    # 0x3622D temporarily opens EVENT*.DAT in place of GRAPH.DAT.
    0xcb: ('draw_event_image', 'HHB', ('x', 'y', 'image_id')),
    0xcc: ('draw_portrait', 'H', ('portrait_id',)),
    0xcd: ('draw_variable_portrait', 'B', ('portrait_variable',)),
    # 0x362B7 returns a record field address. Dereferencing it is a separate
    # script instruction. D0 reads the low byte of the indexed variable.
    0xd0: ('address_indexed_record_field', 'BBBB',
           ('destination_variable', 'group_id', 'record_index_variable', 'field_offset')),
    # 0x36467 takes the fleet index from a variable, then 0x37E71 updates
    # the fleet's target according to its current order and destination.
    0xd1: ('update_fleet_target', 'B', ('fleet_variable',)),
    # Both D4 and C8 format a record into the MES buffer. Only C8 displays it.
    0xd4: ('format_message', 'H', ('message_id',)),
    0xdc: ('address_record_field', 'BBBB',
           ('destination_variable', 'group_id', 'record_index', 'field_offset')),
}


def decode(data, pos, end):
    next_pos, instruction = decode_command(data, pos, end, COMMANDS)
    # C5 ignores closed or out-of-range selectors at MAIN 0x361B3.
    if instruction['op'] == 'select_window' and instruction['window_id'] >= 4:
        raise ValueError(f'Unsupported dialogue window {instruction["window_id"]} at {pos:#x}')
    # MAIN.EXE 0x362CB bounds the record-group dispatch to 0..19.
    if 'group_id' in instruction and instruction['group_id'] > 19:
        raise ValueError(f'Unsupported record group {instruction["group_id"]} at {pos:#x}')
    return next_pos, instruction
