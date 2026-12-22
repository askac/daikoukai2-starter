"""Exercise local Japanese import boundaries without including any game text or assets."""

import hashlib
import json
import os
from pathlib import Path
import struct
import sys
import tempfile
import unittest
from unittest import mock
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import import_steam
from import_main_rules import extract
from import_scenarios import BANKS
from steam_resources import GAME, ROOT_FILES, pe_resources, read_game, sectors, unpack_resource
from steam_text import LinkedText, Text, TOKENS, checked_edit, personal_edits


class SteamTextTests(unittest.TestCase):
    def test_offline_translation_guide_uses_game_format(self):
        docs = Path(__file__).resolve().parents[1] / 'docs'
        page = (docs / 'translation.html').read_text(encoding='utf-8')
        self.assertIn(f'const tokens = /{TOKENS.pattern}/g', page)
        scene = (docs / 'scene.md').read_text(encoding='utf-8')
        exercise = json.loads(scene.split('```json\n')[1].split('```')[0])
        self.assertTrue(exercise)
        for key, entry in exercise.items():
            self.assertTrue(key.startswith('DEMO/'))
            self.assertTrue(entry['ja'])
            self.assertEqual(checked_edit(key, entry['ja'], entry), '')
        self.assertEqual(len(exercise['DEMO/choice']['ja'].splitlines()), 2)

    def test_japanese_default_and_partial_edit(self):
        menu = b'\x00\x02\x09\x02' + '\u3042'.encode('cp932') + b'\0B\0'
        key = 'MENU.DAT/0/1'
        japanese = Text({})
        data = japanese.bank('MENU.DAT', menu)
        self.assertEqual(data['translations'], {'0': ['\u3042', 'B']})
        self.assertEqual(japanese.template[key], {'ja': 'B', 'text': ''})
        edited = Text({key: {'ja': 'B', 'text': 'A longer label \u6e2c\u8a66'}})
        self.assertEqual(edited.bank('MENU.DAT', menu)['translations']['0'], ['\u3042', 'A longer label \u6e2c\u8a66'])
        self.assertEqual(edited.changed, 1)
        self.assertEqual(edited.template, japanese.template)

    def test_dword_banks_and_format_tokens(self):
        data = struct.pack('>II', 8, 10) + b'A\0$d01 $r32 $n\0'
        text = Text({})
        lines = text.bank('SNR0.MES', data)
        self.assertEqual(lines['translations']['1'], ['$d01 $r32 $n'])
        self.assertEqual(Text(text.template).bank('SNR0.MES', data), lines)
        for value in ('$d01 $r32', '$d01 $r31 $n', '$d01 $r32 $n %s', '$d01 $r32 $n\0', None, ' '):
            with self.subTest(value=value), self.assertRaises(ValueError):
                Text({'SNR0.MES/1/0': dict(ja='$d01 $r32 $n', text=value)}).bank('SNR0.MES', data)
        with self.assertRaises(ValueError):
            Text({'x': dict(ja='old', text='new')}).line('x', b'updated')
        with self.assertRaises(ValueError):
            Text({'x': dict(ja='%s %ld', text='%ld %s')}).line('x', b'%s %ld')

    def test_malformed_banks(self):
        for menu in (b'', b'\0\1X', b'\0\2', b'\0\2\1\0', b'\0\4\0\4AA', b'\0\2\1\2A\0',
                     b'\0\2\1\1A\0B', b'\0\2\1\1\x82\0'):
            with self.subTest(menu=menu), self.assertRaises(ValueError):
                Text({}).bank('MENU.DAT', menu)

    def test_scenario_choices_keep_their_answer_indices(self):
        data = struct.pack('>I', 4) + b'A\nB\0'
        program = dict(blocks=[dict(subblocks=[dict(instructions=[
            dict(op='choose_message_option', message_id=0)])])])
        for value in ('First\nSecond', 'One', 'One\n', 'One\nTwo\nThree'):
            with self.subTest(text=value):
                text = Text({'SNR1.MES/0/0': dict(ja='A\nB', text=value)})
                bank = text.bank('SNR1.MES', data)
                if value == 'First\nSecond':
                    text.check_choices(bank, program)
                else:
                    with self.assertRaisesRegex(ValueError, 'choice list'):
                        text.check_choices(bank, program)

    def test_private_edit_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'personal.json'
            path.write_text('{"key":{"ja":"A","text":"B"}}', encoding='utf-8-sig')
            self.assertEqual(Text(personal_edits(path)).line('key', b'A'), 'B')
            for data in ('[]', '{', '{"key":{},"key":{}}', '{"key":{"text":"","text":"B"}}'):
                path.write_text(data, encoding='utf-8')
                with self.assertRaises(ValueError):
                    personal_edits(path)

    def test_language_examples_and_interface(self):
        root = Path(__file__).resolve().parents[1]
        example = personal_edits(root / 'docs/language-placeholder.json')
        self.assertTrue(example and all(row == dict(ja='', text='') for row in example.values()))
        self.assertFalse(LinkedText(example).interface)
        reference = json.loads((root / 'src/ui/ja.json').read_bytes())
        key = next(k for k in example if k.startswith('UI/'))
        ui = LinkedText({key: dict(ja=reference[key], text='Embark')})
        self.assertEqual(ui.interface, {key: 'Embark'})
        self.assertFalse(ui.edits)
        for invalid in ({'UI/bad': dict(ja='', text='')}, {key: dict(ja='', text='Embark')},
                        {key: dict(ja=reference[key], text='%d')}):
            with self.assertRaises(ValueError):
                LinkedText(invalid)
        self.assertEqual(checked_edit(key, '%.1f%%', dict(ja='%.1f%%', text='Rate %.1f%%')), 'Rate %.1f%%')
        with self.assertRaises(ValueError):
            checked_edit(key, '%.1f%%', dict(ja='%.1f%%', text='Rate %.2f%%'))

    def test_link_records_by_id_even_when_labels_match(self):
        text = LinkedText({'second': dict(ja='same', text='@record:first')})
        first, second = [text.line(key, b'same') for key in ('first', 'second')]
        raw = json.dumps(dict(rows=[first, second, first + '\u30fb' + second, 'same'])).encode()
        rows = json.loads(text.resolve('data.json', raw))['rows']
        self.assertEqual(rows, ['same', '@record:first', 'same\u30fb@record:first', 'same'])
        self.assertEqual(text.bindings['data.json'], [[['rows', 0], ['first']], [['rows', 1], ['second']],
                                                     [['rows', 2], ['first', 'second']]])
        self.assertEqual(text.resolve('data.bin', raw), raw)
        with self.assertRaises(ValueError):
            text.resolve('bad.json', b'{"field":"@record:missing"}')

    def test_linked_choices_validate_the_personal_edit(self):
        data = struct.pack('>I', 4) + b'A\nB\0'
        program = dict(blocks=[dict(subblocks=[dict(instructions=[
            dict(op='choose_message_option', message_id=0)])])])
        key = 'SNR1.MES/0/0'
        text = LinkedText({key: dict(ja='A\nB', text='Lost')})
        with self.assertRaisesRegex(ValueError, 'choice list'):
            text.check_choices(text.bank('SNR1.MES', data), program)
        text = LinkedText({})
        text.check_choices(text.bank('SNR1.MES', data), program)
        self.assertEqual(text.choices, {key})


class SteamImportTests(unittest.TestCase):
    def test_optional_soundfont_needs_render_tools(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            output = root / 'cache'
            with self.assertRaisesRegex(ValueError, 'renderer'):
                import_steam.prepare(root, output, soundfont=root / 'missing.sf2')
            with self.assertRaisesRegex(ValueError, 'SoundFont'):
                import_steam.prepare(root, output, renderer=Path(__file__), soundfont=root / 'missing.sf2')
            with mock.patch.object(import_steam.shutil, 'which', return_value=None), \
                    self.assertRaisesRegex(ValueError, 'fluidsynth'):
                import_steam.prepare(root, output, renderer=Path(__file__), soundfont=Path(__file__))
            self.assertFalse(output.exists())

    def test_wrong_or_truncated_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            with self.assertRaisesRegex(ValueError, GAME):
                read_game(root)
            binary = root / GAME
            for data in (b'no', b'MZ', b'MZ' + bytes(58) + b'\xff' * 4):
                binary.write_bytes(data)
                with self.assertRaises(ValueError):
                    import_steam.prepare(root, root / 'cache')
                self.assertEqual(binary.read_bytes(), data)
                self.assertFalse((root / 'cache').exists())
            with self.assertRaises(ValueError):
                read_game(root / 'launcher.exe')

    def test_incomplete_or_existing_cache_is_never_published(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            dest = root / 'cache'
            with mock.patch.object(import_steam, 'read_game', return_value={}), \
                    mock.patch.object(import_steam, 'build', side_effect=ValueError('Interrupted')):
                with self.assertRaisesRegex(ValueError, 'Interrupted'):
                    import_steam.prepare(root, dest)
            self.assertEqual(list(root.iterdir()), [])
            dest.mkdir()
            (dest / 'keep.txt').write_bytes(b'keep')
            with self.assertRaises(FileExistsError):
                import_steam.prepare(root, dest)
            self.assertEqual((dest / 'keep.txt').read_bytes(), b'keep')

    def test_invalid_resource_or_disk_headers(self):
        for payload in (b'', bytes(13), struct.pack('<IIIB', 1, 1, 0, 0),
                        struct.pack('<IIIB', 1, 0xffffffff, 0, 0)):
            with self.assertRaises(ValueError):
                unpack_resource(payload)
        with self.assertRaises(ValueError):
            sectors(bytes(1024))

    @unittest.skipUnless(os.getenv('DAIKOUKAI2_STEAM'), 'Local Japanese Steam installation required')
    def test_local_game_and_native_cache(self):
        folder = Path(os.environ['DAIKOUKAI2_STEAM'])
        path = folder / GAME if folder.is_dir() else folder
        raw = path.read_bytes()
        resources = pe_resources(raw)
        cfg = resources['CFG']
        self.assertTrue(unpack_resource(cfg))
        for data in (cfg[:-1], cfg + b'\0', cfg[:8] + bytes([cfg[8] ^ 1]) + cfg[9:]):
            with self.assertRaises(ValueError):
                unpack_resource(data)
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / 'native'
            result = import_steam.prepare(folder, output)
            self.assertEqual(result['translated'], 0)
            self.assertEqual(result['ports'], 100)
            self.assertEqual(path.read_bytes(), raw)
            self.assertEqual({p.name for p in output.iterdir()}, {import_steam.PACK, import_steam.TEMPLATE, 'receipt.json'})
            pack = output / import_steam.PACK
            self.assertEqual(result['sha256'], hashlib.sha256(pack.read_bytes()).hexdigest())
            template = json.loads((output / import_steam.TEMPLATE).read_bytes())
            self.assertTrue(all(entry['text'] == '' for entry in template.values()))
            with zipfile.ZipFile(pack) as archive:
                self.assertIsNone(archive.testzip())
                self.assertEqual(len(archive.namelist()), result['entries'])
                self.assertTrue(all(f.startswith(import_steam.PREFIX) and Path(f).suffix in {'.png', '.json', '.bin'}
                                    for f in archive.namelist()))

                def doc(name):
                    return json.loads(archive.read(import_steam.PREFIX + name + '.json'))

                index = doc('language')
                self.assertEqual({key for rows in index['files'].values() for _, keys in rows for key in keys},
                                 set(template))
                self.assertFalse(index['interface'])
                self.assertTrue(index['choices'] and set(index['choices']) <= set(template))
                for name, rows in index['files'].items():
                    data = json.loads(archive.read(import_steam.PREFIX + name))
                    self.assertEqual(len(rows), len({tuple(path) for path, _ in rows}))
                    for location, keys in rows:
                        value = data
                        for field in location:
                            value = value[field]
                        self.assertIsInstance(value, str)
                        self.assertNotIn(LinkedText.MARKER, value)
                        self.assertIn(len(keys), (1, 2))
                texts = doc('texts')['banks']
                for bank in BANKS:
                    ids = texts[bank + '.MES']
                    self.assertEqual(len(ids), doc('scenarios/programs/' + bank)['message_count'])
                    self.assertEqual(ids['0'][0], template[bank + '.MES/0/0']['ja'])
                self.assertEqual(doc('world/world')['ports'][0]['name'], template['DATA1/12/0/4']['ja'])
                self.assertEqual(doc('scenarios/joao/opening')['given_name'], template['DATA1/3/0/0']['ja'])
                self.assertEqual(doc('combat/combat')['people']['0']['name'], template['DATA1/3/0/0']['ja'])
                excluded = {f for names in ROOT_FILES for f in names if f.endswith('.EXE')}
                self.assertFalse(excluded.intersection(row['name'] for row in doc('catalog')['resources']))

            # Re-open a full local draft, with just one translated entry.
            key = 'MENU.DAT/9/0'
            draft = Path(tmp) / 'my.personal.json'
            template[key]['text'] = 'Personal label'
            draft.write_text(json.dumps(template, ensure_ascii=False), encoding='utf-8-sig')
            before = draft.read_bytes()
            files = read_game(path)
            edited = Text(personal_edits(draft))
            localized = edited.prepare(files, extract(files['MAIN.EXE']))
            menu = next(bank for bank in localized['banks'] if bank['file'] == 'MENU.DAT')
            self.assertEqual(menu['translations']['9'][0], template[key]['text'])
            self.assertEqual(edited.changed, 1)
            self.assertEqual(draft.read_bytes(), before)
            self.assertEqual(edited.template, json.loads((output / import_steam.TEMPLATE).read_bytes()))


if __name__ == '__main__':
    unittest.main()
