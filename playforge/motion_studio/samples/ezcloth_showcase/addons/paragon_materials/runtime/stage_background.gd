class_name StageBackground
extends RefCounted

# Shared SSOT stage/backdrop controller for both NM (StandardMaterial3D) and
# Paragon (UE5 shader) viewers. Never uses Environment.BG_COLOR on Paragon
# because GLES3 applies a 4x luminance multiplier on BG_COLOR with those shaders.

const Studio = preload("paragon_studio_env.gd")

const BG_IDS := [
	"arena",
	"ue4_studio",
	"dramatic_rim",
	"neutral_lab",
	"hero_select",
]

const STUDIO_PRESET_MAP := {
	"ue4_studio": Studio.PRESET_UE4_STUDIO,
	"dramatic_rim": Studio.PRESET_DRAMATIC_RIM,
	"neutral_lab": Studio.PRESET_NEUTRAL_LAB,
	"hero_select": Studio.PRESET_UE_HERO_SELECT,
}

const STANDARD_PBR_BALANCE := {
	"ue4_studio": {"key": 0.92, "rim": 0.52, "fill": 0.34, "ambient": 0.42, "exposure": 0.90},
	"dramatic_rim": {"key": 1.08, "rim": 0.78, "fill": 0.16, "ambient": 0.30, "exposure": 0.92},
	"neutral_lab": {"key": 0.82, "rim": 0.38, "fill": 0.34, "ambient": 0.48, "exposure": 0.90},
	"hero_select": {"key": 0.92, "rim": 0.46, "fill": 0.36, "ambient": 0.50, "exposure": 0.90},
}

const CUBEMAP_BG_PARAMS := {
	"arena": {"gain": 0.45, "gamma": 1.15},
	"ue4_studio": {"gain": 0.28, "gamma": 1.25},
	"dramatic_rim": {"gain": 0.42, "gamma": 1.05},
	"neutral_lab": {"gain": 0.30, "gamma": 1.15},
	"hero_select": {"gain": 0.32, "gamma": 1.15},
}

static func _apply_cubemap_bg(sky_mat: ShaderMaterial, bg_id: String) -> void:
	var cfg: Dictionary = CUBEMAP_BG_PARAMS.get(bg_id, CUBEMAP_BG_PARAMS["arena"])
	sky_mat.set_shader_parameter("show_cubemap_bg", true)
	sky_mat.set_shader_parameter("bg_cubemap_gain", float(cfg.gain))
	sky_mat.set_shader_parameter("bg_cubemap_gamma", float(cfg.gamma))

static func _append_colored_mesh(st: SurfaceTool, shape: PrimitiveMesh, xform: Transform3D, col: Color) -> void:
	var arrays: Array = shape.get_mesh_arrays()
	if arrays.is_empty():
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms_v: Variant = arrays[Mesh.ARRAY_NORMAL]
	var norms: PackedVector3Array = norms_v if norms_v is PackedVector3Array else PackedVector3Array()
	var idxs_v: Variant = arrays[Mesh.ARRAY_INDEX]
	var idxs: PackedInt32Array = idxs_v if idxs_v is PackedInt32Array else PackedInt32Array()
	var n_xf := xform.basis.inverse().transposed()
	var has_n := norms.size() == verts.size()
	var count := idxs.size() if not idxs.is_empty() else verts.size()
	for k in count:
		var vi := idxs[k] if not idxs.is_empty() else k
		st.set_color(col)
		if has_n:
			st.set_normal((n_xf * norms[vi]).normalized())
		st.add_vertex(xform * verts[vi])

static func _add_batched(parent: Node3D, st: SurfaceTool, unshaded: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.64
	if unshaded:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

static func build_arena_visuals() -> Node3D:
	var root := Node3D.new()
	root.name = "ArenaVisuals"

	# Batch all static shaded & glow arena geometry into 2 draw calls.
	var st_shaded := SurfaceTool.new()
	st_shaded.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_glow := SurfaceTool.new()
	st_glow.begin(Mesh.PRIMITIVE_TRIANGLES)

	var bm := BoxMesh.new()
	bm.size = Vector3(16, 0.2, 12)
	_append_colored_mesh(st_shaded, bm, Transform3D(Basis.IDENTITY, Vector3(0, -0.1, 0)), Color("1b283a"))

	var grid_z := BoxMesh.new()
	grid_z.size = Vector3(0.007, 0.002, 10)
	var grid_x := BoxMesh.new()
	grid_x.size = Vector3(16, 0.002, 0.007)
	var col_grid := Color("475973")
	for i in range(-7, 8):
		_append_colored_mesh(st_glow, grid_z, Transform3D(Basis.IDENTITY, Vector3(i, 0, 0)), col_grid)
		_append_colored_mesh(st_glow, grid_x, Transform3D(Basis.IDENTITY, Vector3(0, 0, i)), col_grid)

	var col_ring := Color("52718b")
	for radius in [1.85, 1.94, 3.8]:
		var tm := TorusMesh.new()
		tm.inner_radius = radius - 0.008
		tm.outer_radius = radius + 0.008
		tm.rings = 48
		tm.ring_segments = 12
		_append_colored_mesh(st_glow, tm, Transform3D.IDENTITY, col_ring)

	var wall_m := BoxMesh.new()
	wall_m.size = Vector3(0.67, 6, 0.22)
	var bar_v := BoxMesh.new()
	bar_v.size = Vector3(0.03, 1.5, 0.04)
	var col_wall := Color("172438")
	var col_bar_v := Color("416984")
	for i in range(-9, 10):
		var x := i * 0.72
		_append_colored_mesh(st_shaded, wall_m, Transform3D(Basis.IDENTITY, Vector3(x, 2, -4.8)), col_wall)
		_append_colored_mesh(st_glow, bar_v, Transform3D(Basis.IDENTITY, Vector3(x, 1, -4.65)), col_bar_v)

	var bar_h := BoxMesh.new()
	bar_h.size = Vector3(16, 0.016, 0.04)
	var col_bar_h := Color("71b6ce")
	for y in [0.12, 0.18]:
		_append_colored_mesh(st_glow, bar_h, Transform3D(Basis.IDENTITY, Vector3(0, y, -4.45)), col_bar_h)

	var halo_m := TorusMesh.new()
	halo_m.inner_radius = 1.53 - 0.008
	halo_m.outer_radius = 1.53 + 0.008
	halo_m.rings = 48
	halo_m.ring_segments = 12
	_append_colored_mesh(st_glow, halo_m, Transform3D(Basis(Vector3.RIGHT, PI / 2), Vector3(0, 1.05, -4.2)), Color("729aba"))

	_add_batched(root, st_shaded, false)
	_add_batched(root, st_glow, true)
	return root

static func _ensure_studio(rig: Dictionary) -> void:
	if rig.has("studio_root"):
		return
	var host: Node3D = rig.host
	var camera: Camera3D = rig.camera
	var for_standard_pbr := bool(rig.for_standard_pbr)
	var studio_root := Node3D.new()
	studio_root.name = "StageStudioRoot"
	host.add_child(studio_root)

	var prev_fov := camera.fov
	var prev_near := camera.near
	var prev_far := camera.far
	var studio_rig := Studio.setup(studio_root, camera, Studio.PRESET_UE4_STUDIO)
	if for_standard_pbr:
		camera.fov = prev_fov
		camera.near = prev_near
		camera.far = prev_far
	var studio_floor := Studio.create_studio_floor(3.4)
	studio_root.add_child(studio_floor)
	rig["studio_root"] = studio_root
	rig["studio_rig"] = studio_rig
	rig["studio_floor"] = studio_floor

static func setup(host: Node3D, camera: Camera3D, for_standard_pbr: bool, default_bg: String) -> Dictionary:
	var arena_visuals := build_arena_visuals()
	host.add_child(arena_visuals)

	var rig := {
		"host": host,
		"camera": camera,
		"for_standard_pbr": for_standard_pbr,
		"current_bg": "",
		"arena_visuals": arena_visuals,
	}

	if for_standard_pbr:
		var arena_lights := Node3D.new()
		arena_lights.name = "ArenaLights"
		host.add_child(arena_lights)
		var lights := [
			[Vector3(-42, -32, 0), Color("fff2df"), 0.72, true],
			[Vector3(-22, 150, 0), Color("9adfff"), 0.48, false],
			[Vector3(-12, 18, 0), Color("ffeede"), 0.26, false],
		]
		for cfg in lights:
			var light := DirectionalLight3D.new()
			light.rotation_degrees = cfg[0]
			light.light_color = cfg[1]
			light.light_energy = cfg[2]
			light.shadow_enabled = cfg[3]
			if cfg[3]:
				light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
				light.directional_shadow_max_distance = 14.0
			arena_lights.add_child(light)

		var arena_env := Environment.new()
		var arena_sky := Sky.new()
		var arena_sky_mat := Studio.create_sky_material(Studio.PRESET_ARENA, true, float(CUBEMAP_BG_PARAMS["arena"].gain), float(CUBEMAP_BG_PARAMS["arena"].gamma))
		arena_sky.sky_material = arena_sky_mat
		arena_sky.process_mode = Sky.PROCESS_MODE_QUALITY
		arena_env.sky = arena_sky
		arena_env.background_mode = Environment.BG_SKY
		arena_env.background_energy_multiplier = 1.0
		arena_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		arena_env.ambient_light_color = Color("cde0ff")
		arena_env.ambient_light_energy = 0.46
		arena_env.tonemap_mode = Environment.TONE_MAPPER_ACES
		arena_env.tonemap_exposure = 0.90

		rig["arena_lights"] = arena_lights
		rig["arena_env"] = arena_env
		rig["arena_sky_mat"] = arena_sky_mat

	if not for_standard_pbr or default_bg != "arena":
		_ensure_studio(rig)

	apply(rig, default_bg)
	return rig

static func apply(rig: Dictionary, bg_id: String) -> String:
	if rig.is_empty():
		return ""
	var for_standard_pbr := bool(rig.for_standard_pbr)
	var chosen := bg_id if bg_id in BG_IDS else ("arena" if for_standard_pbr else "ue4_studio")
	rig["current_bg"] = chosen

	var camera: Camera3D = rig.camera
	var arena_visuals: Node3D = rig.arena_visuals

	if for_standard_pbr:
		var arena_lights: Node3D = rig.arena_lights
		if chosen == "arena":
			arena_visuals.visible = true
			arena_lights.visible = true
			if rig.has("studio_root"):
				(rig.studio_root as Node3D).visible = false
			_apply_cubemap_bg(rig.arena_sky_mat, "arena")
			camera.environment = rig.arena_env
		else:
			_ensure_studio(rig)
			var studio_root: Node3D = rig.studio_root
			var studio_rig: Dictionary = rig.studio_rig
			var studio_floor: MeshInstance3D = rig.studio_floor
			arena_visuals.visible = false
			arena_lights.visible = false
			studio_root.visible = true
			studio_floor.visible = true
			Studio.apply_view_mode(studio_rig, studio_floor, Studio.VIEW_MODE_LIT, int(STUDIO_PRESET_MAP[chosen]))
			_apply_cubemap_bg(studio_rig.sky_mat, chosen)
			var bal: Dictionary = STANDARD_PBR_BALANCE[chosen]
			var env: Environment = studio_rig.env
			var key: DirectionalLight3D = studio_rig.key
			var rim: DirectionalLight3D = studio_rig.rim
			var fill: DirectionalLight3D = studio_rig.fill
			key.light_energy = float(bal.key)
			rim.light_energy = float(bal.rim)
			fill.light_energy = float(bal.fill)
			env.ambient_light_energy = float(bal.ambient)
			env.tonemap_exposure = float(bal.exposure)
			camera.environment = env
	else:
		# Always keep Environment.BG_SKY active for Paragon shaders.
		_ensure_studio(rig)
		var studio_root: Node3D = rig.studio_root
		var studio_rig: Dictionary = rig.studio_rig
		var studio_floor: MeshInstance3D = rig.studio_floor
		studio_root.visible = true
		camera.environment = studio_rig.env
		if chosen == "arena":
			arena_visuals.visible = true
			studio_floor.visible = false
			Studio.apply_view_mode(studio_rig, studio_floor, Studio.VIEW_MODE_LIT, Studio.PRESET_ARENA)
			_apply_cubemap_bg(studio_rig.sky_mat, "arena")
		else:
			arena_visuals.visible = false
			studio_floor.visible = true
			Studio.apply_view_mode(studio_rig, studio_floor, Studio.VIEW_MODE_LIT, int(STUDIO_PRESET_MAP[chosen]))
			_apply_cubemap_bg(studio_rig.sky_mat, chosen)

	return chosen
