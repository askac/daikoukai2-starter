"""Extract DATA1 entry 8 and export its voices as JSON and unarranged MIDI."""

import argparse
import hashlib
import json
from pathlib import Path
import struct

from import_materials import ROOT, verified_bytes
from resource_codecs.archives import extract_entry
from scenario_music import CHANNELS, FANFARE, decode_voice, expressive_events
from score_modulation import OPN_CLOCK, PPQ, ScoreClock, tick_clocks

# FMDRV score units, instrument record size and channel layout.
BEND_RANGE = 12
PATCH_SIZE = 39
VOICES = ('FM1', 'FM2', 'FM3', 'SSG')
ENTRY = 8


def vlq(n):
    if not 0 <= n < 1 << 28:
        raise ValueError('Invalid MIDI variable-length quantity')
    data = [n & 127]
    while n >= 128:
        n >>= 7
        data.append(128 | (n & 127))
    return bytes(reversed(data))


def meta(kind, value):
    return bytes((255, kind)) + vlq(len(value)) + value


def midi_track(name, events, end):
    data = bytearray(b'\0' + meta(3, name.encode('ascii')))
    last = 0
    for tick, message in sorted(events, key=lambda item: item[0]):
        data.extend(vlq(tick - last) + message)
        last = tick
    data.extend(vlq(end - last) + meta(47, b''))
    return b'MTrk' + struct.pack('>I', len(data)) + data


def sounding_notes(voice):
    pending = None
    for tick, duration, key, gate, patch in voice['notes']:
        if pending and not (pending[1] > tick and pending[2] == key):
            yield pending[0], min(pending[1], tick), pending[2], pending[3]
            pending = None
        if key is not None:
            pending = (pending[0] if pending else tick, tick + gate, key, patch)
    if pending:
        yield pending[0], min(pending[1], voice['ticks']), pending[2], pending[3]


def pitch_events(voice, channel):
    if not voice['pitch_bends']:
        return []
    # MIDI RPN 0,0 sets the channel bend range in semitones, then deselect it.
    events = [(0, bytes((0xb0 | channel, cc, value))) for cc, value in
              ((101, 0), (100, 0), (6, BEND_RANGE), (38, 0), (101, 127), (100, 127))]
    for tick, delta in voice['pitch_bends']:
        value = min(16383, max(0, 8192 + round(delta * 8192 / BEND_RANGE)))
        events.append((tick, bytes((0xe0 | channel, value & 127, value >> 7))))
    return events


def midi(song, instruments=None):
    # Preserve the unassigned export unless the caller supplies GM programs
    # and attack velocities. The original instrument pointers are metadata.
    tempo = [(tick, meta(81, round(60000000 / bpm).to_bytes(3, 'big'))) for tick, bpm in song['tempo']]
    tracks = [midi_track('Tempo', tempo, song['ticks'])]
    for ch, voice in enumerate(song['voices']):
        events = pitch_events(voice, ch)
        velocity = 80
        if instruments is not None:
            program, velocity = instruments[voice['name']]
            events.append((0, bytes((0xc0 | ch, program))))
        if voice['loop'] is not None:
            events.append((voice['loop'], meta(6, b'Loop')))
        for tick, patch in voice['patches']:
            events.append((tick, meta(1, f'Patch 0x{patch:04X}'.encode('ascii'))))
        for tick, end, key, _ in sounding_notes(voice):
            events.append((tick, bytes((144 + ch, key, velocity))))
            events.append((end, bytes((128 + ch, key, 0))))
        tracks.append(midi_track(voice['name'], events, voice['ticks']))
    return b'MThd' + struct.pack('>IHHH', 6, 1, len(tracks), PPQ) + b''.join(tracks)


def voice_data(score, start, stop, ch, index, patches, tempo, decoded):
    events, ticks, loop = decoded
    if score[stop - 1] != 0xff:
        raise ValueError('Unexpected voice boundary')
    changes, volumes, notes = [], [], []
    current = None
    for tick, kind, value in events:
        if kind == 'patch':
            current = patches[value]
            changes.append((tick, current))
        elif kind == 'volume':
            volumes.append((tick, value))
        elif kind == 'note':
            pitch, gate = value
            # FM FNUM 617 at block 0 is C0. SSG period 3821 is C1.
            key = (24 if ch == 3 else 12) + max(0, min(pitch, 95))
            notes.append([tick, None, key if gate else None, gate, current])
    for n, following in zip(notes, notes[1:] + [[ticks]]):
        n[1] = following[0] - n[0]
    clock = ScoreClock(tempo)
    bends = {}
    last = 0
    for when, kind, value in expressive_events(events, ticks, tempo, ch == 3):
        if kind in ('bend', 'note', 'legato', 'rest', 'off'):
            delta = round(value[1], 5) if kind == 'bend' else 0
            if delta != last:
                bends[round(clock.tick(when))] = last = delta
    if last:
        bends[ticks] = 0
    slides = [(t, *v) for t, k, v in events if k == 'slide']
    return dict(name=VOICES[ch], offset=start, size=stop - start, ticks=ticks,
                slides=slides, pitch_bends=list(bends.items()),
                loop=None if index == FANFARE else loop, patches=changes, volumes=volumes, notes=notes)


def export(source, output):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    archive = next(row for row in manifest['files'] if row['name'] == 'DATA1.LZW')
    score = extract_entry(verified_bytes(source / 'files' / archive['name'], archive), ENTRY)
    starts = {}
    for index in range(FANFARE + 1):
        base = index * CHANNELS.size
        for ch, delta in enumerate(CHANNELS.unpack_from(score, base)):
            if delta:
                starts[index, ch] = base + delta
    positions = list(starts.values())
    table = (FANFARE + 1) * CHANNELS.size
    if positions != sorted(set(positions)) or positions[-1] >= len(score) or (positions[0] - table) % PATCH_SIZE:
        raise ValueError('Unsupported DATA1 music layout')
    ends = dict(zip(positions, positions[1:] + [len(score)]))
    patches = {score[p:p + PATCH_SIZE]: p for p in range(table, positions[0], PATCH_SIZE)}
    if len(patches) * PATCH_SIZE != positions[0] - table:
        raise ValueError('Ambiguous patch identity')
    output.mkdir(parents=True, exist_ok=True)
    (output / 'DATA1-0008.bin').write_bytes(score)
    info = dict(archive=archive['name'], entry=ENTRY, sha256=hashlib.sha256(score).hexdigest(),
                ppq=PPQ, patches={addr: patch.hex() for patch, addr in patches.items()},
                note_fields=['tick', 'duration', 'midi_key_or_null', 'gate', 'patch_offset'], songs=[])
    for index in range(FANFARE + 1):
        tempo = {0: 120}
        decoded = {}
        for ch in range(len(VOICES)):
            if (index, ch) in starts:
                decoded[ch] = decode_voice(score, starts[index, ch])
                tempo.update((t, v) for t, k, v in decoded[ch][0] if k == 'tempo')
        voices = [voice_data(score, pos, ends[pos], ch, index, patches, tempo, decoded[ch])
                  for ch in decoded for pos in (starts[index, ch],)]
        playback = [(t, 60 * OPN_CLOCK / (PPQ * tick_clocks(bpm))) for t, bpm in sorted(tempo.items())]
        song = dict(id=index, voices=voices, nominal_tempo=sorted(tempo.items()),
                    tempo=playback, ticks=max(v['ticks'] for v in voices))
        info['songs'].append(song)
        (output / f'track-{index}.mid').write_bytes(midi(song))
    (output / 'scores.json').write_text(json.dumps(info, separators=(',', ':')) + '\n', encoding='utf-8')
    print(f"{len(info['songs'])} songs, {len(starts)} voices, {len(patches)} patches, {len(score)} bytes")


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--output', type=Path, default=ROOT / 'build/audio/scores')
    args = parser.parse_args()
    export(args.source, args.output)
