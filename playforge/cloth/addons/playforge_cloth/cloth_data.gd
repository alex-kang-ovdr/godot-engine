@tool
class_name ClothData
extends Resource

## Unified per-vertex cloth authoring blueprint (StaticMesh & SkeletalMesh):
##   Fixed / Move / Invalid, MaxDistance, Backstop, Stiffness, StitchWeight
## Authored via Vertex Colors (ARRAY_COLOR), RGBA Mask Texture (UV0),
## 3D Viewport Brush Paint, or Axis Gradient Fill.

enum VertexState {
	FIXED = 0,
	MOVE = 1,
	INVALID = 2,
}

enum VertexColorChannel {
	CONSTANT = 0,
	R = 1,
	G = 2,
	B = 3,
	A = 4,
	INV_R = 5,
	INV_G = 6,
	INV_B = 7,
	INV_A = 8,
}

@export var vertex_count: int = 0
@export var vertex_states: PackedByteArray = PackedByteArray()
@export var max_distance: PackedFloat32Array = PackedFloat32Array()
@export var backstop_distance: PackedFloat32Array = PackedFloat32Array()
@export var stiffness: PackedFloat32Array = PackedFloat32Array()
@export var stitch_weight: PackedFloat32Array = PackedFloat32Array()
@export var reduction_cell_size: float = 0.04


func initialize_for_mesh(
		p_mesh: Mesh,
		p_surface_index: int = 0,
		p_default_state: VertexState = VertexState.MOVE,
		p_default_max_dist: float = 0.0,
		p_default_backstop: float = 0.015,
		p_default_stiffness: float = 1.0,
		p_default_stitch: float = 1.0) -> bool:
	if p_mesh == null or p_surface_index < 0 or p_surface_index >= p_mesh.get_surface_count():
		return false
	var arrays: Array = p_mesh.surface_get_arrays(p_surface_index)
	if arrays.is_empty():
		return false
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	vertex_count = verts.size()
	vertex_states.resize(vertex_count)
	max_distance.resize(vertex_count)
	backstop_distance.resize(vertex_count)
	stiffness.resize(vertex_count)
	stitch_weight.resize(vertex_count)
	for i in range(vertex_count):
		vertex_states[i] = int(p_default_state)
		max_distance[i] = p_default_max_dist
		backstop_distance[i] = p_default_backstop
		stiffness[i] = p_default_stiffness
		stitch_weight[i] = p_default_stitch
	emit_changed()
	return true


static func sample_color_channel(p_col: Color, p_channel: int, p_range: Vector2, p_const_value: float) -> float:
	if p_channel == VertexColorChannel.CONSTANT:
		return p_const_value
	var raw: float = 1.0
	match p_channel:
		VertexColorChannel.R: raw = p_col.r
		VertexColorChannel.G: raw = p_col.g
		VertexColorChannel.B: raw = p_col.b
		VertexColorChannel.A: raw = p_col.a
		VertexColorChannel.INV_R: raw = 1.0 - p_col.r
		VertexColorChannel.INV_G: raw = 1.0 - p_col.g
		VertexColorChannel.INV_B: raw = 1.0 - p_col.b
		VertexColorChannel.INV_A: raw = 1.0 - p_col.a
	return lerpf(p_range.x, p_range.y, clampf(raw, 0.0, 1.0))


## EzCloth422-compatible direct Vertex Color (Mesh.ARRAY_COLOR) import:
##   Default: Alpha <= fixed_alpha_threshold -> FIXED, Alpha > threshold -> MOVE
##   Optional channel blends for max_distance, backstop_distance, stiffness, stitch_weight.
func import_from_vertex_colors(
		p_mesh: Mesh,
		p_surface_index: int = 0,
		p_options: Dictionary = {}) -> bool:
	if p_mesh == null or p_surface_index < 0 or p_surface_index >= p_mesh.get_surface_count():
		return false
	var arrays: Array = p_mesh.surface_get_arrays(p_surface_index)
	if arrays.size() <= Mesh.ARRAY_COLOR or arrays[Mesh.ARRAY_COLOR] == null:
		return false
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	if verts.is_empty() or colors.size() != verts.size():
		return false

	var fixed_alpha: float = float(p_options.get("fixed_alpha_threshold", 0.05))
	var md_chan: int = int(p_options.get("max_distance_channel", VertexColorChannel.CONSTANT))
	var md_range: Vector2 = p_options.get("max_distance_range", Vector2(0.0, 0.5))
	var md_const: float = float(p_options.get("max_distance_const", 0.0))
	var bs_chan: int = int(p_options.get("backstop_channel", VertexColorChannel.CONSTANT))
	var bs_range: Vector2 = p_options.get("backstop_range", Vector2(0.0, 0.05))
	var bs_const: float = float(p_options.get("backstop_const", 0.015))
	var st_chan: int = int(p_options.get("stiffness_channel", VertexColorChannel.CONSTANT))
	var st_range: Vector2 = p_options.get("stiffness_range", Vector2(0.2, 1.0))
	var st_const: float = float(p_options.get("stiffness_const", 1.0))
	var sw_chan: int = int(p_options.get("stitch_channel", VertexColorChannel.CONSTANT))
	var sw_range: Vector2 = p_options.get("stitch_range", Vector2(0.0, 1.0))
	var sw_const: float = float(p_options.get("stitch_const", 1.0))

	vertex_count = verts.size()
	vertex_states.resize(vertex_count)
	max_distance.resize(vertex_count)
	backstop_distance.resize(vertex_count)
	stiffness.resize(vertex_count)
	stitch_weight.resize(vertex_count)

	for i in range(vertex_count):
		var col: Color = colors[i]
		vertex_states[i] = int(VertexState.FIXED) if col.a <= fixed_alpha else int(VertexState.MOVE)
		max_distance[i] = maxf(0.0, sample_color_channel(col, md_chan, md_range, md_const))
		backstop_distance[i] = maxf(0.0, sample_color_channel(col, bs_chan, bs_range, bs_const))
		stiffness[i] = clampf(sample_color_channel(col, st_chan, st_range, st_const), 0.05, 1.0)
		stitch_weight[i] = clampf(sample_color_channel(col, sw_chan, sw_range, sw_const), 0.0, 1.0)
	emit_changed()
	return true


## Imports per-vertex cloth masks from an RGBA Image using the mesh's UV0 channel:
##   R < 0.25 -> FIXED, 0.25 <= R < 0.65 -> INVALID, R >= 0.65 -> MOVE
##   G * p_max_distance_scale -> max_distance (meters)
##   B * p_backstop_scale     -> backstop_distance (meters)
##   A                        -> stiffness multiplier (0.05..1.0)
func import_from_mask_texture(
		p_mesh: Mesh,
		p_surface_index: int,
		p_image: Image,
		p_max_distance_scale: float = 0.5,
		p_backstop_scale: float = 0.05) -> bool:
	if p_mesh == null or p_image == null or p_image.is_empty():
		return false
	if p_surface_index < 0 or p_surface_index >= p_mesh.get_surface_count():
		return false
	var arrays: Array = p_mesh.surface_get_arrays(p_surface_index)
	if arrays.size() <= Mesh.ARRAY_TEX_UV:
		return false
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	if verts.is_empty() or uvs.size() != verts.size():
		return false

	vertex_count = verts.size()
	vertex_states.resize(vertex_count)
	max_distance.resize(vertex_count)
	backstop_distance.resize(vertex_count)
	stiffness.resize(vertex_count)
	stitch_weight.resize(vertex_count)

	var w: int = p_image.get_width()
	var h: int = p_image.get_height()
	for i in range(vertex_count):
		var uv: Vector2 = uvs[i]
		var px: int = clampi(int(round(clampf(uv.x, 0.0, 1.0) * float(w - 1))), 0, w - 1)
		var py: int = clampi(int(round(clampf(uv.y, 0.0, 1.0) * float(h - 1))), 0, h - 1)
		var col: Color = p_image.get_pixel(px, py)
		if col.r < 0.25:
			vertex_states[i] = int(VertexState.FIXED)
		elif col.r < 0.65:
			vertex_states[i] = int(VertexState.INVALID)
		else:
			vertex_states[i] = int(VertexState.MOVE)
		max_distance[i] = col.g * p_max_distance_scale
		backstop_distance[i] = col.b * p_backstop_scale
		stiffness[i] = clampf(col.a, 0.05, 1.0)
		stitch_weight[i] = 1.0
	emit_changed()
	return true


## Gradient Auto-Pin / Weight Fill along an arbitrary axis (CustomEditor SGradientEditor concept).
## p_axis points from start (t=0, pinned end) to end (t=1, free hem).
func fill_gradient(
		p_mesh: Mesh,
		p_surface_index: int,
		p_axis: Vector3 = Vector3(0.0, -1.0, 0.0),
		p_channel: String = "state",
		p_start_val: float = 0.0,
		p_end_val: float = 1.0,
		p_fixed_ratio: float = 0.12) -> bool:
	if p_mesh == null or p_surface_index < 0 or p_surface_index >= p_mesh.get_surface_count():
		return false
	var arrays: Array = p_mesh.surface_get_arrays(p_surface_index)
	if arrays.is_empty():
		return false
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	if verts.is_empty():
		return false
	if vertex_count != verts.size():
		initialize_for_mesh(p_mesh, p_surface_index)

	var dir: Vector3 = p_axis.normalized()
	if dir.length_squared() < 0.25:
		dir = Vector3(0.0, -1.0, 0.0)

	var min_p: float = INF
	var max_p: float = -INF
	for i in range(vertex_count):
		var proj: float = verts[i].dot(dir)
		min_p = minf(min_p, proj)
		max_p = maxf(max_p, proj)
	var span: float = maxf(1e-5, max_p - min_p)

	if stitch_weight.size() != vertex_count:
		stitch_weight.resize(vertex_count)
		stitch_weight.fill(1.0)

	for i in range(vertex_count):
		var t: float = clampf((verts[i].dot(dir) - min_p) / span, 0.0, 1.0)
		match p_channel:
			"state":
				vertex_states[i] = int(VertexState.FIXED) if t <= p_fixed_ratio else int(VertexState.MOVE)
			"max_distance":
				max_distance[i] = maxf(0.0, lerpf(p_start_val, p_end_val, t))
			"backstop_distance":
				backstop_distance[i] = maxf(0.0, lerpf(p_start_val, p_end_val, t))
			"stiffness":
				stiffness[i] = clampf(lerpf(p_start_val, p_end_val, t), 0.05, 1.0)
			"stitch_weight":
				stitch_weight[i] = clampf(lerpf(p_start_val, p_end_val, t), 0.0, 1.0)
	emit_changed()
	return true


## 3D Sphere Brush Paint helper (supports optional X-mirror symmetry for characters/capes/flags).
## p_channel: "state", "max_distance", "backstop_distance", "stiffness", "stitch_weight"
func paint_sphere(
		p_mesh_vertices: PackedVector3Array,
		p_mesh_global_xform: Transform3D,
		p_world_center: Vector3,
		p_world_radius: float,
		p_channel: String,
		p_value: float,
		p_mirror_x: bool = false) -> int:
	if p_mesh_vertices.size() != vertex_count or p_world_radius <= 0.0:
		return 0
	if stitch_weight.size() != vertex_count:
		stitch_weight.resize(vertex_count)
		stitch_weight.fill(1.0)
	var local_center: Vector3 = p_mesh_global_xform.affine_inverse() * p_world_center
	var mirror_center := Vector3(-local_center.x, local_center.y, local_center.z)
	var radius_sq: float = p_world_radius * p_world_radius
	var painted: int = 0
	for i in range(vertex_count):
		var hit: bool = p_mesh_vertices[i].distance_squared_to(local_center) <= radius_sq
		if not hit and p_mirror_x:
			hit = p_mesh_vertices[i].distance_squared_to(mirror_center) <= radius_sq
		if hit:
			match p_channel:
				"state":
					vertex_states[i] = clampi(int(round(p_value)), 0, 2)
				"max_distance":
					max_distance[i] = maxf(0.0, p_value)
				"backstop_distance":
					backstop_distance[i] = maxf(0.0, p_value)
				"stiffness":
					stiffness[i] = clampf(p_value, 0.05, 1.0)
				"stitch_weight":
					stitch_weight[i] = clampf(p_value, 0.0, 1.0)
			painted += 1
	if painted > 0:
		emit_changed()
	return painted


func capture_undo_snapshot() -> Dictionary:
	return {
		"vertex_count": vertex_count,
		"vertex_states": vertex_states.duplicate(),
		"max_distance": max_distance.duplicate(),
		"backstop_distance": backstop_distance.duplicate(),
		"stiffness": stiffness.duplicate(),
		"stitch_weight": stitch_weight.duplicate(),
	}


func restore_undo_snapshot(p_snap: Dictionary) -> void:
	if p_snap.is_empty():
		return
	vertex_count = int(p_snap.get("vertex_count", 0))
	vertex_states = (p_snap.get("vertex_states", PackedByteArray()) as PackedByteArray).duplicate()
	max_distance = (p_snap.get("max_distance", PackedFloat32Array()) as PackedFloat32Array).duplicate()
	backstop_distance = (p_snap.get("backstop_distance", PackedFloat32Array()) as PackedFloat32Array).duplicate()
	stiffness = (p_snap.get("stiffness", PackedFloat32Array()) as PackedFloat32Array).duplicate()
	stitch_weight = (p_snap.get("stitch_weight", PackedFloat32Array()) as PackedFloat32Array).duplicate()
	emit_changed()


func to_mask_dictionary() -> Dictionary:
	return {
		"states": vertex_states,
		"max_distance": max_distance,
		"backstop_distance": backstop_distance,
		"stiffness": stiffness,
		"stitch_weight": stitch_weight,
	}
