"""Compare pizzicato and percussion on selected rhythmic SSG phrases."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path

import numpy as np

from audition_scores import arrange, balance_intro, save, synthesize, trim_phrases
from export_scores import ROOT, sounding_notes
from import_audio import render_stream
from scenario_music import SAMPLE_RATE

# DATA1 phrase boundaries, in ticks. None means the end of the cue.
PHRASES = {6: (0, None), 11: (0, None), 0: (3072, 4416), 1: (0, 1296), 7: (4752, None)}
# General MIDI percussion keys on channel 10.
SIDE_STICK, SNARE, TAMBOURINE, HIGH_CONGA, LOW_CONGA, MARACAS = 37, 38, 54, 63, 64, 70


def split_phrase(song, voice, ppq):
    index = song['id']
    start, stop = PHRASES[index]
    stop = stop or voice['ticks']
    notes = [n for n in sounding_notes(voice) if start <= n[0] < stop]
    if not notes or any(start <= t < stop for t, *_ in voice['slides']):
        raise ValueError('Expected a rhythmic phrase without pitch slides')
    result = []
    run = 0
    for i, (t, end, key, _) in enumerate(notes):
        repeated = i > 0 and key == notes[i-1][2] and t - notes[i-1][0] <= ppq
        run = run + 1 if repeated else 0
        phase = t % ppq
        short = (end - t) * 4 <= ppq
        drum = None
        if repeated and short:
            if index == 6 and phase and i + 1 < len(notes):
                # The three subdivisions lead into a pitched downbeat.
                if (notes[i+1][0] - t) * 6 == ppq and notes[i+1][2] == key:
                    drum = SNARE
            elif index == 11:
                drum = HIGH_CONGA if phase else LOW_CONGA
            elif index == 7 and phase * 2 == ppq:
                drum = TAMBOURINE
            elif index in (0, 1) and run % 2:
                drum = MARACAS if index == 0 else SIDE_STICK
        result.append((t - start, min(end, stop) - start, key, drum))
    return start, stop, result


def game_mix(index):
    # The percussion mix is layer 3. Only the full cue belongs in the game.
    prefix = '' if PHRASES[index] == (0, None) else 'full-'
    return f'{prefix}{index}-3-mix.wav'


def fade_edges(fm):
    taper = np.ones(len(fm))
    fade = np.linspace(0, 1, SAMPLE_RATE // 200)
    taper[:len(fade)], taper[-len(fade):] = fade, fade[::-1]
    return taper


def write_comparison(target, prefix, fm, layers):
    taper = fade_edges(fm)
    levels = []
    for i, layer in enumerate(layers):
        if len(layer) != len(fm) or not np.std(layer):
            raise ValueError('Incomplete or silent rhythm part')
        levels.append([save(target / f'{prefix}-{i}-mix.wav', (fm + layer) * taper),
                       save(target / f'{prefix}-{i}-solo.wav', layer * taper)])
    return levels


def preview(args, *, game_only=False):
    data = json.loads((args.directory / 'scores/scores.json').read_text())
    ppq = data['ppq']
    target = args.directory / 'rhythm'
    target.mkdir(parents=True, exist_ok=True)

    def render(index):
        song = data['songs'][index]
        voice = next(v for v in song['voices'] if v['name'] == 'SSG')
        start, stop, notes = split_phrase(song, voice, ppq)
        # All selected phrases have a constant tempo.
        [(origin, bpm)] = song['tempo']
        seconds = 60 / (ppq * bpm)
        a, b = (round((t - origin) * seconds * SAMPLE_RATE) for t in (start, stop))
        source = args.native / f'track-{index}.vgm'
        raw = render_stream(args.renderer, source, '--split')
        fm, square = np.frombuffer(raw, dtype='<f4').reshape(-1, 2).T.astype(float)
        midi, prior_changes = arrange(song, voice, ppq)
        # Compare with the raw performance. The published solo has already
        # been balanced against FM and normalized for individual playback.
        prior = synthesize(target / f'{index}-reference', midi, args.soundfont)[:len(fm)]
        if index == 0:
            balance_intro(song, voice, ppq, prior_changes, square, prior)
        if len(prior) != len(fm) or b > len(fm) or not np.std(prior):
            raise ValueError('Incomplete previous arrangement')
        prior *= np.std(square) / np.std(prior)
        layers = [square, prior]
        rhythm = {start + t: drum for t, _, _, drum in notes}
        for part in (('drums',) if game_only else ('strings', 'drums')):
            assignment = rhythm if part == 'drums' else dict.fromkeys(rhythm)
            midi, changes = arrange(song, voice, ppq, assignment)
            layer = synthesize(target / f'{index}-{part}', midi, args.soundfont)[:len(fm)]
            if len(layer) != len(fm) or not np.std(layer[a:b]):
                raise ValueError(f'Incomplete or silent rhythm part for {index}')
            if index == 0:
                balance_intro(song, voice, ppq, changes, square, layer)
            # Keep the same energy relative to FM in the selected passage.
            # Use the original arrangement's gain for the surrounding phrases.
            gain = np.std(square[a:b]) / np.std(layer[a:b])
            if a or b < len(fm):
                outside = np.ones(len(fm), dtype=bool)
                outside[a:b] = False
                base = np.std(prior[outside]) / np.std(layer[outside])
                fade = SAMPLE_RATE // 100
                envelope = np.full(len(fm), base)
                envelope[a:b] = gain
                if a:
                    envelope[a-fade:a] = np.linspace(base, gain, fade)
                if b < len(fm):
                    envelope[b:b+fade] = np.linspace(gain, base, fade)
                layer *= envelope
            else:
                layer *= gain
            trim_phrases(song, voice, ppq, changes, fm, layer)
            if game_only:
                return save(target / game_mix(index), (fm + layer) * fade_edges(fm))
            layers.append(layer)
        trim_phrases(song, voice, ppq, prior_changes, fm, prior)
        levels = write_comparison(target, str(index), fm[a:b], [x[a:b] for x in layers])
        result = dict(index=index, ppq=ppq, seconds=seconds, offset=start*seconds, ticks=stop-start,
                      notes=notes, levels=levels, start=0, stop=stop-start, prefix=str(index))
        if a or b < len(fm):
            prefix = f'full-{index}'
            full = [(t, end, key, rhythm.get(t)) for t, end, key, _ in sounding_notes(voice)]
            result['full'] = dict(index=index, ppq=ppq, seconds=seconds, offset=0, ticks=song['ticks'],
                                  notes=full, levels=write_comparison(target, prefix, fm, layers),
                                  start=start, stop=stop, prefix=prefix)
        print(f'Track {index}: {sum(n[3] is not None for n in notes)}/{len(notes)} percussion', flush=True)
        return result

    with ThreadPoolExecutor(max_workers=3) as pool:
        results = list(pool.map(render, PHRASES))
    if game_only:
        return
    template = Path(__file__).with_name('rhythm_audition.html').read_text(encoding='utf-8')
    (target / 'index.html').write_text(template.replace('/*PHRASES*/', json.dumps(results)), encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, default=ROOT / 'build/audio')
    parser.add_argument('--native', type=Path, default=ROOT / 'assets/generated/audio')
    parser.add_argument('--renderer', type=Path, default=ROOT / 'build/audio/ym2203-preview')
    parser.add_argument('--soundfont', type=Path, default=Path('/usr/share/sounds/sf2/FluidR3_GM.sf2'))
    preview(parser.parse_args())
