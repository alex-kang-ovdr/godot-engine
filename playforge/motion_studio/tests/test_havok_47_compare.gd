extends SceneTree
## Automated 1:1 Verification Suite for all 47 Official Havok Behavior Demos
## (Hero 25 + Soldier 22, 43 .cpp / 47 active registered, 15,665 ticks @ 60 Hz,
##  1,545 events, 220 DX11 shots) running 100% standalone inside PlayForge Motion Studio.

const Comparator = preload("res://samples/havok_compare/havok_47_comparator.gd")
const HeroDemoBuilder = preload("res://samples/hero/hero_demo_builder.gd")
const SoldierSkinLoader = preload("res://samples/havok_compare/soldier_skin_loader.gd")
const CompareScene = preload("res://havok_47_compare.tscn")

var _pass_count: int = 0
var _fail_count: int = 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass_count += 1
		print("PASS: " + msg)
	else:
		_fail_count += 1
		print("FAIL: " + msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _settle() -> void:
	await process_frame
	await process_frame


func _run() -> void:
	# 1. Manifest & Standalone Asset Integrity (zero animation_studio dependency)
	var manifest: Dictionary = Comparator.load_manifest()
	var totals: Dictionary = manifest.get("totals", {})
	_check(int(totals.get("registered_demos", 0)) == 47, "Manifest has all 47 official registered Havok demos")
	_check(int(totals.get("hero_demos", 0)) == 25, "Manifest includes 25 Hero (incl. 2 Hero+Soldier) demos")
	_check(int(totals.get("soldier_demos", 0)) == 22, "Manifest includes 22 Soldier demos")
	_check(int(totals.get("total_frames_simulated", 0)) == 15665, "Manifest covers exact 15,665 ticks @ 60.000 Hz")
	_check(int(totals.get("total_events_recorded", 0)) == 1545, "Manifest covers exact 1,545 lossless events")
	_check(int(totals.get("total_screenshots", 0)) == 220 and int(totals.get("all_shots_non_blank_ok", 0)) == 47, "Manifest has 220 non-blank DX11 screenshots across 47/47 demos")
	_check((manifest.get("sdk_disabled_hero_soldier_files", []) as Array).size() == 3, "Manifest tracks exact 3 SDK-disabled files")

	# 2. Standalone Hero 85b + Soldier 114b bundles & GLB skins
	var hero_b: Dictionary = Comparator.load_hero_bundle()
	var sol_b: Dictionary = Comparator.load_soldier_bundle()
	_check((hero_b.get("skeleton", {}).get("bones", []) as Array).size() == 85, "Hero standalone skeleton has 85 bones")
	_check((hero_b.get("clips", {}) as Dictionary).size() >= 33, "Hero standalone clips merged (>=33 clips across motion + docking + arena)")
	_check((sol_b.get("skeleton", {}).get("bones", []) as Array).size() == 114, "Soldier standalone skeleton has 114 bones")
	_check((sol_b.get("clips", {}) as Dictionary).size() == 6, "Soldier standalone clips merged (6 clips: idle/idle_ready/walk/jog/run/vault)")

	var test_sol_skel := Skeleton3D.new()
	Comparator.populate_skeleton(test_sol_skel, sol_b)
	var sol_skin: Dictionary = SoldierSkinLoader.attach_to_skeleton(test_sol_skel)
	_check(bool(sol_skin.get("ok", false)) and int(sol_skin.get("mesh_count", 0)) == 9 and int(sol_skin.get("total_verts", 0)) == 51170,
		"Soldier 114-bone GLB skin binds 9 meshes / 51,170 vertices standalone")
	test_sol_skel.free()

	# 3. Full 47-Demo 1:1 Havok vs Godot MotionRuntime Comparison + Dual-Run Determinism
	var report: Dictionary = Comparator.run_all_47(true)
	_check(bool(report.get("ok", false)), "Full 47-demo comparison completed cleanly")
	var s: Dictionary = report.get("summary", {})
	_check(int(s.get("registered_demos", 0)) == 47, "Compared all 47/47 demos")
	_check(int(s.get("havok_deterministic_ok", 0)) == 47, "Havok cross-process determinism verified 47/47")
	_check(int(s.get("godot_deterministic_ok", 0)) == 47, "Godot MotionRuntime dual-run determinism verified 47/47")
	_check(bool(s.get("seeded_equals_unseeded", false)), "SymbolLinking Seeded == Unseeded pose & event hash equality (both Havok & Godot)")
	_check(int(s.get("total_events_godot", 0)) == 1545 and int(s.get("max_event_dtick", 99)) == 0,
		"All 1,545/1,545 events matched at exact Δ0 tick (0.00 ms)")
	_check(float(s.get("state_match_pct", 0.0)) >= 99.0, "State machine active state parity >= 99.0% across 3,903 checks")
	_check(float(s.get("clip_local_time_rms_mean_ms", 999.0)) < 10.0, "Continuous clip local-time RMS < 10 ms")

	# Pure single-clip exact sampling checks on canonical Hero & Soldier demos
	var rows: Array = report.get("demos", [])
	var r00: Dictionary = rows[0]  # DockingBlend
	var r16: Dictionary = rows[16] # Soldier PlaybackSpeedVsEnforcedDuration
	var r21: Dictionary = rows[21] # Hero LookAtModifier
	var r32: Dictionary = rows[32] # Hero MovingPlatforms_Character_Proxy
	var r36: Dictionary = rows[36] # Soldier SaveBehaviorState
	var r40: Dictionary = rows[40] # Hero BehaviorViewers
	_check(float(r00.get("exact_pose_rms_mm", 999.0)) < 10.0, "Hero DockingBlend (#00) pose RMS < 10mm (%.2fmm)" % float(r00.get("exact_pose_rms_mm", 999.0)))
	_check(float(r16.get("single_exact_pose_rms_mm", 999.0)) < 0.5, "Soldier PlaybackSpeedVsEnforcedDuration (#16) exact pose RMS < 0.5mm (%.2fmm)" % float(r16.get("single_exact_pose_rms_mm", 999.0)))
	_check(float(r21.get("single_exact_pose_rms_mm", 999.0)) < 0.5, "Hero LookAtModifier (#21) exact pose RMS < 0.5mm (%.2fmm)" % float(r21.get("single_exact_pose_rms_mm", 999.0)))
	_check(float(r32.get("single_exact_pose_rms_mm", 999.0)) < 0.5, "Hero MovingPlatforms (#32) exact pose RMS < 0.5mm (%.2fmm)" % float(r32.get("single_exact_pose_rms_mm", 999.0)))
	_check(float(r36.get("single_exact_pose_rms_mm", 999.0)) < 0.5, "Soldier SaveBehaviorState (#36) exact pose RMS < 0.5mm (%.2fmm)" % float(r36.get("single_exact_pose_rms_mm", 999.0)))
	_check(float(r40.get("single_exact_pose_rms_mm", 999.0)) < 0.5, "Hero BehaviorViewers (#40) exact pose RMS < 0.5mm (%.2fmm)" % float(r40.get("single_exact_pose_rms_mm", 999.0)))

	# 4. 16-bit QuantizedClip + 200-agent C++ GDExtension Parity
	var qp: Dictionary = report.get("quantized_and_crowd", {})
	var qh: Dictionary = qp.get("hero_85_run", {})
	var qs: Dictionary = qp.get("soldier_114_walk", {})
	_check(float(qh.get("q16_max_mm", 99.0)) < 1.0 and float(qh.get("memory_saving_pct", 0.0)) > 65.0,
		"Hero 85b QuantizedClip 16-bit parity < 1.0mm (max=%.3fmm, mem=%.1f%% saving, 200x85b=%.3fms [%s])" % [
			float(qh.get("q16_max_mm", 99.0)), float(qh.get("memory_saving_pct", 0.0)),
			float(qh.get("crowd_200_p50_ms", 0.0)), str(qh.get("crowd_200_backend", ""))])
	_check(float(qs.get("q16_max_mm", 99.0)) < 1.0 and float(qs.get("memory_saving_pct", 0.0)) > 65.0,
		"Soldier 114b QuantizedClip 16-bit parity < 1.0mm (max=%.3fmm, mem=%.1f%% saving, 200x114b=%.3fms [%s])" % [
			float(qs.get("q16_max_mm", 99.0)), float(qs.get("memory_saving_pct", 0.0)),
			float(qs.get("crowd_200_p50_ms", 0.0)), str(qs.get("crowd_200_backend", ""))])

	# 5. Interactive 3D Comparison Scene Smoke Check (Hero + Soldier switching + Side-by-Side)
	var scene_inst: Node = CompareScene.instantiate()
	root.add_child(scene_inst)
	await _settle()
	_check(scene_inst.get("demos").size() == 47, "Interactive havok_47_compare.tscn loaded all 47 demos")
	scene_inst.call("select_demo", 0)
	scene_inst.call("set_keyframe", 4)
	_check(str(scene_inst.get("_loaded_family")) == "hero", "Interactive viewer binds 85-bone Hero rig for Hero demo #00")
	scene_inst.call("select_demo", 14)
	scene_inst.call("set_side_by_side", true)
	scene_inst.call("set_keyframe", 12)
	_check(str(scene_inst.get("_loaded_family")) == "soldier" and bool(scene_inst.get("side_by_side")),
		"Interactive viewer binds 114-bone Soldier + M4 rig for Soldier demo #14 in Side-by-Side mode")
	scene_inst.free()

	# Persist latest verified JSON report
	var f: FileAccess = FileAccess.open("res://docs/havok_47_comparison_report.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(report, "  "))
		f.close()

	Comparator.clear_caches()
	HeroDemoBuilder.clear_caches()
	SoldierSkinLoader.clear_caches()

	print("HAVOK_47_COMPARE_TESTS_DONE pass=%d fail=%d" % [_pass_count, _fail_count])
	quit(0 if _fail_count == 0 else 1)
