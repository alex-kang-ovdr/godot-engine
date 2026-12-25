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
var wing_reskinned_verts := 0
var tail_repaired_verts := 0
var tail_arch_freed_verts := 0
var tail_planted_bones := 0
var tail_reskinned_verts := 0
var tail_root_tex_thickened := false
var bang_planted_bones := 0
var bang_reskinned_verts := 0
var bang_card_groups := 0
var side_planted_bones := 0
var side_reskinned_verts := 0
var side_cleared_temple_verts := 0
var tie_planted_bones := 0
var tie_reskinned_verts := 0
var flap_planted_bones := 0
var flap_reskinned_verts := 0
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
var _model_root: Node = null
var _role_name := ""
var _wing_specs: Array[Dictionary] = []
var _hair_rig_meta: Dictionary = {}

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
			var orig_name := bm.resource_name
			var low := orig_name.to_lower()
			if "hair" in low or "hr_01" in low or "tail" in low:
				if bm.albedo_texture != null:
					var hair_tex: Texture2D = bm.albedo_texture
					if role == "eve" and "tail" in low:
						hair_tex = _thicken_ponytail_root_texture(bm.albedo_texture)
					var opaque_mat := StandardMaterial3D.new()
					opaque_mat.resource_name = orig_name
					opaque_mat.albedo_texture = hair_tex
					opaque_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
					opaque_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
					opaque_mat.alpha_scissor_threshold = 0.40
					opaque_mat.roughness = 0.44
					opaque_mat.metallic = 0.0

					var is_wisp_only: bool = "hair_new2" in low
					var is_bangs: bool = "bangs" in low
					var wisp_mat := ShaderMaterial.new()
					wisp_mat.resource_name = orig_name
					wisp_mat.shader = HairWispShader
					wisp_mat.set_shader_parameter("albedo_tex", hair_tex)
					wisp_mat.set_shader_parameter("backlight_col", backlight)
					wisp_mat.set_shader_parameter("is_wisp_only", 1.0 if is_wisp_only else 0.0)
					wisp_mat.set_shader_parameter("wisp_opacity", float(hair_mat_params.wisp_opacity))
					wisp_mat.set_shader_parameter("wisp_softness", float(hair_mat_params.wisp_softness))
					wisp_mat.set_shader_parameter("wisp_u_cutoff", float(hair_mat_params.wisp_u_cutoff))
					wisp_mat.set_shader_parameter("rim_translucency", float(hair_mat_params.rim_translucency))
					wisp_mat.set_shader_parameter("core_cutoff", float(hair_mat_params.core_cutoff))
					if is_bangs:
						var bangs_mat := ShaderMaterial.new()
						bangs_mat.resource_name = orig_name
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
						core_mat.resource_name = orig_name
						core_mat.shader = HairCoreShader
						core_mat.set_shader_parameter("albedo_tex", hair_tex)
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
				lash_mat.resource_name = orig_name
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

func _thicken_ponytail_root_texture(tex: Texture2D) -> Texture2D:
	tail_root_tex_thickened = false
	if tex == null:
		return tex
	var img := tex.get_image()
	if img == null:
		return tex
	img = img.duplicate() as Image
	if img.is_compressed():
		if img.decompress() != OK:
			return tex
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	if w < 16 or h < 16:
		return tex
	# Both EVE_Hair_1_RGBA atlas rows place hair roots at the bottom edge of each row:
	# upper row V in [0.40, 0.50] (ref [0.34, 0.40]), lower row V in [0.89, 1.00] (ref [0.83, 0.89]).
	for band in [
		[0.40, 0.50, 0.34, 0.40],
		[0.89, 1.00, 0.83, 0.89],
	]:
		var y_start := clampi(int(roundf(float(band[0]) * float(h))), 0, h - 1)
		var y_end := clampi(int(roundf(float(band[1]) * float(h))), y_start + 1, h)
		var y_ref_lo := clampi(int(roundf(float(band[2]) * float(h))), 0, h - 1)
		var y_ref_hi := clampi(int(roundf(float(band[3]) * float(h))), y_ref_lo + 1, h)
		var ref_r := PackedFloat32Array()
		var ref_g := PackedFloat32Array()
		var ref_b := PackedFloat32Array()
		var ref_a := PackedFloat32Array()
		ref_r.resize(w); ref_g.resize(w); ref_b.resize(w); ref_a.resize(w)
		var ref_rows := float(maxi(1, y_ref_hi - y_ref_lo))
		for x in w:
			var sum_r := 0.0; var sum_g := 0.0; var sum_b := 0.0; var sum_w := 0.0
			var sum_a := 0.0; var max_a := 0.0
			for ry in range(y_ref_lo, y_ref_hi):
				var rc := img.get_pixel(x, ry)
				if rc.a > 0.01:
					sum_r += rc.r * rc.a
					sum_g += rc.g * rc.a
					sum_b += rc.b * rc.a
					sum_w += rc.a
				sum_a += rc.a
				if rc.a > max_a:
					max_a = rc.a
			if sum_w > 0.001:
				ref_r[x] = sum_r / sum_w
				ref_g[x] = sum_g / sum_w
				ref_b[x] = sum_b / sum_w
			else:
				ref_r[x] = 0.08; ref_g[x] = 0.05; ref_b[x] = 0.04
			ref_a[x] = maxf(sum_a / ref_rows, max_a * 0.85)
		var span := maxf(1.0, float(y_end - 1 - y_start))
		for y in range(y_start, y_end):
			var t_root := clampf(float(y - y_start) / span, 0.0, 1.0)
			var s := t_root * t_root * (3.0 - 2.0 * t_root)
			var darken := lerpf(1.0, 0.82, s)
			var exp_p := lerpf(0.85, 0.42, s)
			var mul_a := lerpf(1.0, 1.48, s)
			var ref_k := lerpf(0.35, 1.0, s)
			for x in w:
				var cur := img.get_pixel(x, y)
				var ra := ref_a[x]
				if ra <= 0.04 and cur.a <= 0.02:
					continue
				var rgb := Color(
					lerpf(cur.r, ref_r[x], s * 0.65) * darken,
					lerpf(cur.g, ref_g[x], s * 0.65) * darken,
					lerpf(cur.b, ref_b[x], s * 0.65) * darken,
					1.0
				)
				var base_a := maxf(cur.a, ra * ref_k)
				var boosted_a := clampf(pow(clampf(base_a, 0.0, 1.0), exp_p) * mul_a, cur.a, 1.0)
				img.set_pixel(x, y, Color(rgb.r, rgb.g, rgb.b, boosted_a))
	img.generate_mipmaps()
	tail_root_tex_thickened = true
	print("TAIL_ROOT_TEX_THICKENED size=", w, "x", h)
	return ImageTexture.create_from_image(img)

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
	_model_root = model
	_role_name = role
	var rigs := model.find_children("*", "Skeleton3D", true, false)
	if rigs.is_empty():
		model.queue_free()
		_model_root = null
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
		var wing_specs := _plant_eve_arm_wing_bones(model)
		var front_cloth_specs := _plant_eve_necktie_and_flaps(model)
		var tail_tips := _repair_and_densify_eve_ponytail(model)
		var hair_rig_meta := _replant_eve_bangs_and_ear_wisps(model)
		hair_rig_meta["tail_tips"] = tail_tips
		hair_rig_meta["front_cloth"] = front_cloth_specs
		_wing_specs = wing_specs
		_hair_rig_meta = hair_rig_meta
		var face: MeshInstance3D = model.find_child("CH_P_EVE_Face_Jali3", true, false)
		var bangs_mesh: MeshInstance3D = model.find_child("CH_P_EVE_Hair_Seperate_001-1_Hair_V01", true, false)
		var head_idx: int = rig.find_bone("Bip001-Head")
		if face and head_idx >= 0:
			var ez := EzClothHair.new()
			ez.setup_eve(rig, head_idx, face, bangs_mesh, wing_specs, hair_rig_meta)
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

func load_from_template(src: Node3D) -> bool:
	if src == null or src._model_root == null:
		return false
	var dup_model: Node = src._model_root.duplicate(0)
	if dup_model == null:
		return false
	add_child(dup_model)
	_model_root = dup_model
	_role_name = src._role_name
	_wing_specs = src._wing_specs
	_hair_rig_meta = src._hair_rig_meta
	var rigs := dup_model.find_children("*", "Skeleton3D", true, false)
	if rigs.is_empty():
		dup_model.queue_free()
		_model_root = null
		return false
	rig = rigs[0]
	rig.reset_bone_poses()
	is_bip001 = src.is_bip001
	surfaces = src.surfaces
	hair_mat_params = src.hair_mat_params.duplicate()
	if _role_name == "eve":
		var face: MeshInstance3D = dup_model.find_child("CH_P_EVE_Face_Jali3", true, false)
		var bangs_mesh: MeshInstance3D = dup_model.find_child("CH_P_EVE_Hair_Seperate_001-1_Hair_V01", true, false)
		var head_idx: int = rig.find_bone("Bip001-Head")
		if face and head_idx >= 0:
			var ez := EzClothHair.new()
			ez.setup_eve(rig, head_idx, face, bangs_mesh, _wing_specs, _hair_rig_meta)
			hair = ez
			add_child(ez.debug_mesh)
	elif _role_name == "tachy":
		var face: MeshInstance3D = dup_model.find_child("CH_NPC_TachyNPC_Face_Jali2", true, false)
		var head_idx: int = rig.find_bone("Bip001-Head")
		if face and head_idx >= 0:
			var ez := EzClothHair.new()
			ez.setup_tachy(rig, head_idx, face)
			hair = ez
			add_child(ez.debug_mesh)
	if hair != null and src.hair != null and hair.has_method("copy_settings_from"):
		hair.copy_settings_from(src.hair)
	return _finalize_rig_bindings(_role_name)

func _wing_ribbon_basis(s_raw: Vector3, t_dir: Vector3) -> Basis:
	var t := t_dir.normalized()
	if t.is_zero_approx():
		t = Vector3.DOWN
	var n := s_raw.cross(t).normalized()
	if n.is_zero_approx():
		n = Vector3.BACK
	var s := t.cross(n).normalized()
	return Basis(s, t, n)

func _sample_wing_rows(pts: Array[Vector3], y_top: float, y_bot: float, row_cnt: int) -> Dictionary:
	var col_in: Array[Vector3] = []
	var col_mid: Array[Vector3] = []
	var col_out: Array[Vector3] = []
	for r in row_cnt:
		var yr := lerpf(y_top, y_bot, float(r) / float(row_cnt - 1))
		var band: Array[Vector3] = []
		for tol in [0.055, 0.095, 0.16, 0.30]:
			band.clear()
			for v in pts:
				if absf(v.y - yr) <= tol:
					band.append(v)
			if band.size() >= 6:
				break
		if band.is_empty():
			band = pts.duplicate()
		band.sort_custom(func(a: Vector3, b: Vector3) -> bool: return absf(a.x) < absf(b.x))
		var nb := band.size()
		var w_end := maxi(1, int(floorf(float(nb) * 0.10)))
		var p_in := Vector3.ZERO
		var p_out := Vector3.ZERO
		var p_mid := Vector3.ZERO
		for i in w_end:
			p_in += band[i]
			p_out += band[nb - 1 - i]
		p_in /= float(w_end)
		p_out /= float(w_end)
		var mid_lo := maxi(0, nb / 2 - maxi(1, w_end / 2))
		var mid_hi := mini(nb, nb / 2 + maxi(1, w_end / 2) + 1)
		for i in range(mid_lo, mid_hi):
			p_mid += band[i]
		p_mid /= float(maxi(1, mid_hi - mid_lo))
		col_in.append(p_in)
		col_mid.append(p_mid)
		col_out.append(p_out)
	var s_in := col_in.duplicate()
	var s_mid := col_mid.duplicate()
	var s_out := col_out.duplicate()
	for r in range(1, row_cnt - 1):
		s_in[r] = (col_in[r - 1] + col_in[r] * 2.0 + col_in[r + 1]) * 0.25
		s_mid[r] = (col_mid[r - 1] + col_mid[r] * 2.0 + col_mid[r + 1]) * 0.25
		s_out[r] = (col_out[r - 1] + col_out[r] * 2.0 + col_out[r + 1]) * 0.25
	# Equalize spacing by arc length along midpoint 0.5*(in+out) so wing quad rows match quad_quality_stats().
	for _eq in 3:
		var cum: Array[float] = [0.0]
		var c_prev: Vector3 = 0.5 * (s_in[0] + s_out[0])
		for r in range(1, row_cnt):
			var c_cur: Vector3 = 0.5 * (s_in[r] + s_out[r])
			cum.append(cum[r - 1] + c_prev.distance_to(c_cur))
			c_prev = c_cur
		var total_l := maxf(1e-4, cum[-1])
		var eq_in: Array[Vector3] = []
		var eq_mid: Array[Vector3] = []
		var eq_out: Array[Vector3] = []
		for r in row_cnt:
			var ts := (float(r) / float(row_cnt - 1)) * total_l
			var seg := 0
			for k in range(1, row_cnt):
				if ts <= cum[k] or k == row_cnt - 1:
					seg = k - 1
					break
			var f := clampf((ts - cum[seg]) / maxf(1e-6, cum[seg + 1] - cum[seg]), 0.0, 1.0)
			eq_in.append(s_in[seg].lerp(s_in[seg + 1], f))
			eq_mid.append(s_mid[seg].lerp(s_mid[seg + 1], f))
			eq_out.append(s_out[seg].lerp(s_out[seg + 1], f))
		s_in = eq_in
		s_mid = eq_mid
		s_out = eq_out
	return {"in": s_in, "mid": s_mid, "out": s_out}

func _plant_eve_arm_wing_bones(model: Node) -> Array[Dictionary]:
	wing_reskinned_verts = 0
	var out_specs: Array[Dictionary] = []
	var body_mesh: MeshInstance3D = null
	var plastic_surf := -1
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if not mi or not mi.mesh or not mi.skin:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			if mat and "plastic" in mat.resource_name.to_lower():
				body_mesh = mi
				plastic_surf = s
				break
		if body_mesh:
			break
	if not body_mesh or plastic_surf < 0:
		return out_specs
	var l_anchor := rig.find_bone("Ab-L-UpperArm-Tw1")
	var r_anchor := rig.find_bone("Ab-R-UpperArm-Tw1")
	var l_cape01 := rig.find_bone("Ab_CapeL01")
	var r_cape01 := rig.find_bone("Ab_CapeR01")
	if l_anchor < 0 or r_anchor < 0 or l_cape01 < 0 or r_cape01 < 0:
		return out_specs

	var old_mesh := body_mesh.mesh
	var old_skin := body_mesh.skin
	var bind_cnt := old_skin.get_bind_count()
	if bind_cnt <= 0:
		return out_specs
	var use_named_binds := str(old_skin.get_bind_name(0)) != ""
	var new_skin := Skin.new()
	var cape_l_binds := {}
	var cape_r_binds := {}
	for bi in bind_cnt:
		var bname := str(old_skin.get_bind_name(bi))
		var bpose := old_skin.get_bind_pose(bi)
		var bidx := old_skin.get_bind_bone(bi)
		if use_named_binds:
			new_skin.add_named_bind(bname, bpose)
		else:
			new_skin.add_bind(bidx, bpose)
		var eff_name := bname if bname != "" else (rig.get_bone_name(bidx) if bidx >= 0 else "")
		if eff_name.begins_with("Ab_CapeL"):
			cape_l_binds[bi] = true
		elif eff_name.begins_with("Ab_CapeR"):
			cape_r_binds[bi] = true
	if cape_l_binds.is_empty() or cape_r_binds.is_empty():
		return out_specs

	var arrays := old_mesh.surface_get_arrays(plastic_surf)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones_arr: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights_arr: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var vcnt := verts.size()
	if vcnt <= 0 or bones_arr.is_empty() or weights_arr.is_empty():
		return out_specs
	var stride := bones_arr.size() / vcnt
	if stride != 4 and stride != 8:
		return out_specs

	var side_pts := {"L": [] as Array[Vector3], "R": [] as Array[Vector3]}
	var side_min_y := {"L": INF, "R": INF}
	for vi in vcnt:
		var wl := 0.0
		var wr := 0.0
		var base := vi * stride
		for k in stride:
			var w := weights_arr[base + k]
			if w <= 0.001:
				continue
			var bi := bones_arr[base + k]
			if cape_l_binds.has(bi):
				wl += w
			elif cape_r_binds.has(bi):
				wr += w
		if wl + wr > 0.001:
			var sk := "L" if wl >= wr else "R"
			(side_pts[sk] as Array[Vector3]).append(verts[vi])
			side_min_y[sk] = minf(float(side_min_y[sk]), verts[vi].y)

	var spec_by_side := {}
	var side_defs := [
		{"side": "L", "anchor": l_anchor, "cape01": l_cape01},
		{"side": "R", "anchor": r_anchor, "cape01": r_cape01},
	]
	for sd in side_defs:
		var sk: String = str(sd.side)
		var pts: Array[Vector3] = side_pts[sk]
		if pts.size() < 24:
			return out_specs
		var anchor_idx: int = int(sd.anchor)
		var y_top: float = rig.get_bone_global_rest(int(sd.cape01)).origin.y
		var y_bot: float = float(side_min_y[sk]) + 0.024
		var rows_data := _sample_wing_rows(pts, y_top, y_bot, 8)
		var col_in: Array[Vector3] = rows_data["in"]
		var col_mid: Array[Vector3] = rows_data["mid"]
		var col_out: Array[Vector3] = rows_data["out"]

		var in_pts: Array[Vector3] = []
		var out_pts: Array[Vector3] = []
		for r in 8:
			in_pts.append(col_in[r].lerp(col_mid[r], 0.56))
			out_pts.append(col_mid[r].lerp(col_out[r], 0.44))

		var in_ids: Array[int] = []
		var out_ids: Array[int] = []
		var in_binds: Array[int] = []
		var out_binds: Array[int] = []
		for chain_def in [
			{"tag": "In", "pts": in_pts, "ids": in_ids, "binds": in_binds},
			{"tag": "Out", "pts": out_pts, "ids": out_ids, "binds": out_binds},
		]:
			var cpts: Array[Vector3] = chain_def.pts
			var cids: Array[int] = chain_def.ids
			var cbinds: Array[int] = chain_def.binds
			var prev_id := anchor_idx
			for k in 7:
				var bname := "EzWing_%s_%s_%02d" % [sk, str(chain_def.tag), k + 1]
				var basis := _wing_ribbon_basis(col_out[k] - col_in[k], cpts[k + 1] - cpts[k])
				var g_rest := Transform3D(basis, cpts[k])
				var l_rest := rig.get_bone_global_rest(prev_id).affine_inverse() * g_rest
				var new_id := rig.get_bone_count()
				rig.add_bone(bname)
				rig.set_bone_parent(new_id, prev_id)
				rig.set_bone_rest(new_id, l_rest)
				rig.reset_bone_pose(new_id)
				if use_named_binds:
					new_skin.add_named_bind(bname, g_rest.affine_inverse())
				else:
					new_skin.add_bind(new_id, g_rest.affine_inverse())
				cbinds.append(new_skin.get_bind_count() - 1)
				cids.append(new_id)
				prev_id = new_id

		var spec := {
			"side": sk,
			"anchor_bone": anchor_idx,
			"in_bones": in_ids,
			"out_bones": out_ids,
			"in_binds": in_binds,
			"out_binds": out_binds,
			"col_in": col_in,
			"col_mid": col_mid,
			"col_out": col_out,
		}
		spec_by_side[sk] = spec
		out_specs.append(spec)

	var new_bones := bones_arr.duplicate()
	var new_weights := weights_arr.duplicate()
	for vi in vcnt:
		var base := vi * stride
		var wl := 0.0
		var wr := 0.0
		var w_map: Dictionary = {}
		for k in stride:
			var w := weights_arr[base + k]
			if w <= 0.0:
				continue
			var bi := bones_arr[base + k]
			if cape_l_binds.has(bi):
				wl += w
			elif cape_r_binds.has(bi):
				wr += w
			else:
				w_map[bi] = float(w_map.get(bi, 0.0)) + w
		var w_cape := wl + wr
		if w_cape <= 0.0005:
			continue
		var sk := "L" if wl >= wr else "R"
		var spec: Dictionary = spec_by_side[sk]
		var col_in: Array[Vector3] = spec.col_in
		var col_mid: Array[Vector3] = spec.col_mid
		var col_out: Array[Vector3] = spec.col_out
		var in_binds: Array[int] = spec.in_binds
		var out_binds: Array[int] = spec.out_binds
		var v := verts[vi]

		var best_d2 := INF
		var best_rf := 0.0
		for seg_k in 7:
			var a := col_mid[seg_k]
			var b := col_mid[seg_k + 1]
			var ab := b - a
			var t := clampf((v - a).dot(ab) / maxf(1e-6, ab.length_squared()), 0.0, 1.0)
			var cp := a + ab * t
			var d2 := v.distance_squared_to(cp)
			if d2 < best_d2:
				best_d2 = d2
				best_rf = float(seg_k) + t
		var rf_sample := clampf(best_rf, 0.0, 7.0)
		var rs0 := clampi(int(floorf(rf_sample)), 0, 6)
		var rs_f := rf_sample - float(rs0)
		var p_in_v := col_in[rs0].lerp(col_in[rs0 + 1], rs_f)
		var p_out_v := col_out[rs0].lerp(col_out[rs0 + 1], rs_f)
		var span := p_out_v - p_in_v
		var v_across := clampf((v - p_in_v).dot(span) / maxf(1e-5, span.length_squared()), 0.0, 1.0)
		var w_out := clampf((v_across - 0.18) / 0.64, 0.0, 1.0)
		w_out = w_out * w_out * (3.0 - 2.0 * w_out)
		var w_in := 1.0 - w_out

		var row_f := clampf(best_rf, 0.0, 6.0)
		var k0 := clampi(int(floorf(row_f)), 0, 6)
		var k1 := mini(k0 + 1, 6)
		var frac := clampf(row_f - float(k0), 0.0, 1.0)
		for cand in [
			[in_binds[k0], w_cape * w_in * (1.0 - frac)],
			[in_binds[k1], w_cape * w_in * frac],
			[out_binds[k0], w_cape * w_out * (1.0 - frac)],
			[out_binds[k1], w_cape * w_out * frac],
		]:
			var cw := float(cand[1])
			if cw > 0.0001:
				var cbi := int(cand[0])
				w_map[cbi] = float(w_map.get(cbi, 0.0)) + cw

		var pairs: Array[Vector2] = []
		for bi_k in w_map:
			pairs.append(Vector2(float(bi_k), float(w_map[bi_k])))
		pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y > b.y)
		var keep := mini(stride, pairs.size())
		var w_sum := 0.0
		for k in keep:
			w_sum += pairs[k].y
		if w_sum <= 1e-6:
			continue
		for k in stride:
			if k < keep:
				new_bones[base + k] = int(pairs[k].x)
				new_weights[base + k] = pairs[k].y / w_sum
			else:
				new_bones[base + k] = 0
				new_weights[base + k] = 0.0
		wing_reskinned_verts += 1

	var custom_mask: int = 0xFFF << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	var rebuilt := ArrayMesh.new()
	for s in old_mesh.get_surface_count():
		var sa: Array = old_mesh.surface_get_arrays(s)
		var s_fmt: int = int(old_mesh.surface_get_format(s))
		var s_flags: int = s_fmt & (Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS | custom_mask)
		if s == plastic_surf:
			sa[Mesh.ARRAY_BONES] = new_bones
			sa[Mesh.ARRAY_WEIGHTS] = new_weights
			if stride == 8:
				s_flags |= Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		rebuilt.add_surface_from_arrays(old_mesh.surface_get_primitive_type(s), sa, [], {}, s_flags)
		rebuilt.surface_set_material(s, old_mesh.surface_get_material(s))
		if old_mesh is ArrayMesh:
			var sname: String = (old_mesh as ArrayMesh).surface_get_name(s)
			if sname != "":
				rebuilt.surface_set_name(s, sname)
	body_mesh.mesh = rebuilt
	body_mesh.skin = new_skin
	print("WING_RIG planted=28 reskinned_verts=", wing_reskinned_verts, " stride=", stride, " named_binds=", use_named_binds)
	return out_specs

func _sample_front_cloth_chain(pts: Array[Vector3], y_top: float, y_bot: float, row_cnt: int, half_w: float, tol_start: float, z_max_bias: float) -> Dictionary:
	var centers: Array[Vector3] = []
	for r in row_cnt:
		var yr := lerpf(y_top, y_bot, float(r) / float(row_cnt - 1))
		var band: Array[Vector3] = []
		for tol in [tol_start, tol_start * 1.7, 0.085, 0.25]:
			band.clear()
			for v in pts:
				if absf(v.y - yr) <= tol:
					band.append(v)
			if band.size() >= 3:
				break
		if band.is_empty():
			band = pts.duplicate()
		var sum_p := Vector3.ZERO
		var max_z := -INF
		for v in band:
			sum_p += v
			max_z = maxf(max_z, v.z)
		var mean_p := sum_p / float(band.size())
		mean_p.z = lerpf(mean_p.z, max_z, z_max_bias)
		centers.append(mean_p)
	var smoothed := centers.duplicate()
	for r in range(1, row_cnt - 1):
		smoothed[r] = (centers[r - 1] + centers[r] * 2.0 + centers[r + 1]) * 0.25
	for _eq in 3:
		var cum: Array[float] = [0.0]
		for r in range(1, row_cnt):
			cum.append(cum[r - 1] + smoothed[r - 1].distance_to(smoothed[r]))
		var total_l := maxf(1e-4, cum[-1])
		var eq: Array[Vector3] = []
		for r in row_cnt:
			var ts := (float(r) / float(row_cnt - 1)) * total_l
			var seg := 0
			for k in range(1, row_cnt):
				if ts <= cum[k] or k == row_cnt - 1:
					seg = k - 1
					break
			var f := clampf((ts - cum[seg]) / maxf(1e-6, cum[seg + 1] - cum[seg]), 0.0, 1.0)
			eq.append(smoothed[seg].lerp(smoothed[seg + 1], f))
		smoothed = eq
	var left_pts: Array[Vector3] = []
	var right_pts: Array[Vector3] = []
	for r in row_cnt:
		var t_dir: Vector3 = (smoothed[mini(r + 1, row_cnt - 1)] - smoothed[maxi(r - 1, 0)]).normalized()
		if t_dir.is_zero_approx():
			t_dir = Vector3.DOWN
		var lat: Vector3 = t_dir.cross(Vector3.BACK).normalized()
		if lat.is_zero_approx():
			lat = Vector3.RIGHT
		if lat.x < 0.0:
			lat = -lat
		left_pts.append(smoothed[r] - lat * half_w)
		right_pts.append(smoothed[r] + lat * half_w)
	return {"centers": smoothed, "left": left_pts, "right": right_pts}

func _project_polyline_rf(v: Vector3, pts: Array[Vector3]) -> float:
	var best_d2 := INF
	var best_rf := 0.0
	for seg_k in range(pts.size() - 1):
		var a := pts[seg_k]
		var b := pts[seg_k + 1]
		var ab := b - a
		var t := clampf((v - a).dot(ab) / maxf(1e-6, ab.length_squared()), 0.0, 1.0)
		var cp := a + ab * t
		var d2 := v.distance_squared_to(cp)
		if d2 < best_d2:
			best_d2 = d2
			best_rf = float(seg_k) + t
	return clampf(best_rf, 0.0, float(pts.size() - 1))

func _plant_eve_necktie_and_flaps(model: Node) -> Dictionary:
	tie_planted_bones = 0
	tie_reskinned_verts = 0
	flap_planted_bones = 0
	flap_reskinned_verts = 0
	var out := {}
	var body_mesh: MeshInstance3D = null
	var suit_surf := -1
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if not mi or not mi.mesh or not mi.skin:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			if mat and "09_suit" in mat.resource_name.to_lower():
				body_mesh = mi
				suit_surf = s
				break
		if body_mesh:
			break
	if not body_mesh or suit_surf < 0:
		return out
	var spine2 := rig.find_bone("Bip001-Spine2")
	var spine1 := rig.find_bone("Bip001-Spine1")
	var spine0 := rig.find_bone("Bip001-Spine")
	var pelvis := rig.find_bone("Bip001-Pelvis")
	if spine2 < 0 or spine1 < 0 or spine0 < 0 or pelvis < 0:
		return out

	var old_mesh := body_mesh.mesh
	var old_skin := body_mesh.skin
	var bind_cnt := old_skin.get_bind_count()
	if bind_cnt <= 0:
		return out
	var use_named_binds := str(old_skin.get_bind_name(0)) != ""
	var new_skin := Skin.new()
	var neckacc_binds := {}
	var spine2_bind := -1
	for bi in bind_cnt:
		var bname := str(old_skin.get_bind_name(bi))
		var bpose := old_skin.get_bind_pose(bi)
		var bidx := old_skin.get_bind_bone(bi)
		if use_named_binds:
			new_skin.add_named_bind(bname, bpose)
		else:
			new_skin.add_bind(bidx, bpose)
		var eff_name := bname if bname != "" else (rig.get_bone_name(bidx) if bidx >= 0 else "")
		if eff_name.begins_with("Ab_NeckAcc"):
			neckacc_binds[bi] = true
		elif eff_name == "Bip001-Spine2":
			spine2_bind = bi
	if neckacc_binds.is_empty():
		return out

	var arrays := old_mesh.surface_get_arrays(suit_surf)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var bones_arr: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights_arr: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var vcnt := verts.size()
	if vcnt <= 0 or bones_arr.is_empty() or weights_arr.is_empty() or indices.is_empty():
		return out
	var stride := bones_arr.size() / vcnt
	if stride != 4 and stride != 8:
		return out

	var new_bones := bones_arr.duplicate()
	var new_weights := weights_arr.duplicate()
	var comps := _build_connected_components(vcnt, indices)

	var body_comp: Array[int] = []
	var has_na := PackedByteArray()
	has_na.resize(vcnt)
	var tie_hang_pts: Array[Vector3] = []
	for vi in vcnt:
		var base := vi * stride
		var w_na := 0.0
		for k in stride:
			var w := weights_arr[base + k]
			if w > 0.001 and neckacc_binds.has(bones_arr[base + k]):
				w_na += w
		if w_na > 0.001:
			has_na[vi] = 1
			if verts[vi].y <= 1.405:
				tie_hang_pts.append(verts[vi])

	var best_body_sz := 0
	var flap_side_verts := {"L": [] as Array[int], "R": [] as Array[int]}
	for r_key in comps:
		var cv: Array[int] = comps[r_key]
		var min_y := INF; var max_y := -INF; var min_z := INF; var max_z := -INF
		var sum_x := 0.0
		var comp_has_na := false
		for vi in cv:
			var v := verts[vi]
			min_y = minf(min_y, v.y); max_y = maxf(max_y, v.y)
			min_z = minf(min_z, v.z); max_z = maxf(max_z, v.z)
			sum_x += v.x
			if has_na[vi] != 0:
				comp_has_na = true
		if cv.size() > 2000 and min_y > 0.7 and max_y > 1.35 and cv.size() > best_body_sz:
			best_body_sz = cv.size()
			body_comp = cv
		if (not comp_has_na) and cv.size() >= 40 and cv.size() <= 1200 and min_y >= 0.97 and min_y <= 1.04 and max_y >= 1.34 and max_y <= 1.46 and min_z >= 0.02 and max_z >= 0.12:
			var sk := "L" if (sum_x / float(cv.size())) >= 0.0 else "R"
			(flap_side_verts[sk] as Array[int]).append_array(cv)

	# Part A: Necktie 4-bone chain (EzTie_01..04) parented to Bip001-Spine2
	var tie_spec := {}
	if tie_hang_pts.size() >= 20:
		var t_grid := _sample_front_cloth_chain(tie_hang_pts, 1.395, 1.158, 5, 0.018, 0.024, 0.0)
		var tie_pts: Array[Vector3] = t_grid.centers
		var tie_l: Array[Vector3] = t_grid.left
		var tie_r: Array[Vector3] = t_grid.right
		var tie_bones: Array[int] = []
		var tie_binds: Array[int] = []
		var prev_id := spine2
		for k in 4:
			var bname := "EzTie_%02d" % (k + 1)
			var basis := _wing_ribbon_basis(tie_r[k] - tie_l[k], tie_pts[k + 1] - tie_pts[k])
			var g_rest := Transform3D(basis, tie_pts[k])
			var l_rest := rig.get_bone_global_rest(prev_id).affine_inverse() * g_rest
			var new_id := rig.get_bone_count()
			rig.add_bone(bname)
			rig.set_bone_parent(new_id, prev_id)
			rig.set_bone_rest(new_id, l_rest)
			rig.reset_bone_pose(new_id)
			if use_named_binds:
				new_skin.add_named_bind(bname, g_rest.affine_inverse())
			else:
				new_skin.add_bind(new_id, g_rest.affine_inverse())
			tie_binds.append(new_skin.get_bind_count() - 1)
			tie_bones.append(new_id)
			prev_id = new_id
		tie_planted_bones = tie_bones.size()

		var tie_allow_back: Array[float] = []
		for r in 5:
			var body_z := -INF
			for bi in body_comp:
				var bp := verts[bi]
				if absf(bp.x) < 0.035 and absf(bp.y - tie_pts[r].y) < 0.025 and bp.z > body_z:
					body_z = bp.z
			if body_z < -1.0:
				body_z = 0.112
			tie_allow_back.append(clampf(tie_pts[r].z - (body_z + 0.008), 0.003, 0.050))

		for vi in vcnt:
			if has_na[vi] == 0:
				continue
			var base := vi * stride
			var w_na := 0.0
			var w_map: Dictionary = {}
			for k in stride:
				var w := weights_arr[base + k]
				if w <= 0.0:
					continue
				var bi := bones_arr[base + k]
				if neckacc_binds.has(bi):
					w_na += w
				else:
					w_map[bi] = float(w_map.get(bi, 0.0)) + w
			if w_na <= 0.0005:
				continue
			var v := verts[vi]
			var t_free := clampf((1.408 - v.y) / (1.408 - 1.385), 0.0, 1.0)
			t_free = t_free * t_free * (3.0 - 2.0 * t_free)
			var w_rigid := w_na * (1.0 - t_free)
			var w_hang := w_na * t_free
			if w_rigid > 0.0001 and spine2_bind >= 0:
				w_map[spine2_bind] = float(w_map.get(spine2_bind, 0.0)) + w_rigid
			if w_hang > 0.0001:
				var rf := _project_polyline_rf(v, tie_pts)
				var row_f := clampf(rf, 0.0, 3.0)
				var k0 := clampi(int(floorf(row_f)), 0, 3)
				var k1 := mini(k0 + 1, 3)
				var frac := clampf(row_f - float(k0), 0.0, 1.0)
				w_map[tie_binds[k0]] = float(w_map.get(tie_binds[k0], 0.0)) + w_hang * (1.0 - frac)
				w_map[tie_binds[k1]] = float(w_map.get(tie_binds[k1], 0.0)) + w_hang * frac
			var pairs: Array[Vector2] = []
			for bi_k in w_map:
				pairs.append(Vector2(float(bi_k), float(w_map[bi_k])))
			pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y > b.y)
			var keep := mini(stride, pairs.size())
			var w_sum := 0.0
			for k in keep:
				w_sum += pairs[k].y
			if w_sum <= 1e-6:
				continue
			for k in stride:
				if k < keep:
					new_bones[base + k] = int(pairs[k].x)
					new_weights[base + k] = pairs[k].y / w_sum
				else:
					new_bones[base + k] = 0
					new_weights[base + k] = 0.0
			tie_reskinned_verts += 1

		tie_spec = {
			"name": "EzTie_",
			"side": "C",
			"bones": tie_bones,
			"left_pts": tie_l,
			"right_pts": tie_r,
			"row_anchors": [spine2, spine2, spine2, spine2, spine2],
			"allow_back": tie_allow_back,
			"max_fwd": 0.26,
		}

	# Part B: Two-layer front cloth flaps below necktie (EzFlap_L_01..04 outer, EzFlap_R_01..04 under)
	var flap_specs: Array[Dictionary] = []
	for sk in ["L", "R"]:
		var fvs: Array[int] = flap_side_verts[sk]
		if fvs.size() < 40:
			continue
		var hem_pts: Array[Vector3] = []
		for vi in fvs:
			if verts[vi].y <= 1.24:
				hem_pts.append(verts[vi])
		if hem_pts.size() < 12:
			continue
		var f_grid := _sample_front_cloth_chain(hem_pts, 1.215, 1.008, 5, 0.015, 0.026, 0.4)
		var f_pts: Array[Vector3] = f_grid.centers
		var f_l: Array[Vector3] = f_grid.left
		var f_r: Array[Vector3] = f_grid.right
		var f_bones: Array[int] = []
		var f_binds: Array[int] = []
		var prev_f := spine0
		for k in 4:
			var bname := "EzFlap_%s_%02d" % [sk, k + 1]
			var basis := _wing_ribbon_basis(f_r[k] - f_l[k], f_pts[k + 1] - f_pts[k])
			var g_rest := Transform3D(basis, f_pts[k])
			var l_rest := rig.get_bone_global_rest(prev_f).affine_inverse() * g_rest
			var new_id := rig.get_bone_count()
			rig.add_bone(bname)
			rig.set_bone_parent(new_id, prev_f)
			rig.set_bone_rest(new_id, l_rest)
			rig.reset_bone_pose(new_id)
			if use_named_binds:
				new_skin.add_named_bind(bname, g_rest.affine_inverse())
			else:
				new_skin.add_bind(new_id, g_rest.affine_inverse())
			f_binds.append(new_skin.get_bind_count() - 1)
			f_bones.append(new_id)
			prev_f = new_id
		flap_planted_bones += f_bones.size()

		for vi in fvs:
			var v := verts[vi]
			if v.y >= 1.245:
				continue
			var t_free := clampf((1.240 - v.y) / (1.240 - 1.145), 0.0, 1.0)
			t_free = t_free * t_free * (3.0 - 2.0 * t_free)
			if t_free <= 0.0005:
				continue
			var base := vi * stride
			var w_map: Dictionary = {}
			var keep_scale := 1.0 - t_free
			for k in stride:
				var w := weights_arr[base + k]
				if w > 0.0 and keep_scale > 0.0001:
					var bi := bones_arr[base + k]
					w_map[bi] = float(w_map.get(bi, 0.0)) + w * keep_scale
			var rf := _project_polyline_rf(v, f_pts)
			var row_f := clampf(rf, 0.0, 3.0)
			var k0 := clampi(int(floorf(row_f)), 0, 3)
			var k1 := mini(k0 + 1, 3)
			var frac := clampf(row_f - float(k0), 0.0, 1.0)
			w_map[f_binds[k0]] = float(w_map.get(f_binds[k0], 0.0)) + t_free * (1.0 - frac)
			w_map[f_binds[k1]] = float(w_map.get(f_binds[k1], 0.0)) + t_free * frac
			var pairs: Array[Vector2] = []
			for bi_k in w_map:
				pairs.append(Vector2(float(bi_k), float(w_map[bi_k])))
			pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y > b.y)
			var keep := mini(stride, pairs.size())
			var w_sum := 0.0
			for k in keep:
				w_sum += pairs[k].y
			if w_sum <= 1e-6:
				continue
			for k in stride:
				if k < keep:
					new_bones[base + k] = int(pairs[k].x)
					new_weights[base + k] = pairs[k].y / w_sum
				else:
					new_bones[base + k] = 0
					new_weights[base + k] = 0.0
			flap_reskinned_verts += 1

		var is_outer: bool = (str(sk) == "L")
		flap_specs.append({
			"name": "EzFlap_" + sk + "_",
			"side": sk,
			"bones": f_bones,
			"left_pts": f_l,
			"right_pts": f_r,
			"row_anchors": [spine1, spine0, spine0, pelvis, pelvis],
			"allow_back": [0.0, 0.0, 0.0, 0.0, 0.0] if is_outer else [0.0, 0.002, 0.003, 0.003, 0.003],
			"max_fwd": 0.036 if is_outer else 0.016,
		})

	if tie_planted_bones == 0 and flap_planted_bones == 0:
		return out
	var custom_mask: int = 0xFFF << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	var rebuilt := ArrayMesh.new()
	for s in old_mesh.get_surface_count():
		var sa: Array = old_mesh.surface_get_arrays(s)
		var s_fmt: int = int(old_mesh.surface_get_format(s))
		var s_flags: int = s_fmt & (Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS | custom_mask)
		if s == suit_surf:
			sa[Mesh.ARRAY_BONES] = new_bones
			sa[Mesh.ARRAY_WEIGHTS] = new_weights
			if stride == 8:
				s_flags |= Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		rebuilt.add_surface_from_arrays(old_mesh.surface_get_primitive_type(s), sa, [], {}, s_flags)
		rebuilt.surface_set_material(s, old_mesh.surface_get_material(s))
		if old_mesh is ArrayMesh:
			var sname: String = (old_mesh as ArrayMesh).surface_get_name(s)
			if sname != "":
				rebuilt.surface_set_name(s, sname)
	body_mesh.mesh = rebuilt
	body_mesh.skin = new_skin
	print("FRONT_CLOTH_RIG tie_bones=", tie_planted_bones, " tie_verts=", tie_reskinned_verts, " flap_bones=", flap_planted_bones, " flap_verts=", flap_reskinned_verts, " body_comp=", body_comp.size(), " flap_L=", (flap_side_verts["L"] as Array).size(), " flap_R=", (flap_side_verts["R"] as Array).size())
	return {"tie": tie_spec, "flaps": flap_specs}

func _build_connected_components(vcnt: int, indices: PackedInt32Array) -> Dictionary:
	var parent := PackedInt32Array()
	parent.resize(vcnt)
	for i in vcnt:
		parent[i] = i
	var tri_cnt := indices.size() / 3
	for ti in tri_cnt:
		var a := indices[ti * 3]
		var b := indices[ti * 3 + 1]
		var c := indices[ti * 3 + 2]
		var ra := a
		while parent[ra] != ra:
			parent[ra] = parent[parent[ra]]
			ra = parent[ra]
		var rb := b
		while parent[rb] != rb:
			parent[rb] = parent[parent[rb]]
			rb = parent[rb]
		if ra != rb:
			parent[rb] = ra
		var rc := c
		while parent[rc] != rc:
			parent[rc] = parent[parent[rc]]
			rc = parent[rc]
		if ra != rc:
			parent[rc] = ra
	var comps: Dictionary = {}
	for vi in vcnt:
		var r := vi
		while parent[r] != r:
			parent[r] = parent[parent[r]]
			r = parent[r]
		if not comps.has(r):
			comps[r] = [] as Array[int]
		(comps[r] as Array[int]).append(vi)
	return comps

func _repair_and_densify_eve_ponytail(model: Node) -> Dictionary:
	tail_repaired_verts = 0
	tail_arch_freed_verts = 0
	tail_planted_bones = 0
	tail_reskinned_verts = 0
	var tail_tip_overrides: Dictionary = {}
	var tail_mesh: MeshInstance3D = null
	var tail_surf := -1
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if not mi or not mi.mesh or not mi.skin:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			if mat:
				var mlow := mat.resource_name.to_lower()
				if "tail_typea" in mlow or "hr_01_tail" in mlow:
					tail_mesh = mi
					tail_surf = s
					break
		if tail_mesh:
			break
	if not tail_mesh or tail_surf < 0:
		return tail_tip_overrides
	var tie_bone := rig.find_bone("Ab-TL-HairB01")
	if tie_bone < 0:
		return tail_tip_overrides
	var tie_pos := rig.get_bone_global_rest(tie_bone).origin
	var old_mesh := tail_mesh.mesh
	var old_skin := tail_mesh.skin
	var bind_cnt := old_skin.get_bind_count()
	if bind_cnt <= 0:
		return tail_tip_overrides
	var use_named_binds := str(old_skin.get_bind_name(0)) != ""
	var new_skin := Skin.new()
	var bind_names: Array[String] = []
	bind_names.resize(bind_cnt)
	var b01_bind := -1
	var b09_bind := -1
	var chain_binds_by_prefix: Dictionary = {}
	var chain_pts_by_prefix: Dictionary = {}
	for bi in bind_cnt:
		var bname := str(old_skin.get_bind_name(bi))
		var bpose := old_skin.get_bind_pose(bi)
		var bidx := old_skin.get_bind_bone(bi)
		if use_named_binds:
			new_skin.add_named_bind(bname, bpose)
		else:
			new_skin.add_bind(bidx, bpose)
		var eff_name := bname if bname != "" else (rig.get_bone_name(bidx) if bidx >= 0 else "")
		bind_names[bi] = eff_name
		if eff_name == "Ab-TL-HairB01":
			b01_bind = bi
		elif eff_name == "Ab-TL-HairB09":
			b09_bind = bi
		if eff_name.begins_with("Ab-TL-HairB") and eff_name != "Ab-TL-HairB01":
			var list_b: Array = chain_binds_by_prefix.get("Ab-TL-HairB", [])
			list_b.append({"bi": bi, "name": eff_name, "pos": rig.get_bone_global_rest(rig.find_bone(eff_name)).origin})
			chain_binds_by_prefix["Ab-TL-HairB"] = list_b
		elif eff_name.begins_with("EzTail_") and eff_name.length() >= 12:
			var pref := eff_name.left(10)
			var list_e: Array = chain_binds_by_prefix.get(pref, [])
			var rb_idx := rig.find_bone(eff_name)
			if rb_idx >= 0:
				list_e.append({"bi": bi, "name": eff_name, "pos": rig.get_bone_global_rest(rb_idx).origin})
				chain_binds_by_prefix[pref] = list_e
	if b01_bind < 0 or b09_bind < 0:
		return tail_tip_overrides
	for pref in chain_binds_by_prefix.keys():
		var entries: Array = chain_binds_by_prefix[pref]
		entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a.name) < str(b.name))
		var b_ids: Array[int] = []
		var b_pts: Array[Vector3] = []
		for e in entries:
			b_ids.append(int(e.bi))
			b_pts.append(e.pos as Vector3)
		chain_binds_by_prefix[pref] = b_ids
		chain_pts_by_prefix[pref] = b_pts

	var arrays := old_mesh.surface_get_arrays(tail_surf)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones_arr: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights_arr: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var vcnt := verts.size()
	if vcnt <= 0 or bones_arr.is_empty() or weights_arr.is_empty() or indices.is_empty():
		return tail_tip_overrides
	var stride := bones_arr.size() / vcnt
	if stride != 4 and stride != 8:
		return tail_tip_overrides
	var new_bones := bones_arr.duplicate()
	var new_weights := weights_arr.duplicate()

	# A. Repair tip vertices erroneously skinned to rigid hair-tie anchor Ab-TL-HairB01.
	for vi in vcnt:
		if verts[vi].y >= 1.48:
			continue
		var base := vi * stride
		var has_bad := false
		for k in stride:
			if new_bones[base + k] == b01_bind and new_weights[base + k] > 0.0001:
				has_bad = true
				break
		if not has_bad:
			continue
		var w_map: Dictionary = {}
		for k in stride:
			var w := new_weights[base + k]
			if w <= 0.00001:
				continue
			var bi := new_bones[base + k]
			if bi == b01_bind:
				bi = b09_bind
			w_map[bi] = float(w_map.get(bi, 0.0)) + w
		var pairs: Array[Vector2] = []
		for bk in w_map:
			pairs.append(Vector2(float(bk), float(w_map[bk])))
		pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y > b.y)
		var keep := mini(stride, pairs.size())
		var wsum := 0.0
		for k in keep:
			wsum += pairs[k].y
		if wsum <= 1e-6:
			continue
		for k in stride:
			if k < keep:
				new_bones[base + k] = int(pairs[k].x)
				new_weights[base + k] = pairs[k].y / wsum
			else:
				new_bones[base + k] = 0
				new_weights[base + k] = 0.0
		tail_repaired_verts += 1

	# B. Union-Find connected components so every hair ribbon stays 100% intact.
	var comps := _build_connected_components(vcnt, indices)
	var cluster_verts := {
		"EzTail_10_": [] as Array[int],
		"EzTail_11_": [] as Array[int],
		"EzTail_12_": [] as Array[int],
		"EzTail_13_": [] as Array[int],
		"EzTail_14_": [] as Array[int],
	}
	var comp_meta: Array[Dictionary] = []
	for rk in comps:
		var comp: Array[int] = comps[rk]
		var ccnt: Dictionary = {}
		var min_y := INF
		var low_x := 0.0
		var low_z := 0.0
		var low_n := 0
		var all_x := 0.0
		var all_z := 0.0
		for vi in comp:
			var v := verts[vi]
			if v.y < min_y:
				min_y = v.y
			all_x += v.x
			all_z += v.z
			if v.y < 1.25:
				low_x += v.x
				low_z += v.z
				low_n += 1
			var base := vi * stride
			var best_w := -1.0
			var best_bi := -1
			for k in stride:
				var w := new_weights[base + k]
				if w > best_w:
					best_w = w
					best_bi = new_bones[base + k]
			if best_bi >= 0 and best_bi < bind_cnt:
				var bn: String = bind_names[best_bi]
				if bn != "Ab-TL-HairB01":
					var ck := "Ab-TL-HairB" if bn.begins_with("Ab-TL-HairB") else bn.left(10)
					ccnt[ck] = int(ccnt.get(ck, 0)) + 1
		var dom := "Ab-TL-HairB"
		var dom_n := -1
		for ck in ccnt:
			var cn := int(ccnt[ck])
			if cn > dom_n:
				dom_n = cn
				dom = str(ck)
		var lx := (low_x / float(low_n)) if low_n > 0 else (all_x / float(maxi(1, comp.size())))
		var lz := (low_z / float(low_n)) if low_n > 0 else (all_z / float(maxi(1, comp.size())))
		var tgt := ""
		if dom == "EzTail_02_" and min_y >= 0.55:
			tgt = "EzTail_10_"
		elif dom == "EzTail_04_" and min_y >= 0.45:
			tgt = "EzTail_11_"
		elif dom == "EzTail_06_" and lx >= -0.050:
			tgt = "EzTail_12_"
		elif dom == "EzTail_07_" and (lx <= -0.044 or lz <= -0.310):
			tgt = "EzTail_13_"
		elif dom == "EzTail_09_" and min_y < 0.95:
			tgt = "EzTail_14_"
		if tgt != "":
			(cluster_verts[tgt] as Array[int]).append_array(comp)
		comp_meta.append({"comp": comp, "prefix": tgt if tgt != "" else dom, "is_new": tgt != ""})

	# C. Plant 5 new 7-bone chains sampled by monotonic arch-to-tip arc order from hair clip.
	for prefix in ["EzTail_10_", "EzTail_11_", "EzTail_12_", "EzTail_13_", "EzTail_14_"]:
		var cverts: Array[int] = cluster_verts[prefix]
		if cverts.size() < 16:
			continue
		var scored: Array[Vector2] = []
		scored.resize(cverts.size())
		for si in cverts.size():
			var vi := cverts[si]
			var v := verts[vi]
			var d_tie := v.distance_to(tie_pos)
			var arc_s := d_tie if v.y > 1.48 else (0.35 + (1.48 - v.y))
			scored[si] = Vector2(arc_s, float(vi))
		scored.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
		var pts: Array[Vector3] = []
		var n_sc := scored.size()
		for k in 8:
			var f0 := float(k) / 8.0
			var i0 := clampi(int(floorf(f0 * float(n_sc))), 0, n_sc - 1)
			var i1 := clampi(int(floorf(float(k + 1) / 8.0 * float(n_sc))), i0 + 1, n_sc)
			if k == 0:
				i0 = 0
				i1 = clampi(int(floorf(0.08 * float(n_sc))), 1, n_sc)
			elif k == 7:
				i0 = maxi(0, n_sc - mini(12, n_sc))
				i1 = n_sc
			var sum_p := Vector3.ZERO
			var cnt_p := 0
			for si in range(i0, i1):
				var v := verts[int(scored[si].y)]
				if k == 0 and v.distance_to(tie_pos) < 0.032:
					continue
				sum_p += v
				cnt_p += 1
			if cnt_p == 0:
				for si in range(i0, i1):
					sum_p += verts[int(scored[si].y)]
					cnt_p += 1
			pts.append(sum_p / float(maxi(1, cnt_p)))
		var sm_pts := pts.duplicate()
		for k in range(1, 7):
			sm_pts[k] = (pts[k - 1] + pts[k] * 2.0 + pts[k + 1]) * 0.25
		pts = sm_pts

		var chain_binds: Array[int] = []
		var bone_pts: Array[Vector3] = []
		var prev_id := tie_bone
		for k in 7:
			var bname := "%s%02d" % [prefix, k + 1]
			var basis := _wing_ribbon_basis(Vector3.RIGHT, pts[k + 1] - pts[k])
			var g_rest := Transform3D(basis, pts[k])
			var l_rest := rig.get_bone_global_rest(prev_id).affine_inverse() * g_rest
			var new_id := rig.get_bone_count()
			rig.add_bone(bname)
			rig.set_bone_parent(new_id, prev_id)
			rig.set_bone_rest(new_id, l_rest)
			rig.reset_bone_pose(new_id)
			if use_named_binds:
				new_skin.add_named_bind(bname, g_rest.affine_inverse())
			else:
				new_skin.add_bind(new_id, g_rest.affine_inverse())
			chain_binds.append(new_skin.get_bind_count() - 1)
			bone_pts.append(pts[k])
			tail_planted_bones += 1
			prev_id = new_id
		chain_binds_by_prefix[prefix] = chain_binds
		chain_pts_by_prefix[prefix] = bone_pts
		tail_tip_overrides[prefix] = pts[7]

	# D. Free frozen upper-arch vertices across ALL 110 ponytail components (all 15 chains)
	#    by computing B01 rigid weight strictly from 3D distance to the metal hair clip,
	#    and compute exact tip_override for every chain so simMesh never overshoots.
	var tip_buckets: Dictionary = {}
	for cm in comp_meta:
		var comp: Array[int] = cm.comp
		var prefix: String = str(cm.prefix)
		var is_new: bool = bool(cm.is_new)
		if not chain_binds_by_prefix.has(prefix):
			prefix = "Ab-TL-HairB"
		var c_binds: Array[int] = chain_binds_by_prefix[prefix]
		var c_pts: Array[Vector3] = chain_pts_by_prefix[prefix]
		if c_binds.is_empty() or c_pts.is_empty():
			continue
		var tlist: Array = tip_buckets.get(prefix, [])
		tlist.append_array(comp)
		tip_buckets[prefix] = tlist
		var seg_max := maxi(0, c_pts.size() - 2)
		for vi in comp:
			var v := verts[vi]
			var d_tie := v.distance_to(tie_pos)
			var target_b01 := 1.0 if d_tie <= 0.028 else (0.0 if d_tie >= 0.070 else (1.0 - smoothstep(0.028, 0.070, d_tie)))
			var base := vi * stride
			var w_b01 := 0.0
			var w_other := 0.0
			for k in stride:
				var w := new_weights[base + k]
				if w <= 0.00001:
					continue
				if new_bones[base + k] == b01_bind:
					w_b01 += w
				else:
					w_other += w
			var freed := w_b01 > target_b01 + 0.005
			if not is_new and not freed:
				continue
			if freed:
				tail_arch_freed_verts += 1
			var w_rem := maxf(0.0, 1.0 - target_b01)
			var w_map: Dictionary = {}
			if target_b01 > 0.0001:
				w_map[b01_bind] = target_b01
			if w_rem > 0.0001:
				if not is_new and w_other > 0.05:
					var scale_other := w_rem / w_other
					for k in stride:
						var w := new_weights[base + k]
						var bi := new_bones[base + k]
						if w > 0.00001 and bi != b01_bind:
							w_map[bi] = float(w_map.get(bi, 0.0)) + w * scale_other
				else:
					var best_d2 := INF
					var best_rf := 0.0
					if c_pts.size() >= 2:
						for seg_k in range(c_pts.size() - 1):
							var a := c_pts[seg_k]
							var b := c_pts[seg_k + 1]
							var ab := b - a
							var t := clampf((v - a).dot(ab) / maxf(1e-6, ab.length_squared()), 0.0, 1.0)
							var d2 := v.distance_squared_to(a + ab * t)
							if d2 < best_d2:
								best_d2 = d2
								best_rf = float(seg_k) + t
					var rf := clampf(best_rf, 0.0, float(c_binds.size() - 1))
					var k0 := clampi(int(floorf(rf)), 0, c_binds.size() - 1)
					var k1 := mini(k0 + 1, c_binds.size() - 1)
					var frac := rf - float(k0)
					w_map[c_binds[k0]] = float(w_map.get(c_binds[k0], 0.0)) + w_rem * (1.0 - frac)
					if k1 != k0 and frac > 0.0001:
						w_map[c_binds[k1]] = float(w_map.get(c_binds[k1], 0.0)) + w_rem * frac
			var pairs: Array[Vector2] = []
			for bk in w_map:
				pairs.append(Vector2(float(bk), float(w_map[bk])))
			pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y > b.y)
			var keep := mini(stride, pairs.size())
			var wsum := 0.0
			for k in keep:
				wsum += pairs[k].y
			if wsum <= 1e-6:
				continue
			for k in stride:
				if k < keep:
					new_bones[base + k] = int(pairs[k].x)
					new_weights[base + k] = pairs[k].y / wsum
				else:
					new_bones[base + k] = 0
					new_weights[base + k] = 0.0
			if is_new:
				tail_reskinned_verts += 1

	for pref in tip_buckets:
		if tail_tip_overrides.has(pref):
			continue
		var v_ids: Array = tip_buckets[pref]
		if v_ids.is_empty():
			continue
		var low_pts: Array[Vector3] = []
		low_pts.resize(v_ids.size())
		for i in v_ids.size():
			low_pts[i] = verts[int(v_ids[i])]
		low_pts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.y < b.y)
		var take := mini(6, low_pts.size())
		var tip_avg := Vector3.ZERO
		for i in take:
			tip_avg += low_pts[i]
		tail_tip_overrides[pref] = tip_avg / float(take)

	var custom_mask: int = 0xFFF << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	var rebuilt := ArrayMesh.new()
	for s in old_mesh.get_surface_count():
		var sa: Array = old_mesh.surface_get_arrays(s)
		var s_fmt: int = int(old_mesh.surface_get_format(s))
		var s_flags: int = s_fmt & (Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS | custom_mask)
		if s == tail_surf:
			sa[Mesh.ARRAY_BONES] = new_bones
			sa[Mesh.ARRAY_WEIGHTS] = new_weights
			if stride == 8:
				s_flags |= Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		rebuilt.add_surface_from_arrays(old_mesh.surface_get_primitive_type(s), sa, [], {}, s_flags)
		rebuilt.surface_set_material(s, old_mesh.surface_get_material(s))
		if old_mesh is ArrayMesh:
			var sname: String = (old_mesh as ArrayMesh).surface_get_name(s)
			if sname != "":
				rebuilt.surface_set_name(s, sname)
	tail_mesh.mesh = rebuilt
	tail_mesh.skin = new_skin
	print("TAIL_RIG repaired=", tail_repaired_verts, " arch_freed=", tail_arch_freed_verts, " planted=", tail_planted_bones, " reskinned=", tail_reskinned_verts, " tips=", tail_tip_overrides.size())
	return tail_tip_overrides

func _replant_eve_bangs_and_ear_wisps(model: Node) -> Dictionary:
	bang_planted_bones = 0
	bang_reskinned_verts = 0
	bang_card_groups = 0
	side_planted_bones = 0
	side_reskinned_verts = 0
	side_cleared_temple_verts = 0
	var bang_specs: Array[Dictionary] = []
	var side_specs: Array[Dictionary] = []
	var hair_mesh: MeshInstance3D = model.find_child("CH_P_EVE_Hair_Seperate_001-1_Hair_V01", true, false)
	if not hair_mesh or not hair_mesh.mesh or not hair_mesh.skin:
		return {"bang_specs": bang_specs, "side_specs": side_specs}
	var head_idx := rig.find_bone("Bip001-Head")
	if head_idx < 0:
		return {"bang_specs": bang_specs, "side_specs": side_specs}
	var bang_surf := -1
	var side_surf := -1
	for s in hair_mesh.mesh.get_surface_count():
		var mat := hair_mesh.mesh.surface_get_material(s)
		if not mat:
			continue
		var mlow := mat.resource_name.to_lower()
		if "bangs" in mlow:
			bang_surf = s
		elif "typea" in mlow:
			side_surf = s
	if bang_surf < 0 or side_surf < 0:
		return {"bang_specs": bang_specs, "side_specs": side_specs}

	var old_mesh := hair_mesh.mesh
	var old_skin := hair_mesh.skin
	var bind_cnt := old_skin.get_bind_count()
	if bind_cnt <= 0:
		return {"bang_specs": bang_specs, "side_specs": side_specs}
	var use_named_binds := str(old_skin.get_bind_name(0)) != ""
	var new_skin := Skin.new()
	var head_bind := -1
	var old_side_binds := {}
	for bi in bind_cnt:
		var bname := str(old_skin.get_bind_name(bi))
		var bpose := old_skin.get_bind_pose(bi)
		var bidx := old_skin.get_bind_bone(bi)
		if use_named_binds:
			new_skin.add_named_bind(bname, bpose)
		else:
			new_skin.add_bind(bidx, bpose)
		var eff_name := bname if bname != "" else (rig.get_bone_name(bidx) if bidx >= 0 else "")
		if eff_name == "Bip001-Head":
			head_bind = bi
		elif eff_name.begins_with("EzHair_Side_"):
			old_side_binds[bi] = true
	if head_bind < 0:
		return {"bang_specs": bang_specs, "side_specs": side_specs}

	# Part 1: Split MI_EVE_HR_01_Bangs (113 intact cards) into 8 columns x 2 radial layers (In / Out) = 16 chains.
	var b_arr := old_mesh.surface_get_arrays(bang_surf)
	var b_verts: PackedVector3Array = b_arr[Mesh.ARRAY_VERTEX]
	var b_bones_old: PackedInt32Array = b_arr[Mesh.ARRAY_BONES]
	var b_weights_old: PackedFloat32Array = b_arr[Mesh.ARRAY_WEIGHTS]
	var b_indices: PackedInt32Array = b_arr[Mesh.ARRAY_INDEX]
	var b_vcnt := b_verts.size()
	var b_stride := b_bones_old.size() / maxi(1, b_vcnt)
	var b_bones := b_bones_old.duplicate()
	var b_weights := b_weights_old.duplicate()
	if b_vcnt > 0 and (b_stride == 4 or b_stride == 8) and not b_indices.is_empty():
		var b_comps := _build_connected_components(b_vcnt, b_indices)
		var cards: Array[Dictionary] = []
		for rk in b_comps:
			var comp: Array[int] = b_comps[rk]
			var csum := Vector3.ZERO
			var min_y := INF
			var max_y := -INF
			for vi in comp:
				var v := b_verts[vi]
				csum += v
				min_y = minf(min_y, v.y)
				max_y = maxf(max_y, v.y)
			var cen := csum / float(maxi(1, comp.size()))
			var ang := atan2(cen.x, cen.z - 0.015)
			var rad := Vector2(cen.x, cen.z - 0.015).length()
			cards.append({"verts": comp, "ang": ang, "rad": rad, "min_y": min_y, "max_y": max_y, "cen": cen})
		cards.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.ang) < float(b.ang))
		var ncols := 8
		var ncards := cards.size()
		for col in ncols:
			var i0 := int(roundf(float(col * ncards) / float(ncols)))
			var i1 := int(roundf(float((col + 1) * ncards) / float(ncols)))
			if i1 <= i0:
				continue
			var sub: Array[Dictionary] = []
			for ci in range(i0, i1):
				sub.append(cards[ci])
			sub.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.rad) < float(b.rad))
			var mid := sub.size() / 2
			var layer_defs := [
				{"tag": "in", "prefix": "EzBang_In_%02d_" % (col + 1), "slice": sub.slice(0, mid)},
				{"tag": "out", "prefix": "EzBang_Out_%02d_" % (col + 1), "slice": sub.slice(mid)},
			]
			for ldef in layer_defs:
				var lcards: Array = ldef.slice
				if lcards.is_empty():
					continue
				var cverts: Array[int] = []
				var y_min := INF
				var y_max := -INF
				var lat_min := INF
				var lat_max := -INF
				var avg_ang := 0.0
				for cd in lcards:
					cverts.append_array(cd.verts as Array[int])
					y_min = minf(y_min, float(cd.min_y))
					y_max = maxf(y_max, float(cd.max_y))
					avg_ang += float(cd.ang)
				avg_ang /= float(lcards.size())
				var lat_axis := Vector3(cos(avg_ang), 0.0, -sin(avg_ang)).normalized()
				var y_span := maxf(0.010, y_max - y_min)
				for vi in cverts:
					var lp := b_verts[vi].dot(lat_axis)
					lat_min = minf(lat_min, lp)
					lat_max = maxf(lat_max, lp)
				var card_width := clampf((lat_max - lat_min) * 0.65, 0.008, 0.016)
				# Sample 4 exact centerline points from top root (y_max) to card tip (y_min).
				var pts: Array[Vector3] = []
				for k in 4:
					var yk := lerpf(y_max, y_min, float(k) / 3.0)
					var sx := Vector3.ZERO
					var sn := 0
					if k == 3:
						var lowest: Array[Vector3] = []
						lowest.resize(cverts.size())
						for li in cverts.size():
							lowest[li] = b_verts[cverts[li]]
						lowest.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.y < b.y)
						var take := mini(4, lowest.size())
						for li in take:
							sx += lowest[li]
						pts.append(sx / float(maxi(1, take)))
						continue
					for tol in [0.012, 0.025, 0.06]:
						sx = Vector3.ZERO; sn = 0
						for vi in cverts:
							var v := b_verts[vi]
							if absf(v.y - yk) <= tol:
								sx += v
								sn += 1
						if sn > 0:
							break
					pts.append(sx / float(maxi(1, sn)))
				var prefix: String = str(ldef.prefix)
				var chain_binds: Array[int] = []
				var prev_id := head_idx
				for k in 3:
					var bname := "%s%02d" % [prefix, k + 1]
					var basis := _wing_ribbon_basis(lat_axis, pts[k + 1] - pts[k])
					var g_rest := Transform3D(basis, pts[k])
					var l_rest := rig.get_bone_global_rest(prev_id).affine_inverse() * g_rest
					var new_id := rig.get_bone_count()
					rig.add_bone(bname)
					rig.set_bone_parent(new_id, prev_id)
					rig.set_bone_rest(new_id, l_rest)
					rig.reset_bone_pose(new_id)
					if use_named_binds:
						new_skin.add_named_bind(bname, g_rest.affine_inverse())
					else:
						new_skin.add_bind(new_id, g_rest.affine_inverse())
					chain_binds.append(new_skin.get_bind_count() - 1)
					bang_planted_bones += 1
					prev_id = new_id
				bang_card_groups += 1
				# Reskin 100% of vertices strictly to [Bip001-Head, chain_binds[0..2]] (zero bleed!).
				for vi in cverts:
					var v := b_verts[vi]
					var u_y := clampf((y_max - v.y) / y_span, 0.0, 1.0)
					var w_head := 1.0 - smoothstep(0.0, 0.22, u_y)
					var w_chain := 1.0 - w_head
					var w_map: Dictionary = {}
					if w_head > 0.0001:
						w_map[head_bind] = w_head
					if w_chain > 0.0001:
						var f_seg := u_y * 2.0
						var k0 := clampi(int(floorf(f_seg)), 0, 2)
						var k1 := mini(k0 + 1, 2)
						var frac := f_seg - float(k0)
						w_map[chain_binds[k0]] = float(w_map.get(chain_binds[k0], 0.0)) + w_chain * (1.0 - frac)
						if k1 != k0 and frac > 0.0001:
							w_map[chain_binds[k1]] = float(w_map.get(chain_binds[k1], 0.0)) + w_chain * frac
					var pairs: Array[Vector2] = []
					for bk in w_map:
						pairs.append(Vector2(float(bk), float(w_map[bk])))
					pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y > b.y)
					var keep := mini(b_stride, pairs.size())
					var wsum := 0.0
					for k in keep:
						wsum += pairs[k].y
					var base := vi * b_stride
					for k in b_stride:
						if k < keep and wsum > 1e-6:
							b_bones[base + k] = int(pairs[k].x)
							b_weights[base + k] = pairs[k].y / wsum
						else:
							b_bones[base + k] = 0
							b_weights[base + k] = 0.0
					bang_reskinned_verts += 1
				bang_specs.append({
					"prefix": prefix,
					"layer": str(ldef.tag),
					"col_idx": col,
					"tip_pos": pts[3],
					"card_width": card_width,
				})

	# Part 2: Side Hair -> clear all old EzHair_Side_* scalp/temple weights to Bip001-Head,
	#         then plant 2 small 2-bone chains ONLY on hanging front-of-ear sideburn wisps.
	var s_arr := old_mesh.surface_get_arrays(side_surf)
	var s_verts: PackedVector3Array = s_arr[Mesh.ARRAY_VERTEX]
	var s_bones_old: PackedInt32Array = s_arr[Mesh.ARRAY_BONES]
	var s_weights_old: PackedFloat32Array = s_arr[Mesh.ARRAY_WEIGHTS]
	var s_indices: PackedInt32Array = s_arr[Mesh.ARRAY_INDEX]
	var s_vcnt := s_verts.size()
	var s_stride := s_bones_old.size() / maxi(1, s_vcnt)
	var s_bones := s_bones_old.duplicate()
	var s_weights := s_weights_old.duplicate()
	if s_vcnt > 0 and (s_stride == 4 or s_stride == 8) and not s_indices.is_empty():
		for vi in s_vcnt:
			var base := vi * s_stride
			var had_old := false
			for k in s_stride:
				if old_side_binds.has(s_bones[base + k]) and s_weights[base + k] > 0.0001:
					had_old = true
					break
			if not had_old:
				continue
			var w_map: Dictionary = {}
			for k in s_stride:
				var w := s_weights[base + k]
				if w <= 0.00001:
					continue
				var bi := s_bones[base + k]
				if old_side_binds.has(bi):
					bi = head_bind
				w_map[bi] = float(w_map.get(bi, 0.0)) + w
			var pairs: Array[Vector2] = []
			for bk in w_map:
				pairs.append(Vector2(float(bk), float(w_map[bk])))
			pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y > b.y)
			var keep := mini(s_stride, pairs.size())
			var wsum := 0.0
			for k in keep:
				wsum += pairs[k].y
			for k in s_stride:
				if k < keep and wsum > 1e-6:
					s_bones[base + k] = int(pairs[k].x)
					s_weights[base + k] = pairs[k].y / wsum
				else:
					s_bones[base + k] = 0
					s_weights[base + k] = 0.0
			side_cleared_temple_verts += 1

		var s_comps := _build_connected_components(s_vcnt, s_indices)
		var ear_verts := {"R": [] as Array[int], "L": [] as Array[int]}
		for rk in s_comps:
			var comp: Array[int] = s_comps[rk]
			var csum := Vector3.ZERO
			var min_y := INF
			var max_y := -INF
			for vi in comp:
				var v := s_verts[vi]
				csum += v
				min_y = minf(min_y, v.y)
				max_y = maxf(max_y, v.y)
			var cen := csum / float(maxi(1, comp.size()))
			if (max_y - min_y) > 0.015 and max_y <= 1.605 and min_y < 1.585 and cen.z > 0.024 and absf(cen.x) > 0.052:
				var sk := "L" if cen.x > 0.0 else "R"
				(ear_verts[sk] as Array[int]).append_array(comp)

		for sk in ["R", "L"]:
			var cverts: Array[int] = ear_verts[sk]
			if cverts.size() < 8:
				continue
			var y_min := INF
			var y_max := -INF
			for vi in cverts:
				y_min = minf(y_min, s_verts[vi].y)
				y_max = maxf(y_max, s_verts[vi].y)
			var y_span := maxf(0.010, y_max - y_min)
			var pts: Array[Vector3] = []
			for k in 3:
				if k == 2:
					var lowest: Array[Vector3] = []
					lowest.resize(cverts.size())
					for li in cverts.size():
						lowest[li] = s_verts[cverts[li]]
					lowest.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.y < b.y)
					var take := mini(4, lowest.size())
					var tip_sum := Vector3.ZERO
					for li in take:
						tip_sum += lowest[li]
					pts.append(tip_sum / float(maxi(1, take)))
					continue
				var yk := lerpf(y_max, y_min, float(k) / 2.0)
				var sx := Vector3.ZERO; var sn := 0
				for tol in [0.010, 0.022, 0.05]:
					sx = Vector3.ZERO; sn = 0
					for vi in cverts:
						var v := s_verts[vi]
						if absf(v.y - yk) <= tol:
							sx += v
							sn += 1
					if sn > 0:
						break
				pts.append(sx / float(maxi(1, sn)))
			var prefix := "EzHair_Ear%s_" % sk
			var chain_binds: Array[int] = []
			var prev_id := head_idx
			for k in 2:
				var bname := "%s%02d" % [prefix, k + 1]
				var basis := _wing_ribbon_basis(Vector3.BACK, pts[k + 1] - pts[k])
				var g_rest := Transform3D(basis, pts[k])
				var l_rest := rig.get_bone_global_rest(prev_id).affine_inverse() * g_rest
				var new_id := rig.get_bone_count()
				rig.add_bone(bname)
				rig.set_bone_parent(new_id, prev_id)
				rig.set_bone_rest(new_id, l_rest)
				rig.reset_bone_pose(new_id)
				if use_named_binds:
					new_skin.add_named_bind(bname, g_rest.affine_inverse())
				else:
					new_skin.add_bind(new_id, g_rest.affine_inverse())
				chain_binds.append(new_skin.get_bind_count() - 1)
				side_planted_bones += 1
				prev_id = new_id
			for vi in cverts:
				var v := s_verts[vi]
				var u_y := clampf((y_max - v.y) / y_span, 0.0, 1.0)
				var w_head := 1.0 - smoothstep(0.0, 0.28, u_y)
				var w_chain := 1.0 - w_head
				var w_map: Dictionary = {}
				if w_head > 0.0001:
					w_map[head_bind] = w_head
				if w_chain > 0.0001:
					w_map[chain_binds[0]] = float(w_map.get(chain_binds[0], 0.0)) + w_chain * (1.0 - u_y)
					w_map[chain_binds[1]] = float(w_map.get(chain_binds[1], 0.0)) + w_chain * u_y
				var pairs: Array[Vector2] = []
				for bk in w_map:
					pairs.append(Vector2(float(bk), float(w_map[bk])))
				pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y > b.y)
				var keep := mini(s_stride, pairs.size())
				var wsum := 0.0
				for k in keep:
					wsum += pairs[k].y
				var base := vi * s_stride
				for k in s_stride:
					if k < keep and wsum > 1e-6:
						s_bones[base + k] = int(pairs[k].x)
						s_weights[base + k] = pairs[k].y / wsum
					else:
						s_bones[base + k] = 0
						s_weights[base + k] = 0.0
				side_reskinned_verts += 1
			side_specs.append({"prefix": prefix, "layer": "ear", "col_idx": 0 if sk == "R" else 1, "tip_pos": pts[2], "card_width": 0.010})

	var custom_mask: int = 0xFFF << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	var rebuilt := ArrayMesh.new()
	for s in old_mesh.get_surface_count():
		var sa: Array = old_mesh.surface_get_arrays(s)
		var s_fmt: int = int(old_mesh.surface_get_format(s))
		var s_flags: int = s_fmt & (Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS | custom_mask)
		if s == bang_surf:
			sa[Mesh.ARRAY_BONES] = b_bones
			sa[Mesh.ARRAY_WEIGHTS] = b_weights
			if b_stride == 8:
				s_flags |= Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		elif s == side_surf:
			sa[Mesh.ARRAY_BONES] = s_bones
			sa[Mesh.ARRAY_WEIGHTS] = s_weights
			if s_stride == 8:
				s_flags |= Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		rebuilt.add_surface_from_arrays(old_mesh.surface_get_primitive_type(s), sa, [], {}, s_flags)
		rebuilt.surface_set_material(s, old_mesh.surface_get_material(s))
		if old_mesh is ArrayMesh:
			var sname: String = (old_mesh as ArrayMesh).surface_get_name(s)
			if sname != "":
				rebuilt.surface_set_name(s, sname)
	hair_mesh.mesh = rebuilt
	hair_mesh.skin = new_skin
	print("HAIR_RIG bangs_groups=", bang_card_groups, " bang_bones=", bang_planted_bones, " bang_verts=", bang_reskinned_verts, " side_cleared=", side_cleared_temple_verts, " side_bones=", side_planted_bones, " side_verts=", side_reskinned_verts)
	return {"bang_specs": bang_specs, "side_specs": side_specs}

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
