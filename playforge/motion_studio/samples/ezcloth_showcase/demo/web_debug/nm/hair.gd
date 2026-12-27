extends RefCounted

# Rigidly bound hair cards (Amber). Rigged characters use ezcloth_hair.gd.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const HairData = preload("res://scripts/ezcloth_profiles/hair.gd")
const RANGE := HairData.LEGACY_CARD.range
const CLEARANCE := HairData.LEGACY_CARD.clearance
var cloth := Cloth.new()
var _ids := PackedInt32Array()
var render := ArrayMesh.new()
var _face_center_local := Vector3.ZERO
var item: MeshInstance3D
var surface: Array
var material: Material
var rest: PackedVector3Array
var pos: PackedVector3Array
var normal: PackedVector3Array
var support: PackedFloat32Array
var limits: PackedFloat32Array
var active_verts: PackedInt32Array
var previous := Transform3D.IDENTITY
var fresh := true
## World-space gravity direction and strength multiplier (magnitude is clamped to 0..2).
var gravity_vector := HairData.DEFAULT_GRAVITY
var _min_gap_seen := INF
var _peak_seen := 0.0

func _compute_face_planes(face: MeshInstance3D, to_local_xform: Transform3D, up_bias: float) -> PackedVector3Array:
	var raw_skin: PackedVector3Array = face.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var skin := PackedVector3Array()
	skin.resize(raw_skin.size())
	var lo := Vector3(INF, INF, INF)
	var hi := Vector3(-INF, -INF, -INF)
	for i in raw_skin.size():
		var p := to_local_xform * raw_skin[i]
		skin[i] = p
		lo = lo.min(p)
		hi = hi.max(p)
	_face_center_local = (lo + hi) * 0.5 + Vector3(0.0, up_bias, 0.0)
	return skin

func _support_along(skin: PackedVector3Array, n: Vector3) -> float:
	var plane := -INF
	for point in skin:
		plane = maxf(plane, point.dot(n))
	return plane

func setup(hair: MeshInstance3D, face: MeshInstance3D) -> bool:
	item = hair
	surface = item.mesh.surface_get_arrays(0)
	for ci in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
		surface[ci] = null
	material = item.mesh.surface_get_material(0)
	rest = surface[Mesh.ARRAY_VERTEX].duplicate()
	var skin := _compute_face_planes(face, Transform3D.IDENTITY, HairData.LEGACY_CARD.face_center_up_bias_m)
	var center := _face_center_local
	normal.clear()
	support.clear()
	limits.clear()
	active_verts.clear()
	for i in rest.size():
		var v := rest[i]
		var n := (v - center).normalized()
		if n.is_zero_approx():
			n = Vector3.UP
		normal.append(n)
		var plane := _support_along(skin, n)
		support.append(plane)
		rest[i] += n * maxf(0.0, plane + CLEARANCE - v.dot(n))
		var lim := RANGE * smoothstep(HairData.LEGACY_CARD.limit_smoothstep_y.x, HairData.LEGACY_CARD.limit_smoothstep_y.y, v.y - center.y)
		limits.append(lim)
		if lim > 0.0:
			active_verts.append(i)
	var weights := PackedFloat32Array()
	var planes := PackedVector4Array()
	_ids.resize(rest.size())
	for i in rest.size():
		_ids[i] = i
		weights.append(1.0 if limits[i] > 0.0 else 0.0)
		var n := normal[i]
		planes.append(Vector4(n.x, n.y, n.z, 0.0))
	if not cloth.configure(rest, surface[Mesh.ARRAY_INDEX], weights, {
			"targetFramerate":HairData.LEGACY_CARD.target_framerate, "subSteps":HairData.LEGACY_CARD.substeps, "enableStandard":HairData.LEGACY_CARD.enableStandard, "standardStiffness":HairData.LEGACY_CARD.standard_stiffness,
			"enableStretch":HairData.LEGACY_CARD.enableStretch, "enableBend":HairData.LEGACY_CARD.enableBend, "damping":1.0 - exp(-HairData.LEGACY_CARD.damping_rate / float(HairData.LEGACY_CARD.target_framerate)),
			"maxTravelCm":RANGE * 100.0, "simulationMethod":1}):
		return false
	if not cloth.solver.set_projection_limits(_ids, limits, planes):
		return false
	for i in active_verts:
		if not cloth.solver.set_dynamic_attachment(i, rest[i], HairData.LEGACY_CARD.attachment_compliance):
			return false
	reset_state()
	return true

func reset_state() -> void:
	fresh = true
	_min_gap_seen = INF
	_peak_seen = 0.0
	pos = rest.duplicate()

func tick(head: Transform3D, dt: float) -> void:
	if dt <= 0.0:
		return
	var gravity := head.basis.inverse() * gravity_vector.limit_length(HairData.GRAVITY.magnitude_limit) * HairData.GRAVITY.acceleration_mps2
	var reset := fresh or head.origin.distance_to(previous.origin) > HairData.MOTION.teleport_reset_m
	cloth.acceleration = gravity
	previous = head
	if not cloth.step(rest, Transform3D.IDENTITY, [], dt, reset):
		fresh = true
		return
	fresh = false
	pos = cloth.points if reset else cloth.solver.finish_projection(cloth.points, _ids)
	if pos.size() != rest.size():
		fresh = true
		return
	cloth.points = pos
	for i in active_verts:
		_min_gap_seen = minf(_min_gap_seen, pos[i].dot(normal[i]) - support[i])
		_peak_seen = maxf(_peak_seen, pos[i].distance_to(rest[i]))
	surface[Mesh.ARRAY_VERTEX] = pos
	render.clear_surfaces()
	render.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	if render.get_surface_count() > 0:
		render.surface_set_material(0, material)
		item.mesh = render

func vertex_count() -> int:
	return pos.size()

func active_vertex_count() -> int:
	return active_verts.size()

func min_face_gap() -> float:
	return _min_gap_seen

func peak_motion() -> float:
	return _peak_seen

func audit_errors() -> int:
	var errors := 0
	for i in pos.size():
		var d := pos[i] - rest[i]
		if not d.is_finite() or d.length() > limits[i] + HairData.LEGACY_CARD.audit_tolerance_m or d.dot(normal[i]) < -HairData.LEGACY_CARD.audit_tolerance_m:
			errors += 1
	return errors
