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
BASE_IMPORT = __name__ == '__main__' and '--base' in sys.argv
ROOT = Path(os.environ['DAIKOUKAI2_BASE_APP']) if BASE_IMPORT else TOOLS.parent
RUNTIME = ROOT / '.runtime'
SPEC = ROOT / 'tools/runtime.json'
# Keep a previously installed editor runtime available for a v1 rollback.
ACTIVE = RUNTIME / ('import.json' if BASE_IMPORT else 'active.json')
ENV = 'daikoukai2-starter_winvenv'
BASE = 'win-base'
BASE_MANIFEST = 'base.json'
CLASS_CACHE = '.godot/global_script_class_cache.cfg'
SOUNDFONT = 'FluidR3_GM.sf2'
RENDERER = TOOLS / 'ym2203-render.exe'
CHUNK = 1024 * 1024


def digest(path):
    result = sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(CHUNK), b''):
            result.update(block)
    return result.hexdigest()


def package_name(entry):
    url = entry['url']
    filename = url.rsplit('/', 1)[1]
    if not url.startswith('https://') or not re.fullmatch(r'[\w.-]+', filename) or filename in ('.', '..'):
        raise ValueError('Invalid package URL')
    return filename


def package(entry):
    filename = package_name(entry)
    url = entry['url']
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


def kit_folder(runtime):
    manifest = json.loads((runtime / BASE_MANIFEST).read_bytes())
    name = manifest['kit']['folder']
    if not isinstance(name, str) or not re.fullmatch(r'import-[0-9a-f]{16}', name):
        raise ValueError('Invalid import tool directory')
    return name


def environment(folder, stage=None):
    if folder.name == BASE:
        folder = (stage or folder.parent) / kit_folder(folder.parent) / 'tools'
        python = folder / 'python.exe'
    else:
        python = folder / ENV / 'Scripts/python.exe'
    return dict(os.environ, PATH=str(folder) + os.pathsep + os.environ.get('PATH', ''),
                DAIKOUKAI2_PYTHON=str(python), DAIKOUKAI2_SOUNDFONT=str(folder / SOUNDFONT),
                OPENBLAS_NUM_THREADS='1', OMP_NUM_THREADS='1')


def probe(folder, env, root=ROOT):
    print('Checking the game, tools, sound bank and audio pipeline...')
    # The release template reads the exported class list, unlike the editor.
    # This project uses explicit preloads and has no global script classes.
    cache = root / CLASS_CACHE
    if folder.name == BASE and not cache.exists():
        cache.parent.mkdir(exist_ok=True)
        with cache.open('x', encoding='utf-8') as output:
            output.write('list=Array[Dictionary]([])\n')
    check_audio = (Path(env['DAIKOUKAI2_PYTHON']).parent if folder.name == BASE else root / 'tools') / 'check_audio.py'
    with tempfile.TemporaryDirectory() as temp:
        report = Path(temp) / 'check.json'
        log = Path(temp) / 'check.log'
        sample = Path(temp) / 'probe.ogg'
        for command in (
            [env['DAIKOUKAI2_PYTHON'], '-E', '-s', '-B', '-X', 'utf8', check_audio, sample],
            [folder / 'godot.exe', '--headless', '--audio-driver', 'Dummy', '--path', root,
             '--log-file', log, '--script', 'res://tools/check_starter.gd', '--', report, sample],
        ):
            subprocess.run(command, env=env, cwd=root, check=True, timeout=120)
        errors = [line for line in log.read_text(encoding='utf-8').splitlines()
                  if line.startswith(('ERROR:', 'SCRIPT ERROR:'))]
        if errors:
            raise ValueError('Game startup check failed: ' + ' '.join(errors[:3]))
        if not report.is_file() or json.loads(report.read_bytes()) != {'starter': True}:
            raise ValueError('The game did not complete its startup checks')
    print('Starter scene and image checks passed.')


def base_inventory(folder, stage=None):
    manifest = folder.parent / BASE_MANIFEST
    data = json.loads(manifest.read_bytes())
    if not isinstance(data, dict) or data.get('spec') != digest(SPEC) or not isinstance(data.get('files'), dict):
        raise ValueError('Incompatible base tools. Extract the complete base ZIP again.')
    files = data['files']
    python = kit_folder(folder.parent)
    required = {python + '/tools/' + name for name in
                ('python.exe', 'fluidsynth.exe', 'libfluidsynth-3.dll', 'sndfile.dll', 'ffmpeg.exe', SOUNDFONT)}
    required.add(BASE + '/godot.exe')
    if not required.issubset(files):
        raise ValueError('Incomplete base tool list')
    for name, expected in files.items():
        parts = name.split('/')
        if parts[0] not in (BASE, python) or any(p in ('', '.', '..') or '\\' in p or ':' in p for p in parts):
            raise ValueError('Invalid base tool path')
        base = stage if stage and parts[0] == python else folder.parent
        tool = base / name
        if not tool.is_file() or digest(tool) != expected:
            raise ValueError(f'Missing or changed {name}. Extract the complete base ZIP again.')
    return {BASE_MANIFEST: digest(manifest)}


def inventory(folder):
    if folder.name == BASE:
        return base_inventory(folder)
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
        if folder.name == BASE and not (active.parent.parent / CLASS_CACHE).is_file():
            return None
        if info['location'] != str(folder):
            return None
        if inventory(folder) != info['files']:
            return None
        return folder
    except (KeyError, ValueError, TypeError, AttributeError, OSError):
        return None


def prepare(recheck=False, base=False, stage=None):
    spec = json.loads(SPEC.read_bytes())
    base = base or (RUNTIME / BASE_MANIFEST).exists() or (RUNTIME / BASE).exists()
    renderer = (stage or RUNTIME) / kit_folder(RUNTIME) / 'tools/ym2203-render.exe' if base else RENDERER
    if digest(renderer) != spec['renderer']:
        raise ValueError('The supplied audio renderer has changed. Restore it or verify your local build.')
    if stage:
        if not base or stage.parent != RUNTIME or not stage.name.startswith('kit-'):
            raise ValueError('Invalid tool staging directory')
        folder = RUNTIME / BASE
        source = stage / kit_folder(RUNTIME)
        destination = RUNTIME / source.name
        if not source.is_dir() or source.is_symlink() or destination.is_symlink():
            raise ValueError('Unexpected tool directory')
        base_inventory(folder, stage)
        probe(folder, environment(folder, stage))
        # kit.ps1 excludes links and foreign files before approving a repair.
        # Keep the incomplete copy outside the disposable staging directory.
        backup = RUNTIME / ('previous-' + stage.name) if destination.exists() else None
        if backup:
            destination.rename(backup)
        try:
            source.rename(destination)
            try:
                return prepare(recheck=True, base=True)
            except Exception:
                destination.rename(source)
                raise
        except Exception:
            if backup:
                backup.rename(destination)
            raise
    folder = installed()
    if folder and (folder.name == BASE) == base:
        if recheck:
            probe(folder, environment(folder))
        return folder
    folder = RUNTIME / BASE if base else install(spec)
    if base:
        base_inventory(folder)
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
    parser.add_argument('--base', action='store_true')
    parser.add_argument('--ensure-only', action='store_true')
    parser.add_argument('--kit-stage', type=Path)
    args = parser.parse_args()
    if args.kit_stage and not args.prepare_only:
        parser.error('Stage tools only during setup')
    folder = prepare(args.prepare_only, args.base, args.kit_stage)
    print('Runtime ready.')
    if not (args.prepare_only or args.ensure_only):
        subprocess.Popen([folder / 'godot.exe', '--path', ROOT], cwd=ROOT, env=environment(folder))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, BadZipFile, tarfile.TarError, subprocess.SubprocessError) as exc:
        sys.exit(f'Unable to start: {exc}')
