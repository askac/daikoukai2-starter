"""Decode SNDT assignments, arithmetic and conditional transfers."""

from scenario_format import BANK_SIZE


VARIABLE, INDIRECT, FLAG, IMMEDIATE = range(4)
OPERAND_KINDS = ('variable', 'indirect', 'flag', 'immediate')

# MAIN.EXE 0x3707B selects one of eight context sources. The duel routine
# (0x16A10, called by E8 at 0x3672E) initializes DS:9CEC to 100 and compares
# it to 100 on return. All five script reads of selector 6 immediately follow E8.
CONTEXT_FIELDS = (
    'string_buffer', 'world_block', 'year_index', 'month_index',
    'day_index', 'port', 'duel_balance', 'time_period',
)
ARITHMETIC = ('add', 'subtract', 'multiply', 'divide_unsigned',
              'bit_or', 'bit_and', 'shift_right', 'shift_left')


def _operand(mode, value, pos):
    if mode != IMMEDIATE and value >= BANK_SIZE:
        raise ValueError(f'Scenario {OPERAND_KINDS[mode]} index {value} out of range at {pos:#x}')
    if mode == IMMEDIATE:
        return {'kind': 'immediate', 'value': value}
    # An indirect operand addresses the record field pointed to by a variable.
    return {'kind': OPERAND_KINDS[mode], 'index': value}


def decode(data, pos, end):
    """Return the next position and one instruction; targets are sub-block relative."""
    if not 0 <= pos < end <= len(data):
        raise ValueError(f'Invalid scenario instruction bounds at {pos:#x}')
    opcode = data[pos]
    family = opcode >> 6
    dest_mode = opcode >> 4 & 3
    src_mode = opcode >> 2 & 3
    form = opcode & 3
    if family == 3:
        raise ValueError(f'Expected a scenario data instruction at {pos:#x}')

    # The source bytes for an assignment normally hold a single register,
    # flag or literal. A word literal occupies two bytes in big-endian order.
    size = 3
    word_literal = family == 0 and form == 0 and dest_mode < FLAG and src_mode == IMMEDIATE
    implicit_flag = family == 2 and dest_mode == FLAG and src_mode != FLAG
    if word_literal:
        size = 4
    elif family == 2:
        size = 4 if implicit_flag else 5
    stop = pos + size
    if stop > end:
        raise ValueError(f'Truncated scenario instruction {opcode:#04x} at {pos:#x}')
    dest = data[pos + 1]
    source = data[pos + 2]

    if family == 0:
        # MAIN.EXE 0x36FD1..0x371BD: bits 4-5 and 2-3 select addressing,
        # and the low two bits select a word, byte or context transfer.
        if (form == 2 or dest_mode == IMMEDIATE
                or (dest_mode < FLAG and src_mode == FLAG)
                or (dest_mode == FLAG and (src_mode == VARIABLE or form != 0))):
            raise ValueError(f'Invalid scenario assignment {opcode:#04x} at {pos:#x}')
        if form == 3:
            if source >= len(CONTEXT_FIELDS) or (source == 0 and dest_mode != INDIRECT):
                raise ValueError(f'Invalid scenario context read {source} at {pos:#x}')
            # The string copy uses the indirect destination. All numeric
            # selectors store a word directly into the destination variable.
            target = _operand(INDIRECT if source == 0 else VARIABLE, dest, pos)
            return stop, {'op': 'read_context', 'destination': target, 'field': CONTEXT_FIELDS[source]}
        if dest_mode == FLAG:
            # 0x37188..0x371B3 converts a nonzero source word into 0xffff,
            # then applies only the destination bit to its bank byte. For an
            # indirect source that normalization also writes through its pointer.
            return stop, {'op': 'assign_flag_from_nonzero', 'destination': _operand(FLAG, dest, pos),
                          'source': _operand(src_mode, source, pos)}
        if word_literal:
            source = int.from_bytes(data[pos + 2:stop], 'big')
        # In byte transfers the direct destination receives a zero-extended
        # word; an indirect destination writes just the requested width.
        return stop, {'op': 'assign', 'destination': _operand(dest_mode, dest, pos),
                      'source': _operand(src_mode, source, pos), 'width': 8 if form == 1 else 16}

    if family == 1:
        # 0x371D1..0x37302: bit 5 extends the ALU function number while
        # bit 4 selects a word variable or an indirect byte destination.
        # The RHS is a word for direct variables and a byte for all other
        # modes. A set flag is the low byte of the 0xffff mask from 0x36F55.
        # Division is unsigned; shifts use only the low three bits of the count.
        operation = ARITHMETIC[(opcode >> 3 & 4) | form]
        return stop, {'op': operation, 'destination': _operand(dest_mode & 1, dest, pos),
                      'source': _operand(src_mode, source, pos),
                      'destination_width': 8 if dest_mode & 1 else 16,
                      'source_width': 16 if src_mode == VARIABLE else 8}

    # 0x37303..0x37475: a true predicate falls through. A false predicate
    # seeks to the final big-endian word relative to the current sub-block.
    if dest_mode == IMMEDIATE or (dest_mode == FLAG and (src_mode < FLAG or form >= 2)):
        raise ValueError(f'Invalid scenario condition {opcode:#04x} at {pos:#x}')
    if implicit_flag:
        right = {'kind': 'immediate', 'value': bool(form)}
    else:
        right = _operand(src_mode, source, pos)
    # A flag-to-flag comparison always tests equality (0x373D4).
    predicates = ('equal', 'not_equal', 'unsigned_at_least', 'unsigned_at_most')
    predicate = 'equal' if dest_mode == FLAG else predicates[form]
    return stop, {'op': 'jump_unless', 'predicate': predicate, 'left': _operand(dest_mode, dest, pos),
                  'right': right, 'target_offset': int.from_bytes(data[stop - 2:stop], 'big')}
