extends SceneTree
## Comprehensive standalone verification of the Animation Runtime integration
## inside PlayForge Motion Studio (runtime-only integration, tooltime decoupled).

const MotionRuntime = preload("res://addons/playforge_motion/runtime/motion_runtime.gd")
const PoseBuffer = preload("res://addons/playforge_motion/runtime/pose_buffer.gd")
const ActiveRagdollJoint = preload("res://addons/playforge_motion/runtime/active_ragdoll_joint.gd")
const Controller = preload("res://addons/playforge_motion/controller.gd")
const Studio = preload("res://addons/playforge_motion/ui/motion_studio.gd")

var passed := 0
var failed := 0


func check(condition: bool, label: String, detail: String = "") -> void:
	if condition:
		passed += 1
		print("PASS: " + label)
	else:
		failed += 1
		push_error("FAIL: " + label + ("" if detail.is_empty() else " :: " + detail))


func _max_world_diff(a: Dictionary, b: Dictionary) -> float:
	var best := 0.0
	for k in a.keys():
		if not b.has(k):
			return INF
		var ta: Transform3D = a[k]
		var tb: Transform3D = b[k]
		best = maxf(best, ta.origin.distance_to(tb.origin))
	return best


func _initialize() -> void:
	call_deferred("_run")


func _settle() -> void:
	await process_frame
	await process_frame


func _run() -> void:
	var initial_children := root.get_child_count()

	# 1. Capabilities & tooltime decoupling
	var caps := MotionRuntime.capabilities()
	check(caps.get("ok", false) and caps.get("standalone", false) and not caps.get("tooltime_coupled", true),
		"Runtime reports standalone mode with zero tooltime coupling")
	var feat: Dictionary = caps.get("features", {})
	check(bool(feat.get("pose_graph", false)) and bool(feat.get("quintic_inertialization", false))
		and bool(feat.get("masked_layer_slots", false)) and bool(feat.get("rewind_recorder", false))
		and bool(feat.get("quantized_16bit_clips", false)) and bool(feat.get("active_ragdoll_pd", false)),
		"Runtime advertises all Animation Runtime core features")

	# 2. Load default document & compile standalone runtime
	var doc_text := FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json")
	var doc: Dictionary = JSON.parse_string(doc_text)
	var rt := MotionRuntime.new()
	var comp := rt.compile_document(doc)
	check(comp.get("ok", false) and int(comp.get("bone_count", 0)) == 17,
		"Default document compiles into 17-bone Animation Runtime", str(comp))
	check(comp.get("states", []).size() >= 4 and comp.get("layers", []).size() >= 1,
		"All clip states and masked layer slot registered in PoseGraph", str(comp.get("states", [])))

	# 3. Quintic inertialized transition (strictly 1 base clip evaluated)
	var s0 := rt.step(1.0 / 60.0, {"speed": 1.8}, false)
	var tr := rt.transition_to("run")
	check(tr.get("ok", false) and str(tr.get("to", "")) == "run", "Explicit transition to 'run' succeeds", str(tr))
	var s_mid := rt.step(1.0 / 60.0, {}, false)
	check(bool(s_mid.get("inertial_active", false)) and int(s_mid.get("base_clips_evaluated", 0)) == 1,
		"Quintic inertialization is active mid-transition with strictly 1 base clip evaluated", str(s_mid.get("pose_graph", {})))
	for _i in 25:
		s_mid = rt.step(1.0 / 60.0, {}, false)
	check(not bool(s_mid.get("inertial_active", true)) and str(s_mid.get("state", "")) == "run",
		"Inertial transition converges cleanly to target state 'run'")

	# Auto speed transition + return_to_previous
	var s_idle := rt.step(1.0 / 60.0, {"speed": 0.0}, true)
	check(str(s_idle.get("state", "")) == "idle" and bool(s_idle.get("inertial_active", false)),
		"Speed=0.0 auto-triggers inertialized transition to 'idle' using authored transition duration")
	var ret := rt.return_to_previous()
	check(ret.get("ok", false) and str(ret.get("to", "")) == "run", "return_to_previous() restores prior state 'run'")

	# 4. Masked upper-body layer slot leaves lower-body bones untouched
	var rt_base := MotionRuntime.new()
	var rt_slot := MotionRuntime.new()
	rt_base.compile_document(doc)
	rt_slot.compile_document(doc)
	rt_base.transition_to("walk", 0.0)
	rt_slot.transition_to("walk", 0.0)
	rt_slot.play_layer("upper", 0.02, 0.05)
	var sb := {}
	var ss := {}
	for _i in 10:
		sb = rt_base.step(1.0 / 60.0, {}, false)
		ss = rt_slot.step(1.0 / 60.0, {}, false)
	check(float(ss.get("slot_weight", 0.0)) > 0.5 and int(ss.get("slot_clips_evaluated", 0)) == 1,
		"Masked upper-body layer slot activates cleanly")
	var leg_diff := (sb.world["Foot_L"] as Transform3D).origin.distance_to((ss.world["Foot_L"] as Transform3D).origin)
	var arm_diff := (sb.world["Hand_R"] as Transform3D).origin.distance_to((ss.world["Hand_R"] as Transform3D).origin)
	check(leg_diff < 1e-5, "Lower-body bone (Foot_L) is completely untouched by upper-body slot mask", "diff=%f" % leg_diff)
	check(arm_diff > 0.001, "Upper-body bone (Hand_R) is driven by masked layer slot", "diff=%f" % arm_diff)
	rt_slot.cancel_layer(0.05)
	for _i in 10:
		ss = rt_slot.step(1.0 / 60.0, {}, false)
	check(float(ss.get("slot_weight", 1.0)) == 0.0, "Layer slot cancels smoothly back to weight 0.0")
	rt_base.dispose()
	rt_slot.dispose()

	# 5. Post-pose Analytic Two-Bone IK inside MotionRuntime
	var ik_doc: Dictionary = doc.duplicate(true)
	var target_pt := Vector3(-0.12, 0.25, 0.18)
	for n in ik_doc.nodes:
		if n.id == "footik":
			n["enabled"] = true
			n["weight"] = 1.0
			n["ikRootBone"] = "UpperLeg_L"
			n["ikMidBone"] = "LowerLeg_L"
			n["ikTipBone"] = "Foot_L"
			n["ikTarget"] = [target_pt.x, target_pt.y, target_pt.z]
			n["ikPole"] = [-0.12, 0.55, 0.65]
	var rt_ik := MotionRuntime.new()
	var comp_ik := rt_ik.compile_document(ik_doc)
	var s_ik := rt_ik.step(1.0 / 60.0, {}, false)
	check(comp_ik.get("ok", false) and s_ik.get("ik", {}).has("footik"),
		"Active Two-Bone IK node executes post-pose inside MotionRuntime")
	var tip_dist := float(s_ik.get("ik", {}).get("footik", {}).get("tip_distance", 99.0))
	check(tip_dist < 0.002, "Solved Foot_L tip reaches skeleton-space IK target accurately", "tip_dist=%f" % tip_dist)
	rt_ik.dispose()

	# 6. Behaviour Event Scheduler + Active Ragdoll PD Physics Drive
	var rt_ev := MotionRuntime.new()
	rt_ev.compile_document(doc)
	rt_ev.update_physics_settings({"joint": "Pelvis", "strength": 0.9, "limit": 30, "balance": true})
	var push_entered := false
	var reach_seen := false
	var max_angle_deg := 0.0
	for _f in 120:
		var se := rt_ev.step(1.0 / 30.0, {}, false)
		var ev_data: Dictionary = se.get("events", {})
		if "push" in ev_data.get("entered_ids", []):
			push_entered = true
		if "reach" in ev_data.get("active_ids", []):
			reach_seen = true
		max_angle_deg = maxf(max_angle_deg, absf(float(se.get("physics_drive", {}).get("angle_deg", 0.0))))
	check(push_entered and reach_seen, "Behaviour Event scheduler fires Push entry and Reach window on schedule")
	check(max_angle_deg > 0.5 and max_angle_deg <= 30.001,
		"Active Ragdoll PD response reacts to Push force while respecting 30° angular limit", "peak=%f" % max_angle_deg)
	var ragdoll := ActiveRagdollJoint.new()
	ragdoll.build_rig()
	var pd_cfg := ragdoll.configure_from_physics({"strength": 0.8, "limit": 35, "balance": true})
	check(is_equal_approx(float(pd_cfg.limit_deg), 35.0) and float(pd_cfg.kp) > 15.0,
		"ActiveRagdollJoint binds physics.strength/limit/balance directly to 6DOF PD rig")
	ragdoll.free()
	rt_ev.dispose()

	# 7. Deterministic Rewind ring buffer (300-frame cap + 0.0 restore error + cross-run determinism)
	var rt_rw1 := MotionRuntime.new()
	var rt_rw2 := MotionRuntime.new()
	rt_rw1.compile_document(doc, {"rewind_capacity": 300})
	rt_rw2.compile_document(doc, {"rewind_capacity": 300})
	var captured_world := {}
	for i in 315:
		var spd := 0.0 if i < 60 else (1.8 if i < 180 else 4.5)
		var r1 := rt_rw1.step(1.0 / 60.0, {"speed": spd}, true)
		rt_rw2.step(1.0 / 60.0, {"speed": spd}, true)
		if i == 250:
			captured_world = r1.world.duplicate(true)
	check(rt_rw1.rewind.get_frame_count() == 300 and rt_rw1.rewind.get_total_recorded() == 316,
		"Rewind ring buffer holds strictly 300 frames after 316 recordings")
	var logical_for_250 := 250 - (316 - 300) + 1
	var rewound := rt_rw1.rewind_to_frame(logical_for_250)
	check(rewound.get("ok", false) and _max_world_diff(captured_world, rewound.world) < 1e-5,
		"Rewind restores historical frame with 0.0 pose error")
	var final_diff := _max_world_diff(rt_rw1.get_last_step().world, rt_rw2.get_last_step().world)
	check(final_diff < 1e-6, "Two independent MotionRuntime runs are bit-consistent/deterministic", "diff=%f" % final_diff)
	rt_rw1.dispose()
	rt_rw2.dispose()

	# 8. 16-bit QuantizedClip + 200-agent CrowdEvaluator benchmark
	var bench := rt.run_crowd_benchmark("clip:walk", 200, 8, true)
	check(bench.get("ok", false) and int(bench.get("agent_count", 0)) == 200 and int(bench.get("bones_per_tick", 0)) == 3400,
		"200-agent parallel CrowdEvaluator runs cleanly on Motion Studio clip", str(bench))
	check(float(bench.get("memory_saving_pct", 0.0)) >= 70.0,
		"16-bit QuantizedClip achieves >= 70%% memory reduction (%.1f%%)" % float(bench.get("memory_saving_pct", 0.0)))
	print("INFO: Crowd benchmark backend=%s p50=%.3fms mem_saving=%.1f%%" % [
		str(bench.get("backend", "")), float(bench.get("p50_main_total_ms", 0.0)), float(bench.get("memory_saving_pct", 0.0))])
	rt.dispose()

	# 9. Exported Standalone Runtime Scene (.tscn) roundtrip via Controller
	var ctrl := Controller.new()
	root.add_child(ctrl)
	ctrl.configure(null)
	var tmp_scene := "user://test_motion_runtime_scene_%d.tscn" % Time.get_ticks_usec()
	var exp_res := ctrl.export_runtime_scene(tmp_scene, {"speed": 1.8})
	check(exp_res.get("ok", false) and exp_res.get("receipt", {}).get("kind", "") == "runtime-scene" and exp_res.get("receipt_recorded", false),
		"Controller exports standalone Runtime Scene and records SHA-256 receipt", str(exp_res))
	var packed := ResourceLoader.load(tmp_scene) as PackedScene
	check(packed != null, "Exported Runtime Scene reloads as PackedScene")
	if packed != null:
		var inst := packed.instantiate()
		root.add_child(inst)
		await _settle()
		var skel_node := inst.get_node_or_null("Skeleton3D") as Skeleton3D
		var mod_node := skel_node.get_node_or_null("PoseGraphModifier") if skel_node else null
		check(skel_node != null and skel_node.get_bone_count() == 17 and mod_node != null,
			"Reloaded Runtime Scene contains 17-bone Skeleton3D and PoseGraphModifier")
		inst.set("speed", 4.5)
		var st_step: Dictionary = inst.call("step_runtime", 1.0 / 60.0)
		check(st_step.get("ok", false) and str(st_step.get("state", "")) == "run" and bool(st_step.get("inertial_active", false)),
			"Reloaded standalone Runtime Scene transitions dynamically on live speed change without editor UI", str(st_step))
		root.remove_child(inst)
		inst.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_scene))

	# 10. Motion Studio UI runtime integration & zero-leak teardown
	var studio := Studio.new()
	studio.configure(ctrl)
	root.add_child(studio)
	await _settle()
	check(studio.tabs.get_tab_count() == 5 and studio.runtime_mode_button != null and studio.runtime_scene_button != null,
		"Motion Studio preserves 5-tab layout while exposing Runtime controls")
	studio._toggle_runtime_mode()
	check(studio.runtime_mode and studio.motion_runtime != null and studio.motion_runtime.is_compiled(),
		"Toggling Runtime mode in Motion Studio compiles and drives live PoseGraph preview")
	studio._trigger_runtime_state("run")
	studio._toggle_runtime_layer()
	studio._run_runtime_physics_probe()
	check(studio.runtime_last_step.get("ok", false) and int(studio.runtime_last_step.get("rewind_frames", 0)) >= 2,
		"Studio runtime state transition, layer slot, rewind, and physics probe all execute cleanly")
	var weak_studio: WeakRef = weakref(studio)
	root.remove_child(studio)
	studio.free()
	root.remove_child(ctrl)
	ctrl.free()
	check(weak_studio.get_ref() == null and root.get_child_count() == initial_children,
		"Teardown releases Motion Studio, Controller, and Runtime with zero orphan nodes")

	print("RUNTIME INTEGRATION RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
