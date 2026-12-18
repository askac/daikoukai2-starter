"""Compare DATA1 note gates with the FM key transitions in exported YM2203 VGM."""

import argparse
from collections import Counter
import json
from pathlib import Path
import struct

from export_scores import ENTRY
from import_materials import ROOT, verified_bytes
from resource_codecs.archives import extract_entry
from scenario_music import CHANNELS, FANFARE, SAMPLE_RATE, decode_voice
from score_modulation import OPN_CLOCK, ScoreClock


def key_writes(stream):
    # Only the subset produced by scenario_music.opn_stream is supported.
    def u32(offset):
        return struct.unpack_from('<I', stream, offset)[0]

    if (stream[:4] != b'Vgm ' or u32(4) + 4 != len(stream) or
            u32(8) != 0x151 or u32(0x44) != OPN_CLOCK):
        raise ValueError('Invalid YM2203 VGM header')
    pos = 0x34 + u32(0x34)
    writes = [[], [], []]
    frame = 0
    while pos < len(stream):
        if stream[pos] == 0x66:
            if pos + 1 != len(stream) or frame != u32(0x18):
                raise ValueError('Invalid VGM duration or trailing commands')
            return frame, writes
        op, reg, value = struct.unpack_from('BBB', stream, pos)
        pos += 3
        if op == 0x61:
            frame += reg | (value << 8)
        elif op == 0x55:
            if reg == 0x28:
                channel = value & 15
                if channel >= len(writes):
                    raise ValueError('Invalid FM channel')
                writes[channel].append((frame, bool(value >> 4)))
        else:
            raise ValueError(f'Unexpected VGM command {op:#x}')
    raise ValueError('Missing VGM end')


def expected_keys(events, stop, frame_at):
    # Independently derive sounding intervals from the score. A gate
    # strictly longer than the step replaces the release without key-on.
    keys = []
    release = None
    joined = 0
    for tick, kind, value in events:
        if kind != 'note':
            continue
        gate = value[1]
        if release is not None and (release <= tick or not gate):
            keys.append((frame_at(min(release, tick)) - int(bool(gate) and release == tick), False))
            release = None
        if gate:
            if release is None:
                keys.append((frame_at(tick), True))
            else:
                joined += 1
            release = tick + gate
    if release is not None and release <= stop:
        keys.append((frame_at(release), False))
    return keys, joined


def check_voice(expected, writes):
    # ymfm samples the last live key mask. Redundant key-off during rests
    # is harmless. A release followed by an attack in one frame is not.
    effective = []
    held = False
    issues = []
    for frame, on in writes:
        if on and held:
            issues.append((frame, 'key_on_while_held'))
        if on == held:
            continue
        if effective and effective[-1][0] == frame:
            issues.append((frame, 'collapsed_release' if on else 'collapsed_attack'))
        effective.append((frame, on))
        held = on
    want, actual = Counter(expected), Counter(effective)
    for kind, diff in [('missing', want - actual), ('unexpected', actual - want)]:
        for frame, on in diff.elements():
            # The off at the collapsed attack already identifies the cause.
            if not on and (frame + int(kind == 'missing'), 'collapsed_release') in issues:
                continue
            issues.append((frame, kind + ('_attack' if on else '_release')))
    return sorted(issues)


def audit_track(score, track, stream):
    frames, writes = key_writes(stream)
    base = track * CHANNELS.size
    voices = [decode_voice(score, base + offset) for offset in CHANNELS.unpack_from(score, base) if offset]
    tempos = {0: 120}
    for events, _, _ in voices:
        tempos.update((t, v) for t, k, v in events if k == 'tempo')
    clock = ScoreClock(tempos)

    def frame_at(tick):
        return round(clock.at(tick) * SAMPLE_RATE / OPN_CLOCK)

    if frames != frame_at(max(stop for _, stop, _ in voices)):
        raise ValueError(f'Track {track} length differs from DATA1')
    results = []
    for ch, channel in enumerate(writes):
        events, stop, _ = voices[ch]
        expected, joined = expected_keys(events, stop, frame_at)
        issues = [dict(frame=f, seconds=round(f / SAMPLE_RATE, 6), tick=round(clock.tick(f * OPN_CLOCK / SAMPLE_RATE)),
                       kind=k) for f, k in check_voice(expected, channel)]
        results.append(dict(track=track, voice=f'FM{ch + 1}', attacks=sum(on for _, on in expected),
                            joined=joined, issues=issues))
    return results


def audit(source, directory):
    manifest = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    archive = next(row for row in manifest['files'] if row['name'] == 'DATA1.LZW')
    score = extract_entry(verified_bytes(source / 'files' / archive['name'], archive), ENTRY)
    rows = []
    for i in range(FANFARE + 1):
        rows.extend(audit_track(score, i, (directory / f'track-{i}.vgm').read_bytes()))
    counts = Counter(issue['kind'] for row in rows for issue in row['issues'])
    return dict(tracks=FANFARE + 1, voices=len(rows), attacks=sum(r['attacks'] for r in rows),
                joined=sum(r['joined'] for r in rows), affected=sorted({r['track'] for r in rows if r['issues']}),
                issues=counts, channels=rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--directory', type=Path, default=ROOT / 'assets/generated/audio')
    parser.add_argument('--report', type=Path, default=ROOT / 'build/audio/fm-gates.json')
    args = parser.parse_args()
    report = audit(args.source, args.directory)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({k: v for k, v in report.items() if k != 'channels'}))
    raise SystemExit(int(bool(report['issues'])))
