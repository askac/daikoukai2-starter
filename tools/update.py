"""Apply a verified player release under the Play.cmd lock, without touching user data."""

import argparse
from hashlib import sha256
import json
import ntpath
from pathlib import Path, PureWindowsPath
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from zipfile import BadZipFile, ZipFile

# The private interpreter runs in isolated mode.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import starter
from release_files import MANIFEST, REQUIRED, SCHEMA, destination, managed

ROOT = Path(__file__).resolve().parents[2]
PENDING = 'app/.runtime/update.pending'
PROJECT = 'app/project.godot'
# Limits cover the player ZIP only. Runtime downloads and personal game data are separate.
MAX_MANIFEST = 2 * starter.CHUNK
MAX_UNPACKED = 512 * starter.CHUNK
HASH = re.compile('[0-9a-f]{64}')
VERSION = re.compile(r'(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}')


def version(value):
    if not isinstance(value, str) or not VERSION.fullmatch(value):
        raise ValueError('Invalid release version')
    return tuple(map(int, value.split('.')))


def project_version(root):
    data = (root / PROJECT).read_text(encoding='utf-8')
    names = re.findall(r'^config/name="(.*)"$', data, re.M)
    versions = re.findall(r'^config/version="(.*)"$', data, re.M)
    if names != ['Daikoukai2 Starter'] or len(versions) != 1 or not (root / 'Play.cmd').is_file():
        raise ValueError('Select the Windows player folder containing Play.cmd and app')
    version(versions[0])
    return versions[0]


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError('Repeated update record')
    return result


def checked_paths(files):
    if not isinstance(files, dict) or len(set(k.casefold() for k in files)) != len(files):
        raise ValueError('Invalid or duplicate file list')
    for name, checksum in files.items():
        reserved = ntpath.isreserved(name) if hasattr(ntpath, 'isreserved') else PureWindowsPath(name).is_reserved()
        if (not managed(name) or reserved
                or not isinstance(checksum, str) or not HASH.fullmatch(checksum)):
            raise ValueError(f'Unsupported package entry: {name}')
    return files


def manifest(data, expected):
    if len(data) > MAX_MANIFEST:
        raise ValueError('Update manifest too large')
    doc = json.loads(data, object_pairs_hook=unique)
    if (not isinstance(doc, dict) or doc.get('schema') != SCHEMA or doc.get('version') != expected
            or not re.fullmatch('[0-9a-f]{40,64}', str(doc.get('commit', '')))):
        raise ValueError('Missing or incompatible update manifest')
    files = checked_paths(doc.get('files'))
    missing = {destination(f) for f in REQUIRED} - files.keys()
    if missing:
        raise ValueError(f'Missing required files: {sorted(missing)}')
    return files


def local(root, name):
    path = root
    for part in name.split('/'):
        path = path / part
        try:
            info = path.lstat()
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(info.st_mode) or getattr(info, 'st_file_attributes', 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT:
            raise ValueError(f'Linked update path: {path}')
    return path


def verify(root, files):
    for name, checksum in files.items():
        path = local(root, name)
        if not path.is_file() or starter.digest(path) != checksum:
            raise ValueError(f'Missing or changed file: {path}')


def stage_release(stage, read, data, expected):
    files = manifest(data, expected)
    total = 0
    for name, checksum in files.items():
        block = read(name)
        total += len(block)
        if total > MAX_UNPACKED or sha256(block).hexdigest() != checksum:
            raise ValueError(f'Invalid size or checksum: {name}')
        path = stage / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(block)
    (stage / MANIFEST).write_bytes(data)
    files[MANIFEST] = sha256(data).hexdigest()
    verify(stage, files)
    if project_version(stage) != expected:
        raise ValueError('Package version does not match the project')
    return files


def stage_zip(stage, path, expected, checksum):
    prefix = f'Daikoukai2-Starter-v{expected}/'
    if not HASH.fullmatch(checksum) or starter.digest(path) != checksum:
        raise ValueError('The downloaded ZIP has changed')
    with ZipFile(path) as archive:
        entries = archive.infolist()
        if (len(entries) != len(set(archive.namelist())) or sum(e.file_size for e in entries) > MAX_UNPACKED
                or any(e.orig_filename != e.filename or stat.S_ISLNK(e.external_attr >> 16) for e in entries)):
            raise ValueError('Invalid ZIP entries or size')
        if archive.getinfo(prefix + MANIFEST).file_size > MAX_MANIFEST:
            raise ValueError('Update manifest too large')
        data = archive.read(prefix + MANIFEST)
        names = set(manifest(data, expected)) | {MANIFEST}
        if {prefix + name for name in names} != set(archive.namelist()):
            raise ValueError('Unexpected ZIP contents')
        return stage_release(stage, lambda name: archive.read(prefix + name), data, expected)


def stage_folder(stage, source, expected):
    def read(name):
        path = local(source, name)
        if not path.is_file() or path.stat().st_size > (MAX_MANIFEST if name == MANIFEST else MAX_UNPACKED):
            raise ValueError(f'Missing or oversized package file: {name}')
        return path.read_bytes()

    return stage_release(stage, read, read(MANIFEST), expected)


def installed_files(target, current, incoming):
    path = local(target, MANIFEST)
    if path.exists():
        data = path.read_bytes()
        previous = manifest(data, current)
        previous[MANIFEST] = sha256(data).hexdigest()
        verify(target, previous)
        for name in incoming.keys() - previous.keys():
            if local(target, name).exists():
                raise ValueError(f'An unmanaged file already exists: {name}')
        return previous

    # The first player ZIPs have no inventory. Back up exactly the paths we
    # will replace, leaving private files and the installed runtime alone.
    if any(local(target, name).exists() for name in ('Update.cmd', 'ai_translation_prompt.md', 'app/tools/update.py')):
        raise ValueError('Incomplete update metadata. Use a separate player folder.')
    return {name: starter.digest(path) for name in incoming if (path := local(target, name)).exists()}


def probe(root, runtime):
    app = root / 'app'
    spec = json.loads((app / 'tools/runtime.json').read_bytes())
    if starter.digest(app / 'tools/ym2203-render.exe') != spec['renderer']:
        raise ValueError('Invalid audio renderer')
    starter.probe(runtime, starter.environment(runtime), app)


def rollback(target):
    marker = local(target, PENDING)
    state = json.loads(marker.read_bytes(), object_pairs_hook=unique)
    name = state['backup']
    if not re.fullmatch(r'\.backup-[0-9.]+-[a-z0-9_]+', name):
        raise ValueError('Invalid backup location')
    backup = local(target, name)
    old, new = state['old'], state['new']
    for files in (old, new):
        checked_paths({k: v for k, v in files.items() if k != MANIFEST})
    verify(backup, old)
    # Recovery can be retried after another interruption. Never overwrite
    # an unrelated file created or edited since the failed update.
    for key in old.keys() | new.keys():
        path = local(target, key)
        if path.exists() and starter.digest(path) not in (old.get(key), new.get(key)):
            raise ValueError(f'Unexpected local changes. Backup: {backup}, file: {key}')
    with tempfile.TemporaryDirectory(dir=target) as folder:
        work = Path(folder)
        for key in new.keys() - old.keys():
            path = target / key
            if path.exists():
                path.replace(work / 'uninstalled')
        for key, checksum in old.items():
            path = target / key
            if not path.exists() or starter.digest(path) != checksum:
                copy = work / 'original'
                shutil.copy2(backup / key, copy)
                path.parent.mkdir(parents=True, exist_ok=True)
                copy.replace(path)
    verify(target, old)
    marker.replace(backup / 'restored.json')
    print('Previous player files restored. Run Play.cmd to start them.')


def apply(target, stage, old, new, runtime, current):
    # All moves are on the same volume. Publish the recovery record only
    # after the complete backup has been read back successfully.
    work = stage.parent
    previous = work / 'previous'
    for key in old:
        saved = previous / key
        saved.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(target / key, saved)
    verify(previous, old)
    verify(stage, new)
    backup = target / f'.backup-{current}-{work.name}'
    record = work / 'record'
    record.write_text(json.dumps(dict(backup=backup.name, old=old, new=new)), encoding='utf-8')
    previous.rename(backup)
    marker = target / PENDING
    record.replace(marker)
    try:
        # Install the interrupted-update guard first, including on legacy players.
        guard = 'app/tools/start.ps1'
        (stage / guard).replace(target / guard)
        for key in old.keys() - new.keys():
            (target / key).replace(work / 'retired')
        for key in new:
            if key == guard:
                continue
            path = target / key
            path.parent.mkdir(parents=True, exist_ok=True)
            (stage / key).replace(path)
        verify(target, new)
        if starter.installed(target / 'app') != runtime:
            raise ValueError('Installed runtime no longer matches the project')
        probe(target, runtime)
        marker.replace(backup / 'restore.json')
    except BaseException:
        print('Update interrupted. Restoring the previous files...')
        rollback(target)
        raise
    print(f'Previous files: {backup}')


def update(target, source, download=None):
    if not target.is_dir() or (target / '.git').exists() or (target / 'app/.git').exists():
        raise ValueError('Select an extracted player folder')
    if not download and (target.is_relative_to(source) or source.is_relative_to(target)):
        raise ValueError('Extract the new ZIP and select a separate, older player folder')
    if local(target, PENDING).exists():
        rollback(target)
        return
    local(target, PROJECT)
    current = project_version(target)
    expected = download.version if download else project_version(source)
    if version(expected) <= version(current):
        raise ValueError(f'Install a newer release (installed {current}, selected {expected})')
    runtime = starter.installed(target / 'app')
    if not runtime:
        raise ValueError('The installed runtime could not be verified. Prepare a separate folder with Play.cmd.')
    print(f'Checking Starter {current} -> {expected} in {target}')
    with tempfile.TemporaryDirectory(dir=target) as folder:
        stage = Path(folder) / 'new'
        if download:
            path = local(target, f'app/.runtime/update-{download.pid}.zip')
            new = stage_zip(stage, path, expected, download.digest)
            path.replace(Path(folder) / 'download.zip')
        else:
            new = stage_folder(stage, source, expected)
        old = installed_files(target, current, new)
        # Play.cmd binds this exact runtime description to active.json. Do
        # not report a successful upgrade that would invalidate that binding.
        if starter.digest(stage / 'app/tools/runtime.json') != starter.digest(target / 'app/tools/runtime.json'):
            raise ValueError('This release needs a new runtime. Run Play.cmd in the new folder.')
        probe(stage, runtime)
        apply(target, stage, old, new, runtime, current)
    print(f'Installed Starter {expected}. Run Play.cmd in {target}.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--target', type=Path, required=True)
    parser.add_argument('--version')
    parser.add_argument('--digest')
    parser.add_argument('--pid', type=int)
    args = parser.parse_args()
    online = any((args.version, args.digest, args.pid))
    if online and (not all((args.version, args.digest, args.pid)) or args.pid < 1 or args.target.resolve() != ROOT):
        parser.error('Invalid update request')
    try:
        update(args.target.resolve(), ROOT, args if online else None)
    except (ValueError, KeyError, TypeError, OSError, BadZipFile, subprocess.SubprocessError) as exc:
        sys.exit(f'Unable to update: {exc}')
