"""Read the two directory levels and ordered dispatch tables in an SNDT bank."""

from struct import Struct, calcsize, unpack_from


# MAIN.EXE 36DB4 and 37843..37A7D: file-relative dwords, block-relative
# words, then two match bytes and a subblock-relative word per dispatch row.
HEADER_SIZE = 16
DWORD = Struct('>I')
WORD = Struct('>H')
ENTRY = Struct('>BBH')
END_ROW = (0xff, 0xff, 0xffff)
# MAIN.EXE 0x37A5D selects eight bytes of flags and 64 word variables per bank.
BANK_SIZE = 64


def decode_command(data, pos, end, commands):
    if not 0 <= pos < end <= len(data):
        raise ValueError(f'Invalid instruction boundary at {pos:#x}')
    command = commands.get(data[pos])
    if command is None:
        raise ValueError(f'Unsupported scenario opcode {data[pos]:#04x} at {pos:#x}')
    name, layout, fields = command
    layout = '>' + layout
    following = pos + 1 + calcsize(layout)
    if following > end:
        raise ValueError(f'Truncated {name} at {pos:#x}')
    operands = dict(zip(fields, unpack_from(layout, data, pos + 1)))
    for field, value in operands.items():
        if (field == 'flag' or field.endswith('_variable')) and value >= BANK_SIZE:
            raise ValueError(f'Invalid {field} {value} in {name} at {pos:#x}')
    return following, {'op': name, **operands}


def directory_ranges(data, start, end, origin, field):
    if end - start < field.size:
        raise ValueError(f'Truncated directory at {start:#x}')
    first = origin + field.unpack_from(data, start)[0]
    if not start < first < end or (first - start) % field.size:
        raise ValueError(f'Invalid directory size at {start:#x}')
    words = [item[0] for item in field.iter_unpack(data[start:first])]
    sentinel = (1 << (8 * field.size)) - 1
    if words.pop() != sentinel or not words:
        raise ValueError(f'Invalid directory terminator at {start:#x}')
    bounds = [origin + offset for offset in words] + [end]
    ranges = list(zip(bounds, bounds[1:]))
    if any(a >= b for a, b in ranges):
        raise ValueError(f'Invalid directory range at {start:#x}')
    return ranges


def scenario_blocks(data):
    if data[:4] != b'SNDT':
        raise ValueError('Invalid SNDT signature')
    return [directory_ranges(data, start, end, start, WORD)
            for start, end in directory_ranges(data, HEADER_SIZE, len(data), 0, DWORD)]


def dispatch_rows(data, base, end):
    rows = []
    for pos in range(base, end - ENTRY.size + 1, ENTRY.size):
        primary, secondary, offset = ENTRY.unpack_from(data, pos)
        if (primary, secondary, offset) == END_ROW:
            break
        rows.append((primary, secondary, base + offset))
    else:
        raise ValueError(f'Missing dispatch terminator at {base:#x}')
    body_start = pos + ENTRY.size
    targets = [row[2] for row in rows]
    if min(targets, default=end) != body_start or any(target >= end for target in targets):
        raise ValueError(f'Invalid dispatch body range at {base:#x}')
    return rows
