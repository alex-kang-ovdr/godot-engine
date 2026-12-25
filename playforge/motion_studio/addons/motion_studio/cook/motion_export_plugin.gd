@tool
class_name MotionExportPlugin
extends EditorExportPlugin

# Replaces MotionFlow v6 Authoring JSONs with cooked Godot binary .res assets on Export,
# and strips editor-only sidecars (*.layout.json, .locks/, migration_map.json).

const Cooker = preload("res://addons/motion_studio/cook/motion_cooker.gd")

var _manifest_cooked := false

func _get_name() -> String:
	return "MotionStudioCookExportPlugin"

func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
	_manifest_cooked = false
	var res: Dictionary = Cooker.cook_all()
	if not bool(res.get("ok", false)):
		push_error("MotionExportPlugin cook_all failed: " + str(res.get("errors", [])))
	else:
		_manifest_cooked = true
		var man_abs := ProjectSettings.globalize_path("res://.cooked/deploy_manifest.res")
		if FileAccess.file_exists(man_abs):
			add_file("res://.cooked/deploy_manifest.res", FileAccess.get_file_as_bytes(man_abs), false)

func _export_file(path: String, _type: String, _features: PackedStringArray) -> void:
	if "/Content/Layouts/" in path or path.ends_with(".layout.json"):
		skip()
		return
	if "/.locks/" in path or path.ends_with("migration_map.json"):
		skip()
		return
	if path.ends_with(".st.json") and "/Content/StateMachines/" in path:
		skip()
		return
	if path.ends_with(".ragdoll.json") and "/Content/Ragdolls/" in path:
		var rag_json = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path(path)))
		if rag_json is Dictionary:
			var r_path := "res://.cooked/Ragdolls/%s.ragdoll.res" % str(rag_json.get("id", ""))
			var r_abs := ProjectSettings.globalize_path(r_path)
			if FileAccess.file_exists(r_abs):
				add_file(r_path, FileAccess.get_file_as_bytes(r_abs), false)
		skip()
		return
	if path.ends_with(".character.json") and "/Content/Characters/" in path:
		var ch_json = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path(path)))
		if ch_json is Dictionary:
			var cid := str(ch_json.get("id", ""))
			for p in [
				"res://.cooked/Characters/%s.character.res" % cid,
				"res://.cooked/StateMachines/%s.st.res" % cid,
			]:
				var a := ProjectSettings.globalize_path(p)
				if FileAccess.file_exists(a):
					add_file(p, FileAccess.get_file_as_bytes(a), false)
		skip()
		return
