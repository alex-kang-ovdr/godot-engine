extends Node
## Real-GPU screenshot capture script for PlayForge Motion Studio Hero Demo & Authoring Replay.
## Run WITHOUT --headless on Windows Godot 4.7.2 to capture actual 3D GPU-rendered PNGs.

const Studio = preload("res://addons/playforge_motion/ui/motion_studio.gd")
const Controller = preload("res://addons/playforge_motion/controller.gd")
const HeroDemoBuilder = preload("res://samples/hero/hero_demo_builder.gd")

const OUT_DIR := "res://docs/screenshots_hero"


func _ready() -> void:
	call_deferred("_capture_all")


func _wait_frames(n: int = 4) -> void:
	for _i in n:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw


func _save_shot(filename: String) -> String:
	var abs_dir := ProjectSettings.globalize_path(OUT_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var out_path := abs_dir.path_join(filename)
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(out_path)
	print("SHOT ", filename, " err=", err, " size=", img.get_width(), "x", img.get_height())
	return out_path


func _capture_all() -> void:
	var win := get_window()
	win.size = Vector2i(1440, 900)
	await _wait_frames(3)

	# 1. Motion Studio UI: Hero Demo Agent Review (c007 Foot IK step with parent-pose ghost + 85-bone GLB skin)
	var ctrl := Controller.new()
	add_child(ctrl)
	ctrl.configure(null)
	var studio := Studio.new()
	studio.configure(ctrl)
	studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(studio)
	await _wait_frames(5)

	studio.load_hero_demo_replay(false)
	await _wait_frames(6)
	studio.controller.review("c007")
	studio._refresh()
	await _wait_frames(8)
	_save_shot("01_motion_studio_hero_authoring_review.png")

	# 2. Motion Studio UI: Motion Network tab with Animation Runtime ON (85-bone Hero + PoseGraph + IK + Rewind)
	studio.controller.review("")
	studio.tabs.current_tab = 1
	studio._refresh()
	await _wait_frames(5)
	studio._toggle_runtime_mode()
	studio._trigger_runtime_state("run")
	for _k in 8:
		studio._step_runtime_preview(1.0 / 60.0)
	await _wait_frames(8)
	_save_shot("02_motion_studio_hero_runtime_network.png")

	# 3. Motion Studio UI: Animation Assets tab showing 85-bone Hero skeleton tree, 5 clips, curves & GLB preview
	studio.tabs.current_tab = 0
	studio._refresh()
	await _wait_frames(8)
	_save_shot("03_motion_studio_hero_assets_curves.png")

	studio.queue_free()
	ctrl.queue_free()
	await _wait_frames(4)

	# 4 & 5. Standalone 3D Hero Demo scene (hero_demo.tscn): Authoring Step 7 (IK + Wireframe + Skin + Terrain) & Live Runtime
	var demo_packed := ResourceLoader.load("res://hero_demo.tscn") as PackedScene
	var demo := demo_packed.instantiate()
	add_child(demo)
	await _wait_frames(6)
	demo.set("authoring_playing", false)
	demo.call("apply_authoring_step", 7)
	await _wait_frames(8)
	_save_shot("04_hero_demo_3d_authoring_step7_ik.png")

	demo.call("set_mode", "runtime")
	demo.set("runtime_playing", false)
	for _t in 110:
		demo.call("step_runtime_tick", 1.0 / 60.0)
	await _wait_frames(8)
	_save_shot("05_hero_demo_3d_live_runtime.png")

	demo.queue_free()
	await _wait_frames(3)
	HeroDemoBuilder.clear_caches()
	get_tree().quit(0)
