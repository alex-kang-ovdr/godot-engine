extends RefCounted

const Fold = preload("res://scripts/repair_fold.gd")
var fold_fabric: ShaderMaterial
var _fold_mat: ShaderMaterial
var _fold_builder: Fold
var _fold_mesh: ArrayMesh
const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")
var _palette := Binding.StripPalette.new()
const WetLoad = preload("res://scripts/wet_load.gd")
const TieData = preload("res://scripts/ezcloth_profiles/tie.gd")
var _wet_load := WetLoad.new()
## The EVE accessory islands use the suit atlas. Give them a private
## skeleton so the cloth can separate without editing the avatar's bones.
const BANDS := TieData.BANDS
const TOP := TieData.TOP
const PITCH := TieData.PITCH
const TEN_STEP := TieData.TEN_STEP
const REPAIR_DELAY := TieData.REPAIR_DELAY
const REPAIR_TIME := TieData.REPAIR_TIME
# Centre line of the folded panels, measured on the bind mesh (metres).
const DEPTH := TieData.DEPTH

var ten: RefCounted
var collision_driver: RefCounted
var _ten_time := 0.0
var _ten_rows := 0
var _ten_cut := -1
var _ten_gaps: Array[Vector2] = []
var _lip_pairs: Array[Vector2i] = []
var _ten_starts: Array[int] = []
var _ten_grab := -1
var wetness := 0.0
var wind := Vector3.ZERO
## World-space gravity direction and strength multiplier (magnitude is clamped to 0..2).
var gravity_vector := TieData.DEFAULT_GRAVITY
var fabric: ShaderMaterial
var grab_row := -1
var _grab_point := Vector3.ZERO
var _grab_origin := Vector2.ZERO
var _grab_start := Vector3.ZERO
var available := false
var count := 0
# 넥타이 부분 절단(한쪽만 잘려 매달려 흔들리는 상태) 파라미터
var partial_row := -1
var partial_side := 0.0
var partial_fraction: float = 0.0
var _gaps: Array[Vector2] = []
var _widths: Array[Vector2] = []
var _front_index_count := 0
var _proxy_widths: Array[Vector2] = []
var _source: Array
var _ids: PackedInt32Array
var _intact: ArrayMesh
var _rig: Skeleton3D
var _cloth: Skeleton3D
var _spine: int
var _bind: Transform3D
var _skin: Skin
var _collar := {}
var _rest := PackedVector3Array()
var _age := 0.0
var _repair_from := 0
var _front := float(BANDS)

class Piece:
	var first := 0
	var launch := PackedVector3Array()
	var pos := PackedVector3Array()
	var basis := Basis.IDENTITY

var _pieces: Array[Piece] = []

func setup(actor) -> void:
	available = false
	count = 0
	if actor.source != "eve": return
	var body := actor.find_child("CH_P_EVE_09", true, false) as MeshInstance3D
	if not body or not body.skin or not actor.rig: return
	var src := body.mesh as ArrayMesh
	if not src or src.surface_get_material(0).resource_name != "MI_CH_P_EVE_09_Suit": return
	_rig = actor.rig
	_spine = _rig.find_bone("Bip001-Spine2")
	if _spine < 0: return
	_bind = _rig.get_bone_global_rest(_spine).affine_inverse()
	var arrays := src.surface_get_arrays(0)
	var tie := _extract(arrays)
	if tie.is_empty(): return
	var copy := ArrayMesh.new()
	for s in src.get_surface_count():
		var data := arrays if s == 0 else src.surface_get_arrays(s)
		copy.add_surface_from_arrays(src.surface_get_primitive_type(s), data, [], {}, src.surface_get_format(s))
		copy.surface_set_material(s, src.surface_get_material(s))
		copy.surface_set_name(s, src.surface_get_name(s))
	_skin = body.skin
	_cloth = Skeleton3D.new()
	_cloth.name = "TieCloth"
	_rig.add_child(_cloth)
	_collar.clear()
	_rest.clear()
	for i in BANDS + 1:
		_rest.append(Vector3(TieData.GEOMETRY.root_x_offset if i == 0 else 0.0, TOP - PITCH*i, DEPTH[i]))
	for i in BANDS * 2:
		_cloth.add_bone("Hem%d" % i)
	var panel := MeshInstance3D.new()
	panel.name = "Necktie"
	_widths.resize(BANDS + 1)
	_widths.fill(Vector2(INF, -INF))
	_source = arrays
	_ids = tie
	_gaps.clear()
	partial_row = -1
	_intact = _panels(arrays, tie, src.surface_get_material(0))
	panel.mesh = _intact
	panel.skin = _cloth.create_skin_from_rest_transforms()
	panel.skeleton = NodePath("..")
	_cloth.add_child(panel)
	body.mesh = copy
	available = true
	reset()

# Group indices by connectivity, using the same island bounds as chest_costume.
# Keep every non-tie index in order and leave all source vertex arrays intact.
func _extract(arrays: Array) -> PackedInt32Array:
	var xyz: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var roots := PackedInt32Array()
	roots.resize(xyz.size())
	for i in roots.size(): roots[i] = i
	for i in range(0, ids.size(), 3):
		var a := ids[i]
		while a != roots[a]: a = roots[a]
		for k in range(i+1, i+3):
			var b := ids[k]
			while b != roots[b]: b = roots[b]
			roots[b] = a
	var bounds := {}
	for i in roots.size():
		var a := i
		while a != roots[a]: a = roots[a]
		roots[i] = a
		bounds[a] = bounds.get(a, AABB(xyz[i], Vector3.ZERO)).expand(xyz[i])
	var selected := {}
	for root in bounds:
		var box: AABB = bounds[root]
		# The two shorter back panels sit behind the front blade and clasp.
		var backing := box.end.z >= TieData.GEOMETRY.back_panel_z_min and box.position.y > TieData.GEOMETRY.back_panel_y_min and box.position.y < TieData.GEOMETRY.back_panel_y_max and box.end.y > TieData.GEOMETRY.back_panel_y_end_min
		if (box.end.z >= TieData.GEOMETRY.front_panel_z_min or backing) and absf(box.get_center().x) <= TieData.GEOMETRY.panel_center_x_max and box.size.x <= TieData.GEOMETRY.panel_width_x_max:
			selected[root] = backing
	if selected.size() != 6: return PackedInt32Array()
	var tie := PackedInt32Array()
	var back := PackedInt32Array()
	var suit := PackedInt32Array()
	for id in ids:
		if not selected.has(roots[id]): suit.append(id)
		elif selected[roots[id]]: back.append(id)
		else: tie.append(id)
	_front_index_count = tie.size()
	tie.append_array(back)
	arrays[Mesh.ARRAY_INDEX] = suit
	return tie

class Vertex:
	var p: Vector3
	var n: Vector3
	var t: Vector4
	var uv: Vector2
	var uv2: Vector2
	var source := -1

	func edge(other: Vertex, y: float) -> Vertex:
		var f := inverse_lerp(p.y, other.p.y, y)
		return interpolate(other, f)

	func interpolate(other: Vertex, f: float) -> Vertex:
		var v := Vertex.new()
		v.p = p.lerp(other.p, f)
		v.n = n.lerp(other.n, f).normalized()
		v.t = t.lerp(other.t, f)
		v.uv = uv.lerp(other.uv, f)
		v.uv2 = uv2.lerp(other.uv2, f)
		return v

# Clip each crossing face exactly at the row planes once. The two coincident
# edges have separate bones. Only a partial cut needs extra seam vertices.
func _panels(a: Array, ids: PackedInt32Array, material: Material) -> ArrayMesh:
	var vertices := {}
	var tangents: PackedFloat32Array = a[Mesh.ARRAY_TANGENT]
	for id in ids:
		if vertices.has(id): continue
		var v := Vertex.new()
		v.p = a[Mesh.ARRAY_VERTEX][id]
		v.n = a[Mesh.ARRAY_NORMAL][id]
		v.uv = a[Mesh.ARRAY_TEX_UV][id]
		v.uv2 = a[Mesh.ARRAY_TEX_UV2][id]
		v.t = Vector4(tangents[4*id], tangents[4*id+1], tangents[4*id+2], tangents[4*id+3])
		v.source = id
		vertices[id] = v
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_custom_format(0,SurfaceTool.CUSTOM_RGB_FLOAT)
	st.set_material(material)
	for i in range(0, ids.size(), 3):
		# The backing follows the blade without widening the simulation grid.
		if i == _front_index_count and partial_row < 0:
			_proxy_widths = _widths.duplicate()
		var face: Array[Vertex] = [vertices[ids[i]], vertices[ids[i+1]], vertices[ids[i+2]]]
		var high := maxf(face[0].p.y, maxf(face[1].p.y, face[2].p.y))
		var band := clampi(floori((TOP - high) / PITCH), 0, BANDS-1)
		while face.size() >= 3:
			var y := TOP - PITCH*(band+1) if band < BANDS-1 else -INF
			var upper: Array[Vertex] = []
			var lower: Array[Vertex] = []
			for k in face.size():
				var v := face[k]
				var prev := face[k-1]
				if (v.p.y - y) * (prev.p.y - y) < 0:
					var mid := prev.edge(v, y)
					upper.append(mid)
					lower.append(mid)
				if v.p.y >= y: upper.append(v)
				if v.p.y <= y: lower.append(v)
			for k in range(2, upper.size()):
				var tri := [upper[0], upper[k-1], upper[k]]
				if band == partial_row and _split_lip(st, tri, band, a): continue
				for vertex in tri: _emit(st, vertex, band, a)
			face = lower
			band += 1
	st.index()
	return st.commit()

# Insert exact cut tips on the lower lip, even on sparse triangles.
func _split_lip(st: SurfaceTool, tri: Array, band: int, a: Array) -> bool:
	var w := _widths[band]
	for j in 3:
		var l: Vertex = tri[j]
		var r: Vertex = tri[(j+1)%3]
		if absf(l.p.y - _rest[band].y) > 0.00001 or absf(r.p.y - _rest[band].y) > 0.00001: continue
		if is_equal_approx(l.p.x, r.p.x): continue
		var cuts := [1.0]
		for gap in _gaps:
			for u in [gap.x, gap.y, (gap.x + gap.y)*0.5]:
				var t := inverse_lerp(l.p.x, r.p.x, lerpf(w.x, w.y, u))
				if t > 0.0001 and t < 0.9999: cuts.append(t)
		cuts.sort()
		var last := l
		for t in cuts:
			var v := l.interpolate(r, t)
			_emit(st, last, band, a)
			_emit(st, v, band, a)
			_emit(st, tri[(j+2)%3], band, a)
			last = v
		return true
	return false

func _emit(st: SurfaceTool, v: Vertex, band: int, a: Array) -> void:
	var f := clampf((TOP-v.p.y)/PITCH - band, 0, 1)
	var bones := PackedInt32Array([2*band, 2*band+1, 0, 0])
	var weights := PackedFloat32Array([1.0-f, f, 0, 0])
	if absf(v.p.y - _rest[band].y) < 0.00001:
		var w := _widths[band]
		_widths[band] = Vector2(minf(w.x, v.p.x), maxf(w.y, v.p.x))
		if band == partial_row:
			var u := clampf(inverse_lerp(w.x, w.y, v.p.x), 0, 1)
			var gain := 0.0
			for gap in _gaps:
				if u < gap.x or u > gap.y: continue
				var d := minf(u-gap.x if gap.x > 0 else INF, gap.y-u if gap.y < 1 else INF)
				gain = clampf(d / (gap.y-gap.x), 0, 1)
			bones[1] = 2*band-1
			weights[0] = gain
			weights[1] = 1.0-gain
	if v.p.y > TOP:
		# Keep the imported upper strap's neck, shoulder and collar weights.
		for k in 4:
			var at := v.source*4 + k
			var id: int = a[Mesh.ARRAY_BONES][at]
			weights[k] = a[Mesh.ARRAY_WEIGHTS][at]
			if weights[k] <= 0: continue
			if not _collar.has(id):
				_collar[id] = _cloth.get_bone_count()
				_cloth.add_bone("Strap%d" % id)
			bones[k] = _collar[id]
	st.set_bones(bones)
	st.set_weights(weights)
	st.set_normal(v.n)
	st.set_tangent(Plane(Vector3(v.t.x, v.t.y, v.t.z).normalized(), signf(v.t.w)))
	st.set_uv(v.uv)
	st.set_uv2(v.uv2)
	st.set_custom(0,Color(v.p.x,v.p.y,v.p.z))
	st.add_vertex(v.p)

func _frame() -> Transform3D:
	return _rig.global_transform * _rig.get_bone_global_pose(_spine) * _bind

func set_solver(next: RefCounted) -> bool:
	if next == null: return false
	ten = next
	_ten_rows = 0
	_ten_time = 0.0
	if ten and not _configure_ten(_frame().affine_inverse()):
		ten = null
		return false
	return true

# Apply both turntable and animated spine rotation in bind space. Pivot at
# chest height so a lean does not swing the tie about the character's feet.
func _rotation_frame(inv: Transform3D) -> Transform3D:
	return Transform3D(inv.basis.orthonormalized(), Vector3.UP * TOP)

func _configure_ten(inv: Transform3D) -> bool:
	var rest := PackedVector3Array()
	var pose := PackedVector3Array()
	var ids := PackedInt32Array()
	_ten_starts.clear()
	_lip_pairs.clear()
	var total_rows := 0
	for piece in _pieces:
		var rows := piece.pos.size()
		var start := rest.size()
		_ten_starts.append(start)
		total_rows += rows
		for i in rows:
			var row := piece.first+i
			var p := _rest[row]
			var w := _proxy_widths[row]
			var half_width := clampf((w.y-w.x)*0.5,TieData.GEOMETRY.half_width_min,TieData.GEOMETRY.half_width_max) if w.y > w.x else TieData.GEOMETRY.fallback_pick_radius
			for col in [-1,0,1]:
				var offset: Vector3 = Vector3.RIGHT * col * half_width
				rest.append(p + offset)
				pose.append(inv * piece.pos[i] + offset)
		for i in range(rows-1):
			for col in 2:
				var k := start+i*3+col
				ids.append_array([k,k+1,k+3,k+1,k+4,k+3])
		# Disconnect only the lower triangles on the cut side. Keep one column attached.
		if piece.first == 0 and partial_row > 0 and partial_row < rows-1:
			var free := []
			for col in 3:
				var u := col*0.5
				for gap in _gaps:
					if (gap.x <= 0 or u > gap.x+0.0001) and (gap.y >= 1 or u < gap.y-0.0001):
						free.append(col)
						break
			if free.size() == 3: free.erase(1)
			for col in free:
				var src: int = start+partial_row*3+col
				var dst := rest.size()
				_lip_pairs.append(Vector2i(src, dst))
				rest.append(rest[src])
				pose.append(pose[src])
				for k in range(maxi(0,partial_row*12),ids.size()):
					if ids[k] == src: ids[k] = dst
	var attached := rest.size() if _pieces.size() == 1 else _ten_starts[1]
	if not ten.setup(rest,ids,60,pose,3*grab_row+1 if grab_row >= 0 else -1,attached,_rotation_frame(inv)): return false
	_ten_grab = grab_row
	_ten_rows = total_rows
	_ten_cut = partial_row
	_ten_gaps = _gaps.duplicate()
	return true

func _advance_ten(dt: float, frame: Transform3D, inv: Transform3D) -> bool:
	var strip := _pieces[0]
	var total_rows := 0
	for piece in _pieces: total_rows += piece.pos.size()
	if _ten_grab != grab_row or _ten_rows != total_rows or _ten_cut != partial_row or _ten_gaps != _gaps:
		if not _configure_ten(inv): return false
	_ten_time += minf(dt,0.1)
	var gravity_world := gravity_vector.limit_length(TieData.GRAVITY.magnitude_limit) * TieData.GRAVITY.acceleration_mps2
	var force := _wet_load.load_accel(ten,inv.basis * gravity_world,inv.basis * wind,WetLoad.TIE,wetness,WetLoad.SHRINK,ten.graph_curves.get("wind_scale",1.0))
	while _ten_time >= TEN_STEP:
		_ten_time -= TEN_STEP
		# Apply blade momentum once, after the new topology and wet mass are bound.
		for piece_index in range(1, _pieces.size()):
			var loose := _pieces[piece_index]
			for row in loose.launch.size():
				var acceleration := inv.basis * loose.launch[row] / TEN_STEP
				for col in 3:
					var id: int = _ten_starts[piece_index] + row * 3 + col
					var mass: float = ten.solver.get_particle_mass(id)
					if mass > 0.0 and not ten.solver.apply_local_force(id, acceleration * mass):
						return false
			loose.launch.clear()
		if not ten.tick(self,force,inv,_rotation_frame(inv)): return false
		strip.basis = frame.basis.orthonormalized()
		for piece_index in _pieces.size():
			var piece: Piece = _pieces[piece_index]
			for i in piece.pos.size():
				var point := _ten_starts[piece_index]+3*i+1
				var pos: Vector3 = frame * ten.points[point]
				piece.pos[i] = pos
	return true

func _clear_fold() -> void:
	_fold_mat = null
	_fold_builder = null
	_fold_mesh = null

func reset() -> void:
	_clear_fold()
	_ten_rows = 0
	_ten_time = 0.0
	grab_row = -1
	_ten_grab = -1
	count = 0
	partial_row = -1
	partial_side = 0.0
	partial_fraction = 0.0
	_gaps.clear()
	_age = 0.0
	_repair_from = 0
	_front = BANDS
	_pieces.clear()
	if not available: return
	_cloth.get_node("Necktie").mesh = _intact
	var strip := Piece.new()
	var frame := _frame()
	strip.basis = frame.basis.orthonormalized()
	for p in _rest:
		strip.pos.append(frame * p)
	_pieces.append(strip)
	_render()

func share_wet_material(source: ShaderMaterial) -> void:
	if not available: return
	fabric=source.duplicate()
	fabric.set_shader_parameter("has_abdomen",false)
	fold_fabric = Fold.material_for(fabric)
	_intact.surface_set_material(0, fabric)
	_cloth.get_node("Necktie").mesh.surface_set_material(0,fabric)

func center_world(fraction: float) -> Vector3:
	if not available: return Vector3.ZERO
	var r := minf(clampf(fraction, 0, 1) * BANDS, _front)
	for piece in _pieces:
		var t := r - piece.first
		if t < 0 or t > piece.pos.size()-1: continue
		var i := mini(floori(t), piece.pos.size()-2)
		return piece.pos[i].lerp(piece.pos[i+1], t-i)
	return Vector3.ZERO

# Match the same live row widths used for cutting. Track the hit on the attached strip.
func water_hit(camera: Camera3D, screen: Vector2) -> Dictionary:
	if not available or not ten: return {}
	var strip := _pieces[0]
	if strip.basis.z.dot(camera.global_basis.z) < 0.08: return {}
	var best := {}
	var nearest := INF
	for i in range(1,strip.pos.size()):
		var a := camera.unproject_position(strip.pos[i-1])
		var axis := camera.unproject_position(strip.pos[i]) - a
		var t := clampf((screen-a).dot(axis)/maxf(0.0001,axis.length_squared()),0,1)
		var pos := strip.pos[i-1].lerp(strip.pos[i],t)
		var width := _widths[i]
		var radius := (width.y-width.x)*0.5 if width.y > width.x else 0.024
		var edge := camera.unproject_position(pos+strip.basis.x*radius)
		var distance := screen.distance_to(a+axis*t)
		if distance < nearest and distance <= edge.distance_to(a+axis*t):
			nearest = distance
			best = {"tie_row":i,"t":t,"world":pos,"rest":_rest[i-1].lerp(_rest[i],t)}
	return best

func grab(camera: Camera3D, point: Vector2) -> bool:
	if not available or _pieces[0].basis.z.dot(camera.global_basis.z) < 0.08: return false
	var strip := _pieces[0]
	var radius := camera.get_viewport().get_visible_rect().size.y * 0.023 / camera.size
	var closest := radius * radius
	grab_row = -1
	for i in range(1,strip.pos.size()):
		var d := camera.unproject_position(strip.pos[i]).distance_squared_to(point)
		if d < closest:
			grab_row = i
			closest = d
	if grab_row < 0: return false
	_grab_start = strip.pos[grab_row]
	_grab_origin = point
	_grab_point = _grab_start
	return true

func drag_grab(camera: Camera3D, point: Vector2) -> void:
	var delta := camera.project_ray_origin(point)-camera.project_ray_origin(_grab_origin)
	_grab_point = _grab_start + (delta + camera.global_basis.z*delta.length()*0.32).limit_length(0.18)

func stroke(camera: Camera3D, start: Vector2, end: Vector2) -> bool:
	if not available or start.distance_to(end) < 4.0: return false
	var strip := _pieces[0]
	if strip.basis.z.dot(camera.global_basis.z) < 0.08: return false
	var blade := (end-start).normalized()
	for i in range(1, strip.pos.size()):
		var a := camera.unproject_position(strip.pos[i-1])
		var b := camera.unproject_position(center_world(float(i)/BANDS))
		if absf(blade.cross(a.direction_to(b))) < 0.32: continue
		var hit = Geometry2D.segment_intersects_segment(start - blade*2048, end + blade*2048, a, b)
		if not hit is Vector2: continue
		var row := i if hit.distance_squared_to(b) <= hit.distance_squared_to(a) else i-1
		if row < 1 or row >= strip.pos.size()-1: continue
		var w := _widths[row]
		if w.y <= w.x: continue
		var pl := camera.unproject_position(strip.pos[row] + strip.basis.x * (w.x-_rest[row].x))
		var pr := camera.unproject_position(strip.pos[row] + strip.basis.x * (w.y-_rest[row].x))
		var axis := pr - pl
		if axis.length_squared() < 1: continue
		var t0 := (start-pl).dot(axis) / axis.length_squared()
		var t1 := (end-pl).dot(axis) / axis.length_squared()
		var lo := clampf(minf(t0,t1), 0, 1)
		var hi := clampf(maxf(t0,t1), 0, 1)
		if hi-lo < 0.0001: continue
		if partial_row >= 0 and partial_row != row and hi-lo < 0.9999: continue
		var merged: Array[Vector2] = []
		for gap in _gaps:
			if gap.y < lo-0.0001 or gap.x > hi+0.0001:
				merged.append(gap)
			else:
				lo = minf(lo, gap.x)
				hi = maxf(hi, gap.y)
		merged.append(Vector2(lo,hi))
		var total := 0.0
		for gap in merged: total += gap.y-gap.x
		if total <= partial_fraction + 0.00001: return true
		var panel := _cloth.get_node("Necktie") as MeshInstance3D
		_clear_fold()
		if total < 0.9999:
			partial_row = row
			partial_side = signf(lo+hi-1.0)
			partial_fraction = total
			_gaps = merged
			panel.mesh = _panels(_source, _ids, _intact.surface_get_material(0))
			_age = 0.0
			count += 1
			return true
		partial_row = -1
		partial_side = 0.0
		partial_fraction = 0.0
		_gaps.clear()
		panel.mesh = _intact
		var loose := Piece.new()
		loose.first = row
		loose.basis = strip.basis
		loose.pos = strip.pos.slice(row)
		for j in loose.pos.size():
			var impulse := strip.basis.z * (0.47 - 0.015*j) + camera.global_basis.x * blade.x * 0.18
			loose.launch.append(impulse)
		strip.pos.resize(row+1)
		_pieces.append(loose)
		_age = 0.0
		_repair_from = 0
		_front = loose.first + loose.pos.size()-1
		for part in _pieces:
			_front = maxf(_front, part.first + part.pos.size()-1)
		count += 1
		return true
	return false

func advance(dt: float, repair_dt := -1.0) -> void:
	if not available or dt <= 0: return
	if repair_dt < 0: repair_dt = dt
	if count > 0 and repair_dt>0: _repair(repair_dt)
	var frame := _frame()
	var inv := frame.affine_inverse()
	if ten == null: return
	if not _advance_ten(dt,frame,inv):
		push_error("Tie EzCloth step failed")
		ten = null
	_render()

# Each strip band uses its existing hem bones. One shared hinge opens each
# clipped row between its successive row times.
func _queue_fold(first_row: int) -> void:
	var src := _intact.surface_get_arrays(0)
	var vertices: PackedVector3Array = src[Mesh.ARRAY_VERTEX]
	var ids: PackedInt32Array = src[Mesh.ARRAY_INDEX]
	var depth := PackedFloat32Array()
	for v in vertices: depth.append((TOP-v.y)/PITCH)
	var kept := PackedInt32Array()
	var rows := {}
	for i in range(0,ids.size(),3):
		var low := maxf(depth[ids[i]],maxf(depth[ids[i+1]],depth[ids[i+2]]))
		if low <= first_row + 0.001:
			for j in 3: kept.append(ids[i+j])
			continue
		var row := floori(minf(depth[ids[i]],minf(depth[ids[i+1]],depth[ids[i+2]]))+0.001)
		if not rows.has(row): rows[row] = {"ids":PackedInt32Array(),"depth":depth,"row":row}
		for j in 3: rows[row].ids.append(ids[i+j])
	_fold_builder = Fold.new()
	_fold_builder.setup(src,_intact.surface_get_format(0),fold_fabric,kept,{0:rows.values()},first_row)

func _prepare_fold(first_row: int) -> void:
	if _fold_builder == null:
		_queue_fold(first_row)
		return
	if not _fold_builder.advance_until(Time.get_ticks_usec()+1500): return
	var fold := _fold_builder.result
	_fold_mesh = fold.mesh
	_fold_builder = null

# Seed each new row from the surviving hem as the mesh regrows.
func _repair(dt: float) -> void:
	_age += dt
	if fabric and _pieces.size() > 1 and not _fold_mesh:
		_prepare_fold(_pieces[0].pos.size()-1)
		if not _fold_mesh:
			_age = minf(_age, REPAIR_DELAY)
			return
	if _age < REPAIR_DELAY: return
	if partial_row > 0 and _pieces.size() == 1:
		var prog := clampf((_age - REPAIR_DELAY) / REPAIR_TIME, 0.0, 1.0)
		var width := 0.0
		for gap in _gaps: width += gap.y-gap.x
		partial_fraction = width * (1.0-prog)
		if prog >= 1.0 - 0.000001:
			partial_row = -1
			partial_side = 0.0
			partial_fraction = 0.0
			_gaps.clear()
			_cloth.get_node("Necktie").mesh = _intact
			count = 0
		return
	var strip := _pieces[0]
	if _repair_from == 0:
		_repair_from = strip.pos.size()-1
		_pieces.resize(1)
		if _fold_mesh:
			_fold_mat = _fold_mesh.surface_get_material(0)
			_cloth.get_node("Necktie").mesh = _fold_mesh
	var progress := clampf((_age-REPAIR_DELAY)/REPAIR_TIME, 0.0, 1.0)
	_front = lerpf(_repair_from, BANDS, progress)
	if _fold_mat: _fold_mat.set_shader_parameter("repair_clock",_front)
	while strip.pos.size() <= ceili(_front):
		var i := strip.pos.size()
		var offset := strip.basis * (_rest[i]-_rest[i-1])
		strip.pos.append(strip.pos[-1] + offset)
	if progress >= 1.0-0.000001:
		count = 0
		_repair_from = 0
		_front = BANDS
		_clear_fold()
		_cloth.get_node("Necktie").mesh = _intact

func _render() -> void:
	for id in _collar:
		var bone := _skin.get_bind_bone(id)
		if bone < 0: bone = _rig.find_bone(_skin.get_bind_name(id))
		_cloth.set_bone_pose(_collar[id], _rig.get_bone_global_pose(bone) * _skin.get_bind_pose(id))
	var inv := _rig.global_transform.affine_inverse()
	# Park unrecovered bands below the scene. Only the edge currently
	# growing is interpolated, and both endpoints keep their original UVs.
	if _front < BANDS:
		var hidden := inv * Transform3D(Basis.IDENTITY, Vector3.DOWN*10.0)
		for id in range(ceili(_front)*2, BANDS*2):
			_cloth.set_bone_pose(id, hidden)
	for piece in _pieces:
		_palette.poses.resize(2 * (piece.pos.size() - 1))
		var do_gap := piece.first == 0 and partial_row > 0 and partial_row < piece.pos.size()
		for i in piece.pos.size():
			var row := piece.first+i
			var a := maxi(0,i-1)
			var b := mini(i+1,piece.pos.size()-1)
			var axis := piece.pos[a].direction_to(piece.pos[b])
			var rest_axis := _rest[piece.first+a].direction_to(_rest[piece.first+b])
			var turn := Basis(Quaternion(piece.basis*rest_axis,axis)) * piece.basis
			if row == 0: turn = piece.basis
			var pos := piece.pos[i]
			if row > _front and not _fold_mat:
				pos = piece.pos[i-1].lerp(pos, _front-(row-1))
			var pose_hi := inv * Transform3D(turn, pos - turn*_rest[row])
			var pose_lo := pose_hi
			if do_gap and row == partial_row and not _lip_pairs.is_empty():
				# The lower lip maps to the duplicated solver vertices at the seam.
				var gap := Vector3.ZERO
				for pair in _lip_pairs:
					gap += ten.points[pair.y] - ten.points[pair.x]
				pose_lo.origin += inv.basis * (_frame().basis * (gap / _lip_pairs.size()))
			if i > 0: _palette.poses[2*i-1] = pose_hi
			if i < piece.pos.size()-1: _palette.poses[2*i] = pose_lo
		if piece.first == 0 and ten:
			_palette.apply(_cloth, 0, ten.solver.get_collision_set(), _cloth.get_node("Necktie").mesh,
				_frame().affine_inverse() * _rig.global_transform, ten.outward[0], 0.001, PITCH * 0.5)
		else:
			_palette.apply(_cloth, 2 * piece.first)
