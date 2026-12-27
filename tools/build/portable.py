"""Assemble the Base player and its optional import tools using local builds and verified package inputs."""

from hashlib import sha256
import io
import json
from pathlib import Path
import subprocess
import tarfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from build import soundfont
import starter

GODOT = 'godot-4.7.2-stable'
FFMPEG = 'ffmpeg-7.1.6'
SYNTH = 'fluidsynth-2.6.4'
SYNTH_SHA256 = 'ee31ce876b17ab2d0e65f8f53269e99994e9b0621bf870dfdd1d2da750a10f9f'
BUILD = Path(__file__).parent
LAUNCHER = 'Play.exe'


def audio_sources(build):
    """Include the exact library sources separately from the player's download."""
    files = {name: (BUILD / name).read_bytes() for name in
             ('REBUILD.txt', 'audio.sh', 'synth.cmd', 'audio.sha256')}
    for line in files['audio.sha256'].decode().splitlines():
        checksum, name = line.split()
        if starter.digest(build / name) != checksum:
            raise ValueError(f'Changed audio source: {name}')
        files[name] = (build / name).read_bytes()
    synth = build / f'{SYNTH}.tar.gz'
    if starter.digest(synth) != SYNTH_SHA256:
        raise ValueError('Changed FluidSynth source')
    with tarfile.open(synth, 'r:gz') as archive:
        for member in archive:
            if member.isfile() and not member.name.lower().endswith(('.mid', '.sf2', '.sf3')):
                files[member.name] = archive.extractfile(member).read()
    return files


def cached_packages(cache, spec):
    packages = {}
    for key in ('python', 'soundfont'):
        item = spec[key]
        path = cache / starter.package_name(item)
        if not path.is_file() or starter.digest(path) != item['sha256']:
            raise ValueError(f'Missing or changed build input: {path}')
        packages[key] = path
    return packages


def interpreter(build, packages, spec):
    """Keep the importer, its standard library and the NumPy runtime, without pip."""
    home = 'tools/'
    library = io.BytesIO()
    with ZipFile(packages['python']) as archive, ZipFile(library, 'w') as stdlib:
        runtime, = [Path(n) for n in archive.namelist() if n.startswith('tools/python3')
                    and n.endswith('.dll') and n != 'tools/python3.dll']
        for info in archive.infolist():
            if not info.filename.startswith('tools/') or info.is_dir():
                continue
            name = info.filename.removeprefix('tools/')
            parts = name.split('/')
            if parts[0] == 'Lib':
                if parts[1] not in ('ensurepip', 'site-packages', 'venv', 'idlelib', 'tkinter', 'turtledemo'):
                    entry = ZipInfo(name.removeprefix('Lib/'), info.date_time)
                    stdlib.writestr(entry, archive.read(info), compress_type=ZIP_DEFLATED)
            elif len(parts) == 1 and (name in ('LICENSE.txt', 'python.exe') or name.endswith('.dll')):
                yield home + name, archive.read(info)
            elif parts[0] == 'DLLs' and (name.endswith('.pyd') or parts[-1].startswith('libffi-')):
                # This interpreter only reads local files. In-game HTTPS runs
                # through Godot. hashlib also provides built-in SHA-256.
                if parts[-1] not in ('_hashlib.pyd', '_ssl.pyd', '_sqlite3.pyd', '_msi.pyd'):
                    yield home + name, archive.read(info)
    yield home + runtime.with_suffix('.zip').name, library.getvalue()
    yield home + 'msvcp140.dll', (build / 'synth/bin/msvcp140.dll').read_bytes()
    # Pick the locally built wheel matching the pinned version, ABI and platform.
    with ZipFile(build / 'numpy-lite' / starter.package_name(spec['numpy'])) as archive:
        for info in archive.infolist():
            name = info.filename
            if info.is_dir():
                continue
            if ('/licenses/' in name or '/LICENSE' in name or
                    (name.startswith(('numpy/', 'numpy.libs/')) and '/tests/' not in name
                     and name.endswith(('.py', '.pyd', '.dll')))):
                yield home + 'Lib/site-packages/' + name, archive.read(info)


def tools(build, packages):
    engine = build / GODOT
    yield 'godot.exe', (engine / 'bin/godot.windows.template_release.x86_64.exe').read_bytes()
    yield 'ffmpeg.exe', (build / FFMPEG / 'ffmpeg.exe').read_bytes()
    for name in ('fluidsynth.exe', 'libfluidsynth-3.dll', 'sndfile.dll'):
        yield name, (build / 'synth/bin' / name).read_bytes()
    with tarfile.open(packages['soundfont'], 'r:gz') as archive:
        for name in (starter.SOUNDFONT, 'COPYING'):
            member, = [item for item in archive if item.isfile() and Path(item.name).name == name]
            data = archive.extractfile(member).read()
            if name == starter.SOUNDFONT:
                data = soundfont.subset(data, *soundfont.instruments())
            yield name, data
    for name, source in {
        'NOTICE.txt': BUILD / 'NOTICE.txt',
        'Godot-LICENSE.txt': engine / 'LICENSE.txt',
        'Godot-COPYRIGHT.txt': engine / 'COPYRIGHT.txt',
        'FluidSynth.txt': build / SYNTH / 'LICENSE',
        'GCEM.txt': build / 'gcem-012ae73c6d0a2cb09ffe86475f5c6fba3926e200/LICENSE',
        'libsndfile.txt': build / 'libsndfile-1.2.2/COPYING',
        'LGPL-2.1.txt': build / FFMPEG / 'COPYING.LGPLv2.1',
        'Ogg.txt': build / 'libogg-1.3.6/COPYING',
        'Vorbis.txt': build / 'libvorbis-1.3.7/COPYING',
    }.items():
        yield 'licenses/' + name, source.read_bytes()


def launcher(root, manifest, files, home):
    """Bind the native launcher to the immutable files in this player ZIP."""
    player = root / 'app'
    runtime = player / '.runtime'
    engine = starter.BASE + '/godot.exe'
    helper = starter.BASE + '/kit.ps1'
    paths = dict(enginePath=engine, manifestPath=manifest.name, helperPath=helper,
                 classPath='/' + starter.CLASS_CACHE, toolsPath=home + '/tools',
                 bankName=starter.SOUNDFONT)
    hashes = dict(engineHash=files[engine], helperHash=files[helper], manifestHash=starter.digest(manifest),
                  classHash=starter.digest(player / starter.CLASS_CACHE), specHash=starter.digest(player / 'tools/runtime.json'),
                  formatHash=starter.digest(player / 'tools/import_format.json'))
    with (root / 'player_config.h').open('x', encoding='ascii') as config:
        for key, value in paths.items():
            config.write('constexpr wchar_t ' + key + '[] = L' + json.dumps(value.replace('/', '\\')) + ';\n')
        for key, digest in hashes.items():
            code = ','.join(map(str, bytes.fromhex(digest)))
            config.write('constexpr unsigned char ' + key + '[] = {' + code + '};\n')
    subprocess.run([BUILD / 'launcher.cmd'], cwd=root, check=True)
    exe = root / LAUNCHER
    subprocess.run([exe, '-Check'], cwd=runtime, check=True, timeout=30)
    return exe


def assemble(root, build, cache, archive, save_kit, converters, player_paths):
    """Package the engine alone. Probe exactly the kit the player will install."""
    root = root.resolve()
    player = root / 'app'
    spec_path = player / 'tools/runtime.json'
    spec = json.loads(spec_path.read_bytes())
    packages = cached_packages(cache, spec)
    runtime = player / '.runtime'
    kit = dict(interpreter(build, packages, spec))
    kit.update(converters)
    core = {starter.BASE + '/kit.ps1': (BUILD / 'kit.ps1').read_bytes()}
    for name, data in tools(build, packages):
        if name == 'godot.exe' or name.startswith(('licenses/Godot-', 'licenses/NOTICE')):
            core[starter.BASE + '/' + name] = data
        if name != 'godot.exe' and not name.startswith('licenses/Godot-'):
            kit['tools/' + name] = data
    # Reuse installed tools when only the application version or ZIP timestamps change.
    content = {name: sha256(data).hexdigest() for name, data in kit.items()}
    home = 'import-' + sha256(json.dumps(content, sort_keys=True).encode()).hexdigest()[:16]
    kit = {home + '/' + name: data for name, data in kit.items()}
    save_kit(archive, kit)
    files = {name: sha256(data).hexdigest() for name, data in (core | kit).items()}
    for name, data in core.items():
        path = runtime / name
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open('xb') as output:
            output.write(data)
    manifest = runtime / starter.BASE_MANIFEST
    classes = player / starter.CLASS_CACHE
    extras = [manifest, classes, *(runtime / name for name in core)]
    # Bind the exact update.json path set to this launcher, independent of file contents.
    paths = [*player_paths, LAUNCHER, *(file.relative_to(root).as_posix() for file in extras)]
    layout = sha256('\n'.join(sorted(paths)).encode('utf-8')).hexdigest()
    info = dict(spec=starter.digest(spec_path), layout=layout, files=files,
                kit=dict(folder=home, asset=archive.name, bytes=archive.stat().st_size,
                         unpacked=sum(map(len, kit.values())), sha256=starter.digest(archive)))
    manifest.write_text(json.dumps(info, indent=2) + '\n', encoding='utf-8')
    classes.parent.mkdir()
    classes.write_bytes(b'list=Array[Dictionary]([])\n')
    exe = launcher(root, manifest, files, home)
    # Isolate the headless Godot checks from the player's save profile.
    (player / 'override.cfg').write_text('[application]\nconfig/name="Daikoukai2 Starter Build Check"\n',
                                         encoding='utf-8')
    subprocess.run(['powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
                    '-File', runtime / starter.BASE / 'kit.ps1', '-Action', 'Local'], cwd=root,
                   check=True, timeout=300)
    if starter.digest(runtime / home / 'tools/python.exe') != spec['python']['exe']:
        raise ValueError('The verified kit did not install the expected interpreter')
    # An explicit list excludes both the installed tools and local runtime state.
    yield exe
    yield from extras
