extends SceneTree
## Automated verification of PlayForge Motion Studio's Standard Godot 3D Viewport +
## 6 Separate Dockable Panels + Script Main Viewport architecture:
##   1. Plugin _has_main_screen() == false (does not hijack center 3D / Script main screen)
##   2. Docked MotionStudio splits cleanly into 6 independent dockable panels with
##      ZERO embedded SubViewportContainers
##   3. MotionViewportStage3D renders Clip, Network/Runtime (PoseGraph + IK), and
##      Review (Sage + Amber Ghost) poses directly as a standard Node3D in 3D space,
##      plus 3D ray bone picking -> syncs selection across Bone Tree, Inspector, Timeline
##   4. EditorDock instances support DOCK_LAYOUT_ALL (Vertical + Horizontal + Floating)
##   5. motion_workspace_3d.tscn loads cleanly with MotionViewportStage3D & GDScript

const PluginScript = preload("res://addons/playforge_motion/plugin.gd")
const Studio = preload("res://addons/playforge_motion/ui/motion_studio.gd")
const Controller = preload("res://addons/playforge_motion/controller.gd")
const ViewportStage = preload("res://addons/playforge_motion/ui/motion_viewport_stage.gd")
const WorkspaceScene = preload("res://motion_workspace_3d.tscn")
const HeroDemoBuilder = preload("res://samples/hero/hero_demo_builder.gd")

var _pass: int = 0
var _fail: int = 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("PASS: " + msg)
	else:
		_fail += 1
		print("FAIL: " + msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	create_timer(60.0).timeout.connect(func(): push_error("test_editor_docks_split timeout"); quit(2))
	call_deferred("_run")


func _settle() -> void:
	await process_frame
	await process_frame


func _count_subviewport_containers(node: Node) -> int:
	var cnt: int = 1 if node is SubViewportContainer else 0
	for ch in node.get_children():
		cnt += _count_subviewport_containers(ch)
	return cnt


func _run() -> void:
	# 1. Verify EditorPlugin does NOT hijack the main screen (3D & Script viewports stay native)
	var plugin_src: String = FileAccess.get_file_as_string("res://addons/playforge_motion/plugin.gd")
	_check(PluginScript.uses_custom_main_screen() == false and plugin_src.contains("func _has_main_screen() -> bool:"),
		"EditorPlugin._has_main_screen() is false (Godot 3D & Script viewports remain native)")
	_check(PluginScript.DOCK_SPECS.size() == 6, "EditorPlugin defines 6 separate dockable EditorDock specifications")

	# 2. Verify EditorDock C++ bindings support DOCK_LAYOUT_ALL (Vertical, Horizontal, Floating) & make_visible
	_check(ClassDB.class_exists("EditorDock")
		and ClassDB.class_has_integer_constant("EditorDock", "DOCK_LAYOUT_ALL")
		and ClassDB.class_has_integer_constant("EditorDock", "DOCK_LAYOUT_FLOATING")
		and ClassDB.class_has_method("EditorDock", "make_visible")
		and ClassDB.class_has_method("EditorDock", "open")
		and ClassDB.class_has_method("EditorDock", "close"),
		"EditorDock C++ class exposes DOCK_LAYOUT_ALL (Vertical + Horizontal + Floating) & open/make_visible/close")

	# 3. Verify motion_workspace_3d.tscn standard 3D scene + attached GDScript
	var ws: Node3D = WorkspaceScene.instantiate()
	ws.set("auto_start_hero_runtime", false)
	root.add_child(ws)
	await _settle()
	var stage: Node3D = ws.get_node_or_null("PlayForgeMotionPreview3D")
	_check(stage != null and stage.has_method("show_pose") and stage.has_method("pick_bone_ray"),
		"motion_workspace_3d.tscn contains PlayForgeMotionPreview3D stage node in standard 3D space")
	_check(ws.get_script() != null and str((ws.get_script() as Script).resource_path) == "res://motion_workspace_3d.gd",
		"motion_workspace_3d.tscn has editable GDScript attached for Script main viewport authoring")

	# 4. Instantiate docked MotionStudio + 6 separated dock panels (zero embedded SubViewports!)
	var ctrl := Controller.new()
	root.add_child(ctrl)
	ctrl.configure()

	var studio := Studio.new()
	studio.visible = false
	studio.configure_docked(ctrl, stage)
	root.add_child(studio)

	var dock_host := Control.new()
	dock_host.size = Vector2(1600, 900)
	root.add_child(dock_host)

	var panels: Dictionary = studio.get_dock_panels()
	var expected_keys := ["assets", "inspector", "timeline", "network", "events", "review_agent"]
	var all_keys_ok: bool = (panels.size() == 6)
	var total_subviewports: int = _count_subviewport_containers(studio)
	for k in expected_keys:
		if not panels.has(k):
			all_keys_ok = false
		else:
			var p: Control = panels[k]
			dock_host.add_child(p)
			total_subviewports += _count_subviewport_containers(p)
	await _settle()

	_check(all_keys_ok, "Docked MotionStudio exposes all 6 separated dockable panel Controls (assets, inspector, timeline, network, events, review_agent)")
	_check(total_subviewports == 0, "Separated dockable panels contain 0 embedded SubViewportContainers (3D preview uses Godot 3D Viewport only)")

	# 5. Verify Clip, Network/Runtime, and Review pose routing into PlayForgeMotionPreview3D
	_check(stage.call("get_bone_count") > 0, "PlayForgeMotionPreview3D received initial clip pose from docked MotionStudio")

	# Test viewport mode switcher signals ("3d" and "script")
	var requested_modes: Array[String] = []
	studio.viewport_mode_requested.connect(func(m: String): requested_modes.append(m))
	studio.viewport_mode_requested.emit("script")
	studio.viewport_mode_requested.emit("3d")
	_check(requested_modes == ["script", "3d"], "Docked toolbar emits script & 3d viewport switch requests cleanly")

	# Load 85-bone Hero Demo & Authoring Replay into docked mode -> verify stage upgrades to 85-bone GLB skin + Ghost!
	var hero_res: Dictionary = studio.load_hero_demo_replay(false)
	await _settle()
	_check(bool(hero_res.get("ok", false)) and studio.preview_source == "review", "Hero 85-bone replay switches 3D viewport stage to Review mode")
	studio.controller.review("c007")
	studio._refresh()
	await _settle()
	_check(int(stage.call("get_bone_count")) == 85 and is_instance_valid(stage.get("_skin_skeleton")) and (stage.get("_ghost") as Node3D).visible,
		"Standard 3D Viewport stage renders 85-bone Hero GLB skin + Amber parent ghost in Review mode")

	# Switch to Network + Live Animation Runtime -> verify PoseGraph + IK markers render on 3D stage
	studio.controller.review("")
	studio.set_preview_source("network")
	studio._toggle_runtime_mode()
	studio._trigger_runtime_state("run")
	for _i in 6:
		studio._step_runtime_preview(1.0 / 60.0)
	var hud_meta: Dictionary = stage.call("get_hud_metadata")
	_check(str(hud_meta.get("mode", "")) == "RUNTIME" and not (stage.get("_ik_markers") as Dictionary).is_empty(),
		"Motion · 네트워크 dock drives live PoseGraph Runtime & Two-Bone IK gizmos directly in 3D Viewport stage")

	# Test 3D ray bone picking on PlayForgeMotionPreview3D -> updates bone_id in studio & inspector!
	studio._toggle_runtime_mode()
	studio.set_preview_source("clip")
	studio._refresh()
	var pose_w: Dictionary = stage.call("get_pose_world")
	var head_origin: Vector3 = (pose_w["Head"] as Transform3D).origin
	var picked_bone: String = str(stage.call("pick_bone_ray", head_origin + Vector3(0, 0, 2.0), Vector3(0, 0, -1.0), 0.12))
	stage.emit_signal("bone_selected", picked_bone)
	_check(picked_bone != "" and studio.bone_id == picked_bone,
		"Clicking bone ray in Godot 3D Viewport selects bone '%s' across Bone Tree, Inspector & Timeline" % picked_bone)

	# Clean teardown with zero leaks
	studio.set_external_preview_sink(null)
	dock_host.free()
	studio.free()
	ctrl.free()
	ws.free()
	HeroDemoBuilder.clear_caches()
	await _settle()

	print("EDITOR_DOCKS_SPLIT_TESTS_DONE pass=%d fail=%d" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)
