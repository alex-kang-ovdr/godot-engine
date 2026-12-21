class_name YebisShowcaseStages
extends RefCounted

## Feature-tailored 3D showcase stage builders modeled after YEBIS, UE5, and Unity 6 optical demos.
## Uses extracted local CC0 characters/props, Khronos PBR sample GLBs, and Poly Haven CC0 HDRIs & PBR textures.

const ASSETS_ROOT := "res://demo/assets/"
const LOCAL_MODELS := ASSETS_ROOT + "models/local/"
const KHRONOS_MODELS := ASSETS_ROOT + "models/khronos/"
const HDRI_DIR := ASSETS_ROOT + "hdri/"
const TEX_DIR := ASSETS_ROOT + "textures/"

var _packed_cache: Dictionary = {}
var _mat_cache: Dictionary = {}
var _sky_cache: Dictionary = {}


func clear_caches() -> void:
	_packed_cache.clear()
	_mat_cache.clear()
	_sky_cache.clear()


func make_solid_pbr(albedo: Color, metallic: float, roughness: float, emission: Color = Color.BLACK, emission_energy: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = albedo
	m.metallic = metallic
	m.roughness = roughness
	if emission_energy > 0.0:
		m.emission_enabled = true
		m.emission = emission
		m.emission_energy_multiplier = emission_energy
	return m


func make_textured_pbr(tex_name: String, uv_scale: Vector3 = Vector3(6.0, 6.0, 1.0), roughness_mul: float = 1.0, metallic: float = 0.0, tint: Color = Color.WHITE, normal_strength: float = 1.0) -> StandardMaterial3D:
	var cache_key := "%s_%s_%.2f_%.2f_%.2f_%s" % [tex_name, str(uv_scale), roughness_mul, metallic, normal_strength, tint.to_html()]
	if _mat_cache.has(cache_key):
		return _mat_cache[cache_key]

	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.metallic = metallic
	m.roughness = clampf(roughness_mul, 0.02, 1.0)
	m.uv1_scale = uv_scale
	m.uv1_triplanar = false

	var base := "%s%s/%s" % [TEX_DIR, tex_name, tex_name]
	var diff_path := base + "_diff_1k.jpg"
	var nor_path := base + "_nor_gl_1k.jpg"
	var rough_path := base + "_rough_1k.jpg"

	if ResourceLoader.exists(diff_path):
		m.albedo_texture = load(diff_path)
	if ResourceLoader.exists(nor_path):
		m.normal_enabled = true
		m.normal_texture = load(nor_path)
		m.normal_scale = normal_strength
	if ResourceLoader.exists(rough_path):
		m.roughness_texture = load(rough_path)

	_mat_cache[cache_key] = m
	return m


func make_hdri_sky(hdr_filename: String, energy: float = 1.0) -> Sky:
	var cache_key := "%s_%.2f" % [hdr_filename, energy]
	if _sky_cache.has(cache_key):
		return _sky_cache[cache_key]

	var hdr_path := HDRI_DIR + hdr_filename
	var sky := Sky.new()
	if ResourceLoader.exists(hdr_path):
		var pan := PanoramaSkyMaterial.new()
		pan.panorama = load(hdr_path)
		pan.energy_multiplier = energy
		sky.sky_material = pan
	else:
		var proc := ProceduralSkyMaterial.new()
		proc.sky_top_color = Color(0.05, 0.08, 0.16)
		proc.sky_horizon_color = Color(0.22, 0.28, 0.42)
		proc.energy_multiplier = energy
		sky.sky_material = proc

	_sky_cache[cache_key] = sky
	return sky


func _accumulate_visual_aabb(node: Node, root_inv_xform: Transform3D, accum: AABB, has_any: bool) -> Dictionary:
	var cur_accum := accum
	var cur_any := has_any
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var local_box := mi.get_aabb()
			var rel_xf := root_inv_xform * mi.get_global_transform()
			for ix in [0.0, 1.0]:
				for iy in [0.0, 1.0]:
					for iz in [0.0, 1.0]:
						var corner := local_box.position + local_box.size * Vector3(ix, iy, iz)
						var pt := rel_xf * corner
						if not cur_any:
							cur_accum = AABB(pt, Vector3.ZERO)
							cur_any = true
						else:
							cur_accum = cur_accum.expand(pt)
	for child in node.get_children():
		var res := _accumulate_visual_aabb(child, root_inv_xform, cur_accum, cur_any)
		cur_accum = res["aabb"]
		cur_any = res["has_any"]
	return {"aabb": cur_accum, "has_any": cur_any}


func _compute_local_aabb(node: Node3D) -> AABB:
	# Compute AABB in node's local space without requiring scene tree membership.
	return _compute_local_aabb_rec(node, Transform3D.IDENTITY)["aabb"]


func _compute_local_aabb_rec(node: Node, xf: Transform3D) -> Dictionary:
	var my_xf := xf
	if node is Node3D and xf != Transform3D.IDENTITY:
		my_xf = xf * (node as Node3D).transform
	var accum := AABB()
	var has_any := false
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var a := mi.get_aabb()
			for ix in [0.0, 1.0]:
				for iy in [0.0, 1.0]:
					for iz in [0.0, 1.0]:
						var p := my_xf * (a.position + a.size * Vector3(ix, iy, iz))
						if not has_any:
							accum = AABB(p, Vector3.ZERO)
							has_any = true
						else:
							accum = accum.expand(p)
	for c in node.get_children():
		var child_xf := my_xf
		if c is Node3D:
			child_xf = my_xf * (c as Node3D).transform if node == c else my_xf
		# Pass my_xf and apply c.transform inside child if c is Node3D
		var sub := _compute_local_aabb_step(c, my_xf)
		if sub["has_any"]:
			if not has_any:
				accum = sub["aabb"]
				has_any = true
			else:
				accum = accum.merge(sub["aabb"])
	return {"aabb": accum, "has_any": has_any}


func _compute_local_aabb_step(node: Node, parent_xf: Transform3D) -> Dictionary:
	var cur_xf := parent_xf
	if node is Node3D:
		cur_xf = parent_xf * (node as Node3D).transform
	var accum := AABB()
	var has_any := false
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var a := mi.get_aabb()
			for ix in [0.0, 1.0]:
				for iy in [0.0, 1.0]:
					for iz in [0.0, 1.0]:
						var p := cur_xf * (a.position + a.size * Vector3(ix, iy, iz))
						if not has_any:
							accum = AABB(p, Vector3.ZERO)
							has_any = true
						else:
							accum = accum.expand(p)
	for c in node.get_children():
		var sub := _compute_local_aabb_step(c, cur_xf)
		if sub["has_any"]:
			if not has_any:
				accum = sub["aabb"]
				has_any = true
			else:
				accum = accum.merge(sub["aabb"])
	return {"aabb": accum, "has_any": has_any}


func _play_idle_if_available(model_root: Node) -> void:
	var ap := model_root.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if ap == null:
		return
	for candidate in ["Idle", "idle", "Idle_A", "Idle_B"]:
		if ap.has_animation(candidate):
			ap.play(candidate)
			ap.advance(0.15)
			ap.pause()
			return


func spawn_fitted_glb(parent: Node3D, res_path: String, target_height: float, base_pos: Vector3, rot_y_deg: float = 0.0, name_prefix: String = "Asset") -> Node3D:
	var wrapper := Node3D.new()
	wrapper.name = name_prefix
	wrapper.position = base_pos
	wrapper.rotation_degrees = Vector3(0.0, rot_y_deg, 0.0)
	parent.add_child(wrapper)

	if not ResourceLoader.exists(res_path):
		push_warning("YebisShowcaseStages: Missing GLB %s" % res_path)
		return wrapper

	var packed: PackedScene
	if _packed_cache.has(res_path):
		packed = _packed_cache[res_path]
	else:
		packed = load(res_path) as PackedScene
		_packed_cache[res_path] = packed

	if packed == null:
		push_warning("YebisShowcaseStages: Failed to load PackedScene %s" % res_path)
		return wrapper

	var inst := packed.instantiate() as Node3D
	if inst == null:
		return wrapper

	inst.position = Vector3.ZERO
	inst.rotation = Vector3.ZERO
	inst.scale = Vector3.ONE
	# Remove calibration backdrops shipped inside Khronos test assets (e.g. DragonAttenuation "Cloth Backdrop")
	for extra in inst.find_children("*Backdrop*", "", true, false):
		extra.queue_free()
		extra.get_parent().remove_child(extra)
	_play_idle_if_available(inst)

	var aabb_res := _compute_local_aabb_step(inst, Transform3D.IDENTITY)
	var aabb: AABB = aabb_res["aabb"]
	var h := maxf(aabb.size.y, 0.01)
	var s := target_height / h
	inst.scale = Vector3.ONE * s

	var center_xz := Vector2(aabb.position.x + aabb.size.x * 0.5, aabb.position.z + aabb.size.z * 0.5) * s
	var bottom_y := aabb.position.y * s
	inst.position = Vector3(-center_xz.x, -bottom_y, -center_xz.y)
	wrapper.add_child(inst)
	return wrapper


func _add_box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_cylinder(parent: Node3D, top_r: float, bot_r: float, height: float, pos: Vector3, mat: Material, radial_segs: int = 24) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = top_r
	mesh.bottom_radius = bot_r
	mesh.height = height
	mesh.radial_segments = radial_segs
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_sphere(parent: Node3D, radius: float, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 20
	mesh.rings = 12
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _add_column_with_cap(parent: Node3D, pos: Vector3, height: float, radius: float, stone_mat: Material, trim_mat: Material) -> void:
	_add_box(parent, Vector3(radius * 2.8, 0.28, radius * 2.8), pos + Vector3(0.0, 0.14, 0.0), trim_mat)
	_add_cylinder(parent, radius * 0.88, radius, height - 0.56, pos + Vector3(0.0, height * 0.5, 0.0), stone_mat, 18)
	_add_box(parent, Vector3(radius * 2.7, 0.28, radius * 2.7), pos + Vector3(0.0, height - 0.14, 0.0), trim_mat)


func _get_part_center_in_wrapper(wrapper: Node3D, part_name: String) -> Dictionary:
	var target := wrapper.find_child(part_name, true, false) as MeshInstance3D
	if target == null or target.mesh == null or wrapper.get_child_count() == 0:
		return {"found": false, "center": Vector3.ZERO, "size": Vector3.ZERO, "node": null}
	var root_inst := wrapper.get_child(0)
	var xf_to_wrapper := Transform3D.IDENTITY
	var cur: Node = target
	while cur != null and cur != wrapper:
		if cur is Node3D:
			xf_to_wrapper = (cur as Node3D).transform * xf_to_wrapper
		cur = cur.get_parent()
	var a := target.get_aabb()
	var c := xf_to_wrapper * (a.position + a.size * 0.5)
	return {"found": true, "center": c, "size": a.size * root_inst.scale.x, "node": target}


func _apply_sculpted_statue_material(wrapper: Node3D, base_color: Color, metallic: float, roughness: float) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = base_color
	mat.metallic = metallic
	mat.roughness = roughness
	mat.clearcoat_enabled = true
	mat.clearcoat = 0.72
	mat.clearcoat_roughness = 0.14
	for child in wrapper.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		if mi != null:
			mi.material_override = mat


func _apply_tinted_car_glass(car_wrapper: Node3D) -> void:
	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.03, 0.05, 0.08)
	glass_mat.metallic = 0.20
	glass_mat.roughness = 0.05
	glass_mat.clearcoat_enabled = true
	glass_mat.clearcoat = 1.0
	glass_mat.clearcoat_roughness = 0.04
	var target_names := ["BodyWindshield", "BodyRearwindow", "BodyWindowsRearSides", "BodyDoorLWindow", "BodyDoorRWindow"]
	for child in car_wrapper.find_children("*", "MeshInstance3D", true, false):
		if child.name in target_names:
			(child as MeshInstance3D).material_override = glass_mat


func _spawn_lit_lantern(parent: Node3D, pos: Vector3, height: float, flame_color: Color, flame_energy: float, light_energy: float, rot_y: float = 0.0) -> Node3D:
	var n := spawn_fitted_glb(parent, KHRONOS_MODELS + "Lantern.glb", height, pos, rot_y, "Lantern")
	var part := _get_part_center_in_wrapper(n, "LanternPole_Lantern")
	var bulb_pos := Vector3(height * 0.22, height * 0.70, 0.0)
	if bool(part["found"]):
		bulb_pos = part["center"] + Vector3(0.0, -height * 0.015, 0.0)
	var bulb_mat := make_solid_pbr(flame_color, 0.0, 0.2, flame_color, flame_energy)
	var bulb := _add_sphere(n, height * 0.048, bulb_pos, bulb_mat)
	bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if light_energy > 0.01:
		var omni := OmniLight3D.new()
		omni.position = bulb_pos
		omni.light_color = flame_color
		omni.light_energy = light_energy
		omni.omni_range = 7.5
		n.add_child(omni)
	return n


func build_all_stages(parent: Node3D) -> Dictionary:
	var stages: Dictionary = {}
	stages["01_cinematic"] = _build_stage_01_cinematic(parent)
	stages["02_glare"] = _build_stage_02_glare(parent)
	stages["03_bokeh"] = _build_stage_03_bokeh(parent)
	stages["04_motion"] = _build_stage_04_motion(parent)
	stages["05_grading"] = _build_stage_05_grading(parent)
	stages["06_mobile"] = _build_stage_06_mobile(parent)
	stages["07_compat"] = _build_stage_07_compat(parent)
	for k in stages.keys():
		stages[k]["root"].visible = false
	return stages


# ==============================================================================
# Stage 01: Sunlit Grand Courtyard (UE5 Sun Temple / Unity Fontainebleau Reference)
# ==============================================================================
func _build_stage_01_cinematic(parent: Node3D) -> Dictionary:
	var root := Node3D.new()
	root.name = "Stage_01_Cinematic"
	parent.add_child(root)

	var floor_mat := make_textured_pbr("cobblestone_floor_02", Vector3(12.0, 14.0, 1.0), 0.72, 0.05)
	var wall_mat := make_textured_pbr("castle_brick_02_red", Vector3(3.0, 3.0, 1.0), 0.88, 0.0, Color(0.86, 0.82, 0.78))
	var marble_mat := make_textured_pbr("concrete_floor_02", Vector3(2.0, 2.0, 1.0), 0.42, 0.12, Color(0.76, 0.73, 0.68))
	var bronze_mat := make_solid_pbr(Color(0.80, 0.62, 0.34), 0.90, 0.24)

	# Courtyard floor & stepped terrace
	_add_box(root, Vector3(34.0, 0.4, 38.0), Vector3(0.0, -0.2, -10.0), floor_mat)
	_add_box(root, Vector3(6.8, 0.22, 5.4), Vector3(0.0, 0.11, -5.8), marble_mat)
	_add_box(root, Vector3(4.2, 0.22, 3.4), Vector3(0.0, 0.33, -5.8), marble_mat)
	_add_cylinder(root, 0.95, 1.15, 0.75, Vector3(0.0, 0.81, -5.8), marble_mat, 24)
	_add_cylinder(root, 1.02, 1.02, 0.08, Vector3(0.0, 1.21, -5.8), bronze_mat, 24)

	# Classical colonnade on left & right + lintels
	for side in [-1.0, 1.0]:
		_add_box(root, Vector3(1.1, 0.55, 19.0), Vector3(side * 4.5, 5.25, -8.5), wall_mat)
		for i in range(4):
			var z := -2.5 - float(i) * 4.0
			_add_column_with_cap(root, Vector3(side * 4.5, 0.0, z), 5.0, 0.44, marble_mat, bronze_mat)

	# Back triumphal temple arch wall framing sunset horizon + dark obsidian reflection pool strip
	_add_box(root, Vector3(3.4, 5.8, 1.2), Vector3(-4.0, 2.9, -15.5), wall_mat)
	_add_box(root, Vector3(3.4, 5.8, 1.2), Vector3(4.0, 2.9, -15.5), wall_mat)
	_add_box(root, Vector3(11.4, 1.4, 1.3), Vector3(0.0, 5.6, -15.5), wall_mat)
	var pool_mat := make_solid_pbr(Color(0.04, 0.06, 0.09), 0.35, 0.05)
	pool_mat.clearcoat_enabled = true
	pool_mat.clearcoat = 1.0
	pool_mat.clearcoat_roughness = 0.03
	_add_box(root, Vector3(3.8, 0.03, 2.0), Vector3(0.0, 0.015, -2.0), pool_mat)

	# Centerpiece Khronos DragonAttenuation shaded with Imperial Gold-Bronze Clearcoat PBR + Hero Knight & Mage
	var hero_dragon := spawn_fitted_glb(root, KHRONOS_MODELS + "DragonAttenuation.glb", 1.72, Vector3(0.0, 1.25, -5.8), -18.0, "BronzeDragon")
	_apply_sculpted_statue_material(hero_dragon, Color(0.84, 0.64, 0.30), 0.88, 0.24)
	spawn_fitted_glb(root, LOCAL_MODELS + "Knight.glb", 1.92, Vector3(-1.95, 0.22, -4.4), 24.0, "GuardianKnight")
	spawn_fitted_glb(root, LOCAL_MODELS + "Mage.glb", 1.90, Vector3(1.95, 0.22, -4.4), -26.0, "CourtMage")

	# Foreground & courtyard glowing Victorian Lanterns (rot_y=0 hangs +X toward center, 180 hangs -X toward center)
	_spawn_lit_lantern(root, Vector3(-2.85, 0.0, -2.2), 2.55, Color(1.0, 0.72, 0.28), 11.5, 2.6, 0.0)
	_spawn_lit_lantern(root, Vector3(2.85, 0.0, -2.2), 2.55, Color(1.0, 0.72, 0.28), 11.5, 2.6, 180.0)
	_spawn_lit_lantern(root, Vector3(-3.1, 0.0, -10.0), 2.75, Color(1.0, 0.65, 0.24), 10.5, 2.2, 0.0)
	_spawn_lit_lantern(root, Vector3(3.1, 0.0, -10.0), 2.75, Color(1.0, 0.65, 0.24), 10.5, 2.2, 180.0)

	# Delicate orbiting firefly embers around the statue (never obscuring dragon sculpture)
	var orbit_root := Node3D.new()
	orbit_root.name = "KineticOrbitRoot"
	orbit_root.position = Vector3(0.0, 0.0, -5.8)
	root.add_child(orbit_root)
	var orbs: Array[MeshInstance3D] = []
	var orb_cols := [
		Color(1.0, 0.76, 0.26),
		Color(0.28, 0.92, 1.0),
		Color(1.0, 0.64, 0.20),
		Color(0.35, 1.0, 0.78),
	]
	for i in range(4):
		var a := float(i) * PI * 0.5 + 0.785
		var c: Color = orb_cols[i]
		var sp := _add_sphere(orbit_root, 0.06, Vector3(cos(a) * 2.25, 2.65, sin(a) * 2.25), make_solid_pbr(c, 0.1, 0.1, c, 9.0))
		orbs.append(sp)

	# Golden-hour key sun + cool sky fill
	var sun := DirectionalLight3D.new()
	sun.look_at_from_position(Vector3(7.0, 5.2, -14.0), Vector3(0.0, 1.2, -4.5), Vector3.UP)
	sun.light_color = Color(1.0, 0.82, 0.60)
	sun.light_energy = 3.1
	sun.shadow_enabled = true
	sun.shadow_blur = 1.6
	root.add_child(sun)

	var fill := DirectionalLight3D.new()
	fill.look_at_from_position(Vector3(-5.0, 7.0, 4.0), Vector3(0.0, 1.0, -5.5), Vector3.UP)
	fill.light_color = Color(0.55, 0.74, 1.0)
	fill.light_energy = 1.05
	root.add_child(fill)

	var step_fn := func(dt: float, elapsed: float) -> void:
		orbit_root.rotation.y += dt * 3.0
		for i in range(orbs.size()):
			orbs[i].position.y = 2.55 + sin(elapsed * 3.8 + float(i) * 1.57) * 0.25

	var reset_fn := func() -> void:
		orbit_root.rotation = Vector3.ZERO
		for i in range(orbs.size()):
			var a := float(i) * PI * 0.5 + 0.785
			orbs[i].position = Vector3(cos(a) * 2.25, 2.65, sin(a) * 2.25)

	return {
		"root": root,
		"hdri": "venice_sunset_1k.hdr",
		"hdri_energy": 0.95,
		"ambient_energy": 0.85,
		"cam_pos": Vector3(0.0, 1.85, 1.45),
		"cam_target": Vector3(0.0, 1.48, -5.6),
		"fov": 44.0,
		"step_fn": step_fn,
		"reset_fn": reset_fn,
	}


# ==============================================================================
# Stage 02: Night Rain-Slicked Car Showroom (YEBIS 3/4 Night Automotive Glare)
# ==============================================================================
func _build_stage_02_glare(parent: Node3D) -> Dictionary:
	var root := Node3D.new()
	root.name = "Stage_02_Glare"
	parent.add_child(root)

	# Sleek rain-slicked dark asphalt (smooth normal_scale=0.25 eliminates noisy speckles, reflects neon beams cleanly)
	var wet_asphalt := make_textured_pbr("asphalt_02", Vector3(8.0, 14.0, 1.0), 0.11, 0.42, Color(0.09, 0.10, 0.14), 0.25)
	var sidewalk := make_textured_pbr("concrete_floor_02", Vector3(4.0, 14.0, 1.0), 0.48, 0.12, Color(0.20, 0.22, 0.28), 0.45)
	var dark_steel := make_solid_pbr(Color(0.08, 0.10, 0.14), 0.88, 0.26)
	var dark_tower := make_solid_pbr(Color(0.04, 0.05, 0.08), 0.5, 0.55)

	_add_box(root, Vector3(14.0, 0.4, 44.0), Vector3(0.0, -0.2, -12.0), wet_asphalt)
	_add_box(root, Vector3(8.0, 0.52, 44.0), Vector3(-7.6, -0.14, -12.0), sidewalk)
	_add_box(root, Vector3(8.0, 0.52, 44.0), Vector3(7.6, -0.14, -12.0), sidewalk)

	# Road centerline strips
	var lane_mat := make_solid_pbr(Color(0.85, 0.62, 0.18), 0.2, 0.28)
	for i in range(8):
		_add_box(root, Vector3(0.14, 0.02, 1.4), Vector3(0.0, 0.01, 2.0 - float(i) * 3.6), lane_mat)

	# Hero CarConcept.glb with smoked supercar glass + precision twin projector LED headlights
	var car_pos := Vector3(-0.22, 0.0, -3.9)
	var car_rot_y := 22.0
	var car_wrapper := spawn_fitted_glb(root, KHRONOS_MODELS + "CarConcept.glb", 1.38, car_pos, car_rot_y, "HeroCarConcept")
	_apply_tinted_car_glass(car_wrapper)

	# Precision headlight projector pods + SpotLights aligned symmetrically on both housings
	var hl_part := _get_part_center_in_wrapper(car_wrapper, "BodyHeadlights")
	var hl_center := Vector3(0.0, 0.86, 2.05)
	if bool(hl_part["found"]):
		hl_center = hl_part["center"]
		var hl_mesh := hl_part["node"] as MeshInstance3D
		if hl_mesh != null:
			hl_mesh.material_override = make_solid_pbr(Color(0.95, 0.98, 1.0), 0.0, 0.05, Color(0.88, 0.96, 1.0), 18.0)

	var drl_mat := make_solid_pbr(Color(0.94, 0.99, 1.0), 0.0, 0.05, Color(0.86, 0.96, 1.0), 24.0)
	for sx in [-0.66, 0.66]:
		var pod_pos := Vector3(sx, hl_center.y, hl_center.z + 0.015)
		var pod := _add_sphere(car_wrapper, 0.068, pod_pos, drl_mat)
		pod.scale = Vector3(1.4, 0.55, 0.35)
		pod.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var spot := SpotLight3D.new()
		spot.position = pod_pos + Vector3(0.0, 0.0, 0.14)
		spot.rotation_degrees = Vector3(-9.0, 180.0, 0.0)
		spot.light_color = Color(0.86, 0.94, 1.0)
		spot.light_energy = 7.2
		spot.spot_range = 15.0
		spot.spot_angle = 34.0
		car_wrapper.add_child(spot)

	# Underglow & rim accent on wet asphalt
	var underglow := OmniLight3D.new()
	underglow.position = car_pos + Vector3(0.0, 0.35, 0.2)
	underglow.light_color = Color(0.18, 0.85, 1.0)
	underglow.light_energy = 2.0
	underglow.omni_range = 5.0
	root.add_child(underglow)

	# Overhead urban neon portals & symmetric street lanterns (placed cleanly off car centerline)
	var cyan_neon := make_solid_pbr(Color(0.18, 0.92, 1.0), 0.0, 0.1, Color(0.18, 0.92, 1.0), 13.0)
	var amber_neon := make_solid_pbr(Color(1.0, 0.45, 0.14), 0.0, 0.1, Color(1.0, 0.45, 0.14), 12.0)
	var magenta_neon := make_solid_pbr(Color(1.0, 0.22, 0.64), 0.0, 0.1, Color(1.0, 0.22, 0.64), 10.0)

	for z in [-8.6, -15.2]:
		_add_box(root, Vector3(0.28, 5.2, 0.28), Vector3(-4.4, 2.6, z), dark_steel)
		_add_box(root, Vector3(0.28, 5.2, 0.28), Vector3(4.4, 2.6, z), dark_steel)
		_add_box(root, Vector3(9.2, 0.28, 0.32), Vector3(0.0, 5.2, z), dark_steel)
		_add_box(root, Vector3(3.6, 0.10, 0.14), Vector3(-2.1, 5.02, z + 0.12), cyan_neon)
		_add_box(root, Vector3(3.6, 0.10, 0.14), Vector3(2.1, 5.02, z + 0.12), amber_neon)

	_spawn_lit_lantern(root, Vector3(-4.35, 0.12, -3.4), 3.1, Color(1.0, 0.68, 0.22), 14.0, 2.4, 0.0)
	_spawn_lit_lantern(root, Vector3(4.35, 0.12, -4.8), 3.1, Color(1.0, 0.68, 0.22), 14.0, 2.4, 180.0)
	_spawn_lit_lantern(root, Vector3(-4.45, 0.12, -11.5), 3.1, Color(0.35, 0.88, 1.0), 12.0, 2.0, 0.0)
	_spawn_lit_lantern(root, Vector3(4.45, 0.12, -11.5), 3.1, Color(1.0, 0.45, 0.18), 12.0, 2.0, 180.0)

	# Background city skyline silhouettes with bright HDR sign accents
	var city_specs := [
		[-8.5, 11.0, -24.0, cyan_neon],
		[-4.2, 14.0, -26.5, amber_neon],
		[4.8, 13.0, -25.0, magenta_neon],
		[9.0, 10.5, -23.5, cyan_neon],
	]
	for cs in city_specs:
		var bx: float = cs[0]
		var bh: float = cs[1]
		var bz: float = cs[2]
		var mat: Material = cs[3]
		_add_box(root, Vector3(3.2, bh, 3.2), Vector3(bx, bh * 0.5, bz), dark_tower)
		_add_box(root, Vector3(2.2, 0.18, 0.16), Vector3(bx, bh * 0.68, bz + 1.65), mat)
		_add_box(root, Vector3(0.16, 2.4, 0.16), Vector3(bx - 0.8, bh * 0.42, bz + 1.65), mat)

	var key := DirectionalLight3D.new()
	key.look_at_from_position(Vector3(4.5, 6.5, 2.5), car_pos + Vector3(0.0, 0.7, 0.0), Vector3.UP)
	key.light_color = Color(0.75, 0.86, 1.0)
	key.light_energy = 1.35
	key.shadow_enabled = true
	root.add_child(key)

	var warm_rim := DirectionalLight3D.new()
	warm_rim.look_at_from_position(Vector3(-5.0, 3.5, -11.0), car_pos + Vector3(0.0, 0.7, 0.0), Vector3.UP)
	warm_rim.light_color = Color(1.0, 0.55, 0.25)
	warm_rim.light_energy = 1.15
	root.add_child(warm_rim)

	return {
		"root": root,
		"hdri": "shanghai_bund_1k.hdr",
		"hdri_energy": 0.55,
		"ambient_energy": 0.42,
		"cam_pos": Vector3(0.15, 1.18, 1.65),
		"cam_target": Vector3(-0.20, 0.76, -3.85),
		"fov": 42.0,
		"step_fn": Callable(),
		"reset_fn": Callable(),
	}


# ==============================================================================
# Stage 03: Macro DamagedHelmet & Night Lantern Bokeh Street (YEBIS / HDRP Bokeh)
# ==============================================================================
func _build_stage_03_bokeh(parent: Node3D) -> Dictionary:
	var root := Node3D.new()
	root.name = "Stage_03_Bokeh"
	parent.add_child(root)

	var cobble_mat := make_textured_pbr("cobblestone_floor_02", Vector3(10.0, 22.0, 1.0), 0.32, 0.18, Color(0.62, 0.65, 0.72))
	var wall_mat := make_textured_pbr("castle_brick_02_red", Vector3(6.0, 3.0, 1.0), 0.75, 0.0, Color(0.68, 0.62, 0.64))
	var ped_mat := make_solid_pbr(Color(0.14, 0.15, 0.19), 0.86, 0.22)
	var gold_ring := make_solid_pbr(Color(0.92, 0.74, 0.38), 0.94, 0.16)

	_add_box(root, Vector3(20.0, 0.4, 42.0), Vector3(0.0, -0.2, -16.0), cobble_mat)
	# Wide alley walls lit warmly so frame edges aren't black voids
	_add_box(root, Vector3(1.0, 5.2, 34.0), Vector3(-7.6, 2.6, -18.0), wall_mat)
	_add_box(root, Vector3(1.0, 5.2, 34.0), Vector3(7.6, 2.6, -18.0), wall_mat)

	# Telephoto macro setup: Camera Z=+1.30, Helmet Z=-2.90 (4.20m) with 28 deg FOV -> whole helmet stays razor sharp!
	_add_cylinder(root, 0.34, 0.42, 0.92, Vector3(0.0, 0.46, -2.90), ped_mat, 28)
	_add_cylinder(root, 0.37, 0.37, 0.05, Vector3(0.0, 0.94, -2.90), gold_ring, 28)
	spawn_fitted_glb(root, KHRONOS_MODELS + "DamagedHelmet.glb", 0.78, Vector3(0.0, 0.97, -2.90), -18.0, "FocalHelmet")

	# Foreground Near-DoF Lantern silhouette on left edge (~1.2m from camera -> soft creamy near bokeh)
	_spawn_lit_lantern(root, Vector3(-0.72, 0.45, 0.15), 1.05, Color(1.0, 0.58, 0.18), 11.0, 0.5, 0.0)

	# Deep background street Lanterns (11m - 20m behind helmet)
	_spawn_lit_lantern(root, Vector3(-3.2, 0.0, -11.5), 2.5, Color(1.0, 0.70, 0.26), 13.0, 1.8, 0.0)
	_spawn_lit_lantern(root, Vector3(3.2, 0.0, -12.5), 2.5, Color(0.28, 0.90, 1.0), 12.0, 1.8, 180.0)
	_spawn_lit_lantern(root, Vector3(-3.5, 0.0, -18.5), 2.7, Color(1.0, 0.50, 0.22), 13.0, 1.5, 0.0)
	_spawn_lit_lantern(root, Vector3(3.5, 0.0, -19.2), 2.7, Color(1.0, 0.85, 0.42), 13.0, 1.5, 180.0)

	# 56 Crisp HDR Pinpoint Fairy/Street Bulbs filling Left, Center, Right, Upper & Lower background (Z=-10..-27)
	var palette := [
		Color(1.0, 0.72, 0.24),
		Color(0.22, 0.92, 1.0),
		Color(1.0, 0.32, 0.64),
		Color(1.0, 0.95, 0.82),
		Color(0.32, 1.0, 0.62),
		Color(1.0, 0.52, 0.14),
	]
	for i in range(56):
		var row := i / 8
		var col_idx := i % 8
		var col: Color = palette[i % palette.size()]
		var z := -10.0 - float(row) * 2.4 - fmod(float(col_idx) * 0.61, 1.8)
		var x := -3.8 + (float(col_idx) / 7.0) * 7.6 + sin(float(i) * 1.7) * 0.45
		var y := 0.45 + float(row) * 0.48 + cos(float(i) * 2.1) * 0.22
		var rad := 0.08 + fmod(float(i) * 0.37, 0.06)
		var energy := 10.0 + fmod(float(i) * 1.9, 4.5)
		var b := _add_sphere(root, rad, Vector3(x, y, z), make_solid_pbr(col, 0.0, 0.1, col, energy))
		b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# Clean matte-diffused studio lighting on DamagedHelmet (avoid blinding white glare spots on helmet face)
	var hero_key := SpotLight3D.new()
	hero_key.look_at_from_position(Vector3(1.8, 2.3, -0.6), Vector3(0.0, 1.32, -2.90), Vector3.UP)
	hero_key.light_color = Color(1.0, 0.92, 0.82)
	hero_key.light_energy = 5.4
	hero_key.spot_range = 8.0
	hero_key.spot_angle = 36.0
	hero_key.shadow_enabled = true
	root.add_child(hero_key)

	var hero_rim := SpotLight3D.new()
	hero_rim.look_at_from_position(Vector3(-1.8, 2.1, -4.6), Vector3(0.0, 1.34, -2.90), Vector3.UP)
	hero_rim.light_color = Color(0.28, 0.85, 1.0)
	hero_rim.light_energy = 5.2
	hero_rim.spot_range = 7.0
	hero_rim.spot_angle = 40.0
	root.add_child(hero_rim)

	return {
		"root": root,
		"hdri": "dikhololo_night_1k.hdr",
		"hdri_energy": 0.48,
		"ambient_energy": 0.55,
		"cam_pos": Vector3(0.0, 1.38, 1.30),
		"cam_target": Vector3(0.0, 1.32, -2.90),
		"fov": 28.0,
		"step_fn": Callable(),
		"reset_fn": Callable(),
	}


# ==============================================================================
# Stage 04: High-Speed Illuminated Racing Tunnel (YEBIS GT / UE5 Speed Tunnel)
# ==============================================================================
func _build_stage_04_motion(parent: Node3D) -> Dictionary:
	var root := Node3D.new()
	root.name = "Stage_04_Motion"
	parent.add_child(root)

	var road_mat := make_textured_pbr("asphalt_02", Vector3(6.0, 26.0, 1.0), 0.16, 0.24, Color(0.42, 0.46, 0.54), 0.35)
	var concrete_mat := make_textured_pbr("concrete_floor_02", Vector3(6.0, 20.0, 1.0), 0.55, 0.08, Color(0.45, 0.48, 0.54))
	var cyan_strip := make_solid_pbr(Color(0.18, 0.92, 1.0), 0.0, 0.1, Color(0.18, 0.92, 1.0), 11.0)
	var amber_strip := make_solid_pbr(Color(1.0, 0.52, 0.14), 0.0, 0.1, Color(1.0, 0.52, 0.14), 10.0)
	var stripe_mat := make_solid_pbr(Color(0.95, 0.95, 0.98), 0.1, 0.35, Color(0.8, 0.85, 0.95), 0.4)

	# Long highway tunnel floor, walls, ceiling
	_add_box(root, Vector3(12.0, 0.4, 80.0), Vector3(0.0, -0.2, -30.0), road_mat)
	_add_box(root, Vector3(0.8, 5.8, 80.0), Vector3(-5.8, 2.9, -30.0), concrete_mat)
	_add_box(root, Vector3(0.8, 5.8, 80.0), Vector3(5.8, 2.9, -30.0), concrete_mat)
	_add_box(root, Vector3(12.4, 0.8, 80.0), Vector3(0.0, 5.8, -30.0), concrete_mat)

	# Dashed road lane markings (strong ground motion blur cues)
	for i in range(18):
		var z := 4.0 - float(i) * 3.8
		_add_box(root, Vector3(0.16, 0.02, 1.8), Vector3(0.0, 0.01, z), stripe_mat)
		_add_box(root, Vector3(0.12, 0.02, 2.6), Vector3(-3.2, 0.01, z), stripe_mat)
		_add_box(root, Vector3(0.12, 0.02, 2.6), Vector3(3.2, 0.01, z), stripe_mat)

	# Repeating structural concrete tunnel ribs + high-contrast LED light strips
	for i in range(16):
		var z := 2.0 - float(i) * 3.8
		_add_box(root, Vector3(0.45, 5.5, 0.45), Vector3(-5.2, 2.75, z), concrete_mat)
		_add_box(root, Vector3(0.45, 5.5, 0.45), Vector3(5.2, 2.75, z), concrete_mat)
		_add_box(root, Vector3(10.8, 0.45, 0.45), Vector3(0.0, 5.3, z), concrete_mat)
		var l_wall := _add_box(root, Vector3(0.12, 1.8, 0.14), Vector3(-4.95, 2.3, z), cyan_strip)
		var r_wall := _add_box(root, Vector3(0.12, 1.8, 0.14), Vector3(4.95, 2.3, z), amber_strip)
		var ceil_bar := _add_box(root, Vector3(3.8, 0.12, 0.16), Vector3(0.0, 5.05, z), cyan_strip)
		l_wall.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		r_wall.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ceil_bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# Dynamic speeding Hero Car + Overtaking Rival Car in illuminated highway tunnel
	var speed_group := Node3D.new()
	speed_group.name = "SpeedGroup"
	root.add_child(speed_group)

	var car := spawn_fitted_glb(speed_group, KHRONOS_MODELS + "CarConcept.glb", 1.38, Vector3(0.85, 0.0, -5.0), 174.0, "SpeedCarHero")
	_apply_tinted_car_glass(car)
	var tl_part := _get_part_center_in_wrapper(car, "BodyTaillights")
	if bool(tl_part["found"]):
		var tl_mesh := tl_part["node"] as MeshInstance3D
		if tl_mesh != null:
			tl_mesh.material_override = make_solid_pbr(Color(1.0, 0.14, 0.10), 0.0, 0.05, Color(1.0, 0.18, 0.12), 16.0)

	# Overtaking rival CarConcept in left lane moving even faster
	var rival_car := spawn_fitted_glb(root, KHRONOS_MODELS + "CarConcept.glb", 1.38, Vector3(-2.35, 0.0, -6.2), 182.0, "SpeedCarRival")
	_apply_tinted_car_glass(rival_car)
	var rtl := _get_part_center_in_wrapper(rival_car, "BodyTaillights")
	if bool(rtl["found"]):
		var rmesh := rtl["node"] as MeshInstance3D
		if rmesh != null:
			rmesh.material_override = make_solid_pbr(Color(0.25, 0.90, 1.0), 0.0, 0.05, Color(0.25, 0.92, 1.0), 16.0)

	# Overhead ceiling tunnel lights so metallic car bodies, concrete ribs, and wet asphalt visibly pop
	for lz in [-2.0, -10.0, -18.0, -26.0]:
		var t_lamp := OmniLight3D.new()
		t_lamp.position = Vector3(0.0, 4.6, lz)
		t_lamp.light_color = Color(0.76, 0.90, 1.0)
		t_lamp.light_energy = 4.2
		t_lamp.omni_range = 12.0
		root.add_child(t_lamp)

	var tunnel_sun := DirectionalLight3D.new()
	tunnel_sun.look_at_from_position(Vector3(0.0, 4.8, 2.0), Vector3(0.0, 0.5, -10.0), Vector3.UP)
	tunnel_sun.light_color = Color(0.85, 0.93, 1.0)
	tunnel_sun.light_energy = 2.6
	tunnel_sun.shadow_enabled = true
	root.add_child(tunnel_sun)

	var car_light := OmniLight3D.new()
	car_light.position = Vector3(0.85, 1.35, -3.2)
	car_light.light_color = Color(1.0, 0.35, 0.25)
	car_light.light_energy = 3.5
	car_light.omni_range = 8.0
	speed_group.add_child(car_light)

	var base_cam_pos := Vector3(0.0, 1.48, -0.35)
	var step_fn := func(dt: float, _elapsed: float) -> void:
		speed_group.position.z -= dt * 38.0
		rival_car.position.z -= dt * 54.0
		var vp := root.get_viewport()
		if vp != null and vp.get_camera_3d() != null:
			var c := vp.get_camera_3d()
			c.position.z -= dt * 31.0
			c.position.x -= dt * 2.2
			c.rotate_y(dt * 0.52)

	var reset_fn := func() -> void:
		speed_group.position = Vector3.ZERO
		rival_car.position = Vector3(-2.35, 0.0, -6.2)

	return {
		"root": root,
		"hdri": "dikhololo_night_1k.hdr",
		"hdri_energy": 0.45,
		"ambient_energy": 0.65,
		"cam_pos": base_cam_pos,
		"cam_target": Vector3(-0.35, 0.95, -6.2),
		"fov": 52.0,
		"step_fn": step_fn,
		"reset_fn": reset_fn,
	}


# ==============================================================================
# Stage 05: Dark Stone Chamber -> Blazing Sunlit Courtyard (UE5.6 Local Exposure)
# ==============================================================================
func _build_stage_05_grading(parent: Node3D) -> Dictionary:
	var root := Node3D.new()
	root.name = "Stage_05_Grading"
	parent.add_child(root)

	var wood_mat := make_textured_pbr("dark_wooden_planks", Vector3(4.0, 4.0, 1.0), 0.65, 0.04, Color(0.88, 0.84, 0.80))
	var brick_mat := make_textured_pbr("castle_brick_02_red", Vector3(3.0, 2.5, 1.0), 0.88, 0.0, Color(0.75, 0.72, 0.70))
	var cobble_mat := make_textured_pbr("cobblestone_floor_02", Vector3(10.0, 12.0, 1.0), 0.68, 0.04, Color(1.0, 0.98, 0.94))
	var limestone := make_textured_pbr("concrete_floor_02", Vector3(2.5, 2.5, 1.0), 0.55, 0.05, Color(0.98, 0.95, 0.90))

	# Dark Stone Chamber Interior (Z = 2.0 to -4.2)
	_add_box(root, Vector3(9.0, 0.4, 7.0), Vector3(0.0, -0.2, -0.8), wood_mat)
	_add_box(root, Vector3(0.6, 5.2, 7.0), Vector3(-4.2, 2.6, -0.8), brick_mat)
	_add_box(root, Vector3(0.6, 5.2, 7.0), Vector3(4.2, 2.6, -0.8), brick_mat)
	_add_box(root, Vector3(9.4, 0.6, 7.2), Vector3(0.0, 5.1, -0.8), brick_mat)
	# Archway Front Wall with big central opening (-2.0..+2.0 wide, 0..3.6 high) at Z=-4.2
	_add_box(root, Vector3(2.8, 5.2, 0.85), Vector3(-3.3, 2.6, -4.2), brick_mat)
	_add_box(root, Vector3(2.8, 5.2, 0.85), Vector3(3.3, 2.6, -4.2), brick_mat)
	_add_box(root, Vector3(4.2, 1.6, 0.85), Vector3(0.0, 4.4, -4.2), brick_mat)

	# Interior shadowed wooden table & props (left foreground/midground) -> tests shadow detail recovery!
	_add_box(root, Vector3(1.8, 0.10, 1.1), Vector3(-1.85, 0.78, -2.0), wood_mat)
	_add_box(root, Vector3(0.12, 0.78, 0.12), Vector3(-2.60, 0.39, -2.4), wood_mat)
	_add_box(root, Vector3(0.12, 0.78, 0.12), Vector3(-1.10, 0.39, -2.4), wood_mat)
	_add_box(root, Vector3(0.12, 0.78, 0.12), Vector3(-2.60, 0.39, -1.6), wood_mat)
	_add_box(root, Vector3(0.12, 0.78, 0.12), Vector3(-1.10, 0.39, -1.6), wood_mat)
	spawn_fitted_glb(root, LOCAL_MODELS + "spellbook_open.glb", 0.24, Vector3(-1.95, 0.83, -1.95), 25.0, "Spellbook")
	spawn_fitted_glb(root, LOCAL_MODELS + "mug_full.glb", 0.22, Vector3(-1.42, 0.83, -1.85), -20.0, "TableMug")
	spawn_fitted_glb(root, LOCAL_MODELS + "crown_gold.glb", 0.24, Vector3(-1.58, 0.83, -2.25), 10.0, "GoldCrown")
	spawn_fitted_glb(root, LOCAL_MODELS + "shield_round_color.glb", 0.85, Vector3(-2.85, 0.0, -2.8), 42.0, "ChamberShield")
	# Interior guardian Knight standing in right-side shadow edge
	spawn_fitted_glb(root, LOCAL_MODELS + "Knight.glb", 1.90, Vector3(1.75, 0.0, -2.7), -38.0, "ShadowKnight")

	# Warm interior candle & ambient fill so Local Exposure visibly recovers wood grain, spellbook, crown & Knight armor
	var candle := OmniLight3D.new()
	candle.position = Vector3(-1.45, 1.55, -1.75)
	candle.light_color = Color(1.0, 0.72, 0.38)
	candle.light_energy = 2.6
	candle.omni_range = 6.5
	root.add_child(candle)
	var bounce := OmniLight3D.new()
	bounce.position = Vector3(1.2, 2.2, -1.8)
	bounce.light_color = Color(0.86, 0.90, 1.0)
	bounce.light_energy = 1.35
	bounce.omni_range = 6.5
	root.add_child(bounce)
	var candle_flame := _add_sphere(root, 0.04, Vector3(-1.55, 1.15, -2.18), make_solid_pbr(Color(1.0, 0.65, 0.2), 0.0, 0.1, Color(1.0, 0.65, 0.2), 7.0))
	candle_flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# Exterior Sunlit Courtyard (Z = -4.6 to -26) blasted by bright sunlight
	_add_box(root, Vector3(32.0, 0.4, 26.0), Vector3(0.0, -0.22, -17.5), cobble_mat)
	_add_cylinder(root, 0.85, 1.0, 0.72, Vector3(0.0, 0.36, -10.5), limestone, 24)
	var ext_dragon := spawn_fitted_glb(root, KHRONOS_MODELS + "DragonAttenuation.glb", 1.75, Vector3(0.0, 0.72, -10.5), -16.0, "SunlitEmeraldDragon")
	_apply_sculpted_statue_material(ext_dragon, Color(0.14, 0.56, 0.42), 0.65, 0.22)

	for side in [-1.0, 1.0]:
		_add_column_with_cap(root, Vector3(side * 3.6, 0.0, -9.8), 4.6, 0.40, limestone, limestone)
		_add_column_with_cap(root, Vector3(side * 3.6, 0.0, -14.2), 4.6, 0.40, limestone, limestone)
	# Distant classical sanctuary facade along courtyard horizon so horizon never looks truncated
	_add_box(root, Vector3(14.0, 0.6, 1.2), Vector3(0.0, 4.9, -18.5), limestone)
	for cx in [-4.5, -2.2, 2.2, 4.5]:
		_add_column_with_cap(root, Vector3(cx, 0.0, -18.5), 4.6, 0.38, limestone, limestone)

	# Intense exterior sun (5.2 energy) pouring through archway -> classic UE5 Interior-to-Exterior contrast
	var ext_sun := DirectionalLight3D.new()
	ext_sun.look_at_from_position(Vector3(5.0, 11.0, -14.0), Vector3(-0.3, 0.5, -8.5), Vector3.UP)
	ext_sun.light_color = Color(1.0, 0.96, 0.88)
	ext_sun.light_energy = 5.2
	ext_sun.shadow_enabled = true
	ext_sun.shadow_blur = 1.4
	root.add_child(ext_sun)

	return {
		"root": root,
		"hdri": "kloppenheim_06_puresky_1k.hdr",
		"hdri_energy": 1.45,
		"ambient_energy": 0.32,
		"cam_pos": Vector3(-0.15, 1.52, 1.10),
		"cam_target": Vector3(-0.10, 1.30, -8.0),
		"fov": 48.0,
		"step_fn": Callable(),
		"reset_fn": Callable(),
	}


# ==============================================================================
# Stage 06: Dusk Action Temple Terrace (Unity 6 URP / Forward Mobile Balanced)
# ==============================================================================
func _build_stage_06_mobile(parent: Node3D) -> Dictionary:
	var root := Node3D.new()
	root.name = "Stage_06_Mobile"
	parent.add_child(root)

	var cobble_mat := make_textured_pbr("cobblestone_floor_02", Vector3(8.0, 8.0, 1.0), 0.58, 0.08, Color(0.88, 0.85, 0.90))
	var brick_mat := make_textured_pbr("castle_brick_02_red", Vector3(3.0, 3.0, 1.0), 0.82, 0.0, Color(0.84, 0.78, 0.76))
	var gold_mat := make_solid_pbr(Color(0.90, 0.72, 0.35), 0.90, 0.20)
	var rune_mat := make_solid_pbr(Color(0.24, 0.92, 1.0), 0.0, 0.1, Color(0.24, 0.92, 1.0), 8.5)

	_add_box(root, Vector3(24.0, 0.4, 24.0), Vector3(0.0, -0.2, -7.0), cobble_mat)
	_add_cylinder(root, 3.6, 4.0, 0.25, Vector3(0.0, 0.125, -5.8), cobble_mat, 32)

	# Glowing Arcane Rune Portal Arch
	_add_box(root, Vector3(0.75, 4.2, 0.75), Vector3(-2.3, 2.2, -7.6), brick_mat)
	_add_box(root, Vector3(0.75, 4.2, 0.75), Vector3(2.3, 2.2, -7.6), brick_mat)
	_add_box(root, Vector3(5.6, 0.75, 0.85), Vector3(0.0, 4.4, -7.6), brick_mat)

	var portal_ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 1.45
	torus.outer_radius = 1.62
	torus.rings = 32
	torus.ring_segments = 16
	portal_ring.mesh = torus
	portal_ring.position = Vector3(0.0, 2.25, -7.6)
	portal_ring.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	portal_ring.material_override = rune_mat
	root.add_child(portal_ring)

	# Hero Duel: Rogue_Hooded & Knight cleanly separated on left & right + Glowing Lanterns
	spawn_fitted_glb(root, LOCAL_MODELS + "Rogue_Hooded.glb", 1.85, Vector3(-1.45, 0.25, -4.5), 34.0, "ActionRogue")
	spawn_fitted_glb(root, LOCAL_MODELS + "Knight.glb", 1.92, Vector3(1.45, 0.25, -4.8), -36.0, "ActionKnight")
	_spawn_lit_lantern(root, Vector3(-3.1, 0.0, -4.0), 2.35, Color(1.0, 0.65, 0.22), 10.5, 2.2, 0.0)
	_spawn_lit_lantern(root, Vector3(3.1, 0.0, -4.0), 2.35, Color(1.0, 0.65, 0.22), 10.5, 2.2, 180.0)

	# Orbiting crystal sparks
	var orb_root := Node3D.new()
	orb_root.position = Vector3(0.0, 2.25, -7.6)
	root.add_child(orb_root)
	var orb_l := _add_sphere(orb_root, 0.14, Vector3(-1.55, 0.0, 0.0), gold_mat)
	var orb_r := _add_sphere(orb_root, 0.14, Vector3(1.55, 0.0, 0.0), rune_mat)
	orb_l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	orb_r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var sun := DirectionalLight3D.new()
	sun.look_at_from_position(Vector3(6.0, 4.5, -12.0), Vector3(0.0, 1.2, -5.0), Vector3.UP)
	sun.light_color = Color(1.0, 0.78, 0.56)
	sun.light_energy = 2.8
	sun.shadow_enabled = true
	root.add_child(sun)

	var portal_light := OmniLight3D.new()
	portal_light.position = Vector3(0.0, 2.2, -7.2)
	portal_light.light_color = Color(0.28, 0.88, 1.0)
	portal_light.light_energy = 3.2
	portal_light.omni_range = 8.0
	root.add_child(portal_light)

	var step_fn := func(dt: float, _elapsed: float) -> void:
		orb_root.rotation.z += dt * 2.8

	var reset_fn := func() -> void:
		orb_root.rotation = Vector3.ZERO

	return {
		"root": root,
		"hdri": "venice_sunset_1k.hdr",
		"hdri_energy": 0.90,
		"ambient_energy": 0.75,
		"cam_pos": Vector3(0.0, 1.72, 0.65),
		"cam_target": Vector3(0.0, 1.48, -5.8),
		"fov": 45.0,
		"step_fn": step_fn,
		"reset_fn": reset_fn,
	}


# ==============================================================================
# Stage 07: Studio Look-Dev Hero Diorama (Compatibility GLES3 / WebGL 2)
# ==============================================================================
func _build_stage_07_compat(parent: Node3D) -> Dictionary:
	var root := Node3D.new()
	root.name = "Stage_07_Compat"
	parent.add_child(root)

	var wood_mat := make_textured_pbr("dark_wooden_planks", Vector3(5.0, 5.0, 1.0), 0.45, 0.08, Color(0.85, 0.80, 0.76))
	var base_mat := make_textured_pbr("concrete_floor_02", Vector3(2.0, 2.0, 1.0), 0.35, 0.25, Color(0.24, 0.26, 0.32))
	var gold_trim := make_solid_pbr(Color(0.90, 0.72, 0.38), 0.92, 0.18)

	_add_box(root, Vector3(20.0, 0.4, 20.0), Vector3(0.0, -0.2, -5.0), wood_mat)
	# Turntable Pedestal
	_add_cylinder(root, 1.9, 2.1, 0.28, Vector3(0.0, 0.14, -4.2), base_mat, 36)
	_add_cylinder(root, 1.94, 1.94, 0.04, Vector3(0.0, 0.29, -4.2), gold_trim, 36)
	_add_cylinder(root, 0.48, 0.56, 0.72, Vector3(-0.35, 0.65, -4.1), base_mat, 28)

	spawn_fitted_glb(root, KHRONOS_MODELS + "DamagedHelmet.glb", 0.92, Vector3(-0.15, 1.01, -4.1), -16.0, "LookDevHelmet")
	spawn_fitted_glb(root, LOCAL_MODELS + "RobotExpressive.glb", 1.38, Vector3(1.05, 0.30, -4.45), -28.0, "LookDevRobot")
	var mini_dragon := spawn_fitted_glb(root, KHRONOS_MODELS + "DragonAttenuation.glb", 0.58, Vector3(-1.22, 0.30, -3.7), 22.0, "LookDevDragon")
	_apply_sculpted_statue_material(mini_dragon, Color(0.84, 0.64, 0.30), 0.88, 0.22)

	# Warm Orange vs Electric Cyan studio softbox glow panels in background (showcases Halation & 2D Strip LUT in GLES3)
	var warm_panel := make_solid_pbr(Color(1.0, 0.45, 0.08), 0.0, 0.1, Color(1.0, 0.42, 0.06), 3.2)
	warm_panel.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var cool_panel := make_solid_pbr(Color(0.05, 0.82, 1.0), 0.0, 0.1, Color(0.04, 0.84, 1.0), 3.2)
	cool_panel.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_add_box(root, Vector3(1.25, 3.0, 0.12), Vector3(-2.15, 1.75, -7.8), warm_panel, Vector3(0.0, 18.0, 0.0))
	_add_box(root, Vector3(1.25, 3.0, 0.12), Vector3(2.15, 1.75, -7.8), cool_panel, Vector3(0.0, -18.0, 0.0))

	var key := DirectionalLight3D.new()
	key.look_at_from_position(Vector3(3.5, 4.5, 0.5), Vector3(0.0, 1.1, -4.2), Vector3.UP)
	key.light_color = Color(1.0, 0.92, 0.84)
	key.light_energy = 1.95
	key.shadow_enabled = true
	root.add_child(key)

	var rim := DirectionalLight3D.new()
	rim.look_at_from_position(Vector3(-4.0, 3.2, -7.5), Vector3(0.0, 1.1, -4.2), Vector3.UP)
	rim.light_color = Color(0.35, 0.78, 1.0)
	rim.light_energy = 1.45
	root.add_child(rim)

	return {
		"root": root,
		"hdri": "studio_small_09_1k.hdr",
		"hdri_energy": 0.72,
		"ambient_energy": 0.58,
		"cam_pos": Vector3(0.0, 1.52, -0.45),
		"cam_target": Vector3(0.0, 1.15, -4.15),
		"fov": 42.0,
		"step_fn": Callable(),
		"reset_fn": Callable(),
	}
