"""Legacy v1 installer checks. Run check_base.py on the current Windows packages."""

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import release_files
import update


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content)


def project(version):
    return f'[application]\nconfig/name="Daikoukai2 Starter"\nconfig/version="{version}"\n'.encode()


def package(root, version):
    files = {release_files.destination(f): f.encode() for f in release_files.REQUIRED}
    files[update.PROJECT] = project(version)
    files['app/tools/runtime.json'] = json.dumps(dict(renderer=sha256(files['app/tools/ym2203-render.exe']).hexdigest())).encode()
    files['app/src/test.gd'] = b'new'
    data = {k: sha256(v).hexdigest() for k, v in files.items()}
    for key, content in files.items():
        write(root / key, content)
    doc = dict(schema=release_files.SCHEMA, version=version, commit='d' * 40, files=data)
    write(root / update.MANIFEST, json.dumps(doc).encode())
    return doc


def snapshot(root):
    return {p.relative_to(root).as_posix(): p.read_bytes() for p in root.rglob('*')
            if p.is_file() and not p.relative_to(root).parts[0].startswith('.backup-')}


class UpdateTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.target = Path(temp.name) / 'old player'
        self.source = Path(temp.name) / 'release'
        self.data = package(self.source, '0.10.0')
        for key in ('Play.cmd', 'app/src/test.gd', 'app/.runtime/active.json', 'app/local.json', 'notes/draft.json'):
            write(self.target / key, b'original')
        write(self.target / update.PROJECT, project('0.9.12'))
        write(self.target / 'app/tools/runtime.json', (self.source / 'app/tools/runtime.json').read_bytes())
        self.before = snapshot(self.target)
        for name in ('installed', 'probe'):
            mock = patch.object(update.starter, name)
            setattr(self, name, mock.start())
            self.addCleanup(mock.stop)

    def test_legacy_updater_does_not_manage_new_runtime_files(self):
        runtime = ('Play.exe', 'app/.runtime/base.json', 'app/.runtime/win-base/godot.exe',
                   'app/.runtime/import-0123456789abcdef/tools/python.exe')
        for name in runtime:
            self.assertFalse(release_files.managed(name))
            write(self.target / name, b'installed')
            write(self.source / name, b'other')
        update.update(self.target, self.source)
        for name in runtime:
            self.assertEqual((self.target / name).read_bytes(), b'installed')
        self.assertTrue(release_files.managed('app/tools/cache_audio.py'))
        self.assertNotIn('tools/cache_audio.py', release_files.REQUIRED)

    def test_upgrade_old_then_managed_install(self):
        update.update(self.target, self.source)
        self.assertEqual(self.probe.call_count, 2)
        self.assertEqual(self.probe.call_args.args[2], self.target / 'app')
        for key, value in snapshot(self.source).items():
            self.assertEqual((self.target / key).read_bytes(), value)
        backup, = self.target.glob('.backup-*')
        self.assertEqual((backup / update.PROJECT).read_bytes(), self.before[update.PROJECT])
        self.assertFalse((backup / 'app/.runtime').exists())
        self.assertFalse((self.target / update.PENDING).exists())
        with self.assertRaisesRegex(ValueError, 'newer'):
            update.update(self.target, self.source)
        package(self.source, '0.11.0')
        update.update(self.target, self.source)
        self.assertEqual(update.project_version(self.target), '0.11.0')
        for key in ('app/.runtime/active.json', 'app/local.json', 'notes/draft.json'):
            self.assertEqual((self.target / key).read_bytes(), self.before[key])

    def test_modified_install_and_unmanaged_collisions(self):
        update.update(self.target, self.source)
        package(self.source, '1.0.0')
        target = self.target / 'app/src/test.gd'
        write(target, b'personal')
        with self.assertRaisesRegex(ValueError, 'changed file'):
            update.update(self.target, self.source)
        self.assertEqual(target.read_bytes(), b'personal')
        write(target, b'new')
        path = 'app/src/personal.gd'
        write(self.target / path, b'personal')
        write(self.source / path, b'update')
        manifest = self.source / update.MANIFEST
        data = json.loads(manifest.read_bytes())
        data['files'][path] = sha256(b'update').hexdigest()
        manifest.write_bytes(json.dumps(data).encode())
        with self.assertRaisesRegex(ValueError, 'unmanaged'):
            update.update(self.target, self.source)

    def test_reject_bad_input_before_installing(self):
        for invalid in (self.target, self.target / 'app', self.target.parent):
            with self.assertRaisesRegex(ValueError, 'separate'):
                update.update(self.target, invalid)
        self.installed.return_value = None
        with self.assertRaisesRegex(ValueError, 'runtime'):
            update.update(self.target, self.source)
        self.installed.return_value = self.target
        write(self.source / 'Play.cmd', b'incomplete')
        with self.assertRaisesRegex(ValueError, 'checksum'):
            update.update(self.target, self.source)
        self.probe.assert_not_called()
        self.assertEqual(self.before, snapshot(self.target))

    def test_preflight_and_postflight_failures(self):
        for responses in [[OSError('preflight')], [None, OSError('postflight')]]:
            self.probe.side_effect = responses
            with self.assertRaises(OSError):
                update.update(self.target, self.source)
            self.assertEqual(self.before, snapshot(self.target))

    def test_interruption_recovers_before_trying_another_install(self):
        self.probe.side_effect = [None, OSError('postflight')]
        with patch.object(update, 'rollback', side_effect=OSError('interrupted')):
            with self.assertRaisesRegex(OSError, 'interrupted'):
                update.update(self.target, self.source)
        self.assertTrue((self.target / update.PENDING).is_file())
        update.update(self.target, self.source)
        self.assertEqual(self.before, snapshot(self.target))

    def test_write_error_rolls_back_partial_update(self):
        replace = Path.replace

        def fail_once(src, dest):
            if dest == self.target / update.PROJECT and src.is_relative_to(self.target) and 'new' in src.parts:
                raise PermissionError('blocked file')
            return replace(src, dest)

        with patch.object(Path, 'replace', fail_once), self.assertRaisesRegex(PermissionError, 'blocked'):
            update.update(self.target, self.source)
        self.assertEqual(self.before, snapshot(self.target))

    def test_download_hash_exact_root_and_unexpected_files(self):
        archive = self.target / 'app/.runtime/update-42.zip'
        prefix = 'Daikoukai2-Starter-v0.10.0/'
        with ZipFile(archive, 'w') as output:
            for key, data in snapshot(self.source).items():
                output.writestr(prefix + key, data)
        args = argparse.Namespace(version='0.10.0', digest='0' * 64, pid=42)
        with self.assertRaisesRegex(ValueError, 'changed'):
            update.update(self.target, self.target, args)
        saved = archive.read_bytes()
        args.digest = update.starter.digest(archive)
        update.update(self.target, self.target, args)
        self.assertEqual(update.project_version(self.target), '0.10.0')
        self.assertFalse(archive.exists())
        archive.write_bytes(saved)
        with ZipFile(archive, 'a') as output:
            output.writestr(prefix + '../note', b'unmanaged')
        with self.assertRaisesRegex(ValueError, 'ZIP contents'):
            update.stage_zip(self.target / 'stage', archive, '0.10.0', update.starter.digest(archive))
        self.assertFalse((self.target / 'stage').exists())

    def test_invalid_manifests(self):
        for name in ('../Play.cmd', 'app/../notes', r'app\src\main.tscn', 'app/.runtime/active.json',
                     'app/src/CON.gd', 'C:/notes', 'app/override.cfg', 'app/src/TEST.gd', 'app/tools/other.exe'):
            data = dict(self.data, files={**self.data['files'], name: '0' * 64})
            with self.assertRaises(ValueError, msg=name):
                update.manifest(json.dumps(data).encode(), '0.10.0')
        for doc in (b'{"files":{},"files":{}}', b'null', b'{}', b'[]'):
            with self.assertRaises(ValueError):
                update.manifest(doc, '0.10.0')
        self.data['files'].pop('Play.cmd')
        with self.assertRaisesRegex(ValueError, 'required files'):
            update.manifest(json.dumps(self.data).encode(), '0.10.0')

    def test_symlinks_are_never_followed(self):
        link = self.target / 'app/tools/linked'
        source = self.target / 'notes'
        if os.name == 'nt':
            # Directory junctions are reparse points available without developer mode.
            subprocess.run([os.environ['COMSPEC'], '/d', '/c', 'mklink', '/J', link, source],
                           check=True, stdout=subprocess.DEVNULL)
        else:
            link.symlink_to(source, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, 'Linked'):
            update.local(self.target, 'app/tools/linked/draft.json')


if __name__ == '__main__':
    unittest.main()
