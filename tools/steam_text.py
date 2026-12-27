"""Decode native Japanese text and apply optional private UTF-8 edits by record ID."""

import hashlib
import json
import re

from import_combat import DUEL_LABELS
from import_materials import MAX_INPUT_BYTES, ROOT
from import_opening import RANK_TITLE
from import_scenario_media import DIALOGUE, RECAP, ending_line
from import_scenarios import BANKS, convert_bank
from resource_codecs.archives import extract_entry
from scenario_format import WORD, DWORD


# Preserve the original substitutions, name delimiters and display commands.
# Numeric and printf arguments are positional. Text itself never selects a branch.
TOKENS = re.compile(r'\$(?:[dr]\d\d|[ns])|\$|%(?:-?\d*(?:\.\d+)?l?[sduwf]|%)|%|\x1b[BCF]\d|[\x00-\x09\x0b-\x1f]|\u00a7')


def unique_keys(items):
    result = {}
    for key, value in items:
        if key in result:
            raise ValueError('Duplicate key in personal translation')
        result[key] = value
    return result


def personal_edits(path):
    return read_draft(path)[1]


def read_draft(path):
    """Return the original bytes and edits from a single bounded read."""
    if not path:
        return b'', {}
    with path.open('rb') as handle:
        data = handle.read(MAX_INPUT_BYTES + 1)
    if len(data) > MAX_INPUT_BYTES:
        raise ValueError('Personal translation file too large')
    edits = json.loads(data.decode('utf-8-sig'), object_pairs_hook=unique_keys)
    if not isinstance(edits, dict):
        raise ValueError('Expected a personal translation object')
    return data, edits


def checked_edit(key, original, entry):
    if entry == {'ja': '', 'text': ''}:
        return ''
    if (not isinstance(entry, dict) or set(entry) != {'ja', 'text'}
            or entry['ja'] != original or not isinstance(entry['text'], str)):
        raise ValueError(f'Invalid or outdated personal translation at {key}')
    value = entry['text']
    if value and (not value.strip() or TOKENS.findall(value) != TOKENS.findall(original)
                  or any(0xd800 <= ord(c) <= 0xdfff for c in value)):
        raise ValueError(f'Invalid text or changed placeholders at {key}')
    return value


class Text:
    def __init__(self, edits):
        self.edits = edits
        self.template = {}
        self.changed = 0
        self.choices = set()

    def line(self, key, raw):
        original = raw.decode('cp932')
        if key in self.template:
            raise ValueError(f'Duplicate Japanese record {key}')
        self.template[key] = dict(ja=original, text='')
        if key not in self.edits:
            return original
        value = checked_edit(key, original, self.edits[key])
        if not value:
            return original
        self.changed += 1
        return value

    def bank(self, name, data):
        field = DWORD if name.endswith('.MES') else WORD
        if len(data) < field.size:
            raise ValueError(f'Truncated directory in {name}')
        first = field.unpack_from(data)[0]
        if not field.size <= first < len(data) or first % field.size:
            raise ValueError(f'Invalid directory in {name}')
        bounds = [pos for pos, in field.iter_unpack(data[:first])] + [len(data)]
        rows = {}
        for index, (start, stop) in enumerate(zip(bounds, bounds[1:])):
            if not start < stop <= len(data):
                raise ValueError(f'Invalid record in {name} at {index}')
            record = data[start:stop]
            count = 1
            if name == 'MENU.DAT':
                if len(record) < 2 or not record[0] or not record[1]:
                    raise ValueError(f'Invalid menu header at {index}')
                count, record = record[1], record[2:]
            parts = record.split(b'\0')
            if len(parts) <= count or any(parts[count:]):
                raise ValueError(f'Invalid strings in {name} at {index}')
            rows[str(index)] = [self.line(f'{name}/{index}/{i}', parts[i]) for i in range(count)]
        return dict(file=name, translations=rows)

    def check_choices(self, bank, program):
        # SNDT C9 assigns one answer index per line in the selected message.
        for block in program['blocks']:
            for section in block['subblocks']:
                for op in section['instructions']:
                    if op['op'] != 'choose_message_option':
                        continue
                    index = str(op['message_id'])
                    key = f"{bank['file']}/{index}/0"
                    self.choices.add(key)
                    choices = bank['translations'][index][0].split('\n')
                    if (len(choices) != len(self.template[key]['ja'].split('\n'))
                            or any(not label.strip() for label in choices)):
                        raise ValueError(f'Changed choice list at {key}')

    def main_strings(self, files, rules):
        main = files['MAIN.EXE']
        data = extract_entry(files['DATA1.LZW'], 15)
        records, world = rules['records'], rules['world']
        segment, layout = records['segment'], records['groups']
        strings = []
        pointers = set(records['goods'] + records['countries'] + records['guild_jobs'])
        pointers.update((records['income'], records['relations'], world['sea_events']['warning']))
        pointers.update(segment + offset for offset in world['shipyard']['materials'])
        for positions in DUEL_LABELS.values():
            pointers.update(positions)
        for pos in sorted(pointers):
            stop = main.find(b'\0', pos)
            if not segment <= pos < stop:
                raise ValueError(f'Invalid MAIN string pointer {pos:#x}')
            strings.append(dict(offset=pos, text=self.line(f'MAIN/{pos:#x}', main[pos:stop])))

        # DATA1 entry 15 initializes MAIN groups 3, 5, 10, 12 and 17.
        # Their fields are the two sailor names, contacts, designs, ports and items.
        fields = {3: ((0, 13), (13, 13)), 5: ((0, 13),), 10: ((0, 15),),
                  12: ((4, 17),), 17: ((0, 15),)}
        for group, slots in fields.items():
            base, stride = layout[group]['base'], layout[group]['stride']
            end = min((s['base'] for s in layout[:18] if s['base'] > base), default=records['end'])
            if not stride or (end - base) % stride or end - records['origin'] > len(data):
                raise ValueError(f'Unsupported MAIN record group {group}')
            for index, address in enumerate(range(base, end, stride)):
                for offset, size in slots:
                    pos = address - records['origin'] + offset
                    raw, zero, padding = data[pos:pos + size].partition(b'\0')
                    if not raw or not zero or any(padding) or offset + size > stride:
                        raise ValueError(f'Invalid MAIN name field {group}/{index}/{offset}')
                    value = self.line(f'DATA1/{group}/{index}/{offset}', raw)
                    strings.append(dict(offset=segment + address + offset, field_size=size, text=value))
        return strings

    def ending_strings(self, data):
        rows = []
        for start, end in (*DIALOGUE, *zip(RECAP, RECAP[1:])):
            while start < end:
                stop = data.find(b'\0', start, end)
                if stop <= start:
                    raise ValueError(f'Invalid END text at {start:#x}')
                rows.append(dict(offset=start, text=self.line(f'END/{start:#x}', data[start:stop])))
                start = stop + 1
        return rows

    def prepare(self, files, rules):
        banks = [self.bank(name, files[name]) for name in ('MENU.DAT', 'MESSAGE.DAT', *(b + '.MES' for b in BANKS))]
        for name, bank in zip(BANKS, banks[2:]):
            self.check_choices(bank, convert_bank(files[name + '.DAT'], name, len(bank['translations'])))
        sources = {'MAIN.EXE': self.main_strings(files, rules),
                   'END.EXE': self.ending_strings(files['END.EXE']), 'OPEN.EXE': []}
        executables = [dict(file=name, sha256=hashlib.sha256(files[name]).hexdigest(), strings=rows)
                       for name, rows in sources.items()]
        data = files['COLONY.DAT']
        stride = rules['records']['groups'][18]['stride']
        if not stride or len(data) % stride:
            raise ValueError('Invalid colony layout')
        colonies = []
        for i in range(0, len(data), stride):
            raw, zero, _ = data[i:i + 15].partition(b'\0')
            if not raw or not zero:
                raise ValueError('Invalid colony name')
            colonies.append(dict(offset=i, text=self.line(f'COLONY.DAT/{i // stride}', raw)))
        ranks = {}
        # DATA1 16 and 17 supply the two lists of rank titles.
        for entry in (16, 17):
            titles = extract_entry(files['DATA1.LZW'], entry)
            ranks[str(entry)] = [self.line(f'RANK/{entry}/{i}', field.partition(b'\0')[0])
                                 for i, (field,) in enumerate(RANK_TITLE.iter_unpack(titles))]
        if self.edits.keys() - self.template.keys():
            raise ValueError('Unknown record ID in personal translation')
        return dict(banks=banks, executables=executables, fixed_files=[dict(file='COLONY.DAT', strings=colonies)],
                    rank_titles=ranks)


class LinkedText(Text):
    """Pass record IDs through the converters, then resolve them at the ZIP boundary."""

    # Only the temporary conversion snapshot contains references. Never search
    # the player's prose for names, translated words or matching substrings.
    MARKER = '@record:'

    def __init__(self, edits):
        super().__init__({key: row for key, row in edits.items() if not key.startswith('UI/')})
        self.interface = {}
        if len(self.edits) != len(edits):
            reference = json.loads((ROOT / 'src/ui/ja.json').read_bytes())
            for key in edits.keys() - self.edits.keys():
                if key not in reference:
                    raise ValueError(f'Unknown interface record {key}')
                value = checked_edit(key, reference[key], edits[key])
                if value:
                    self.interface[key] = value
        self.values = {}
        self.bindings = {}

    def line(self, key, raw):
        self.values[key] = super().line(key, raw)
        return self.MARKER + key

    def check_choices(self, bank, program):
        rows = {i: [self.values[f"{bank['file']}/{i}/0"]] for i in bank['translations']}
        super().check_choices(dict(file=bank['file'], translations=rows), program)

    def resolve(self, name, raw):
        if not name.endswith('.json') or self.MARKER.encode() not in raw:
            return raw
        entries = []

        def visit(value, path):
            if isinstance(value, dict):
                return {k: visit(v, [*path, k]) for k, v in value.items()}
            if isinstance(value, list):
                return [visit(v, [*path, i]) for i, v in enumerate(value)]
            if not isinstance(value, str) or self.MARKER not in value:
                return value
            # Fleet display names combine two separately editable fields.
            fields = value.split('・')
            keys = [field.removeprefix(self.MARKER) for field in fields]
            if not all(field.startswith(self.MARKER) for field in fields) or not all(k in self.values for k in keys):
                raise ValueError(f'Unresolved text reference in {name} at {path}')
            entries.append([path, keys])
            result = '・'.join(self.values[key] for key in keys)
            if path[0] == 'dialogue':
                return ending_line(result)
            return result.strip() if path == ['sea_events', 'warning'] else result

        doc = visit(json.loads(raw), [])
        self.bindings[name] = entries
        return (json.dumps(doc, ensure_ascii=False, separators=(',', ':')) + '\n').encode('utf-8')
