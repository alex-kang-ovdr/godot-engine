extends Node
## Captures real GPU-rendered (1440x900) evidence screenshots of the 47-Demo Havok vs Godot
## 1:1 comparison viewer (Hero 85-bone + Soldier 114-bone M4, Overlap & Side-by-Side).

const CompareScene = preload("res://havok_47_compare.tscn")
const OUT_DIR := "res://docs/screenshots_havok_47"


func _ready() -> void:
	call_deferred("_capture_all")


func _settle(frames: int = 5) -> void:
	for _i in frames:
		await get_tree().process_frame


func _save_shot(filename: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		push_error("Empty capture for " + filename)
		return
	var abs_dir: String = ProjectSettings.globalize_path(OUT_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var abs_file: String = abs_dir.path_join(filename)
	var err: int = img.save_png(abs_file)
	print("CAPTURED: %s (%dx%d) err=%d" % [filename, img.get_width(), img.get_height(), err])


func _capture_all() -> void:
	var viewer: Node = CompareScene.instantiate()
	add_child(viewer)
	await _settle(6)
	viewer.set("playing", false)

	var shots: Array = [
		{"file": "01_hero_docking_blend_overlap.png", "demo": 0, "kf": 5, "sbs": false, "yaw": 0.55, "pitch": 0.22, "dist": 3.4},
		{"file": "02_hero_docking_blend_side_by_side.png", "demo": 0, "kf": 5, "sbs": true, "yaw": 0.28, "pitch": 0.22, "dist": 3.5},
		{"file": "03_hero_foot_ik_overlap.png", "demo": 8, "kf": 24, "sbs": false, "yaw": 0.72, "pitch": 0.24, "dist": 3.6},
		{"file": "04_soldier_clip_modes_overlap.png", "demo": 14, "kf": 16, "sbs": false, "yaw": 0.85, "pitch": 0.20, "dist": 3.2},
		{"file": "05_soldier_blender_gen_side_by_side.png", "demo": 13, "kf": 26, "sbs": true, "yaw": 0.65, "pitch": 0.22, "dist": 3.4},
		{"file": "06_hero_symbol_linking_overlap.png", "demo": 45, "kf": 28, "sbs": false, "yaw": 0.60, "pitch": 0.28, "dist": 4.2},
	]
	for spec_raw in shots:
		var spec: Dictionary = spec_raw
		viewer.call("select_demo", int(spec["demo"]))
		viewer.call("set_side_by_side", bool(spec["sbs"]))
		viewer.call("set_keyframe", int(spec["kf"]))
		viewer.call("set_camera_orbit", float(spec["yaw"]), float(spec["pitch"]), float(spec["dist"]))
		await _settle(5)
		await _save_shot(str(spec["file"]))

	viewer.queue_free()
	await _settle(2)
	get_tree().quit(0)
