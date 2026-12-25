extends RefCounted
## Procedural stand-ins used when the Kepler GLBs are not present (assets/kepler/ missing).
## They follow the same Kepler contract as the real assets: one mesh, mount at the origin,
## COLOR.r = yaw, COLOR.gba = barrels, -Z forward, Muzzle sockets at the barrel tips.

const TurretModel := preload("res://scripts/turret_model.gd")
const Specs := preload("res://scripts/kepler_specs.gd")
const SHADER := preload("res://shaders/kepler_module_mask_instanced.gdshader")

const MOUNT := Color(0, 0, 0, 0)
const HEAD := Color(1, 0, 0, 0)
const BARREL := [Color(1, 1, 0, 0), Color(1, 0, 1, 0), Color(1, 0, 0, 1)]


static func make_models(slew_preset := "kepler") -> Array:
	return [
		_make("heavy_turret", 3, 0.11, 1.5, Color(0.62, 0.58, 0.50), slew_preset),
		_make("cannon", 2, 0.16, 1.6, Color(0.36, 0.42, 0.48), slew_preset),
		_make("aa_turret", 0, 0.0, 0.0, Color(0.30, 0.38, 0.42), slew_preset),
	]


static func _make(kind: String, barrels: int, radius: float, length: float, tint: Color, slew_preset: String) -> Resource:
	var m: Resource = TurretModel.new()
	Specs.apply(m, kind, slew_preset)
	var parts := []
	var plinth := BoxMesh.new()
	plinth.size = Vector3(1.8, 0.25, 1.8)
	parts.append([plinth, Transform3D(Basis(), Vector3(0, 0.125, 0)), MOUNT])
	var ring := CylinderMesh.new()
	ring.top_radius = 0.65
	ring.bottom_radius = 0.8
	ring.height = 0.45
	parts.append([ring, Transform3D(Basis(), Vector3(0, 0.475, 0)), MOUNT])
	var body := BoxMesh.new()
	body.size = Vector3(1.1, 0.55, 1.2)
	parts.append([body, Transform3D(Basis(), Vector3(0, 1.0, 0.1)), HEAD])
	var muzzles := PackedVector3Array()
	var spacing := radius * 2.6
	var count := barrels if barrels > 0 else 2
	for k in count:
		var tube := CylinderMesh.new()
		tube.top_radius = radius if barrels > 0 else 0.08
		tube.bottom_radius = tube.top_radius * 1.15
		tube.height = length if barrels > 0 else 1.2
		var x := (float(k) - float(count - 1) * 0.5) * maxf(spacing, 0.4)
		var z := -0.5 - tube.height * 0.5
		parts.append([tube, Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(x, 1.02, z)), BARREL[k] if barrels > 0 else HEAD])
		if barrels > 0:
			muzzles.append(Vector3(x, 1.02, z - tube.height * 0.5))
	m.muzzles = muzzles
	var mat := ShaderMaterial.new()
	mat.shader = SHADER
	mat.set_shader_parameter(&"base_color", tint)
	mat.set_shader_parameter(&"metalness", 0.45)
	mat.set_shader_parameter(&"surface_roughness", 0.55)
	m.mesh = _merge(parts)
	m.mesh.surface_set_material(0, mat)
	m.source_path = "placeholder"
	m.apply_motion_uniforms()
	return m


static func _merge(parts: Array) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for part in parts:
		var arrays: Array = (part[0] as PrimitiveMesh).get_mesh_arrays()
		var xf: Transform3D = part[1]
		var col: Color = part[2]
		var base_index := verts.size()
		var pv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var pn: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var pu: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		for i in pv.size():
			verts.append(xf * pv[i])
			normals.append((xf.basis * pn[i]).normalized())
			uvs.append(pu[i] if i < pu.size() else Vector2.ZERO)
			colors.append(col)
		for idx in (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array):
			indices.append(base_index + idx)
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = verts
	out[Mesh.ARRAY_NORMAL] = normals
	out[Mesh.ARRAY_TEX_UV] = uvs
	out[Mesh.ARRAY_COLOR] = colors
	out[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	return mesh
