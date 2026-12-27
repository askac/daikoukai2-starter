"""Fetch pinned Windows build inputs into a clean dependency directory."""

import argparse
import json
from pathlib import Path
import shutil
import tarfile

import starter
from build.portable import BUILD, GODOT, SYNTH, SYNTH_SHA256

GODOT_SHA256 = 'a18ce0ccec3ecc40b0dd6c4f5132ca934e9fb7c2979717940ff32aee1eb35481'
AUDIO_URLS = {
    'libogg': 'https://downloads.xiph.org/releases/ogg/{name}',
    'libvorbis': 'https://downloads.xiph.org/releases/vorbis/{name}',
    'ffmpeg': 'https://ffmpeg.org/releases/{name}',
    'libsndfile': 'https://github.com/libsndfile/libsndfile/releases/download/{version}/{name}',
    'gcem': 'https://github.com/kthohr/gcem/archive/012ae73c6d0a2cb09ffe86475f5c6fba3926e200.zip',
}


def sources(engine):
    if engine:
        name = GODOT + '.tar.xz'
        tag = GODOT.removeprefix('godot-')
        yield name, f'https://github.com/godotengine/godot-builds/releases/download/{tag}/{name}', GODOT_SHA256
        return
    for line in (BUILD / 'audio.sha256').read_text(encoding='ascii').splitlines():
        checksum, name = line.split()
        project, _, version = name.removesuffix('.tar.xz').removesuffix('.zip').partition('-')
        yield name, AUDIO_URLS[project].format(name=name, version=version), checksum
    tag = SYNTH.removeprefix('fluidsynth-')
    yield SYNTH + '.tar.gz', f'https://github.com/FluidSynth/fluidsynth/archive/refs/tags/v{tag}.tar.gz', SYNTH_SHA256


def unpack(path):
    # The remaining audio archives are unpacked by audio.sh and synth.cmd.
    print(f'Extracting {path.name}...')
    with tarfile.open(path) as archive:
        files = (m for m in archive if m.isfile() and not m.name.lower().endswith(('.mid', '.sf2', '.sf3')))
        archive.extractall(path.parent, members=files, filter='data')


def fetch(group, folder):
    starter.RUNTIME.mkdir(exist_ok=True)
    folder.mkdir(parents=True, exist_ok=True)
    for name, url, checksum in sources(group == 'engine'):
        target = folder / name
        if not target.exists():
            path = starter.package(dict(url=url, sha256=checksum))
            with path.open('rb') as source, target.open('xb') as output:
                shutil.copyfileobj(source, output)
        if starter.digest(target) != checksum:
            raise ValueError(f'Changed build input: {target}')
        if group == 'engine' or (group == 'audio' and name.startswith(('libsndfile-', SYNTH))):
            unpack(target)
    if group == 'player':
        spec = json.loads(starter.SPEC.read_bytes())
        for key in ('python', 'soundfont'):
            starter.package(spec[key])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('group', choices=['engine', 'audio', 'player'])
    parser.add_argument('folder', type=Path)
    args = parser.parse_args()
    fetch(args.group, args.folder)
