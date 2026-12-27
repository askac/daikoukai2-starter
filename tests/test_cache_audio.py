"""Check cache selection and Ogg timing with synthetic data only."""

import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import wave
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import cache_audio


class AudioCacheTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.sound = Path(temp.name)

    def test_granule_and_last_page_are_required(self):
        raw = self.sound / 'test.wav'
        target = raw.with_suffix('.ogg')
        with wave.open(str(raw), 'wb') as out:
            out.setparams((1, 2, 44100, 0, 'NONE', 'not compressed'))
            out.writeframes(bytes(20))

        def page(samples, flags):
            return cache_audio.PAGE.pack(b'OggS', 0, flags, samples, 1, 0, 0, 1) + b'\x02xx'

        with patch.object(cache_audio.subprocess, 'run'):
            valid = page(0, 2) + page(10, cache_audio.EOS)
            target.write_bytes(valid)
            self.assertEqual(cache_audio.encode(raw, target), valid)
            for invalid in (b'', page(9, cache_audio.EOS), page(10, 0), valid[:-1]):
                target.write_bytes(invalid)
                with self.assertRaises(ValueError):
                    cache_audio.encode(raw, target)

    def test_compress_both_versions_keep_effects_and_skip_unused_mixes(self):
        (self.sound / 'voice-loops.json').write_bytes(b'{"14":[0,1]}')
        (self.sound / 'effect-0.wav').write_bytes(b'effect')
        modern = self.sound / 'modern'
        modern.mkdir()
        for path in (self.sound, modern):
            for name in ('track-0', 'track-14', 'voice-14-0', 'voice-14-1'):
                (path / (name + '.wav')).write_bytes(b'test')
        for arranged in (False, True):
            data = io.BytesIO()
            with zipfile.ZipFile(data, 'w') as archive, patch.object(cache_audio, 'encode', return_value=b'ogg') as encode:
                cache_audio.store(archive, 'audio/', self.sound, arranged)
            self.assertEqual(encode.call_count, 6 if arranged else 0)
            with zipfile.ZipFile(data) as archive:
                self.assertEqual(archive.read('audio/effect-0.wav'), b'effect')
                self.assertEqual(archive.read('audio/voice-loops.json'), b'{"14":[0,1]}')
                self.assertFalse(any('track-14' in f for f in archive.namelist()))
                extension = 'ogg' if arranged else 'wav'
                for name in ('track-0', 'voice-14-0', 'voice-14-1'):
                    self.assertIn(f'audio/{name}.{extension}', archive.namelist())
                    self.assertEqual(f'audio/modern/{name}.{extension}' in archive.namelist(), arranged)


if __name__ == '__main__':
    unittest.main()
