"""Prepare native combat frames, duel choices and starting fighter records."""

import argparse
import json
from pathlib import Path
import struct

from import_materials import ROOT, load_text, verified_bytes, write_output
from import_main_rules import load_rules
from import_opening import FACE_WIDTH, FIRST_NAME_RECORD, NAME_RECORD_SIZE, planar_rows
from import_port import TRANSPARENT, indexed_png
from resource_codecs.archives import extract_entry, read_archive

# MAIN 0xBFD6 and 0xBFFA select one uncompressed bank after the LS11 entries.
FACE_BANKS = 7
FACE_BANK_BYTES = 0x60c0
FACE_PLANES = 3

# MAIN 0x100E0, 0x10243 and 0x11061. Masked HDAT frames prefix one plane.
NAVAL = (('terrain', 13, 32, 32, 4, False), ('ship', 24, 32, 32, 4, True),
         ('heading', 6, 40, 40, 4, False), ('marker', 11, 32, 32, 1, False),
         ('explosion', 4, 32, 32, 4, True), ('splash', 4, 16, 20, 4, True),
         ('effect', 1, 8, 8, 4, True))
PART = struct.Struct('>4BI')
# Three color planes plus a transparent mask in the high bit.
DUEL_MASK = bytes([*range(8), *([TRANSPARENT] * 8), *range(16, 256)])
# MAIN 0x9F9E indexes the DATA1 item name, power and flags at DS:8290.
ITEM = struct.Struct('<18sBB')
# MAIN's two duel choices each contain three seven-byte label slots.
DUEL_LABELS = {name: tuple(base + i * 7 for i in range(3))
               for name, base in (('attacks', 0x441c8), ('defenses', 0x441fc))}


def naval_art(data, palette):
    offset, output = 0, {}
    for name, count, width, height, planes, masked in NAVAL:
        colors, masks = [], []
        plane_size = width // 8 * height
        for _ in range(count):
            if masked:
                masks.extend(planar_rows(data[offset:offset + plane_size], width, height, 1))
                offset += plane_size
            end = offset + plane_size * planes
            colors.extend(planar_rows(data[offset:end], width, height, planes))
            offset = end
        output[f'naval/{name}.png'] = indexed_png(colors, palette)
        if masked:
            output[f'naval/{name}-mask.png'] = indexed_png(masks, bytes.fromhex('000000ffffff'))
    if offset != len(data):
        raise ValueError('Unexpected bytes after naval frames')
    return output


def duel_parts(data):
    if len(data) < PART.size:
        raise ValueError('Truncated duel part table')
    end = PART.unpack_from(data)[-1]
    if not 0 < end <= len(data) or end % PART.size:
        raise ValueError('Unsupported duel part directory')
    parts = []
    for x, y, stride, height, start in PART.iter_unpack(data[:end]):
        if start != end or not stride or not height:
            raise ValueError('Invalid duel part range')
        end += stride * height * 4
        parts.append((x, y, planar_rows(data[start:end], stride * 8, height, 4)))
    if end != len(data):
        raise ValueError('Unexpected bytes after duel parts')
    return parts


def duel_stages(archive, palette, size):
    # MAIN 0x166DD picks DATA1 entry 0 at sea and 1 in port. 0x16793
    # loads two nine-column foreground strips for the edges of the deck.
    width, height = size
    output = {}
    for index, name in enumerate(('deck', 'port', 'deck-left', 'deck-right')):
        masked = index >= 2
        rows = planar_rows(extract_entry(archive, index), 9 * 8 if masked else width * 2, height, 4)
        if masked:
            rows = [row.translate(DUEL_MASK) for row in rows]
        output[f'duel/{name}.png'] = indexed_png(rows, palette, masked)
    return output


def check_duel_poses(poses, motion):
    # MAIN 0x15742 loads the body and one equipment-dependent overlay.
    stride = motion['variants'] + 1
    idle = motion['idle_count']
    if len(poses) != stride * (len(motion['actions']) + 1):
        raise ValueError('Missing duel animation groups')
    for index in range(0, len(poses), stride):
        frames = len(poses[index])
        if not frames or any(len(parts) != frames for parts in poses[index:index + stride]):
            raise ValueError('Mismatched duel body and overlay frames')
        if index == 0:
            if frames != idle:
                raise ValueError('Invalid duel base poses')
        elif any(not 0 <= pose < idle + frames for pose, _ in motion['actions'][index // stride - 1]):
            raise ValueError('Missing duel action pose')


def portrait_parts(kao, palette):
    last = read_archive(kao)[-1]
    raw = kao[last['offset'] + last['size']:]
    stride = FACE_WIDTH // 8 * FACE_PLANES
    colors = 1 << FACE_PLANES
    if len(raw) != FACE_BANKS * FACE_BANK_BYTES or len(raw) % stride or len(palette) < colors * 3:
        raise ValueError('Unexpected composite portrait layout')
    # Keep palette indices for the original bitwise OR of overlapping layers.
    return palette[:colors * 3] + b''.join(planar_rows(raw, FACE_WIDTH, len(raw) // stride, FACE_PLANES))


def prepare(source):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    files = {item['name']: item for item in manifest['files']}

    def material(name):
        return verified_bytes(source / 'files' / name, files[name])

    palette = verified_bytes(source / 'reference/lisbon-day.rgb', manifest['lisbon_day_palette'])
    output = naval_art(material('HDAT.PUT'), palette)
    output['portrait-parts.bin'] = portrait_parts(material('KAO.LZW'), palette)
    motion = load_rules(source)['duel']
    data1 = material('DATA1.LZW')
    output.update(duel_stages(data1, palette, motion['size']))
    poses = {}
    for group in ['IAE1', *(f'IAP{i}' for i in range(1, 7))]:
        archive = material(f'{group}.LZW')
        entries = read_archive(archive)
        poses[group] = []
        atlas = []
        for entry in entries:
            parts = []
            for x, y, rows in duel_parts(extract_entry(archive, entry['index'])):
                # The source stores x in bytes and y in scanlines.
                if x * 8 + len(rows[0]) > motion['size'][0] or y + len(rows) > motion['size'][1]:
                    raise ValueError(f'Duel part outside the MAIN canvas in {group}')
                parts.append(dict(origin=[x * 8, y], rect=[0, len(atlas), len(rows[0]), len(rows)]))
                atlas.extend(rows)
            poses[group].append(parts)
        check_duel_poses(poses[group], motion)
        width = max(map(len, atlas))
        pixels = [row.translate(DUEL_MASK).ljust(width, bytes([TRANSPARENT])) for row in atlas]
        output[f'duel/{group}.png'] = indexed_png(pixels, palette, True)
    source_text = load_text(source, manifest)
    strings = next(item['strings'] for item in source_text['executables'] if item['file'] == 'MAIN.EXE')
    text = {s['offset']: s['text'] for s in strings}
    template = extract_entry(data1, 15)
    people = {}
    # MAIN 0x9EB8 maps people, 0x9F9E maps equipment and 0x163A4 equips the CPU.
    people_offset = 0x12fe - 0xcec
    template_file_offset = FIRST_NAME_RECORD - people_offset
    items = []
    for i in range(100):
        base = 0x8290 - 0xcec + i * ITEM.size
        raw, power, flags = ITEM.unpack_from(template, base)
        name = text.get(template_file_offset + base) or raw.split(b'\0')[0].decode('cp932')
        items.append(dict(name=name, power=power, kind=flags & 15))

    for i in range(120):  # The 120 sailor records precede the NPC table.
        pos = people_offset + NAME_RECORD_SIZE * i
        sword_level = template[pos + 0x25]
        sailing_level = template[pos + 0x24]
        tier = sword_level // 8 if sword_level < 24 else 3 + sailing_level % 3
        weapon = (15, 7, 13, 12, 14, 11)[tier]
        armor = (17, 18, 19, 19)[min(sailing_level, 24) // 8]
        name = text.get(FIRST_NAME_RECORD + NAME_RECORD_SIZE * i)
        people[i] = dict(name=name or template[pos:pos + 13].split(b'\0')[0].decode('cp932'),
                         surname=text.get(FIRST_NAME_RECORD + NAME_RECORD_SIZE * i + 13) or
                         template[pos + 13:pos + 26].split(b'\0')[0].decode('cp932'),
                         portrait=template[pos + 26], fleet=template[pos + 44], port=template[pos + 45],
                         role=template[pos + 46], flags=template[pos + 49], service_flags=template[pos + 27],
                         sailing_level=sailing_level, sailing_experience=struct.unpack_from('<H', template, pos + 0x26)[0],
                         loyalty=template[pos + 0x2b],
                         strength=template[pos + 0x21], sword_level=sword_level, leadership=template[pos + 0x1c],
                         seamanship=template[pos + 0x1d], knowledge=template[pos + 0x1e], intuition=template[pos + 0x1f],
                         courage=template[pos + 0x20], challenge_stat=template[pos + 0x23],
                         sword_experience=struct.unpack_from('<H', template, pos + 0x28)[0],
                         skill_flags=template[pos + 0x30], gunnery=bool(template[pos + 0x30] & 4),
                         weapon=items[weapon]['power'], weapon_kind=items[weapon]['kind'], armor=items[armor]['power'])
    doc = dict(schema='native-combat-v1', people=people, poses=poses, duel_animation=motion,
               items=items, **{key: [text[pos] for pos in positions] for key, positions in DUEL_LABELS.items()})
    output['combat.json'] = (json.dumps(doc, ensure_ascii=False) + '\n').encode()
    return output


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--output', type=Path, default=ROOT / 'assets/generated/combat')
    args = parser.parse_args()
    write_output(args.output, prepare(args.source))
    print(f'Native duel and naval combat data verified in {args.output}')
