"""Install a portable Windows runtime and start the Godot project."""

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from urllib.request import urlopen
from zipfile import ZipFile, BadZipFile

TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parent
RUNTIME = ROOT / '.runtime'
SPEC = TOOLS / 'runtime.json'
ACTIVE = RUNTIME / 'active.json'
ENV = 'daikoukai2-starter_winvenv'
SOUNDFONT = 'FluidR3_GM.sf2'
RENDERER = TOOLS / 'ym2203-render.exe'
CHUNK = 1024 * 1024


def digest(path):
    result = sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(CHUNK), b''):
            result.update(block)
    return result.hexdigest()


def package(entry):
    url = entry['url']
    filename = url.rsplit('/', 1)[1]
    if not url.startswith('https://') or not re.fullmatch(r'[\w.-]+', filename) or filename in ('.', '..'):
        raise ValueError('Invalid package URL')
    target = RUNTIME / filename
    if target.is_file() and digest(target) == entry['sha256']:
        return target
    print(f'Downloading {filename}...')
    temporary = target.with_suffix(target.suffix + '.part')
    with urlopen(url, timeout=90) as response:
        if not response.url.startswith('https://'):
            raise ValueError('Insecure download redirect')
        with temporary.open('wb') as stream:
            for count, block in enumerate(iter(lambda: response.read(CHUNK), b''), 1):
                stream.write(block)
                if count % 16 == 0:
                    print(f'  {stream.tell() // CHUNK} MiB received')
    if digest(temporary) != entry['sha256']:
        raise ValueError(f'Download checksum mismatch for {filename}. No package was opened.')
    temporary.replace(target)
    return target


def extract_file(archive, member, target):
    with archive.open(member) as src, target.open('xb') as dest:
        shutil.copyfileobj(src, dest, CHUNK)


def install(spec):
    packages = {key: package(spec[key]) for key in ('godot', 'numpy', 'fluidsynth', 'ffmpeg', 'soundfont')}
    print('Preparing the private runtime...')
    # Venv paths are absolute. Build in a new directory and only switch the
    # active pointer after the probes have passed at its final location.
    folder = Path(tempfile.mkdtemp(prefix='win-', dir=RUNTIME))
    with ZipFile(packages['godot']) as archive:
        engine, = [name for name in archive.namelist() if name.endswith('_win64.exe')]
        extract_file(archive, engine, folder / 'godot.exe')
    with ZipFile(packages['fluidsynth']) as archive:
        for name in archive.namelist():
            if '/bin/' in name and name.endswith(('.exe', '.dll')):
                extract_file(archive, name, folder / Path(name).name)
    with ZipFile(packages['ffmpeg']) as archive:
        ffmpeg, = [name for name in archive.namelist() if name.endswith('.exe') and '/binaries/ffmpeg-' in name]
        extract_file(archive, ffmpeg, folder / 'ffmpeg.exe')
    with tarfile.open(packages['soundfont'], 'r:gz') as archive:
        for name in (SOUNDFONT, 'COPYING'):
            member, = [item for item in archive if item.isfile() and Path(item.name).name == name]
            with archive.extractfile(member) as src, (folder / name).open('xb') as dest:
                shutil.copyfileobj(src, dest, CHUNK)
    subprocess.run([sys.executable, '-I', '-B', '-m', 'venv', folder / ENV], check=True)
    python = folder / ENV / 'Scripts/python.exe'
    subprocess.run([python, '-I', '-B', '-m', 'pip', '--isolated', '--disable-pip-version-check',
                    'install', '--no-index', '--no-deps', '--no-compile', packages['numpy']], check=True)
    return folder


def environment(folder):
    python = folder / ENV / 'Scripts/python.exe'
    return dict(os.environ, PATH=str(folder) + os.pathsep + os.environ.get('PATH', ''),
                DAIKOUKAI2_PYTHON=str(python), DAIKOUKAI2_SOUNDFONT=str(folder / SOUNDFONT),
                OPENBLAS_NUM_THREADS='1', OMP_NUM_THREADS='1')


def probe(folder, env, root=ROOT):
    print('Checking the game, tools, sound bank and audio pipeline...')
    with tempfile.TemporaryDirectory() as temp:
        report = Path(temp) / 'check.json'
        for command in (
            [env['DAIKOUKAI2_PYTHON'], '-E', '-s', '-B', '-X', 'utf8', root / 'tools/check_audio.py'],
            [folder / 'godot.exe', '--headless', '--audio-driver', 'Dummy', '--path', root,
             '--log-file', Path(temp) / 'check.log', '--script', 'res://tools/check_starter.gd', '--', report],
        ):
            subprocess.run(command, env=env, cwd=root, check=True, timeout=120)
        if not report.is_file() or json.loads(report.read_bytes()) != {'starter': True}:
            raise ValueError('The game did not complete its startup checks')
    print('Starter scene and image checks passed.')


def inventory(folder):
    # Include wheels' runtime libraries, not user saves or generated game data.
    site = folder / ENV / 'Lib/site-packages'
    files = [folder / ENV / 'Scripts/python.exe', folder / ENV / 'pyvenv.cfg',
             site / 'numpy/__init__.py', folder / 'godot.exe', folder / 'ffmpeg.exe',
             folder / 'fluidsynth.exe', folder / SOUNDFONT]
    files.extend(folder.glob('*.dll'))
    files.extend((site / 'numpy').rglob('*.pyd'))
    files.extend((site / 'numpy.libs').glob('*.dll'))
    return {str(file.relative_to(folder)): digest(file) for file in files}


def installed(root=None):
    active = ACTIVE if root is None else root / '.runtime/active.json'
    spec = SPEC if root is None else root / 'tools/runtime.json'
    if not active.is_file():
        return None
    try:
        info = json.loads(active.read_bytes())
        if info['spec'] != digest(spec) or not re.fullmatch(r'win-[a-z0-9_]+', info['folder']):
            return None
        folder = active.parent / info['folder']
        if info['location'] != str(folder):
            return None
        if inventory(folder) != info['files']:
            return None
        return folder
    except (KeyError, ValueError, TypeError, AttributeError, OSError):
        return None


def prepare(recheck=False):
    spec = json.loads(SPEC.read_bytes())
    if digest(RENDERER) != spec['renderer']:
        raise ValueError('The supplied audio renderer has changed. Restore it or verify your local build.')
    folder = installed()
    if folder:
        if recheck:
            probe(folder, environment(folder))
        return folder
    folder = install(spec)
    probe(folder, environment(folder))
    info = dict(spec=digest(SPEC), location=str(folder), folder=folder.name, files=inventory(folder))
    pending = ACTIVE.with_suffix('.tmp')
    pending.write_bytes(json.dumps(info, indent=2).encode())
    if json.loads(pending.read_bytes()) != info:
        raise OSError('Could not save the runtime settings')
    pending.replace(ACTIVE)
    return folder


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prepare-only', action='store_true')
    args = parser.parse_args()
    folder = prepare(args.prepare_only)
    print('Runtime ready.')
    if not args.prepare_only:
        subprocess.Popen([folder / 'godot.exe', '--path', ROOT], cwd=ROOT, env=environment(folder))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, BadZipFile, tarfile.TarError, subprocess.SubprocessError) as exc:
        sys.exit(f'Unable to start: {exc}')
