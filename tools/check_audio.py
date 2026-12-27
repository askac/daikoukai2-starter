"""Run the real import dependencies on short synthetic notes, without a game."""

import os
from pathlib import Path
import struct
import sys
import tempfile

import numpy as np

from audition_scores import FLUTE, save, synthesize
from cache_audio import encode
from export_scores import midi
from import_audio import render_stream
import import_steam
from scenario_music import SAMPLE_RATE, opn_stream
from score_modulation import PPQ


def main():
    if not callable(import_steam.prepare):
        raise RuntimeError('Missing Steam importer')
    # The base NumPy build uses its internal linear algebra routines.
    # Verify the two-column gain fit required by the importer.
    layers = np.array([[1., 0.], [0., 1.], [1., 1.]])
    gains = np.linalg.lstsq(layers, [1., 2., 3.], rcond=None)[0]
    if not np.allclose(gains, [1., 2.]):
        raise RuntimeError('Invalid local audio mix solver')
    voice = dict(name='probe', ticks=PPQ * 2, loop=None, pitch_bends=[], patches=[],
                 notes=[(0, PPQ * 2, 60, PPQ * 2, 0)])
    score = dict(voices=[voice], tempo=[(0, 120)], ticks=voice['ticks'])
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        # SSG tone A, volume on. The renderer must also expose its separate FM/SSG output.
        frames = SAMPLE_RATE // 10
        events = bytearray.fromhex('55 00 ff 55 01 01 55 07 3e 55 08 0f')
        events.extend(struct.pack('<BHB', 0x61, frames, 0x66))
        test = root / 'probe.vgm'
        test.write_bytes(opn_stream(events, frames))
        renderer = Path(__file__).with_name('ym2203-render.exe')
        pcm = render_stream(renderer, test)
        parts = render_stream(renderer, test, '--split')
        if len(pcm) != frames * 2 or not any(pcm) or len(parts) != frames * 8:
            raise RuntimeError('Invalid local YM2203 output')
        samples = synthesize(root / 'probe', midi(score, {'probe': (FLUTE, 80)}), os.environ['DAIKOUKAI2_SOUNDFONT'])
        if len(samples) < SAMPLE_RATE or not np.std(samples[:SAMPLE_RATE]) > 0:
            raise RuntimeError('Cannot synthesize with the installed sound bank')
        if not np.all(np.isfinite(save(root / 'measure.wav', samples[:SAMPLE_RATE]))):
            raise RuntimeError('Cannot measure the rendered mix')
        encoded = encode(root / 'measure.wav', root / 'probe.ogg')
        if len(sys.argv) > 1:
            Path(sys.argv[1]).write_bytes(encoded)
    print('Native audio, sampling and Ogg encoding checks passed.')


if __name__ == '__main__':
    main()
