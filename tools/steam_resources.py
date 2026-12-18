"""Read the local game's BIN resources and selected data files without loading the program."""

import binascii
import struct
from pathlib import Path

from import_materials import MAX_INPUT_BYTES
from resource_codecs.archives import extract_entry, read_archive

GAME = 'Daikoukai2.exe'
# PE32 optional header, resource directory and section table (IMAGE_* headers).
PE32_DIRECTORIES = 96
RESOURCE_INDEX = 2
SECTION_SIZE = 40
DIRECTORY_FLAG = 1 << 31
ENTRY = struct.Struct('<II')
RESOURCE = struct.Struct('<IIIB')
# The original 2HD media use this D88 layout. The first disk has a custom
# loader in place of the BPB, so check geometry against both data disks.
TRACKS = struct.Struct('<164I')
TRACK_TABLE = 0x20
SECTOR = struct.Struct('<BBBBH8xH')
BPB = struct.Struct('<HBHBHHBHHH')
GEOMETRY = (1024, 1, 1, 2, 192, 1232, 0xfe, 2, 8, 2)
DIRECTORY_RECORD = struct.Struct('<8s3sB14xHI')
# Only these files leave the root directory reader. Never use an archive
# or directory entry as a destination path.
ROOT_FILES = (
    ('CHAR.LZW', 'DATA1.LZW', 'GRAPH2.DAT', 'ITEM.MES', 'KAO.LZW', 'MENU.DAT',
     'MESSAGE.DAT', 'PORTCHIP.LZW', 'WORLDMAP.LZW', 'MAIN.EXE'),
    ('ENDGRP.DAT', 'END_PUT.DAT', 'OPGRAPH.LZW', 'OPEN.EXE', 'END.EXE', 'SNRDAT.LZW', 'SNRMES.LZW'),
    ('DATA2.LZW', 'EVENT.LZW', 'IKKI.LZW'),
)
ARCHIVES = {
    'DATA2.LZW': ('CHIP_NO.DAT', 'COLONY.DAT', 'GRAPH.DAT', 'MONSTER.DAT', 'TRANSIT.DAT',
                  'WINDCUR.DAT', 'ZA_DAT.DAT', 'PORTMAP.LZW', 'HDAT.PUT', 'NAME.TBL'),
    'IKKI.LZW': tuple(f'IAP{i}.LZW' for i in range(1, 7)) + ('IAE1.LZW',),
    'EVENT.LZW': tuple(f'EVENT{i}.DAT' for i in range(7)),
    'SNRMES.LZW': tuple(f'SNR{i}.MES' for i in range(7)),
    'SNRDAT.LZW': tuple(f'SNR{i}.DAT' for i in range(7)),
}


def span(data, offset, size):
    if offset < 0 or size < 0 or offset + size > len(data):
        raise ValueError('Truncated or invalid game resource')
    return data[offset:offset + size]


def pe_resources(data):
    """Resolve BIN/CFG and BIN/FD through PE RVAs, independent of code layout."""
    if data[:2] != b'MZ':
        raise ValueError(f'Expected the original {GAME}')
    pe = int.from_bytes(span(data, 60, 4), 'little')
    signature, machine, count, length = struct.unpack('<4sHH12xH2x', span(data, pe, 24))
    header = span(data, pe + 24, length)
    directory = PE32_DIRECTORIES + RESOURCE_INDEX * ENTRY.size
    if (signature != b'PE\0\0' or machine != 0x14c or header[:2] != b'\x0b\x01'
            or len(header) < directory + ENTRY.size
            or struct.unpack_from('<I', header, PE32_DIRECTORIES - 4)[0] <= RESOURCE_INDEX):
        raise ValueError('Unsupported game PE32 header')
    address, size = ENTRY.unpack_from(header, directory)
    sections = span(data, pe + 24 + length, count * SECTION_SIZE)
    matches = []
    for pos in range(0, len(sections), SECTION_SIZE):
        base, raw_size, offset = struct.unpack_from('<III', sections, pos + 12)
        if base <= address and address + size <= base + raw_size:
            matches.append(offset + address - base)
    if len(matches) != 1:
        raise ValueError('Invalid PE resource section')
    resources = span(data, matches[0], size)

    def child(start, key):
        named, numeric = struct.unpack('<HH', span(resources, start + 12, 4))
        entries = span(resources, start + 16, (named + numeric) * ENTRY.size)
        found = []
        for name, target in ENTRY.iter_unpack(entries):
            if name & DIRECTORY_FLAG:
                pos = name ^ DIRECTORY_FLAG
                chars = int.from_bytes(span(resources, pos, 2), 'little')
                name = span(resources, pos + 2, chars * 2).decode('utf-16-le')
            if name == key:
                found.append(target)
        if len(found) != 1 or bool(found[0] & DIRECTORY_FLAG) != isinstance(key, str):
            raise ValueError(f'Missing or ambiguous {key} resource in {GAME}')
        return found[0] & (DIRECTORY_FLAG - 1)

    folder = child(0, 'BIN')
    result = {}
    for name in ('CFG', 'FD'):
        entry = child(child(folder, name), 0x0411)  # Japanese language resource
        rva, length = ENTRY.unpack(span(resources, entry, ENTRY.size))
        result[name] = span(resources, rva - address, length)
    return result


# BIN v1 uses the non-reflected CRC-32 polynomial. Reverse input and
# output bit order to use the standard library's reflected implementation.
REVERSED_BITS = bytes(int(f'{value:08b}'[::-1], 2) for value in range(256))


def unpack_resource(data, title=b''):
    version, size, checksum, seed = RESOURCE.unpack(span(data, 0, RESOURCE.size))
    if version != 1 or not 0 < size <= MAX_INPUT_BYTES:
        raise ValueError('Unsupported BIN resource version or size')
    # BIN v1 byte transform. CFG has no title, FD uses the CFG name.
    if not title:
        seed ^= 255
    for value in title:
        seed ^= value
    state = previous = rotated = seed
    compressed = bytearray()
    for value in memoryview(data)[RESOURCE.size:]:
        state = ((state << 12) + 0x24d69) % 0xae529
        value ^= (state << 8) // 0xae529
        shift = (previous >> 2) & 7
        previous = value
        full = ((value << shift) | (value >> (8 - shift))) & 255
        compressed.append(full ^ rotated)
        rotated = full

    # LZSS, 12-bit history position and four-bit length minus three.
    window = bytearray(1 << 12)
    mask = len(window) - 1
    cursor = len(window) - (15 + 3)
    output = bytearray()
    stream = iter(compressed)
    try:
        while len(output) < size:
            flags = next(stream)
            for bit in range(8):
                low = next(stream)
                if flags & (1 << bit):
                    output.append(low)
                    window[cursor] = low
                    cursor = (cursor + 1) & mask
                else:
                    high = next(stream)
                    start = low | ((high & 0xf0) << 4)
                    for index in range((high & 15) + 3):
                        value = window[(start + index) & mask]
                        output.append(value)
                        window[cursor] = value
                        cursor = (cursor + 1) & mask
                if len(output) >= size:
                    break
    except StopIteration as error:
        raise ValueError('Truncated compressed resource') from error
    if len(output) != size or next(stream, None) is not None:
        raise ValueError('BIN resource length mismatch')
    crc = binascii.crc32(output.translate(REVERSED_BITS))
    if int.from_bytes(crc.to_bytes(4, 'big').translate(REVERSED_BITS), 'little') != checksum:
        raise ValueError('BIN resource checksum mismatch')
    return bytes(output)


def sectors(disk):
    bps, _, _, _, _, total, _, _, count, heads = GEOMETRY
    tracks = TRACKS.unpack(span(disk, TRACK_TABLE, TRACKS.size))
    position = TRACK_TABLE + TRACKS.size
    raw = bytearray()
    for index, offset in enumerate(tracks):
        if index * count >= total:
            if offset:
                raise ValueError('Unexpected extra D88 track')
            continue
        if offset != position:
            raise ValueError('Invalid D88 track offset')
        blocks = {}
        for _ in range(count):
            cylinder, side, number, code, n, length = SECTOR.unpack(span(disk, position, SECTOR.size))
            if ((cylinder, side) != divmod(index, heads) or n != count or length != bps
                    or 128 << code != bps or not 1 <= number <= count or number in blocks):
                raise ValueError('Unsupported D88 sector layout')
            position += SECTOR.size
            blocks[number] = span(disk, position, length)
            position += length
        for number in range(1, count + 1):
            raw.extend(blocks[number])
    if position != len(disk) or len(raw) != bps * total:
        raise ValueError('Unexpected D88 length')
    return bytes(raw)


def read_disk(raw, index):
    bps, spc, reserved, copies, entries, total, media, fat_sectors, _, _ = GEOMETRY
    if len(raw) != total * bps or (index and BPB.unpack_from(raw, 11) != GEOMETRY):
        raise ValueError('Unsupported FAT12 geometry')
    fat_size = bps * fat_sectors
    first = reserved * bps
    fat = raw[first:first + fat_size]
    directory = first + copies * fat_size
    if fat[:3] != bytes((media, 255, 255)) or raw[first:directory] != fat * copies:
        raise ValueError('Invalid FAT12 header or mismatched allocation tables')
    start = directory + entries * DIRECTORY_RECORD.size
    cluster_size = bps * spc
    names = ROOT_FILES[index]
    used, files = set(), {}
    for base, ext, attr, cluster, size in DIRECTORY_RECORD.iter_unpack(raw[directory:start]):
        if not base[0]:
            break
        if base[0] == 0xe5 or attr & 0x18:
            continue
        name = (base.rstrip() + b'.' + ext.rstrip()).decode('cp932')
        if name not in names:
            continue
        if name in files or not 0 < size <= len(raw) - start:
            raise ValueError(f'Invalid FAT12 entry for {name}')
        result = bytearray()
        while len(result) < size:
            if not 2 <= cluster < 0xff0 or cluster in used:
                raise ValueError(f'Invalid FAT12 allocation for {name}')
            used.add(cluster)
            result.extend(span(raw, start + (cluster - 2) * cluster_size, cluster_size))
            pair = int.from_bytes(span(fat, cluster * 3 // 2, 2), 'little')
            cluster = pair >> 4 if cluster & 1 else pair & 0xfff
        if cluster < 0xff8:
            raise ValueError(f'Overlong FAT12 allocation for {name}')
        files[name] = bytes(result[:size])
    missing = set(names) - files.keys()
    if missing:
        raise ValueError('Missing game files: ' + ', '.join(sorted(missing)))
    return {name: files[name] for name in names}


def read_game(path):
    """Return only the data and three table sources needed by the native converters."""
    path = Path(path)
    if path.is_dir():
        path = path / GAME
    if path.name.casefold() != GAME.casefold() or not path.is_file():
        raise ValueError(f'Select the Steam game folder containing {GAME}')
    with path.open('rb') as handle:
        data = handle.read(MAX_INPUT_BYTES + 1)
    if len(data) > MAX_INPUT_BYTES:
        raise ValueError('Game data exceeds the supported size')
    resources = pe_resources(data)
    config = unpack_resource(resources['CFG'])
    title, separator, _ = config[4:].partition(b'\0')
    if config[:4] != b'\x01\0\0\0' or not title or not separator:
        raise ValueError('Unsupported game CFG')
    images = unpack_resource(resources['FD'], title)
    files = {}
    offset = 0
    # The last disk is for user saves. Never inspect its directory or files.
    for index in range(len(ROOT_FILES) + 1):
        size = int.from_bytes(span(images, offset + 0x1c, 4), 'little')
        if size < TRACK_TABLE + TRACKS.size:
            raise ValueError('Invalid D88 size')
        disk = span(images, offset, size)
        if index < len(ROOT_FILES):
            files.update(read_disk(sectors(disk), index))
        offset += size
    if offset != len(images):
        raise ValueError('Unexpected extra data after D88 disks')
    for name, names in ARCHIVES.items():
        archive = files.pop(name)
        if archive[:4] != b'LW11':
            raise ValueError(f'Unsupported archive format in {name}')
        entries = read_archive(archive)
        if (tuple(row['name'].upper() for row in entries) != names
                or sum(row['unpacked'] for row in entries) > MAX_INPUT_BYTES):
            raise ValueError(f'Unexpected directory in {name}')
        for i, target in enumerate(names):
            files[target] = extract_entry(archive, i)
    return files
