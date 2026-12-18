"""Install full-length local arrangements alongside the native music."""

import argparse
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import wave

import numpy as np

from audition_rhythm import PHRASES, game_mix, preview as rhythm
from audition_scores import CLARINET, FLUTE, PIZZICATO, PRESETS, audio, preview as chamber_music, save, synthesize
from export_scores import ROOT, VOICES, export, midi
from import_audio import write_pcm
from scenario_music import FANFARE, SAMPLE_RATE
from score_modulation import OPN_CLOCK, PPQ, ScoreClock

# The title menu (DATA1 cue 3) has no SSG. Give the three FM lines a
# separate chamber arrangement, with a lighter reply under the flute.
MENU_TRACK = 3
MENU_PARTS = {'FM1': (FLUTE, 90), 'FM2': (CLARINET, 62), 'FM3': (PIZZICATO, 82)}


def frame_count(path):
    with wave.open(str(path)) as wav:
        if (wav.getnchannels(), wav.getsampwidth(), wav.getframerate()) != (1, 2, SAMPLE_RATE):
            raise ValueError(f'Unexpected format for {path}')
        return wav.getnframes()


def install_parts(native, chamber, stage, track, mix, starts):
    # The solo audition has its own normalization. Recover the two gains
    # against the approved mix while retaining each FM voice's loop period.
    if len(starts) != len(VOICES):
        raise ValueError(f'Invalid voice layout for {track}')
    names = [f'voice-{track}-{i}.wav' for i in range(len(starts))]
    parts = [audio(native / name) for name in names]
    ssg = VOICES.index('SSG')
    parts[ssg] = audio(chamber / f'sample-{track}.wav')
    if len(parts[ssg]) != frame_count(native / names[ssg]) or len(parts[ssg]) != len(mix):
        raise ValueError(f'Invalid SSG length for {track}')
    fm = np.zeros_like(mix)
    for i, part in enumerate(parts):
        if i != ssg:
            fm[:len(part)] += part
    layers = np.column_stack((fm, parts[ssg]))
    gains = np.linalg.lstsq(layers, mix, rcond=None)[0]
    if not np.all(gains > 0) or not np.corrcoef(layers @ gains, mix)[0, 1] > 0.999:
        raise ValueError(f'Unmatched audition and native voices for {track}')
    for i, part in enumerate(parts):
        part *= gains[int(i == ssg)]
    # Bound the sum even when the independent loops drift out of phase.
    scale = min(1.0, 0.85 * 32767 / sum(np.max(np.abs(p)) for p in parts))
    for name, part, start in zip(names, parts, starts):
        write_pcm(stage / name, bytearray(np.rint(part * scale).astype('<i2')), len(part), start)


def menu_mix(directory, soundfont, frames, loop):
    scores = json.loads((directory / 'scores/scores.json').read_bytes())
    song = scores['songs'][MENU_TRACK]
    voices = song['voices']
    if (scores['ppq'] != PPQ or song['id'] != MENU_TRACK or [v['name'] for v in voices] != list(MENU_PARTS)
            or any(v['loop'] is None or v['loop'] != voices[0]['loop'] or v['ticks'] != song['ticks'] for v in voices)):
        raise ValueError('Unsupported title menu score')
    clock = ScoreClock(dict(song['nominal_tempo']))
    bounds = [round(clock.at(tick) * SAMPLE_RATE / OPN_CLOCK) for tick in (voices[0]['loop'], song['ticks'])]
    if bounds != [loop, frames]:
        raise ValueError('Title menu timing does not match native audio')
    with tempfile.TemporaryDirectory() as tmp:
        stem = Path(tmp) / 'menu'
        samples = synthesize(stem, midi(song, MENU_PARTS), soundfont)
        if len(samples) < frames:
            raise ValueError('Incomplete title menu arrangement')
        # Discard the synthesizer tail so switching versions keeps the same clock.
        save(stem.with_suffix('.wav'), samples[:frames])
        return audio(stem.with_suffix('.wav'))


def prepare(native, directory, soundfont=None):
    loops = json.loads((native / 'music.json').read_text())
    separate = json.loads((native / 'voice-loops.json').read_text())
    chamber = directory / 'chamber'
    output = native / 'modern'
    with tempfile.TemporaryDirectory(dir=native) as tmp:
        stage = Path(tmp)
        tracks = list(PRESETS)
        if soundfont:
            tracks.append(MENU_TRACK)
        for track in tracks:
            name = f'track-{track}.wav'
            frames = frame_count(native / name)
            if track == MENU_TRACK:
                mix = menu_mix(directory, soundfont, frames, loops[str(track)])
            elif track in PHRASES:
                mix = audio(directory / 'rhythm' / game_mix(track))
            else:
                mix = audio(chamber / name)
            if len(mix) != frames or not np.any(mix):
                raise ValueError(f'Incomplete or empty mix for {track}')
            if str(track) in separate:
                install_parts(native, chamber, stage, track, mix, separate[str(track)])
            else:
                loop = None if track == FANFARE else loops[str(track)]
                write_pcm(stage / name, bytearray(mix.astype('<i2')), len(mix), loop)
        output.mkdir(exist_ok=True)
        for path in stage.iterdir():
            path.replace(output / path.name)
    print(f'Installed {len(tracks)} arrangements, including {len(PHRASES)} rhythm mixes')


def render(source, native, renderer, soundfont):
    """Use the player's own scores and native stems without building the audition pages."""
    with tempfile.TemporaryDirectory() as tmp:
        args = SimpleNamespace(directory=Path(tmp), native=native, renderer=renderer, soundfont=soundfont)
        export(source, args.directory / 'scores')
        chamber_music(args, game_tracks=PRESETS.keys() - PHRASES.keys())
        rhythm(args, game_only=True)
        prepare(native, args.directory, soundfont)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--native', type=Path, default=ROOT / 'assets/generated/audio')
    parser.add_argument('--directory', type=Path, default=ROOT / 'build/audio')
    parser.add_argument('--soundfont', type=Path, help='Also arrange the title menu with a General MIDI SoundFont')
    args = parser.parse_args()
    prepare(args.native, args.directory, args.soundfont)
