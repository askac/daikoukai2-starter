"""Prepare a private native game cache from the player's Japanese Steam installation."""

import argparse
from functools import partial
import hashlib
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

from audit_main_commands import menu_counts, menu_dispatch
import import_audio
import import_combat
import import_main_rules
import import_materials
import import_opening
import import_port
import import_scenario_media
import import_scenarios
import import_title
import import_world
from steam_resources import read_game
from steam_text import LinkedText, personal_edits


PREFIX = 'assets/generated/'
PACK = 'materials.zip'
TEMPLATE = 'translation-template.json'
SCHEMA = 'native-steam-import-v1'


def document(data):
    return (json.dumps(data, indent=2, ensure_ascii=False) + '\n').encode('utf-8')


def snapshot(source, files, text):
    """Use the same native converters as the development material workflow."""
    rules = import_main_rules.extract(files['MAIN.EXE'])
    menu_dispatch(files['MAIN.EXE'], menu_counts(files['MENU.DAT']))
    catalog = text.prepare(files, rules)
    main, opening, ending = (files.pop(name) for name in ('MAIN.EXE', 'OPEN.EXE', 'END.EXE'))
    items = []
    for name, raw in files.items():
        items.append(dict(name=name, sha256=hashlib.sha256(raw).hexdigest()))
    local = document(catalog)
    colors = import_port.extract_port_palettes(main)
    daylight = import_port.day_palette(colors)
    name = 'native.json'
    manifest = dict(schema='daikoukai2-material-source-v1', files=items, text_source=name,
                    localization=[dict(name=name, sha256=hashlib.sha256(local).hexdigest())],
                    lisbon_day_palette=dict(sha256=hashlib.sha256(daylight).hexdigest()))
    import_materials.write_output(source, {
        **{f'files/{name}': data for name, data in files.items()},
        'provenance.json': document(manifest), 'localization/' + name: local,
        import_port.PALETTE_REFERENCE: colors, 'reference/lisbon-day.rgb': daylight,
    })
    import_main_rules.prepare(source, main)
    import_title.snapshot(source, opening)
    return main, ending


def build(source, cache, files, text, renderer, report, arrange=None):
    main, ending = snapshot(source, files, text)
    report('title')
    with zipfile.ZipFile(cache / PACK, 'x') as archive:
        def add(folder, output):
            for name, raw in output.items():
                method = zipfile.ZIP_DEFLATED if name.endswith('.json') else zipfile.ZIP_STORED
                archive.writestr(PREFIX + folder + name, text.resolve(folder + name, raw), compress_type=method)

        common, _ = import_materials.prepare(source, include_entries=False)
        add('', common)
        add('title/', import_title.prepare(source))
        report('scenarios')
        add('scenarios/programs/', import_scenarios.prepare_scenarios(source))
        media = source.parent / 'media'
        import_scenario_media.prepare(source, media, ending, music=False)
        for file in sorted(media.iterdir()):
            add('scenarios/media/', {file.name: file.read_bytes()})
        for route, opening in import_opening.prepare_openings(source):
            add(f'scenarios/{route}/', opening)
        report('world')
        add('world/', import_world.prepare(source))
        add('combat/', import_combat.prepare(source))
        streets = len(files['CHIP_NO.DAT'])
        for i, (city, port) in enumerate(import_port.prepare_ports(source)):
            if i % 10 == 0:
                report(f'ports {i} {streets}')
            add(f'ports/{city}/', port)
        index = dict(files=text.bindings, choices=sorted(text.choices), interface=text.interface)
        archive.writestr(PREFIX + 'language.json', json.dumps(index, ensure_ascii=False, separators=(',', ':')).encode(),
                         compress_type=zipfile.ZIP_DEFLATED)
        if renderer:
            report('audio')
            sound = source.parent / 'audio'
            import_audio.prepare(source, renderer, sound, main)
            for file in sorted(sound.iterdir()):
                if file.suffix in ('.wav', '.json'):
                    archive.write(file, PREFIX + 'audio/' + file.name)
            if arrange:
                report('arrange')
                arrange(source, sound, renderer)
                for file in sorted((sound / 'modern').glob('*.wav')):
                    archive.write(file, PREFIX + 'audio/modern/' + file.name)
    return streets


def prepare(steam, output, *, translation=None, renderer=None, soundfont=None, report=lambda step: None):
    if output.exists():
        raise FileExistsError('Use a new cache directory. Existing files are preserved.')
    if (renderer and not renderer.is_file()) or (soundfont and not renderer):
        raise ValueError('Missing local YM2203 renderer')
    arrange = None
    if soundfont:
        if not soundfont.is_file():
            raise ValueError('Missing local General MIDI SoundFont')
        for tool in ('fluidsynth', 'ffmpeg'):
            if not shutil.which(tool):
                raise ValueError(f'Missing {tool} for local arrangements')
        try:
            from import_modern_audio import render
        except ImportError as error:
            raise ValueError(f'Cannot load local arrangement tools: {error}') from error
        arrange = partial(render, soundfont=soundfont)
    report('source')
    text = LinkedText(personal_edits(translation))
    files = read_game(steam)
    report('text')
    # Source snapshots and original executable tables never enter the cache.
    # Publish the complete directory only after the ZIP and reference text read back.
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as directory:
        temporary = Path(directory)
        stage = temporary / 'cache'
        stage.mkdir()
        streets = build(temporary / 'source', stage, files, text, renderer, report, arrange)
        report('verify')
        pack = stage / PACK
        with zipfile.ZipFile(pack) as archive:
            names = archive.namelist()
            if (not names or len(set(names)) != len(names) or archive.testzip()
                    or any(not name.startswith(PREFIX) or '..' in name or '\\' in name
                           or Path(name).suffix not in ('.json', '.png', '.wav', '.bin') for name in names)):
                raise ValueError('Invalid native material cache')
        with pack.open('rb') as stream:
            digest = hashlib.sha256()
            for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                digest.update(chunk)
        receipt = dict(schema=SCHEMA, sha256=digest.hexdigest(), ports=streets, entries=len(names),
                       language='ja', translated=text.changed, records=len(text.template), audio=bool(renderer),
                       modern=bool(soundfont))
        for filename, data in ((TEMPLATE, text.template), ('receipt.json', receipt)):
            path = stage / filename
            raw = document(data)
            path.write_bytes(raw)
            if path.read_bytes() != raw:
                raise OSError('Incomplete text or receipt output')
        if output.exists():
            raise FileExistsError('Another import has already created this directory')
        stage.rename(output)
    return receipt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--steam', type=Path, required=True, help='Game installation folder or Daikoukai2.exe')
    parser.add_argument('--output', type=Path, required=True, help='New private directory outside the game')
    parser.add_argument('--translation', type=Path, help='Optional personal copy of translation-template.json')
    parser.add_argument('--renderer', type=Path, help='Trusted native ym2203-render built from tools/')
    parser.add_argument('--soundfont', type=Path, help='Optional General MIDI SoundFont for local arrangements')
    args = parser.parse_args()
    try:
        receipt = prepare(args.steam, args.output, renderer=args.renderer, soundfont=args.soundfont, translation=args.translation,
                          report=lambda step: print(step, flush=True))
    except (ValueError, OSError, KeyError, IndexError, StopIteration, struct.error,
            subprocess.SubprocessError, zipfile.BadZipFile) as error:
        print(f'Import failed: {error}', file=sys.stderr, flush=True)
        return 1
    print(json.dumps(receipt))
    return 0


if __name__ == '__main__':
    sys.exit(main())
