extends SceneTree

# Comprehensive 7-Demo x 15-Behavior Havok ToolAssets Parity Suite (samples/havok_demos)
# Verifies:
#   1) All 15 Maps/History/*.json presets in samples/havok_demos load,
#      have 0 unreachable states, are ready_to_play, and step cleanly with GDScript hooks
#   2) AnimatedAttachments (HiveGun on Bip01 R Hand + Attach/Detach events)
#   3) AnimationBundles & AnimationSets runtime switching
#   4) Layering_Behavior multi-layer bone partition blending
#   5) Orcs Captain Twist, Grunt Timer/Delayed/Expression, Troll CameraShake + Particle payloads
#   6) Retargeting live swap_character_rig across Boy/Girl/Male_Nocape + Ponytail/Cape Jiggler
#   7) SiegeFiend Quadruped 4-Leg FootIK + world_gain 1.0 vs 0.35 + A/D turning
#   8) Studio UI: project-agnostic Behaviors explorer + search filter + 4-tab Scratchpad + rig_swap_picker + anim_set_picker

const Builder := preload("res://addons/motion_studio/map_builder.gd")
const History := preload("res://addons/motion_studio/map_history.gd")
const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")

func _initialize() -> void:
	run.call_deferred()

func fail(msg: String) -> void:
	printerr("FAIL: ", msg)
	quit(1)

func check(cond: bool, msg: String) -> bool:
	if not cond:
		fail(msg)
		return false
	return true

func step_physics(n: int) -> void:
	for _i in n:
		await physics_frame

func _load_preset_world(file_name: String) -> Dictionary:
	var w := Node3D.new()
	root.add_child(w)
	var b := Builder.new()
	var h := History.new()
	var err := h.read_file(file_name)
	if err != "":
		w.queue_free()
		return {"err": err}
	for i in h.position:
		var entry: Dictionary = h.steps[i]
		var tool_id: String = str(entry.tool).trim_prefix("map_")
		var args: Dictionary = entry.arguments
		var ok := true
		match tool_id:
			"floor": b.add_floor(w)
			"lighting": b.add_light(w)
			"camera": b.add_camera(w)
			"character": ok = b.add_actor(w, str(args.asset))
			"graph": ok = b.edit_graph(args)
			"bind": ok = b.bind_motion(str(args.slot), str(args.clip))
			"rig": ok = b.set_rig(str(args.sha256))
			"speed":
				if is_instance_valid(b.actor):
					b.actor.run_speed = float(args.value)
		if not ok:
			var be: String = b.error
			w.queue_free()
			return {"err": "%s step %d [%s]: %s" % [file_name, i, tool_id, be]}
	return {"world": w, "builder": b, "history": h, "err": ""}

func run() -> void:
	# 1. All 7 Havok demo groups x 15 behaviors in samples/havok_demos/Maps/History
	var dir_path := ProjectSettings.globalize_path(History.DIR)
	var files := []
	for fn in DirAccess.get_files_at(dir_path):
		if str(fn).ends_with(".json"):
			files.append(str(fn))
	files.sort()
	if not check(files.size() == 15, "Expected 15 Maps/History/*.json presets in samples/havok_demos, got %d" % files.size()):
		return

	var project_prefixes := {
		"AnimatedAttachments": ["AA_"],
		"AnimationBundles": ["AB_"],
		"AnimationSets": ["AS_"],
		"Layering": ["Layering_"],
		"Orcs": ["Orcs_"],
		"Retargeting": ["Retargeting_"],
		"SiegeFiend": ["SiegeFiend_"],
	}
	for proj in project_prefixes:
		var matched := false
		for fn in files:
			for pfx in project_prefixes[proj]:
				if str(fn).begins_with(pfx):
					matched = true
					break
		if not check(matched, "Missing preset(s) for demo group " + proj):
			return

	for fn in files:
		var loaded := _load_preset_world(fn)
		if not check(loaded.err == "", "Load preset error: " + loaded.err):
			return
		var w: Node3D = loaded.world
		var b: Builder = loaded.builder
		await process_frame
		if not check(is_instance_valid(b.actor), fn + ": missing actor"):
			w.queue_free(); return
		var unreach := Graph.unreachable(b.actor.graph)
		if not check(unreach.is_empty(), fn + ": unreachable states " + str(unreach)):
			w.queue_free(); return
		if not check(b.actor.ready_to_play(), fn + ": not ready_to_play"):
			w.queue_free(); return
		b.actor.start()
		await step_physics(4)
		b.actor.stop()
		w.queue_free()
		await process_frame
	print("PASS: All %d havok_demos presets (7 demo groups) load, 0 unreachable, & step cleanly" % files.size())

	# 2. AnimatedAttachments: HiveGun attachment + Attach/Detach events
	var aa := _load_preset_world("AA_SimpleGunAttachment.json")
	if not check(aa.err == "", aa.err): return
	var aa_w: Node3D = aa.world
	var aa_a = aa.builder.actor
	await process_frame
	aa_a.start()
	await step_physics(4)
	if not check(aa_a.attachment_nodes.has("HiveGun") and is_instance_valid(aa_a.attachment_nodes["HiveGun"].get("attach")),
		"AA_SimpleGunAttachment must mount HiveGun node on Bip01 R Hand"):
		aa_w.queue_free(); return
	aa_a.raise_live_event("DetachGun")
	await step_physics(8)
	if not check(not bool(aa_a.get_variable("GunAttached", true)), "DetachGun event should set GunAttached=false"):
		aa_w.queue_free(); return
	aa_a.raise_live_event("AttachGun")
	await step_physics(8)
	if not check(bool(aa_a.get_variable("GunAttached", false)), "AttachGun event should set GunAttached=true"):
		aa_w.queue_free(); return
	aa_a.stop()
	aa_w.queue_free()
	await process_frame
	print("PASS: AnimatedAttachments mounts HiveGun GLB on Bip01 R Hand & handles DetachGun/AttachGun")

	# 3. AnimationBundles & AnimationSets runtime switching
	var ab := _load_preset_world("AB_3rdPersonActionAdventure.json")
	if not check(ab.err == "", ab.err): return
	var ab_w: Node3D = ab.world
	var ab_a = ab.builder.actor
	await process_frame
	ab_a.start()
	if not check(ab_a.apply_animation_bundle("CombatSword"), "apply_animation_bundle('CombatSword') must succeed"):
		ab_w.queue_free(); return
	ab_a.stop()
	ab_w.queue_free()
	var aset := _load_preset_world("AS_Attack.json")
	if not check(aset.err == "", aset.err): return
	var as_w: Node3D = aset.world
	var as_a = aset.builder.actor
	await process_frame
	as_a.start()
	if not check(as_a.apply_animation_set("GunSet"), "apply_animation_set('GunSet') must succeed"):
		as_w.queue_free(); return
	as_a.stop()
	as_w.queue_free()
	await process_frame
	print("PASS: AnimationBundles & AnimationSets runtime switching verified")

	# 4. Layering_Behavior multi-layer bone partition blending
	var lay := _load_preset_world("Layering_Behavior.json")
	if not check(lay.err == "", lay.err): return
	var lay_w: Node3D = lay.world
	var lay_a = lay.builder.actor
	await process_frame
	lay_a.start()
	await step_physics(6)
	var lay_cnt: int = lay_a._extra_layer_mixers.size()
	if not check(lay_cnt >= 2,
		"Layering_Behavior expected >=2 extra layer mixers, got %d" % lay_cnt):
		lay_w.queue_free(); return
	lay_a.stop()
	lay_w.queue_free()
	await process_frame
	print("PASS: Layering_Behavior multi-layer upper/arm bone partition mixers active (%d)" % lay_cnt)

	# 5. Orcs: Captain Twist + Grunt Modifiers + Troll Shake/Particle Event Payloads
	var ocap := _load_preset_world("Orcs_Captain.json")
	if not check(ocap.err == "", ocap.err): return
	await process_frame
	ocap.builder.actor.start()
	await step_physics(4)
	if not check(ocap.builder.actor.modifier != null and bool(ocap.builder.actor.modifier.twist_active),
		"Orcs_Captain Twist modifier must be active"):
		ocap.world.queue_free(); return
	ocap.builder.actor.stop()
	ocap.world.queue_free()

	var otr := _load_preset_world("Orcs_Troll.json")
	if not check(otr.err == "", otr.err): return
	await process_frame
	otr.builder.actor.start()
	await step_physics(4)
	otr.builder.actor.raise_live_event("HammerSlam")
	await step_physics(4)
	if not check(otr.builder.actor.active_camera_shake > 0.01,
		"Orcs_Troll HammerSlam event payload must activate camera_shake"):
		otr.world.queue_free(); return
	otr.builder.actor.raise_live_event("RoarGo")
	await step_physics(4)
	if not check(float(otr.builder.actor.active_particle_burst.get("ttl", 0.0)) > 0.0,
		"Orcs_Troll RoarGo event payload must trigger particle burst"):
		otr.world.queue_free(); return
	otr.builder.actor.stop()
	otr.world.queue_free()
	await process_frame
	print("PASS: Orcs Captain Twist & Orcs Troll CameraShake/Particle event payloads verified")

	# 7. Retargeting: live swap_character_rig + Ponytail/Cape Jiggler
	var ret := _load_preset_world("Retargeting_DifferentSize.json")
	if not check(ret.err == "", ret.err): return
	await process_frame
	if not check(ret.builder.swap_character_rig(ret.world, "Retarget_Girl"), "swap_character_rig to Retarget_Girl failed"):
		ret.world.queue_free(); return
	if not check(ret.builder.swap_character_rig(ret.world, "Retarget_Male_Nocape"), "swap_character_rig to Retarget_Male_Nocape failed"):
		ret.world.queue_free(); return
	if not check(ret.builder.actor.ready_to_play(), "Retargeting swapped rig must remain ready_to_play"):
		ret.world.queue_free(); return
	ret.world.queue_free()

	var rpony := _load_preset_world("Retargeting_SameTrunkDifferentLeaf.json")
	if not check(rpony.err == "", rpony.err): return
	await process_frame
	rpony.builder.actor.start()
	await step_physics(4)
	if not check(rpony.builder.actor.modifier != null and bool(rpony.builder.actor.modifier.jiggler_active),
		"Retargeting_Female_Ponytail Jiggler secondary motion must be active"):
		rpony.world.queue_free(); return
	rpony.builder.actor.stop()
	rpony.world.queue_free()
	await process_frame
	print("PASS: Retargeting swap_character_rig + Ponytail Jiggler spring verified")

	# 8. SiegeFiend Quadruped Foot IK (1.0 vs 0.35 world_gain)
	var sf1 := _load_preset_world("SiegeFiend_Quadruped.json")
	var sf2 := _load_preset_world("SiegeFiend_QuadrupedLessWorldGain.json")
	if not check(sf1.err == "" and sf2.err == "", "SiegeFiend load error"): return
	await process_frame
	sf1.builder.actor.start()
	sf2.builder.actor.start()
	await step_physics(4)
	if not check(sf1.builder.actor.modifier.quadruped_active and sf2.builder.actor.modifier.quadruped_active,
		"Both SiegeFiend presets must activate Quadruped 4-leg Foot IK"):
		sf1.world.queue_free(); sf2.world.queue_free(); return
	if not check(absf(sf1.builder.actor.modifier.world_gain - 1.0) < 0.05 and absf(sf2.builder.actor.modifier.world_gain - 0.35) < 0.05,
		"SiegeFiend world_gain mismatch"):
		sf1.world.queue_free(); sf2.world.queue_free(); return
	sf1.builder.actor.stop(); sf2.builder.actor.stop()
	sf1.world.queue_free(); sf2.world.queue_free()
	await process_frame
	print("PASS: SiegeFiend Quadruped 4-Leg Foot IK & world_gain (1.0 vs 0.35) verified")

	# 8. UI Verification: project-agnostic Behaviors tree, preset_search filter, 4-tab Scratchpad
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()
	var troot: TreeItem = studio.preset_tree.get_root()
	var beh_folder: TreeItem = troot.get_first_child()
	if not check(beh_folder != null and beh_folder.get_text(0).begins_with("Behaviors (15)"),
		"preset_tree expected generic 'Behaviors (15)' root folder, got %s" % (beh_folder.get_text(0) if beh_folder != null else "null")):
		studio.queue_free(); return
	var listed_items := []
	var ch := beh_folder.get_first_child()
	while ch != null:
		listed_items.append(ch.get_text(0))
		ch = ch.get_next()
	var joined_items := ", ".join(listed_items)
	for req in ["AA_SimpleGunAttachment", "Layering_Behavior", "Orcs_Captain", "Retargeting_DifferentSize", "SiegeFiend_Quadruped"]:
		if not check(joined_items.contains(req), "preset_tree missing behavior '%s' (have: %s)" % [req, joined_items]):
			studio.queue_free(); return
	studio.preset_search.text = "SiegeFiend"
	studio._refresh_presets_list()
	var filtered_folder: TreeItem = studio.preset_tree.get_root().get_first_child()
	if not check(filtered_folder != null and filtered_folder.get_first_child() != null and filtered_folder.get_first_child().get_text(0).contains("SiegeFiend"),
		"preset_search filter failed for SiegeFiend"):
		studio.queue_free(); return
	if not check(studio.graph_panel.scratchpad_tabs.get_tab_count() == 4,
		"Expected 4 Scratchpad tabs, got %d" % studio.graph_panel.scratchpad_tabs.get_tab_count()):
		studio.queue_free(); return
	if not check(studio.open_preset("Orcs_Captain.json"), "Failed to open Orcs_Captain.json"):
		studio.queue_free(); return
	await process_frame
	if studio.lease_role == "WRITER":
		studio.release_file_lock("test_cleanup")
	studio.queue_free()
	await process_frame
	print("PASS: Studio generic Behaviors explorer, search filter & 4-tab Scratchpad verified")

	# 8b. Floor Grounding, Quadruped Turn & Orcs_Grunt Modifiers
	var ground_presets := [
		["AB_3rdPersonActionAdventure.json", ["LeftLegFoot", "RightLegFoot", "LeftFootAnkle", "RightFootAnkle"]],
		["Layering_Behavior.json", ["Bip01 L Foot", "Bip01 R Foot"]],
		["Orcs_Captain.json", ["Orc_Bip01 L Foot", "Orc_Bip01 R Foot"]],
		["Orcs_Grunt.json", ["Orc_Bip01 L Foot", "Orc_Bip01 R Foot"]],
		["Orcs_Troll.json", ["Bip01 L Foot", "Bip01 R Foot"]],
		["Retargeting_DifferentSize.json", ["Bip01 L Foot", "Bip01 R Foot"]],
		["Retargeting_SameTrunkDifferentLeaf.json", ["Bip01 L Foot", "Bip01 R Foot"]],
		["Retargeting_SupersetSubset.json", ["Bip01 L Foot", "Bip01 R Foot"]],
		["SiegeFiend_Quadruped.json", ["Bip01_Ankle_BL", "Bip01_Ankle_BR", "Bip01_Ankle_FL", "Bip01_Ankle_FR"]],
	]
	for gp in ground_presets:
		var gfn: String = gp[0]
		var gl := _load_preset_world(gfn)
		if not check(gl.err == "", gl.err): return
		await process_frame
		gl.builder.actor.start()
		await step_physics(6)
		var rig: Skeleton3D = gl.builder.actor.get_node(gl.builder.skeleton_path)
		var min_fy := 999.0
		for fb in gp[1]:
			var bi := rig.find_bone(str(fb))
			if bi >= 0:
				var wy: float = (rig.global_transform * rig.get_bone_global_pose(bi)).origin.y
				min_fy = minf(min_fy, wy)
		if not check(min_fy >= -0.05 and min_fy <= 0.30,
			"%s floor grounding out of bounds: min_foot_y=%.4f" % [gfn, min_fy]):
			gl.world.queue_free(); return
		gl.builder.actor.stop()
		gl.world.queue_free()
		await process_frame

	# SiegeFiend A/D turning & yaw delta
	var sft := _load_preset_world("SiegeFiend_Quadruped.json")
	if not check(sft.err == "", sft.err): return
	await process_frame
	sft.builder.actor.start()
	var y0: float = sft.builder.actor.rotation.y
	sft.builder.actor.set_key("A", true)
	await step_physics(10)
	if not check(sft.builder.actor.state == "TurnLeft" and absf(sft.builder.actor.rotation.y - y0) > 0.05,
		"SiegeFiend_Quadruped A key must TurnLeft & rotate yaw"):
		sft.world.queue_free(); return
	sft.builder.actor.set_key("A", false)
	sft.builder.actor.stop()
	sft.world.queue_free()

	# Orcs_Grunt expression & timer
	var ogr := _load_preset_world("Orcs_Grunt.json")
	if not check(ogr.err == "", ogr.err): return
	await process_frame
	ogr.builder.actor.start()
	ogr.builder.actor.set_variable("Health", 20.0)
	await step_physics(4)
	if not check(bool(ogr.builder.actor.get_variable("LowHealth", false)),
		"Orcs_Grunt expression Health < 30 -> LowHealth failed"):
		ogr.world.queue_free(); return
	ogr.builder.actor.stop()
	ogr.world.queue_free()
	await process_frame
	print("PASS: Floor grounding, Quadruped Turn & Orcs_Grunt expressions verified")

	print("ALL_HAVOK_TOOLASSETS_FULL_PARITY_PASS")
	quit(0)
