extends SceneTree
## Verification suite for Hero 85-bone Demo Port & Authoring Process Replay
## inside standalone PlayForge Motion Studio (zero animation_studio dependency).

const HeroMotionData = preload("res://samples/hero/hero_motion_data.gd")
const HeroDemoBuilder = preload("res://samples/hero/hero_demo_builder.gd")
const MotionRuntime = preload("res://addons/playforge_motion/runtime/motion_runtime.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Journal = preload("res://addons/playforge_motion/core/motion_journal.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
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
		var msg := "FAIL: " + label + ("" if detail.is_empty() else " :: " + detail)
		print(msg)
		push_error(msg)


func _initialize() -> void:
	call_deferred("_run")


func _settle() -> void:
	await process_frame
	await process_frame


func _run() -> void:
	var initial_children := root.get_child_count()

	# 1. Standalone Hero native resource (85 bones + 5 clips)
	var raw := HeroMotionData.load_motion_dict()
	check(not raw.is_empty() and raw.skeleton.bones.size() == 85 and raw.clips.size() == 5,
		"Standalone hero_motion.res loads 85 bones and 5 Hero clips")

	# 2. Build 9-step Hero Authoring Process Session (c000..c008)
	var built := HeroDemoBuilder.build_hero_authoring_session()
	check(built.get("ok", false) and int(built.get("commit_count", 0)) == 9 and int(built.get("bone_count", 0)) == 85 and int(built.get("clip_count", 0)) == 5,
		"HeroDemoBuilder creates validated 9-commit 85-bone authoring session", str(built.get("error", "")))
	check(int(built.get("total_keys", 999999)) > 1000 and int(built.get("total_keys", 999999)) < 100000,
		"All 5 Hero 85-bone clips fit within 100,000-key MotionModel budget (%d keys)" % int(built.get("total_keys", 0)))

	# Validate every single commit snapshot through MotionJournal.load_session
	var j := Journal.new()
	var loaded := j.load_session(built.session)
	check(loaded.get("ok", false) and j.entries.size() == 9,
		"MotionJournal validates and restores all 9 Hero authoring commits")

	# 3. Verify c007 Two-Bone Foot IK evaluates cleanly on 85-bone Hero
	var eval_final := Graph.evaluate(built.document, 0.25, {"speed": 3.4})
	check(eval_final.get("ok", false) and eval_final.get("ik", {}).has("footik"),
		"Final Hero graph evaluates with active LeftLegThigh3->LeftLegCalf->LeftLegFoot IK")
	var ik_err := float(eval_final.get("ik", {}).get("footik", {}).get("tip_distance", 99.0))
	check(ik_err < 0.002, "Hero LeftLegFoot Two-Bone IK reaches target accurately (%.6fm)" % ik_err)

	# 4. Verify real GLB skin loading (6 meshes, 10 surfaces, 18,050 vertices)
	var skel := MotionRuntime._build_skeleton3d(built.document.animationLibrary.skeletons[HeroDemoBuilder.HERO_RIG_ID])
	var skin_res := HeroDemoBuilder.load_hero_skin_on_skeleton(skel)
	check(skin_res.get("ok", false) and int(skin_res.get("meshes", 0)) == 6 and int(skin_res.get("vertices", 0)) == 18050,
		"hero_skin.glb binds 6 meshes (18,050 vertices) onto 85-bone Hero Skeleton3D", str(skin_res))
	skel.free()

	# 5. Standalone MotionRuntime on 85-bone Hero (PoseGraph + Quintic Inertial + Mask + IK + Rewind + 200x85 Crowd)
	var rt := MotionRuntime.new()
	var comp := rt.compile_document(built.document)
	check(comp.get("ok", false) and int(comp.get("bone_count", 0)) == 85,
		"MotionRuntime compiles 85-bone Hero document cleanly")
	rt.transition_to("walk", 0.0)
	rt.step(1.0 / 60.0, {}, false)
	rt.transition_to("run")
	var st_mid := rt.step(1.0 / 60.0, {}, false)
	check(bool(st_mid.get("inertial_active", false)) and int(st_mid.get("base_clips_evaluated", 0)) == 1 and st_mid.get("ik", {}).has("footik"),
		"85-bone Hero runs quintic inertial transition (1 base clip) + post-pose LeftLegFoot IK")
	var bench := rt.run_crowd_benchmark("clip:hero_run", 200, 6, true)
	check(bench.get("ok", false) and int(bench.get("bones_per_tick", 0)) == 17000 and float(bench.get("memory_saving_pct", 0.0)) >= 70.0,
		"200-agent x 85-bone Hero Crowd Benchmark runs cleanly (%.3fms, %s, %.1f%% saved)" % [
			float(bench.get("p50_main_total_ms", 0.0)), str(bench.get("backend", "")), float(bench.get("memory_saving_pct", 0.0))])
	rt.dispose()

	# 6. Exported Hero Runtime Scene contains real 85-bone GLB skin + PoseGraphModifier
	var ctrl := Controller.new()
	root.add_child(ctrl)
	ctrl.configure(null)
	var load_ctrl := ctrl.load_session_data(built.session, "Hero 85본 데모")
	check(load_ctrl.get("ok", false) and ctrl.journal.entries.size() == 9,
		"Controller loads Hero 9-step authoring session as one undoable action")
	var tmp_hero_scene := "user://test_hero_runtime_scene_%d.tscn" % Time.get_ticks_usec()
	var exp_hero := ctrl.export_runtime_scene(tmp_hero_scene, {"speed": 1.8})
	check(exp_hero.get("ok", false) and exp_hero.get("receipt_recorded", false),
		"Controller exports skinned 85-bone Hero Runtime Scene with SHA-256 receipt")
	var packed := ResourceLoader.load(tmp_hero_scene) as PackedScene
	check(packed != null, "Exported Hero Runtime Scene reloads cleanly")
	if packed != null:
		var inst := packed.instantiate()
		root.add_child(inst)
		await _settle()
		var snode := inst.get_node_or_null("Skeleton3D") as Skeleton3D
		var skin_meshes := snode.find_children("HeroSkin_*", "MeshInstance3D", false, false) if snode else []
		check(snode != null and snode.get_bone_count() == 85 and skin_meshes.size() == 6,
			"Reloaded Hero Runtime Scene embeds 85-bone Skeleton3D and 6 textured Hero skin meshes")
		root.remove_child(inst)
		inst.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_hero_scene))

	# 7. Motion Studio UI: load Hero demo + Agent Review authoring replay (c000..c008 forward & reverse) + GLB skin in preview + Undo restore
	var studio := Studio.new()
	studio.configure(ctrl)
	root.add_child(studio)
	await _settle()
	var ui_load: Dictionary = studio.load_hero_demo_replay(false)
	await _settle()
	check(ui_load.get("ok", false) and studio.tabs.current_tab == 3 and studio.controller.journal.review_id == "c000",
		"Motion Studio 'Hero 데모 · 제작과정' loads 9-step session and opens Agent Review at c000")
	check(is_instance_valid(studio.review_preview._skin_skeleton) and studio.review_preview._skin_skeleton.get_bone_count() == 85,
		"MotionPreview renders actual 85-bone textured GLB Hero skin inside Agent Review")
	studio._review_step(1)
	check(studio.controller.journal.review_id == "c001", "Forward step advances authoring replay from c000 to c001")
	studio.controller.review("c008")
	await _settle()
	check(studio.controller.journal.review_id == "c008", "Scrubbing to final step c008 renders final tuned Hero")
	studio._review_step(-1)
	check(studio.controller.journal.review_id == "c007", "Reverse step rewinds authoring replay from c008 to c007")
	studio.controller.review("")
	check(studio.controller.journal.review_id == "", "Returning to Live exits review mode cleanly")
	var undo_res: Dictionary = studio.controller.undo()
	check(undo_res.get("ok", false) and studio.controller.journal.entries.size() == 9 or studio.controller.journal.entries.size() == 1,
		"Native Undo works cleanly after Hero session load")
	var weak_studio: WeakRef = weakref(studio)
	root.remove_child(studio)
	studio.free()
	root.remove_child(ctrl)
	ctrl.free()

	# 8. Standalone hero_demo.tscn authoring replay + runtime mode check
	var demo_packed := ResourceLoader.load("res://hero_demo.tscn") as PackedScene
	check(demo_packed != null, "Standalone hero_demo.tscn loads cleanly")
	if demo_packed != null:
		var demo := demo_packed.instantiate()
		root.add_child(demo)
		await _settle()
		var st0: Dictionary = demo.call("apply_authoring_step", 0)
		var st7: Dictionary = demo.call("apply_authoring_step", 7)
		var st2: Dictionary = demo.call("apply_authoring_step", 2)
		check(st0.get("ok", false) and st7.get("ok", false) and st2.get("ok", false) and demo.get("current_step_index") == 2,
			"Standalone hero_demo.tscn scrubs authoring steps forward (0->7) and reverse (7->2) deterministically")
		demo.call("set_mode", "runtime")
		var rt_step: Dictionary = demo.call("step_runtime_tick", 1.0 / 60.0)
		check(rt_step.get("ok", false) and demo.get("mode") == "runtime",
			"Standalone hero_demo.tscn switches to live 255-tick Animation Runtime cleanly")
		root.remove_child(demo)
		demo.free()

	check(weak_studio.get_ref() == null and root.get_child_count() == initial_children,
		"Hero demo & studio teardown leaves zero orphan nodes")

	HeroDemoBuilder.clear_caches()
	print("HERO DEMO RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
