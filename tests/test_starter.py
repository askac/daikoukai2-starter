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

    def base_fixture(self):
        runtime = self.root / 'player/.runtime'
        folder = runtime / starter.BASE
        home = runtime / 'import-0123456789abcdef/tools'
        files = {}
        for path in [home / 'python.exe', folder / 'godot.exe', home / 'ffmpeg.exe',
                     home / 'fluidsynth.exe', home / starter.SOUNDFONT, home / 'sndfile.dll',
                     home / 'libfluidsynth-3.dll']:
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_bytes(b'test')
            files[path.relative_to(runtime).as_posix()] = starter.digest(path)
        manifest = runtime / starter.BASE_MANIFEST
        (home / starter.RENDERER.name).write_bytes(starter.RENDERER.read_bytes())
        files[(home / starter.RENDERER.name).relative_to(runtime).as_posix()] = starter.digest(starter.RENDERER)
        doc = dict(spec=starter.digest(starter.SPEC), files=files, kit=dict(folder=home.parent.name))
        manifest.write_bytes(json.dumps(doc).encode())
        active = runtime / 'import.json'
        cache = runtime.parent / starter.CLASS_CACHE
        cache.parent.mkdir()
        cache.write_bytes(b'list=[]')
        return runtime, folder, home, manifest, doc, active

    def test_base_staging_probe_rollback_and_reinstall(self):
        runtime, folder, home, _, _, active = self.base_fixture()
        stage = runtime / 'kit-test'
        stage.mkdir()
        source = stage / home.parent.name
        home.parent.rename(source)
        active.write_bytes(b'{}')
        with patch.multiple(starter, RUNTIME=runtime, ACTIVE=active), \
                patch.object(starter, 'install', side_effect=AssertionError), \
                patch.object(starter, 'probe') as probe:
            for failure in [[OSError('stage')], [None, OSError('location')]]:
                probe.side_effect = failure
                with self.assertRaises(OSError):
                    starter.prepare(base=True, stage=stage)
                self.assertTrue((source / 'tools/python.exe').is_file())
                self.assertFalse(home.exists())
                self.assertEqual(active.read_bytes(), b'{}')
            probe.side_effect = None
            self.assertEqual(starter.prepare(base=True, stage=stage), folder)
            self.assertEqual(starter.installed(), folder)
            self.assertEqual(probe.call_args_list[-2].args[1]['DAIKOUKAI2_PYTHON'], str(source / 'tools/python.exe'))
            self.assertEqual(probe.call_args.args[1]['DAIKOUKAI2_PYTHON'], str(home / 'python.exe'))
            home.parent.rename(source)
            self.assertIsNone(starter.installed())
            self.assertEqual(starter.prepare(base=True, stage=stage), folder)
            self.assertEqual(starter.installed(), folder)

    def test_base_repair_preserves_incomplete_install_on_failure(self):
        runtime, folder, home, _, _, active = self.base_fixture()
        stage = runtime / 'kit-test'
        stage.mkdir()
        source = stage / home.parent.name
        home.parent.rename(source)
        home.mkdir(parents=True)
        broken = home / 'python.exe'
        broken.write_bytes(b'partial')
        with patch.multiple(starter, RUNTIME=runtime, ACTIVE=active), \
                patch.object(starter, 'install', side_effect=AssertionError), \
                patch.object(starter, 'probe') as probe:
            for failure in [[OSError('stage')], [None, OSError('location')]]:
                probe.side_effect = failure
                with self.assertRaises(OSError):
                    starter.prepare(base=True, stage=stage)
                self.assertEqual(broken.read_bytes(), b'partial')
                self.assertEqual((source / 'tools/python.exe').read_bytes(), b'test')
            probe.side_effect = None
            self.assertEqual(starter.prepare(base=True, stage=stage), folder)
            self.assertEqual(starter.installed(), folder)
            self.assertEqual(broken.read_bytes(), b'test')
            self.assertEqual((runtime / 'previous-kit-test/tools/python.exe').read_bytes(), b'partial')

    def test_base_boot_move_and_failure_never_download(self):
        runtime, folder, home, manifest, doc, active = self.base_fixture()
        files = doc['files']
        with patch.multiple(starter, RUNTIME=runtime, ACTIVE=active), \
                patch.object(starter, 'install', side_effect=AssertionError), \
                patch.object(starter, 'probe') as probe:
            self.assertEqual(starter.prepare(base=True), folder)
            self.assertEqual(starter.environment(folder)['DAIKOUKAI2_PYTHON'], str(home / 'python.exe'))
            self.assertEqual(starter.prepare(), folder)
            probe.assert_called_once()
            info = json.loads(active.read_bytes())
            active.write_bytes(json.dumps(dict(info, location='old')).encode())
            self.assertEqual(starter.prepare(), folder)
            self.assertEqual(probe.call_count, 2)
            previous = active.read_bytes()
            for change in [dict(doc, spec='other'), dict(doc, files={}),
                           dict(doc, files={**files, starter.BASE + '/../other': 'data'})]:
                manifest.write_bytes(json.dumps(change).encode())
                with self.assertRaises(ValueError):
                    starter.prepare(base=True)
            manifest.write_bytes(json.dumps(doc).encode())
            (home / 'sndfile.dll').write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError, 'sndfile'):
                starter.prepare()
            self.assertEqual(active.read_bytes(), previous)
            self.assertEqual(probe.call_count, 2)

    def test_missing_base_runtime_never_uses_installer(self):
        with patch.object(starter, 'install', side_effect=AssertionError):
            with self.assertRaises(FileNotFoundError):
                starter.prepare(base=True)
            self.assertFalse(self.active.exists())

    def test_invalid_pointer_and_changed_renderer(self):
        for document in ('{', 'null', '[]', '{}', json.dumps(dict(spec=starter.digest(starter.SPEC), folder='../win-other'))):
            self.active.write_text(document)
            self.assertIsNone(starter.installed())
        with patch.object(starter, 'RENDERER', self.active):
            with self.assertRaisesRegex(ValueError, 'renderer'):
                starter.prepare()


if __name__ == '__main__':
    unittest.main()
