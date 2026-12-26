extends "res://scripts/chest_bone_map.gd"
## Test-only CPU reconstruction of the GPU skin.
var checks := []
var suit_ref
var previous_lod: int

func setup(suit, d, level: int) -> bool:
	suit_ref = suit
	previous_lod = suit._material.get_shader_parameter("surface_lod")
	if not super.setup(suit,d,level): return false
	for s in original.get_surface_count():
		var mat := original.surface_get_material(s)
		if mat == suit._material or (suit.lace and mat == suit.lace):
			checks.append([original.surface_get_arrays(s), mapped_mesh.surface_get_arrays(s)])
	return true

func _skin(a: Array, i: int, width: int, palette: Array[Transform3D]) -> Vector3:
	var result := Vector3.ZERO
	var vertex: Vector3 = a[Mesh.ARRAY_VERTEX][i]
	for j in range(i*width, (i+1)*width):
		result += (palette[a[Mesh.ARRAY_BONES][j]] * vertex) * a[Mesh.ARRAY_WEIGHTS][j]
	return result

func validate(d) -> Dictionary:
	var palette: Array[Transform3D] = []
	for i in skin.get_bind_count():
		palette.append(skeleton.get_bone_global_pose(parents[i]) * skin.get_bind_pose(i))
	var moved := 0
	var rotated := 0
	for i in children.size():
		if skeleton.get_bone_pose_rotation(children[i]).get_angle() > 0.0001: rotated += 1
		if skeleton.get_bone_pose_position(children[i]).distance_to(origins[i]) > 0.00001: moved += 1
	var count := 0
	var peak := 0.0
	var sq := 0.0
	var local := body.global_basis.transposed()
	for pair in checks:
		var links: PackedFloat32Array = pair[0][Mesh.ARRAY_CUSTOM1]
		for i in pair[0][Mesh.ARRAY_VERTEX].size():
			if links[i*4+3] <= 0: continue
			var tri := _triangle(int(links[i*4+lod]), links[i*4+3])
			var target := _skin(pair[0], i, 4, palette)
			for j in 3: target += local * d.render_deltas[tri[0][j]] * tri[1][j]
			var err := 1000.0 * target.distance_to(_skin(pair[1], i, 8, palette))
			if not is_finite(err): return {"ok": false}
			peak = maxf(peak, err)
			sq += err*err
			count += 1
	return {"ok": count == mapped and rotated > 0 and moved > 0, "count": count,
		"rotated":rotated,"moved": moved, "max_mm": peak, "rms_mm": sqrt(sq/maxi(count, 1))}

func detach() -> void:
	super.detach()
	suit_ref.set_surface_mode(previous_lod >= 0, previous_lod)
