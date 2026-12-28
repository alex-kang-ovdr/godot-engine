@tool
extends SceneTree

# Reproducible builder for samples/grand (Option 3: Pure MotionStudio Core + NM Extension).
# Reuses Hero's 100-clip rig.glb via junction (.local-assets/Hero -> ../hero/.local-assets/Hero).
# Generates:
#   - characters/Hero/physics.json & Content/Ragdolls/Hero.ragdoll.json (14 sim bodies, 13 6DOF joints)
#   - stages/grand/course.scn (static obstacle stage for MotionStudio map_section)
#   - Maps/History/Grand.json (History preset playable via Studio.bat / Edit.cmd)
#   - Content/StateMachines/Grand.st.json, Content/Layouts/Grand.layout.json,
#     Content/Characters/Grand.character.json, Content/Modifiers/Grand.modifiers.json
#   - .cooked/* binaries & Content/Clips/Hero.clips.json via MotionCooker
#
# Run with:
#   Godot_v4.8-stable_win64_console.exe --headless --path .../samples/grand -s res://tools/build_grand_demo.gd

const Builder := preload("res://addons/motion_studio/map_builder.gd")
const History := preload("res://addons/motion_studio/map_history.gd")
const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")
const Profile := preload("res://addons/motion_studio/runtime/physics_profile.gd")
const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
const ModCodec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")
const Cooker := preload("res://addons/motion_studio/cook/motion_cooker.gd")

const SIM_SPECS := [
	{"bone": "Pelvis", "parent": "", "child_dir": "Spine2", "mass": 14.0, "inertia": [0.16, 0.16, 0.16], "r": 0.12, "h": 0.28, "ad": 4.0, "axes": [["locked", 0.0, 0.0], ["locked", 0.0, 0.0], ["locked", 0.0, 0.0]]},
	{"bone": "Spine2", "parent": "Pelvis", "child_dir": "Ribcage", "mass": 10.0, "inertia": [0.10, 0.10, 0.10], "r": 0.115, "h": 0.28, "ad": 5.5, "axes": [["limited", -3.0, 38.0], ["locked", 0.0, 0.0], ["limited", -15.0, 15.0]]},
	{"bone": "Ribcage", "parent": "Spine2", "child_dir": "Head", "mass": 14.0, "inertia": [0.15, 0.15, 0.15], "r": 0.135, "h": 0.34, "ad": 5.5, "axes": [["limited", -3.0, 22.0], ["limited", -12.0, 12.0], ["limited", -15.0, 15.0]]},
	{"bone": "Head", "parent": "Ribcage", "child_dir": "", "mass": 4.8, "inertia": [0.04, 0.04, 0.04], "r": 0.105, "h": 0.23, "ad": 5.0, "axes": [["limited", -20.0, 38.0], ["limited", -35.0, 35.0], ["limited", -25.0, 25.0]]},
	{"bone": "LeftArmUpperarm", "parent": "Ribcage", "child_dir": "LeftArmForearm", "mass": 2.4, "inertia": [0.025, 0.025, 0.025], "r": 0.055, "h": 0.28, "ad": 5.0, "axes": [["limited", -30.0, 75.0], ["limited", -35.0, 35.0], ["limited", -45.0, 55.0]]},
	{"bone": "LeftArmForearm", "parent": "LeftArmUpperarm", "child_dir": "LeftArmPalm", "mass": 1.6, "inertia": [0.015, 0.015, 0.015], "r": 0.045, "h": 0.24, "ad": 5.0, "axes": [["limited", 0.0, 120.0], ["locked", 0.0, 0.0], ["locked", 0.0, 0.0]]},
	{"bone": "RightArmUpperarm", "parent": "Ribcage", "child_dir": "RightArmForearm", "mass": 2.4, "inertia": [0.025, 0.025, 0.025], "r": 0.055, "h": 0.28, "ad": 5.0, "axes": [["limited", -30.0, 75.0], ["limited", -35.0, 35.0], ["limited", -45.0, 55.0]]},
	{"bone": "RightArmForearm", "parent": "RightArmUpperarm", "child_dir": "RightArmPalm", "mass": 1.6, "inertia": [0.015, 0.015, 0.015], "r": 0.045, "h": 0.24, "ad": 5.0, "axes": [["limited", 0.0, 120.0], ["locked", 0.0, 0.0], ["locked", 0.0, 0.0]]},
	{"bone": "LeftLegThigh1", "parent": "Pelvis", "child_dir": "LeftLegCalf", "mass": 7.5, "inertia": [0.08, 0.08, 0.08], "r": 0.08, "h": 0.44, "ad": 5.0, "axes": [["limited", -22.0, 95.0], ["limited", -25.0, 25.0], ["limited", -28.0, 28.0]]},
	{"bone": "LeftLegCalf", "parent": "LeftLegThigh1", "child_dir": "LeftLegFoot", "mass": 4.2, "inertia": [0.045, 0.045, 0.045], "r": 0.065, "h": 0.46, "ad": 5.0, "axes": [["limited", -120.0, 0.0], ["locked", 0.0, 0.0], ["locked", 0.0, 0.0]]},
	{"bone": "LeftLegFoot", "parent": "LeftLegCalf", "child_dir": "LeftLegDigit11", "mass": 1.5, "inertia": [0.015, 0.015, 0.015], "r": 0.05, "h": 0.16, "ad": 5.5, "axes": [["limited", -18.0, 22.0], ["locked", 0.0, 0.0], ["limited", -8.0, 8.0]]},
	{"bone": "RightLegThigh1", "parent": "Pelvis", "child_dir": "RightLegCalf", "mass": 7.5, "inertia": [0.08, 0.08, 0.08], "r": 0.08, "h": 0.44, "ad": 5.0, "axes": [["limited", -22.0, 95.0], ["limited", -25.0, 25.0], ["limited", -28.0, 28.0]]},
	{"bone": "RightLegCalf", "parent": "RightLegThigh1", "child_dir": "RightLegFoot", "mass": 4.2, "inertia": [0.045, 0.045, 0.045], "r": 0.065, "h": 0.46, "ad": 5.0, "axes": [["limited", -120.0, 0.0], ["locked", 0.0, 0.0], ["locked", 0.0, 0.0]]},
	{"bone": "RightLegFoot", "parent": "RightLegCalf", "child_dir": "RightLegDigit11", "mass": 1.5, "inertia": [0.015, 0.015, 0.015], "r": 0.05, "h": 0.16, "ad": 5.5, "axes": [["limited", -18.0, 22.0], ["locked", 0.0, 0.0], ["limited", -8.0, 8.0]]},
]

func _initialize() -> void:
	run.call_deferred()

func _write_utf8(res_path: String, text: String) -> void:
	var abs_p := ProjectSettings.globalize_path(res_path)
	DirAccess.make_dir_recursive_absolute(abs_p.get_base_dir())
	var f := FileAccess.open(abs_p, FileAccess.WRITE)
	if f == null:
		push_error("Failed to write: " + res_path)
		return
	f.store_buffer(text.to_utf8_buffer())
	f.close()

func _xf_to_arr(xf: Transform3D) -> Array:
	var q := xf.basis.orthonormalized().get_rotation_quaternion().normalized()
	return [snappedf(xf.origin.x, 0.0001), snappedf(xf.origin.y, 0.0001), snappedf(xf.origin.z, 0.0001),
		snappedf(q.x, 0.0001), snappedf(q.y, 0.0001), snappedf(q.z, 0.0001), snappedf(q.w, 0.0001)]

func _capsule_xf_along(local_dir: Vector3) -> Transform3D:
	if local_dir.length_squared() < 0.00001:
		return Transform3D.IDENTITY
	var n := local_dir.normalized()
	var d := Vector3.UP.dot(n)
	var q := Quaternion.IDENTITY
	if d < -0.999:
		q = Quaternion(Vector3.RIGHT, PI)
	elif d < 0.999:
		q = Quaternion(Vector3.UP, n).normalized()
	return Transform3D(Basis(q), local_dir * 0.5)

func _build_hero_ragdoll() -> bool:
	var glb_path := ProjectSettings.globalize_path("res://.local-assets/Hero/rig.glb")
	if not FileAccess.file_exists(glb_path):
		push_error("Missing Hero rig.glb: " + glb_path)
		return false
	var doc := GLTFDocument.new()
	var gltf_state := GLTFState.new()
	if doc.append_from_buffer(FileAccess.get_file_as_bytes(glb_path), "", gltf_state) != OK:
		push_error("Failed to parse Hero rig.glb")
		return false
	var model := doc.generate_scene(gltf_state)
	if model == null:
		push_error("Failed to instantiate Hero rig.glb")
		return false
	root.add_child(model)
	var skels := model.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty():
		model.free()
		push_error("No Skeleton3D in Hero rig.glb")
		return false
	var skel: Skeleton3D = skels[0]
	var model_inv: Transform3D = (model as Node3D).global_transform.affine_inverse()
	var skel_to_model: Transform3D = model_inv * skel.global_transform

	var get_rest_model := func(bname: String) -> Transform3D:
		var idx := skel.find_bone(bname)
		if idx < 0:
			return Transform3D.IDENTITY
		var xf: Transform3D = skel_to_model * skel.get_bone_global_rest(idx)
		return Transform3D(xf.basis.orthonormalized(), xf.origin)

	var root_xf: Transform3D = get_rest_model.call("Root")
	var pelvis_xf: Transform3D = get_rest_model.call("Pelvis")
	# Character forward in Hero model space is -Z (matches physics_rig.gd / hero_behavior.gd).
	var face_axis_vec: Vector3 = (pelvis_xf.basis.inverse() * Vector3(0.0, 0.0, -1.0)).normalized()

	var bodies := {}
	var body_xfs := {}
	bodies["Root"] = {
		"angular_damping": 1.0,
		"ccd": false,
		"friction": 0.5,
		"gravity": false,
		"inertia": [0.05, 0.05, 0.05],
		"linear_damping": 0.1,
		"mass": 1.0,
		"principal": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
		"rest": _xf_to_arr(root_xf),
		"restitution": 0.0,
		"shapes": [{"radius": 0.05, "transform": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0], "type": "sphere"}],
		"simulated": false,
	}
	body_xfs["Root"] = root_xf

	var joints := []
	var exclusions := []
	for spec in SIM_SPECS:
		var bname: String = spec.bone
		if skel.find_bone(bname) < 0:
			model.free()
			push_error("Hero rig missing expected ragdoll bone: " + bname)
			return false
		var bxf: Transform3D = get_rest_model.call(bname)
		body_xfs[bname] = bxf
		var cap_xf := Transform3D.IDENTITY
		var height := float(spec.h)
		var radius := float(spec.r)
		if str(spec.child_dir) != "" and skel.find_bone(str(spec.child_dir)) >= 0:
			var cxf: Transform3D = get_rest_model.call(str(spec.child_dir))
			var local_dir := bxf.affine_inverse() * cxf.origin
			if local_dir.length() > 0.06:
				cap_xf = _capsule_xf_along(local_dir)
				height = maxf(radius * 2.0, clampf(local_dir.length(), radius * 2.0, height + 0.08))
		else:
			cap_xf = Transform3D(Basis.IDENTITY, Vector3(0.0, 0.08, 0.0))
			height = maxf(radius * 2.0, height)
		bodies[bname] = {
			"angular_damping": float(spec.get("ad", 5.0)),
			"ccd": true,
			"friction": 0.78,
			"gravity": true,
			"inertia": spec.inertia,
			"linear_damping": 0.35,
			"mass": float(spec.mass),
			"principal": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
			"rest": _xf_to_arr(bxf),
			"restitution": 0.02,
			"shapes": [{"height": snappedf(height, 0.001), "radius": snappedf(radius, 0.001), "transform": _xf_to_arr(cap_xf), "type": "cap"}],
			"simulated": true,
		}
		var pname: String = spec.parent
		if pname != "":
			var pxf: Transform3D = body_xfs[pname]
			var p_frame := pxf.affine_inverse() * bxf
			var angular := []
			for ai in 3:
				var ax: Array = spec.axes[ai]
				var mot: String = str(ax[0])
				var lo_d: float = float(ax[1])
				var hi_d: float = float(ax[2])
				angular.append({
					"damping": 4.5,
					"degrees": maxf(absf(lo_d), absf(hi_d)),
					"lower_degrees": lo_d,
					"motion": mot,
					"position_drive": true,
					"soft": true,
					"stiffness": 24.0,
					"upper_degrees": hi_d,
					"velocity_drive": true,
				})
			joints.append({
				"angular": angular,
				"child": bname,
				"child_frame": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
				"disable_collision": true,
				"distance": 0.0,
				"linear": ["locked", "locked", "locked"],
				"parent": pname,
				"parent_frame": _xf_to_arr(p_frame),
			})
			exclusions.append([pname, bname])

	exclusions.append(["LeftLegThigh1", "RightLegThigh1"])
	exclusions.append(["LeftLegCalf", "RightLegCalf"])
	exclusions.append(["Pelvis", "Ribcage"])
	exclusions.append(["Pelvis", "LeftArmForearm"])
	exclusions.append(["Pelvis", "RightArmForearm"])
	exclusions.append(["LeftArmForearm", "Ribcage"])
	exclusions.append(["RightArmForearm", "Ribcage"])
	exclusions.append(["Spine2", "Head"])

	var v1 := {
		"version": 1,
		"origin": "Root",
		"anchor": "Pelvis",
		"offset": snappedf(maxf(0.1, pelvis_xf.origin.y - root_xf.origin.y), 0.001),
		"face_axis": [snappedf(face_axis_vec.x, 0.0001), snappedf(face_axis_vec.y, 0.0001), snappedf(face_axis_vec.z, 0.0001)],
		"drive_speed": 6.0,
		"drive_stiffness": 110.0,
		"gravity_cutoff": 2.5,
		"presets": {
			"Loose": {"ccd": false, "damping": 0.6, "drive": 0.25, "friction": 0.4},
			"Normal": {"ccd": true, "damping": 4.5, "drive": 1.0, "friction": 0.78},
			"Stiff": {"ccd": true, "damping": 6.0, "drive": 2.0, "friction": 0.9},
		},
		"bodies": bodies,
		"joints": joints,
		"exclusions": exclusions,
	}
	model.free()

	var err := Profile.validate(v1)
	if err != "":
		push_error("Hero physics.json validation failed: " + err)
		return false
	_write_utf8("res://characters/Hero/physics.json", Codec.stringify_canonical(v1))

	var rag_v6 := Codec.physics_v1_to_v6_ragdoll(v1, "ragdoll_hero", "Hero Ragdoll", "sk_hero")
	var vr := Codec.validate_ragdoll(rag_v6)
	if not vr.ok:
		push_error("Hero.ragdoll.json validation failed: " + str(vr))
		return false
	_write_utf8("res://Content/Ragdolls/Hero.ragdoll.json", Codec.stringify_canonical(rag_v6))
	print("BUILT Hero ragdoll: bodies=%d (sim=14) joints=%d offset=%.3f face_axis=%s" % [bodies.size(), joints.size(), v1.offset, str(v1.face_axis)])
	return true

func _add_block(parent: Node3D, nm: String, size: Vector3, pos: Vector3, color_hex: String, rot_deg := Vector3.ZERO) -> void:
	var sb := StaticBody3D.new()
	sb.name = nm
	sb.position = pos
	sb.rotation_degrees = rot_deg
	parent.add_child(sb)
	var cs := CollisionShape3D.new()
	cs.name = "Shape"
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	sb.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color_hex)
	mat.roughness = 0.78
	mi.material_override = mat
	sb.add_child(mi)

func _kendo_mat(tint: Color, metal: float = 0.0, rough: float = 0.45, glow: float = 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.metallic = metal
	mat.roughness = rough
	if glow > 0.0:
		mat.emission_enabled = true
		mat.emission = tint
		mat.emission_energy_multiplier = glow
	return mat

func _kendo_cyl(parent: Node3D, nm: String, mat: StandardMaterial3D, size: Vector3, z_pos: float, taper: float = 1.0) -> MeshInstance3D:
	# Reuses exact cylinder geometry from samples/kendo_demo/fighter.gd, oriented with blade along -Z,
	# wider cutting edge along +/-X, and right-hand grip at origin (0,0,0).
	var mi := MeshInstance3D.new()
	mi.name = nm
	var mesh := CylinderMesh.new()
	mesh.radial_segments = 8
	mesh.height = size.y
	mesh.bottom_radius = size.x * 0.5
	mesh.top_radius = mesh.bottom_radius * taper
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = Vector3(0.0, 0.0, z_pos)
	mi.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	mi.scale = Vector3(1.0, 1.0, size.z / maxf(0.001, size.x))
	parent.add_child(mi)
	return mi

func _save_prop_scene(root_node: Node3D, res_path: String) -> bool:
	for ch in root_node.find_children("*", "", true, false):
		ch.owner = root_node
	var ps := PackedScene.new()
	if ps.pack(root_node) != OK:
		root_node.free()
		push_error("Failed to pack prop: " + res_path)
		return false
	root_node.free()
	var out_abs := ProjectSettings.globalize_path(res_path)
	DirAccess.make_dir_recursive_absolute(out_abs.get_base_dir())
	var err := ResourceSaver.save(ps, res_path)
	if err != OK:
		push_error("Failed to save prop %s: %d" % [res_path, err])
		return false
	return true

func _build_kendo_sword(res_path: String, steel_col: Color, steel_glow: float, trim_col: Color, cloth_col: Color) -> bool:
	var root_n := Node3D.new()
	root_n.name = "KendoSword"
	var m_steel := _kendo_mat(steel_col, 0.85, 0.24, steel_glow)
	var m_trim := _kendo_mat(trim_col, 0.78, 0.34, 0.12)
	var m_cloth := _kendo_mat(cloth_col, 0.05, 0.78, 0.0)
	# Kendo GRIPS[1] = +0.063 shifted to origin: z_prop = 0.063 - y_kendo
	_kendo_cyl(root_n, "hilt", m_cloth, Vector3(0.044, 0.34, 0.044), 0.095, 1.0)
	for wrap in 6:
		_kendo_cyl(root_n, "wrap" + str(wrap), m_trim, Vector3(0.047, 0.006, 0.047), 0.136 - float(wrap) * 0.014, 1.0)
	_kendo_cyl(root_n, "pommel", m_trim, Vector3(0.056, 0.04, 0.056), 0.260, 1.0)
	_kendo_cyl(root_n, "guard", m_trim, Vector3(0.17, 0.033, 0.17), -0.069, 0.85)
	_kendo_cyl(root_n, "edge", m_steel, Vector3(0.054, 0.92, 0.030), -0.542, 0.66)
	_kendo_cyl(root_n, "tip", m_steel, Vector3(0.036, 0.118, 0.022), -1.059, 0.0)
	return _save_prop_scene(root_n, res_path)

func _build_kendo_props() -> bool:
	var ok1 := _build_kendo_sword("res://props/kendo_sword.scn", Color("c8f4f8"), 0.25, Color("72e0a8"), Color("18262e"))
	var ok2 := _build_kendo_sword("res://props/kendo_sword_dark.scn", Color("2a3240"), 0.08, Color("f2a93b"), Color("1d191c"))
	var saya := Node3D.new()
	saya.name = "KendoScabbard"
	var m_saya := _kendo_mat(Color("1c1d24"), 0.20, 0.50, 0.0)
	var m_gold := _kendo_mat(Color("d6ab62"), 0.72, 0.32, 0.05)
	_kendo_cyl(saya, "body", m_saya, Vector3(0.064, 0.98, 0.038), -0.52, 0.88)
	_kendo_cyl(saya, "collar", m_gold, Vector3(0.072, 0.045, 0.044), -0.045, 1.0)
	_kendo_cyl(saya, "cap", m_gold, Vector3(0.058, 0.05, 0.036), -1.00, 0.78)
	var ok3 := _save_prop_scene(saya, "res://props/kendo_scabbard.scn")
	if ok1 and ok2 and ok3:
		print("BUILT Kendo sword props: kendo_sword.scn, kendo_sword_dark.scn, kendo_scabbard.scn")
		return true
	return false

func _compute_attachment_transforms(actor: Node) -> Dictionary:
	# Compute exact hand grip (blade -Z along Pinky->Index, edge +X toward knuckles) and
	# back holster (diagonal down-left across back, zero chest clipping) directly from Hero's skeleton!
	var out := {
		"hand_offset": [0.088, -0.008, 0.008],
		"hand_rot": [-90.0, 0.0, 0.0],
		"sheath_offset": [0.0, 0.0, 0.0],
		"sheath_rot": [0.0, 0.0, 0.0],
	}
	var skels := actor.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty():
		return out
	var skel: Skeleton3D = skels[0] as Skeleton3D
	var ap: AnimationPlayer = actor.get_node_or_null("AnimationPlayer") as AnimationPlayer
	if is_instance_valid(ap) and ap.has_animation("Idle"):
		ap.play("Idle")
		ap.seek(0.0, true)
		ap.pause()
	# Hand grip axis check on IdleSword if available
	if is_instance_valid(ap) and ap.has_animation("IdleSword"):
		ap.play("IdleSword")
		ap.seek(0.0, true)
		ap.pause()
		var pi := skel.find_bone("RightArmPalm")
		var ii := skel.find_bone("RightArmDigit21")
		var ki := skel.find_bone("RightArmDigit51")
		if pi >= 0 and ii >= 0 and ki >= 0:
			var pxf := skel.get_bone_global_pose(pi)
			var p2i := (pxf.basis.inverse() * (skel.get_bone_global_pose(ii).origin - skel.get_bone_global_pose(ki).origin)).normalized()
			var b_rot := Basis.from_euler(Vector3(deg_to_rad(-90.0), 0.0, 0.0))
			var blade_dir := (-b_rot.z).normalized()
			print("DIAG hand grip: blade_dir=%s pinky->index=%s dot=%.4f" % [str(blade_dir), str(p2i), blade_dir.dot(p2i)])
	if is_instance_valid(ap) and ap.has_animation("Idle"):
		ap.play("Idle")
		ap.seek(0.0, true)
		ap.pause()
	var si := skel.find_bone("SheathBack")
	var fl := skel.find_bone("LeftLegFoot")
	var tl := skel.find_bone("LeftLegDigit11")
	var fr := skel.find_bone("RightLegFoot")
	if si >= 0 and fl >= 0 and tl >= 0 and fr >= 0:
		var sxf := skel.get_bone_global_pose(si)
		var fwd := skel.get_bone_global_pose(tl).origin - skel.get_bone_global_pose(fl).origin
		fwd.y = 0.0
		fwd = fwd.normalized() if fwd.length() > 0.001 else Vector3.BACK
		var left := skel.get_bone_global_pose(fl).origin - skel.get_bone_global_pose(fr).origin
		left.y = 0.0
		left = left.normalized() if left.length() > 0.001 else Vector3.RIGHT
		var desired_dir_w := (left * 0.36 + Vector3.DOWN * 0.92 - fwd * 0.06).normalized()
		var desired_up_w := (-fwd).slide(desired_dir_w).normalized()
		var desired_z_w := -desired_dir_w
		var desired_x_w := desired_up_w.cross(desired_z_w).normalized()
		desired_up_w = desired_z_w.cross(desired_x_w).normalized()
		var desired_basis_w := Basis(desired_x_w, desired_up_w, desired_z_w)
		var local_basis := (sxf.basis.inverse() * desired_basis_w).orthonormalized()
		var eul := local_basis.get_euler()
		var off_local := sxf.basis.inverse() * (fwd * 0.015 - left * 0.09 + Vector3.UP * 0.14)
		out["sheath_offset"] = [snappedf(off_local.x, 0.001), snappedf(off_local.y, 0.001), snappedf(off_local.z, 0.001)]
		out["sheath_rot"] = [snappedf(rad_to_deg(eul.x), 0.1), snappedf(rad_to_deg(eul.y), 0.1), snappedf(rad_to_deg(eul.z), 0.1)]
		var verify_w := (sxf.basis * Basis.from_euler(eul) * Vector3(0.0, 0.0, -1.0)).normalized()
		print("DIAG sheath: world_dir=%s y=%.3f dot_fwd=%.3f off=%s rot=%s" % [str(verify_w), verify_w.y, verify_w.dot(fwd), str(out.sheath_offset), str(out.sheath_rot)])
	return out

func _build_course_stage() -> bool:
	var stage := Node3D.new()
	stage.name = "GrandCourse"
	# Low vault barrier (0.85m height -> triggers sensor:low_ledge)
	_add_block(stage, "LowVaultBarrier", Vector3(4.0, 0.85, 0.6), Vector3(0.0, 0.425, -4.5), "4f6b8a")
	# High climb platform (1.75m height -> triggers sensor:high_ledge)
	_add_block(stage, "HighClimbPlatform", Vector3(4.4, 1.75, 2.4), Vector3(0.0, 0.875, -9.5), "3e5874")
	# Cover wall (1.15m height for standing/crouched cover)
	_add_block(stage, "CoverWall", Vector3(0.45, 1.15, 4.2), Vector3(4.5, 0.575, -3.0), "6c7a89")
	# Seamless FootIK Showcase: 4-step stairs -> flush landing -> 22-deg SlopeRamp -> SlopeTopDeck
	_add_block(stage, "Step1", Vector3(2.4, 0.16, 0.42), Vector3(-4.5, 0.08, -0.41), "5c7080")
	_add_block(stage, "Step2", Vector3(2.4, 0.32, 0.42), Vector3(-4.5, 0.16, -0.83), "5c7080")
	_add_block(stage, "Step3", Vector3(2.4, 0.48, 0.42), Vector3(-4.5, 0.24, -1.25), "5c7080")
	_add_block(stage, "Step4", Vector3(2.4, 0.64, 0.42), Vector3(-4.5, 0.32, -1.67), "5c7080")
	_add_block(stage, "StairLanding", Vector3(2.4, 0.64, 1.10), Vector3(-4.5, 0.32, -2.43), "4f6474")
	_add_block(stage, "SlopeRamp", Vector3(2.4, 0.20, 2.60), Vector3(-4.5, 1.0343, -4.2228), "4e675e", Vector3(22.0, 0.0, 0.0))
	_add_block(stage, "SlopeTopDeck", Vector3(2.4, 1.614, 1.60), Vector3(-4.5, 0.807, -6.19), "3e5864")
	# Vertical Ladder platform + visual rails/rungs (mesh-only Ladder so raycasts hit LadderPlatform cleanly)
	_add_block(stage, "LadderPlatform", Vector3(2.6, 3.20, 2.2), Vector3(6.2, 1.60, -9.8), "3a5268")
	var ladder := Node3D.new()
	ladder.name = "Ladder"
	ladder.position = Vector3(6.2, 0.0, -8.62)
	stage.add_child(ladder)
	var rail_mat := StandardMaterial3D.new()
	rail_mat.albedo_color = Color("364552")
	rail_mat.roughness = 0.55
	var rung_mat := StandardMaterial3D.new()
	rung_mat.albedo_color = Color("e0b84c")
	rung_mat.roughness = 0.48
	for rspec in [["LadderRailL", -0.30], ["LadderRailR", 0.30]]:
		var rmi := MeshInstance3D.new()
		rmi.name = str(rspec[0])
		var rbm := BoxMesh.new()
		rbm.size = Vector3(0.055, 3.30, 0.055)
		rmi.mesh = rbm
		rmi.position = Vector3(float(rspec[1]), 1.65, 0.0)
		rmi.material_override = rail_mat
		ladder.add_child(rmi)
	for ri in 9:
		var gmi := MeshInstance3D.new()
		gmi.name = "LadderRung%d" % ri
		var gbm := BoxMesh.new()
		gbm.size = Vector3(0.62, 0.04, 0.04)
		gmi.mesh = gbm
		gmi.position = Vector3(0.0, 0.32 + float(ri) * 0.36, 0.0)
		gmi.material_override = rung_mat
		ladder.add_child(gmi)
	# Wide High Ledge Wall + cyan HangLedgeTrim (mesh-only trim) for jump-grab & left/right shimmy
	_add_block(stage, "HangLedgeWall", Vector3(5.2, 2.35, 2.4), Vector3(-5.6, 1.175, -10.8), "334b63")
	var trim := MeshInstance3D.new()
	trim.name = "HangLedgeTrim"
	var tbm := BoxMesh.new()
	tbm.size = Vector3(5.2, 0.06, 0.06)
	trim.mesh = tbm
	trim.position = Vector3(-5.6, 2.33, -9.59)
	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = Color("5eead4")
	trim_mat.roughness = 0.42
	trim_mat.emission_enabled = true
	trim_mat.emission = Color("5eead4")
	trim_mat.emission_energy_multiplier = 0.35
	trim.material_override = trim_mat
	stage.add_child(trim)
	# East Web Swing Corridor (x=12.0): LaunchPad -> 4 Overhead Gantries/Anchors -> WebSwingRoof -> -26deg SlideRamp
	_add_block(stage, "WebLaunchPad", Vector3(3.2, 2.40, 3.2), Vector3(12.0, 1.20, 4.0), "3e566e")
	var gantry_pillar_mat := StandardMaterial3D.new()
	gantry_pillar_mat.albedo_color = Color("2c3d4f")
	gantry_pillar_mat.roughness = 0.72
	var gantry_bar_mat := StandardMaterial3D.new()
	gantry_bar_mat.albedo_color = Color("384c60")
	gantry_bar_mat.roughness = 0.65
	var anchor_mat := StandardMaterial3D.new()
	anchor_mat.albedo_color = Color("5eead4")
	anchor_mat.roughness = 0.25
	anchor_mat.emission_enabled = true
	anchor_mat.emission = Color("5eead4")
	anchor_mat.emission_energy_multiplier = 0.85
	var anchor_zs := [-1.5, -7.0, -12.5, -18.0]
	for gi in anchor_zs.size():
		var gz: float = float(anchor_zs[gi])
		_add_block(stage, "WebPillarL%d" % (gi + 1), Vector3(0.35, 8.80, 0.35), Vector3(8.8, 4.40, gz), "2c3d4f")
		_add_block(stage, "WebPillarR%d" % (gi + 1), Vector3(0.35, 8.80, 0.35), Vector3(15.2, 4.40, gz), "2c3d4f")
		var bar := MeshInstance3D.new()
		bar.name = "WebBar%d" % (gi + 1)
		var bbm := BoxMesh.new()
		bbm.size = Vector3(6.8, 0.25, 0.35)
		bar.mesh = bbm
		bar.position = Vector3(12.0, 8.65, gz)
		bar.material_override = gantry_bar_mat
		stage.add_child(bar)
		var anch := Node3D.new()
		anch.name = "WebAnchor%d" % (gi + 1)
		anch.position = Vector3(12.0, 8.40, gz)
		stage.add_child(anch)
		var marker := MeshInstance3D.new()
		marker.name = "Marker"
		var mbm := BoxMesh.new()
		mbm.size = Vector3(0.34, 0.34, 0.34)
		marker.mesh = mbm
		marker.material_override = anchor_mat
		anch.add_child(marker)
	_add_block(stage, "WebSwingRoof", Vector3(5.0, 4.40, 5.2), Vector3(12.0, 2.20, -24.2), "36516b")
	_add_block(stage, "SlideRamp", Vector3(4.0, 0.30, 10.04), Vector3(12.0, 2.0652, -31.2447), "3f6b64", Vector3(-26.0, 0.0, 0.0))
	var slide_curbs := Node3D.new()
	slide_curbs.name = "SlideRampCurbs"
	slide_curbs.position = Vector3(12.0, 2.0652, -31.2447)
	slide_curbs.rotation_degrees = Vector3(-26.0, 0.0, 0.0)
	stage.add_child(slide_curbs)
	var curb_mat := StandardMaterial3D.new()
	curb_mat.albedo_color = Color("f2a93b")
	curb_mat.roughness = 0.45
	for cspec in [["CurbL", -1.92], ["CurbR", 1.92]]:
		var cmi := MeshInstance3D.new()
		cmi.name = str(cspec[0])
		var cbm := BoxMesh.new()
		cbm.size = Vector3(0.16, 0.22, 10.04)
		cmi.mesh = cbm
		cmi.position = Vector3(float(cspec[1]), 0.24, 0.0)
		cmi.material_override = curb_mat
		slide_curbs.add_child(cmi)

	for node in stage.find_children("*", "", true, false):
		node.owner = stage
	var ps := PackedScene.new()
	if ps.pack(stage) != OK:
		stage.free()
		push_error("Failed to pack GrandCourse stage")
		return false
	stage.free()
	var out_abs := ProjectSettings.globalize_path("res://stages/grand/course.scn")
	DirAccess.make_dir_recursive_absolute(out_abs.get_base_dir())
	var err := ResourceSaver.save(ps, "res://stages/grand/course.scn")
	if err != OK:
		push_error("Failed to save res://stages/grand/course.scn: %d" % err)
		return false
	print("BUILT res://stages/grand/course.scn")
	return true

func _do(b: Builder, h: History, w: Node3D, tool_id: String, args: Dictionary) -> bool:
	h.append(tool_id, args, "MCP", 0.0)
	var ok := true
	match tool_id:
		"floor": b.add_floor(w)
		"lighting": b.add_light(w)
		"camera": b.add_camera(w)
		"section": ok = b.add_section(w, str(args.id))
		"character": ok = b.add_actor(w, str(args.asset))
		"graph": ok = b.edit_graph(args)
		"bind": ok = b.bind_motion(str(args.slot), str(args.clip))
		"speed":
			if is_instance_valid(b.actor):
				b.actor.run_speed = float(args.value)
		_:
			ok = false
	if not ok:
		push_error("FAIL [%s] %s -> %s" % [tool_id, JSON.stringify(args), b.error])
		return false
	return true

func _g(b: Builder, h: History, w: Node3D, a: Dictionary) -> bool:
	return _do(b, h, w, "graph", a)

func _add_state(b: Builder, h: History, w: Node3D, id: String, nm: String, clip: String, x: float, y: float, grp: String, loop: bool, mode: String, spd: float, launch: float, extra_pb := {}, rag_props := {}) -> bool:
	if not _g(b, h, w, {"op": "state", "id": id, "name": nm, "x": x, "y": y}):
		return false
	var pb := {"op": "playback", "id": id, "loop": loop, "speed": -1.0, "launch": 0.0}
	for k in extra_pb:
		pb[k] = extra_pb[k]
	if not _g(b, h, w, pb):
		return false
	var phys := {"op": "physics", "id": id, "mode": mode, "speed": spd, "launch": launch, "gravity": 19.2 if mode == "launch" else 9.8}
	for k in rag_props:
		phys[k] = rag_props[k]
	if not _g(b, h, w, phys):
		return false
	if not _do(b, h, w, "bind", {"slot": id, "clip": clip}):
		return false
	if grp != "":
		if not _g(b, h, w, {"op": "state_group", "id": id, "group": grp}):
			return false
	return true

func _link(b: Builder, h: History, w: Node3D, id: String, frm: String, to_s: String, when: String, pri: int, blend: float, val := 0.0, opts := {}) -> bool:
	var a := {"op": "link", "id": id, "from": frm, "to": to_s, "when": when, "priority": pri, "blend": blend, "value": val}
	for k in opts:
		a[k] = opts[k]
	return _g(b, h, w, a)

func _clip_len(b: Builder, clip_name: String) -> float:
	if b.imported_clips.has(clip_name):
		return maxf(0.1, (b.imported_clips[clip_name] as Animation).length)
	return 1.0

func _build_grand_history_and_v6() -> bool:
	var w := Node3D.new()
	root.add_child(w)
	var b := Builder.new()
	var h := History.new()

	var ok := true
	ok = ok and _do(b, h, w, "floor", {})
	ok = ok and _do(b, h, w, "lighting", {})
	ok = ok and _do(b, h, w, "camera", {})
	ok = ok and _do(b, h, w, "section", {"id": "grand/course"})
	ok = ok and _do(b, h, w, "character", {"asset": "Hero"})
	ok = ok and _g(b, h, w, {"op": "clear"})
	ok = ok and _g(b, h, w, {"op": "sm_config", "return_prev_event": "ReturnPrev", "start_mode": "default"})
	ok = ok and _g(b, h, w, {"op": "script_config", "path": "res://scripts/grand_behavior.gd", "enabled": true})
	ok = ok and _g(b, h, w, {
		"op": "rig",
		"left": "LeftLegFoot",
		"right": "RightLegFoot",
		"torso": "Ribcage",
		"height": 0.118,
		"weight": 0.92,
		"look_bone": "Head",
		"aim_x_var": "LookYaw",
		"aim_y_var": "LookPitch",
		"aim_weight": 0.9,
		"aim_max_yaw": 60.0,
		"aim_max_pitch": 35.0,
		"hand_left": "LeftArmPalm",
		"hand_right": "RightArmPalm",
		"hand_weight": 0.0,
	})
	if not ok:
		w.free()
		return false

	# Typed Blackboard Variables
	var vars := [
		{"id": "WalkSpeed", "name": "WalkSpeed (m/s)", "type": "float", "value": 0.0, "min": 0.0, "max": 8.0},
		{"id": "WalkDirection", "name": "WalkDirection (deg)", "type": "float", "value": 0.0, "min": -180.0, "max": 180.0},
		{"id": "SpeedMode", "name": "SpeedMode (0..3)", "type": "int", "value": 0, "min": 0, "max": 3},
		{"id": "Stamina", "name": "Stamina (0..100)", "type": "float", "value": 100.0, "min": 0.0, "max": 100.0},
		{"id": "FatigueSpeedScale", "name": "FatigueSpeedScale", "type": "float", "value": 1.0, "min": 0.5, "max": 1.2},
		{"id": "ArchetypeStyle", "name": "ArchetypeStyle (0..2)", "type": "int", "value": 0, "min": 0, "max": 2},
		{"id": "WeaponDrawn", "name": "WeaponDrawn", "type": "bool", "value": false},
		{"id": "StrafeMode", "name": "StrafeMode", "type": "bool", "value": false},
		{"id": "WebSwingActive", "name": "WebSwingActive", "type": "bool", "value": false},
		{"id": "SwingCount", "name": "SwingCount (0..16)", "type": "int", "value": 0, "min": 0, "max": 16},
		{"id": "SlideSpeed", "name": "SlideSpeed (m/s)", "type": "float", "value": 0.0, "min": 0.0, "max": 20.0},
		{"id": "WeaponType", "name": "WeaponType (0:None 1:Sword)", "type": "int", "value": 0, "min": 0, "max": 2},
		{"id": "AttackDirection", "name": "AttackDirection (0..3)", "type": "int", "value": 0, "min": 0, "max": 3},
		{"id": "ComboStep", "name": "ComboStep (0..2)", "type": "int", "value": 0, "min": 0, "max": 2},
		{"id": "CancelPhase", "name": "CancelPhase (0..3)", "type": "int", "value": 0, "min": 0, "max": 3},
		{"id": "CoverCrouched", "name": "CoverCrouched", "type": "bool", "value": true},
		{"id": "IsRightFootForward", "name": "IsRightFootForward", "type": "bool", "value": false},
		{"id": "Airborne", "name": "Airborne", "type": "bool", "value": false},
		{"id": "FallTime", "name": "FallTime (s)", "type": "float", "value": 0.0, "min": 0.0, "max": 30.0},
		{"id": "HardLandReady", "name": "HardLandReady", "type": "bool", "value": false},
		{"id": "LookYaw", "name": "LookYaw (deg)", "type": "float", "value": 0.0, "min": -60.0, "max": 60.0},
		{"id": "LookPitch", "name": "LookPitch (deg)", "type": "float", "value": 0.0, "min": -35.0, "max": 35.0},
		{"id": "LookAtOn", "name": "LookAtOn", "type": "bool", "value": true},
		{"id": "FootIkOn", "name": "FootIkOn", "type": "bool", "value": true},
		{"id": "HandIkOn", "name": "HandIkOn", "type": "bool", "value": false},
		{"id": "HandIkWeight", "name": "HandIkWeight", "type": "float", "value": 0.0, "min": 0.0, "max": 1.0},
		{"id": "MirrorEnabled", "name": "MirrorEnabled", "type": "bool", "value": false},
		{"id": "BalanceError", "name": "BalanceError (m)", "type": "float", "value": 0.0, "min": 0.0, "max": 5.0},
		{"id": "RightArmInjured", "name": "RightArmInjured", "type": "bool", "value": false},
		{"id": "DockingActive", "name": "DockingActive", "type": "bool", "value": false},
		{"id": "HP", "name": "HP (0..100)", "type": "float", "value": 100.0, "min": 0.0, "max": 100.0},
		{"id": "HitReactionDir", "name": "HitReactionDir (deg)", "type": "float", "value": 0.0, "min": -180.0, "max": 180.0},
		{"id": "CarryingBody", "name": "CarryingBody", "type": "bool", "value": false},
		{"id": "IsBeingCarried", "name": "IsBeingCarried", "type": "bool", "value": false},
		{"id": "LeftHandTargetX", "name": "LeftHandTargetX", "type": "float", "value": -0.28, "min": -2.0, "max": 2.0},
		{"id": "LeftHandTargetY", "name": "LeftHandTargetY", "type": "float", "value": 2.05, "min": -1.0, "max": 3.0},
		{"id": "LeftHandTargetZ", "name": "LeftHandTargetZ", "type": "float", "value": -0.10, "min": -2.0, "max": 2.0},
		{"id": "RightHandTargetX", "name": "RightHandTargetX", "type": "float", "value": 0.28, "min": -2.0, "max": 2.0},
		{"id": "RightHandTargetY", "name": "RightHandTargetY", "type": "float", "value": 2.05, "min": -1.0, "max": 3.0},
		{"id": "RightHandTargetZ", "name": "RightHandTargetZ", "type": "float", "value": -0.10, "min": -2.0, "max": 2.0},
	]
	for v in vars:
		var va := {"op": "variable", "id": v.id, "name": v.name, "type": v.type, "value": v.value}
		if v.has("min"): va.min = v.min
		if v.has("max"): va.max = v.max
		ok = ok and _g(b, h, w, va)

	# Attachments: exact Kendo sword geometry, fixed RightArmPalm grip (-90 deg X -> blade -Z out thumb side!),
	# and computed SheathBack diagonal back holster (zero chest clipping).
	var att_xf := _compute_attachment_transforms(b.actor)
	ok = ok and _g(b, h, w, {
		"op": "attachment", "id": "Broadsword", "bone": "RightArmPalm", "shape": "sword",
		"asset": "res://props/kendo_sword.scn",
		"offset": att_xf.hand_offset, "rotation": att_xf.hand_rot, "scale": 1.0,
		"enabled_var": "WeaponDrawn", "ragdoll_detach": true,
		"inactive_bone": "SheathBack", "inactive_offset": att_xf.sheath_offset, "inactive_rotation": att_xf.sheath_rot, "inactive_scale": 1.0,
	})
	ok = ok and _g(b, h, w, {
		"op": "attachment", "id": "Scabbard", "bone": "SheathBack", "shape": "scabbard",
		"asset": "res://props/kendo_scabbard.scn",
		"offset": att_xf.sheath_offset, "rotation": att_xf.sheath_rot, "scale": 1.0,
	})

	# Archetype Style AnimationSets & Bundles (all real Hero clips)
	var anim_sets := {
		"StreetBrawler": {"Idle": "Idle", "Run": "Run", "LandStop": "LandStop"},
		"Bladesman": {"Idle": "IdleSword", "Run": "SwordRun", "LandStop": "LandStop"},
		"AgileParkour": {"Idle": "LookAround", "Run": "RunSprint", "LandStop": "RunDiveRoll"},
	}
	var anim_bundles := {
		"BaseExploration": ["Idle", "Walk", "Run", "RunSprint", "Turn180", "WalkStrafeForward", "WalkStrafeRight", "WalkStrafeBack", "WalkStrafeLeft", "StrafeForward", "StrafeRight", "StrafeBack", "StrafeLeft"],
		"CombatSword": ["IdleSword", "SwordDraw", "SwordSheath", "SwordRun", "SwordAttack0", "SwordAttack90", "SwordAttack180", "SwordAttack270", "SwordExtend"],
		"ParkourTraversal": ["JumpSpot", "RunJump", "RunDiveRoll", "ALS_Mantle_1m", "VaultLowWallIdle", "ClimbJumpUp", "ClimbHang", "WallHangShuffleLeft", "WallClimbUp", "ALS_Mantle_2m", "DropDown", "InAirFromBigJump"],
	}
	ok = ok and _g(b, h, w, {"op": "anim_set", "sets": anim_sets, "active_set": "StreetBrawler"})
	ok = ok and _g(b, h, w, {"op": "anim_bundle", "bundles": anim_bundles, "active_bundle": "BaseExploration"})

	# Fatigue Curve & Event Payloads
	ok = ok and _g(b, h, w, {
		"op": "curve", "id": "StaminaToSpeed",
		"input_var": "Stamina", "output_var": "FatigueSpeedScale",
		"points": [[0.0, 0.72], [25.0, 0.82], [55.0, 0.95], [100.0, 1.0]],
	})
	ok = ok and _g(b, h, w, {"op": "event_payload", "event": "HitImpact", "kind": "camera_shake", "intensity": 0.45, "duration": 0.2})
	ok = ok and _g(b, h, w, {"op": "event_payload", "event": "HardLand", "kind": "camera_shake", "intensity": 0.65, "duration": 0.3})

	# --- States across 10 hierarchical Nested SM groups (5 top-level roots, all Hero clips) ---
	# 1. Locomotion & Locomotion/Strafe
	ok = ok and _add_state(b, h, w, "Idle", "Idle", "Idle", 80, 180, "Locomotion", true, "motion", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "IdleSword", "Idle Sword", "IdleSword", 80, 300, "Locomotion", true, "motion", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "LookAround", "Look Around", "LookAround", 80, 40, "Locomotion", false, "once", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "IdleToWalk", "Idle To Walk", "IdleToWalk", 290, 60, "Locomotion", false, "once", 1.5, 0.0)
	ok = ok and _add_state(b, h, w, "IdleToRun", "Idle To Run", "IdleToRun", 290, 180, "Locomotion", false, "once", 3.8, 0.0)
	ok = ok and _add_state(b, h, w, "Walk", "Walk (Blend)", "Walk", 500, 60, "Locomotion", true, "motion", 2.0, 0.0)
	ok = ok and _add_state(b, h, w, "Run", "Run", "Run", 500, 180, "Locomotion", true, "motion", 5.5, 0.0)
	ok = ok and _add_state(b, h, w, "RunSprint", "Run Sprint", "RunSprint", 710, 180, "Locomotion", true, "motion", 7.2, 0.0, {"clip_speed": 1.0, "speed_var": "FatigueSpeedScale"})
	ok = ok and _add_state(b, h, w, "RunToIdle", "Run To Idle", "RunToIdle", 500, 290, "Locomotion", false, "once", 1.5, 0.0)
	ok = ok and _add_state(b, h, w, "Turn180", "Turn 180", "Turn180", 710, 60, "Locomotion", false, "once", 1.2, 0.0)
	ok = ok and _add_state(b, h, w, "Strafe", "Strafe (2D)", "WalkStrafeForward", 340, 450, "Locomotion/Strafe", true, "motion", 2.8, 0.0, {"clip_speed": 1.35})
	ok = ok and _add_state(b, h, w, "StrafeSwordDraw", "Strafe Draw (Upper)", "WalkStrafeForward", 340, 365, "Locomotion/Strafe", true, "motion", 2.8, 0.0, {"clip_speed": 1.35})
	ok = ok and _add_state(b, h, w, "StrafeSwordSheath", "Strafe Sheath (Upper)", "WalkStrafeForward", 540, 365, "Locomotion/Strafe", true, "motion", 2.8, 0.0, {"clip_speed": 1.35})
	ok = ok and _add_state(b, h, w, "StrafeSwordAttack", "Strafe Attack (Upper)", "WalkStrafeForward", 740, 365, "Locomotion/Strafe", true, "motion", 2.7, 0.0, {"clip_speed": 1.35})
	ok = ok and _add_state(b, h, w, "StrafeForward", "Strafe Fwd", "WalkStrafeForward", 540, 450, "Locomotion/Strafe", true, "motion", 2.8, 0.0, {"phase_offset": 0.0})
	ok = ok and _add_state(b, h, w, "StrafeRight", "Strafe Right", "WalkStrafeRight", 740, 450, "Locomotion/Strafe", true, "motion", 2.8, 0.0, {"phase_offset": 0.5})
	ok = ok and _add_state(b, h, w, "StrafeBack", "Strafe Back", "WalkStrafeBack", 540, 535, "Locomotion/Strafe", true, "motion", 2.8, 0.0, {"phase_offset": 0.5})
	ok = ok and _add_state(b, h, w, "StrafeLeft", "Strafe Left", "WalkStrafeLeft", 740, 535, "Locomotion/Strafe", true, "motion", 2.8, 0.0, {"phase_offset": 0.0})

	# 2. Cover
	ok = ok and _add_state(b, h, w, "IntoCover", "Into Cover", "IntoCover", 80, 640, "Cover", false, "once", 0.0, 0.0, {"clip_speed": 0.72})
	ok = ok and _add_state(b, h, w, "InCover", "In Cover (Crouch)", "InCoverIdle", 290, 640, "Cover", true, "motion", 1.4, 0.0)
	ok = ok and _add_state(b, h, w, "InCoverIdle", "In Cover Idle", "InCoverIdle", 290, 745, "Cover", true, "motion", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "InCoverWalk", "In Cover Walk", "InCoverWalk", 500, 745, "Cover", true, "motion", 1.4, 0.0)
	ok = ok and _add_state(b, h, w, "CoverStanding", "Cover Standing", "CoverStandingIdle", 500, 640, "Cover", true, "motion", 1.4, 0.0)
	ok = ok and _add_state(b, h, w, "CoverStandingIdle", "Cover Stand Idle", "CoverStandingIdle", 710, 745, "Cover", true, "motion", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "CoverStandingWalk", "Cover Stand Walk", "CoverStandingWalk", 900, 745, "Cover", true, "motion", 1.4, 0.0)
	ok = ok and _add_state(b, h, w, "OutOfCover", "Out Of Cover", "OutOfCover", 710, 640, "Cover", false, "once", 0.0, 0.0)

	# 3. Parkour (Air / Vault / Hang / Ladder)
	ok = ok and _add_state(b, h, w, "JumpSpot", "Jump Spot", "JumpSpot", 1140, 40, "Parkour/Air", false, "launch", 2.0, 6.2)
	ok = ok and _add_state(b, h, w, "RunJump", "Run Jump", "RunJump", 1340, 40, "Parkour/Air", false, "launch", 5.2, 6.8)
	ok = ok and _add_state(b, h, w, "Falling", "Falling", "Falling", 1240, 150, "Parkour/Air", true, "fall", 3.5, 0.0)
	ok = ok and _add_state(b, h, w, "LandStop", "Land Stop", "LandStop", 1140, 260, "Parkour/Air", false, "once", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "LandRun", "Land Run", "LandRun", 1340, 260, "Parkour/Air", false, "once", 4.5, 0.0)
	ok = ok and _add_state(b, h, w, "LandHard", "Land Hard", "InAirToLandHard", 1540, 260, "Parkour/Air", false, "once", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "RunDiveRoll", "Dive Roll", "RunDiveRoll", 1740, 40, "Parkour/Air", false, "roll", 4.8, 0.0)
	ok = ok and _add_state(b, h, w, "WebSwing", "Web Swing", "InAirFromBigJump", 1740, 150, "Parkour/Air", true, "custom", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "SlopeSlide", "Slope Slide", "InCoverIdle", 1740, 260, "Parkour/Air", true, "custom", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "SlopeSlideExit", "Slope Slide Exit", "OutOfCover", 1920, 260, "Parkour/Air", false, "once", 1.5, 0.0)
	ok = ok and _add_state(b, h, w, "VaultWall", "Vault Wall (ALS)", "ALS_Mantle_1m", 1140, 420, "Parkour/Vault", false, "climb", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "VaultOver", "Vault Over", "VaultLowWallIdle", 1340, 420, "Parkour/Vault", false, "climb", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "ClimbUp", "Climb Up (ALS)", "ALS_Mantle_2m", 1540, 420, "Parkour/Vault", false, "climb", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "DropDown", "Drop Down", "DropDown", 1740, 420, "Parkour/Vault", false, "climb", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "ClimbJumpUp", "Climb Jump Up", "ClimbJumpUp", 1140, 580, "Parkour/Hang", false, "climb", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "ClimbHang", "Climb Hang", "ClimbHang", 1340, 580, "Parkour/Hang", true, "hang", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "HangShimmyLeft", "Hang Shimmy L", "WallHangShuffleLeft", 1140, 680, "Parkour/Hang", true, "hang", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "HangShimmyRight", "Hang Shimmy R", "WallHangShuffleLeft", 1340, 680, "Parkour/Hang", true, "hang", 0.0, 0.0, {"mirror": true})
	ok = ok and _add_state(b, h, w, "ClimbFromHang", "Climb From Hang", "ClimbUp", 1540, 580, "Parkour/Hang", false, "climb", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "LadderMount", "Ladder Mount", "ClimbJumpUp", 1140, 780, "Parkour/Ladder", false, "climb", 0.0, 0.0, {"clip_speed": 0.9})
	ok = ok and _add_state(b, h, w, "LadderIdle", "Ladder Idle", "ClimbHang", 1340, 780, "Parkour/Ladder", true, "hang", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "LadderClimbUp", "Ladder Climb Up", "WallClimbUp", 1540, 780, "Parkour/Ladder", true, "hang", 0.0, 0.0, {"clip_speed": 1.25})
	ok = ok and _add_state(b, h, w, "LadderTopOut", "Ladder Top Out", "ClimbUp", 1740, 780, "Parkour/Ladder", false, "climb", 0.0, 0.0)

	# 4. MeleeCombat & MeleeCombat/Carry
	ok = ok and _add_state(b, h, w, "SwordDraw", "Sword Draw", "SwordDraw", 80, 900, "MeleeCombat", false, "once", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "SwordSheath", "Sword Sheath", "SwordSheath", 280, 900, "MeleeCombat", false, "once", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "MeleeKick", "Melee Kick (Sel)", "MeleeKick0", 480, 900, "MeleeCombat", false, "once", 1.2, 0.0, {"clip_speed": 1.0, "speed_var": "FatigueSpeedScale"})
	ok = ok and _add_state(b, h, w, "MeleeKick0", "Kick 0", "MeleeKick0", 480, 1005, "MeleeCombat", false, "once", 1.2, 0.0)
	ok = ok and _add_state(b, h, w, "MeleeKick90", "Kick 90", "MeleeKick90", 670, 1005, "MeleeCombat", false, "once", 1.2, 0.0)
	ok = ok and _add_state(b, h, w, "MeleeKick180", "Kick 180", "MeleeKick180", 860, 1005, "MeleeCombat", false, "once", 1.2, 0.0)
	ok = ok and _add_state(b, h, w, "MeleeKick270", "Kick 270", "MeleeKick270", 1050, 1005, "MeleeCombat", false, "once", 1.2, 0.0)
	ok = ok and _add_state(b, h, w, "SwordAttack", "Sword Attack (Sel)", "SwordAttack0", 680, 900, "MeleeCombat", false, "once", 0.8, 0.0, {"clip_speed": 1.0, "speed_var": "FatigueSpeedScale"})
	ok = ok and _add_state(b, h, w, "SwordAttack0", "Slash 0", "SwordAttack0", 480, 1105, "MeleeCombat", false, "once", 0.8, 0.0)
	ok = ok and _add_state(b, h, w, "SwordAttack90", "Slash 90", "SwordAttack90", 670, 1105, "MeleeCombat", false, "once", 0.8, 0.0)
	ok = ok and _add_state(b, h, w, "SwordAttack180", "Slash 180", "SwordAttack180", 860, 1105, "MeleeCombat", false, "once", 0.8, 0.0)
	ok = ok and _add_state(b, h, w, "SwordAttack270", "Slash 270", "SwordAttack270", 1050, 1105, "MeleeCombat", false, "once", 0.8, 0.0)
	ok = ok and _add_state(b, h, w, "SwordExtend", "Sword Extend (Sel)", "SwordExtend", 880, 900, "MeleeCombat", false, "once", 1.0, 0.0, {"clip_speed": 1.0, "speed_var": "FatigueSpeedScale"})
	ok = ok and _add_state(b, h, w, "SwordExtend0", "Extend 0", "SwordExtend", 480, 1205, "MeleeCombat", false, "once", 1.0, 0.0)
	ok = ok and _add_state(b, h, w, "SwordExtend01", "Extend 01", "SwordExtend01", 670, 1205, "MeleeCombat", false, "once", 1.0, 0.0)
	ok = ok and _add_state(b, h, w, "SwordExtend02", "Extend 02", "SwordExtend02", 860, 1205, "MeleeCombat", false, "once", 1.0, 0.0)
	ok = ok and _add_state(b, h, w, "WallPush", "Shove / Wall Push", "WallPush", 1080, 900, "MeleeCombat", false, "once", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "HitStaggerLight", "Hit Stagger Light", "LandStop", 1240, 900, "MeleeCombat", false, "once", 0.0, 0.0, {"clip_speed": 1.5})
	ok = ok and _add_state(b, h, w, "HitStaggerHeavy", "Hit Stagger Heavy", "InAirToLandHard", 1240, 1005, "MeleeCombat", false, "once", 0.0, 0.0, {"clip_speed": 1.25})
	ok = ok and _add_state(b, h, w, "PickupBody", "Pickup Body", "OverheadPickup", 80, 1340, "MeleeCombat/Carry", false, "once", 0.0, 0.0, {"clip_speed": 1.0})
	ok = ok and _add_state(b, h, w, "CarryIdle", "Carry Idle", "OverheadCarryIdle", 280, 1340, "MeleeCombat/Carry", true, "motion", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "CarryWalk", "Carry Walk", "OverheadCarryWalk", 480, 1340, "MeleeCombat/Carry", true, "motion", 2.3, 0.0)
	ok = ok and _add_state(b, h, w, "ThrowBody", "Throw Body", "OverheadThrow", 680, 1340, "MeleeCombat/Carry", false, "once", 0.0, 0.0, {"clip_speed": 1.0})
	ok = ok and _g(b, h, w, {"op": "triggers", "id": "ThrowBody", "items": [
		{"time": 0.65, "event": "ThrowRelease", "relative_to_end": false, "acyclic": true},
	]})

	# 5. PhysicsRagdoll (name="NMStagger" matches NM.ActiveBalance, name="Ragdoll" matches NM.PoweredDrive + NM.Protect!)
	ok = ok and _add_state(b, h, w, "NMStagger", "NMStagger", "Idle", 1500, 980, "PhysicsRagdoll", true, "ragdoll", 0.0, 0.0, {}, {"friction": 0.25, "drive": 1.0, "damping": 3.2, "ccd": true, "keep_attachments": true})
	ok = ok and _add_state(b, h, w, "Ragdoll", "Ragdoll", "Falling", 1500, 1085, "PhysicsRagdoll", true, "ragdoll", 0.0, 0.0, {}, {"friction": 0.78, "drive": 1.0, "damping": 4.5, "ccd": true})
	ok = ok and _add_state(b, h, w, "RecoverFront", "Recover Front (ALS)", "ALS_GetUp_Front", 1420, 1205, "PhysicsRagdoll", false, "recover", 0.0, 0.0)
	ok = ok and _add_state(b, h, w, "RecoverBack", "Recover Back (ALS)", "ALS_GetUp_Back", 1620, 1205, "PhysicsRagdoll", false, "recover", 0.0, 0.0)

	# Blends, Selectors, Upper-Body Layers (Ribcage excl. Neck1 preserves Head/LookAt!)
	ok = ok and _g(b, h, w, {"op": "blend", "id": "Walk", "mode": "speed", "clips": ["Walk", "Run"]})
	ok = ok and _g(b, h, w, {"op": "blend", "id": "Strafe", "mode": "direction", "center_clip": "Idle", "clips": ["StrafeForward", "StrafeRight", "StrafeBack", "StrafeLeft"]})
	ok = ok and _g(b, h, w, {"op": "blend", "id": "StrafeSwordDraw", "mode": "direction", "center_clip": "Idle", "clips": ["StrafeForward", "StrafeRight", "StrafeBack", "StrafeLeft"]})
	ok = ok and _g(b, h, w, {"op": "blend", "id": "StrafeSwordSheath", "mode": "direction", "center_clip": "Idle", "clips": ["StrafeForward", "StrafeRight", "StrafeBack", "StrafeLeft"]})
	ok = ok and _g(b, h, w, {"op": "blend", "id": "StrafeSwordAttack", "mode": "direction", "center_clip": "Idle", "clips": ["StrafeForward", "StrafeRight", "StrafeBack", "StrafeLeft"]})
	ok = ok and _g(b, h, w, {"op": "blend", "id": "InCover", "mode": "var_1d", "param_x": "WalkSpeed", "min_x": 0.0, "max_x": 2.0, "clips": ["InCoverIdle", "InCoverWalk"]})
	ok = ok and _g(b, h, w, {"op": "blend", "id": "CoverStanding", "mode": "var_1d", "param_x": "WalkSpeed", "min_x": 0.0, "max_x": 2.0, "clips": ["CoverStandingIdle", "CoverStandingWalk"]})

	ok = ok and _g(b, h, w, {"op": "selector", "id": "MeleeKick", "var_id": "AttackDirection", "clips": ["MeleeKick0", "MeleeKick90", "MeleeKick180", "MeleeKick270"]})
	ok = ok and _g(b, h, w, {"op": "selector", "id": "SwordAttack", "var_id": "AttackDirection", "clips": ["SwordAttack0", "SwordAttack90", "SwordAttack180", "SwordAttack270"]})
	ok = ok and _g(b, h, w, {"op": "selector", "id": "SwordExtend", "var_id": "ComboStep", "clips": ["SwordExtend0", "SwordExtend01", "SwordExtend02"]})

	for lid in ["Idle", "Walk", "Run", "RunSprint", "Strafe"]:
		ok = ok and _g(b, h, w, {
			"op": "layer", "id": lid, "clip": "IdleSword", "bone": "Ribcage",
			"exclude_bones": ["Neck1"], "weight": 0.0, "weight_var": "WeaponDrawn", "additive": false,
		})
	ok = ok and _g(b, h, w, {
		"op": "layer", "id": "StrafeSwordDraw", "clip": "SwordDraw", "bone": "Ribcage",
		"exclude_bones": ["Neck1"], "weight": 1.0, "additive": false,
	})
	ok = ok and _g(b, h, w, {
		"op": "layer", "id": "StrafeSwordSheath", "clip": "SwordDraw", "bone": "Ribcage",
		"exclude_bones": ["Neck1"], "weight": 1.0, "additive": false,
	})
	ok = ok and _g(b, h, w, {
		"op": "layer", "id": "StrafeSwordAttack", "clip": "SwordAttack0", "bone": "Spine2",
		"exclude_bones": ["Neck1"], "weight": 1.0, "additive": false,
	})

	# Notify events & variable sets
	ok = ok and _g(b, h, w, {"op": "state_notify", "id": "SwordDraw", "enter_event": "WeaponDraw", "exit_event": "SwordDrawn"})
	ok = ok and _g(b, h, w, {"op": "state_actions", "id": "SwordDraw", "on_enter_set": {"WeaponDrawn": true, "WeaponType": 1}})
	ok = ok and _g(b, h, w, {"op": "state_notify", "id": "SwordSheath", "enter_event": "WeaponSheath", "exit_event": "SwordSheathed"})
	ok = ok and _g(b, h, w, {"op": "state_actions", "id": "SwordSheath", "on_enter_set": {"WeaponDrawn": false, "WeaponType": 0}})
	ok = ok and _g(b, h, w, {"op": "state_notify", "id": "LandHard", "enter_event": "HardLand", "exit_event": ""})

	# FootDown triggers on Run / RunSprint
	ok = ok and _g(b, h, w, {"op": "triggers", "id": "Run", "items": [
		{"time": 0.16, "event": "FootDown", "relative_to_end": false, "acyclic": false},
		{"time": 0.48, "event": "FootDown", "relative_to_end": false, "acyclic": false},
	]})

	# 4-Phase Cancel Window Clip Triggers & Transitions (computed from real Hero clip durations!)
	var kick_len := _clip_len(b, "MeleeKick0")
	var atk_len := _clip_len(b, "SwordAttack0")
	var ext_len := _clip_len(b, "SwordExtend")
	for pair in [["MeleeKick", kick_len], ["SwordAttack", atk_len], ["SwordExtend", ext_len]]:
		var sid: String = pair[0]
		var clen: float = float(pair[1])
		ok = ok and _g(b, h, w, {"op": "triggers", "id": sid, "items": [
			{"time": snappedf(clen * 0.22, 0.001), "event": "PhaseActive", "relative_to_end": false, "acyclic": true},
			{"time": snappedf(clen * 0.30, 0.001), "event": "HitImpact", "relative_to_end": false, "acyclic": true},
			{"time": snappedf(clen * 0.38, 0.001), "event": "PhaseChain", "relative_to_end": false, "acyclic": true},
			{"time": snappedf(clen * 0.65, 0.001), "event": "PhaseRecovery", "relative_to_end": false, "acyclic": true},
		]})

	# --- Scoped AnyState exclusion sets (exact match to prior explicit fan-out, Active Lock preserved!) ---
	var strafe_aux := ["StrafeSwordDraw", "StrafeSwordSheath", "StrafeSwordAttack", "StrafeForward", "StrafeRight", "StrafeBack", "StrafeLeft"]
	var loco_non_sources := ["IdleToWalk", "IdleToRun", "Turn180"] + strafe_aux
	var parkour_entry_excl := ["LookAround", "RunToIdle"] + loco_non_sources
	var strafe_4_excl := ["LookAround", "RunSprint", "RunToIdle", "Strafe"] + loco_non_sources
	var cover_5_excl := ["LookAround", "RunToIdle", "Strafe"] + loco_non_sources
	var sprint_4_excl := ["IdleSword", "LookAround", "RunSprint", "RunToIdle"] + loco_non_sources
	var web_excl := ["IdleSword", "LookAround", "IdleToWalk", "IdleToRun", "Walk", "RunToIdle", "Turn180", "Strafe"] + strafe_aux + ["LandStop", "LandRun", "LandHard", "RunDiveRoll", "WebSwing", "SlopeSlide", "SlopeSlideExit"]
	var slide_excl := ["IdleSword", "LookAround", "IdleToWalk", "IdleToRun", "RunToIdle", "Turn180"] + strafe_aux + ["JumpSpot", "RunJump", "LandStop", "LandRun", "LandHard", "RunDiveRoll", "WebSwing", "SlopeSlide", "SlopeSlideExit"]
	var hit_excl := ["IdleToWalk", "IdleToRun", "Turn180", "StrafeForward", "StrafeRight", "StrafeBack", "StrafeLeft", "InCoverIdle", "InCoverWalk", "CoverStandingIdle", "CoverStandingWalk", "OutOfCover", "MeleeKick0", "MeleeKick90", "MeleeKick180", "MeleeKick270", "SwordAttack0", "SwordAttack90", "SwordAttack180", "SwordAttack270", "SwordExtend0", "SwordExtend01", "SwordExtend02", "HitStaggerLight", "HitStaggerHeavy", "ThrowBody"]
	var melee_non_hosts := ["SwordDraw", "SwordSheath", "MeleeKick0", "MeleeKick90", "MeleeKick180", "MeleeKick270", "SwordAttack0", "SwordAttack90", "SwordAttack180", "SwordAttack270", "SwordExtend0", "SwordExtend01", "SwordExtend02", "WallPush", "HitStaggerLight", "HitStaggerHeavy", "PickupBody", "CarryIdle", "CarryWalk", "ThrowBody"]

	# Locomotion (explicit transitions + scoped AnyState fan-in)
	ok = ok and _link(b, h, w, "Any_IdleToWalk", "*", "Walk", "walking", 12, 0.16, 0.0, {"from_groups": ["Locomotion"], "exclude_from": ["LookAround", "IdleToWalk", "IdleToRun", "Walk", "Run", "RunSprint", "RunToIdle", "Turn180", "Strafe"] + strafe_aux})
	ok = ok and _link(b, h, w, "Any_IdleToRun", "*", "Run", "running", 14, 0.14, 0.0, {"from_groups": ["Locomotion"], "exclude_from": ["LookAround", "IdleToWalk", "IdleToRun", "Walk", "Run", "RunSprint", "RunToIdle", "Turn180", "Strafe"] + strafe_aux})
	ok = ok and _link(b, h, w, "IdleToWalkEv", "Idle", "IdleToWalk", "event", 28, 0.14, 0.0, {"event_name": "StartWalking"})
	ok = ok and _link(b, h, w, "IdleToWalkDone", "IdleToWalk", "Walk", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "IdleToRunEv", "Idle", "IdleToRun", "event", 29, 0.14, 0.0, {"event_name": "ToRunning"})
	ok = ok and _link(b, h, w, "IdleToRunDone", "IdleToRun", "Run", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "WalkToRun", "Walk", "Run", "running", 14, 0.16)
	ok = ok and _link(b, h, w, "RunToWalk", "Run", "Walk", "walking", 12, 0.16)
	ok = ok and _link(b, h, w, "WalkToIdle", "Walk", "Idle", "idle", 10, 0.20)
	ok = ok and _link(b, h, w, "RunToIdleDirect", "Run", "Idle", "idle", 11, 0.22)
	ok = ok and _link(b, h, w, "RunBrakeStopEv", "Run", "RunToIdle", "event", 30, 0.16, 0.0, {"event_name": "BrakeStop"})
	ok = ok and _link(b, h, w, "RunToIdleDone", "RunToIdle", "Idle", "finished", 20, 0.18)
	ok = ok and _link(b, h, w, "RunToIdleMove", "RunToIdle", "Run", "running", 18, 0.14)
	ok = ok and _link(b, h, w, "Any_ToSprint", "*", "RunSprint", "sensor:sprint", 20, 0.16, 0.0, {"from_groups": ["Locomotion"], "exclude_from": sprint_4_excl})
	ok = ok and _link(b, h, w, "SprintToRun", "RunSprint", "Run", "running", 14, 0.18)
	ok = ok and _link(b, h, w, "SprintToIdle", "RunSprint", "Idle", "idle", 10, 0.22)
	ok = ok and _link(b, h, w, "StrafeToIdle", "Strafe", "Idle", "idle", 10, 0.18)
	ok = ok and _link(b, h, w, "StrafeToIdleSword", "Strafe", "IdleSword", "event", 14, 0.18, 0.0, {"event_name": "StrafeIdleSword"})
	ok = ok and _link(b, h, w, "Any_EnterStrafe", "*", "Strafe", "event", 24, 0.14, 0.0, {"event_name": "EnterStrafe", "from_groups": ["Locomotion"], "exclude_from": strafe_4_excl})
	for s_dir in ["sensor:walkback", "sensor:walkleft", "sensor:walkright", "sensor:runback", "sensor:runleft", "sensor:runright"]:
		var tag: String = str(s_dir).replace("sensor:", "")
		ok = ok and _link(b, h, w, "Any_Strafe_" + tag, "*", "Strafe", s_dir, 16, 0.15, 0.0, {"from_groups": ["Locomotion"], "exclude_from": strafe_4_excl})

	# Utility events (hotkeys non-overlapping Graph.ADVANCED!)
	ok = ok and _link(b, h, w, "LookAroundEv", "Idle", "LookAround", "event", 30, 0.16, 0.0, {"event_name": "LookAround", "key": "G"})
	ok = ok and _link(b, h, w, "LookAroundDone", "LookAround", "Idle", "finished", 20, 0.16)
	ok = ok and _link(b, h, w, "LookAroundMove", "LookAround", "Run", "running", 22, 0.14)
	ok = ok and _link(b, h, w, "Turn180Ev", "Run", "Turn180", "event", 40, 0.12, 0.0, {"event_name": "Turn180", "key": "R"})
	ok = ok and _link(b, h, w, "Turn180IdleEv", "Idle", "Turn180", "event", 40, 0.12, 0.0, {"event_name": "Turn180"})
	ok = ok and _link(b, h, w, "Turn180Done", "Turn180", "Idle", "finished", 20, 0.15)
	ok = ok and _link(b, h, w, "CycleArchetypeEv", "Idle", "Idle", "event", 5, 0.0, 0.0, {"event_name": "CycleArchetype", "key": "T", "allow_self": true, "self_mode": "continue"})
	ok = ok and _link(b, h, w, "CycleArchetypeSwEv", "IdleSword", "IdleSword", "event", 5, 0.0, 0.0, {"event_name": "CycleArchetype", "allow_self": true, "self_mode": "continue"})
	ok = ok and _link(b, h, w, "ToggleArmInjuryEv", "Idle", "Idle", "event", 5, 0.0, 0.0, {"event_name": "ToggleArmInjury", "key": "U", "allow_self": true, "self_mode": "continue"})
	ok = ok and _link(b, h, w, "ToggleArmInjurySwEv", "IdleSword", "IdleSword", "event", 5, 0.0, 0.0, {"event_name": "ToggleArmInjury", "allow_self": true, "self_mode": "continue"})
	ok = ok and _link(b, h, w, "ToggleArmInjuryRagEv", "Ragdoll", "Ragdoll", "event", 5, 0.0, 0.0, {"event_name": "ToggleArmInjury", "allow_self": true, "self_mode": "continue"})
	ok = ok and _link(b, h, w, "ToggleStrafeIdleEv", "Idle", "Idle", "event", 5, 0.0, 0.0, {"event_name": "ToggleStrafeMode", "key": "M", "allow_self": true, "self_mode": "continue"})
	ok = ok and _link(b, h, w, "ToggleStrafeSwEv", "IdleSword", "IdleSword", "event", 5, 0.0, 0.0, {"event_name": "ToggleStrafeMode", "allow_self": true, "self_mode": "continue"})
	ok = ok and _link(b, h, w, "ToggleStrafeStrEv", "Strafe", "Strafe", "event", 5, 0.0, 0.0, {"event_name": "ToggleStrafeMode", "allow_self": true, "self_mode": "continue"})
	ok = ok and _link(b, h, w, "StrafeDrawEv", "Strafe", "StrafeSwordDraw", "event", 70, 0.12, 0.0, {"event_name": "StrafeDraw"})
	ok = ok and _link(b, h, w, "StrafeSheathEv", "Strafe", "StrafeSwordSheath", "event", 70, 0.12, 0.0, {"event_name": "StrafeSheath"})
	ok = ok and _link(b, h, w, "StrafeAttackEv", "Strafe", "StrafeSwordAttack", "event", 70, 0.10, 0.0, {"event_name": "HeavyAttack"})
	ok = ok and _link(b, h, w, "Any_StrafeActionDone", "*", "Strafe", "event", 30, 0.15, 0.0, {"event_name": "StrafeActionDone", "from_groups": ["Locomotion/Strafe"], "exclude_from": ["Strafe", "StrafeForward", "StrafeRight", "StrafeBack", "StrafeLeft"]})

	# Weapon Draw / Sheath (E)
	ok = ok and _link(b, h, w, "DrawSwordEv", "Idle", "SwordDraw", "event", 60, 0.12, 0.0, {"event_name": "WeaponToggle", "key": "E"})
	ok = ok and _link(b, h, w, "DrawDone", "SwordDraw", "IdleSword", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "SheathSwordEv", "IdleSword", "SwordSheath", "event", 60, 0.12, 0.0, {"event_name": "WeaponToggle"})
	ok = ok and _link(b, h, w, "SheathDone", "SwordSheath", "Idle", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "IdleSwordToIdle", "IdleSword", "Idle", "var_eq:WeaponDrawn", 15, 0.18, 0.0)

	# Cover (Q / sensor:crouch / sensor:sneak)
	ok = ok and _link(b, h, w, "Any_ToggleCover", "*", "IntoCover", "event", 52, 0.15, 0.0, {"event_name": "ToggleCover", "key": "Q", "from_groups": ["Locomotion"], "exclude_from": cover_5_excl})
	ok = ok and _link(b, h, w, "IdleCrouch", "Idle", "InCover", "sensor:crouch", 22, 0.16)
	ok = ok and _link(b, h, w, "IdleSneak", "Idle", "InCover", "sensor:sneak", 22, 0.16)
	ok = ok and _link(b, h, w, "IntoCoverDoneCrouch", "IntoCover", "InCover", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "CoverToStand", "InCover", "CoverStanding", "var_eq:CoverCrouched", 30, 0.16, 0.0)
	ok = ok and _link(b, h, w, "StandToCover", "CoverStanding", "InCover", "var_eq:CoverCrouched", 30, 0.16, 1.0)
	ok = ok and _link(b, h, w, "Any_OutCover", "*", "OutOfCover", "event", 52, 0.18, 0.0, {"event_name": "ToggleCover", "from_groups": ["Cover"], "exclude_from": ["IntoCover", "InCoverIdle", "InCoverWalk", "CoverStandingIdle", "CoverStandingWalk", "OutOfCover"]})
	ok = ok and _link(b, h, w, "OutCoverRun", "InCover", "OutOfCover", "sensor:sprint", 24, 0.18)
	ok = ok and _link(b, h, w, "OutCoverDone", "OutOfCover", "Idle", "finished", 25, 0.20)

	# Parkour (Vault / Climb / Jump / Fall / HardLand / DiveRoll / WebSwing / SlopeSlide)
	ok = ok and _link(b, h, w, "Any_LowLedge", "*", "VaultWall", "sensor:low_ledge", 72, 0.10, 0.0, {"from_groups": ["Locomotion"], "exclude_from": parkour_entry_excl})
	ok = ok and _link(b, h, w, "Any_HighLedge", "*", "ClimbUp", "sensor:high_ledge", 72, 0.10, 0.0, {"from_groups": ["Locomotion"], "exclude_from": parkour_entry_excl})
	ok = ok and _link(b, h, w, "Any_IdleToJumpSpot", "*", "JumpSpot", "jumping", 50, 0.08, 0.0, {"from_groups": ["Locomotion"], "exclude_from": ["LookAround", "IdleToWalk", "IdleToRun", "Walk", "Run", "RunSprint", "RunToIdle", "Turn180", "Strafe"] + strafe_aux})
	ok = ok and _link(b, h, w, "Any_RunJump", "*", "RunJump", "jumping", 50, 0.08, 0.0, {"from_groups": ["Locomotion"], "exclude_from": ["Idle", "IdleSword"] + parkour_entry_excl})
	ok = ok and _link(b, h, w, "Any_Roll", "*", "RunDiveRoll", "sensor:roll", 68, 0.08, 0.0, {"from_groups": ["Locomotion"], "exclude_from": parkour_entry_excl})
	ok = ok and _link(b, h, w, "Any_Dodge", "*", "RunDiveRoll", "event", 64, 0.08, 0.0, {"event_name": "Dodge", "key": "F", "from_groups": ["Locomotion"], "exclude_from": parkour_entry_excl})
	ok = ok and _link(b, h, w, "VaultDone", "VaultWall", "Idle", "finished", 25, 0.15)
	ok = ok and _link(b, h, w, "Any_VaultOver", "*", "VaultOver", "event", 70, 0.10, 0.0, {"event_name": "VaultOver", "key": "O", "from_groups": ["Locomotion"], "exclude_from": parkour_entry_excl})
	ok = ok and _link(b, h, w, "Any_LadderMount", "*", "LadderMount", "event", 66, 0.10, 0.0, {"event_name": "LadderMount", "key": "N", "from_groups": ["Locomotion"], "exclude_from": parkour_entry_excl})
	ok = ok and _link(b, h, w, "VaultOverDone", "VaultOver", "Idle", "finished", 25, 0.15)
	ok = ok and _link(b, h, w, "ClimbEv", "Idle", "ClimbJumpUp", "event", 60, 0.08, 0.0, {"event_name": "Climb", "key": "P"})
	ok = ok and _link(b, h, w, "ClimbGrab", "ClimbJumpUp", "ClimbHang", "finished", 25, 0.08)
	ok = ok and _link(b, h, w, "ClimbUpEv", "ClimbHang", "ClimbUp", "event", 30, 0.14, 0.0, {"event_name": "Continue"})
	ok = ok and _link(b, h, w, "HangShimmyLEv", "ClimbHang", "HangShimmyLeft", "event", 34, 0.10, 0.0, {"event_name": "ShimmyLeft"})
	ok = ok and _link(b, h, w, "HangShimmyLHeld", "ClimbHang", "HangShimmyLeft", "held:left", 28, 0.10)
	ok = ok and _link(b, h, w, "HangShimmyREv", "ClimbHang", "HangShimmyRight", "event", 34, 0.10, 0.0, {"event_name": "ShimmyRight"})
	ok = ok and _link(b, h, w, "HangShimmyRHeld", "ClimbHang", "HangShimmyRight", "held:right", 28, 0.10)
	ok = ok and _link(b, h, w, "ShimmyLToREv", "HangShimmyLeft", "HangShimmyRight", "event", 34, 0.10, 0.0, {"event_name": "ShimmyRight"})
	ok = ok and _link(b, h, w, "ShimmyLToRHeld", "HangShimmyLeft", "HangShimmyRight", "held:right", 28, 0.10)
	ok = ok and _link(b, h, w, "ShimmyRToLEv", "HangShimmyRight", "HangShimmyLeft", "event", 34, 0.10, 0.0, {"event_name": "ShimmyLeft"})
	ok = ok and _link(b, h, w, "ShimmyRToLHeld", "HangShimmyRight", "HangShimmyLeft", "held:left", 28, 0.10)
	ok = ok and _link(b, h, w, "ShimmyLStopEv", "HangShimmyLeft", "ClimbHang", "event", 32, 0.10, 0.0, {"event_name": "ShimmyStop"})
	ok = ok and _link(b, h, w, "ShimmyLStopRel", "HangShimmyLeft", "ClimbHang", "released:left", 24, 0.10)
	ok = ok and _link(b, h, w, "ShimmyRStopEv", "HangShimmyRight", "ClimbHang", "event", 32, 0.10, 0.0, {"event_name": "ShimmyStop"})
	ok = ok and _link(b, h, w, "ShimmyRStopRel", "HangShimmyRight", "ClimbHang", "released:right", 24, 0.10)
	ok = ok and _link(b, h, w, "Any_ClimbFromHangEv", "*", "ClimbFromHang", "event", 36, 0.14, 0.0, {"event_name": "ClimbFromHang", "from_groups": ["Parkour/Hang"], "exclude_from": ["ClimbJumpUp", "ClimbFromHang"]})
	ok = ok and _link(b, h, w, "Any_ClimbFromHangJump", "*", "ClimbFromHang", "pressed:jump", 30, 0.14, 0.0, {"from_groups": ["Parkour/Hang"], "exclude_from": ["ClimbJumpUp", "ClimbFromHang"]})
	ok = ok and _link(b, h, w, "ClimbFromHangDone", "ClimbFromHang", "Idle", "finished", 25, 0.15)
	ok = ok and _link(b, h, w, "LadderMountDone", "LadderMount", "LadderIdle", "finished", 25, 0.12)
	ok = ok and _link(b, h, w, "LadderUpEv", "LadderIdle", "LadderClimbUp", "event", 34, 0.10, 0.0, {"event_name": "LadderUp"})
	ok = ok and _link(b, h, w, "LadderUpHeld", "LadderIdle", "LadderClimbUp", "held:forward", 28, 0.10)
	ok = ok and _link(b, h, w, "LadderPauseEv", "LadderClimbUp", "LadderIdle", "event", 32, 0.10, 0.0, {"event_name": "LadderPause"})
	ok = ok and _link(b, h, w, "LadderPauseRel", "LadderClimbUp", "LadderIdle", "released:forward", 24, 0.10)
	ok = ok and _link(b, h, w, "Any_LadderTopOut", "*", "LadderTopOut", "event", 42, 0.14, 0.0, {"event_name": "LadderTopOut", "from_groups": ["Parkour/Ladder"], "exclude_from": ["LadderMount", "LadderTopOut"]})
	ok = ok and _link(b, h, w, "Any_DropDownEv", "*", "DropDown", "event", 35, 0.12, 0.0, {"event_name": "DropDown", "from_groups": ["Parkour/Hang", "Parkour/Ladder"], "exclude_from": ["ClimbJumpUp", "ClimbFromHang", "LadderMount", "LadderTopOut"]})
	ok = ok and _link(b, h, w, "Any_DropDownCrouch", "*", "DropDown", "pressed:crouch", 29, 0.12, 0.0, {"from_groups": ["Parkour/Hang", "Parkour/Ladder"], "exclude_from": ["ClimbJumpUp", "ClimbFromHang", "LadderMount", "LadderTopOut"]})
	ok = ok and _link(b, h, w, "LadderTopOutDone", "LadderTopOut", "Idle", "finished", 25, 0.15)
	ok = ok and _link(b, h, w, "ClimbUpDone", "ClimbUp", "Idle", "finished", 25, 0.15)
	ok = ok and _link(b, h, w, "DropDone", "DropDown", "Idle", "finished", 25, 0.15)
	ok = ok and _link(b, h, w, "Any_AirToFall", "*", "Falling", "airborne", 30, 0.12, 0.0, {"from_groups": ["Parkour/Air"], "exclude_from": ["Falling", "LandStop", "LandRun", "LandHard", "RunDiveRoll", "WebSwing", "SlopeSlide", "SlopeSlideExit"]})
	ok = ok and _link(b, h, w, "FallHard", "Falling", "LandHard", "var_eq:HardLandReady", 50, 0.08, 1.0)
	ok = ok and _link(b, h, w, "FallLandStop", "Falling", "LandStop", "landed", 42, 0.10)
	ok = ok and _link(b, h, w, "FallLandRun", "Falling", "LandRun", "grounded", 36, 0.10)
	ok = ok and _link(b, h, w, "LandStopDone", "LandStop", "Idle", "finished", 20, 0.15)
	ok = ok and _link(b, h, w, "LandRunDone", "LandRun", "Run", "finished", 20, 0.15)
	ok = ok and _link(b, h, w, "LandHardDone", "LandHard", "Idle", "finished", 20, 0.15)
	ok = ok and _link(b, h, w, "RollDone", "RunDiveRoll", "Idle", "finished", 20, 0.14)
	ok = ok and _link(b, h, w, "Any_WebSwing", "*", "WebSwing", "event", 74, 0.10, 0.0, {"event_name": "WebSwing", "key": "Y", "from_groups": ["Locomotion", "Parkour/Air"], "exclude_from": web_excl})
	ok = ok and _link(b, h, w, "WebSwingNext", "WebSwing", "WebSwing", "event", 76, 0.06, 0.0, {"event_name": "NextSwing", "allow_self": true, "self_mode": "continue"})
	ok = ok and _link(b, h, w, "WebSwingRelEv", "WebSwing", "Falling", "event", 78, 0.12, 0.0, {"event_name": "WebSwingRelease"})
	ok = ok and _link(b, h, w, "WebSwingRelJump", "WebSwing", "Falling", "pressed:jump", 72, 0.12)
	ok = ok and _link(b, h, w, "Any_SlopeSlide", "*", "SlopeSlide", "event", 74, 0.12, 0.0, {"event_name": "StartSlide", "key": "Z", "from_groups": ["Locomotion", "Parkour/Air"], "exclude_from": slide_excl})
	ok = ok and _link(b, h, w, "SlideDoneEv", "SlopeSlide", "SlopeSlideExit", "event", 40, 0.14, 0.0, {"event_name": "SlideDone"})
	ok = ok and _link(b, h, w, "SlideJump", "SlopeSlide", "JumpSpot", "pressed:jump", 55, 0.10)
	ok = ok and _link(b, h, w, "SlideExitDone", "SlopeSlideExit", "Idle", "finished", 25, 0.18)

	# Melee Entry from Locomotion via scoped AnyState (J=LightAttack, K=HeavyAttack, L=ChainExtend, H=Shove)
	ok = ok and _link(b, h, w, "Any_LightAttack", "*", "MeleeKick", "event", 66, 0.08, 0.0, {"event_name": "LightAttack", "key": "J", "from_groups": ["Locomotion"], "exclude_from": loco_non_sources})
	ok = ok and _link(b, h, w, "Any_HeavyAttack", "*", "SwordAttack", "event", 68, 0.08, 0.0, {"event_name": "HeavyAttack", "key": "K", "from_groups": ["Locomotion"], "exclude_from": loco_non_sources + ["Strafe"]})
	ok = ok and _link(b, h, w, "Any_ChainExtend", "*", "SwordExtend", "event", 68, 0.08, 0.0, {"event_name": "ChainExtend", "key": "L", "from_groups": ["Locomotion"], "exclude_from": ["LookAround", "IdleToWalk", "IdleToRun", "Walk", "Run", "RunSprint", "RunToIdle", "Turn180", "Strafe"] + strafe_aux})
	ok = ok and _link(b, h, w, "Any_Shove", "*", "WallPush", "event", 58, 0.10, 0.0, {"event_name": "Shove", "key": "H", "from_groups": ["Locomotion"], "exclude_from": ["LookAround", "IdleToWalk", "IdleToRun", "Walk", "Run", "RunSprint", "RunToIdle", "Turn180", "Strafe"] + strafe_aux})
	ok = ok and _link(b, h, w, "WallPushDone", "WallPush", "Idle", "finished", 20, 0.15)

	# 4-Phase Cancel Window Transitions (normalized u in [0,1], clip-length & FatigueSpeedScale independent!)
	var u_start_end := 0.22
	var u_chain_beg := 0.38
	var u_chain_end := 0.65
	# Phase 0: Startup cancel [0.00 .. 0.22] -> Dodge (RunDiveRoll)
	ok = ok and _link(b, h, w, "Any_MeleeStartupDodge", "*", "RunDiveRoll", "event", 80, 0.08, 0.0, {"event_name": "Dodge", "trigger_exit": u_start_end, "trigger_normalized": true, "from_groups": ["MeleeCombat"], "exclude_from": melee_non_hosts})
	# Phase 1: Active lock [0.22 .. 0.38] -> NO player attack/move cancels; only Ragdoll (95) interrupts!
	# Phase 2: HitConfirm / Chain [0.38 .. 0.65] (kept explicit per attack host)
	ok = ok and _link(b, h, w, "MeleeKick_ChainKick", "MeleeKick", "MeleeKick", "event", 78, 0.08, 0.0, {"event_name": "LightAttack", "trigger_enter": u_chain_beg, "trigger_exit": u_chain_end, "trigger_normalized": true, "allow_self": true, "self_mode": "reset"})
	ok = ok and _link(b, h, w, "MeleeKick_ChainHeavy", "MeleeKick", "SwordAttack", "event", 79, 0.08, 0.0, {"event_name": "HeavyAttack", "trigger_enter": u_chain_beg, "trigger_exit": u_chain_end, "trigger_normalized": true})
	ok = ok and _link(b, h, w, "SwordAttack_ChainExtend", "SwordAttack", "SwordExtend", "event", 79, 0.08, 0.0, {"event_name": "ChainExtend", "trigger_enter": u_chain_beg, "trigger_exit": u_chain_end, "trigger_normalized": true})
	ok = ok and _link(b, h, w, "SwordExtend_ChainLoop", "SwordExtend", "SwordExtend", "event", 79, 0.08, 0.0, {"event_name": "ChainExtend", "trigger_enter": u_chain_beg, "trigger_exit": u_chain_end, "trigger_normalized": true, "allow_self": true, "self_mode": "reset"})
	# Phase 3: Recovery cancel [0.65 .. 1.00] (shared via scoped AnyState on MeleeCombat hosts)
	ok = ok and _link(b, h, w, "Any_MeleeRecSprint", "*", "RunSprint", "sensor:sprint", 74, 0.14, 0.0, {"trigger_enter": u_chain_end, "trigger_normalized": true, "from_groups": ["MeleeCombat"], "exclude_from": melee_non_hosts})
	ok = ok and _link(b, h, w, "Any_MeleeRecRun", "*", "Run", "running", 72, 0.14, 0.0, {"trigger_enter": u_chain_end, "trigger_normalized": true, "from_groups": ["MeleeCombat"], "exclude_from": melee_non_hosts})
	ok = ok and _link(b, h, w, "Any_MeleeRecWalk", "*", "Walk", "walking", 70, 0.14, 0.0, {"trigger_enter": u_chain_end, "trigger_normalized": true, "from_groups": ["MeleeCombat"], "exclude_from": melee_non_hosts})
	ok = ok and _link(b, h, w, "Any_MeleeRecCover", "*", "IntoCover", "event", 75, 0.12, 0.0, {"event_name": "ToggleCover", "trigger_enter": u_chain_end, "trigger_normalized": true, "from_groups": ["MeleeCombat"], "exclude_from": melee_non_hosts})
	ok = ok and _link(b, h, w, "MeleeKick_Done", "MeleeKick", "Idle", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "SwordAttack_Done", "SwordAttack", "IdleSword", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "SwordExtend_Done", "SwordExtend", "IdleSword", "finished", 25, 0.14)

	# HAT-native Generators: Docking warp (Cover / Vault / Climb) & N-clip Pose Matching recovery
	ok = ok and _g(b, h, w, {"op": "generator", "id": "IntoCover", "kind": "docking", "clips": ["IntoCover"], "params": {"u_start": 0.0, "u_end": 0.92, "rot_end": 0.85, "warp_y": false, "warp_rotation": true}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "VaultWall", "kind": "docking", "clips": ["ALS_Mantle_1m"], "params": {"u_start": 0.0, "u_end": 0.78, "xz_start": 0.24, "xz_end": 0.78, "y_start": 0.18, "y_end": 0.76, "anim_span_fwd": 0.787, "anim_span_y": 1.212, "lock_xz_end": 0.22, "lock_y_start": 0.20, "lock_y_end": 0.42, "rot_end": 0.20, "warp_y": true, "warp_rotation": true, "no_collision": true}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "VaultOver", "kind": "docking", "clips": ["VaultLowWallIdle"], "params": {"u_start": 0.14, "u_end": 0.72, "warp_y": false, "warp_rotation": true, "no_collision": true}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "ClimbJumpUp", "kind": "docking", "clips": ["ClimbJumpUp"], "params": {"u_start": 0.25, "u_end": 0.98, "xz_start": 0.25, "xz_end": 0.95, "y_start": 0.30, "y_end": 0.98, "warp_y": true, "warp_rotation": true, "no_collision": true}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "ClimbFromHang", "kind": "docking", "clips": ["ClimbUp"], "params": {"u_start": 0.35, "u_end": 0.85, "xz_start": 0.35, "xz_end": 0.85, "y_start": 0.50, "y_end": 0.85, "warp_y": true, "warp_rotation": true, "no_collision": true}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "DropDown", "kind": "docking", "clips": ["DropDown"], "params": {"u_start": 0.05, "u_end": 0.55, "warp_y": true, "warp_rotation": false, "no_collision": true}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "LadderMount", "kind": "docking", "clips": ["ClimbJumpUp"], "params": {"u_start": 0.25, "u_end": 0.98, "xz_start": 0.25, "xz_end": 0.95, "y_start": 0.30, "y_end": 0.98, "warp_y": true, "warp_rotation": true, "no_collision": true}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "LadderTopOut", "kind": "docking", "clips": ["ClimbUp"], "params": {"u_start": 0.35, "u_end": 0.85, "xz_start": 0.35, "xz_end": 0.85, "y_start": 0.50, "y_end": 0.85, "warp_y": true, "warp_rotation": true, "no_collision": true}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "ClimbUp", "kind": "docking", "clips": ["ALS_Mantle_2m"], "params": {"u_start": 0.0, "u_end": 0.86, "xz_start": 0.45, "xz_end": 0.86, "y_start": 0.10, "y_end": 0.86, "anim_span_fwd": 0.787, "anim_span_y": 2.424, "lock_xz_end": 0.20, "lock_y_start": 0.14, "lock_y_end": 0.28, "rot_end": 0.20, "warp_y": true, "warp_rotation": true, "no_collision": true}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "RecoverFront", "kind": "pose_matching", "clips": ["ALS_GetUp_Front", "ALS_GetUp_Back"], "params": {"blend_sec": 0.25}})
	ok = ok and _g(b, h, w, {"op": "generator", "id": "RecoverBack", "kind": "pose_matching", "clips": ["ALS_GetUp_Back", "ALS_GetUp_Front"], "params": {"blend_sec": 0.25}})

	# Physics Ragdoll & 2-Way Recover (highest priority 95 so it overrides Active lock!)
	ok = ok and _link(b, h, w, "CollapseSensor", "*", "Ragdoll", "sensor:collapse", 95, 0.08)
	ok = ok and _link(b, h, w, "ImpactRagdollEv", "*", "Ragdoll", "event", 95, 0.08, 0.0, {"event_name": "ImpactRagdoll"})

	# Hit Reactions & NM Active-Balance Pushback (69 fan-in edges -> 3 scoped AnyState edges!)
	ok = ok and _link(b, h, w, "Any_HitLight", "*", "HitStaggerLight", "event", 86, 0.06, 0.0, {"event_name": "HitLight", "from_groups": ["Locomotion", "Cover", "MeleeCombat"], "exclude_from": hit_excl})
	ok = ok and _link(b, h, w, "Any_HitHeavy", "*", "HitStaggerHeavy", "event", 88, 0.06, 0.0, {"event_name": "HitHeavy", "from_groups": ["Locomotion", "Cover", "MeleeCombat"], "exclude_from": hit_excl})
	ok = ok and _link(b, h, w, "Any_HitNMPush", "*", "NMStagger", "event", 89, 0.06, 0.0, {"event_name": "HitNMPush", "from_groups": ["Locomotion", "Cover", "MeleeCombat"], "exclude_from": hit_excl})
	ok = ok and _link(b, h, w, "HitL_EscalateH", "HitStaggerLight", "HitStaggerHeavy", "event", 88, 0.06, 0.0, {"event_name": "HitHeavy"})
	ok = ok and _link(b, h, w, "HitLDone", "HitStaggerLight", "Idle", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "HitHDone", "HitStaggerHeavy", "Idle", "finished", 25, 0.14)
	ok = ok and _link(b, h, w, "NMStaggerRecoverSword", "NMStagger", "IdleSword", "event", 40, 0.20, 0.0, {"event_name": "NMRecoverSword"})
	ok = ok and _link(b, h, w, "NMStaggerRecoverIdle", "NMStagger", "Idle", "event", 38, 0.20, 0.0, {"event_name": "NMRecoverIdle"})

	# Overhead Lift, Carry & Vault-Wall Throw (V=Pickup, B=Throw)
	ok = ok and _link(b, h, w, "Any_PickupBody", "*", "PickupBody", "event", 74, 0.12, 0.0, {"event_name": "PickupBody", "key": "V", "from_groups": ["Locomotion"], "exclude_from": loco_non_sources})
	ok = ok and _link(b, h, w, "PickupToCarry", "PickupBody", "CarryIdle", "finished", 30, 0.14)
	ok = ok and _link(b, h, w, "CarryIdleWalk", "CarryIdle", "CarryWalk", "walking", 20, 0.14)
	ok = ok and _link(b, h, w, "CarryIdleRun", "CarryIdle", "CarryWalk", "running", 22, 0.14)
	ok = ok and _link(b, h, w, "CarryIdleSprint", "CarryIdle", "CarryWalk", "sensor:sprint", 24, 0.14)
	ok = ok and _link(b, h, w, "CarryWalkIdle", "CarryWalk", "CarryIdle", "idle", 20, 0.16)
	ok = ok and _link(b, h, w, "Any_CarryThrow", "*", "ThrowBody", "event", 85, 0.10, 0.0, {"event_name": "ThrowBody", "key": "B", "from_groups": ["MeleeCombat/Carry"], "exclude_from": ["PickupBody", "ThrowBody"]})
	ok = ok and _link(b, h, w, "ThrowDone", "ThrowBody", "Idle", "finished", 25, 0.16)
	ok = ok and _link(b, h, w, "RiseFront", "Ragdoll", "RecoverFront", "sensor:rise_front", 90, 0.15)
	ok = ok and _link(b, h, w, "RiseBack", "Ragdoll", "RecoverBack", "sensor:rise_back", 90, 0.15)
	ok = ok and _link(b, h, w, "ReleaseAir", "Ragdoll", "Falling", "sensor:release_air", 90, 0.15)
	ok = ok and _link(b, h, w, "RecoverFrontDone", "RecoverFront", "Idle", "finished", 25, 0.16)
	ok = ok and _link(b, h, w, "RecoverBackDone", "RecoverBack", "Idle", "finished", 25, 0.16)

	ok = ok and _g(b, h, w, {"op": "start", "id": "Idle"})
	if not ok:
		w.free()
		return false

	var unreach := Graph.unreachable(b.actor.graph)
	if not unreach.is_empty():
		push_error("Unreachable states in Grand: " + str(unreach))
		w.free()
		return false
	if h.steps.size() > History.LIMIT:
		push_error("History step limit exceeded: %d > %d" % [h.steps.size(), History.LIMIT])
		w.free()
		return false

	h.configure({"label": "Grand · Hero MotionStudio", "color": "65ffcf", "seconds": 1.2})
	var hist_dir := ProjectSettings.globalize_path(History.DIR)
	DirAccess.make_dir_recursive_absolute(hist_dir)
	var f := FileAccess.open(hist_dir.path_join("Grand.json"), FileAccess.WRITE)
	if f == null:
		push_error("Failed to open Grand.json for write")
		w.free()
		return false
	f.store_string(JSON.stringify(h.document(), "  ", false, true))
	f.close()

	var h_check := History.new()
	var h_err := h_check.read_file("Grand.json")
	if h_err != "":
		push_error("Grand.json failed History.read_file: " + h_err)
		w.free()
		return false

	# Export Authoring v6 SSOT
	var g: Dictionary = b.actor.graph.duplicate(true)
	var v6 := Codec.graph_to_v6_st_and_layout(g, "st_grand", "Grand")
	var st_doc: Dictionary = v6.st
	var layout_doc: Dictionary = v6.layout
	var clips_map := {}
	for slot in b.bindings:
		var cname := str(b.bindings[slot])
		clips_map[cname] = cname
	for c_all in ["WalkStrafeForward", "WalkStrafeBack", "WalkStrafeLeft", "WalkStrafeRight", "SwordRun", "InAirToLandHard", "InAirFromBigJump", "MeleeKick0", "MeleeKick90", "MeleeKick180", "MeleeKick270", "SwordAttack0", "SwordAttack90", "SwordAttack180", "SwordAttack270", "SwordExtend", "SwordExtend01", "SwordExtend02", "ALS_GetUp_Front", "ALS_GetUp_Back", "ALS_Mantle_1m", "ALS_Mantle_2m", "VaultLowWallIdle", "WallHangShuffleLeft", "WallClimbUp", "OverheadPickup", "OverheadCarryIdle", "OverheadCarryWalk", "OverheadThrow"]:
		clips_map[c_all] = c_all

	var char_doc := {
		"format": Codec.FORMAT_ID,
		"kind": "Character",
		"version": Codec.SCHEMA_VERSION,
		"id": "char_grand",
		"name": "Grand",
		"asset": "Hero",
		"skeleton": "sk_hero",
		"st": "st_grand",
		"bt": null,
		"ragdoll": "ragdoll_hero",
		"script": "res://scripts/grand_behavior.gd",
		"runSpeed": 5.5,
		"rig": g.get("rig", {}).duplicate(true),
		"attachments": g.get("attachments", {}).duplicate(true),
		"animationSets": g.get("animation_sets", {}).duplicate(true),
		"animationBundles": g.get("animation_bundles", {}).duplicate(true),
		"activeAnimSet": str(g.get("active_anim_set", "StreetBrawler")),
		"activeAnimBundle": str(g.get("active_anim_bundle", "BaseExploration")),
		"bindings": b.bindings.duplicate(true),
		"clips": clips_map,
	}

	var mod_doc := {
		"version": 6,
		"kind": "Modifiers",
		"order": ["nm_balance_grand", "nm_drive_grand", "nm_protect_grand"],
		"modifiers": {
			"nm_balance_grand": {
				"type": "NM.ActiveBalance",
				"version": 1,
				"name": "Grand Active Balance",
				"enabled": true,
				"alpha": 1.0,
				"rootBone": "Pelvis",
				"states": ["NMStagger"],
				"parameters": {
					"stiffness": 58.0,
					"damping": 6.5,
					"maxTorque": 70.0,
					"uprightTorque": 110.0,
					"supportStiffness": 760.0,
					"supportDamping": 92.0,
					"footDrag": 2.4,
					"gravityComp": 0.78,
				},
			},
			"nm_drive_grand": {
				"type": "NM.PoweredDrive",
				"version": 1,
				"name": "Grand Powered Drive",
				"enabled": true,
				"alpha": 1.0,
				"rootBone": "Pelvis",
				"states": ["Ragdoll"],
				"parameters": {
					"stiffness": 26.0,
					"damping": 4.5,
					"maxTorque": 36.0,
					"gravityComp": 0.55,
				},
			},
			"nm_protect_grand": {
				"type": "NM.Protect",
				"version": 1,
				"name": "Grand Ragdoll Protect",
				"enabled": true,
				"alpha": 1.0,
				"rootBone": "Ribcage",
				"states": ["Ragdoll"],
				"parameters": {
					"stiffness": 45.0,
					"damping": 3.2,
					"maxTorque": 24.0,
					"fallSpeed": 120.0,
				},
			},
		},
	}

	var pv6 := Codec.graph_to_v6_st_and_layout(g, "st_grand_partner", "Grand Partner")
	var pst_doc: Dictionary = pv6.st
	var playout_doc: Dictionary = pv6.layout

	var partner_doc: Dictionary = char_doc.duplicate(true)
	partner_doc["id"] = "char_grand_partner"
	partner_doc["name"] = "Grand Partner"
	partner_doc["st"] = "st_grand_partner"
	partner_doc["activeAnimSet"] = "Bladesman"
	partner_doc["activeAnimBundle"] = "CombatSword"
	if partner_doc.has("attachments") and partner_doc["attachments"].has("Broadsword"):
		partner_doc["attachments"]["Broadsword"]["asset"] = "res://props/kendo_sword_dark.scn"

	_write_utf8("res://Content/StateMachines/Grand.st.json", Codec.stringify_canonical(st_doc))
	_write_utf8("res://Content/Layouts/Grand.layout.json", Codec.stringify_canonical(layout_doc))
	_write_utf8("res://Content/Characters/Grand.character.json", Codec.stringify_canonical(char_doc))
	_write_utf8("res://Content/Modifiers/Grand.modifiers.json", Codec.stringify_canonical(mod_doc))
	_write_utf8("res://Content/StateMachines/GrandPartner.st.json", Codec.stringify_canonical(pst_doc))
	_write_utf8("res://Content/Layouts/GrandPartner.layout.json", Codec.stringify_canonical(playout_doc))
	_write_utf8("res://Content/Characters/GrandPartner.character.json", Codec.stringify_canonical(partner_doc))
	_write_utf8("res://Content/Modifiers/GrandPartner.modifiers.json", Codec.stringify_canonical(mod_doc))

	var vst := Codec.validate_st(st_doc)
	var vlay := Codec.validate_layout(layout_doc)
	var vpst := Codec.validate_st(pst_doc)
	var vplay := Codec.validate_layout(playout_doc)
	var vch := Codec.validate_character(char_doc, {"st_grand": true}, {"ragdoll_hero": true})
	var vpch := Codec.validate_character(partner_doc, {"st_grand_partner": true}, {"ragdoll_hero": true})
	var vscr := Codec.validate_script_contract(st_doc, "res://scripts/grand_behavior.gd", char_doc)
	var vmod := ModCodec.parse_document(mod_doc, ModCodec.known_states_from_st(st_doc))

	var state_cnt: int = g.nodes.size()
	var edge_cnt: int = g.edges.size()
	var step_cnt: int = h.steps.size()
	w.free()

	if not vst.ok or not vlay.ok or not vpst.ok or not vplay.ok or not vch.ok or not vpch.ok or not vscr.is_empty() or not vmod.ok:
		push_error("v6 validation failed: st=%s lay=%s pst=%s play=%s ch=%s pch=%s scr=%s mod=%s" % [str(vst), str(vlay), str(vpst), str(vplay), str(vch), str(vpch), str(vscr), str(vmod)])
		return false

	print("BUILT Grand.json steps=%d/%d states=%d edges=%d unreach=0" % [step_cnt, History.LIMIT, state_cnt, edge_cnt])
	print("  kick=%.3fs atk=%.3fs ext=%.3fs" % [kick_len, atk_len, ext_len])
	return true

func run() -> void:
	if not _build_hero_ragdoll():
		quit(1); return
	if not _build_kendo_props():
		quit(1); return
	if not _build_course_stage():
		quit(1); return
	if not _build_grand_history_and_v6():
		quit(1); return
	var ck := Cooker.cook_changed(false)
	if not bool(ck.get("ok", false)):
		push_error("MotionCooker failed: " + str(ck))
		quit(1); return
	print("COOK OK: chars=%d ragdolls=%d" % [int(ck.get("character_count", 0)), int(ck.get("ragdoll_count", 0))])
	quit(0)
