"""Verify a locally built Base and tools pair on Windows without material data."""

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from release_files import BASE_SCHEMA, MANIFEST


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def verify(root):
    doc = json.loads((root / MANIFEST).read_bytes())
    if doc['schema'] != BASE_SCHEMA:
        raise ValueError('Unexpected package format')
    for name, checksum in doc['files'].items():
        if digest(root / name) != checksum:
            raise ValueError(f'Mismatched file: {name}')
    return doc


def check(archive, tmp):
    with ZipFile(archive) as player:
        folder = player.namelist()[0].split('/')[0]
        root = tmp / folder
        player.extractall(tmp)
        doc = verify(root)
        files = set(doc['files']) | {MANIFEST}
        if sorted(player.namelist()) != sorted(f'{folder}/{name}' for name in files):
            raise ValueError('Unexpected files in the player')
        if 'Play.exe' not in files or 'Update.cmd' not in files or 'Play.cmd' in files:
            raise ValueError('Base must launch with Play.exe and update with Update.cmd')
        if any(name.endswith(('.py', '.sf2', '.wav', '.ogg', '.dll', 'render.exe')) for name in files):
            raise ValueError('Import tools or game audio in Base')
        runtime = root / 'app/.runtime'
        manifest = json.loads((runtime / 'base.json').read_bytes())
        layout = '\n'.join(sorted(doc['files'])).encode('utf-8')
        if manifest['layout'] != sha256(layout).hexdigest():
            raise ValueError('Wrong player file list')
        kit = manifest['kit']
        version = doc['version']
        asset = f'Daikoukai2-Starter-v{version}-windows-x64-tools.zip'
        tools = archive.with_name(asset)
        if kit['asset'] != asset or tools.stat().st_size != kit['bytes'] or digest(tools) != kit['sha256']:
            raise ValueError('Wrong import tools')
        with ZipFile(tools) as contents:
            entries = {name for name in manifest['files'] if name.startswith(kit['folder'] + '/')}
            if sorted(contents.namelist()) != sorted(entries) or contents.comment != player.comment:
                raise ValueError('Wrong tool inventory or commit')
            for name in entries:
                if sha256(contents.read(name)).hexdigest() != manifest['files'][name]:
                    raise ValueError(f'Mismatched import file: {name}')

    env = {k: v for k, v in os.environ.items() if not k.startswith(('DAIKOUKAI2_', 'PYTHON'))}
    windows = Path(env['SYSTEMROOT'])
    env.update(APPDATA=str(tmp / 'profile'), LOCALAPPDATA=str(tmp / 'local'), PATH=str(windows / 'System32'))
    shell = windows / 'System32/WindowsPowerShell/v1.0/powershell.exe'
    run = [shell, '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File']
    launcher = [root / 'Play.exe', '-Check']
    subprocess.run(launcher, cwd=root, env=env, check=True, timeout=30)
    # Simulate an older build with the same Base layout. Do not install any tools.
    earlier = '0.0.0'
    project = root / 'app/project.godot'
    project.write_bytes(project.read_bytes().replace(f'config/version="{version}"'.encode(),
                                                     f'config/version="{earlier}"'.encode()))
    doc['files']['app/project.godot'] = digest(project)
    doc['version'] = earlier
    (root / MANIFEST).write_text(json.dumps(doc), encoding='utf-8')
    note = root / 'notes.txt'
    note.write_bytes(b'keep')
    # Use an already exited PID just as the game does after a verified download.
    process = subprocess.Popen(launcher, cwd=root, env=env)
    if process.wait(timeout=30) != 0:
        raise ValueError('The simulated old build could not launch')
    download = runtime / f'update-{process.pid}.zip'
    shutil.copyfile(archive, download)
    updater = run + [root / 'app/tools/update.ps1', '-WaitFor', str(process.pid), '-Version', version]
    for valid in (False, True):
        result = subprocess.run(updater + ['-Digest', digest(archive) if valid else '0' * 64],
                                cwd=root, env=env, stdin=subprocess.DEVNULL, timeout=240)
        if (result.returncode == 0) != valid or verify(root)['version'] != (version if valid else earlier):
            raise ValueError('Wrong update or rejection result')
    subprocess.run(launcher, cwd=root, env=env, check=True, timeout=30)
    backup, = root.glob('.backup-*/restore.json')
    shutil.copyfile(backup, runtime / 'update.pending')
    with ZipFile(archive) as player:
        player.extractall(tmp / 'separate')
    helper = tmp / 'separate' / folder / 'app/tools/update.ps1'
    subprocess.run(run + [helper, '-Target', root], cwd=root, env=env, check=True, timeout=240)
    if verify(root) != doc or note.read_bytes() != b'keep' or list(runtime.glob('import-*')):
        raise ValueError('Recovery failed or the update touched unrelated files')
    subprocess.run(launcher, cwd=root, env=env, check=True, timeout=30)
    # An omitted file must not pass just because it was also removed from update.json.
    candidate = tmp / 'separate' / folder
    index = candidate / MANIFEST
    original = index.read_bytes()
    incomplete = json.loads(original)
    incomplete['files'].pop('Update.cmd')
    index.write_text(json.dumps(incomplete), encoding='utf-8')
    missing = (candidate / 'Update.cmd').rename(tmp / 'held.cmd')
    result = subprocess.run(run + [helper, '-Target', root], cwd=root, env=env, timeout=240)
    if not result.returncode or verify(root) != doc or (runtime / 'update.pending').exists():
        raise ValueError('Incomplete player inventory accepted or the old player changed')
    missing.rename(candidate / 'Update.cmd')
    index.write_bytes(original)
    # A pre-release Base tracked both launchers. Retire only its managed wrapper.
    wrapper = root / 'Play.cmd'
    wrapper.write_bytes(b'@echo off\r\n')
    doc['files'][wrapper.name] = digest(wrapper)
    (root / MANIFEST).write_text(json.dumps(doc), encoding='utf-8')
    subprocess.run(run + [helper, '-Target', root], cwd=root, env=env, check=True, timeout=240)
    if verify(root)['version'] != version or wrapper.exists():
        raise ValueError('Update left the old launcher in place')
    latest, = set(root.glob('.backup-*/restore.json')) - {backup}
    shutil.copyfile(latest, runtime / 'update.pending')
    subprocess.run(run + [helper, '-Target', root], cwd=root, env=env, check=True, timeout=240)
    if verify(root) != doc or note.read_bytes() != b'keep':
        raise ValueError('Recovery failed to restore the previous launchers')
    print('Base, optional tools, update without Python, launcher migration and recovery passed.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('base', type=Path, help='A trusted local Base ZIP with the tools ZIP beside it')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        check(args.base.resolve(), Path(directory))
