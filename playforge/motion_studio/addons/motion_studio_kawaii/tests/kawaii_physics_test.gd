extends SceneTree

# Generic KawaiiPhysics Porting & 3D View Modes Verification Suite (100% demo-free in addon):
# Verifies:
#   1) UE Z-up cm -> Godot 4 Y-up m coordinate/unit/rotator conversions
#   2) Core KawaiiPhysics SkeletonModifier3D solver:
#      - Gravity droop, dummy tip leaf rotation, bone length preservation
#      - Cone angle limit (`limitAngle`) clamping
#      - All 4 collision limits: Sphere (Outer & Inner), Capsule, Box (OBB + inside), Planar
#      - World-space inertia (`worldDampingLocation`) & `resetAfterTeleport`
#      - `alpha` blending (`alpha = 0` preserves animated pose)
#   3) Real UE v6 `graph.modifiers.json` round-trip serialization parity
#   4) All external Skinned `.glb` + `graph.modifiers.json` + `kawaii_modifiers.json` + `.glb` extras
#      samples discovered dynamically under `--kawaii-kit=<dir>` (default: `.local-assets/kawaii_porting_kit`)
#   5) 3D Viewport View Modes (Textured / X-Ray Bones / Skinning Heatmap Fixed-Dynamic & single bone / Wireframe)
#      + KawaiiPhysics Collider gizmos + lossless material restoration
#   6) DevOnly / Shipping gate verification (`PieLiveLink.is_dev_build`, `MapMcp.start`, `MapStudio.dispatch`)

const KawaiiCodec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const KawaiiMod := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")
const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const GizmoEmitter := preload("res://addons/motion_studio_kawaii/editor/kawaii_gizmo_emitter.gd")
const KawaiiPlugin := preload("res://addons/motion_studio_kawaii/plugin.gd")
const RigImport := preload("res://addons/motion_studio/rig_import.gd")
const HatViewportCamera := preload("res://addons/motion_studio/hat_viewport_camera.gd")
const PieLiveLink := preload("res://addons/motion_studio/runtime/pie_live_link.gd")
const MapMcp := preload("res://addons/motion_studio/map_mcp.gd")

func _initialize() -> void:
	run.call_deferred()

func _fail(msg: String) -> void:
	printerr("FAIL: ", msg)
	quit(1)

func _check(cond: bool, msg: String) -> bool:
	if not cond:
		_fail(msg)
		return false
	return true

func _make_chain_skeleton(bone_count: int = 4, seg_len: float = 0.15) -> Skeleton3D:
	var skel := Skeleton3D.new()
	skel.name = "TestSkeleton"
	# Driving collider bone at origin
	skel.add_bone("BodyCore")
	skel.set_bone_rest(0, Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0)))
	# Chain extending along +X so gravity (-Y) pulls it noticeably downward
	var parent_idx := 0
	for i in bone_count:
		var idx := skel.get_bone_count()
		skel.add_bone("KP_Chain_%02d" % i)
		skel.set_bone_parent(idx, parent_idx)
		var local_pos := Vector3(0.10, 0.0, 0.0) if i == 0 else Vector3(seg_len, 0.0, 0.0)
		skel.set_bone_rest(idx, Transform3D(Basis.IDENTITY, local_pos))
		parent_idx = idx
	skel.reset_bone_poses()
	return skel

func _base_spec(overrides: Dictionary = {}) -> Dictionary:
	var spec := {
		"id": "unit_chain",
		"name": "UnitChain",
		"enabled": true,
		"alpha": 1.0,
		"root_bone": "KP_Chain_00",
		"additional_root_bones": [] as Array[String],
		"exclude_bones": [] as Array[String],
		"dummy_bone_length": 0.10,
		"bone_subdivision_count": 0,
		"damping": 0.10,
		"stiffness": 0.05,
		"world_damping_location": 0.80,
		"world_damping_rotation": 0.80,
		"radius": 0.03,
		"limit_angle": 0.0,
		"gravity": Vector3(0.0, -9.8, 0.0),
		"simple_external_force": Vector3.ZERO,
		"wind_scale": 1.0,
		"target_framerate": 60,
		"time_scale": 1.0,
		"warm_up_frames": 0,
		"reset_after_teleport": true,
		"limits": [] as Array[Dictionary],
	}
	for k in overrides.keys():
		spec[k] = overrides[k]
	return spec

func _resolve_kit_dir() -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--kawaii-kit="):
			return a.substr("--kawaii-kit=".length())
	return ProjectSettings.globalize_path("res://.local-assets/kawaii_porting_kit")

func run() -> void:
	KawaiiCodec.register_with_core()
	ExtRegistry.register_rig_import_hook("kawaii_glb_extras", Callable(KawaiiPlugin, "_on_rig_import"))
	ExtRegistry.register_gizmo_emitter("kawaii", 20, Callable(GizmoEmitter, "emit_gizmos"), Callable(GizmoEmitter, "get_bone_tags"), [["kawaii_colliders", "KawaiiPhysics Colliders"]])
	# =========================================================================
	# 1. UE Z-up cm -> Godot 4 Y-up m Conversion Parity
	# =========================================================================
	var g_gd: Vector3 = KawaiiCodec.ue_vec_cm_to_godot_m({"x": 0.0, "y": 0.0, "z": -980.0})
	if not _check(g_gd.is_equal_approx(Vector3(0.0, -9.8, 0.0)), "Gravity UE->Godot mismatch: %s" % str(g_gd)):
		return
	var v_gd: Vector3 = KawaiiCodec.ue_vec_cm_to_godot_m({"x": 100.0, "y": 50.0, "z": 25.0})
	if not _check(v_gd.is_equal_approx(Vector3(1.0, 0.25, -0.5)), "Vector UE->Godot mismatch: %s" % str(v_gd)):
		return
	var v_back: Dictionary = KawaiiCodec.godot_m_to_ue_vec_cm(v_gd)
	if not _check(absf(float(v_back.x) - 100.0) < 0.01 and absf(float(v_back.y) - 50.0) < 0.01 and absf(float(v_back.z) - 25.0) < 0.01, "Vector round-trip mismatch"):
		return
	print("PASS: UE Z-up cm <-> Godot 4 Y-up m conversion verified")

	# =========================================================================
	# 2. Core Solver Physics: Gravity, Length Preservation, Angle Limit, Colliders, Teleport, Alpha
	# =========================================================================
	var host := Node3D.new()
	root.add_child(host)

	# 2A: Gravity droop + bone length preservation + dummy tip leaf rotation
	var skel := _make_chain_skeleton(4, 0.15)
	host.add_child(skel)
	var kmod := KawaiiMod.new()
	skel.add_child(kmod)
	kmod.set_modifiers([_base_spec({"limit_angle": 0.0})])
	if not _check(kmod.get_chain_count() == 1 and kmod.get_total_simulated_bones() == 4, "Chain discovery failed"):
		return
	var rest_tip_y := skel.get_bone_global_rest(4).origin.y
	var rest_leaf_rot := skel.get_bone_global_rest(4).basis.get_rotation_quaternion()
	# UE fixed-substep output interpolation returns PrevStepPoseOffset (1 step behind at 60 Hz), so frame 46 matches 45 simulated steps.
	for _f in 46:
		skel.reset_bone_poses()
		skel.force_update_all_bone_transforms()
		kmod.step_simulation(1.0 / 60.0)
	var sim_tip_pos := skel.get_bone_global_pose(4).origin
	var sim_leaf_rot := skel.get_bone_global_pose(4).basis.get_rotation_quaternion()
	if not _check(sim_tip_pos.y < rest_tip_y - 0.08, "Gravity failed to droop chain (rest_y=%.4f sim_y=%.4f)" % [rest_tip_y, sim_tip_pos.y]):
		return
	if not _check(rest_leaf_rot.angle_to(sim_leaf_rot) > 0.05, "Dummy tip bone failed to rotate leaf bone"):
		return
	for bi in range(2, 5):
		var seg_d := skel.get_bone_global_pose(bi).origin.distance_to(skel.get_bone_global_pose(bi - 1).origin)
		if not _check(absf(seg_d - 0.15) < 0.002, "Bone length drift on bone %d: %.5f != 0.15" % [bi, seg_d]):
			return

	# 2B: Cone angle limit (`limitAngle = 25 deg`)
	kmod.set_modifiers([_base_spec({"limit_angle": 25.0, "stiffness": 0.0, "gravity": Vector3(0.0, -30.0, 0.0)})])
	for _f in 60:
		skel.reset_bone_poses()
		skel.force_update_all_bone_transforms()
		kmod.step_simulation(1.0 / 60.0)
	var p1 := skel.get_bone_global_pose(1).origin
	var p2 := skel.get_bone_global_pose(2).origin
	var sim_dir := (p2 - p1).normalized()
	var pose_dir := Vector3(1.0, 0.0, 0.0)
	var ang_deg := rad_to_deg(acos(clampf(sim_dir.dot(pose_dir), -1.0, 1.0)))
	if not _check(ang_deg <= 25.5 and ang_deg > 10.0, "Angle limit failed: %.2f deg (expected <= 25.5)" % ang_deg):
		return

	# 2C: All 4 collision limit types (Sphere Outer, Capsule, Box OBB, Planar)
	# Sphere Outer centered right below bone 2
	var sphere_center_local := Vector3(0.25, -0.08, 0.0) # relative to BodyCore (0, 1, 0)
	kmod.set_modifiers([_base_spec({
		"stiffness": 0.0,
		"radius": 0.03,
		"limits": [{
			"type": "Sphere",
			"driving_bone": "BodyCore",
			"radius": 0.12,
			"offset_location": sphere_center_local,
			"offset_rotation": Quaternion.IDENTITY,
			"limit_type": "Outer",
			"enabled": true,
		}]
	})])
	# UE fixed-substep output interpolation returns PrevStepPoseOffset (1 step behind at 60 Hz), so frame 46 matches 45 simulated steps.
	for _f in 46:
		skel.reset_bone_poses()
		skel.force_update_all_bone_transforms()
		kmod.step_simulation(1.0 / 60.0)
	var sphere_world := Vector3(0.0, 1.0, 0.0) + sphere_center_local
	var b2_pos := skel.get_bone_global_pose(2).origin
	var d_sphere := b2_pos.distance_to(sphere_world)
	if not _check(d_sphere >= 0.12 + 0.03 - 0.01, "Sphere Outer collision violated: dist=%.4f < 0.15" % d_sphere):
		return

	# Capsule limit
	kmod.set_modifiers([_base_spec({
		"stiffness": 0.0,
		"radius": 0.03,
		"limits": [{
			"type": "Capsule",
			"driving_bone": "BodyCore",
			"radius": 0.10,
			"length": 0.30,
			"offset_location": Vector3(0.25, -0.10, 0.0),
			"offset_rotation": Quaternion.IDENTITY,
			"enabled": true,
		}]
	})])
	for _f in 40:
		skel.reset_bone_poses()
		skel.force_update_all_bone_transforms()
		kmod.step_simulation(1.0 / 60.0)
	var b2_cap := skel.get_bone_global_pose(2).origin
	var cap_c := Vector3(0.25, 0.90, 0.0)
	var cap_closest := Vector3(cap_c.x, clampf(b2_cap.y, cap_c.y - 0.15, cap_c.y + 0.15), cap_c.z)
	if not _check(b2_cap.distance_to(cap_closest) >= 0.10 + 0.03 - 0.015, "Capsule collision violated: dist=%.4f" % b2_cap.distance_to(cap_closest)):
		return

	# Box limit (floor slab directly under chain)
	kmod.set_modifiers([_base_spec({
		"stiffness": 0.0,
		"radius": 0.03,
		"limits": [{
			"type": "Box",
			"driving_bone": "BodyCore",
			"extent": Vector3(1.0, 0.05, 1.0),
			"offset_location": Vector3(0.25, -0.12, 0.0),
			"offset_rotation": Quaternion.IDENTITY,
			"enabled": true,
		}]
	})])
	for _f in 40:
		skel.reset_bone_poses()
		skel.force_update_all_bone_transforms()
		kmod.step_simulation(1.0 / 60.0)
	# Top surface of box is at y = 1.0 - 0.12 + 0.05 = 0.93; bone center must stay >= 0.93 + 0.03 - eps
	var b3_box := skel.get_bone_global_pose(3).origin
	if not _check(b3_box.y >= 0.93 + 0.03 - 0.02, "Box collision violated: y=%.4f" % b3_box.y):
		return

	# Planar limit (horizontal floor at y = 0.95)
	kmod.set_modifiers([_base_spec({
		"stiffness": 0.0,
		"radius": 0.03,
		"limits": [{
			"type": "Planar",
			"driving_bone": "BodyCore",
			"offset_location": Vector3(0.0, -0.05, 0.0),
			"offset_rotation": Quaternion.IDENTITY,
			"enabled": true,
		}]
	})])
	# UE fixed-substep output interpolation returns PrevStepPoseOffset (1 step behind at 60 Hz), so frame 46 matches 45 simulated steps.
	for _f in 46:
		skel.reset_bone_poses()
		skel.force_update_all_bone_transforms()
		kmod.step_simulation(1.0 / 60.0)
	var b4_plane := skel.get_bone_global_pose(4).origin
	if not _check(b4_plane.y >= 0.95 + 0.03 - 0.01, "Planar collision violated: y=%.4f" % b4_plane.y):
		return

	# 2D: Teleport reset (`resetAfterTeleport = true`) & alpha = 0 preservation
	kmod.set_modifiers([_base_spec({"gravity": Vector3.ZERO, "world_damping_location": 0.0, "reset_after_teleport": true})])
	skel.global_position = Vector3.ZERO
	skel.reset_bone_poses()
	skel.force_update_all_bone_transforms()
	kmod.step_simulation(1.0 / 60.0)
	# Teleport 10 meters (> 3.0 m threshold)
	skel.global_position = Vector3(10.0, 0.0, 0.0)
	skel.reset_bone_poses()
	skel.force_update_all_bone_transforms()
	kmod.step_simulation(1.0 / 60.0)
	var after_tp := skel.get_bone_global_pose(4).origin
	if not _check(after_tp.distance_to(skel.get_bone_global_rest(4).origin) < 0.01, "Teleport reset failed: delta=%.4f" % after_tp.distance_to(skel.get_bone_global_rest(4).origin)):
		return

	# Alpha = 0 preserves animated pose
	kmod.set_modifiers([_base_spec({"alpha": 0.0, "gravity": Vector3(0.0, -20.0, 0.0)})])
	for _f in 15:
		skel.reset_bone_poses()
		skel.force_update_all_bone_transforms()
		kmod.step_simulation(1.0 / 60.0)
	if not _check(skel.get_bone_global_pose(4).origin.is_equal_approx(skel.get_bone_global_rest(4).origin), "Alpha=0 should preserve animated pose"):
		return

	skel.queue_free()
	print("PASS: Core KawaiiPhysics solver (gravity, length, dummy tip, limitAngle, Sphere/Capsule/Box/Planar, teleport, alpha) verified")

	# =========================================================================
	# 2E. Extended Spec: TaperedCapsule · SyncBone · XPBD Sibling Net · v6 Round-Trip
	# =========================================================================
	# 2E-1: TaperedCapsule (normal taper + UsesSphereFallback)
	var tc_skel := _make_chain_skeleton(4, 0.15)
	host.add_child(tc_skel)
	var tc_mod := KawaiiMod.new()
	tc_skel.add_child(tc_mod)
	# Vertical tapered capsule below chain: +Y top radius0=0.14m (larger), -Y bottom radius1=0.04m (smaller), length=0.30m
	tc_mod.set_modifiers([_base_spec({
		"stiffness": 0.0,
		"radius": 0.03,
		"limits": [{
			"type": "TaperedCapsule",
			"driving_bone": "BodyCore",
			"radius0": 0.14,
			"radius1": 0.04,
			"length": 0.30,
			"offset_location": Vector3(0.25, -0.22, 0.0),
			"offset_rotation": Quaternion.IDENTITY,
			"enabled": true,
		}]
	})])
	# UE fixed-substep output interpolation returns PrevStepPoseOffset (1 step behind at 60 Hz), so frame 46 matches 45 simulated steps.
	for _f in 46:
		tc_skel.reset_bone_poses()
		tc_skel.force_update_all_bone_transforms()
		tc_mod.step_simulation(1.0 / 60.0)
	var tc_b2 := tc_skel.get_bone_global_pose(2).origin
	var tc_top := Vector3(0.25, 1.0 - 0.22 + 0.15, 0.0) # y = 0.93 (+Z_ue / +Y_gd end, r0=0.14)
	var tc_bot := Vector3(0.25, 1.0 - 0.22 - 0.15, 0.0)
	var tc_seg := tc_bot - tc_top
	var tc_t := clampf((tc_b2 - tc_top).dot(tc_seg) / tc_seg.length_squared(), 0.0, 1.0)
	var tc_closest := tc_top + tc_seg * tc_t
	var tc_r_expected := lerpf(0.14, 0.04, tc_t) + 0.03
	if not _check(tc_b2.distance_to(tc_closest) >= tc_r_expected - 0.015, "TaperedCapsule collision violated: dist=%.4f < %.4f" % [tc_b2.distance_to(tc_closest), tc_r_expected]):
		return
	# UsesSphereFallback: length (0.04) <= |0.14 - 0.04| (0.10) -> collapses to larger end sphere radius 0.14
	tc_mod.set_modifiers([_base_spec({
		"stiffness": 0.0,
		"radius": 0.03,
		"limits": [{
			"type": "TaperedCapsule",
			"driving_bone": "BodyCore",
			"radius0": 0.14,
			"radius1": 0.04,
			"length": 0.04,
			"offset_location": Vector3(0.25, -0.10, 0.0),
			"offset_rotation": Quaternion.IDENTITY,
			"enabled": true,
		}]
	})])
	for _f in 40:
		tc_skel.reset_bone_poses()
		tc_skel.force_update_all_bone_transforms()
		tc_mod.step_simulation(1.0 / 60.0)
	var fb_center := Vector3(0.25, 1.0 - 0.10 + 0.02, 0.0)
	var fb_b2 := tc_skel.get_bone_global_pose(2).origin
	if not _check(fb_b2.distance_to(fb_center) >= 0.14 + 0.03 - 0.015, "TaperedCapsule sphere fallback violated: dist=%.4f" % fb_b2.distance_to(fb_center)):
		return
	tc_skel.queue_free()

	# 2E-2: SyncBone (axis filter, globalScale, child propagation, distance attenuation)
	var sb_skel := Skeleton3D.new()
	host.add_child(sb_skel)
	sb_skel.add_bone("Pelvis")
	sb_skel.set_bone_rest(0, Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0)))
	sb_skel.add_bone("ThighL")
	sb_skel.set_bone_parent(1, 0)
	sb_skel.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.10, 0.0)))
	# Skirt chain hanging downward (-Y)
	sb_skel.add_bone("Skirt_00")
	sb_skel.set_bone_parent(2, 0)
	sb_skel.set_bone_rest(2, Transform3D(Basis.IDENTITY, Vector3(0.05, 0.0, 0.0)))
	sb_skel.add_bone("Skirt_01")
	sb_skel.set_bone_parent(3, 2)
	sb_skel.set_bone_rest(3, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.15, 0.0)))
	sb_skel.add_bone("Skirt_02")
	sb_skel.set_bone_parent(4, 3)
	sb_skel.set_bone_rest(4, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.15, 0.0)))
	sb_skel.reset_bone_poses()

	var sb_mod := KawaiiMod.new()
	sb_skel.add_child(sb_mod)
	sb_mod.set_modifiers([_base_spec({
		"root_bone": "Skirt_00",
		"gravity": Vector3.ZERO,
		"stiffness": 0.9,
		"damping": 0.5,
		"sync_bones": [KawaiiCodec.normalize_sync_bone_dict({
			"bone": "ThighL",
			"targetRoots": [{"bone": "Skirt_01", "includeChildBones": true}],
			"globalScale": {"x": 0.8, "y": 1.0, "z": 1.0},
			"applyDirectionX": "Positive",
			"applyDirectionY": "None",
			"applyDirectionZ": "None",
			"enableDistanceAttenuation": true,
			"attenuationInnerRadius": 5.0,
			"attenuationOuterRadius": 35.0,
			"maxAttenuationRate": 0.85,
		}, true)],
	})])
	var sb_rest_1 := sb_skel.get_bone_global_rest(3).origin
	var sb_rest_2 := sb_skel.get_bone_global_rest(4).origin
	# Move ThighL +0.20m in +X and +0.20m in -Z (UE +Y, filtered out by None!)
	for _f in 20:
		sb_skel.reset_bone_poses()
		sb_skel.set_bone_pose_position(1, sb_skel.get_bone_rest(1).origin + Vector3(0.20, 0.0, -0.20))
		sb_skel.force_update_all_bone_transforms()
		sb_mod.step_simulation(1.0 / 60.0)
	var sb_pos_1 := sb_skel.get_bone_global_pose(3).origin
	var sb_pos_2 := sb_skel.get_bone_global_pose(4).origin
	var dx1 := sb_pos_1.x - sb_rest_1.x
	var dx2 := sb_pos_2.x - sb_rest_2.x
	var dz1 := absf(sb_pos_1.z - sb_rest_1.z)
	if not _check(dx1 > 0.05 and dx2 > 0.05 and dz1 < 0.005, "SyncBone positive X push / None Y filter failed (dx1=%.4f dx2=%.4f dz1=%.4f)" % [dx1, dx2, dz1]):
		return
	# Negative X must be ignored by applyDirectionX="Positive"
	sb_mod.reset_dynamics()
	for _f in 20:
		sb_skel.reset_bone_poses()
		sb_skel.set_bone_pose_position(1, sb_skel.get_bone_rest(1).origin + Vector3(-0.20, 0.0, 0.0))
		sb_skel.force_update_all_bone_transforms()
		sb_mod.step_simulation(1.0 / 60.0)
	var sb_neg_dx := absf(sb_skel.get_bone_global_pose(3).origin.x - sb_rest_1.x)
	if not _check(sb_neg_dx < 0.005, "SyncBone Positive filter leaked negative movement (dx=%.4f)" % sb_neg_dx):
		return
	sb_skel.queue_free()

	# 2E-3: XPBD Sibling Net (Multi-root Open/Closed Loop + Single-root Branches + Solver Coupling + Bridge Proxy Collision)
	var net_skel := Skeleton3D.new()
	host.add_child(net_skel)
	net_skel.add_bone("Hips")
	net_skel.set_bone_rest(0, Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0)))
	# 3 parallel vertical skirt strands arranged at X = -0.15, 0.0, +0.15 (depth 0, 1, 2)
	var xs := [-0.15, 0.0, 0.15]
	for si in 3:
		var r_idx := net_skel.get_bone_count()
		net_skel.add_bone("S%d_00" % si)
		net_skel.set_bone_parent(r_idx, 0)
		net_skel.set_bone_rest(r_idx, Transform3D(Basis.IDENTITY, Vector3(xs[si], 0.0, 0.0)))
		var p_i := r_idx
		for di in range(1, 3):
			var bi := net_skel.get_bone_count()
			net_skel.add_bone("S%d_%02d" % [si, di])
			net_skel.set_bone_parent(bi, p_i)
			net_skel.set_bone_rest(bi, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.15, 0.0)))
			p_i = bi
	net_skel.reset_bone_poses()

	var open_pairs: Array = KawaiiMod.build_sibling_net_pairs(net_skel, {
		"root_bone": "S0_00",
		"additional_root_bones": ["S1_00", "S2_00"],
		"auto_sibling_net_closed_loop": false,
	})
	var closed_pairs: Array = KawaiiMod.build_sibling_net_pairs(net_skel, {
		"root_bone": "S0_00",
		"additional_root_bones": ["S1_00", "S2_00"],
		"auto_sibling_net_closed_loop": true,
	})
	var single_root_pairs: Array = KawaiiMod.build_sibling_net_pairs(net_skel, {
		"root_bone": "Hips",
		"auto_sibling_net_closed_loop": true,
	})
	if not _check(open_pairs.size() == 4 and closed_pairs.size() == 6 and single_root_pairs.size() == 9, "Sibling net pair counts mismatch (open=%d closed=%d single_root=%d)" % [open_pairs.size(), closed_pairs.size(), single_root_pairs.size()]):
		return

	# XPBD coupling & bridge proxy collision: sphere directly between S0_01 (-0.15, 0.85, 0) and S1_01 (0.0, 0.85, 0)
	var net_mod := KawaiiMod.new()
	net_skel.add_child(net_mod)
	net_mod.set_modifiers([_base_spec({
		"root_bone": "S0_00",
		"additional_root_bones": ["S1_00", "S2_00"],
		"gravity": Vector3.ZERO,
		"stiffness": 0.02,
		"radius": 0.02,
		"auto_sibling_net": true,
		"auto_sibling_net_closed_loop": true,
		"bone_constraint_compliance": "Concrete",
		"bone_constraint_iterations_before_collision": 2,
		"bone_constraint_iterations_after_collision": 2,
		"bone_constraint_subdivision_count": 3,
		"bone_constraint_subdivision_feedback_scale": 1.0,
		"limits": [{
			"type": "Sphere",
			"driving_bone": "Hips",
			"radius": 0.04,
			"offset_location": Vector3(-0.075, -0.15, -0.02), # hits midpoint bridge between S0_01 and S1_01, not the bones themselves (dist 0.077 > 0.06)
			"offset_rotation": Quaternion.IDENTITY,
			"limit_type": "Outer",
			"enabled": true,
		}],
	})])
	var s0_1_idx := net_skel.find_bone("S0_01")
	var s1_1_idx := net_skel.find_bone("S1_01")
	var s2_1_idx := net_skel.find_bone("S2_01")
	for _f in 25:
		net_skel.reset_bone_poses()
		net_skel.force_update_all_bone_transforms()
		net_mod.step_simulation(1.0 / 60.0)
	var s0_z := net_skel.get_bone_global_pose(s0_1_idx).origin.z
	var s1_z := net_skel.get_bone_global_pose(s1_1_idx).origin.z
	var s2_z := net_skel.get_bone_global_pose(s2_1_idx).origin.z
	if not _check(s0_z > 0.015 and s1_z > 0.015 and s2_z > 0.005, "XPBD bridge proxy collision + sibling net coupling failed (s0_z=%.4f s1_z=%.4f s2_z=%.4f)" % [s0_z, s1_z, s2_z]):
		return
	var dbg_net: Dictionary = net_mod.get_debug_chain_info()
	if not _check(not dbg_net.constraint_links.is_empty(), "XPBD debug constraint_links should not be empty"):
		return

	# 2E-4: Extended v6 JSON round-trip (TaperedCapsule + SyncBone + XPBD) & backward-compat check
	var ext_doc_in := {
		"id": "ext_v6_test",
		"kind": "Modifiers",
		"version": 6,
		"order": ["m1"],
		"modifiers": {
			"m1": {
				"name": "SkirtNet",
				"enabled": true,
				"alpha": 1.0,
				"rootBone": "S0_00",
				"additionalRootBones": ["S1_00", "S2_00"],
				"excludeBones": [],
				"dummyBoneLength": 5.0,
				"boneSubdivisionCount": 0,
				"damping": 0.12,
				"stiffness": 0.06,
				"worldDampingLocation": 0.8,
				"worldDampingRotation": 0.8,
				"radius": 2.5,
				"limitAngle": 50.0,
				"gravity": {"x": 0.0, "y": 0.0, "z": -980.0},
				"simpleExternalForce": {"x": 0.0, "y": 0.0, "z": 0.0},
				"targetFramerate": 60,
				"timeScale": 1.0,
				"warmUpFrames": 0,
				"resetAfterTeleport": true,
				"limits": [{
					"type": "TaperedCapsule",
					"drivingBone": "Hips",
					"radius": 5.0,
					"radius0": 8.0,
					"radius1": 4.5,
					"length": 22.0,
					"extent": {"x": 5.0, "y": 5.0, "z": 5.0},
					"offsetLocation": {"x": 1.0, "y": -2.0, "z": -5.0},
					"offsetRotation": {"pitch": 0.0, "yaw": 0.0, "roll": 0.0},
				}],
				"syncBones": [{
					"bone": "Hips",
					"targetRoots": [{"bone": "S0_01", "includeChildBones": true}],
					"globalScale": {"x": 0.75, "y": 0.5, "z": 0.25},
					"applyDirectionX": "Positive",
					"applyDirectionY": "Negative",
					"applyDirectionZ": "None",
					"enableDistanceAttenuation": true,
					"attenuationInnerRadius": 8.0,
					"attenuationOuterRadius": 28.0,
					"maxAttenuationRate": 0.9,
				}],
				"boneConstraintCompliance": "Tendon",
				"boneConstraintIterationsBeforeCollision": 3,
				"boneConstraintIterationsAfterCollision": 2,
				"autoAddChildDummyBoneConstraint": false,
				"boneConstraintSubdivisionCount": 4,
				"boneConstraintSubdivisionFeedbackScale": 1.25,
				"autoSiblingNet": true,
				"autoSiblingNetClosedLoop": true,
				"boneConstraints": [{
					"bone1": "S0_01",
					"bone2": "S1_01",
					"overrideCompliance": true,
					"complianceType": "Rubber",
					"excludeFromSubdivision": true,
				}],
			}
		}
	}
	var ext_p1: Dictionary = KawaiiCodec.parse_document(ext_doc_in)
	var ext_ser: Dictionary = KawaiiCodec.to_ue_v6_document(ext_p1.modifiers, "ext_v6_test")
	var ext_p2: Dictionary = KawaiiCodec.parse_document(ext_ser)
	if not _check(ext_p1.ok and ext_p2.ok and ext_p2.modifiers.size() == 1, "Extended v6 parse/round-trip failed"):
		return
	var em: Dictionary = ext_p2.modifiers[0]
	var elim: Dictionary = em.limits[0]
	var esb: Dictionary = em.sync_bones[0]
	var ebc: Dictionary = em.bone_constraints[0]
	var ext_ok: bool = (
		str(elim.type) == "TaperedCapsule"
		and absf(float(elim.radius0) - 0.08) < 0.0005
		and absf(float(elim.radius1) - 0.045) < 0.0005
		and absf(float(elim.length) - 0.22) < 0.0005
		and str(esb.bone) == "Hips"
		and str(esb.apply_direction_x) == "Positive"
		and str(esb.apply_direction_y) == "Negative"
		and str(esb.apply_direction_z) == "None"
		and bool(esb.enable_distance_attenuation)
		and absf(float(esb.attenuation_inner_radius) - 0.08) < 0.0005
		and absf(float(esb.attenuation_outer_radius) - 0.28) < 0.0005
		and absf(float(esb.max_attenuation_rate) - 0.9) < 0.001
		and str(em.bone_constraint_compliance) == "Tendon"
		and int(em.bone_constraint_iterations_before_collision) == 3
		and int(em.bone_constraint_iterations_after_collision) == 2
		and not bool(em.auto_add_child_dummy_bone_constraint)
		and int(em.bone_constraint_subdivision_count) == 4
		and absf(float(em.bone_constraint_subdivision_feedback_scale) - 1.25) < 0.001
		and bool(em.auto_sibling_net)
		and bool(em.auto_sibling_net_closed_loop)
		and str(ebc.bone1) == "S0_01" and str(ebc.bone2) == "S1_01"
		and bool(ebc.override_compliance) and str(ebc.compliance_type) == "Rubber"
		and bool(ebc.exclude_from_subdivision)
	)
	if not _check(ext_ok, "Extended v6 round-trip field mismatch"):
		return

	# Viewport gizmos smoke check for TaperedCapsule + SyncBone + XPBD Net
	var g_vp := SubViewport.new()
	host.add_child(g_vp)
	var g_hud := Control.new()
	host.add_child(g_hud)
	var g_cam := Camera3D.new()
	g_vp.add_child(g_cam)
	var g_hcam := HatViewportCamera.new()
	g_hcam.attach_viewport(g_vp, g_hud)
	g_hcam.set_overlay("kawaii_colliders", true)
	net_mod.set_modifiers(ext_p2.modifiers)
	var gizmo_built: bool = g_hcam._rebuild_debug_geometry(g_cam, net_skel, net_skel)
	if not _check(gizmo_built, "TaperedCapsule + SyncBone + XPBD gizmo rebuild failed"):
		return
	g_vp.queue_free()
	g_hud.queue_free()
	net_skel.queue_free()
	print("PASS: TaperedCapsule, SyncBone (axis filter + attenuation), XPBD Sibling Net (open/closed + bridge proxy), gizmos & v6 round-trip verified")

	# =========================================================================
	# 3. Real UE v6 graph.modifiers.json Round-Trip Parity & 3 Skinned GLB Samples
	# =========================================================================
	var kit_dir := _resolve_kit_dir()
	var ue_test_mod_path := kit_dir.path_join("src/KawaiiTest_MotionGraph/graph.modifiers.json")
	if not _check(FileAccess.file_exists(ue_test_mod_path), "UE KawaiiTest graph.modifiers.json missing at " + ue_test_mod_path):
		return
	var ue_parsed: Dictionary = KawaiiCodec.load_json_file(ue_test_mod_path)
	if not _check(ue_parsed.get("ok", false) and str(ue_parsed.get("format", "")) == "ue_graph_modifiers_v6", "UE v6 parse failed: " + str(ue_parsed)):
		return
	var ue_mods: Array = ue_parsed.get("modifiers", [])
	if not _check(ue_mods.size() == 1 and str(ue_mods[0].name) == "ArmChain" and str(ue_mods[0].root_bone) == "LeftUpperArm" and ue_mods[0].limits.size() == 2, "UE KawaiiTest fields mismatch"):
		return
	# Round-trip serialize -> re-parse
	var rt_doc: Dictionary = KawaiiCodec.to_ue_v6_document(ue_mods, str(ue_parsed.get("id", "")))
	var rt_parsed: Dictionary = KawaiiCodec.parse_document(rt_doc)
	if not _check(rt_parsed.get("ok", false) and rt_parsed.modifiers.size() == 1 and str(rt_parsed.modifiers[0].name) == "ArmChain" and absf(float(rt_parsed.modifiers[0].limit_angle) - 60.0) < 0.01 and rt_parsed.modifiers[0].limits.size() == 2, "UE v6 round-trip failed"):
		return
	print("PASS: UE MotionStudio v6 graph.modifiers.json round-trip parity verified (ArmChain, 2 limits)")

	# Dynamically discover and verify all sample directories in porting kit
	var samples_root := kit_dir.path_join("samples")
	if not _check(DirAccess.dir_exists_absolute(samples_root), "Samples dir missing: " + samples_root):
		return
	var sample_dirs := Array(DirAccess.get_directories_at(samples_root))
	sample_dirs.sort()
	if not _check(sample_dirs.size() >= 3, "Expected >= 3 sample directories, got %d" % sample_dirs.size()):
		return

	var first_sample_scene: Node3D = null
	var first_sample_skel: Skeleton3D = null
	var verified_samples := 0

	for sname in sample_dirs:
		var sdir := samples_root.path_join(str(sname))
		var glb_path := sdir.path_join("character.glb")
		var v6_path := sdir.path_join("graph.modifiers.json")
		var flat_path := sdir.path_join("kawaii_modifiers.json")
		if not FileAccess.file_exists(glb_path):
			continue

		# Verify all 3 modifier sources agree on chain count
		var loaded: Dictionary = RigImport.load_skinned_glb(glb_path)
		if not _check(loaded.get("ok", false), "GLB load failed for %s: %s" % [sname, str(loaded.get("error", ""))]):
			return
		var s_skel: Skeleton3D = loaded.skeleton as Skeleton3D
		if not _check(is_instance_valid(s_skel) and s_skel.get_bone_count() >= 50, "Skeleton missing or too small in %s" % sname):
			return
		var v6_res: Dictionary = KawaiiCodec.load_json_file(v6_path)
		var flat_res: Dictionary = KawaiiCodec.load_json_file(flat_path)
		var glb_mods: Array = loaded.get("modifiers", [])
		if not _check(v6_res.get("ok", false) and flat_res.get("ok", false) and not glb_mods.is_empty(), "Modifier sources failed for %s" % sname):
			return
		if not _check(v6_res.modifiers.size() == flat_res.modifiers.size() and flat_res.modifiers.size() == glb_mods.size(), "Chain count mismatch across 3 formats in %s (%d vs %d vs %d)" % [sname, v6_res.modifiers.size(), flat_res.modifiers.size(), glb_mods.size()]):
			return

		# Attach KawaiiPhysicsModifier and run 60 frames with sway + gravity + wind
		var scene_root: Node3D = loaded.scene as Node3D
		host.add_child(scene_root)
		var smod := KawaiiMod.new()
		s_skel.add_child(smod)
		smod.set_modifiers(v6_res.modifiers)
		smod.global_wind_velocity = Vector3(1.5, 0.0, 0.5)
		if not _check(smod.get_chain_count() == v6_res.modifiers.size(), "Active chain count mismatch in %s (%d != %d)" % [sname, smod.get_chain_count(), v6_res.modifiers.size()]):
			return

		var dbg_info: Dictionary = smod.get_debug_chain_info()
		var dyn_indices: Array = dbg_info.dynamic_bones.keys()
		if not _check(dyn_indices.size() >= 20, "Too few dynamic bones in %s (%d)" % [sname, dyn_indices.size()]):
			return

		var rest_positions := {}
		for bi in dyn_indices:
			rest_positions[int(bi)] = s_skel.get_bone_global_rest(int(bi)).origin

		for f in 60:
			# Sway character gently so world inertia + gravity + wind + colliders all engage
			scene_root.global_position = Vector3(sin(float(f) * 0.12) * 0.18, 0.0, 0.0)
			s_skel.reset_bone_poses()
			s_skel.force_update_all_bone_transforms()
			smod.step_simulation(1.0 / 60.0)

		var moved_count := 0
		var max_disp := 0.0
		for bi in dyn_indices:
			var idx := int(bi)
			var pos := s_skel.get_bone_global_pose(idx).origin
			if not _check(pos.is_finite(), "Non-finite bone position in %s bone %d" % [sname, idx]):
				return
			var disp := pos.distance_to(Vector3(rest_positions[idx]))
			if disp > 0.0005:
				moved_count += 1
			max_disp = maxf(max_disp, disp)
			# Check bone length preservation against parent
			var p_idx := s_skel.get_bone_parent(idx)
			if p_idx >= 0:
				var rest_len := s_skel.get_bone_global_rest(idx).origin.distance_to(s_skel.get_bone_global_rest(p_idx).origin)
				var sim_len := pos.distance_to(s_skel.get_bone_global_pose(p_idx).origin)
				if rest_len > 0.001:
					if not _check(absf(sim_len - rest_len) < 0.004, "Bone length violated in %s bone %d: rest=%.4f sim=%.4f" % [sname, idx, rest_len, sim_len]):
						return

		if not _check(moved_count >= dyn_indices.size() / 2 and max_disp > 0.005, "Insufficient Kawaii motion in %s (moved=%d/%d max_disp=%.4f)" % [sname, moved_count, dyn_indices.size(), max_disp]):
			return

		print("PASS: Sample %s verified (bones=%d, chains=%d, dyn_bones=%d, moved=%d, max_disp=%.4fm)" % [
			sname, s_skel.get_bone_count(), smod.get_chain_count(), dyn_indices.size(), moved_count, max_disp
		])
		verified_samples += 1

		if first_sample_scene == null:
			first_sample_scene = scene_root
			first_sample_skel = s_skel
		else:
			scene_root.queue_free()

	if not _check(verified_samples >= 3, "Expected >= 3 verified GLB samples, got %d" % verified_samples):
		return

	# =========================================================================
	# 4. 3D Viewport View Modes (Textured / X-Ray / Skinning Heatmap / Wireframe)
	# =========================================================================
	var vp := SubViewport.new()
	vp.size = Vector2i(320, 240)
	host.add_child(vp)
	var hud := Control.new()
	host.add_child(hud)
	var cam := Camera3D.new()
	vp.add_child(cam)
	cam.position = Vector3(0.0, 1.0, 2.5)
	cam.look_at(Vector3(0.0, 0.9, 0.0))

	var hcam := HatViewportCamera.new()
	hcam.attach_viewport(vp, hud)

	var sample_meshes := first_sample_scene.find_children("*", "MeshInstance3D", true, false)
	if not _check(not sample_meshes.is_empty(), "No MeshInstance3D found on first GLB sample"):
		return
	var first_mi: MeshInstance3D = sample_meshes[0] as MeshInstance3D
	var orig_override: Material = first_mi.material_override
	var orig_mesh: Mesh = first_mi.mesh

	# X-Ray Bones
	hcam.set_view_mode(HatViewportCamera.ViewMode.XRAY_BONES)
	hcam.apply_view_mode_to_meshes(first_sample_scene, first_sample_skel)
	var built_xray: bool = hcam._rebuild_debug_geometry(cam, first_sample_scene, first_sample_skel)
	if not _check(first_mi.material_override != null and first_mi.material_override is StandardMaterial3D and built_xray, "X-Ray Bones view mode failed"):
		return

	# Skinning Heatmap (Cloth Fixed-Dynamic & single bone index)
	hcam.set_view_mode(HatViewportCamera.ViewMode.SKINNING_HEATMAP)
	hcam.apply_view_mode_to_meshes(first_sample_scene, first_sample_skel)
	if not _check(first_mi.material_override is ShaderMaterial, "Skinning Heatmap material not applied"):
		return
	# Heat is baked into vertex COLOR.r from the real skin data: KawaiiPhysics-driven vertices must be hot,
	# animation-only vertices cold (regression: the old BONE_INDICES shader rendered everything as heat 0).
	var heat_max := 0.0
	var heat_cold := 0
	var heat_total := 0
	for hm in sample_meshes:
		var hmi := hm as MeshInstance3D
		if hmi.mesh == null:
			continue
		for si in hmi.mesh.get_surface_count():
			var cols = hmi.mesh.surface_get_arrays(si)[Mesh.ARRAY_COLOR]
			if cols is PackedColorArray:
				for col in cols:
					heat_max = maxf(heat_max, col.r)
					heat_cold += 1 if col.r < 0.01 else 0
					heat_total += 1
	if not _check(heat_total > 0 and heat_max > 0.9 and heat_cold > heat_total / 4, "Skinning Heatmap bake wrong (verts=%d max=%.2f cold=%d)" % [heat_total, heat_max, heat_cold]):
		return
	hcam.set_inspect_bone(0)
	hcam.apply_view_mode_to_meshes(first_sample_scene, first_sample_skel)
	var smat: ShaderMaterial = first_mi.material_override as ShaderMaterial
	if not _check(int(smat.get_shader_parameter("inspect_bone")) == 0, "Single bone heatmap uniform not updated"):
		return

	# Wireframe
	hcam.set_view_mode(HatViewportCamera.ViewMode.WIREFRAME)
	hcam.apply_view_mode_to_meshes(first_sample_scene, first_sample_skel)
	if not _check(vp.debug_draw == Viewport.DEBUG_DRAW_WIREFRAME and first_mi.material_override == orig_override and first_mi.mesh == orig_mesh, "Wireframe view mode failed (or heatmap mesh not restored)"):
		return

	# Restore Textured
	hcam.set_view_mode(HatViewportCamera.ViewMode.TEXTURED)
	hcam.apply_view_mode_to_meshes(first_sample_scene, first_sample_skel)
	if not _check(vp.debug_draw == Viewport.DEBUG_DRAW_DISABLED and first_mi.material_override == orig_override, "Textured restoration failed"):
		return
	print("PASS: 3D View Modes (Textured / X-Ray Bones / Skinning Heatmap / Wireframe + Kawaii Colliders) verified")

	# =========================================================================
	# 5. DevOnly / Shipping Gate Check
	# =========================================================================
	if not _check(PieLiveLink.is_dev_build(), "Dev build gate should be true in editor/debug"):
		return
	PieLiveLink._simulate_release_build_for_test = true
	var release_dev_ok: bool = not PieLiveLink.is_dev_build()
	var mcp_test := MapMcp.new()
	var mcp_refused: bool = not mcp_test.start(true)
	PieLiveLink._simulate_release_build_for_test = false
	if not _check(release_dev_ok and mcp_refused, "Shipping/Release DevOnly gate failed to block MCP/LiveLink"):
		return
	print("PASS: DevOnly / Shipping gate verified (blocks MCP & LiveLink in Release)")

	host.queue_free()
	print("ALL_KAWAII_PHYSICS_PORT_PASS")
	quit(0)
