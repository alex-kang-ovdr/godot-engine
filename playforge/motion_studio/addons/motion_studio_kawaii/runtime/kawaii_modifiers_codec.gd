@tool
class_name KawaiiModifiersCodec
extends RefCounted

# Cross-engine KawaiiPhysics v6 modifier codec & Skinned glTF 2.0 (.glb) loader.
# Supports all 3 OVERDARE / UE MotionStudio contracts:
# 1) UE MotionStudio v6 `graph.modifiers.json` (`version: 6`, `kind: "Modifiers"`, `order[]`, `modifiers{guid: ...}`)
# 2) Flat `kawaii_modifiers.json` (`schemaVersion: 6`, `modifiers[]`)
# 3) Skinned `.glb` root/scene/node `extras.kawaiiPhysicsChains`

const CoreCodec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")
const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")

const V6_VERSION := 6
const UE_CM_TO_M := 0.01
const M_TO_UE_CM := 100.0
const GLB_MAGIC := 0x46546C67 # "glTF"
const GLB_CHUNK_JSON := 0x4E4F534A # "JSON"

const LIMIT_TYPES := ["Sphere", "Capsule", "TaperedCapsule", "Box", "Planar"]
const SYNC_DIRECTIONS := ["Both", "Positive", "Negative", "None"]
const COMPLIANCE_TYPES := ["Concrete", "Wood", "Leather", "Tendon", "Rubber", "Muscle", "Fat"]
const COMPLIANCE_VALUES := {
	"Concrete": 4.0e-11,
	"Wood": 1.6e-10,
	"Leather": 1.0e-9,
	"Tendon": 2.0e-9,
	"Rubber": 1.0e-7,
	"Muscle": 2.0e-5,
	"Fat": 1.0e-4,
}

# --- Typed modifier records (OVDR-18047 NM port spec 2026-12-17) ---------------------------
# A record without `type` (or `type: "KawaiiPhysics"`) is a legacy flat Kawaii chain. Any other
# type (NM.Posture, NM.Balance, NM.PhysicalBalance, NM.CoordinatedBalance, NM.Protect, future
# types) is kept verbatim in `passthrough` so a load/save round trip never loses or reshapes it.
const KAWAII_TYPE := "KawaiiPhysics"
const MAX_STATES := 64

static func is_kawaii_type(t: Variant) -> bool:
	return CoreCodec.is_kawaii_type(t)

static func parse_states(raw: Variant, known_states: Dictionary = {}) -> Dictionary:
	return CoreCodec.parse_states(raw, known_states)

static func known_states_from_st(st_doc: Dictionary) -> Dictionary:
	return CoreCodec.known_states_from_st(st_doc)

static func runs_in(states: Array, state: String) -> bool:
	return CoreCodec.runs_in(states, state)

static func modifier_weight(entry: Dictionary, state: String) -> float:
	return CoreCodec.modifier_weight(entry, state)

static func validate_typed_record(guid: String, raw: Dictionary) -> Array[String]:
	return CoreCodec.validate_typed_record(guid, raw)

static func typed_parameters(raw: Dictionary) -> Dictionary:
	return CoreCodec.typed_parameters(raw)

static func rename_state_in_document(doc: Dictionary, old_name: String, new_name: String) -> int:
	return CoreCodec.rename_state_in_document(doc, old_name, new_name)

static func modifiers_using_state(doc: Dictionary, state_name: String) -> Array[String]:
	return CoreCodec.modifiers_using_state(doc, state_name)

static func register_with_core() -> void:
	ExtRegistry.register_codec_handler(KAWAII_TYPE, {
		"normalize": Callable(KawaiiModifiersCodec, "_normalize_modifier_entry"),
		"validate": Callable(KawaiiModifiersCodec, "_validate_chain"),
		"serialize": Callable(KawaiiModifiersCodec, "serialize_modifier_entry"),
		"extract_glb": Callable(KawaiiModifiersCodec, "extract_glb_kawaii_chains"),
	})

static func unregister_from_core() -> void:
	ExtRegistry.unregister_codec_handler(KAWAII_TYPE)

# UE Z-up (X_fwd, Y_right, Z_up) <-> Godot Y-up (X, Z, -Y) orthonormal conjugation basis M (det = +1)
static func ue_to_godot_basis_matrix() -> Basis:
	return Basis(
		Vector3(1.0, 0.0, 0.0),
		Vector3(0.0, 0.0, -1.0),
		Vector3(0.0, 1.0, 0.0)
	)

static func ue_vec_cm_to_godot_m(v: Variant) -> Vector3:
	var x := 0.0
	var y := 0.0
	var z := 0.0
	if v is Dictionary:
		x = float(v.get("x", v.get("X", 0.0)))
		y = float(v.get("y", v.get("Y", 0.0)))
		z = float(v.get("z", v.get("Z", 0.0)))
	elif v is Array and v.size() >= 3:
		x = float(v[0])
		y = float(v[1])
		z = float(v[2])
	elif v is Vector3:
		x = v.x
		y = v.y
		z = v.z
	return Vector3(x * UE_CM_TO_M, z * UE_CM_TO_M, -y * UE_CM_TO_M)

static func godot_m_to_ue_vec_cm(v: Vector3) -> Dictionary:
	return {
		"x": v.x * M_TO_UE_CM,
		"y": -v.z * M_TO_UE_CM,
		"z": v.y * M_TO_UE_CM,
	}

static func ue_extent_cm_to_godot_m(v: Variant) -> Vector3:
	var x := 5.0
	var y := 5.0
	var z := 5.0
	if v is Dictionary:
		x = absf(float(v.get("x", v.get("X", 5.0))))
		y = absf(float(v.get("y", v.get("Y", 5.0))))
		z = absf(float(v.get("z", v.get("Z", 5.0))))
	elif v is Array and v.size() >= 3:
		x = absf(float(v[0]))
		y = absf(float(v[1]))
		z = absf(float(v[2]))
	elif v is Vector3:
		x = absf(v.x)
		y = absf(v.y)
		z = absf(v.z)
	return Vector3(x * UE_CM_TO_M, z * UE_CM_TO_M, y * UE_CM_TO_M)

static func godot_extent_m_to_ue_cm(v: Vector3) -> Dictionary:
	return {
		"x": absf(v.x) * M_TO_UE_CM,
		"y": absf(v.z) * M_TO_UE_CM,
		"z": absf(v.y) * M_TO_UE_CM,
	}

static func ue_vec_cm_to_ue_m(v: Variant) -> Vector3:
	var x := 0.0
	var y := 0.0
	var z := 0.0
	if v is Dictionary:
		x = float(v.get("x", v.get("X", 0.0)))
		y = float(v.get("y", v.get("Y", 0.0)))
		z = float(v.get("z", v.get("Z", 0.0)))
	elif v is Array and v.size() >= 3:
		x = float(v[0])
		y = float(v[1])
		z = float(v[2])
	elif v is Vector3:
		x = v.x
		y = v.y
		z = v.z
	return Vector3(x, y, z) * UE_CM_TO_M

static func ue_extent_cm_to_ue_m(v: Variant) -> Vector3:
	var x := 5.0
	var y := 5.0
	var z := 5.0
	if v is Dictionary:
		x = absf(float(v.get("x", v.get("X", 5.0))))
		y = absf(float(v.get("y", v.get("Y", 5.0))))
		z = absf(float(v.get("z", v.get("Z", 5.0))))
	elif v is Array and v.size() >= 3:
		x = absf(float(v[0]))
		y = absf(float(v[1]))
		z = absf(float(v[2]))
	elif v is Vector3:
		x = absf(v.x)
		y = absf(v.y)
		z = absf(v.z)
	return Vector3(x, y, z) * UE_CM_TO_M

static func ue_fbx_vec_cm_to_godot_m(v: Variant) -> Vector3:
	var ue_m := ue_vec_cm_to_ue_m(v)
	return Vector3(ue_m.x, ue_m.z, ue_m.y)

static func ue_rotator_deg_to_ue_quat(rot: Variant) -> Quaternion:
	var pitch_deg := 0.0
	var yaw_deg := 0.0
	var roll_deg := 0.0
	if rot is Dictionary:
		pitch_deg = float(rot.get("pitch", rot.get("Pitch", 0.0)))
		yaw_deg = float(rot.get("yaw", rot.get("Yaw", 0.0)))
		roll_deg = float(rot.get("roll", rot.get("Roll", 0.0)))
	elif rot is Vector3:
		pitch_deg = rot.x
		yaw_deg = rot.y
		roll_deg = rot.z
	if is_zero_approx(pitch_deg) and is_zero_approx(yaw_deg) and is_zero_approx(roll_deg):
		return Quaternion.IDENTITY
	# Exact UE FRotator::Quaternion() formula
	var half_p := deg_to_rad(pitch_deg) * 0.5
	var half_y := deg_to_rad(yaw_deg) * 0.5
	var half_r := deg_to_rad(roll_deg) * 0.5
	var sp := sin(half_p)
	var cp := cos(half_p)
	var sy := sin(half_y)
	var cy := cos(half_y)
	var sr := sin(half_r)
	var cr := cos(half_r)
	return Quaternion(
		cr * sp * sy - sr * cp * cy,
		-cr * sp * cy - sr * cp * sy,
		cr * cp * sy - sr * sp * cy,
		cr * cp * cy + sr * sp * sy
	).normalized()

static func ue_rotator_deg_to_godot_quat(rot: Variant) -> Quaternion:
	var pitch_deg := 0.0
	var yaw_deg := 0.0
	var roll_deg := 0.0
	if rot is Dictionary:
		pitch_deg = float(rot.get("pitch", rot.get("Pitch", 0.0)))
		yaw_deg = float(rot.get("yaw", rot.get("Yaw", 0.0)))
		roll_deg = float(rot.get("roll", rot.get("Roll", 0.0)))
	elif rot is Vector3:
		pitch_deg = rot.x
		yaw_deg = rot.y
		roll_deg = rot.z
	if is_zero_approx(pitch_deg) and is_zero_approx(yaw_deg) and is_zero_approx(roll_deg):
		return Quaternion.IDENTITY
	# UE FRotator intrinsic order: Yaw(Z) -> Pitch(Y) -> Roll(X)
	var r_yaw := Basis(Vector3(0.0, 0.0, 1.0), deg_to_rad(yaw_deg))
	var r_pitch := Basis(Vector3(0.0, 1.0, 0.0), deg_to_rad(-pitch_deg))
	var r_roll := Basis(Vector3(1.0, 0.0, 0.0), deg_to_rad(roll_deg))
	var r_ue: Basis = r_yaw * r_pitch * r_roll
	var m: Basis = ue_to_godot_basis_matrix()
	var b_gd: Basis = m * r_ue * m.transposed()
	return b_gd.orthonormalized().get_rotation_quaternion()

static func normalize_limit_dict(raw: Dictionary, ue_units: bool = true) -> Dictionary:
	var ltype := str(raw.get("type", raw.get("Type", "Sphere")))
	if not (ltype in LIMIT_TYPES):
		ltype = "Sphere"
	var driving_bone := str(raw.get("drivingBone", raw.get("driving_bone", raw.get("DrivingBone", ""))))
	var unit_scale := UE_CM_TO_M if ue_units else 1.0
	var radius_raw := float(raw.get("radius", raw.get("Radius", 5.0 if ue_units else 0.05)))
	var radius0_raw := float(raw.get("radius0", raw.get("Radius0", 5.0 if ue_units else 0.05)))
	var radius1_raw := float(raw.get("radius1", raw.get("Radius1", 5.0 if ue_units else 0.05)))
	var length_raw := float(raw.get("length", raw.get("Length", 10.0 if ue_units else 0.10)))
	var offset_loc_raw = raw.get("offsetLocation", raw.get("offset_location", {}))
	var rot_raw = raw.get("offsetRotation", raw.get("offset_rotation", {"pitch": 0.0, "yaw": 0.0, "roll": 0.0}))
	var extent_raw = raw.get("extent", raw.get("Extent", {}))
	var offset_loc: Vector3 = ue_vec_cm_to_godot_m(offset_loc_raw) if ue_units else _parse_vec3_direct(raw.get("offset_location", Vector3.ZERO))
	var offset_rot: Quaternion = ue_rotator_deg_to_godot_quat(rot_raw) if ue_units else _parse_quat_direct(raw.get("offset_rotation", Quaternion.IDENTITY))
	var extent: Vector3 = ue_extent_cm_to_godot_m(extent_raw) if ue_units else _parse_vec3_direct(raw.get("extent", Vector3(0.05, 0.05, 0.05)))
	var limit_mode := str(raw.get("limitType", raw.get("limit_type", "Outer")))
	var rot_deg := {
		"pitch": float(rot_raw.get("pitch", rot_raw.get("Pitch", 0.0))) if rot_raw is Dictionary else 0.0,
		"yaw": float(rot_raw.get("yaw", rot_raw.get("Yaw", 0.0))) if rot_raw is Dictionary else 0.0,
		"roll": float(rot_raw.get("roll", rot_raw.get("Roll", 0.0))) if rot_raw is Dictionary else 0.0,
	}
	var out := {
		"type": ltype,
		"driving_bone": driving_bone,
		"radius": maxf(0.0, radius_raw * unit_scale),
		"radius0": maxf(0.0, radius0_raw * unit_scale),
		"radius1": maxf(0.0, radius1_raw * unit_scale),
		"length": maxf(0.0, length_raw * unit_scale),
		"extent": extent,
		"offset_location": offset_loc,
		"offset_rotation": offset_rot,
		"offset_rotation_deg": rot_deg,
		"limit_type": limit_mode,
		"enabled": bool(raw.get("enabled", true)),
		"ue_space": ue_units,
	}
	if ue_units:
		out["offset_location_ue"] = ue_vec_cm_to_ue_m(offset_loc_raw)
		out["offset_rotation_ue"] = ue_rotator_deg_to_ue_quat(rot_raw)
		out["extent_ue"] = ue_extent_cm_to_ue_m(extent_raw)
	return out

static func _sanitize_sync_dir(v: Variant) -> String:
	var s := str(v)
	return s if s in SYNC_DIRECTIONS else "Both"

static func _sanitize_compliance(v: Variant) -> String:
	var s := str(v)
	return s if s in COMPLIANCE_TYPES else "Leather"

static func normalize_sync_bone_dict(raw: Dictionary, ue_units: bool = true) -> Dictionary:
	var unit_scale := UE_CM_TO_M if ue_units else 1.0
	var bone_name := str(raw.get("bone", raw.get("Bone", "")))
	var targets_out: Array[Dictionary] = []
	var raw_targets = raw.get("targetRoots", raw.get("target_roots", []))
	if raw_targets is Array:
		for tr in raw_targets:
			if tr is Dictionary:
				var tb := str(tr.get("bone", tr.get("Bone", "")))
				if tb != "":
					targets_out.append({
						"bone": tb,
						"include_child_bones": bool(tr.get("includeChildBones", tr.get("include_child_bones", true))),
					})
			elif tr is String and str(tr) != "":
				targets_out.append({"bone": str(tr), "include_child_bones": true})
	var gs_raw = raw.get("globalScale", raw.get("global_scale", {"x": 1.0, "y": 1.0, "z": 1.0}))
	var gs := Vector3.ONE
	if gs_raw is Dictionary:
		gs = Vector3(
			clampf(float(gs_raw.get("x", gs_raw.get("X", 1.0))), 0.0, 1.0),
			clampf(float(gs_raw.get("y", gs_raw.get("Y", 1.0))), 0.0, 1.0),
			clampf(float(gs_raw.get("z", gs_raw.get("Z", 1.0))), 0.0, 1.0)
		)
	elif gs_raw is Vector3:
		gs = Vector3(clampf(gs_raw.x, 0.0, 1.0), clampf(gs_raw.y, 0.0, 1.0), clampf(gs_raw.z, 0.0, 1.0))
	elif gs_raw is Array and gs_raw.size() >= 3:
		gs = Vector3(clampf(float(gs_raw[0]), 0.0, 1.0), clampf(float(gs_raw[1]), 0.0, 1.0), clampf(float(gs_raw[2]), 0.0, 1.0))
	return {
		"bone": bone_name,
		"target_roots": targets_out,
		"global_scale": gs, # stored in UE (X, Y, Z) axis convention matching apply_direction_x/y/z
		"apply_direction_x": _sanitize_sync_dir(raw.get("applyDirectionX", raw.get("apply_direction_x", "Both"))),
		"apply_direction_y": _sanitize_sync_dir(raw.get("applyDirectionY", raw.get("apply_direction_y", "Both"))),
		"apply_direction_z": _sanitize_sync_dir(raw.get("applyDirectionZ", raw.get("apply_direction_z", "Both"))),
		"enable_distance_attenuation": bool(raw.get("enableDistanceAttenuation", raw.get("enable_distance_attenuation", false))),
		"attenuation_inner_radius": maxf(0.0, float(raw.get("attenuationInnerRadius", raw.get("attenuation_inner_radius", 0.0))) * unit_scale),
		"attenuation_outer_radius": maxf(0.0, float(raw.get("attenuationOuterRadius", raw.get("attenuation_outer_radius", 0.0))) * unit_scale),
		"max_attenuation_rate": clampf(float(raw.get("maxAttenuationRate", raw.get("max_attenuation_rate", 1.0))), 0.0, 1.0),
	}

static func normalize_bone_constraint_dict(raw: Dictionary) -> Dictionary:
	return {
		"bone1": str(raw.get("bone1", raw.get("Bone1", ""))),
		"bone2": str(raw.get("bone2", raw.get("Bone2", ""))),
		"override_compliance": bool(raw.get("overrideCompliance", raw.get("override_compliance", false))),
		"compliance_type": _sanitize_compliance(raw.get("complianceType", raw.get("compliance_type", "Leather"))),
		"exclude_from_subdivision": bool(raw.get("excludeFromSubdivision", raw.get("exclude_from_subdivision", false))),
	}

static func _parse_vec3_direct(v: Variant) -> Vector3:
	if v is Vector3:
		return v
	if v is Array and v.size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	if v is Dictionary:
		return Vector3(float(v.get("x", 0.0)), float(v.get("y", 0.0)), float(v.get("z", 0.0)))
	return Vector3.ZERO

static func _parse_quat_direct(v: Variant) -> Quaternion:
	if v is Quaternion:
		return v
	return Quaternion.IDENTITY

static func _default_collider_radius_cm(bone_name: String) -> float:
	var low := bone_name.to_lower()
	if low.find("head") >= 0:
		return 8.5
	if low.find("neck") >= 0:
		return 5.5
	if low.find("spine2") >= 0 or low.find("chest") >= 0 or low.find("upper") >= 0:
		return 10.5
	if low.find("pelvis") >= 0 or low.find("hips") >= 0:
		return 10.0
	if low.find("thigh") >= 0:
		return 7.5
	if low.find("calf") >= 0 or low.find("shin") >= 0:
		return 5.5
	return 7.0

static func _normalize_modifier_entry(guid: String, raw: Dictionary, states: Array[String] = []) -> Dictionary:
	var phys: Dictionary = {}
	if raw.get("physicsSettings") is Dictionary:
		phys = raw.get("physicsSettings")
	elif raw.get("physics") is Dictionary:
		phys = raw.get("physics")

	var name_str := str(raw.get("name", raw.get("chainId", raw.get("rootBone", guid))))
	var root_bone := str(raw.get("rootBone", raw.get("root_bone", "")))
	var add_roots: Array[String] = []
	for item in raw.get("additionalRootBones", raw.get("additional_root_bones", [])):
		var s := str(item)
		if s != "":
			add_roots.append(s)
	var exclude_bones: Array[String] = []
	for item in raw.get("excludeBones", raw.get("exclude_bones", [])):
		var s := str(item)
		if s != "":
			exclude_bones.append(s)

	var chain_bones: Array[String] = []
	for item in raw.get("chainBones", raw.get("boneNames", [])):
		var s := str(item)
		if s != "":
			chain_bones.append(s)

	var damping := float(raw.get("damping", phys.get("damping", 0.1)))
	var damping_by_length: Array[float] = []
	var damping_curve_raw = raw.get("dampingByLength", raw.get("damping_by_length", phys.get("dampingByLength", phys.get("damping_by_length", []))))
	if damping_curve_raw is Array:
		for point in damping_curve_raw:
			if point is float or point is int:
				damping_by_length.append(clampf(float(point), 0.0, 1.0))
	var radius_by_length := _normalize_length_curve(raw.get("radiusByLength", raw.get("radius_by_length", phys.get("radiusByLength", phys.get("radius_by_length", [])))))
	var sync_scale_by_length := _normalize_length_curve(raw.get("syncScaleByLength", raw.get("sync_scale_by_length", phys.get("syncScaleByLength", phys.get("sync_scale_by_length", [])))))
	var teleport_distance_cm := float(raw.get("teleportDistanceThreshold", phys.get("teleportDistanceThreshold", 300.0)))
	var teleport_rotation_deg := float(raw.get("teleportRotationThreshold", phys.get("teleportRotationThreshold", 10.0)))
	var skel_comp_move_scale := float(raw.get("skelCompMoveScale", phys.get("skelCompMoveScale", 1.0)))
	var stiffness := float(raw.get("stiffness", phys.get("stiffness", 0.05)))
	var world_damp_loc := float(raw.get("worldDampingLocation", phys.get("worldDampingLocation", 0.8)))
	var world_damp_rot := float(raw.get("worldDampingRotation", phys.get("worldDampingRotation", 0.8)))
	var radius_cm := float(raw.get("radius", raw.get("radiusCm", phys.get("radius", phys.get("radiusCm", 3.0)))))
	var limit_angle := float(raw.get("limitAngle", phys.get("limitAngle", 0.0)))
	var dummy_len_cm := float(raw.get("dummyBoneLength", raw.get("dummy_bone_length", 5.0)))
	var subdiv := int(raw.get("boneSubdivisionCount", raw.get("bone_subdivision_count", 0)))

	var gravity_raw = raw.get("gravity", {"x": 0.0, "y": 0.0, "z": -980.0})
	var ext_force_raw = raw.get("simpleExternalForce", raw.get("simple_external_force", {"x": 0.0, "y": 0.0, "z": 0.0}))

	var limits: Array[Dictionary] = []
	if raw.get("limits") is Array:
		for lim in raw.get("limits"):
			if lim is Dictionary:
				limits.append(normalize_limit_dict(lim, true))
	elif raw.get("collidableBones") is Array:
		for cb in raw.get("collidableBones"):
			var bname := str(cb)
			if bname != "":
				limits.append(normalize_limit_dict({
					"type": "Sphere",
					"drivingBone": bname,
					"radius": _default_collider_radius_cm(bname),
					"length": 0.0,
					"extent": {"x": 5.0, "y": 5.0, "z": 5.0},
					"offsetLocation": {"x": 0.0, "y": 0.0, "z": 0.0},
					"offsetRotation": {"pitch": 0.0, "yaw": 0.0, "roll": 0.0},
				}, true))

	var sync_bones: Array[Dictionary] = []
	if raw.get("syncBones") is Array:
		for sb in raw.get("syncBones"):
			if sb is Dictionary:
				sync_bones.append(normalize_sync_bone_dict(sb, true))
	elif raw.get("sync_bones") is Array:
		for sb in raw.get("sync_bones"):
			if sb is Dictionary:
				sync_bones.append(normalize_sync_bone_dict(sb, false))

	var bone_constraints: Array[Dictionary] = []
	if raw.get("boneConstraints") is Array:
		for bc in raw.get("boneConstraints"):
			if bc is Dictionary:
				bone_constraints.append(normalize_bone_constraint_dict(bc))
	elif raw.get("bone_constraints") is Array:
		for bc in raw.get("bone_constraints"):
			if bc is Dictionary:
				bone_constraints.append(normalize_bone_constraint_dict(bc))

	return {
		"id": guid,
		"type": KAWAII_TYPE,
		"states": states,
		"name": name_str,
		"enabled": bool(raw.get("enabled", true)),
		"alpha": clampf(float(raw.get("alpha", 1.0)), 0.0, 1.0),
		"root_bone": root_bone,
		"parent_bone": str(raw.get("parentBone", "")),
		"kind": str(raw.get("kind", "")),
		"source_part": str(raw.get("sourcePart", raw.get("partStem", ""))),
		"additional_root_bones": add_roots,
		"exclude_bones": exclude_bones,
		"chain_bones": chain_bones,
		"dummy_bone_length": maxf(0.0, dummy_len_cm * UE_CM_TO_M),
		"bone_subdivision_count": clampi(subdiv, 0, 16),
		"damping": clampf(damping, 0.0, 1.0),
		"damping_by_length": damping_by_length,
		"teleport_distance_threshold": maxf(0.0, teleport_distance_cm) * UE_CM_TO_M,
		"teleport_rotation_threshold": maxf(0.0, teleport_rotation_deg),
		"skel_comp_move_scale": skel_comp_move_scale,
		"stiffness": clampf(stiffness, 0.0, 1.0),
		"stiffness_period": maxf(0.0, float(raw.get("stiffnessPeriod", raw.get("stiffness_period", phys.get("stiffnessPeriod", 0.0))))),
		"stiffness_peak": clampf(float(raw.get("stiffnessPeak", raw.get("stiffness_peak", phys.get("stiffnessPeak", 0.5)))), 0.0, 1.0),
		"world_damping_location": clampf(world_damp_loc, 0.0, 1.0),
		"world_damping_rotation": clampf(world_damp_rot, 0.0, 1.0),
		"radius": maxf(0.0, radius_cm * UE_CM_TO_M),
		"radius_by_length": radius_by_length,
		"sync_scale_by_length": sync_scale_by_length,
		"limit_angle": clampf(limit_angle, 0.0, 180.0),
		"gravity": ue_vec_cm_to_godot_m(gravity_raw),
		"simple_external_force": ue_vec_cm_to_godot_m(ext_force_raw),
		"wind_scale": float(raw.get("windScale", 1.0)),
		"target_framerate": maxi(1, int(raw.get("targetFramerate", 60))),
		"time_scale": maxf(0.0, float(raw.get("timeScale", 1.0))),
		"warm_up_frames": clampi(int(raw.get("warmUpFrames", 0)), 0, 600),
		"initial_extra_steps": clampi(int(raw.get("initialExtraSteps", 0)), 0, 600),
		"reset_after_teleport": bool(raw.get("resetAfterTeleport", true)),
		"bone_subdivision_collision_only": bool(raw.get("boneSubdivisionCollisionOnly", raw.get("bone_subdivision_collision_only", true))),
		"use_fixed_substepping": bool(raw.get("useFixedSubstepping", raw.get("use_fixed_substepping", true))),
		"max_substeps": clampi(int(raw.get("maxSubsteps", raw.get("max_substeps", 4))), 1, 16),
		"limits": limits,
		"sync_bones": sync_bones,
		"bone_constraint_compliance": _sanitize_compliance(raw.get("boneConstraintCompliance", raw.get("bone_constraint_compliance", "Leather"))),
		"bone_constraint_iterations_before_collision": clampi(int(raw.get("boneConstraintIterationsBeforeCollision", raw.get("bone_constraint_iterations_before_collision", 1))), 0, 16),
		"bone_constraint_iterations_after_collision": clampi(int(raw.get("boneConstraintIterationsAfterCollision", raw.get("bone_constraint_iterations_after_collision", 1))), 0, 16),
		"auto_add_child_dummy_bone_constraint": bool(raw.get("autoAddChildDummyBoneConstraint", raw.get("auto_add_child_dummy_bone_constraint", true))),
		"bone_constraint_subdivision_count": clampi(int(raw.get("boneConstraintSubdivisionCount", raw.get("bone_constraint_subdivision_count", 0))), 0, 10),
		"bone_constraint_subdivision_feedback_scale": clampf(float(raw.get("boneConstraintSubdivisionFeedbackScale", raw.get("bone_constraint_subdivision_feedback_scale", 1.0))), 0.0, 2.0),
		"auto_sibling_net": bool(raw.get("autoSiblingNet", raw.get("auto_sibling_net", false))),
		"auto_sibling_net_closed_loop": bool(raw.get("autoSiblingNetClosedLoop", raw.get("auto_sibling_net_closed_loop", false))),
		"bone_constraints": bone_constraints,
	}

static func _normalize_length_curve(raw_curve: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not raw_curve is Array:
		return out
	for raw_point in raw_curve:
		if not raw_point is Dictionary:
			continue
		var x_val = raw_point.get("x")
		var y_val = raw_point.get("y")
		if not (x_val is int or x_val is float) or not (y_val is int or y_val is float):
			continue
		if not is_finite(float(x_val)) or not is_finite(float(y_val)):
			continue
		out.append({"x": float(x_val), "y": float(y_val)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.x) < float(b.x))
	return out

## Parses any of the 3 modifier contracts. Pass state names as keys to validate scopes.
## Result: modifiers (normalized Kawaii chains, evaluation order), passthrough (non-Kawaii typed
## records kept verbatim in `raw`), order (every record id in file order), errors (all problems).
static func parse_document(doc: Dictionary, known_states: Dictionary = {}) -> Dictionary:
	var result := {
		"ok": false,
		"format": "",
		"id": str(doc.get("id", "")),
		"version": 0,
		"modifiers": [] as Array[Dictionary],
		"passthrough": [] as Array[Dictionary],
		"order": [] as Array[String],
		"errors": [] as Array[String],
		"error": "",
	}
	var entries: Array = [] # [guid, raw]
	if doc.has("order") and not doc.order is Array:
		result.error = "Expected an array of modifier IDs"
		return result
	for key in ["version", "schemaVersion"]:
		if doc.has(key) and not (doc[key] is int or doc[key] is float):
			result.error = "Invalid " + key
			return result
	# Format 1: UE MotionStudio v6 graph.modifiers.json
	if str(doc.get("kind", "")) == "Modifiers" and doc.get("modifiers") is Dictionary:
		var ver := int(doc.get("version", 0))
		if ver != V6_VERSION:
			result.error = "Unsupported graph.modifiers.json version: %d (expected %d)" % [ver, V6_VERSION]
			return result
		var mods_map: Dictionary = doc.get("modifiers")
		var seen := {}
		for raw_guid in doc.get("order", []):
			var guid := str(raw_guid)
			if mods_map.has(guid) and mods_map[guid] is Dictionary and not seen.has(guid):
				entries.append([guid, mods_map[guid]])
				seen[guid] = true
		for raw_guid in mods_map.keys():
			var guid := str(raw_guid)
			if not seen.has(guid) and mods_map[guid] is Dictionary:
				entries.append([guid, mods_map[guid]])
		result.format = "ue_graph_modifiers_v6"
		result.version = ver
	# Format 2: Flat kawaii_modifiers.json (`schemaVersion: 6`, `modifiers: [...]`)
	elif doc.get("modifiers") is Array:
		var ver := int(doc.get("schemaVersion", doc.get("version", 0)))
		if ver != V6_VERSION:
			result.error = "Unsupported kawaii_modifiers.json schemaVersion: %d (expected %d)" % [ver, V6_VERSION]
			return result
		var arr: Array = doc.get("modifiers")
		for i in arr.size():
			var entry = arr[i]
			if entry is Dictionary:
				entries.append([str(entry.get("id", "mod_%03d_%s" % [i, str(entry.get("name", "chain"))])), entry])
		result.format = "kawaii_modifiers_v6"
		result.version = ver
	elif doc.get("kawaiiPhysicsChains") is Array:
		result.format = "glb_extras_kawaii_chains"
		result.version = V6_VERSION
		for i in doc.kawaiiPhysicsChains.size():
			var entry = doc.kawaiiPhysicsChains[i]
			if entry is Dictionary:
				entries.append([str(entry.get("chainId", "glb_chain_%03d" % i)), entry])
	if result.format != "":
		var errors: Array[String] = []
		var records = doc.get("modifiers", doc.get("kawaiiPhysicsChains", []))
		if entries.size() != records.size():
			errors.append("Expected modifier objects")
		for pair in entries:
			var guid: String = pair[0]
			var raw: Dictionary = pair[1]
			if guid.is_empty() or result.order.has(guid):
				errors.append("Missing or duplicate modifier ID: " + guid)
				continue
			var st := parse_states(raw.get("states", null), known_states)
			if not st.ok:
				errors.append("%s: %s" % [str(raw.get("name", guid)), st.error])
			result.order.append(guid)
			if is_kawaii_type(raw.get("type", null)):
				var issue := _validate_chain(raw)
				if not issue.is_empty():
					errors.append(guid + ": " + issue)
					continue
				result.modifiers.append(_normalize_modifier_entry(guid, raw, st.states))
			else:
				errors.append_array(CoreCodec.validate_typed_record(guid, raw))
				result.passthrough.append(CoreCodec._passthrough_entry(guid, raw, st.states))
		result.errors = errors
		result.ok = errors.is_empty()
		if not errors.is_empty():
			result.error = "; ".join(errors)
		return result

	result.error = "Unrecognized KawaiiPhysics modifier JSON format"
	return result

static func _validate_chain(raw: Dictionary) -> String:
	var root = raw.get("rootBone", raw.get("root_bone", ""))
	if not root is String or root.is_empty():
		return "Missing rootBone"
	for key in ["additionalRootBones", "additional_root_bones", "excludeBones", "exclude_bones",
			"boneNames", "chainBones", "limits", "syncBones", "boneConstraints", "collidableBones"]:
		if raw.has(key) and not raw[key] is Array:
			return "Expected an array for " + key
		for item in raw.get(key, []):
			if key in ["limits", "syncBones", "boneConstraints"]:
				if not item is Dictionary: return "Invalid record in " + key
			elif not item is String:
				return "Invalid bone name in " + key
	for settings in [raw, raw.get("physicsSettings", {}), raw.get("physics", {})]:
		if not settings is Dictionary:
			return "Invalid physics settings"
		for key in ["alpha", "stiffness", "damping", "radius", "limitAngle", "timeScale", "warmUpFrames",
				"boneSubdivisionCount", "dummyBoneLength", "targetFramerate", "worldDampingLocation", "worldDampingRotation"]:
			if settings.has(key) and (not (settings[key] is float or settings[key] is int) or not is_finite(settings[key])):
				return "Expected a finite number for " + key
		for key in ["teleportDistanceThreshold", "teleportRotationThreshold", "skelCompMoveScale",
				"stiffnessPeriod", "stiffnessPeak", "maxSubsteps"]:
			if settings.has(key) and (not (settings[key] is float or settings[key] is int) or not is_finite(settings[key])):
				return "Expected a finite number for " + key
		if settings.has("initialExtraSteps") and (not (settings.initialExtraSteps is float or settings.initialExtraSteps is int) or not is_finite(settings.initialExtraSteps)):
			return "Expected a finite number for initialExtraSteps"
		for key in ["radiusByLength", "syncScaleByLength"]:
			if settings.has(key):
				if not settings[key] is Array:
					return "Expected an array for " + key
				for point in settings[key]:
					if not point is Dictionary or not (point.get("x") is int or point.get("x") is float) or not (point.get("y") is int or point.get("y") is float):
						return "Expected {x,y} numeric points for " + key
					if not is_finite(float(point.x)) or not is_finite(float(point.y)):
						return "Expected finite {x,y} points for " + key
		for key in ["dampingByLength", "damping_by_length"]:
			if settings.has(key):
				if not settings[key] is Array:
					return "Expected an array for " + key
				for point in settings[key]:
					if not (point is float or point is int) or not is_finite(point):
						return "Expected finite numeric samples for " + key
	return ""

static func load_json_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "File not found: " + path, "modifiers": []}
	var txt := FileAccess.get_file_as_string(path)
	var parser := JSON.new()
	if parser.parse(txt) != OK or not (parser.data is Dictionary):
		return {"ok": false, "error": "Invalid JSON in " + path, "modifiers": []}
	return parse_document(parser.data)

## Writes a UE v6 graph.modifiers.json. `passthrough` entries (from parse_document) are written
## back verbatim from their `raw` record; only their `states` follow the entry, so a state rename
## applied to the entry is saved. `order` (from parse_document) keeps the file's evaluation order;
## ids not in it are appended in list order. `states` is written only when the scope is non-empty.
static func serialize_modifier_entry(m: Dictionary) -> Dictionary:
	var limits_out: Array[Dictionary] = []
	for lim in m.get("limits", []):
		if not (lim is Dictionary):
			continue
		var rot_deg: Dictionary = lim.get("offset_rotation_deg", {"pitch": 0.0, "yaw": 0.0, "roll": 0.0})
		var ldict := {
			"limitType": str(lim.get("limit_type", "Outer")),
			"enabled": bool(lim.get("enabled", true)),
			"type": str(lim.get("type", "Sphere")),
			"drivingBone": str(lim.get("driving_bone", "")),
			"radius": float(lim.get("radius", 0.05)) * M_TO_UE_CM,
			"length": float(lim.get("length", 0.10)) * M_TO_UE_CM,
			"extent": godot_extent_m_to_ue_cm(lim.get("extent", Vector3(0.05, 0.05, 0.05))),
			"offsetLocation": godot_m_to_ue_vec_cm(lim.get("offset_location", Vector3.ZERO)),
			"offsetRotation": {
				"pitch": float(rot_deg.get("pitch", 0.0)),
				"yaw": float(rot_deg.get("yaw", 0.0)),
				"roll": float(rot_deg.get("roll", 0.0)),
			},
		}
		if str(lim.get("type", "")) == "TaperedCapsule" or lim.has("radius0") or lim.has("radius1"):
			ldict["radius0"] = float(lim.get("radius0", 0.05)) * M_TO_UE_CM
			ldict["radius1"] = float(lim.get("radius1", 0.05)) * M_TO_UE_CM
		limits_out.append(ldict)

	var sync_out: Array[Dictionary] = []
	for sb in m.get("sync_bones", []):
		if not (sb is Dictionary):
			continue
		var tr_out: Array[Dictionary] = []
		for tr in sb.get("target_roots", []):
			if tr is Dictionary and str(tr.get("bone", "")) != "":
				tr_out.append({
					"bone": str(tr.get("bone", "")),
					"includeChildBones": bool(tr.get("include_child_bones", true)),
				})
		var gs: Vector3 = sb.get("global_scale", Vector3.ONE) if sb.get("global_scale") is Vector3 else Vector3.ONE
		sync_out.append({
			"bone": str(sb.get("bone", "")),
			"targetRoots": tr_out,
			"globalScale": {"x": gs.x, "y": gs.y, "z": gs.z},
			"applyDirectionX": _sanitize_sync_dir(sb.get("apply_direction_x", "Both")),
			"applyDirectionY": _sanitize_sync_dir(sb.get("apply_direction_y", "Both")),
			"applyDirectionZ": _sanitize_sync_dir(sb.get("apply_direction_z", "Both")),
			"enableDistanceAttenuation": bool(sb.get("enable_distance_attenuation", false)),
			"attenuationInnerRadius": float(sb.get("attenuation_inner_radius", 0.0)) * M_TO_UE_CM,
			"attenuationOuterRadius": float(sb.get("attenuation_outer_radius", 0.0)) * M_TO_UE_CM,
			"maxAttenuationRate": float(sb.get("max_attenuation_rate", 1.0)),
		})

	var bc_out: Array[Dictionary] = []
	for bc in m.get("bone_constraints", []):
		if not (bc is Dictionary):
			continue
		bc_out.append({
			"bone1": str(bc.get("bone1", "")),
			"bone2": str(bc.get("bone2", "")),
			"overrideCompliance": bool(bc.get("override_compliance", false)),
			"complianceType": _sanitize_compliance(bc.get("compliance_type", "Leather")),
			"excludeFromSubdivision": bool(bc.get("exclude_from_subdivision", false)),
		})

	var rec := {
		"windScale": float(m.get("wind_scale", 1.0)),
		"name": str(m.get("name", "KawaiiPhysics")),
		"enabled": bool(m.get("enabled", true)),
		"alpha": float(m.get("alpha", 1.0)),
		"rootBone": str(m.get("root_bone", "")),
		"additionalRootBones": Array(m.get("additional_root_bones", [])),
		"excludeBones": Array(m.get("exclude_bones", [])),
		"boneSubdivisionCount": int(m.get("bone_subdivision_count", 0)),
		"dummyBoneLength": float(m.get("dummy_bone_length", 0.05)) * M_TO_UE_CM,
		"damping": float(m.get("damping", 0.1)),
		"dampingByLength": Array(m.get("damping_by_length", [])),
		"stiffness": float(m.get("stiffness", 0.05)),
		"worldDampingLocation": float(m.get("world_damping_location", 0.8)),
		"worldDampingRotation": float(m.get("world_damping_rotation", 0.8)),
		"radius": float(m.get("radius", 0.03)) * M_TO_UE_CM,
		"radiusByLength": Array(m.get("radius_by_length", [])),
		"syncScaleByLength": Array(m.get("sync_scale_by_length", [])),
		"limitAngle": float(m.get("limit_angle", 0.0)),
		"gravity": godot_m_to_ue_vec_cm(m.get("gravity", Vector3(0.0, -9.8, 0.0))),
		"simpleExternalForce": godot_m_to_ue_vec_cm(m.get("simple_external_force", Vector3.ZERO)),
		"targetFramerate": int(m.get("target_framerate", 60)),
		"timeScale": float(m.get("time_scale", 1.0)),
		"warmUpFrames": int(m.get("warm_up_frames", 0)),
		"initialExtraSteps": int(m.get("initial_extra_steps", 0)),
		"resetAfterTeleport": bool(m.get("reset_after_teleport", true)),
		"teleportDistanceThreshold": float(m.get("teleport_distance_threshold", 3.0)) * M_TO_UE_CM,
		"teleportRotationThreshold": float(m.get("teleport_rotation_threshold", 10.0)),
		"skelCompMoveScale": float(m.get("skel_comp_move_scale", 1.0)),
		"limits": limits_out,
		"syncBones": sync_out,
		"boneConstraintCompliance": _sanitize_compliance(m.get("bone_constraint_compliance", "Leather")),
		"boneConstraintIterationsBeforeCollision": clampi(int(m.get("bone_constraint_iterations_before_collision", 1)), 0, 16),
		"boneConstraintIterationsAfterCollision": clampi(int(m.get("bone_constraint_iterations_after_collision", 1)), 0, 16),
		"autoAddChildDummyBoneConstraint": bool(m.get("auto_add_child_dummy_bone_constraint", true)),
		"boneConstraintSubdivisionCount": clampi(int(m.get("bone_constraint_subdivision_count", 0)), 0, 10),
		"boneConstraintSubdivisionFeedbackScale": clampf(float(m.get("bone_constraint_subdivision_feedback_scale", 1.0)), 0.0, 2.0),
		"autoSiblingNet": bool(m.get("auto_sibling_net", false)),
		"autoSiblingNetClosedLoop": bool(m.get("auto_sibling_net_closed_loop", false)),
		"boneConstraints": bc_out,
	}
	if float(m.get("stiffness_period", 0.0)) > 0.0:
		rec["stiffnessPeriod"] = float(m.get("stiffness_period", 0.0))
		rec["stiffnessPeak"] = float(m.get("stiffness_peak", 0.5))
	var k_states: Array = m.get("states", []) if m.get("states") is Array else []
	if not k_states.is_empty():
		rec["states"] = k_states.duplicate()
	return rec

static func to_ue_v6_document(modifiers: Array, doc_id: String = "", passthrough: Array = [], order_hint: Array = []) -> Dictionary:
	var order: Array[String] = []
	var mods_map := {}
	for i in modifiers.size():
		var m: Dictionary = modifiers[i]
		var guid := str(m.get("id", ""))
		if guid == "":
			guid = ("kawaii_%03d_%s" % [i, str(m.get("name", "chain"))]).md5_text()
		order.append(guid)
		mods_map[guid] = serialize_modifier_entry(m)
	for p in passthrough:
		if not (p is Dictionary) or not (p.get("raw") is Dictionary):
			continue
		var pid := str(p.get("id", ""))
		if pid == "" or mods_map.has(pid):
			continue
		var rec: Dictionary = p.raw.duplicate(true)
		var p_states: Array = p.get("states", []) if p.get("states") is Array else []
		if p_states.is_empty():
			rec.erase("states")
		else:
			rec["states"] = p_states.duplicate()
		mods_map[pid] = rec
		order.append(pid)
	if not order_hint.is_empty():
		var final_order: Array[String] = []
		var placed := {}
		for raw_id in order_hint:
			var oid := str(raw_id)
			if mods_map.has(oid) and not placed.has(oid):
				final_order.append(oid)
				placed[oid] = true
		for oid in order:
			if not placed.has(oid):
				final_order.append(oid)
				placed[oid] = true
		order = final_order
	return {
		"id": doc_id if doc_id != "" else ("motion_studio_modifiers_%d" % Time.get_ticks_msec()).md5_text(),
		"kind": "Modifiers",
		"version": V6_VERSION,
		"order": order,
		"modifiers": mods_map,
	}

static func extract_glb_json(glb_path: String) -> Dictionary:
	if not FileAccess.file_exists(glb_path):
		return {}
	var f := FileAccess.open(glb_path, FileAccess.READ)
	if not f or f.get_length() < 20:
		return {}
	var bytes := f.get_buffer(mini(f.get_length(), 4 * 1024 * 1024))
	f.close()
	if bytes.size() < 20:
		return {}
	var magic := bytes.decode_u32(0)
	if magic != GLB_MAGIC or bytes.decode_u32(4) != 2:
		return {}
	var chunk_len := int(bytes.decode_u32(12))
	var chunk_type := bytes.decode_u32(16)
	if chunk_type != GLB_CHUNK_JSON or 20 + chunk_len > bytes.size():
		return {}
	var json_str := bytes.slice(20, 20 + chunk_len).get_string_from_utf8()
	var parsed = JSON.parse_string(json_str)
	return parsed if parsed is Dictionary else {}

static func extract_glb_kawaii_chains(glb_path: String) -> Dictionary:
	var gltf_json := extract_glb_json(glb_path)
	if gltf_json.is_empty():
		return {"ok": false, "modifiers": [], "extras": {}, "error": "No GLB JSON chunk found"}
	var extras: Dictionary = gltf_json.get("extras", {}) if gltf_json.get("extras") is Dictionary else {}
	if extras.has("kawaiiPhysicsChains"):
		var res := parse_document(extras)
		res["extras"] = extras
		return res
	for collection in ["scenes", "nodes"]:
		var items = gltf_json.get(collection, [])
		if not items is Array:
			continue
		for item in items:
			if item is Dictionary and item.get("extras") is Dictionary and item.extras.has("kawaiiPhysicsChains"):
				var res := parse_document(item.extras)
				res["extras"] = item.extras
				return res
	return {"ok": false, "modifiers": [], "extras": extras, "error": "No kawaiiPhysicsChains in GLB extras"}
