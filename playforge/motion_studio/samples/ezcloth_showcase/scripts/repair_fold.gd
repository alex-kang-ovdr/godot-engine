extends RefCounted
## Render-only hinge data. Every connected repair piece shares one seam hinge.
const FoldCode = preload("res://scripts/repair_fold.gdshaderinc")
static var _shaders := {}

# Find one intact edge on a repair piece's shallow boundary. All faces in the
# piece rotate around this seam; face grouping is only an upload convenience.
static func piece_hinge(v: PackedVector3Array, ids: PackedInt32Array, depth: PackedFloat32Array) -> Dictionary:
	var shallow := INF
	for id in ids: shallow = minf(shallow, depth[id])
	var best := Vector2i(-1, -1)
	var length := -1.0
	for i in range(0, ids.size(), 3):
		# A seam edge needs two shallow corners. Skip interior faces before
		# walking their edges, preserving the original longest-edge tie break.
		if depth[ids[i]]-shallow > 0.001 and (depth[ids[i+1]]-shallow > 0.001 or depth[ids[i+2]]-shallow > 0.001):
			continue
		for e in 3:
			var a: int = ids[i+e]
			var b: int = ids[i+(e+1)%3]
			if absf(depth[a]-shallow) > 0.001 or absf(depth[b]-shallow) > 0.001: continue
			var edge := v[a].distance_squared_to(v[b])
			if edge > length:
				length = edge
				best = Vector2i(a,b)
	if best.x < 0:
		best = Vector2i(ids[0], ids[1])
	var axis := v[best.x].direction_to(v[best.y])
	return {"pivot":v[best.x].lerp(v[best.y],0.5), "axis":axis, "depth":shallow}

# Keep the original shader and uniforms for the intact mesh. Compile a
# temporary variant once per source shader, including shaders without vertex().
static func prewarm(source: ShaderMaterial, triangle_reveal := false) -> Shader:
	var base := source.shader
	var key := [base, triangle_reveal]
	if not _shaders.has(key):
		var code := base.code
		if not base.resource_path.is_empty():
			var prefix := base.resource_path.get_base_dir() + "/"
			code = code.replace('#include "', '#include "' + prefix).replace(prefix + "res://","res://")
		var call := "repair_reveal = repair_fold(VERTEX, NORMAL, TANGENT, BINORMAL, CUSTOM2, CUSTOM3);"
		var marker := "void vertex() {"
		if not code.contains(marker):
			# The reveal varying must be declared before fragment() reads it.
			code = code.replace("void fragment() {", "void vertex() {\n}\nvoid fragment() {")
		var shader := Shader.new()
		code = code.replace("void fragment() {","void fragment() {\n	if (repair_reveal < 0.0) discard;")
		var variant := "#define ARMOR_TRIANGLES\n" if triangle_reveal else ""
		shader.code = code.replace(marker, variant + FoldCode.code + "\n" + marker + "\n" + call)
		_shaders[key] = shader
	return _shaders[key]

static func material_for(source: ShaderMaterial, triangle_reveal := false) -> ShaderMaterial:
	var mat := source.duplicate() as ShaderMaterial
	mat.shader = prewarm(source, triangle_reveal)
	return mat

# Work is split across the existing repair delay, including on single-threaded
# Web builds. A recut drops the unfinished builder, never the live mesh.
const STEPS := 120
const BATCH := 64
var _src: Array
var _data: Array
var _pieces := []
var _piece := {}
var _cursor := 0
var _face_cursor := 0
var _remap := PackedInt32Array()
var _ids: PackedInt32Array
var _radial := PackedFloat32Array()
var _axes := PackedFloat32Array()
var _slot := 0
var _format: int
var _tie_row := -1
var result := {}
var _mesh := ArrayMesh.new()
var _mat: ShaderMaterial
var _upload := false
var _grow := false
var _growth_depth := PackedFloat32Array()
var _corners := {}
var _hinge := {}
const CHUNK := 6144


func setup(src: Array, fmt: int, material: ShaderMaterial, kept: PackedInt32Array, strips: Dictionary, tie_row := -1, grow := false) -> void:
	_src = src
	_data = src.duplicate()
	_format = fmt
	_tie_row = tie_row
	_ids = kept.duplicate()
	if _tie_row >= 0:
		_radial.resize(src[Mesh.ARRAY_VERTEX].size()*4)
		_axes.resize(_radial.size())
	_grow = grow
	if grow:
		_growth_depth.resize(src[Mesh.ARRAY_VERTEX].size())
		_format &= ~(Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
		_format |= Mesh.ARRAY_CUSTOM_R_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT
	else:
		_format |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT
		_format |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM3_SHIFT
	_mat = material
	_mat.set_shader_parameter("growth_clock" if grow else "repair_clock",0.0)
	# All strips start together. Within each strip, regrow successive cuts
	# from the most recent seam out toward the old tip.
	for pieces in strips.values():
		for i in pieces.size():
			var piece: Dictionary = pieces[i]
			piece.bands = {}
			piece.order = i
			piece.count = pieces.size()
			_pieces.append(piece)

# Process source triangles in bounded batches and reuse each source vertex once
# per disconnected repair piece.
func _batch() -> void:
	if _tie_row < 0 and _face_cursor == 0 and _remap.size() >= CHUNK: _upload = true
	if not _upload and not _pieces.is_empty():
		_piece = _pieces.back()
		if _hinge.is_empty():
			_hinge = piece_hinge(_src[Mesh.ARRAY_VERTEX], _piece.ids, _piece.depth)
		var end := mini(_face_cursor+3*BATCH*4,_piece.ids.size())
		_write_ids(_piece.ids, _face_cursor, end)
		_face_cursor = end
		if end == _piece.ids.size():
			_pieces.pop_back()
			_face_cursor = 0
			_hinge.clear()
			_corners.clear()
		return
	while _slot < Mesh.ARRAY_INDEX:
		if _src[_slot] == null or _slot in [Mesh.ARRAY_CUSTOM2,Mesh.ARRAY_CUSTOM3]:
			_slot += 1
			continue
		var buf: Variant = _data[_slot]
		if _cursor == 0:
			buf = _src[_slot].duplicate() if _tie_row >= 0 else _src[_slot].slice(0,0)
		_data[_slot] = null
		var original: Variant = _src[_slot]
		var stride := int(original.size()/_src[Mesh.ARRAY_VERTEX].size())
		var end := mini(_cursor+1024,_remap.size())
		if _cursor == 0: buf.resize(buf.size()+_remap.size()*stride)
		var base: int = _src[_slot].size() if _tie_row >= 0 else 0
		if stride == 1:
			for i in range(_cursor,end):
				buf[base+i] = original[_remap[i]]
		else:
			for i in range(_cursor,end):
				var source := _remap[i]*stride
				var target := base+i*stride
				for k in stride: buf[target+k] = original[source+k]
		_data[_slot] = buf
		_cursor = end
		if end == _remap.size():
			_slot += 1
			_cursor = 0
		return
	_data[Mesh.ARRAY_INDEX] = _ids
	_data[Mesh.ARRAY_CUSTOM2] = _radial
	_data[Mesh.ARRAY_CUSTOM3] = _axes
	if not _ids.is_empty():
		_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,_data,[],{},_format)
		_mesh.surface_set_material(_mesh.get_surface_count()-1,_mat)
	if not _pieces.is_empty():
		_data = _src.duplicate()
		_remap = PackedInt32Array()
		_radial = PackedFloat32Array()
		_axes = PackedFloat32Array()
		_corners.clear()
		_ids = PackedInt32Array()
		_slot = 0
		_upload = false
	else:
		result = {"mesh":_mesh,"mat":_mat}

# Hair cards and long fabric keep their indexed, skinned vertices. Interpolating
# depth per fragment reveals a continuous edge without any tile rotation.
func _grow_batch() -> void:
	if _pieces.is_empty():
		_data[Mesh.ARRAY_CUSTOM2] = _growth_depth
		_data[Mesh.ARRAY_INDEX] = _ids
		_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,_data,[],{},_format)
		_mesh.surface_set_material(0,_mat)
		result = {"mesh":_mesh,"mat":_mat}
		return
	var piece: Dictionary = _pieces.back()
	var ids: PackedInt32Array = piece.ids
	var depth: PackedFloat32Array = piece.depth
	var end := mini(_cursor + 3*BATCH*4,ids.size())
	for i in range(_cursor,end,3):
		var far := 0.0
		for k in range(i,i+3):
			var j := ids[k]
			var d: float = (piece.order + depth[j]) / piece.count
			_growth_depth[j] = d
			far = maxf(far,d)
		var band := clampi(ceili(far*STEPS),1,STEPS)
		if not piece.bands.has(band): piece.bands[band] = PackedInt32Array()
		piece.bands[band].append(ids[i])
		piece.bands[band].append(ids[i+1])
		piece.bands[band].append(ids[i+2])
	_cursor = end
	if end == ids.size():
		_ids.append_array(ids)
		_pieces.pop_back()
		_cursor = 0
		_hinge.clear()
		_corners.clear()

func advance_until(deadline: int) -> bool:
	while result.is_empty() and Time.get_ticks_usec() < deadline:
		if _grow: _grow_batch()
		else: _batch()
	return not result.is_empty()

func _write_ids(face_ids: PackedInt32Array, first: int, end: int) -> void:
	var v: PackedVector3Array = _src[Mesh.ARRAY_VERTEX]
	var n: PackedVector3Array = _src[Mesh.ARRAY_NORMAL]
	var tangents: PackedFloat32Array = _src[Mesh.ARRAY_TANGENT]
	var piece_span: float = 1.0 if _tie_row >= 0 else 1.0 / maxi(_piece.count, 1)
	var piece_delay: float = float(_piece.row) if _tie_row >= 0 else _piece.order * piece_span
	if _tie_row < 0:
		var finish := clampi(ceili((piece_delay+piece_span)*STEPS),1,STEPS)
		_piece.bands[finish] = face_ids
	var axis: Vector3 = _hinge.axis
	var pivot: Vector3 = _hinge.pivot
	var depths: PackedFloat32Array = _piece.depth
	for i in range(first,end,3):
		for k in 3:
			var j := face_ids[i+k]
			if not _corners.has(j):
				_corners[j] = (v.size() if _tie_row >= 0 else 0)+_remap.size()
				_remap.append(j)
				var normal := n[j].normalized()
				var t := Vector3(tangents[4*j],tangents[4*j+1],tangents[4*j+2])
				t = (t-normal*t.dot(normal)).normalized()
				var frame := Basis(t,normal.cross(t),normal).transposed()
				var r: Vector3 = frame * (v[j]-pivot)
				# Pack normalized reveal depth into the unit axis length.
				var depth := clampf(depths[j] - (piece_delay if _tie_row >= 0 else 0.0),0.0,1.0)
				var h := (frame * axis).normalized() * (1.0+depth)
				_radial.append(r.x)
				_radial.append(r.y)
				_radial.append(r.z)
				_radial.append(piece_delay)
				_axes.append(h.x)
				_axes.append(h.y)
				_axes.append(h.z)
				_axes.append(piece_span)
			_ids.append(_corners[j])
