"""Prepare local material catalogs without a game executable or emulator."""

import argparse
import hashlib
import json
from pathlib import Path

from resource_codecs.archives import extract_entry, read_archive


ROOT = Path(__file__).resolve().parents[1]
ARCHIVE_MARKERS = (b'LW11', b'LS10', b'LS11')
MAX_INPUT_BYTES = 64 * 1024 * 1024


def verified_bytes(path, item):
    if isinstance(path, bytes):
        data = path
    else:
        with path.open('rb') as handle:
            data = handle.read(MAX_INPUT_BYTES + 1)
    if len(data) > MAX_INPUT_BYTES or hashlib.sha256(data).hexdigest() != item['sha256']:
        raise ValueError('Source size or digest differs from the material manifest')
    return data


def load_text(source, manifest):
    # Older development snapshots have no selector, or no digest list.
    name = manifest.get('text_source', 'poc.zh-TW.json')
    if name not in ('poc.zh-TW.json', 'native.json'):
        raise ValueError('Unknown text source')
    path = source / 'localization' / name
    if 'localization' not in manifest and 'text_source' not in manifest:
        return json.loads(path.read_text(encoding='utf-8'))
    entries = [item for item in manifest['localization'] if item['name'] == name]
    if len(entries) != 1:
        raise ValueError('Missing or ambiguous text source')
    return json.loads(verified_bytes(path, entries[0]))


def prepare(source, *, include_entries=True):
    provenance = json.loads((source / 'provenance.json').read_text(encoding='utf-8'))
    if provenance.get('schema') != 'daikoukai2-material-source-v1':
        raise ValueError('Unsupported source manifest')
    translation = load_text(source, provenance)
    banks = {bank['file']: bank['translations'] for bank in translation['banks']}
    output, resources, seen = {}, [], set()
    for index, item in enumerate(provenance['files']):
        name = item['name']
        if (not isinstance(name, str) or not name or name in seen
                or any(char in name for char in '/\\:') or name in ('.', '..')
                or Path(name).suffix.lower() in ('.exe', '.com', '.sys', '.hdi', '.dll')):
            raise ValueError('Unsafe, duplicate or executable material name')
        seen.add(name)
        path = source / 'files' / name
        data = verified_bytes(path, item)
        record = dict(id=index, name=name, bytes=len(data), sha256=item['sha256'], kind='data')
        if name in banks:
            record['text_bank'] = name
        if data[:4] in ARCHIVE_MARKERS:
            entries = read_archive(data)
            record['kind'] = 'archive'
            record['entries'] = []
            for entry in entries:
                if not include_entries:
                    record['entries'].append(dict(index=entry['index'], name=entry['name'], bytes=entry['unpacked']))
                    continue
                # Archive display names never determine filesystem paths.
                relative = f'entries/{index:03d}/{entry["index"]:04d}.bin'
                payload = extract_entry(data, entry['index'])
                output[relative] = payload
                record['entries'].append(dict(index=entry['index'], name=entry['name'],
                                               bytes=len(payload), path=relative))
        resources.append(record)
    catalog = dict(schema='daikoukai2-materials-v1', resources=resources,
                   source_game_role='materials_only', runtime_requires_emulator=False)
    texts = dict(schema='daikoukai2-texts-v1', encoding='utf-8', banks=banks,
                 executable_text=[dict(file=item['file'], strings=item['strings'])
                                  for item in translation.get('executables', [])])
    for name, document in (('catalog.json', catalog), ('texts.json', texts)):
        output[name] = (json.dumps(document, indent=2, ensure_ascii=False) + '\n').encode('utf-8')
    return output, catalog


def write_output(output, files):
    if output.exists():
        raise FileExistsError('Use a new output directory; existing materials are preserved')
    output.mkdir(parents=True)
    for relative, data in files.items():
        path = output / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open('xb') as handle:
            if handle.write(data) != len(data):
                raise OSError('Incomplete material write')
        if path.read_bytes() != data:
            raise OSError('Material output readback differs')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'assets/source')
    parser.add_argument('--output', type=Path, default=ROOT / 'assets/generated')
    args = parser.parse_args()
    files, catalog = prepare(args.source)
    write_output(args.output, files)
    print(json.dumps(dict(resources=len(catalog['resources']), files=len(files),
                          output=str(args.output), readback_verified=True)))


if __name__ == '__main__':
    main()
