extends Node3D

# A procedural test rig. Every hair segment and skirt panel follows the same
# Skeleton3D joints as the Motion Studio ODA preview, including when disabled.
const WHITE := Color("f1efff")
const INK := Color("222044")
const VIOLET := Color("9271ff")
const MINT := Color("51f4de")
const PINK := Color("ff81b1")
var head := Node3D.new()
var body := Node3D.new()
var eyes: Array[Node3D] = []
var arms: Array[Node3D] = []
var legs: Array[Node3D] = []
var locks: Array[MeshInstance3D] = []
var cloth := ImmediateMesh.new()
var mat := StandardMaterial3D.new()
var rig: Skeleton3D
var strands: Array

func _part(parent: Node3D, shape: PrimitiveMesh, pos: Vector3, size: Vector3, tint: Color, glow := false) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	material.roughness = 0.47 if tint == INK else 0.60
	material.metallic_specular = 0.22
	if glow:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shape.material = material
	part.mesh = shape
	part.position = pos
	part.scale = size
	parent.add_child(part)
	return part

func _orb(parent: Node3D, pos: Vector3, size: Vector3, tint: Color, glow := false) -> MeshInstance3D:
	var shape := SphereMesh.new()
	shape.radial_segments = 28
	shape.rings = 14
	return _part(parent, shape, pos, size, tint, glow)

func _tube(parent: Node3D, pos: Vector3, top: float, bottom: float, height: float, tint: Color) -> MeshInstance3D:
	var shape := CylinderMesh.new()
	shape.radial_segments = 20
	shape.top_radius = top
	shape.bottom_radius = bottom
	shape.height = height
	return _part(parent, shape, pos, Vector3.ONE, tint)

func build(preview) -> void:
	rig = preview.skeleton
	strands = preview._strands
	add_child(head)
	add_child(body)
	# Widen the auxiliary rig to fit the helmet and flare the lower hem.
	for i in strands.size():
		var strand: PackedInt32Array = strands[i]
		for k in strand.size():
			var xf := rig.get_bone_rest(strand[k])
			if i < 2:
				var sign_x := -1.0 if i == 0 else 1.0
				xf.origin = Vector3(0.34 * sign_x, 0.04, -0.06) if k == 0 else Vector3(0.04 * sign_x, -0.14, -0.016)
			else:
				xf.origin.x *= 1.26
				xf.origin.z *= 1.26
			rig.set_bone_rest(strand[k], xf)
	rig.reset_bone_poses()
	preview.modifier.rebuild_chains()
	_orb(head, Vector3.ZERO, Vector3(0.68, 0.56, 0.55), WHITE)
	_orb(head, Vector3(0, -0.018, 0.103), Vector3(0.617, 0.435, 0.4), INK)
	_orb(head, Vector3(0, -0.07, 0.304), Vector3(0.046, 0.014, 0.009), MINT, true)
	_tube(body, Vector3(0, 0.21, 0), 0.133, 0.155, 0.39, INK)
	_orb(body, Vector3(0, 0.275, 0), Vector3(0.386, 0.347, 0.332), WHITE)
	_tube(body, Vector3(0, 0.415, 0), 0.115, 0.111, 0.12, VIOLET)
	_tube(body, Vector3(0, 0.035, 0), 0.166, 0.207, 0.10, INK)
	_tube(body, Vector3(0, 0.032, 0), 0.185, 0.195, 0.018, MINT)
	_orb(body, Vector3(0, 0.277, 0.165), Vector3(0.12, 0.12, 0.045), INK)
	_orb(body, Vector3(0, 0.277, 0.19), Vector3(0.069, 0.069, 0.018), MINT, true)
	for side in [-1.0, 1.0]:
		var ear := _tube(head, Vector3(0.2 * side, 0.224, -0.02), 0.018, 0.112, 0.232, VIOLET)
		ear.rotation.z = -side * 0.35
		ear.scale.z = 0.68
		var insert := _tube(head, Vector3(0.2 * side, 0.227, 0.014), 0.009, 0.075, 0.155, PINK)
		insert.rotation.z = ear.rotation.z
		insert.scale.z = 0.61
		_orb(head, Vector3(side * 0.323, 0.02, 0), Vector3(0.17, 0.24, 0.245), VIOLET)
		_orb(head, Vector3(side * 0.38, 0.02, 0.023), Vector3(0.065, 0.16, 0.16), INK)
		_orb(head, Vector3(side * 0.402, 0.02, 0.027), Vector3(0.03, 0.095, 0.095), MINT, true)
		eyes.append(_orb(head, Vector3(side * 0.115, 0.005, 0.285), Vector3(0.046, 0.105, 0.028), MINT, true))
		_orb(head, Vector3(side * 0.181, -0.056, 0.264), Vector3(0.058, 0.019, 0.015), PINK, true)
		var arm := Node3D.new()
		body.add_child(arm)
		arm.position = Vector3(side * 0.18, 0.335, 0)
		arm.rotation.z = side * 0.4
		arms.append(arm)
		_orb(arm, Vector3.ZERO, Vector3(0.147, 0.147, 0.147), VIOLET)
		_tube(arm, Vector3(0, -0.16, 0), 0.051, 0.044, 0.29, INK)
		_orb(arm, Vector3(0, -0.29, 0.025), Vector3(0.164, 0.278, 0.163), WHITE)
		_orb(arm, Vector3(0, -0.402, 0.045), Vector3(0.133, 0.145, 0.14), INK)
		var leg := Node3D.new()
		body.add_child(leg)
		leg.position = Vector3(side * 0.096, -0.05, 0)
		leg.rotation.z = side * 0.085
		legs.append(leg)
		_tube(leg, Vector3(0, -0.35, 0), 0.078, 0.053, 0.65, INK)
		_tube(leg, Vector3(0, -0.47, 0), 0.08, 0.084, 0.037, VIOLET)
		_orb(leg, Vector3(0, -0.57, 0.008), Vector3(0.193, 0.31, 0.19), WHITE)
		_orb(leg, Vector3(0, -0.687, 0.05), Vector3(0.202, 0.153, 0.289), VIOLET)
		_orb(leg, Vector3(0, -0.729, 0.055), Vector3(0.196, 0.074, 0.29), INK)
		for k in 5:
			var tint := VIOLET.lerp(Color("65ddff"), k / 4.0)
			locks.append(_orb(self, Vector3.ZERO, Vector3.ONE, tint))
	var skirt := MeshInstance3D.new()
	skirt.mesh = cloth
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.roughness = 0.74
	skirt.material_override = mat
	add_child(skirt)

func animate(t: float, motion: int) -> void:
	var wave := sin(TAU * t / 2.0)
	var bounce := sin(TAU * t)
	var step := 0.0 if motion == 2 else (1.0 if motion == 1 else 0.25)
	var sway := wave * (0.26 if motion == 0 else 0.05) if motion != 2 else 0.0
	var hips := Vector3(sway, 0.89 + step * absf(bounce) * 0.08, 0)
	var crown := hips + Vector3(0.052 * wave, 0.565 + 0.02 * bounce, 0.0)
	body.position = hips
	head.position = crown
	head.rotation = Vector3(0.04 * bounce, 0.21 * wave, -0.105 * wave)
	for i in 2:
		eyes[i].scale.y = 0.012 if fposmod(t, 3.7) > 3.57 else 0.105
		arms[i].rotation.x = (1 if i else -1) * (0.2 + 0.72 * step) * bounce
		legs[i].rotation.x = (-1 if i else 1) * 0.72 * step * bounce
	rig.reset_bone_poses()
	rig.set_bone_pose_position(0, crown)
	rig.set_bone_pose_rotation(0, head.quaternion)
	rig.set_bone_pose_position(1, hips)

func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color) -> void:
	var normal := (b - a).cross(c - a).normalized()
	cloth.surface_set_normal(normal)
	cloth.surface_set_color(tint)
	for v in [a, b, c, a, c, d]:
		cloth.surface_add_vertex(v)

func update_mesh() -> void:
	for i in 2:
		for k in 5:
			var p := rig.get_bone_global_pose(strands[i][k]).origin
			var q := rig.get_bone_global_pose(strands[i][k + 1]).origin
			var part := locks[i * 5 + k]
			part.position = (p + q) * 0.5
			part.quaternion = Quaternion(Vector3.DOWN, (q - p).normalized())
			var width := 0.184 - k * 0.014
			part.scale = Vector3(width, p.distance_to(q) * 1.57, width * 0.86)
	cloth.clear_surfaces()
	cloth.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 8:
		var left: PackedInt32Array = strands[i + 2]
		var right: PackedInt32Array = strands[2 + (i + 1) % 8]
		for k in 3:
			var a := rig.get_bone_global_pose(left[k]).origin
			var b := rig.get_bone_global_pose(right[k]).origin
			var c := rig.get_bone_global_pose(right[k + 1]).origin
			var d := rig.get_bone_global_pose(left[k + 1]).origin
			var m := (a + b) * 0.5
			var n := (c + d) * 0.5
			var out := Vector3(m.x - body.position.x, 0, m.z).normalized()
			m += out * 0.027
			n += out * 0.027
			for j in 2:
				var p := a if j == 0 else m
				var q := m if j == 0 else b
				var r := n if j == 0 else c
				var s := d if j == 0 else n
				var tint := Color("6c54d5") if j == 0 else Color("4835a6")
				if k == 2:
					_quad(p, q, q.lerp(r, 0.72), p.lerp(s, 0.72), tint)
					_quad(p.lerp(s, 0.72), q.lerp(r, 0.72), r, s, MINT)
				else:
					_quad(p, q, r, s, tint)
	cloth.surface_end()
