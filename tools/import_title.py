"""Prepare the title, prologue cards and captain artwork from local OPGRAPH data."""

import argparse
import json
from pathlib import Path

from import_materials import ROOT, load_text, verified_bytes, write_output
from import_port import PALETTE_BYTES, TRANSPARENT, indexed_png
from resource_codecs.archives import extract_entry, read_archive
from resource_codecs.images import export_image, image_slices

# OPEN data segment at 0x9490. The sea and cast loads at 0x5A6B and
# 0x5C96 select DS:0130 and DS:0100. The title uses the gold ramp at DS:0250.
PALETTES = {'cast': 0x9590, 'sea': 0x95c0, 'gold': 0x96e0, 'rivals': 0x9620}
REFERENCE = 'reference/title-palettes.rgb'
# OPGRAPH entries 3..10 contain effects as well as one main illustration.
# Each illustration corresponds to the next entry 13 card after the prologue.
SCENES = (6, 3, 3, 3, 3, 5, 10, 0)
CARDS = len(SCENES) + 2
# OPEN 0x5F3C..0x6F61 draws new poses over the base image. The eye strips
# at 0x5FA0..0x78E2 use byte columns and scanlines relative to the screen.
ORIGIN = (11, 48)
POSES = {1: (7, 19, 64), 2: (4, 24, 48), 3: (4, 23, 64), 4: (4, 45, 80), 5: (4, 20, 48)}
EYES = {1: [(8, 23, 104)], 2: [(5, 54, 120)], 3: [(5, 26, 112)], 4: [(5, 47, 128)],
        5: [(5, 25, 88)], 6: [(6, 43, 120), (9, 46, 192), (12, 55, 112)], 8: [(1, 46, 120)]}


def position(column, row):
    return [(column - ORIGIN[0]) * 8, row - ORIGIN[1]]


def verify_eyes(base, origin, eye, x, y):
    width, height, pixels = base
    w, h, opened = eye
    left, top = x - origin[0], y - origin[1]
    if not (0 <= left <= width - w and 0 <= top <= height - h):
        raise ValueError('Eye strip exceeds its pose')
    start = top * width + left
    patch = b''.join(pixels[i:i + w] for i in range(start, start + h * width, width))
    if patch != opened.replace(b'\0', bytes([TRANSPARENT])):
        raise ValueError('Eye strip does not match its pose')


def snapshot(source, executable):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    text = load_text(source, manifest)
    meta = next(item for item in text['executables'] if item['file'] == 'OPEN.EXE')
    raw = verified_bytes(executable, meta)
    colors = b''.join(raw[offset:offset + PALETTE_BYTES] for offset in PALETTES.values())
    if len(colors) != len(PALETTES) * PALETTE_BYTES or max(colors) > 15:
        raise ValueError('Invalid opening palette data')
    rgb = bytes(colors[i + channel] * 17 for i in range(0, len(colors), 3) for channel in (1, 2, 0))
    with (source / REFERENCE).open('xb') as handle:
        handle.write(rgb)


def prepare(source):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    item = next(row for row in manifest['files'] if row['name'] == 'OPGRAPH.LZW')
    archive = verified_bytes(source / 'files' / item['name'], item)
    rgb = (source / REFERENCE).read_bytes()
    if len(rgb) != len(PALETTES) * PALETTE_BYTES or len(read_archive(archive)) != 14:
        raise ValueError('Unsupported opening material layout')
    palettes = dict(zip(PALETTES, (rgb[i:i + PALETTE_BYTES] for i in range(0, len(rgb), PALETTE_BYTES))))
    output = {}
    motion = {}

    def emit(name, data, frame, palette, size=None, masked=False):
        width, height, pixels = export_image(data, frame)
        if size and (width, height) != size:
            raise ValueError(f'Unexpected opening dimensions for {name}')
        if masked:
            pixels = pixels.replace(b'\0', bytes([TRANSPARENT]))
        rows = [pixels[i:i + width] for i in range(0, len(pixels), width)]
        output[name + '.png'] = indexed_png(rows, palette, masked)
        return width, height, pixels

    title = extract_entry(archive, 0)
    emit('title', title, 9, palettes['gold'], (640, 128), True)
    emit('subtitle', title, 2, palettes['gold'], (272, 48), True)
    cards = extract_entry(archive, 13)
    if len(image_slices(cards)) != CARDS:
        raise ValueError('Unexpected opening card count')
    for page in range(CARDS):
        sea = page in (0, CARDS - 1)
        if sea:
            data = extract_entry(archive, 1 if page == 0 else 11)
            for phase in range(2):
                emit(f'sea-{page}-{phase}', data, phase, palettes['sea'], (640, 200))
        else:
            cast = palettes['rivals' if page == 7 else 'cast']
            data = extract_entry(archive, page + 2)
            base = emit(f'cast-{page}', data, SCENES[page - 1], cast, (464, 296 if page == 5 else 280), True)
            if page in EYES:
                cue = motion[page] = dict(eyes=[])
                origin = [0, 0]
                if page in POSES:
                    frame, col, row = POSES[page]
                    origin = cue['pose'] = position(col, row)
                    base = emit(f'pose-{page}', data, frame, cast, masked=True)
                for index, (frame, col, row) in enumerate(EYES[page]):
                    x, y = position(col, row)
                    cue['eyes'].append([x, y])
                    eye = export_image(data, frame)
                    verify_eyes(base, origin, eye, x, y)
                    for step in (1, 2):
                        emit(f'eye-{page}-{index}-{step}', data, frame + step, cast, eye[:2], True)
        # Index 8 is the ink on plain narration cards and the shadow on biographies.
        ink = bytearray(palettes['cast'])
        if sea:
            ink[8 * 3:9 * 3] = palettes['gold'][6 * 3:7 * 3]
        emit(f'card-{page}', cards, page, bytes(ink), masked=True)
    output['motion.json'] = (json.dumps(motion) + '\n').encode()
    return output


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--output', type=Path, default=ROOT / 'assets/generated/title')
    parser.add_argument('--prepare-palettes-from', type=Path)
    args = parser.parse_args()
    if args.prepare_palettes_from:
        snapshot(args.source, args.prepare_palettes_from)
    write_output(args.output, prepare(args.source))
