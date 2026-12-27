"""Godot SCons profile for the 2D Windows player. See docs/materials.md."""

optimize = "size"
use_static_cpp = True
disable_3d = True
disable_physics_2d = True
disable_physics_3d = True
disable_navigation_2d = True
disable_navigation_3d = True
disable_xr = True
# The existing updater probes a staged project with --path and --script.
disable_path_overrides = False
opengl3 = True
vulkan = False
angle = False
accesskit = False
modules_enabled_by_default = False
module_gdscript_enabled = True
module_freetype_enabled = True
module_text_server_adv_enabled = True
module_interactive_music_enabled = True
module_mbedtls_enabled = True
module_ogg_enabled = True
module_vorbis_enabled = True
module_regex_enabled = True
# Godot renders its built-in control icons from SVG, including the SpinBox arrows.
module_svg_enabled = True
module_webp_enabled = True
module_zip_enabled = True
