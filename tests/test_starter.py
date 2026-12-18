"""Exercise the portable setup without downloading or running any binaries."""

from hashlib import sha256
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import starter


class StarterTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.active = self.root / 'active.json'
        config = patch.multiple(starter, RUNTIME=self.root, ACTIVE=self.active)
        config.start()
        self.addCleanup(config.stop)

    def test_download_integrity_and_cached_reuse(self):
        entry = dict(url='https://example.invalid/tool.zip', sha256=sha256(b'valid').hexdigest())
        target = self.root / 'tool.zip'
        target.write_bytes(b'old')
        for payload, expected in [(b'bad', 'checksum'), (b'valid', '')]:
            response = io.BytesIO(payload)
            response.url = entry['url']
            with patch.object(starter, 'urlopen', return_value=response):
                if expected:
                    with self.assertRaisesRegex(ValueError, expected):
                        starter.package(entry)
                    self.assertEqual(target.read_bytes(), b'old')
                else:
                    self.assertEqual(starter.package(entry), target)
        with patch.object(starter, 'urlopen', side_effect=AssertionError):
            self.assertEqual(starter.package(entry).read_bytes(), b'valid')
            for url in ['http://example.invalid/file', 'https://example.invalid/..']:
                with self.assertRaises(ValueError):
                    starter.package(dict(entry, url=url))

    def test_failed_probe_preserves_previous_selection(self):
        self.active.write_text('{"folder":"win-previous"}')
        previous = self.active.read_bytes()
        with patch.object(starter, 'install', return_value=self.root / 'win-new'), \
                patch.object(starter, 'probe', side_effect=OSError('incomplete')):
            with self.assertRaisesRegex(OSError, 'incomplete'):
                starter.prepare()
        self.assertEqual(self.active.read_bytes(), previous)

    def test_reopen_recheck_and_modified_dependencies(self):
        folder = self.root / 'win-test'
        env = folder / starter.ENV
        site = env / 'Lib/site-packages'
        for path in (folder / 'godot.exe', folder / 'ffmpeg.exe', folder / 'fluidsynth.exe',
                     folder / 'test.dll', folder / starter.SOUNDFONT, env / 'Scripts/python.exe',
                     env / 'pyvenv.cfg', site / 'numpy/__init__.py', site / 'numpy/core/test.pyd',
                     site / 'numpy.libs/runtime.dll'):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b'original')
        with patch.object(starter, 'install', return_value=folder) as install, \
                patch.object(starter, 'probe') as probe:
            self.assertEqual(starter.prepare(), folder)
            self.assertEqual(starter.prepare(), folder)
            self.assertEqual(probe.call_count, 1)
            self.assertEqual(starter.prepare(recheck=True), folder)
            self.assertEqual(probe.call_count, 2)
            install.assert_called_once()
        for name in json.loads(self.active.read_bytes())['files']:
            path = folder / name
            path.write_bytes(b'modified')
            self.assertIsNone(starter.installed(), name)
            path.write_bytes(b'original')
        self.assertEqual(starter.installed(), folder)
        (folder / 'test.dll').rename(self.root / 'removed.dll')
        self.assertIsNone(starter.installed())

    def test_invalid_pointer_and_changed_renderer(self):
        for document in ('{', 'null', '[]', '{}', json.dumps(dict(spec=starter.digest(starter.SPEC), folder='../win-other'))):
            self.active.write_text(document)
            self.assertIsNone(starter.installed())
        with patch.object(starter, 'RENDERER', self.active):
            with self.assertRaisesRegex(ValueError, 'renderer'):
                starter.prepare()


if __name__ == '__main__':
    unittest.main()
