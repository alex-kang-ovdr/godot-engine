@tool
class_name ClothData
extends Resource

## Shared per-vertex cloth authoring blueprint (Fixed / Move / Invalid, MaxDistance,
## Backstop, Stiffness) authored via 3D Brush Paint or RGBA Mask Texture Import.

enum VertexState {
	FIXED = 0,
	MOVE = 1,
	INVALID = 2,
}

@export var vertex_count: int = 0
@export var vertex_states: PackedByteArray = PackedByteArray()
@export var max_distance: PackedFloat32Array = PackedFloat32Array()
@export var backstop_distance: PackedFloat32Array = PackedFloat32Array()
@export var stiffness: PackedFloat32Array = PackedFloat32Array()
@export var reduction_cell_size: float = 0.04


func initialize_for_mesh(
		p_mesh: Mesh,
		p_surface_index: int = 0,
		p_default_state: VertexState = VertexState.MOVE,
		p_default_max_dist: float = 0.0,
		p_default_backstop: float = 0.015,
		p_default_stiffness: float = 1.0) -> bool:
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
	for i in range(vertex_count):
		vertex_states[i] = int(p_default_state)
		max_distance[i] = p_default_max_dist
		backstop_distance[i] = p_default_backstop
		stiffness[i] = p_default_stiffness
	emit_changed()
	return true


## Imports per-vertex cloth masks from an RGBA Image using the mesh's UV0 channel:
##   R < 0.25 -> FIXED, 0.25 <= R <= 0.75 -> INVALID, R > 0.75 -> MOVE (or smooth weight)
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
	emit_changed()
	return true


## 3D Sphere Brush Paint helper (used by both interactive EditorPlugin and headless tests).
## p_channel: "state", "max_distance", "backstop_distance", "stiffness"
## Returns number of vertices modified.
func paint_sphere(
		p_mesh_vertices: PackedVector3Array,
		p_mesh_global_xform: Transform3D,
		p_world_center: Vector3,
		p_world_radius: float,
		p_channel: String,
		p_value: float) -> int:
	if p_mesh_vertices.size() != vertex_count or p_world_radius <= 0.0:
		return 0
	var local_center: Vector3 = p_mesh_global_xform.affine_inverse() * p_world_center
	var radius_sq: float = p_world_radius * p_world_radius
	var painted: int = 0
	for i in range(vertex_count):
		if p_mesh_vertices[i].distance_squared_to(local_center) <= radius_sq:
			match p_channel:
				"state":
					vertex_states[i] = clampi(int(round(p_value)), 0, 2)
				"max_distance":
					max_distance[i] = maxf(0.0, p_value)
				"backstop_distance":
					backstop_distance[i] = maxf(0.0, p_value)
				"stiffness":
					stiffness[i] = clampf(p_value, 0.05, 1.0)
			painted += 1
	if painted > 0:
		emit_changed()
	return painted


func to_mask_dictionary() -> Dictionary:
	return {
		"states": vertex_states,
		"max_distance": max_distance,
		"backstop_distance": backstop_distance,
		"stiffness": stiffness,
	}
