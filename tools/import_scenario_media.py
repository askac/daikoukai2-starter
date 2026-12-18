"""Prepare original scenario scores and the six localized ending sequences."""

import argparse
import json
import struct
import tempfile
from pathlib import Path

from import_materials import ROOT, load_text, verified_bytes
from import_opening import FACE_HEIGHT, FACE_WIDTH, planar_rows
from import_port import indexed_png
from import_scenarios import BANKS, convert_bank, message_count
from resource_codecs.archives import extract_entry
from resource_codecs.images import decode_frame, image_slices
from scenario_music import render


# END.EXE file offset 0x16DB calls one dialogue routine per route.
# The six recap tables follow the common ennoblement ending in the data segment.
DIALOGUE = ((0x84e4, 0x8732), (0x8732, 0x87c5), (0x87c5, 0x8abb),
            (0x8da0, 0x8ef6), (0x8abb, 0x8da0), (0x8ef6, 0x8f73))
RECAP = (0x9160, 0x93e3, 0x968c, 0x98d7, 0x9beb, 0x9fb3, 0xa232)
# END 0x200..0x358 selects five EVENT records per route; 0x742 and
# 0x7D8 select the route's backdrop and first three-frame animation.
MEMORIES = (((1, 0), (1, 3), (1, 1), (1, 4), (1, 2)),
            ((2, 4), (2, 0), (2, 1), (2, 5), (2, 3)),
            ((0, 0), (3, 1), (3, 0), (3, 3), (3, 2)),
            ((4, 0), (4, 1), (4, 4), (4, 3), (4, 2)),
            ((5, 2), (5, 1), (5, 4), (5, 3), (5, 0)),
            ((0, 0), (6, 1), (6, 3), (6, 2), (6, 0)))
BACKDROPS = (10, 15, 23, 37, 30, 45)
# END 0x326E and 0x307E give the two animation origins in byte columns
# and pixel rows. 0x31D7 draws frames 1, 2, 1, 0 in the first bank.
ANIMATIONS = ((12, 29, 86), (17, 24, 94), (24, 26, 78),
              (39, 10, 56), (31, 25, 150), (47, 18, 86))
AMBIENT = (None, (20, 4, 182), (27, 3, 206), (42, 4, 296),
           (34, 4, 206), (50, 28, 86))
# END 0xB10..0xB26 selects the 16-colour palette before the recap.
PALETTES = (0x827c, 0x82ac, 0x845c, 0x845c, 0x82dc, 0x845c)


# Each signed entry names a one-based END_PUT portrait. The sign selects
# the lower (END 0x3A75) or upper (0x39F7) window. The last line is narration.
SPEAKERS = ((-1, 13, -1, 13, -1, 13, 13, -14, 13, -14, 13, 13, 13, -1),
            (), (16, -3, -15, 16, -15, 16, -3, 16, -3, -3, -15, 16, 16, -3),
            (-4, 17, -4, 17, -4, 17, -4, 17, -4, 17),
            (-5, 19, -5, 19, -5, 19, -5, 19, 18, -21, 18, -20, 18, -5), ())
END_DS = 0x81d0
RECAP_LINES = 9  # END 0x3661 and 0x3678
PALETTE_BYTES = 16 * 3
PORTRAIT_BYTES = FACE_WIDTH * FACE_HEIGHT * 3 // 8


def ending_line(text):
    # END routines push the surname before the given name for two arguments.
    text = text.removeprefix('\x1bC7\x1bB0\x1bF5')
    return text.replace('%s', '{given}', 1).replace('%s', '{surname}', 1)


def _generate(source, output, exe, music):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    files = {row['name']: row for row in manifest['files']}

    def get(name):
        return verified_bytes(source / 'files' / name, files[name])

    text = load_text(source, manifest)
    ending = next(row for row in text['executables'] if row['file'] == 'END.EXE')
    reference = source / 'reference/ending-sequences.json'
    text_by_offset = {row['offset']: row['text'] for row in ending['strings']}
    special = {7: 0x824c, 53: 0x83cc, 54: 0x839c, 55: 0x83cc, 56: 0x83fc, 57: 0x845c, 58: 0x845c}
    # The first six gallery pictures use the palette table at DS:004A.
    gallery_palettes = (0x830c, 0x833c, 0x845c, 0x845c, 0x836c, 0x839c)
    special.update(enumerate(gallery_palettes))
    if exe:
        raw = verified_bytes(exe, ending)
        offsets = set(PALETTES) | set(special.values())
        palettes = {str(o): list(raw[o:o + PALETTE_BYTES]) for o in offsets}
        if any(len(values) != PALETTE_BYTES or max(values) > 15 for values in palettes.values()):
            raise ValueError('Invalid ending palette')
        cue_count = sum(len(memories) for memories in MEMORIES) * RECAP_LINES
        pointers = struct.unpack_from(f'<{cue_count}H', raw, END_DS + 0x2062)
        recaps = [p + END_DS if p else 0 for p in pointers]
        if any(p and p not in text_by_offset for p in recaps):
            raise ValueError('Invalid ending recap pointer')
        reference.write_text(json.dumps(dict(palettes=palettes, recaps=recaps)) + '\n', encoding='utf-8')
    metadata = json.loads(reference.read_text(encoding='utf-8'))
    portraits = get('END_PUT.DAT')

    def palette_at(offset):
        # END 0x224C and 0x5370 send B, R, G to ports AE, AC, AA.
        values = metadata['palettes'][str(offset)]
        return bytes(values[i + channel] * 17 for i in range(0, len(values), 3) for channel in (1, 2, 0))

    for face in {abs(n) - 1 for route in SPEAKERS for n in route}:
        start = face * PORTRAIT_BYTES
        rows = planar_rows(portraits[start:start + PORTRAIT_BYTES], FACE_WIDTH, FACE_HEIGHT, 3)
        (output / f'face-{face}.png').write_bytes(indexed_png(rows, palette_at(special[56])))
    graphics = get('ENDGRP.DAT')
    frames = image_slices(graphics)
    texts = ending['strings']
    for route, (start, stop) in enumerate(DIALOGUE):
        back = BACKDROPS[route]
        animations = []
        frame_ids = [back, *special]
        for spec in (ANIMATIONS[route], AMBIENT[route]):
            if spec:
                first, x, y = spec
                frame_ids.extend(range(first, first + 3))
                animations.append(dict(frames=[first + i for i in (1, 2, 1, 0)], position=[x * 8, y]))
        for frame in frame_ids:
            palette = palette_at(special.get(frame, PALETTES[route]))
            a, b = frames[frame]
            w, _, pixels = decode_frame(graphics[a:b])
            (output / f'end-{route}-{frame}.png').write_bytes(indexed_png(
                [pixels[i:i + w] for i in range(0, len(pixels), w)], palette))
        lines = []
        for r in texts:
            if start <= r['offset'] < stop:
                lines.append(ending_line(r['text']))
        recap = []
        for index in range(len(MEMORIES[route])):
            start = (route * len(MEMORIES[route]) + index) * RECAP_LINES
            pointers = metadata['recaps'][start:start + RECAP_LINES]
            if any(not RECAP[route] <= p < RECAP[route + 1] for p in pointers if p):
                raise ValueError('Recap belongs to another protagonist')
            recap.append([text_by_offset.get(p, '') for p in pointers])
        if len(SPEAKERS[route]) + 1 != len(lines):
            raise ValueError('Unexpected number of ending dialogue cues')
        doc = dict(dialogue=lines, speakers=SPEAKERS[route], recap=recap, backdrop=back, animations=animations, memories=MEMORIES[route])
        (output / f'end-{route}.json').write_bytes((json.dumps(doc, ensure_ascii=False) + '\n').encode('utf-8'))
    if not music:
        return
    tracks = set()
    for bank in BANKS:
        program = convert_bank(get(bank + '.DAT'), bank, message_count(get(bank + '.MES')))
        tracks.update(op['track_id'] for b in program['blocks'] for s in b['subblocks']
                      for op in s['instructions'] if op['op'] == 'play_music')
    tracks.update((0, 1))  # END 0x16E5 and 0xA92.
    score = extract_entry(get('DATA1.LZW'), 8)
    loops = {track: render(score, track, output / f'track-{track}.wav') for track in sorted(tracks)}
    (output / 'music.json').write_text(json.dumps(loops) + '\n', encoding='utf-8')


def prepare(source, output, exe, *, music=True):
    if output.exists():
        raise FileExistsError('Use a new output directory; existing materials are preserved')
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        staging = Path(temp) / 'media'
        staging.mkdir()
        _generate(source, staging, exe, music)
        staging.rename(output)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--output', type=Path, default=ROOT / 'assets/generated/scenarios/media')
    parser.add_argument('--prepare-palettes-from', type=Path)
    args = parser.parse_args()
    prepare(args.source, args.output, args.prepare_palettes_from)
