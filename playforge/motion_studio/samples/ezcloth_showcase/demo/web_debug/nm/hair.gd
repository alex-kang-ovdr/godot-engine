extends RefCounted

# Local Range + Distance spring solver in Head-local bind space.
# Supports:
#  1) Rigidly-bound hair meshes (Amber F_Hair_015 via setup()).
#  2) Selective vertex simulation for bangs (Eve via setup_bangs()).
#  3) Multi-chain hair bone simulation (Eve ponytail & Tachy strands via setup_chains()).
# Face clearance is guaranteed against directional supporting planes of the face mesh.
const RANGE := 0.022
const BANG_RANGE := 0.018
const CLEARANCE := 0.001

# Vertex spring state (Amber 015 or Eve bangs)
var item: MeshInstance3D
var surface: Array
var material: Material
var rest: PackedVector3Array
var pos: PackedVector3Array
var velocity: PackedVector3Array
var normal: PackedVector3Array
var support: PackedFloat32Array
var limits: PackedFloat32Array
var active_verts: PackedInt32Array
var pairs: Array[Vector2i] = []
var lengths: PackedFloat32Array
var render := ArrayMesh.new()
var _verts_are_head_local := false
var _head_rest := Transform3D.IDENTITY
var _head_rest_inv := Transform3D.IDENTITY
var _has_verts := false

# Bone chain spring state (Eve ponytail & Tachy hair chains)
var rig: Skeleton3D
var head_bone := -1
var chains: Array[Dictionary] = []
var _has_chains := false
var _face_center_local := Vector3.ZERO
var _face_center_set := false

var previous := Transform3D.IDENTITY
var fresh := true
var last_speed := Vector3.ZERO
var _last_gravity_local := Vector3.ZERO
## World-space gravity direction and strength multiplier (magnitude is clamped to 0..2).
var gravity_vector := Vector3.DOWN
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
	_face_center_set = true
	return skin

func _support_along(skin: PackedVector3Array, n: Vector3) -> float:
	var plane := -INF
	for point in skin:
		plane = maxf(plane, point.dot(n))
	return plane

func setup(hair: MeshInstance3D, face: MeshInstance3D) -> void:
	_verts_are_head_local = false
	_has_verts = true
	item = hair
	surface = item.mesh.surface_get_arrays(0)
	for ci in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
		surface[ci] = null
	material = item.mesh.surface_get_material(0)
	rest = surface[Mesh.ARRAY_VERTEX].duplicate()
	var skin := _compute_face_planes(face, Transform3D.IDENTITY, 0.026)
	var center := _face_center_local
	normal.clear()
	support.clear()
	limits.clear()
	active_verts.clear()
	pairs.clear()
	lengths.clear()
	for i in rest.size():
		var v := rest[i]
		var n := (v - center).normalized()
		if n.is_zero_approx():
			n = Vector3.UP
		normal.append(n)
		var plane := _support_along(skin, n)
		support.append(plane)
		rest[i] += n * maxf(0.0, plane + CLEARANCE - v.dot(n))
		var lim := RANGE * smoothstep(0.075, -0.04, v.y - center.y)
		limits.append(lim)
		if lim > 0.0:
			active_verts.append(i)
	_build_edges(surface[Mesh.ARRAY_INDEX])
	velocity.resize(rest.size())
	velocity.fill(Vector3.ZERO)
	pos = rest.duplicate()

func setup_bangs(hair: MeshInstance3D, face: MeshInstance3D, skeleton: Skeleton3D, head_idx: int) -> void:
	rig = skeleton
	head_bone = head_idx
	_head_rest = rig.get_bone_global_rest(head_idx)
	_head_rest_inv = _head_rest.affine_inverse()
	_verts_are_head_local = true
	_has_verts = true
	item = hair
	surface = item.mesh.surface_get_arrays(0)
	for ci in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
		surface[ci] = null
	material = item.mesh.surface_get_material(0)
	var raw_rest: PackedVector3Array = surface[Mesh.ARRAY_VERTEX]
	# Model space faces +Z, +Y up. Filter front/side hanging strands only.
	var face_raw: PackedVector3Array = face.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var flo := Vector3(INF, INF, INF)
	var fhi := Vector3(-INF, -INF, -INF)
	for p in face_raw:
		flo = flo.min(p)
		fhi = fhi.max(p)
	var fcenter_m := (flo + fhi) * 0.5
	var skin := _compute_face_planes(face, _head_rest_inv, 0.020)
	var center_l := _face_center_local
	rest.resize(raw_rest.size())
	normal.resize(raw_rest.size())
	support.resize(raw_rest.size())
	limits.resize(raw_rest.size())
	active_verts.clear()
	pairs.clear()
	lengths.clear()
	for i in raw_rest.size():
		var mv := raw_rest[i]
		var lv := _head_rest_inv * mv
		var n := (lv - center_l).normalized()
		if n.is_zero_approx():
			n = Vector3.UP
		normal[i] = n
		var plane := _support_along(skin, n)
		support[i] = plane
		var front_mask := smoothstep(fcenter_m.z - 0.03, fcenter_m.z + 0.035, mv.z)
		var drop_mask := smoothstep(fhi.y - 0.02, fhi.y - 0.14, mv.y)
		var lim := BANG_RANGE * front_mask * drop_mask
		# Only push mobile front bang vertices outward from the supporting plane
		# so scalp/crown cards stay flush to the skull.
		if lim > 0.0005:
			lv += n * maxf(0.0, plane + CLEARANCE - lv.dot(n))
			limits[i] = lim
			active_verts.append(i)
		else:
			limits[i] = 0.0
		rest[i] = lv
	# Cap active edge density if mesh is ultra-dense so 60Hz GDScript stays smooth.
	_build_edges(surface[Mesh.ARRAY_INDEX])
	velocity.resize(rest.size())
	velocity.fill(Vector3.ZERO)
	pos = rest.duplicate()

func _build_edges(idx: PackedInt32Array) -> void:
	var seen := {}
	for k in range(0, idx.size(), 3):
		for j in 3:
			var a := idx[k + j]
			var b := idx[k + (j + 1) % 3]
			var edge := Vector2i(mini(a, b), maxi(a, b))
			if seen.has(edge) or limits[a] + limits[b] <= 0.0:
				continue
			seen[edge] = true
			pairs.append(edge)
			lengths.append(rest[a].distance_to(rest[b]))

func _natural_bone_key(name: String) -> int:
	var digits := ""
	for i in range(name.length() - 1, -1, -1):
		var c := name[i]
		if c >= "0" and c <= "9":
			digits = c + digits
		else:
			break
	return digits.to_int() if digits != "" else 0

func setup_chains(skeleton: Skeleton3D, head_idx: int, face: MeshInstance3D, prefixes: Array, max_range := 0.052, stiffness := 135.0, damping := 10.5) -> void:
	rig = skeleton
	head_bone = head_idx
	_head_rest = rig.get_bone_global_rest(head_idx)
	_head_rest_inv = _head_rest.affine_inverse()
	var skin := _compute_face_planes(face, _head_rest_inv, 0.020)
	var center_l := _face_center_local
	# Also compute model-space torso/neck guard points converted into head-local space.
	var back_guard := _head_rest_inv * (_head_rest.origin + Vector3(0.0, -0.25, -0.02))
	for prefix in prefixes:
		var found: Array[int] = []
		for b in rig.get_bone_count():
			var bname := rig.get_bone_name(b)
			if bname.begins_with(prefix):
				found.append(b)
		found.sort_custom(func(a: int, b: int) -> bool:
			var na := _natural_bone_key(rig.get_bone_name(a))
			var nb := _natural_bone_key(rig.get_bone_name(b))
			if na != nb:
				return na < nb
			return rig.get_bone_name(a) < rig.get_bone_name(b)
		)
		if found.size() < 2:
			continue
		var count := found.size()
		var rest_locals: Array[Transform3D] = []
		var c_rest := PackedVector3Array()
		var c_pos := PackedVector3Array()
		var c_vel := PackedVector3Array()
		var c_norm := PackedVector3Array()
		var c_sup := PackedFloat32Array()
		var c_lim := PackedFloat32Array()
		var c_len := PackedFloat32Array()
		c_rest.resize(count)
		c_norm.resize(count)
		c_sup.resize(count)
		c_lim.resize(count)
		c_len.resize(count)
		for k in count:
			var rl := _head_rest_inv * rig.get_bone_global_rest(found[k])
			rest_locals.append(rl)
			var p := rl.origin
			var n := (p - center_l).normalized()
			if n.is_zero_approx():
				n = Vector3.BACK
			var plane := _support_along(skin, n)
			var t := float(k) / float(maxi(count - 1, 1))
			# Anchor root bone cleanly at scalp; grow local range along strand.
			var lim := 0.0 if k == 0 else max_range * pow(t, 0.85)
			if lim > 0.0:
				p += n * maxf(0.0, plane + CLEARANCE - p.dot(n))
			c_rest[k] = p
			c_norm[k] = n
			c_sup[k] = plane
			c_lim[k] = lim
			c_len[k] = 0.0 if k == 0 else c_rest[k - 1].distance_to(p)
		c_pos = c_rest.duplicate()
		c_vel.resize(count)
		c_vel.fill(Vector3.ZERO)
		chains.append({
			"prefix": prefix,
			"bones": found,
			"rest_locals": rest_locals,
			"rest": c_rest,
			"pos": c_pos,
			"vel": c_vel,
			"normal": c_norm,
			"support": c_sup,
			"limits": c_lim,
			"lengths": c_len,
			"stiffness": stiffness,
			"damping": damping,
			"back_guard": back_guard,
		})
	_has_chains = not chains.is_empty()

func reset_state() -> void:
	fresh = true
	_min_gap_seen = INF
	_peak_seen = 0.0
	if _has_verts:
		pos = rest.duplicate()
		velocity.fill(Vector3.ZERO)
	for ch in chains:
		ch.pos = ch.rest.duplicate()
		ch.vel.fill(Vector3.ZERO)

func tick(head: Transform3D, dt: float) -> void:
	if dt <= 0.0:
		return
	var grav_world := gravity_vector.limit_length(2.0) * 9.81
	var grav_local := head.basis.inverse() * grav_world
	if fresh or head.origin.distance_to(previous.origin) > 0.45:
		previous = head
		last_speed = Vector3.ZERO
		_last_gravity_local = grav_local
		fresh = false
		if _has_verts:
			pos = rest.duplicate()
			velocity.fill(Vector3.ZERO)
		for ch in chains:
			ch.pos = ch.rest.duplicate()
			ch.vel.fill(Vector3.ZERO)
	var speed := (head.origin - previous.origin) / dt
	var accel_local := head.basis.inverse() * ((last_speed - speed) / dt).limit_length(45.0)
	var grav_delta := (grav_local - _last_gravity_local).limit_length(18.0)
	last_speed = speed
	previous = head

	if _has_verts:
		_tick_verts(accel_local + grav_delta * 0.25, dt)
	if _has_chains:
		_tick_chains(accel_local, grav_delta, dt)

func _tick_verts(force: Vector3, dt: float) -> void:
	var before := pos.duplicate()
	var damp := exp(-14.0 * dt)
	for idx in active_verts:
		velocity[idx] += (force + (rest[idx] - pos[idx]) * 185.0) * dt
		pos[idx] += velocity[idx] * damp * dt
	for j in pairs.size():
		var e := pairs[j]
		var d := pos[e.y] - pos[e.x]
		var dl := d.length()
		if dl < 0.00001:
			continue
		var correction := (d / dl) * (dl - lengths[j]) * 0.72
		var weight := limits[e.x] / (limits[e.x] + limits[e.y])
		pos[e.x] += correction * weight
		pos[e.y] -= correction * (1.0 - weight)
	for idx in active_verts:
		var offset := pos[idx] - rest[idx]
		offset -= normal[idx] * minf(0.0, offset.dot(normal[idx]))
		offset = offset.limit_length(limits[idx])
		pos[idx] = rest[idx] + offset
		velocity[idx] = (pos[idx] - before[idx]) / dt
		_min_gap_seen = minf(_min_gap_seen, pos[idx].dot(normal[idx]) - support[idx])
		_peak_seen = maxf(_peak_seen, offset.length())
	if _verts_are_head_local:
		var model_verts := PackedVector3Array()
		model_verts.resize(pos.size())
		for i in pos.size():
			model_verts[i] = _head_rest * pos[i]
		surface[Mesh.ARRAY_VERTEX] = model_verts
	else:
		surface[Mesh.ARRAY_VERTEX] = pos
	render.clear_surfaces()
	render.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	if render.get_surface_count() > 0:
		render.surface_set_material(0, material)
		item.mesh = render

func _tick_chains(force: Vector3, grav_delta: Vector3, dt: float) -> void:
	var head_pose := rig.get_bone_global_pose(head_bone)
	for ch in chains:
		var bones: Array[int] = ch.bones
		var rloc: Array[Transform3D] = ch.rest_locals
		var c_rest: PackedVector3Array = ch.rest
		var c_pos: PackedVector3Array = ch.pos
		var c_vel: PackedVector3Array = ch.vel
		var c_norm: PackedVector3Array = ch.normal
		var c_sup: PackedFloat32Array = ch.support
		var c_lim: PackedFloat32Array = ch.limits
		var c_len: PackedFloat32Array = ch.lengths
		var stiffness: float = ch.stiffness
		var damp := exp(-float(ch.damping) * dt)
		var count := bones.size()
		var before := c_pos.duplicate()

		for k in range(1, count):
			# Amplified whip near the tip while remaining strictly clamped by c_lim.
			var whip := 0.55 + 0.85 * float(k) / float(maxi(count - 1, 1))
			var ext := (force + grav_delta * 0.55) * whip
			c_vel[k] += (ext + (c_rest[k] - c_pos[k]) * stiffness) * dt
			c_pos[k] += c_vel[k] * damp * dt

		# Distance constraints (3 Gauss-Seidel passes from root to tip).
		for _iter in 3:
			for k in range(1, count):
				var d := c_pos[k] - c_pos[k - 1]
				var dl := d.length()
				if dl < 0.00001:
					continue
				c_pos[k] = c_pos[k - 1] + (d / dl) * c_len[k]

		# Local range + face supporting-plane clamping.
		for k in range(1, count):
			var offset := c_pos[k] - c_rest[k]
			offset -= c_norm[k] * minf(0.0, offset.dot(c_norm[k]))
			offset = offset.limit_length(c_lim[k])
			c_pos[k] = c_rest[k] + offset
			c_vel[k] = (c_pos[k] - before[k]) / dt
			_min_gap_seen = minf(_min_gap_seen, c_pos[k].dot(c_norm[k]) - c_sup[k])
			_peak_seen = maxf(_peak_seen, offset.length())

		ch.pos = c_pos
		ch.vel = c_vel

		# Apply chain bone orientations back to Skeleton3D in parent-to-child order.
		var last_delta := Quaternion.IDENTITY
		for k in count:
			var rot_delta := last_delta
			if k < count - 1:
				var v_rest := (c_rest[k + 1] - c_rest[k]).normalized()
				var v_cur := (c_pos[k + 1] - c_pos[k]).normalized()
				if not v_rest.is_zero_approx() and not v_cur.is_zero_approx():
					rot_delta = Quaternion(v_rest, v_cur)
					last_delta = rot_delta
			var local_tf := Transform3D(Basis(rot_delta) * rloc[k].basis, c_pos[k])
			rig.set_bone_global_pose(bones[k], head_pose * local_tf)

func vertex_count() -> int:
	return pos.size() if _has_verts else 0

func active_vertex_count() -> int:
	return active_verts.size() if _has_verts else 0

func chain_node_count() -> int:
	var total := 0
	for ch in chains:
		total += ch.bones.size()
	return total

func min_face_gap() -> float:
	return _min_gap_seen

func peak_motion() -> float:
	return _peak_seen

func audit_errors() -> int:
	var errs := 0
	if _has_verts:
		for i in pos.size():
			var d := pos[i] - rest[i]
			if not d.is_finite() or d.length() > limits[i] + 0.000005:
				errs += 1
			elif limits[i] > 0.0 and d.dot(normal[i]) < -0.000005:
				errs += 1
	for ch in chains:
		var c_pos: PackedVector3Array = ch.pos
		var c_rest: PackedVector3Array = ch.rest
		var c_norm: PackedVector3Array = ch.normal
		var c_sup: PackedFloat32Array = ch.support
		var c_lim: PackedFloat32Array = ch.limits
		for k in c_pos.size():
			var d := c_pos[k] - c_rest[k]
			if not d.is_finite() or d.length() > c_lim[k] + 0.000005:
				errs += 1
			elif c_lim[k] > 0.0:
				if d.dot(c_norm[k]) < -0.000005:
					errs += 1
				elif c_pos[k].dot(c_norm[k]) - c_sup[k] < CLEARANCE - 0.00001:
					errs += 1
	return errs
