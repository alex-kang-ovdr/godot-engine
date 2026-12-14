@tool
extends RefCounted
## Shared Korean-capable UI Font loader for PlayForge Motion Studio.
## Loads the bundled Pretendard OFL subset directly from TTF bytes so Korean glyphs
## render sharply in BOTH native Godot Desktop and Godot Web Editor (WASM) — where
## OS SystemFont is unavailable and Godot's built-in editor font lacks Hangul glyphs.

const BUNDLED_FONT_PATH := "res://addons/playforge_motion/resources/motion_ui_kr.ttf"

static var _ui_font: FontFile = null
static var _loaded_attempted: bool = false


static func get_ui_font() -> Font:
	if _ui_font != null:
		return _ui_font
	if not _loaded_attempted:
		_loaded_attempted = true
		if FileAccess.file_exists(BUNDLED_FONT_PATH):
			var bytes: PackedByteArray = FileAccess.get_file_as_bytes(BUNDLED_FONT_PATH)
			if not bytes.is_empty():
				var ff := FontFile.new()
				ff.data = bytes
				ff.font_name = "PlayForge Motion UI KR"
				ff.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
				ff.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
				ff.hinting = TextServer.HINTING_LIGHT
				ff.multichannel_signed_distance_field = false
				ff.generate_mipmaps = false
				_ui_font = ff
				return _ui_font
	if not OS.has_feature("web"):
		var sf := SystemFont.new()
		sf.font_names = PackedStringArray(["Pretendard", "Noto Sans CJK KR", "Malgun Gothic", "Apple SD Gothic Neo", "Arial"])
		return sf
	return ThemeDB.fallback_font


static func _append_fallback(base_font: Font, kr_font: Font) -> void:
	if base_font == null or kr_font == null or base_font == kr_font:
		return
	var current: Array[Font] = base_font.fallbacks.duplicate()
	for existing in current:
		if existing == kr_font:
			return
		if existing is FontFile and kr_font is FontFile and (existing as FontFile).font_name == (kr_font as FontFile).font_name:
			return
	current.append(kr_font)
	base_font.fallbacks = current


static func install_editor_korean_fallbacks(editor_theme: Theme) -> bool:
	var kr_font: Font = get_ui_font()
	if editor_theme == null or kr_font == null or kr_font == ThemeDB.fallback_font:
		return false
	if editor_theme.default_font != null:
		_append_fallback(editor_theme.default_font, kr_font)
	var font_names := [
		"main", "main_bold", "main_msdf", "main_bold_msdf",
		"title", "bold", "italic", "bold_italic",
		"source", "status_source", "output_source", "expression",
		"doc", "doc_bold", "doc_italic", "doc_source", "doc_title", "doc_keyboard",
	]
	for fname in font_names:
		if editor_theme.has_font(fname, "EditorFonts"):
			var f: Font = editor_theme.get_font(fname, "EditorFonts")
			_append_fallback(f, kr_font)
	# Also ensure ThemeDB fallback_font has Korean fallback for any custom _draw() calls
	if ThemeDB.fallback_font != null:
		_append_fallback(ThemeDB.fallback_font, kr_font)
	return true
