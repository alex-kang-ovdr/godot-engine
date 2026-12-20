extends RefCounted

const Cloth = preload("cloth.gd")
const Binding = preload("binding.gd")
const WIDTH := 3
var ids := PackedInt32Array()
var centers := PackedVector3Array()
var rest := PackedVector3Array()
var cloth := Cloth.new()

# Fit the ribbon to the weighted vertices. Each row spans the dominant
# transverse axis, with the centre column on the bone's bind position.
func configure(chain: Dictionary, vertices: PackedVector3Array, joints: PackedInt32Array,
		weights: PackedFloat32Array, settings: Dictionary) -> bool:
	ids = PackedInt32Array(chain.indices)
	if ids.size() < 2 or chain.positions.size() != ids.size() * 3:
		return false
	for k in range(0, chain.positions.size(), 3):
		centers.append(Vector3(chain.positions[k], chain.positions[k+1], chain.positions[k+2]))
	var tip: Vector3 = centers[-1] + centers[-2].direction_to(centers[-1]) * settings.get("dummyBoneLength", 5) * 0.01
	centers.append(tip)
	var axis := centers[0].direction_to(tip)
	if axis.is_zero_approx():
		return false
	var side := axis.cross(Vector3.BACK if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized()
	var other := axis.cross(side)
	var widths: Array[Vector2] = []
	widths.resize(centers.size())
	widths.fill(Vector2.ZERO)
	for i in vertices.size():
		var best := -1
		var largest := 0.0
		for k in range(i*4, i*4+4):
			if joints[k] >= 17 and weights[k] > largest:
				best = joints[k]
				largest = weights[k]
		if not ids.has(best):
			continue
		var row := 0
		for j in range(1, centers.size()):
			if vertices[i].distance_squared_to(centers[j]) < vertices[i].distance_squared_to(centers[row]):
				row = j
		var local := vertices[i] - centers[row]
		widths[row] = widths[row].max(Vector2(absf(local.dot(side)), absf(local.dot(other))))
	var extent := Vector2.ZERO
	for w in widths:
		extent += w
	var swap := extent.y > extent.x * 1.05 or (extent.y >= extent.x * 0.9 and absf(side.x) > absf(other.x))
	var alpha := PackedFloat32Array()
	var a: Dictionary = settings.get("vertexAlphaA", {"x": 0.15, "y": 0.5})
	var b: Dictionary = settings.get("vertexAlphaB", {"x": 0.3, "y": 1.0})
	for i in centers.size():
		var radius := widths[i].y if swap else widths[i].x
		var edge: Vector3 = (other if swap else side) * clampf(radius, 0.001, 0.05)
		rest.append_array([centers[i]-edge, centers[i], centers[i]+edge])
		var t := float(i) / ids.size()
		var weight := remap(t, 0.0, a.x, 0.0, a.y) if t < a.x else remap(minf(t, b.x), a.x, b.x, a.y, b.y)
		alpha.append_array([weight, weight, weight])
	var options := settings.duplicate()
	options.railWidth = WIDTH
	return cloth.configure(rest, Cloth.grid_indices(WIDTH, centers.size()), alpha, options)

func apply(head: Transform3D, palette: Array[Transform3D], shapes: Array, reset: bool) -> bool:
	var targets := head * rest
	var anchor := Transform3D(head.basis, head * centers[0])
	if not cloth.step(targets, anchor, shapes, 1.0 / 60.0, reset):
		return false
	var animated: Array[Transform3D] = []
	for i in ids.size():
		animated.append(Transform3D(head.basis, head * centers[i]))
	var poses := Binding.chain_poses(animated, targets, cloth.points, WIDTH, cloth.settings.get("limitAngle", 85))
	if poses.size() != ids.size():
		return false
	for i in ids.size():
		palette[ids[i]] = poses[i].translated_local(-centers[i])
	return true
