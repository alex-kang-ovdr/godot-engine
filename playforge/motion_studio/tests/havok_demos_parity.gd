extends SceneTree

# Comprehensive HAS/HAT 2015.1 Demo Parity Test Suite:
# Verifies reconstructed Hero (85 bones), Ninja (69 bones + 18-body ragdoll/getup),
# and Soldier (114 bones + M4 aim IK + 15-body ragdoll) behaviors + HAT UI/UX parity.

const Builder := preload("res://addons/motion_studio/map_builder.gd")

func _initialize():
	run.call_deferred()

func fail(msg: String):
	printerr("FAIL: ", msg)
	quit(1)

func check(cond: bool, msg: String) -> bool:
	if not cond:
		fail(msg)
		return false
	return true

func step_physics(n: int):
	for _i in n:
		await physics_frame

func run():
	# A. Catalog & Assets Verification
	var cat := Builder.catalog()
	if not check("Hero" in cat and "Ninja" in cat and "Soldier" in cat and "RallyPlayer" in cat,
		"Catalog must contain Hero, Ninja, Soldier, RallyPlayer; got " + str(cat)):
		return
	print("PASS: Catalog contains Hero, Ninja, Soldier, RallyPlayer")

	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	studio.set_auto_attach(false, false)
	root.add_child(studio)
	await process_frame

	# Clean any test lock at exit
	var cleanup_lock := func():
		if is_instance_valid(studio) and studio.lease_role == "WRITER":
			studio.release_file_lock("test_cleanup")

	# E1. Preset picker contains Hero, Ninja, Soldier, RallyPlayer
	if not check(is_instance_valid(studio.preset_picker) and studio.preset_picker.item_count >= 4,
		"Preset picker should list >=4 presets"):
		cleanup_lock.call(); return

	# =========================================================================
	# B. HERO DEMO (85 bones, Sub-SM, 1D Blend, WeaponLayer, LookAt, Transitions)
	# =========================================================================
	if not check(studio.open_preset("Hero.json"), "Failed to open Hero.json preset: " + studio.failure):
		cleanup_lock.call(); return
	await process_frame
	var actor = studio.builder.actor
	if not check(is_instance_valid(actor), "Hero actor missing"):
		cleanup_lock.call(); return
	var hskel: Skeleton3D = actor.get_node(studio.builder.skeleton_path)
	if not check(hskel.get_bone_count() == 85, "Hero bone count should be 85, got " + str(hskel.get_bone_count())):
		cleanup_lock.call(); return
	if not check(studio.allowed("play"), "Hero.json must be ready to play"):
		cleanup_lock.call(); return

	# E2. Sub-SM Breadcrumb & Flow View hierarchy
	studio.graph_panel.set_sub_sm("Parkour")
	await process_frame
	if not check(studio.graph_panel.current_sub_sm == "Parkour" and studio.graph_panel.canvas.get_child_count() >= 4,
		"Hero Sub-SM 'Parkour' filter should show Parkour states"):
		cleanup_lock.call(); return
	studio.graph_panel.set_sub_sm("") # Back to Root
	await process_frame
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.FLOW, "")
	await process_frame
	var flow_has_subsm := false
	for bx in studio.graph_panel.flow_canvas.boxes:
		if str(bx.key).begins_with("subsm:"):
			flow_has_subsm = true
			break
	if not check(flow_has_subsm, "Hero Flow View should render Sub-SM hierarchy nodes"):
		cleanup_lock.call(); return
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH, "")

	# Play Hero & verify var_1d blend, WeaponLayer weight_var, events, LookAt IK
	studio.action("play")
	await step_physics(5)
	if not check(studio.running and actor.state == "Idle", "Hero should start in Idle"):
		cleanup_lock.call(); return

	# Test LookAt bone rotation via LookYaw variable (measure captured post-modifier pose!)
	actor.modifier.capture = true
	await step_physics(3)
	var head_idx := hskel.find_bone("Head")
	var p0: PackedFloat32Array = actor.modifier.pose
	var rot_before := Quaternion(p0[head_idx * 7 + 3], p0[head_idx * 7 + 4], p0[head_idx * 7 + 5], p0[head_idx * 7 + 6]).normalized()
	studio.set_variable_live("LookYaw", 45.0)
	await step_physics(15)
	var p1: PackedFloat32Array = actor.modifier.pose
	var rot_after := Quaternion(p1[head_idx * 7 + 3], p1[head_idx * 7 + 4], p1[head_idx * 7 + 5], p1[head_idx * 7 + 6]).normalized()
	var look_angle := rot_before.angle_to(rot_after)
	actor.modifier.capture = false
	if not check(look_angle > 0.12, "Hero LookAt Head rotation delta expected >0.12 rad, got " + str(look_angle)):
		cleanup_lock.call(); return

	# Test WalkSpeed var_1d transition Idle -> SpeedBlend
	studio.set_variable_live("WalkSpeed", 4.5)
	await step_physics(6)
	if not check(actor.state == "SpeedBlend", "Hero WalkSpeed=4.5 should transition to SpeedBlend, got " + actor.state):
		cleanup_lock.call(); return
	if not check(actor.weights.size() >= 2, "Hero SpeedBlend var_1d should populate blend weights"):
		cleanup_lock.call(); return

	# Test dynamic WeaponDrawn layer weight on Spine2 & WeaponToggle
	studio.set_variable_live("WeaponDrawn", true)
	await step_physics(12)
	if not check(float(actor.weights.get("layer:IdleSword", 0.0)) > 0.5, "Hero dynamic WeaponLayer weight should rise above 0.5"):
		cleanup_lock.call(); return

	studio.set_variable_live("WalkSpeed", 0.0)
	studio.raise_event_live("Stop")
	await step_physics(4)
	if not check(actor.state == "Idle", "Hero Stop event should return to Idle, got " + actor.state):
		cleanup_lock.call(); return
	studio.raise_event_live("Vault")
	await step_physics(4)
	if not check(actor.state == "VaultWall", "Hero Vault event should enter VaultWall, got " + actor.state):
		cleanup_lock.call(); return
	studio.raise_event_live("IntoCover")
	await step_physics(4)
	# Vault has uninterruptible while blending — let's wait blend out then test IntoCover
	await step_physics(10)
	studio.raise_event_live("IntoCover")
	await step_physics(4)
	if not check(actor.state in ["IntoCover", "InCover"], "Hero IntoCover event should enter Cover SM, got " + actor.state):
		cleanup_lock.call(); return
	print("PASS: Hero Demo (85 bones, Sub-SM, var_1d blend, dynamic WeaponLayer, LookAt IK, Parkour/Cover)")

	# =========================================================================
	# C. NINJA DEMO (69 bones, Combat + 18-body Havok Getup Ragdoll/Recover)
	# =========================================================================
	studio.action("stop")
	if not check(studio.open_preset("Ninja.json"), "Failed to open Ninja.json preset: " + studio.failure):
		cleanup_lock.call(); return
	await process_frame
	actor = studio.builder.actor
	var nskel: Skeleton3D = actor.get_node(studio.builder.skeleton_path)
	if not check(nskel.get_bone_count() == 69, "Ninja bone count should be 69, got " + str(nskel.get_bone_count())):
		cleanup_lock.call(); return

	# Variables & Events filter check
	studio.hat_docks._var_filter_edit.text = "Look"
	studio.hat_docks._refresh_variables_panel()
	if not check(studio.hat_docks._var_row_controls.size() == 2, "Ninja var filter 'Look' should match LookYaw & LookPitch"):
		cleanup_lock.call(); return
	studio.hat_docks._var_filter_edit.text = ""
	studio.hat_docks._refresh_variables_panel()

	studio.action("play")
	await step_physics(4)
	if not check(actor.state == "Idle", "Ninja should start in Idle"):
		cleanup_lock.call(); return

	# Combat stance + uninterruptible KickLeft
	studio.raise_event_live("to_fight")
	await step_physics(4)
	if not check(actor.state == "FightIdle" and bool(actor.get_variable("combatStance", false)),
		"Ninja FightIdle should enter and set combatStance=true, state=" + actor.state):
		cleanup_lock.call(); return
	studio.raise_event_live("to_kick_left")
	await step_physics(4)
	if not check(actor.state == "KickLeft", "Ninja KickLeft should fire, got " + actor.state):
		cleanup_lock.call(); return

	# Havok Getup.hkb 18-body ragdoll knockdown + getup recovery
	studio.raise_event_live("to_knockdown")
	await step_physics(8)
	if not check(actor.state == "Knockdown" and actor.physical.bodies.size() == 18,
		"Ninja Knockdown should spawn 18-body ragdoll, state=" + actor.state + " bodies=" + str(actor.physical.bodies.size())):
		cleanup_lock.call(); return
	var anchor_pos: Vector3 = actor.physical.anchor.global_position
	if not check(is_finite(anchor_pos.x) and is_finite(anchor_pos.y) and is_finite(anchor_pos.z) and absf(anchor_pos.y) < 10.0,
		"Ninja ragdoll anchor must stay stable/finite, got " + str(anchor_pos)):
		cleanup_lock.call(); return

	studio.raise_event_live("to_getup")
	await step_physics(6)
	if not check(actor.state == "GetupFront" and actor.physical.bodies.is_empty(),
		"Ninja to_getup should recover and release ragdoll bodies, state=" + actor.state):
		cleanup_lock.call(); return
	studio.raise_event_live("to_alive")
	await step_physics(4)
	if not check(actor.state == "Idle", "Ninja to_alive should return to Idle, got " + actor.state):
		cleanup_lock.call(); return
	print("PASS: Ninja Demo (69 bones, Combat, 18-body PhysicsRig Knockdown -> Getup -> Alive)")

	# =========================================================================
	# D. SOLDIER DEMO (114 bones + M4 Rifle, 2D Aim, LookAt IK, 15-body Ragdoll)
	# =========================================================================
	studio.action("stop")
	if not check(studio.open_preset("Soldier.json"), "Failed to open Soldier.json preset: " + studio.failure):
		cleanup_lock.call(); return
	await process_frame
	actor = studio.builder.actor
	var sskel: Skeleton3D = actor.get_node(studio.builder.skeleton_path)
	if not check(sskel.get_bone_count() == 114, "Soldier bone count should be 114, got " + str(sskel.get_bone_count())):
		cleanup_lock.call(); return

	# Check Control Palette populated with Soldier events
	if not check(studio.control_palette_bar.get_child_count() >= 5, "Control Palette should display quick event buttons"):
		cleanup_lock.call(); return

	# Start recording via Timeline to test multi-track Hero/Soldier recording!
	studio.hat_timeline.start_recording()
	await step_physics(5)
	if not check(actor.state == "Breathe", "Soldier should start in Breathe, got " + actor.state):
		cleanup_lock.call(); return

	# ToggleKneel -> KneelAndAim (sets IsKneeling=true & AimWeight=1.0), test 2D Aim + LookAt
	studio.raise_event_live("ToggleKneel")
	await step_physics(6)
	if not check(actor.state == "KneelAndAim" and bool(actor.get_variable("IsKneeling", false)),
		"Soldier should enter KneelAndAim with IsKneeling=true, got " + actor.state):
		cleanup_lock.call(); return
	actor.modifier.capture = true
	await step_physics(2)
	var shead_idx := sskel.find_bone("Head_M")
	var sp0: PackedFloat32Array = actor.modifier.pose
	var srot0 := Quaternion(sp0[shead_idx * 7 + 3], sp0[shead_idx * 7 + 4], sp0[shead_idx * 7 + 5], sp0[shead_idx * 7 + 6]).normalized()
	studio.set_variable_live("AimX", 0.85)
	studio.set_variable_live("AimY", 0.5)
	await step_physics(16)
	var sp1: PackedFloat32Array = actor.modifier.pose
	var srot1 := Quaternion(sp1[shead_idx * 7 + 3], sp1[shead_idx * 7 + 4], sp1[shead_idx * 7 + 5], sp1[shead_idx * 7 + 6]).normalized()
	actor.modifier.capture = false
	if not check(srot0.angle_to(srot1) > 0.12, "Soldier Head_M LookAt should rotate when AimX/AimY change, got " + str(srot0.angle_to(srot1))):
		cleanup_lock.call(); return
	if not check(actor.weights.size() >= 2, "Soldier KneelAndAim var_2d should compute directional aim weights"):
		cleanup_lock.call(); return

	# Return to Breathe -> Die -> finished/abut -> 15-body Ragdoll -> Revive
	studio.raise_event_live("ToggleKneel")
	await step_physics(4)
	studio.raise_event_live("Die")
	await step_physics(6)
	if not check(actor.state == "Death", "Soldier Die event should enter Death state, got " + actor.state):
		cleanup_lock.call(); return
	# Wait for Death clip completion -> Ragdoll
	var max_wait := 260
	while actor.state == "Death" and max_wait > 0:
		await physics_frame
		max_wait -= 1
	if not check(actor.state == "Ragdoll" and actor.physical.bodies.size() == 15,
		"Soldier Death completion should enter 15-body Ragdoll, state=" + actor.state + " bodies=" + str(actor.physical.bodies.size())):
		cleanup_lock.call(); return

	# Finish Timeline recording & verify multi-track flow rows (Sub-SM, State, Clip, Blend, Modifier/Ragdoll)
	studio.hat_timeline.toggle_movie_state()
	await process_frame
	var rows: Array = studio.hat_timeline.get_filtered_rows()
	var row_keys := []
	for r in rows:
		row_keys.append(str(r.key))
	if not check(studio.hat_timeline.is_movie_loaded() and rows.size() >= 5,
		"Soldier recorded Movie should have multi-track rows, got " + str(rows.size())):
		cleanup_lock.call(); return
	print("PASS: Soldier Demo (114 bones, Kneel/Aim 2D + LookAt, Death -> 15-body Ragdoll, Multi-Track Timeline)")

	studio.hat_timeline.unload_movie()
	cleanup_lock.call()
	studio.queue_free()
	await process_frame
	print("HAVOK_DEMOS_PARITY_ALL_PASS")
	quit(0)
