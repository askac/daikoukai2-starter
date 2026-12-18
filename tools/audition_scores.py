"""Build a local sample-instrument audition of the exported SSG part only."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import wave

import numpy as np

from export_scores import ROOT, meta, midi_track, pitch_events, sounding_notes
from import_audio import render_stream
from scenario_music import SAMPLE_RATE

# Zero-based General MIDI presets for this listening experiment. The original
# score only supplies chip patch offsets, not acoustic instrument identities.
FLUTE, CLARINET, NYLON, PIZZICATO, HARP = 73, 71, 24, 45, 46
OBOE, PAN_FLUTE, HORN, CELLO = 68, 75, 60, 42
WIND_PRESETS = {FLUTE, CLARINET, OBOE, PAN_FLUTE, HORN}
PLUCKED_PRESETS = {NYLON, PIZZICATO, HARP}
PHRASE_CEILING_DB = -2.0  # RMS relative to the three FM voices together.
PRESETS = {0: FLUTE, 1: NYLON, 2: CLARINET, 4: FLUTE, 5: PIZZICATO, 6: PIZZICATO,
           7: FLUTE, 9: CLARINET, 10: NYLON, 11: PIZZICATO, 12: OBOE, 13: CELLO,
           14: HARP, 16: PIZZICATO, 19: NYLON, 20: CLARINET, 21: HORN}
# Phrase entries in original DATA1 ticks. Preserve the pitch and rhythmic
# contour, including the title coda and the two short replies in track 5.
PHRASES = {
    0: {4704: HARP},
    2: {5952: FLUTE, 8268: NYLON, 10380: CLARINET},
    5: {984: FLUTE, 1848: PIZZICATO, 2520: FLUTE},
    7: {2496: PIZZICATO, 3072: FLUTE, 3648: PIZZICATO, 4080: FLUTE, 4752: HARP},
    13: {2880: PAN_FLUTE},
    16: {2352: HORN},
}


def arrange(song, voice, ppq, rhythm=None):
    preset = PRESETS[song['id']]
    phrases = PHRASES.get(song['id'], {})
    volumes = dict(voice['volumes'])
    events, changes = pitch_events(voice, 0), []
    program = None
    attacks = set()
    for tick, end, key, patch in sounding_notes(voice):
        attacks.add(tick)
        preset = phrases.get(tick, preset)
        in_phrase = rhythm is not None and tick in rhythm
        instrument = PIZZICATO if in_phrase else preset
        if program != instrument:
            events.append((tick, bytes((0xc0, instrument))))
            changes.append((tick, instrument))
            program = instrument
        level = max((t for t in volumes if t <= tick), default=None)
        velocity = 80 + (volumes.get(level, 9) - 9) * 7
        channel = 0
        if in_phrase:
            if rhythm[tick] is not None:
                channel, key = 9, rhythm[tick]
                velocity -= 16 if tick % ppq else 10
            else:
                velocity += 5 if tick % ppq == 0 else -5
        events.append((tick, bytes((0x90 | channel, key, max(24, min(112, velocity))))))
        events.append((end, bytes((0x80 | channel, key, 0))))
    if not phrases.keys() <= attacks or (rhythm and not rhythm.keys() <= attacks):
        raise ValueError('Arrangement change is not at a note attack')
    tempo = [(tick, meta(81, round(60000000 / bpm).to_bytes(3, 'big'))) for tick, bpm in song['tempo']]
    header = bytes.fromhex('4d5468640000000600000001') + ppq.to_bytes(2, 'big')
    return header + midi_track('SSG audition', tempo + events, song['ticks']), changes


def audio(path):
    with wave.open(str(path)) as w:
        if w.getsampwidth() != 2 or w.getframerate() != SAMPLE_RATE:
            raise ValueError('Unsupported audio format')
        return np.frombuffer(w.readframes(w.getnframes()), '<i2').reshape(-1, w.getnchannels()).mean(axis=1)


def synthesize(stem, midi, soundfont):
    stem.with_suffix('.mid').write_bytes(midi)
    # FluidSynth writes many small buffers. Keep them on the system temp drive.
    with tempfile.TemporaryDirectory() as tmp, stem.with_suffix('.log').open('w') as log:
        sample = Path(tmp) / 'part.wav'
        subprocess.run(['fluidsynth', '-ni', '-q', '-C', 'no', '-R', 'no', '-r', str(SAMPLE_RATE),
                        '-F', sample, soundfont, stem.with_suffix('.mid')], check=True,
                       env=dict(os.environ, OMP_NUM_THREADS='1'), timeout=120, stderr=log,
                       creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0))
        return audio(sample)


def balance_intro(song, voice, ppq, changes, square, instrument):
    # The title has a single tempo. Match the change in energy from the last
    # flute phrase to the harp, independently of the two sampled presets.
    [(start, bpm)] = song['tempo']
    handoff, preset = changes[-1]
    if start != 0 or preset != HARP:
        raise ValueError('Unexpected title arrangement')
    frames = SAMPLE_RATE * 60 / (ppq * bpm)
    previous = max(t for t, _ in voice['volumes'] if t < handoff)
    left, right = round(previous * frames), round(handoff * frames)
    # Give the final pluck a short release before playback returns to the flute.
    release = round(voice['notes'][-1][3] * frames / 2)
    instrument[-release:] *= np.cos(np.linspace(0, np.pi / 2, release)) ** 2

    def contrast(signal):
        return np.mean(signal[right:] ** 2) / np.mean(signal[left:right] ** 2)

    gain = np.sqrt(contrast(square) / contrast(instrument))
    ramp = round(frames)
    instrument[right-ramp:right] *= np.linspace(1, gain, ramp)
    instrument[right:] *= gain


def sustained_plucks(section, fm):
    # Require a majority of complete one-second windows above FM. Leave
    # brief accents intact even if a loud attack raises the overall RMS.
    count = len(section) // SAMPLE_RATE
    if count < 2:
        return False

    def power(signal):
        return np.mean(signal[:count * SAMPLE_RATE].reshape(count, SAMPLE_RATE) ** 2, axis=1)

    reference = power(fm)
    return np.count_nonzero((reference > 0) & (power(section) > reference)) * 2 > count


def trim_phrases(song, voice, ppq, changes, fm, instrument):
    """Attenuate prominent phrases after matching the original SSG level."""
    programs = dict(changes)
    # All current SSG arrangements have one tempo. Keep a single gain for
    # held notes even if the score changes volume in the middle of a tie.
    [(_, bpm)] = song['tempo']
    frames = SAMPLE_RATE * 60 / (ppq * bpm)
    notes = list(sounding_notes(voice))
    breaks = {t for t, _ in voice['volumes'] if not any(a < t < b for a, b, *_ in notes)}
    boundaries = sorted(breaks | programs.keys() | {voice['ticks']})
    preset = None
    previous = 1.0
    for start, end in zip(boundaries, boundaries[1:]):
        preset = programs.get(start, preset)
        group = PLUCKED_PRESETS if preset in PLUCKED_PRESETS else WIND_PRESETS
        if preset not in group:
            continue
        a, b = round(start * frames), round(end * frames)
        section = instrument[a:b]
        level = np.sqrt(np.mean(section ** 2))
        reference = np.sqrt(np.mean(fm[a:b] ** 2))
        limit = reference * 10 ** (PHRASE_CEILING_DB / 20)
        gain = limit / level if 0 < limit < level else 1.0
        if preset in PLUCKED_PRESETS and (level <= reference or not sustained_plucks(section, fm[a:b])):
            gain = 1.0
        # Join adjacent phrases directly, returning to unity only when
        # changing to another instrument family.
        following = gain if programs.get(end, preset) in group else 1.0
        fade = min(round(frames), len(section) // 2)
        section[:fade] *= np.linspace(previous, gain, fade)
        section[fade:len(section)-fade] *= gain
        section[len(section)-fade:] *= np.linspace(gain, following, fade)
        previous = following


def measure(path):
    log = subprocess.run(['ffmpeg', '-nostats', '-i', str(path), '-af', 'ebur128=peak=true',
                          '-f', 'null', '-'], capture_output=True, check=True, encoding='utf-8',
                         errors='replace', creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0)).stderr
    loudness = float(re.findall(r'I:\s+([-\d.]+) LUFS', log)[-1])
    peak = float(re.findall(r'Peak:\s+([-\d.]+) dBFS', log)[-1])
    return loudness, peak


def save(path, signal):
    def write(gain):
        with wave.open(str(path), 'wb') as w:
            w.setparams((1, 2, SAMPLE_RATE, 0, 'NONE', 'not compressed'))
            w.writeframes(np.rint(signal * gain).astype('<i2').tobytes())

    peak = np.max(np.abs(signal))
    if not np.isfinite(peak) or peak <= 0:
        raise ValueError(f'Invalid or silent input: {path}')
    gain = 24000 / peak
    write(gain)
    loudness, peak = measure(path)
    write(gain * 10 ** (min(0, -21 - loudness, -2 - peak) / 20))
    loudness, peak = measure(path)
    if peak >= 0 or loudness <= -60:
        raise ValueError(f'Silent or clipping output: {path}')
    return loudness


def write_page(directory, native):
    output = directory / 'scores'
    scores = (output / 'scores.json').read_text(encoding='utf-8')
    songs = json.loads(scores)['songs']
    with ThreadPoolExecutor(max_workers=3) as pool:
        levels = list(pool.map(lambda s: measure(native / f"track-{s['id']}.wav")[0], songs))
    template = Path(__file__).with_name('score_audition.html').read_text(encoding='utf-8')
    page = template.replace('/*SCORES*/', scores).replace('/*LEVELS*/', json.dumps(levels))
    page = page.replace('NATIVE_PATH', Path(os.path.relpath(native, output)).as_posix())
    (output / 'index.html').write_text(page, encoding='utf-8')


def preview(args, *, game_tracks=None):
    scores = json.loads((args.directory / 'scores/scores.json').read_text())
    loops = json.loads((args.native / 'music.json').read_text())
    separate = json.loads((args.native / 'voice-loops.json').read_text()) if game_tracks is not None else {}
    target = args.directory / 'chamber'
    target.mkdir(parents=True, exist_ok=True)

    def render(song):
        index = song['id']
        if game_tracks is not None and index not in game_tracks:
            return None
        voice = next((v for v in song['voices'] if v['name'] == 'SSG'), None)
        if not voice:
            return None
        stem = target / f'track-{index}'
        midi, changes = arrange(song, voice, scores['ppq'])
        instrument = synthesize(stem, midi, args.soundfont)
        source = args.native / f'track-{index}.vgm'
        pcm = render_stream(args.renderer, source, '--split')
        fm, square = np.frombuffer(pcm, dtype=np.float32).reshape(-1, 2).T
        instrument = instrument[:len(fm)]
        reference = audio(source.with_suffix('.wav'))
        if len(reference) != len(fm) or len(instrument) != len(fm):
            raise ValueError('Frame count mismatch')
        # Match the source release taper and verify that the stems really do
        # reconstruct the current game mix before substituting the SSG part.
        edge = SAMPLE_RATE * 2 // 1000
        ramp = np.arange(edge) / edge
        taper = np.ones(len(fm))
        taper[:edge] = ramp
        taper[-edge:] = ramp[::-1]
        loop = loops[str(index)]
        if loop:
            taper[loop-edge:loop] = ramp[::-1]
            taper[loop:loop+edge] = ramp
        baseline = (fm + square) * taper
        if np.corrcoef(baseline, reference)[0, 1] < 0.99999:
            raise ValueError(f'Stem mismatch for {index}')
        if index == 0:
            balance_intro(song, voice, scores['ppq'], changes, square, instrument)
        instrument *= np.sqrt(np.mean(square ** 2) / np.mean(instrument ** 2))
        trim_phrases(song, voice, scores['ppq'], changes, fm, instrument)
        level = save(stem.with_suffix('.wav'), (fm + instrument) * taper)
        if game_tracks is not None:
            if str(index) in separate:
                save(target / f'sample-{index}.wav', instrument * taper)
            return None
        levels = [level,
                  save(target / f'square-{index}.wav', square * taper),
                  save(target / f'sample-{index}.wav', instrument * taper)]
        print(f'Track {index}: {changes} {levels}', flush=True)
        return dict(changes=changes, levels=levels)

    with ThreadPoolExecutor(max_workers=3) as pool:
        results = list(pool.map(render, scores['songs']))
    if game_tracks is not None:
        return
    (target / 'mixes.js').write_text('const mixes=' + json.dumps(results) + ';\n')
    write_page(args.directory, args.native)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, default=ROOT / 'build/audio')
    parser.add_argument('--native', type=Path, default=ROOT / 'assets/generated/audio')
    parser.add_argument('--renderer', type=Path, default=ROOT / 'build/audio/ym2203-preview')
    parser.add_argument('--soundfont', type=Path, default=Path('/usr/share/sounds/sf2/FluidR3_GM.sf2'))
    preview(parser.parse_args())
