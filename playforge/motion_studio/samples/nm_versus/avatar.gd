extends Node3D

const Body = preload("full_body.gd")
const Hair = preload("hair.gd")
const EzClothHair = preload("ezcloth_hair.gd")
const HairCoreShader = preload("hair_core.gdshader")
const HairWispShader = preload("hair_wisp.gdshader")
const HairBangsShader = preload("hair_bangs.gdshader")
const EyelashShader = preload("eyelash.gdshader")

const BIP001_MAP := {
	"LowerTorso": "Bip001-Pelvis",
	"UpperTorso01": "Bip001-Spine",
	"UpperTorso02": "Bip001-Spine2",
	"Head": "Bip001-Head",
	"LeftUpperArm": "Bip001-L-UpperArm",
	"LeftLowerArm": "Bip001-L-Forearm",
	"LeftHand": "Bip001-L-Hand",
	"RightUpperArm": "Bip001-R-UpperArm",
	"RightLowerArm": "Bip001-R-Forearm",
	"RightHand": "Bip001-R-Hand",
	"LeftUpperLeg": "Bip001-L-Thigh",
	"LeftLowerLeg": "Bip001-L-Calf",
	"LeftFoot": "Bip001-L-Foot",
	"RightUpperLeg": "Bip001-R-Thigh",
	"RightLowerLeg": "Bip001-R-Calf",
	"RightFoot": "Bip001-R-Foot",
}

const TACHY_HAIR_PREFIXES := [
	"Ab_Hair_KL", "Ab_Hair_KR",
	"Ab_Hair_L1_", "Ab_Hair_L2_", "Ab_Hair_L3_", "Ab_Hair_L4_",
	"Ab_Hair_R1_", "Ab_Hair_R2_", "Ab_Hair_R3_", "Ab_Hair_R4_",
]

const SWORD_GRIP_LOCAL_POS := Vector3(0.0, 0.0588, 0.0262)
const SWORD_GRIP_LOCAL_BASIS := Basis(
	Vector3(0.1407, 0.9302, 0.3391),
	Vector3(0.9642, -0.0510, -0.2601),
	Vector3(-0.2246, 0.3636, -0.9041)
)
const SWORD_GRIP_R_FINGERS := {
	"Bip001-R-Finger0": Quaternion(0.0732, -0.5201, -0.5042, 0.6856),
	"Bip001-R-Finger01": Quaternion(0.6042, 0.0001, 0.0002, 0.7969),
	"Bip001-R-Finger02": Quaternion(0.5328, 0.0515, -0.0176, 0.8445),
	"Bip001-R-Finger1": Quaternion(0.7002, -0.0537, -0.0480, 0.7103),
	"Bip001-R-Finger11": Quaternion(0.5252, 0.0018, 0.0062, 0.8510),
	"Bip001-R-Finger12": Quaternion(0.3167, -0.0030, 0.0128, 0.9484),
	"Bip001-R-Finger2": Quaternion(0.6903, 0.0170, -0.0827, 0.7186),
	"Bip001-R-Finger21": Quaternion(0.5069, -0.0172, -0.0174, 0.8617),
	"Bip001-R-Finger22": Quaternion(0.3861, 0.0343, -0.0183, 0.9216),
	"Bip001-R-Finger3": Quaternion(0.7191, 0.1169, -0.0204, 0.6847),
	"Bip001-R-Finger31": Quaternion(0.3874, 0.0108, 0.0025, 0.9219),
	"Bip001-R-Finger32": Quaternion(0.4117, -0.0477, 0.0039, 0.9101),
	"Bip001-R-Finger4": Quaternion(0.6529, 0.2149, 0.0570, 0.7241),
	"Bip001-R-Finger41": Quaternion(0.3860, 0.0087, 0.0072, 0.9224),
	"Bip001-R-Finger42": Quaternion(0.3033, -0.0529, -0.0151, 0.9513),
}

var rig: Skeleton3D
var bones := {}
var bind := {}
var aux_bones := {}
var aux_bind := {}
var _bone_cache: Dictionary = {}
var _root_idx := -1
var _bip_idx := -1
var _weapon_idx := -1
var _r_hand_idx := -1
var _r_f1_idx := -1
var _r_f21_idx := -1
var _r_f4_idx := -1
var enforce_sword_grip := true
var finger_bones: Dictionary = {} # side -> Array of {idx, rest_local_rot, curl_axis, angle}
var is_bip001 := false
var unit := 1.0
var source := ""
var hair: Variant = null
var hair_materials: Array[ShaderMaterial] = []
var eyelash_materials: Array[ShaderMaterial] = []
var translucent_slots: Array[Dictionary] = [] # {mesh, surface, translucent, opaque, kind}
const DEFAULT_HAIR_MAT_PARAMS := {
	"bangs_opacity": 1.0,
	"wisp_opacity": 1.0,
	"wisp_softness": 1.0,
	"wisp_u_cutoff": 0.50,
	"rim_translucency": 0.24,
	"core_cutoff": 0.52,
	"lash_opacity": 0.78,
	"tip_softness": 0.0,
	"show_stiff_map": 0.0,
}
var hair_mat_params: Dictionary = DEFAULT_HAIR_MAT_PARAMS.duplicate()
var hair_alpha_curve := Vector4(0.08, 0.90, 0.48, 0.50)
var hair_alpha_floor := 0.12
var surfaces := 0

func ankle_height() -> float:
	if source == "Nutty001":
		return 0.135
	if is_bip001 and bind.has("LeftFoot"):
		return bind.LeftFoot.origin.y * unit
	return 0.091

func bone_dist(a: String, b: String) -> float:
	if bind.has(a) and bind.has(b):
		return bind[a].origin.distance_to(bind[b].origin) * unit
	return 0.28

func _fix_materials(model: Node, role: String) -> void:
	hair_materials.clear()
	eyelash_materials.clear()
	translucent_slots.clear()
	var backlight := Color(0.45, 0.25, 0.14) if role == "eve" else Color(0.24, 0.22, 0.26)
	for mesh in model.find_children("*", "MeshInstance3D", true, false):
		if not mesh.mesh:
			continue
		for s in mesh.mesh.get_surface_count():
			var mat: Material = mesh.mesh.surface_get_material(s)
			if not (mat is BaseMaterial3D):
				continue
			var bm := mat as BaseMaterial3D
			var low := bm.resource_name.to_lower()
			if "hair" in low or "hr_01" in low or "tail" in low:
				if bm.albedo_texture != null:
					var opaque_mat := StandardMaterial3D.new()
					opaque_mat.albedo_texture = bm.albedo_texture
					opaque_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
					opaque_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
					opaque_mat.alpha_scissor_threshold = 0.40
					opaque_mat.roughness = 0.44
					opaque_mat.metallic = 0.0

					var is_wisp_only: bool = "hair_new2" in low
					var is_bangs: bool = "bangs" in low
					var wisp_mat := ShaderMaterial.new()
					wisp_mat.shader = HairWispShader
					wisp_mat.set_shader_parameter("albedo_tex", bm.albedo_texture)
					wisp_mat.set_shader_parameter("backlight_col", backlight)
					wisp_mat.set_shader_parameter("is_wisp_only", 1.0 if is_wisp_only else 0.0)
					wisp_mat.set_shader_parameter("wisp_opacity", float(hair_mat_params.wisp_opacity))
					wisp_mat.set_shader_parameter("wisp_softness", float(hair_mat_params.wisp_softness))
					wisp_mat.set_shader_parameter("wisp_u_cutoff", float(hair_mat_params.wisp_u_cutoff))
					wisp_mat.set_shader_parameter("rim_translucency", float(hair_mat_params.rim_translucency))
					wisp_mat.set_shader_parameter("core_cutoff", float(hair_mat_params.core_cutoff))
					if is_bangs:
						var bangs_mat := ShaderMaterial.new()
						bangs_mat.shader = HairBangsShader
						bangs_mat.render_priority = 3
						bangs_mat.set_shader_parameter("albedo_tex", bm.albedo_texture)
						bangs_mat.set_shader_parameter("backlight_col", backlight)
						bangs_mat.set_shader_parameter("wisp_u_cutoff", float(hair_mat_params.wisp_u_cutoff))
						bangs_mat.set_shader_parameter("bangs_opacity", float(hair_mat_params.bangs_opacity))
						bangs_mat.set_shader_parameter("tip_softness", float(hair_mat_params.tip_softness))
						bangs_mat.set_shader_parameter("show_stiff_map", float(hair_mat_params.show_stiff_map))
						bangs_mat.set_shader_parameter("alpha_curve_params", hair_alpha_curve)
						bangs_mat.set_shader_parameter("alpha_free_floor", hair_alpha_floor)
						bangs_mat.set_shader_parameter("rim_translucency", float(hair_mat_params.rim_translucency))
						wisp_mat.render_priority = 4
						wisp_mat.set_shader_parameter("core_fringe_opacity", 0.0)
						wisp_mat.set_meta("is_bangs_wisp", true)
						bangs_mat.next_pass = wisp_mat
						mesh.mesh.surface_set_material(s, bangs_mat)
						hair_materials.append(bangs_mat)
						hair_materials.append(wisp_mat)
						translucent_slots.append({"mesh": mesh, "surface": s, "translucent": bangs_mat, "opaque": opaque_mat, "kind": "hair"})
					elif is_wisp_only:
						wisp_mat.render_priority = 4
						wisp_mat.set_shader_parameter("core_fringe_opacity", 0.0)
						mesh.mesh.surface_set_material(s, wisp_mat)
						hair_materials.append(wisp_mat)
						translucent_slots.append({"mesh": mesh, "surface": s, "translucent": wisp_mat, "opaque": opaque_mat, "kind": "hair"})
					else:
						var core_mat := ShaderMaterial.new()
						core_mat.shader = HairCoreShader
						core_mat.set_shader_parameter("albedo_tex", bm.albedo_texture)
						core_mat.set_shader_parameter("backlight_col", backlight)
						core_mat.set_shader_parameter("is_wisp_only", 0.0)
						core_mat.set_shader_parameter("wisp_u_cutoff", float(hair_mat_params.wisp_u_cutoff))
						core_mat.set_shader_parameter("core_cutoff", float(hair_mat_params.core_cutoff))
						wisp_mat.render_priority = 2
						wisp_mat.set_shader_parameter("core_fringe_opacity", 1.0)
						core_mat.next_pass = wisp_mat
						mesh.mesh.surface_set_material(s, core_mat)
						hair_materials.append(core_mat)
						hair_materials.append(wisp_mat)
						translucent_slots.append({"mesh": mesh, "surface": s, "translucent": core_mat, "opaque": opaque_mat, "kind": "hair"})
				else:
					bm.cull_mode = BaseMaterial3D.CULL_DISABLED
					bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
					bm.roughness = 0.46
					bm.metallic = 0.0
			elif "eyebrow" in low or "eyeshadow" in low or "tearline" in low or "plastic" in low:
				bm.cull_mode = BaseMaterial3D.CULL_DISABLED
				bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				bm.render_priority = 1 if "eyebrow" in low else 0
				if "plastic" in low:
					bm.albedo_color.a = 0.16
			elif "eyelash" in low or low.begins_with("newmaterial"):
				var opaque_lash := bm.duplicate() as BaseMaterial3D
				opaque_lash.cull_mode = BaseMaterial3D.CULL_DISABLED
				opaque_lash.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
				opaque_lash.roughness = 0.45
				opaque_lash.metallic = 0.0
				var lash_mat := ShaderMaterial.new()
				lash_mat.shader = EyelashShader
				lash_mat.render_priority = 2
				lash_mat.set_shader_parameter("albedo_col", bm.albedo_color)
				lash_mat.set_shader_parameter("backlight_col", backlight)
				lash_mat.set_shader_parameter("lash_opacity", float(hair_mat_params.lash_opacity))
				lash_mat.set_shader_parameter("lash_softness", 1.25)
				lash_mat.set_shader_parameter("rim_translucency", float(hair_mat_params.rim_translucency))
				mesh.mesh.surface_set_material(s, lash_mat)
				eyelash_materials.append(lash_mat)
				translucent_slots.append({"mesh": mesh, "surface": s, "translucent": lash_mat, "opaque": opaque_lash, "kind": "eyelash"})
			if "10_suit" in low:
				bm.emission_enabled = false
			elif "wireemissive" in low:
				bm.emission_enabled = true
				bm.emission = Color(1.0, 0.18, 0.05)
				bm.emission_energy_multiplier = 1.4
			if "head_v02" in low or "na_21_head" in low or "09_skin" in low:
				bm.roughness = 0.56
				bm.metallic = 0.0
				bm.metallic_specular = 0.30
			if "eye" in low and not any_match(low, ["eyebrow", "eyelash", "eyeshadow"]):
				bm.roughness = 0.10
				bm.metallic = 0.0

static func any_match(s: String, items: Array) -> bool:
	for it in items:
		if it in s:
			return true
	return false

func _cache_fingers() -> void:
	finger_bones.clear()
	for side in ["Left", "Right"]:
		var tag := "L" if side == "Left" else "R"
		var hand_idx: int = bones[side + "Hand"]
		var hand_rest: Transform3D = rig.get_bone_global_rest(hand_idx)
		var hand_mid_idx := rig.find_bone("Bip001-%s-Finger2" % tag)
		var fwd_dir := Vector3.DOWN
		if hand_mid_idx >= 0:
			fwd_dir = (rig.get_bone_global_rest(hand_mid_idx).origin - hand_rest.origin).normalized()
		# Model faces +Z, +X is Left, -X is Right. Palm faces inward toward body center.
		var palm_in := Vector3.LEFT if side == "Left" else Vector3.RIGHT
		var curl_rig := fwd_dir.cross(palm_in).normalized()
		if curl_rig.is_zero_approx():
			curl_rig = Vector3.BACK
		var list := []
		for f in 5:
			var suffixes := ["", "1", "2"]
			var angles := [0.42, 0.65, 0.52] if f == 0 else [0.85, 1.05, 0.85]
			for j in 3:
				var bname := "Bip001-%s-Finger%d%s" % [tag, f, suffixes[j]]
				var idx := rig.find_bone(bname)
				if idx < 0:
					continue
				var b_rest := rig.get_bone_global_rest(idx)
				var b_axis_local := b_rest.basis.inverse() * curl_rig
				if b_axis_local.length_squared() < 1e-4:
					b_axis_local = Vector3.RIGHT
				b_axis_local = b_axis_local.normalized()
				var sign_fix := 1.0
				# Thumb curls inward around a slightly rotated plane.
				if f == 0:
					sign_fix = 0.7 if side == "Left" else 0.7
				list.append({
					"idx": idx,
					"rest_rot": rig.get_bone_rest(idx).basis.get_rotation_quaternion(),
					"axis": b_axis_local,
					"angle": angles[j] * sign_fix,
				})
		finger_bones[side] = list

func _apply_finger_curl() -> void:
	for side in ["Left", "Right"]:
		for item in finger_bones.get(side, []):
			var q := Quaternion(item.axis, item.angle)
			rig.set_bone_pose_rotation(item.idx, item.rest_rot * q)

func load_skin(role: String) -> bool:
	var original := "res://local/nm/nutty.json"
	if role == "jade" and FileAccess.file_exists(original):
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(original))
		rig = preload("nutty.gd").build(self, data)
		role = "Nutty001"
		surfaces = data.sections.size()
		is_bip001 = false
		return _finalize_rig_bindings(role)
	var path := "res://local/nm/" + role + ".glb"
	if not FileAccess.file_exists(path):
		return false
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return false
	var model := doc.generate_scene(state)
	return _finalize_loaded_model(model, role)

func load_skin_from_buffer(role: String, glb_bytes: PackedByteArray) -> bool:
	if glb_bytes.is_empty():
		return false
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_buffer(glb_bytes, "", state) != OK:
		return false
	var model := doc.generate_scene(state)
	return _finalize_loaded_model(model, role)

func _finalize_loaded_model(model: Node, role: String) -> bool:
	if not model:
		return false
	add_child(model)
	var rigs := model.find_children("*", "Skeleton3D", true, false)
	if rigs.is_empty():
		model.queue_free()
		return false
	rig = rigs[0]
	surfaces = 0
	is_bip001 = rig.find_bone("Bip001-Pelvis") >= 0
	for mesh in model.find_children("*", "MeshInstance3D", true, false):
		if mesh.skin:
			surfaces += mesh.mesh.get_surface_count()
	if is_bip001:
		_fix_materials(model, role)
	# Attach character-specific EzCloth hair simulation (simMesh -> Skeleton3D bones).
	if role == "eve":
		var face: MeshInstance3D = model.find_child("CH_P_EVE_Face_Jali3", true, false)
		var bangs_mesh: MeshInstance3D = model.find_child("CH_P_EVE_Hair_Seperate_001-1_Hair_V01", true, false)
		var head_idx: int = rig.find_bone("Bip001-Head")
		if face and head_idx >= 0:
			var ez := EzClothHair.new()
			ez.setup_eve(rig, head_idx, face, bangs_mesh)
			hair = ez
			add_child(ez.debug_mesh)
	elif role == "tachy":
		var face: MeshInstance3D = model.find_child("CH_NPC_TachyNPC_Face_Jali2", true, false)
		var head_idx: int = rig.find_bone("Bip001-Head")
		if face and head_idx >= 0:
			var ez := EzClothHair.new()
			ez.setup_tachy(rig, head_idx, face)
			hair = ez
			add_child(ez.debug_mesh)
	else:
		var strands := model.find_child("F_Hair_015", true, false)
		var face := model.find_child("F_Face_015", true, false)
		if strands and face:
			var fallback_hair := Hair.new()
			fallback_hair.setup(strands, face)
			hair = fallback_hair
	return _finalize_rig_bindings(role)

func _finalize_rig_bindings(role: String) -> bool:
	bones.clear()
	bind.clear()
	aux_bones.clear()
	aux_bind.clear()
	for link in Body.LINKS:
		var key: String = link[0]
		var bone_name: String = BIP001_MAP[key] if is_bip001 else key
		var i := rig.find_bone(bone_name)
		if i < 0:
			push_error("Missing bone " + bone_name + " for key " + key)
			rig.queue_free()
			rig = null
			return false
		bones[key] = i
		bind[key] = rig.get_bone_global_rest(i)

	if is_bip001:
		for bname in ["Bip001", "Bip001-Spine1", "Bip001-Neck", "Bip001-L-Clavicle", "Bip001-R-Clavicle", "Bip001-L-Toe0", "Bip001-R-Toe0"]:
			var idx := rig.find_bone(bname)
			if idx >= 0:
				aux_bones[bname] = idx
				aux_bind[bname] = rig.get_bone_global_rest(idx)
		_cache_fingers()
		_apply_finger_curl()

	_bone_cache.clear()
	for b in rig.get_bone_count():
		_bone_cache[rig.get_bone_name(b)] = b
	_root_idx = rig.find_bone("Root")
	_bip_idx = rig.find_bone("Bip001")
	_weapon_idx = rig.find_bone("SC_WeaponConstraint")
	if _weapon_idx < 0:
		_weapon_idx = rig.find_bone("Bip001-R-Hand")
	_r_hand_idx = rig.find_bone("Bip001-R-Hand")
	_r_f1_idx = rig.find_bone("Bip001-R-Finger1")
	_r_f21_idx = rig.find_bone("Bip001-R-Finger21")
	_r_f4_idx = rig.find_bone("Bip001-R-Finger4")

	unit = 1.10 if role == "Nutty001" else 1.0 / bind.LowerTorso.origin.y
	scale = Vector3.ONE * unit
	source = role
	print("SKIN ", role, " bones=", rig.get_bone_count(), " surfaces=", surfaces, " unit=", snappedf(unit, 0.001), " ankle_h=", snappedf(ankle_height(), 0.001))
	return true

func reset_pose() -> void:
	if rig:
		rig.reset_bone_poses()

func set_hair_material_param(key: String, val: float) -> void:
	hair_mat_params[key] = val
	for sm in hair_materials:
		if sm:
			sm.set_shader_parameter(key, val)
	if key in ["lash_opacity", "lash_softness", "rim_translucency"]:
		for em in eyelash_materials:
			if em:
				em.set_shader_parameter(key, val)

func set_hair_alpha_curve(curve: Dictionary) -> void:
	var fe := clampf(float(curve.get("fixed_end", hair_alpha_curve.x)), 0.0, 0.92)
	var fs := clampf(float(curve.get("free_start", hair_alpha_curve.y)), fe + 0.04, 1.0)
	var mx := clampf(float(curve.get("mid_x", hair_alpha_curve.z)), fe + 0.01, fs - 0.01)
	var my := clampf(float(curve.get("mid_y", hair_alpha_curve.w)), 0.0, 1.0)
	var fl := clampf(float(curve.get("free_floor", hair_alpha_floor)), 0.0, 0.95)
	hair_alpha_curve = Vector4(fe, fs, mx, my)
	hair_alpha_floor = fl
	for sm in hair_materials:
		if sm and sm.shader == HairBangsShader:
			sm.set_shader_parameter("alpha_curve_params", hair_alpha_curve)
			sm.set_shader_parameter("alpha_free_floor", hair_alpha_floor)

func set_hair_opaque_compare(opaque_mode: bool) -> void:
	for slot in translucent_slots:
		var m: MeshInstance3D = slot.mesh
		if m and m.mesh:
			m.mesh.surface_set_material(int(slot.surface), slot.opaque if opaque_mode else slot.translucent)
	if not opaque_mode:
		for sm in hair_materials:
			if not sm:
				continue
			var is_bw: bool = bool(sm.get_meta("is_bangs_wisp", false))
			sm.set_shader_parameter("wisp_u_cutoff", float(hair_mat_params.wisp_u_cutoff))
			sm.set_shader_parameter("core_cutoff", float(hair_mat_params.core_cutoff))
			sm.set_shader_parameter("bangs_opacity", float(hair_mat_params.bangs_opacity))
			sm.set_shader_parameter("tip_softness", float(hair_mat_params.tip_softness))
			sm.set_shader_parameter("show_stiff_map", float(hair_mat_params.show_stiff_map))
			if sm.shader == HairBangsShader:
				sm.set_shader_parameter("alpha_curve_params", hair_alpha_curve)
				sm.set_shader_parameter("alpha_free_floor", hair_alpha_floor)
			sm.set_shader_parameter("wisp_opacity", float(hair_mat_params.wisp_opacity))
			sm.set_shader_parameter("wisp_softness", float(hair_mat_params.wisp_softness))
			sm.set_shader_parameter("core_fringe_opacity", 0.0 if is_bw else 1.0)
			sm.set_shader_parameter("rim_translucency", float(hair_mat_params.rim_translucency))
		for em in eyelash_materials:
			if em:
				em.set_shader_parameter("lash_opacity", float(hair_mat_params.lash_opacity))
				em.set_shader_parameter("lash_softness", 1.25)
				em.set_shader_parameter("rim_translucency", float(hair_mat_params.rim_translucency))

func reset_hair_material_defaults() -> void:
	for k in DEFAULT_HAIR_MAT_PARAMS:
		set_hair_material_param(k, float(DEFAULT_HAIR_MAT_PARAMS[k]))
	set_hair_alpha_curve({"fixed_end": 0.08, "free_start": 0.90, "mid_x": 0.48, "mid_y": 0.50, "free_floor": 0.12})
	set_hair_opaque_compare(false)

func weapon_transform() -> Transform3D:
	if rig and is_bip001 and _r_hand_idx >= 0:
		var hand_w: Transform3D = rig.global_transform * rig.get_bone_global_pose(_r_hand_idx)
		var origin_w: Vector3 = hand_w * SWORD_GRIP_LOCAL_POS
		var basis_w: Basis = hand_w.basis.orthonormalized() * SWORD_GRIP_LOCAL_BASIS.orthonormalized()
		return Transform3D(basis_w, origin_w)
	if not rig or _weapon_idx < 0:
		return global_transform
	return rig.global_transform * rig.get_bone_global_pose(_weapon_idx)

func right_fist_center_world() -> Vector3:
	if rig and is_bip001 and _r_hand_idx >= 0 and bones.has("RightHand") and _r_f21_idx >= 0:
		var f2_idx: int = rig.find_bone("Bip001-R-Finger2")
		if f2_idx >= 0:
			var p_hand: Vector3 = (rig.global_transform * rig.get_bone_global_pose(_r_hand_idx)).origin
			var p_f2: Vector3 = (rig.global_transform * rig.get_bone_global_pose(f2_idx)).origin
			var p_f21: Vector3 = (rig.global_transform * rig.get_bone_global_pose(_r_f21_idx)).origin
			return p_hand * 0.35 + p_f2 * 0.25 + p_f21 * 0.40
	return weapon_transform().origin

func right_grip_axis_world() -> Vector3:
	if rig and is_bip001 and _r_f1_idx >= 0 and _r_f4_idx >= 0:
		var p_f1: Vector3 = (rig.global_transform * rig.get_bone_global_pose(_r_f1_idx)).origin
		var p_f4: Vector3 = (rig.global_transform * rig.get_bone_global_pose(_r_f4_idx)).origin
		var d: Vector3 = p_f1 - p_f4
		if d.length_squared() > 1e-8:
			return d.normalized()
	return weapon_transform().basis.y.normalized()

func _collect_actor_points() -> Dictionary:
	var pts: Dictionary = {}
	for link in Body.LINKS:
		var key: String = link[0]
		if bones.has(key):
			pts[key] = rig.get_bone_global_pose(bones[key]).origin * unit
	var head_p: Vector3 = pts.get("Head", Vector3.UP * 1.5)
	var head_up: Vector3 = (rig.get_bone_global_pose(bones.Head).basis.x).normalized()
	if head_up.y < 0.0:
		head_up = -head_up
	pts["Crown"] = head_p + Vector3.UP * 0.19
	for side in ["Left", "Right"]:
		var hand_p: Vector3 = pts.get(side + "Hand", Vector3.UP)
		var elb_p: Vector3 = pts.get(side + "LowerArm", hand_p + Vector3.UP * 0.2)
		var fdir: Vector3 = elb_p.direction_to(hand_p)
		if fdir.is_zero_approx():
			fdir = Vector3.DOWN
		pts[side + "Fingers"] = hand_p + fdir * 0.12
		var foot_p: Vector3 = pts.get(side + "Foot", Vector3.ZERO)
		var toe_name: String = "Bip001-%s-Toe0" % ("L" if side == "Left" else "R")
		if aux_bones.has(toe_name):
			pts[side + "Toe"] = rig.get_bone_global_pose(aux_bones[toe_name]).origin * unit
		else:
			pts[side + "Toe"] = foot_p + Vector3.FORWARD * 0.15
	return pts

func apply_animation_pose(frame: Dictionary, face: float, yaw_override := NAN) -> Dictionary:
	if not rig or frame.is_empty():
		return {}
	var yaw: float = face * PI * 0.5 if is_nan(yaw_override) else yaw_override
	var turn_q := Quaternion(Vector3.UP, yaw)
	var track_bones: Array = frame.bones
	var quats: Array = frame.q
	var rp: Vector3 = frame.rp
	var bp: Vector3 = frame.bp
	if _root_idx >= 0:
		rig.set_bone_pose_position(_root_idx, turn_q * rp)
	if _bip_idx >= 0:
		rig.set_bone_pose_position(_bip_idx, bp)
	for i in track_bones.size():
		var bname: String = track_bones[i]
		if not _bone_cache.has(bname):
			continue
		var idx: int = _bone_cache[bname]
		var q: Quaternion = quats[i]
		if idx == _root_idx:
			q = turn_q * q
		rig.set_bone_pose_rotation(idx, q)
	if is_bip001 and enforce_sword_grip:
		for bn in SWORD_GRIP_R_FINGERS:
			if _bone_cache.has(bn):
				rig.set_bone_pose_rotation(_bone_cache[bn], SWORD_GRIP_R_FINGERS[bn])
	return _collect_actor_points()

func apply_nm_blend(anim_pts: Dictionary, sim_world: Dictionary, weight: float) -> void:
	if not rig or weight <= 0.001 or anim_pts.is_empty() or sim_world.is_empty():
		return
	var local_sim: Dictionary = {}
	for key in sim_world:
		local_sim[key] = to_local(sim_world[key])
	# Keep pelvis anchored to feet along Y so character never sinks through Y=0.
	var pelvis_anim: Vector3 = anim_pts.LowerTorso
	var pelvis_sim: Vector3 = local_sim.LowerTorso
	var p_delta: Vector3 = (pelvis_sim - pelvis_anim).limit_length(0.14) * weight
	p_delta.y = maxf(p_delta.y, -0.06)
	var cur_pel: Transform3D = rig.get_bone_global_pose(bones.LowerTorso)
	var new_pel_origin: Vector3 = cur_pel.origin + p_delta / unit
	var torso_a: Vector3 = (anim_pts.UpperTorso01 - anim_pts.LowerTorso).normalized()
	var torso_s: Vector3 = (local_sim.UpperTorso01 - local_sim.LowerTorso).normalized()
	var pel_rot_d: Quaternion = Quaternion.IDENTITY.slerp(Quaternion(torso_a, torso_s), weight * 0.85)
	rig.set_bone_global_pose(bones.LowerTorso, Transform3D(Basis(pel_rot_d) * cur_pel.basis, new_pel_origin))

	# Blend upper body & arm chain orientation deltas in topological order.
	var chain := [
		["UpperTorso01", "UpperTorso02", 0.90],
		["UpperTorso02", "Head", 0.95],
		["Head", "Crown", 0.80],
		["LeftUpperArm", "LeftLowerArm", 0.65],
		["LeftLowerArm", "LeftHand", 0.55],
		["RightUpperArm", "RightLowerArm", 0.65],
		["RightLowerArm", "RightHand", 0.55],
	]
	for item in chain:
		var k0: String = item[0]
		var k1: String = item[1]
		var w: float = weight * float(item[2])
		if not (bones.has(k0) and anim_pts.has(k0) and anim_pts.has(k1) and local_sim.has(k0) and local_sim.has(k1)):
			continue
		var d_anim: Vector3 = anim_pts[k0].direction_to(anim_pts[k1])
		var d_sim: Vector3 = local_sim[k0].direction_to(local_sim[k1])
		if d_anim.is_zero_approx() or d_sim.is_zero_approx():
			continue
		var rot_d: Quaternion = Quaternion.IDENTITY.slerp(Quaternion(d_anim, d_sim), w)
		var bidx: int = bones[k0]
		var cur_tf: Transform3D = rig.get_bone_global_pose(bidx)
		rig.set_bone_global_pose(bidx, Transform3D(Basis(rot_d) * cur_tf.basis, cur_tf.origin))

func _orient_bone(key: String, pos: Vector3, desired_dir: Vector3, rest_axis: Vector3, turn: Basis) -> Transform3D:
	var rest: Transform3D = bind[key]
	var rotation := Basis(Quaternion(turn * rest_axis, desired_dir)) * turn * rest.basis
	var tf := Transform3D(rotation, pos / unit)
	rig.set_bone_global_pose(bones[key], tf)
	return tf

func apply_points(p: Dictionary, face: float) -> void:
	if is_bip001:
		_apply_bip001(p, face)
		return
	var turn := Basis(Vector3.UP, face * PI * (-0.5 if source == "Nutty001" else 0.5))
	for link in Body.LINKS:
		var key: String = link[0]
		var next: String = link[1]
		var rest: Transform3D = bind[key]
		var axis := Vector3.UP
		if bind.has(next):
			axis = rest.origin.direction_to(bind[next].origin)
		elif key.ends_with("Foot"):
			axis = Vector3.FORWARD if source == "Nutty001" else Vector3.BACK
		elif key.ends_with("Hand"):
			axis = Vector3.DOWN
		var desired: Vector3 = p[key].direction_to(p[next])
		var rotation := Basis(Quaternion(turn * axis, desired)) * turn * rest.basis
		if key.ends_with("Hand"):
			rotation = rotation.scaled(Vector3.ONE * 0.24)
		rig.set_bone_global_pose(bones[key], Transform3D(rotation, p[key] / unit))

func _apply_bip001(p: Dictionary, face: float) -> void:
	var turn := Basis(Vector3.UP, face * PI * 0.5)
	# 1. Spine chain in strict topological order.
	var pelvis_tf := _orient_bone("LowerTorso", p.LowerTorso, p.LowerTorso.direction_to(p.UpperTorso01), bind.LowerTorso.origin.direction_to(bind.UpperTorso01.origin), turn)
	if aux_bones.has("Bip001"):
		var b0_rel: Transform3D = bind.LowerTorso.affine_inverse() * aux_bind["Bip001"]
		rig.set_bone_global_pose(aux_bones["Bip001"], pelvis_tf * b0_rel)
	var spine_tf := _orient_bone("UpperTorso01", p.UpperTorso01, p.UpperTorso01.direction_to(p.UpperTorso02), bind.UpperTorso01.origin.direction_to(bind.UpperTorso02.origin), turn)
	var spine2_tf := _orient_bone("UpperTorso02", p.UpperTorso02, p.UpperTorso02.direction_to(p.Head), bind.UpperTorso02.origin.direction_to(bind.Head.origin), turn)
	if aux_bones.has("Bip001-Spine1"):
		var s1_pos: Vector3 = p.UpperTorso01.lerp(p.UpperTorso02, 0.5) / unit
		var s1_q := spine_tf.basis.get_rotation_quaternion().slerp(spine2_tf.basis.get_rotation_quaternion(), 0.5)
		rig.set_bone_global_pose(aux_bones["Bip001-Spine1"], Transform3D(Basis(s1_q), s1_pos))
	var head_tf := _orient_bone("Head", p.Head, p.Head.direction_to(p.Crown), Vector3.UP, turn)
	if aux_bones.has("Bip001-Neck"):
		var neck_rel: Vector3 = bind.UpperTorso02.affine_inverse() * aux_bind["Bip001-Neck"].origin
		var neck_pos := spine2_tf * neck_rel
		var neck_q := spine2_tf.basis.get_rotation_quaternion().slerp(head_tf.basis.get_rotation_quaternion(), 0.45)
		rig.set_bone_global_pose(aux_bones["Bip001-Neck"], Transform3D(Basis(neck_q), neck_pos))

	# 2. Clavicles, Arms, Hands (real scale + curled fingers).
	for side in ["Left", "Right"]:
		var tag := "L" if side == "Left" else "R"
		var upper_k: String = side + "UpperArm"
		var lower_k: String = side + "LowerArm"
		var hand_k: String = side + "Hand"
		var clav_name := "Bip001-%s-Clavicle" % tag
		if aux_bones.has(clav_name):
			var c_rel: Vector3 = bind.UpperTorso02.affine_inverse() * aux_bind[clav_name].origin
			var c_pos: Vector3 = spine2_tf * c_rel
			var c_rest_dir: Vector3 = aux_bind[clav_name].origin.direction_to(bind[upper_k].origin)
			var c_des_dir: Vector3 = (p[upper_k] / unit - c_pos).normalized()
			var c_rot: Basis = Basis(Quaternion(turn * c_rest_dir, c_des_dir)) * turn * aux_bind[clav_name].basis
			rig.set_bone_global_pose(aux_bones[clav_name], Transform3D(c_rot, c_pos))
		var u_rest_dir: Vector3 = bind[upper_k].origin.direction_to(bind[lower_k].origin)
		_orient_bone(upper_k, p[upper_k], p[upper_k].direction_to(p[lower_k]), u_rest_dir, turn)
		var l_rest_dir: Vector3 = bind[lower_k].origin.direction_to(bind[hand_k].origin)
		_orient_bone(lower_k, p[lower_k], p[lower_k].direction_to(p[hand_k]), l_rest_dir, turn)
		# Hand keeps natural unit scale and grips hilt along elbow->fingers vector.
		var h_des_dir: Vector3 = p[hand_k].direction_to(p[side + "Fingers"])
		var h_rest_dir := l_rest_dir
		_orient_bone(hand_k, p[hand_k], h_des_dir, h_rest_dir, turn)

	# 3. Legs & Feet (preserve heel rest pitch so boots stay flush on Y=0).
	for side in ["Left", "Right"]:
		var thigh_k: String = side + "UpperLeg"
		var calf_k: String = side + "LowerLeg"
		var foot_k: String = side + "Foot"
		var toe_k: String = side + "Toe"
		_orient_bone(thigh_k, p[thigh_k], p[thigh_k].direction_to(p[calf_k]), bind[thigh_k].origin.direction_to(bind[calf_k].origin), turn)
		_orient_bone(calf_k, p[calf_k], p[calf_k].direction_to(p[foot_k]), bind[calf_k].origin.direction_to(bind[foot_k].origin), turn)
		var fwd_vec: Vector3 = p[foot_k].direction_to(p[toe_k])
		var foot_flat := Vector3(fwd_vec.x, 0.0, fwd_vec.z)
		if foot_flat.length_squared() < 1e-5:
			foot_flat = Vector3.RIGHT * face
		foot_flat = foot_flat.normalized()
		var foot_rot: Basis = Basis(Quaternion(turn * Vector3.BACK, foot_flat)) * turn * bind[foot_k].basis
		rig.set_bone_global_pose(bones[foot_k], Transform3D(foot_rot, p[foot_k] / unit))
		var toe_name := "Bip001-%s-Toe0" % ("L" if side == "Left" else "R")
		if aux_bones.has(toe_name):
			var t_rel: Transform3D = bind[foot_k].affine_inverse() * aux_bind[toe_name]
			rig.set_bone_global_pose(aux_bones[toe_name], Transform3D(foot_rot, p[foot_k] / unit) * t_rel)

	_apply_finger_curl()
