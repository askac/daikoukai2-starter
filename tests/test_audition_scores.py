"""Check voicing, timing and balance in the optional offline arrangements."""

import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
try:
    import numpy as np
except ImportError:
    raise unittest.SkipTest('Sample auditions require NumPy')

from audition_scores import CLARINET, FLUTE, HARP, HORN, NYLON, PHRASE_CEILING_DB, PIZZICATO, trim_phrases
from export_scores import midi
from import_modern_audio import MENU_PARTS, MENU_TRACK, menu_mix
from scenario_music import SAMPLE_RATE
from score_modulation import OPN_CLOCK, PPQ, tick_clocks


class MenuArrangementTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / 'scores').mkdir()
        voices = [dict(name=name, ticks=2 * PPQ, loop=PPQ, notes=[[0, PPQ, 60, PPQ, 0]],
                       pitch_bends=[], patches=[]) for name in ('FM1', 'FM2', 'FM3')]
        self.song = dict(id=MENU_TRACK, voices=voices, ticks=2 * PPQ, nominal_tempo=[[0, 120]], tempo=[[0, 120]])
        beat = PPQ * tick_clocks(120) * SAMPLE_RATE / OPN_CLOCK
        self.loop, self.frames = round(beat), round(2 * beat)

    def mix(self):
        scores = dict(ppq=PPQ, songs=[None] * MENU_TRACK + [self.song])
        (self.root / 'scores/scores.json').write_text(json.dumps(scores))
        return menu_mix(self.root, 'test.sf2', self.frames, self.loop)

    def test_programs_and_velocities_only_apply_to_the_arrangement(self):
        plain = midi(self.song)
        arranged = midi(self.song, MENU_PARTS)
        for ch, program in enumerate((FLUTE, CLARINET, PIZZICATO)):
            change = bytes((0xc0 | ch, program))
            self.assertNotIn(change, plain)
            self.assertIn(bytes((0x90 | ch, 60, 80)), plain)
            velocity = MENU_PARTS[self.song['voices'][ch]['name']][1]
            self.assertIn(change + bytes((0, 0x90 | ch, 60, velocity)), arranged)
        self.assertEqual(plain, midi(self.song))

    @mock.patch('import_modern_audio.synthesize')
    def test_reject_incompatible_voices_or_timing_before_render(self, synthesize):
        first = self.song['voices'][0]
        for field, value in [('name', 'SSG'), ('loop', None), ('loop', 0), ('ticks', PPQ)]:
            with self.subTest(field=field, value=value), mock.patch.dict(first, {field: value}):
                with self.assertRaisesRegex(ValueError, 'Unsupported'):
                    self.mix()
        self.loop += 1
        with self.assertRaisesRegex(ValueError, 'timing'):
            self.mix()
        synthesize.assert_not_called()

    @mock.patch('import_modern_audio.synthesize')
    def test_trim_synth_tail_but_reject_short_audio(self, synthesize):
        synthesize.return_value = np.ones(self.frames - 1)
        with self.assertRaisesRegex(ValueError, 'Incomplete'):
            self.mix()
        synthesize.return_value = np.ones(self.frames + 20)
        synthesize.return_value[self.frames:] = 1000
        with mock.patch('audition_scores.measure', return_value=(-21, -3)):
            mix = self.mix()
        self.assertEqual(len(mix), self.frames)
        self.assertTrue(np.all(mix == 24000))
        self.assertEqual(synthesize.call_args.args[1:], (midi(self.song, MENU_PARTS), 'test.sf2'))


class PhraseBalanceTests(unittest.TestCase):
    def setUp(self):
        self.song = {'tempo': [(0, 120)]}
        self.voice = {'ticks': PPQ * 2, 'volumes': [(0, 10), (PPQ, 8)], 'notes': []}
        self.fm = np.ones(SAMPLE_RATE)
        self.target = 10 ** (PHRASE_CEILING_DB / 20)

    def test_only_louder_wind_part_is_attenuated(self):
        part = np.full(SAMPLE_RATE, 3.0)
        trim_phrases(self.song, self.voice, PPQ, [(0, FLUTE), (PPQ, HARP)], self.fm, part)
        self.assertAlmostEqual(part[SAMPLE_RATE // 4], self.target)
        np.testing.assert_array_equal(part[SAMPLE_RATE // 2:], 3.0)

    def test_volume_change_does_not_split_a_sustain(self):
        self.voice['notes'] = [[0, PPQ * 2, 60, PPQ * 2, 0]]
        part = np.full(SAMPLE_RATE, 2.0)
        self.fm[SAMPLE_RATE // 2:] *= 0.5
        trim_phrases(self.song, self.voice, PPQ, [(0, HORN)], self.fm, part)
        np.testing.assert_allclose(part[SAMPLE_RATE // 4:], np.sqrt(0.625) * self.target)

    def test_no_gain_spike_between_adjacent_loud_phrases(self):
        part = np.full(SAMPLE_RATE, 2.0)
        trim_phrases(self.song, self.voice, PPQ, [(0, FLUTE)], self.fm, part)
        np.testing.assert_allclose(part[SAMPLE_RATE // 4:], self.target)

    def test_quiet_winds_and_unaccompanied_sections_keep_their_level(self):
        part = np.full(SAMPLE_RATE, self.target / 2)
        self.fm[:SAMPLE_RATE // 2] = 0
        original = part.copy()
        trim_phrases(self.song, self.voice, PPQ, [(0, FLUTE)], self.fm, part)
        np.testing.assert_array_equal(part, original)

    def test_plucks_keep_short_accents_and_reduce_sustained_masking(self):
        self.voice.update(ticks=PPQ * 6, volumes=[])
        fm = np.ones(3 * SAMPLE_RATE)
        part = np.full(len(fm), 0.5)
        part[SAMPLE_RATE:SAMPLE_RATE + 1000] = 20.0
        original = part.copy()
        trim_phrases(self.song, self.voice, PPQ, [(0, PIZZICATO)], fm, part)
        np.testing.assert_array_equal(part, original)
        part[:] = 2.0
        trim_phrases(self.song, self.voice, PPQ, [(0, NYLON)], fm, part)
        np.testing.assert_allclose(part[SAMPLE_RATE:], self.target)


if __name__ == '__main__':
    unittest.main()
