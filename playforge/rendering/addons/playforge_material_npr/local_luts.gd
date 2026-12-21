@tool
class_name PlayForgeNprLocalLuts
extends RefCounted

## Discovers local strip LUTs from caller-provided roots or environment variables
## and converts them to 16^3 .cube files.
## NPR_COLORAMA and NPR_AMPLIFY_LUT may point to strip LUT directories.

const LUT_SIZE := 16
const VARIANTS := ["Original", "Light", "Dark"]
const CACHE_DIR := "user://npr_colorama_luts"
const AMPLIFY_CACHE_DIR := "user://npr_amplify_luts"


static func list_paths(extra_roots: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	var paths := PackedStringArray()
	var roots: Array[String] = []
	for env_name in ["NPR_COLORAMA", "NPR_AMPLIFY_LUT"]:
		var env_root := OS.get_environment(env_name).strip_edges()
		if not env_root.is_empty():
			roots.append(_normalize_root(env_root))
	for extra in extra_roots:
		var trimmed := extra.strip_edges()
		if not trimmed.is_empty():
			roots.append(_normalize_root(trimmed))

	for root in roots:
		if not DirAccess.dir_exists_absolute(root):
			continue
		var folders: Array[String] = []
		for variant in VARIANTS:
			var variant_dir := root.path_join(variant)
			if DirAccess.dir_exists_absolute(variant_dir):
				folders.append(variant_dir)
		if folders.is_empty():
			folders.append(root)
		for folder in folders:
			_collect_strips(folder, paths)
	return paths


static func _normalize_root(raw_path: String) -> String:
	var path := raw_path
	if path.begins_with("res://") or path.begins_with("user://"):
		path = ProjectSettings.globalize_path(path)
	return path.replace("\\", "/").trim_suffix("/")


static func bake(path: String) -> String:
	if path.is_empty():
		return ""
	var source_path := path
	if source_path.begins_with("res://") or source_path.begins_with("user://"):
		source_path = ProjectSettings.globalize_path(source_path)
	var image := Image.load_from_file(source_path)
	if image == null or image.is_empty() or not _is_supported_strip(image.get_size()):
		return ""
	var amplify := _is_amplify_path(path)

	# Include image bytes as well as the normalized path so changed source data gets a fresh cache file.
	var cache_key := "%016x" % hash([source_path.to_lower(), image.get_data()])
	var cache_dir := AMPLIFY_CACHE_DIR if amplify else CACHE_DIR
	var relative_output := "%s/%s.cube" % [cache_dir, cache_key]
	if FileAccess.file_exists(relative_output):
		return relative_output

	var absolute_cache_dir := ProjectSettings.globalize_path(cache_dir)
	var mkdir_error := DirAccess.make_dir_recursive_absolute(absolute_cache_dir)
	if mkdir_error != OK and mkdir_error != ERR_ALREADY_EXISTS:
		return ""
	var file := FileAccess.open(relative_output, FileAccess.WRITE)
	if file == null:
		return ""

	file.store_line("TITLE \"PlayForge NPR %s LUT\"" % ("Amplify" if amplify else "Colorama"))
	file.store_line("LUT_3D_SIZE %d" % LUT_SIZE)
	file.store_line("DOMAIN_MIN 0.0 0.0 0.0")
	file.store_line("DOMAIN_MAX 1.0 1.0 1.0")
	# .cube stores red as the fastest changing coordinate.
	# Strip LUTs arrange blue slices horizontally and green samples vertically.
	for b in range(LUT_SIZE):
		for g in range(LUT_SIZE):
			for r in range(LUT_SIZE):
				var color := _strip_pixel(image, r, g, b)
				file.store_line("%.8f %.8f %.8f" % [color.r, color.g, color.b])
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(relative_output))
		return ""
	return relative_output


static func _collect_strips(folder: String, paths: PackedStringArray) -> void:
	var files := DirAccess.get_files_at(folder)
	files.sort()
	for file_name in files:
		if file_name.get_extension().to_lower() != "png":
			continue
		var path := folder.path_join(file_name)
		var image := Image.load_from_file(path)
		if image != null and not image.is_empty() and _is_supported_strip(image.get_size()):
			paths.append(path)
	var subfolders := DirAccess.get_directories_at(folder)
	subfolders.sort()
	for subfolder in subfolders:
		_collect_strips(folder.path_join(subfolder), paths)


static func _is_supported_strip(size: Vector2i) -> bool:
	return size.y == LUT_SIZE and size.x == LUT_SIZE * LUT_SIZE or size == Vector2i(1024, 32)


static func _is_amplify_path(path: String) -> bool:
	var normalized := path.replace("\\", "/").to_lower()
	return normalized.contains("amplify")


static func _strip_pixel(image: Image, r: int, g: int, b: int) -> Color:
	# Sample each source axis across its full range, including both endpoints.
	# 1024x32 strips are 32^3; the baker consumes a 16^3 cube.
	var source_size := image.get_height()
	var rr := roundi(float(r) * float(source_size - 1) / float(LUT_SIZE - 1))
	var gg := roundi(float(g) * float(source_size - 1) / float(LUT_SIZE - 1))
	var bb := roundi(float(b) * float(source_size - 1) / float(LUT_SIZE - 1))
	return image.get_pixel(bb * source_size + rr, gg)
