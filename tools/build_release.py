"""Build the Windows player ZIP from a committed tree using Git and Python."""

import argparse
import hashlib
import io
import json
import posixpath
from pathlib import Path
import re
import subprocess
import tempfile
import time
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from release_files import BASE_SCHEMA, DEV_ONLY, GUIDE, MANIFEST, REQUIRED, SHARED, converter, destination

ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT)


def build(out, base, cache=None):
    commit = git('rev-parse', '--verify', 'HEAD^{commit}').strip().decode('ascii')
    timestamp = int(git('show', '-s', '--format=%ct', commit))
    # Use a single Git snapshot, even if the working directory contains local imports.
    with ZipFile(io.BytesIO(git('archive', '--format=zip', '-0', commit))) as source:
        # The legacy v1 set is still used to verify earlier players.
        missing = (REQUIRED | SHARED | {'tools/cache_audio.py', 'tools/check_player.ps1'}).difference(source.namelist())
        if missing:
            raise ValueError(f'Missing release inputs: {sorted(missing)}')
        scripts = [name for name in source.namelist() if name.startswith('tools/')
                   and (name.endswith('.py') or name.startswith('tools/build/') and not name.endswith('/'))]
        for script in scripts:
            if source.read(script).replace(b'\r\n', b'\n') != (ROOT / script).read_bytes().replace(b'\r\n', b'\n'):
                raise ValueError(f'Commit the release builder input before packaging: {script}')
        version, = re.findall(r'^config/version="(\d+\.\d+\.\d+)"$', source.read('project.godot').decode().replace('\r', ''), re.M)
        renderer = hashlib.sha256(source.read('tools/ym2203-render.exe')).hexdigest()
        if renderer != json.loads(source.read('tools/runtime.json'))['renderer']:
            raise ValueError('The renderer does not match the runtime manifest')
        blank = json.loads(source.read('docs/language-placeholder.json'))
        if not blank or any(row != {'ja': '', 'text': ''} for row in blank.values()):
            raise ValueError('The example must contain blank entries only')
        scene, = re.findall(r'^```json\s*\n(.+?)^```\s*$', source.read('docs/scene.md').decode(), re.M | re.S)
        practice = json.loads(scene)
        if not practice or any(not key.startswith('DEMO/') or row.get('text') != '' for key, row in practice.items()):
            raise ValueError('The exercise must contain fictional IDs and no translations')
        folder = f'Daikoukai2-Starter-v{version}'
        player_name = f'{folder}-windows-x64'
        files = {}
        converters = {name: source.read(name) for name in SHARED}
        for name in sorted(source.namelist()):
            target = 'app/' + name if name in SHARED or name == 'tools/check_player.ps1' else destination(name)
            if not target or name in DEV_ONLY:
                continue
            data = source.read(name)
            if converter(name):
                converters[name] = data
                continue
            if name == GUIDE:
                # The source guide is in docs/. In the player ZIP it sits beside Play.exe.
                data = data.replace(b'../ai_translation_prompt.md', b'ai_translation_prompt.md')
                data = data.replace(b'../art/rooms/', b'app/art/rooms/')
                for resource in REQUIRED:
                    if resource.startswith('docs/') and resource != GUIDE:
                        name_bytes = resource.removeprefix('docs/').encode()
                        data = data.replace(b'="' + name_bytes, b'="app/docs/' + name_bytes)
            files[folder + '/' + target] = data
    for page, data in files.items():
        if page.endswith('.html'):
            for link in re.findall(r'(?:src|href)="([^"#]+)', data.decode()):
                target = posixpath.normpath(posixpath.join(posixpath.dirname(page), link))
                if target not in files:
                    raise ValueError(f'Missing local resource in {page}: {link}')
    from build.portable import assemble, audio_sources
    out.mkdir(parents=True, exist_ok=True)
    source_folder = folder + '-audio-sources'
    sources = {source_folder + '/' + name: data for name, data in audio_sources(base).items()}
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        root = Path(tmp).resolve() / folder
        kit = root / f'{player_name}-tools.zip'
        for name, data in files.items():
            target = root.parent / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(data)
        extras = {file.relative_to(root.parent).as_posix(): file.read_bytes()
                  for file in assemble(root, base, cache or ROOT / '.runtime', kit,
                                       lambda path, data: save(path, data, timestamp, commit, staged=True), converters,
                                       (name.removeprefix(folder + '/') for name in files))}
        if files.keys() & extras.keys():
            raise ValueError('The base runtime overlaps the player files')
        files.update(extras)
        inventory = {name.removeprefix(folder + '/'): hashlib.sha256(data).hexdigest()
                     for name, data in files.items()}
        manifest = dict(schema=BASE_SCHEMA, version=version, commit=commit, files=inventory)
        files[folder + '/' + MANIFEST] = (json.dumps(manifest, indent=2) + '\n').encode()
        with ZipFile(kit) as archive:
            write_package(out / kit.name, kit.read_bytes(), commit, len(archive.namelist()))
        save(out / f'{source_folder}.zip', sources, timestamp, commit)
        save(out / f'{player_name}-base.zip', files, timestamp, commit)


def save(output, files, timestamp, commit, staged=False):
    package = io.BytesIO()
    with ZipFile(package, 'w') as archive:
        archive.comment = commit.encode('ascii')
        for name, data in files.items():
            entry = ZipInfo(name, time.gmtime(timestamp)[:6])
            entry.create_system = 0
            archive.writestr(entry, data, compress_type=ZIP_DEFLATED, compresslevel=9)
    with ZipFile(package) as archive:
        if archive.testzip() or set(archive.namelist()) != set(files):
            raise ValueError('Release archive verification failed')
    if staged:
        with output.open('xb') as stream:
            stream.write(package.getbuffer())
    else:
        write_package(output, package.getbuffer(), commit, len(files))


def write_package(output, data, commit, count):
    checksum = hashlib.sha256(data).hexdigest()
    if not output.exists():
        with output.open('xb') as stream:
            stream.write(data)
    if hashlib.sha256(output.read_bytes()).hexdigest() != checksum:
        raise ValueError(f'Conflicting or incomplete ZIP at {output}')
    print(f'{commit}  {count} files')
    print(f'{checksum}  {output}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', type=Path, default=ROOT / 'dist')
    parser.add_argument('--base', required=True, type=Path, help='Build the Base player and matching optional tools from this build directory')
    parser.add_argument('--cache', type=Path, help='Verified package archives for --base (default: .runtime)')
    args = parser.parse_args()
    build(args.out, args.base, args.cache)
