class_name PlayForgeMaterialRegistry
extends RefCounted

## Soft-discovery registry for optional PlayForge Material addons.
## Never preloads or hard-depends on sibling addon folders.

const ADDON_IDS := {
	"yebis": "playforge_material_yebis",
	"npr": "playforge_material_npr",
	"fortlab": "playforge_material_fortlab",
	"unreal": "playforge_material_unreal",
}


static func has_addon(key: String) -> bool:
	if not ADDON_IDS.has(key):
		return false
	var folder: String = ADDON_IDS[key]
	return ResourceLoader.exists("res://addons/%s/plugin.cfg" % folder) or FileAccess.file_exists("res://addons/%s/plugin.cfg" % folder)


static func available_addons() -> Dictionary:
	var result := {}
	for key in ADDON_IDS:
		result[key] = has_addon(key)
	return result


static func installed_keys() -> PackedStringArray:
	var keys := PackedStringArray()
	for key in ADDON_IDS:
		if has_addon(key):
			keys.append(key)
	keys.sort()
	return keys


static func load_script(key: String, rel_path: String) -> Script:
	if not has_addon(key):
		return null
	var folder: String = ADDON_IDS[key]
	var full_path := "res://addons/%s/%s" % [folder, rel_path.trim_prefix("/")]
	if not ResourceLoader.exists(full_path):
		return null
	return load(full_path) as Script
