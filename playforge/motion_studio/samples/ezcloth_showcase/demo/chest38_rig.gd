extends Skeleton3D
## Independent chest panel, metres. Bone +Y points from the joint to its sample.
const COUNT := 38
const PARTICLES := 78

var tips := PackedVector3Array()
var roots := PackedVector3Array()
var triangles := PackedInt32Array()
var edges: Array[Vector2i] = []
var lengths := PackedFloat32Array()
var axes: Array[Basis] = []
var panel: MeshInstance3D
const Deform = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")
var direct: MeshInstance3D
var material := ShaderMaterial.new()
var deltas := PackedVector3Array()
var mapping := 2

func set_mapping(value: int) -> void:
	mapping = value
	panel.visible = value != 2
	direct.visible = value == 2

func apply_output(local: PackedVector3Array) -> PackedVector3Array:
	if mapping == 2:
		for i in PARTICLES: deltas[i] = local[i]-tips[i]
		Deform.surface_motion(material,deltas)
		return local
	var output := sample(local,mapping==1)
	map_tips(output)
	return output

var quads := PackedInt32Array()
var offsets := PackedVector3Array()

static func left(i: int) -> bool:
	return i < 19 or (i >= COUNT and i < 58)

func quad_centers(points: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(COUNT)
	for i in COUNT:
		var j := 4*i
		out[i] = (points[quads[j]]+points[quads[j+1]]+points[quads[j+2]]+points[quads[j+3]])*0.25
	return out

# Retain the bind offset in the common torso frame. A cell centre generally
# does not coincide with its fitted tip; never snap the rest mesh to a cell.
func sample(points: PackedVector3Array, use_quad: bool) -> PackedVector3Array:
	if not use_quad: return points.slice(0,COUNT)
	var out := quad_centers(points)
	for i in COUNT: out[i] += offsets[i]
	return out


static func vectors(flat: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in range(0,flat.size(),3):
		out.append(Vector3(flat[i],flat[i+1],flat[i+2]))
	return out

func build(path := "res://local/chest38.json") -> bool:
	if not FileAccess.file_exists(path):
		push_error("Generate the local panel with python tools/build_chest38.py")
		return false
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	tips = vectors(data.tips)
	roots = vectors(data.roots)
	triangles = PackedInt32Array(data.triangles)
	if tips.size() != PARTICLES or roots.size() != COUNT or data.names.size() != COUNT:
		return false
	quads = PackedInt32Array(data.get("quads",[]))
	if quads.size()==COUNT*4:
		var centers := quad_centers(tips)
		for i in COUNT: offsets.append(tips[i]-centers[i])
	var seen := {}
	for t in range(0,triangles.size(),3):
		for j in 3:
			var a := triangles[t+j]
			var b := triangles[t+(j+1)%3]
			if a < 0 or b < 0 or a >= PARTICLES or b >= PARTICLES or left(a) != left(b):
				return false
			var e := Vector2i(mini(a,b),maxi(a,b))
			if not seen.has(e):
				edges.append(e)
				seen[e] = true
	var skin := Skin.new()
	for i in COUNT:
		var arm := tips[i]-roots[i]
		if arm.length() < 0.0001: return false
		var y := arm.normalized()
		var x := Vector3.UP.cross(y).normalized()
		if x.is_zero_approx(): x = Vector3.RIGHT
		var basis := Basis(x,y,x.cross(y))
		var bind := Transform3D(basis,roots[i])
		axes.append(basis)
		lengths.append(arm.length())
		add_bone(data.names[i])
		set_bone_rest(i,bind)
		skin.add_bind(i,bind.affine_inverse())
	reset_bone_poses()
	var v := vectors(data.vertices)
	var ids := PackedInt32Array(data.indices)
	var bones := PackedInt32Array(data.bones)
	var weights := PackedFloat32Array(data.weights)
	if v.is_empty() or ids.is_empty() or bones.size() != 4*v.size() or weights.size() != bones.size():
		return false
	var normals := PackedVector3Array()
	normals.resize(v.size())
	var used := {}
	for i in v.size():
		var total := 0.0
		for j in 4:
			var k := i*4+j
			if bones[k] < 0 or bones[k] >= COUNT or not is_finite(weights[k]) or weights[k] < 0: return false
			total += weights[k]
			if weights[k] > 0: used[bones[k]] = true
		if absf(total-1) > 0.0001: return false
	if used.size() != COUNT: return false
	for i in range(0,ids.size(),3):
		var a := ids[i]
		var b := ids[i+1]
		var c := ids[i+2]
		var n := (v[b]-v[a]).cross(v[c]-v[a])
		for j in [a,b,c]: normals[j] += n
		ids[i+1] = c
		ids[i+2] = b
	for i in normals.size(): normals[i] = normals[i].normalized()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_INDEX] = ids
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("497da2")
	mat.roughness = 0.58
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0,mat)
	panel = MeshInstance3D.new()
	panel.name = "Eve_Suit_Panel"
	panel.mesh = mesh
	panel.skin = skin
	add_child(panel)
	panel.skeleton = NodePath("..")
	panel.owner = self
	# The comparison surface has no skin or skeleton. Bind once at load time.
	var ids3 := PackedInt32Array(data.surface_ids)
	var w3 := PackedFloat32Array(data.surface_weights)
	if ids3.size()!=3*v.size() or w3.size()!=ids3.size(): return false
	var uv := PackedVector2Array()
	var links := PackedFloat32Array()
	for i in v.size():
		var k := 3*i
		for j in 3:
			if ids3[k+j]<0 or ids3[k+j]>=PARTICLES or not is_finite(w3[k+j]) or w3[k+j]<0: return false
		if absf(w3[k]+w3[k+1]+w3[k+2]-1.0)>0.00001: return false
		links.append_array([ids3[k],ids3[k+1],ids3[k+2],0])
		uv.append(Vector2(w3[k],w3[k+1]))
	arrays[Mesh.ARRAY_BONES] = null
	arrays[Mesh.ARRAY_WEIGHTS] = null
	arrays[Mesh.ARRAY_CUSTOM0] = links
	arrays[Mesh.ARRAY_TEX_UV] = uv
	var direct_mesh := ArrayMesh.new()
	direct_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays,[],{},Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	material.shader = preload("res://demo/chest38_surface.gdshader")
	deltas.resize(Deform.Limits.SURFACE_CAPACITY)
	if not Deform.surface_motion(material,deltas): return false
	direct_mesh.surface_set_material(0,material)
	direct = MeshInstance3D.new()
	direct.name = "Eve_Surface"
	direct.mesh = direct_mesh
	direct.skeleton = NodePath("")
	direct.extra_cull_margin = 0.06
	add_child(direct)
	set_mapping(mapping)
	return true

# Minimal swing preserves the bind twist. Axial scale keeps both the root
# and solved tip exact, even when the cloth pass shortens a lever.
func map_tips(points: PackedVector3Array) -> void:
	for i in COUNT:
		var arm := points[i]-roots[i]
		var length := arm.length()
		if length < 0.000001: continue
		var dir := arm/length
		var cross := axes[i].y.cross(dir)
		var swing := Quaternion(cross.x,cross.y,cross.z,1.0+axes[i].y.dot(dir)).normalized()
		set_bone_pose_rotation(i,swing*axes[i].get_rotation_quaternion())
		set_bone_pose_scale(i,Vector3(1,length/lengths[i],1))

static func motion(t: float) -> Transform3D:
	var phase := TAU*t*1.65
	return Transform3D(Basis(Vector3.UP,0.12*sin(phase))*Basis(Vector3.RIGHT,0.06*sin(2*phase)),
			Vector3(0.014*sin(phase),0.012*sin(2*phase),0.006*sin(phase+0.35)))
