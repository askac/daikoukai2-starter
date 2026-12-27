"""Shared package layout for the player ZIP builder and installer."""

import re

MANIFEST = 'update.json'
SCHEMA = 'starter-update-v1'
BASE_SCHEMA = 'starter-base-v1'
# The optional importer also reads the Japanese UI catalog and the cache format.
SHARED = {'src/ui/ja.json', 'tools/import_format.json'}
CONVERTERS = {'tools/ym2203-render.exe', 'third_party/ymfm/LICENSE', 'tools/resource_codecs/LICENSE'}
# Keep the source launcher in the legacy v1 layout only. Base starts from Play.exe.
DEV_ONLY = {'Play.cmd', 'tools/start.ps1', 'tools/update.py', 'tools/release_files.py'}
GUIDE = 'docs/START-HERE.html'
BESIDE_APP = {'Play.cmd', 'Update.cmd', 'ai_translation_prompt.md'}
REQUIRED = {
    *BESIDE_APP, GUIDE, 'LICENSE', 'project.godot', 'third_party/ymfm/LICENSE',
    'src/ui/ja.json', 'src/ui/extra.jsonl', 'src/ui/brass-frame.png', 'src/ui/harbor-engravings.png',
    'src/ui/carrack.ico', 'src/ui/carrack.png',
    'src/main.tscn', 'src/steam_import.tscn', 'src/port.tscn', 'src/sailing.tscn',
    'tools/resource_codecs/LICENSE', 'tools/ym2203-render.exe', 'tools/runtime.json',
    'tools/release_files.py', 'tools/update.ps1', 'tools/update.py', 'src/ui/update_panel.gd', 'src/ui/update_panel.tscn',
    'tools/start.ps1', 'tools/starter.py', 'tools/check_audio.py', 'tools/check_starter.gd',
    'tools/import_steam.py', 'docs/language-placeholder.json',
    'docs/translation.html', 'docs/scene.md', 'docs/showcase/language-settings.webp',
}
# Only explicitly listed examples and artwork may accompany the runtime.
RUNTIME = re.compile(r'src/(?:ui/)?[\w-]+\.(?:gd|tscn|tres|gdshader)'
                     r'|art/rooms/\d+/[a-z_]+\.webp'
                     r'|tools/(?:resource_codecs/)?\w+\.py')


def destination(name):
    if name in BESIDE_APP:
        return name
    if name == GUIDE:
        return 'START-HERE.html'
    if name in REQUIRED or (RUNTIME.fullmatch(name) and name != 'tools/build_release.py'):
        return 'app/' + name
    return None


def converter(name):
    return name in CONVERTERS or name.startswith('tools/') and name.endswith('.py')


def managed(name):
    if name == 'START-HERE.html' or name in BESIDE_APP:
        return True
    return name.startswith('app/') and destination(name[4:]) == name
