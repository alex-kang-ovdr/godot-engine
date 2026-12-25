extends RefCounted

# One TEN clip set in source coordinates. Only animation targets, reference
# normals, rigid transforms and the unsimulated hair skin are stored here.
var stream := StreamPeerBuffer.new()
var rest := PackedVector3Array()
var shapes := 0
var display_count := 0
var stride := 0

func configure(path: String, data: Dictionary, solver: RefCounted, count: int, frames: int) -> bool:
	if not solver.has_method("transfer_motion") or not FileAccess.file_exists(path):
		return false
	shapes = int(data.get("shapes", -1))
	display_count = int(data.get("displayCount", -1))
	if shapes < 0 or shapes > 64 or display_count < 0 or display_count > 65535:
		return false
	if not data.get("rest") is Array or data.rest.size() != count*3:
		return false
	rest = PackedFloat32Array(data.rest).to_byte_array().to_vector3_array()
	if display_count:
		if not data.get("triangles") is Array or not solver.bind_triangles(
				PackedFloat32Array(data.triangles), display_count):
			return false
	stride = 4*(6*count + 32*shapes + 12 + display_count*3)
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() != stride*frames:
		return false
	stream.data_array = file.get_buffer(stride*frames)
	return stream.get_size() == stride*frames

func _transform() -> Transform3D:
	var a: PackedFloat32Array = stream.get_data(48)[1].to_float32_array()
	var basis := Basis(Vector3(a[0],a[4],a[8]), Vector3(a[1],a[5],a[9]), Vector3(a[2],a[6],a[10]))
	return Transform3D(basis, Vector3(a[3],a[7],a[11]))

func sample(part: Dictionary, frame: int, reset: bool) -> bool:
	stream.seek(frame*stride)
	var solver: RefCounted = part.cloth.solver
	var targets: PackedVector3Array = stream.get_data(rest.size()*12)[1].to_vector3_array()
	var caps: PackedVector4Array = stream.get_data(shapes*32)[1].to_vector4_array()
	var normals: PackedVector3Array = stream.get_data(rest.size()*12)[1].to_vector3_array()
	var bone := _transform()
	var pairs: Array[Transform3D] = []
	for i in shapes*2:
		pairs.append(_transform())
	var skin := PackedVector3Array()
	if display_count:
		skin = stream.get_data(display_count*12)[1].to_vector3_array()
	const DT := 1.0/60.0
	if reset and solver.advance(rest, caps, bone, Vector3.ZERO, DT, true).is_empty():
		return false
	if not solver.set_reference_normals(normals) or not solver.set_collider_frames(pairs):
		return false
	var g: Array = part.cloth.settings.constraintProfile.gravity
	part.cloth.points = solver.advance(targets, caps, bone, Vector3(g[0],g[1],g[2]), DT, false)
	if part.cloth.points.size() != targets.size():
		return false
	part.points = solver.transfer_motion(part.targets, skin)
	return part.points.size() == part.targets.size()
