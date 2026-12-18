"""Export the original score bank to YM2203 VGM and game-ready WAV files."""

import argparse
from array import array
from concurrent.futures import ThreadPoolExecutor
import json
import math
from pathlib import Path
import struct
import subprocess
import tempfile
import wave

from audit_music import audit_track
from export_scores import ENTRY
from import_materials import ROOT, load_text, verified_bytes
from resource_codecs.archives import extract_entry
from scenario_music import FANFARE, SAMPLE_RATE, SSG_PERIODS, compile_score, opn_stream, voice_boundaries

# MAIN 0x3ACB4, consecutive 39-byte driver patches. Note arguments from
# 0x10AD4, 0x11492, 0x1621A, 0xC9B5, 0x352C6, 0x38DAD and 0x20017.
EFFECT_NOTES = (12, 65, 65, 72, 72, 27, 90, 77)
PATCH_SIZE = 39
# Approximate release times in ms for one-shot playback.
EFFECT_DURATION = (500, 250, 230, 160, 900, 100, 250, 240)


def effects_bank(source, original):
    snapshot = source / 'reference/effects.bin'
    size = len(EFFECT_NOTES) * PATCH_SIZE
    if original:
        manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
        data = load_text(source, manifest)
        main = next(row for row in data['executables'] if row['file'] == 'MAIN.EXE')
        bank = verified_bytes(original, main)[0x3acb4:0x3acb4 + size]
        snapshot.parent.mkdir(parents=True, exist_ok=True)
        snapshot.write_bytes(bank)
    if not snapshot.exists():
        return b''
    bank = snapshot.read_bytes()
    if len(bank) != size:
        raise ValueError('Invalid effect table')
    return bank


def effect(bank, index):
    patch = bank[index * PATCH_SIZE:(index + 1) * PATCH_SIZE]
    note = EFFECT_NOTES[index] + struct.unpack_from('b', patch, PATCH_SIZE - 1)[0]
    octave, semitone = divmod(max(0, min(note, 95)), 12)
    period = SSG_PERIODS[semitone] >> octave
    mixer = 0x3f ^ ((patch[1] & 1) << 3) ^ (patch[6] & 1)
    events = bytearray()
    for reg, value in ((0, period & 255), (1, period >> 8), (6, patch[0]), (7, mixer),
                       (11, patch[3]), (12, patch[4]), (13, patch[5]), (8, patch[2])):
        events.extend((0x55, reg, value))
    frames = SAMPLE_RATE * EFFECT_DURATION[index] // 1000
    events.extend(struct.pack('<BHB', 0x61, frames, 0x66))
    return opn_stream(events, frames), frames


def render_stream(renderer, path, *options):
    # The renderer only needs an ASCII leaf name, even for a Unicode user profile.
    return subprocess.run([renderer.resolve(), path.name, *options], cwd=path.parent,
                          creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0),
                          stdout=subprocess.PIPE, check=True).stdout


def render(renderer, target, stream, frames, loop=None):
    vgm = target.with_suffix('.vgm')
    vgm.write_bytes(stream)
    pcm = bytearray(render_stream(renderer, vgm))
    write_pcm(target, pcm, frames, loop)


def write_pcm(target, pcm, frames, loop):
    if len(pcm) != frames * 2:
        raise ValueError(f'Unexpected render length for {target.name}')
    # Taper discontinuities without shifting the loop or adding silence.
    attack = SAMPLE_RATE * 2 // 1000
    release = attack if loop is not None else SAMPLE_RATE * 40 // 1000
    for edge, step, length in [(0, 1, attack), (frames - 1, -1, release)] + (
            [(loop - 1, -1, attack), (loop, 1, attack)] if loop else []):
        for i in range(length):
            offset = (edge + step * i) * 2
            sample = struct.unpack_from('<h', pcm, offset)[0]
            struct.pack_into('<h', pcm, offset, round(sample * i / length))
    with wave.open(str(target), 'wb') as wav:
        wav.setparams((1, 2, SAMPLE_RATE, 0, 'NONE', 'not compressed'))
        wav.writeframes(pcm)


def render_voices(renderer, stage, score, track, bounds):
    # A VGM has only one loop marker. Give independent WAVs a shared gain
    # with headroom even when their individual loop periods drift apart.
    stems = []
    for channel, (_, end) in enumerate(bounds):
        stream, frames, _ = compile_score(score, track, opn=True, solo=channel)
        temp = stage / f'solo-{track}.vgm'
        temp.write_bytes(stream)
        raw = render_stream(renderer, temp, '--split')
        temp.unlink()
        pairs = array('f', raw)
        if len(pairs) != frames * 2:
            raise ValueError('Invalid solo render')
        stems.append(pairs[int(channel == 3):end * 2:2])
    with wave.open(str(stage / f'track-{track}.wav')) as reference:
        mix = array('h', reference.readframes(reference.getnframes()))
    energy = sum(sum(x * x for x in stem) for stem in stems)
    gain = min(0.85 * 32767 / sum(max(map(abs, stem)) for stem in stems),
               math.sqrt(sum(x * x for x in mix) / energy))
    for channel, (samples, (loop, end)) in enumerate(zip(stems, bounds)):
        pcm = bytearray(array('h', (round(x * gain) for x in samples)))
        write_pcm(stage / f'voice-{track}-{channel}.wav', pcm, end, loop)


def prepare(source, renderer, output, original):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    archive = next(row for row in manifest['files'] if row['name'] == 'DATA1.LZW')
    score = extract_entry(verified_bytes(source / 'files' / archive['name'], archive), ENTRY)
    bank = effects_bank(source, original)
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output) as folder:
        stage = Path(folder)

        def song(track):
            stream, frames, loop = compile_score(score, track, opn=True)
            for row in audit_track(score, track, stream):
                if row['issues']:
                    raise ValueError(f"Track {track} {row['voice']} key mismatch: {row['issues'][0]}")
            render(renderer, stage / f'track-{track}.wav', stream, frames, loop)
            return track, loop

        # DATA1 entry 8 has contiguous headers through the victory fanfare.
        with ThreadPoolExecutor(max_workers=4) as pool:
            loops = dict(pool.map(song, range(FANFARE + 1)))
        separate = {}
        for track in loops:
            bounds = voice_boundaries(score, track)
            if track != FANFARE and len(set(bounds)) > 1:
                render_voices(renderer, stage, score, track, bounds)
                separate[track] = [loop for loop, end in bounds]
        (stage / 'voice-loops.json').write_text(json.dumps(separate) + '\n', encoding='utf-8')
        for i in range(len(bank) // PATCH_SIZE):
            render(renderer, stage / f'effect-{i}.wav', *effect(bank, i))
        for path in stage.iterdir():
            path.replace(output / path.name)
        index = stage / 'music.json'
        index.write_text(json.dumps(loops) + '\n', encoding='utf-8')
        index.replace(output / index.name)
        print(f'Rendered {len(loops)} tracks and {len(bank) // PATCH_SIZE} effects at {SAMPLE_RATE} Hz', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--output', type=Path, default=ROOT / 'assets/generated/audio')
    parser.add_argument('--renderer', type=Path, default=ROOT / 'build/audio/ym2203-render')
    parser.add_argument('--prepare-effects-from', type=Path)
    args = parser.parse_args()
    prepare(args.source, args.renderer.resolve(), args.output, args.prepare_effects_from)
