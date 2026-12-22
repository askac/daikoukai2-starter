"""Build the Windows player ZIP from a committed tree using Git and Python."""

import argparse
import hashlib
import io
import json
import posixpath
from pathlib import Path
import re
import subprocess
import time
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
GUIDE = 'docs/START-HERE.html'
LAUNCH = 'Play.cmd'
REQUIRED = {
    LAUNCH, GUIDE, 'LICENSE', 'project.godot', 'third_party/ymfm/LICENSE',
    'src/ui/ja.json', 'src/ui/brass-frame.png', 'src/ui/harbor-engravings.png',
    'src/main.tscn', 'src/steam_import.tscn', 'src/port.tscn', 'src/sailing.tscn',
    'tools/resource_codecs/LICENSE', 'tools/ym2203-render.exe', 'tools/runtime.json',
    'tools/start.ps1', 'tools/starter.py', 'tools/check_audio.py', 'tools/check_starter.gd',
    'tools/import_steam.py', 'docs/language-placeholder.json',
    'docs/translation.html', 'docs/scene.md', 'docs/showcase/language-settings.webp',
}
# Include the runtime only. Screenshots and development tools stay in the source tree.
RUNTIME = re.compile(r'src/(?:ui/)?[\w-]+\.(?:gd|tscn|tres|gdshader)'
                     r'|art/rooms/\d+/[a-z_]+\.webp'
                     r'|tools/(?:resource_codecs/)?\w+\.py')


def destination(name):
    if name == LAUNCH:
        return LAUNCH
    if name == GUIDE:
        return 'START-HERE.html'
    if name in REQUIRED or (RUNTIME.fullmatch(name) and name != 'tools/build_release.py'):
        return 'app/' + name
    return None


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT)


def build(out):
    commit = git('rev-parse', '--verify', 'HEAD^{commit}').strip().decode('ascii')
    timestamp = int(git('show', '-s', '--format=%ct', commit))
    # Use a single Git snapshot, even if the working directory contains local imports.
    with ZipFile(io.BytesIO(git('archive', '--format=zip', '-0', commit))) as source:
        missing = REQUIRED.difference(source.namelist())
        if missing:
            raise ValueError(f'Missing release inputs: {sorted(missing)}')
        if source.read('tools/build_release.py').replace(b'\r\n', b'\n') != Path(__file__).read_bytes().replace(b'\r\n', b'\n'):
            raise ValueError('Commit the release builder before packaging')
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
        output = out / f'{folder}-windows-x64.zip'
        files = {}
        for name in sorted(source.namelist()):
            target = destination(name)
            if not target:
                continue
            data = source.read(name)
            if name == GUIDE:
                # The source guide is in docs/. In the player ZIP it sits beside Play.cmd.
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
    package = io.BytesIO()
    with ZipFile(package, 'w') as archive:
        archive.comment = commit.encode('ascii')
        for name, data in files.items():
            entry = ZipInfo(name, time.gmtime(timestamp)[:6])
            entry.create_system = 0
            archive.writestr(entry, data, compress_type=ZIP_DEFLATED)
    with ZipFile(package) as archive:
        if archive.testzip() or set(archive.namelist()) != set(files):
            raise ValueError('Release archive verification failed')
    out.mkdir(parents=True, exist_ok=True)
    checksum = hashlib.sha256(package.getbuffer()).hexdigest()
    if not output.exists():
        with output.open('xb') as stream:
            stream.write(package.getbuffer())
    if hashlib.sha256(output.read_bytes()).hexdigest() != checksum:
        raise ValueError(f'Conflicting or incomplete ZIP at {output}')
    print(f'{commit}  {len(files)} files')
    print(f'{checksum}  {output}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', type=Path, default=ROOT / 'dist')
    build(parser.parse_args().out)
