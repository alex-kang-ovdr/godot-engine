extends Node3D
## Procedural, original humanoid display model with a real four-influence Skeleton3D skin.

var skeleton: Skeleton3D
var body_mesh: MeshInstance3D
var _bone_ids: Dictionary = {}
var _base_pose: Array[Transform3D] = []


func build(body: Material, skin: Material, hair: Material, eyes: Material, cape: Material) -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_bone_ids.clear()
	_base_pose.clear()

	skeleton = Skeleton3D.new()
	skeleton.name = "HeroSkeleton"
	add_child(skeleton)
	_add_bone("root", -1, Vector3(0, 0, 0))
	_add_bone("pelvis", 0, Vector3(0, -.12, 0))
	_add_bone("spine", 1, Vector3(0, .35, 0))
	_add_bone("chest", 2, Vector3(0, .30, 0))
	_add_bone("neck", 3, Vector3(0, .30, 0))
	_add_bone("head", 4, Vector3(0, .13, 0))
	for side in [-1, 1]:
		var suffix := "_l" if side < 0 else "_r"
		_add_bone("clavicle" + suffix, 3, Vector3(side * .20, 0, 0))
		_add_bone("upper_arm" + suffix, _bone_ids["clavicle" + suffix], Vector3(side * .096, -.06, 0))
		_add_bone("forearm" + suffix, _bone_ids["upper_arm" + suffix], Vector3(side * .096, -.26, .015))
		_add_bone("hand" + suffix, _bone_ids["forearm" + suffix], Vector3(side * .096, -.31, .0))
		_add_bone("thigh" + suffix, 1, Vector3(side * .12, -.06, 0))
		_add_bone("shin" + suffix, _bone_ids["thigh" + suffix], Vector3(0, -.38, 0))
		_add_bone("foot" + suffix, _bone_ids["shin" + suffix], Vector3(0, -.39, .02))
	skeleton.reset_bone_poses()
	for bone in skeleton.get_bone_count():
		_base_pose.append(skeleton.get_bone_pose(bone))

	var body_geo := _new_geometry()
	var skin_geo := _new_geometry()
	# Each row defines a closed cross section (height, lateral center, width, depth,
	# bone, next bone, blend). Shared rings keep joints closed throughout the gait.
	_surface(body_geo, [
		[-.26,0,.10,.09,1,2,0],[-.17,0,.235,.16,1,2,0],[-.04,0,.218,.144,1,2,.2],
		[.08,0,.185,.136,1,2,.6],[.22,0,.21,.144,2,3,.1],[.37,0,.269,.169,2,3,.62],
		[.49,0,.292,.165,2,3,1],[.56,0,.247,.14,3,4,0],[.62,0,.115,.105,3,4,.3],
		[.625,0,.01,.01,3,4,.4]])
	_ellipsoid(skin_geo, Vector3(0,.66,0),Vector3(.085,.117,.082),4,4)
	_surface(skin_geo, [
		[.665,0,.032,.068,4,5,.9],[.71,0,.102,.115,5,5,0],[.79,0,.15,.147,5,5,0],
		[.89,0,.165,.156,5,5,0],[.98,0,.151,.135,5,5,0],[1.044,0,.085,.088,5,5,0],
		[1.055,0,.005,.005,5,5,0]])
	for side in [-1,1]:
		var suffix := "_l" if side < 0 else "_r"
		var arm: int = _bone_ids["upper_arm"+suffix]
		var elbow: int = _bone_ids["forearm"+suffix]
		var wrist: int = _bone_ids["hand"+suffix]
		var hip: int = _bone_ids["thigh"+suffix]
		var knee: int = _bone_ids["shin"+suffix]
		var ankle: int = _bone_ids["foot"+suffix]
		_surface(body_geo, [
			[-.117,.488,.058,.061,elbow,wrist,.95],[-.02,.46,.067,.066,elbow,wrist,.4],
			[.12,.417,.089,.087,elbow,wrist,.05],[.20,.392,.077,.077,arm,elbow,.75],
			[.26,.37,.081,.081,arm,elbow,.32],[.38,.34,.099,.098,arm,elbow,.02],
			[.48,.302,.114,.118,3,arm,.78],[.556,.272,.085,.09,3,arm,.55],
			[.58,.25,.023,.04,3,arm,.3]],side)
		_ellipsoid(skin_geo,Vector3(side*.5,-.16,.015),Vector3(.068,.106,.069),wrist,wrist)
		_surface(body_geo, [
			[-.99,.143,.076,.082,knee,ankle,1],[-.89,.14,.07,.077,knee,ankle,.7],
			[-.73,.135,.098,.105,knee,ankle,.1],[-.62,.126,.092,.099,hip,knee,.85],
			[-.555,.124,.087,.09,hip,knee,.48],[-.50,.121,.099,.102,hip,knee,.22],
			[-.35,.12,.117,.128,hip,knee,.02],[-.21,.12,.122,.135,1,hip,.81],
			[-.115,.11,.106,.108,1,hip,.27]],side)
		_ellipsoid(body_geo,Vector3(side*.14,-.99,.06),Vector3(.097,.079,.174),ankle,ankle)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _geometry_arrays(body_geo))
	mesh.surface_set_name(0, "Clothing")
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _geometry_arrays(skin_geo))
	mesh.surface_set_name(1, "Skin")
	body_mesh = MeshInstance3D.new()
	body_mesh.name = "WeightedHeroMesh"
	body_mesh.mesh = mesh
	body_mesh.skin = _make_skin()
	body_mesh.skeleton = NodePath("..")
	body_mesh.set_surface_override_material(0, body)
	body_mesh.set_surface_override_material(1, skin)
	skeleton.add_child(body_mesh)
	_add_face_details(eyes, hair)
	_add_cape(cape)


func pose(seconds: float) -> void:
	if not is_instance_valid(skeleton) or _base_pose.is_empty():
		return
	var swing := sin(seconds * 3.2) * .22
	var breathe := sin(seconds * 2.0) * .025
	skeleton.set_bone_pose_rotation(_bone_ids["spine"], Quaternion(Vector3.FORWARD, breathe))
	skeleton.set_bone_pose_rotation(_bone_ids["head"], Quaternion(Vector3.FORWARD, sin(seconds * 1.4) * .025))
	for side in [-1, 1]:
		var suffix := "_l" if side < 0 else "_r"
		skeleton.set_bone_pose_rotation(_bone_ids["upper_arm" + suffix], Quaternion(Vector3.FORWARD, -side * (.09 + .38 * swing)))
		skeleton.set_bone_pose_rotation(_bone_ids["thigh" + suffix], Quaternion(Vector3.RIGHT, -side * swing))
		skeleton.set_bone_pose_rotation(_bone_ids["shin" + suffix], Quaternion(Vector3.RIGHT, maxf(0.0, side * swing) * .45))


func _add_bone(label: String, parent: int, offset: Vector3) -> int:
	var index := skeleton.add_bone(label)
	skeleton.set_bone_parent(index, parent)
	skeleton.set_bone_rest(index, Transform3D(Basis.IDENTITY, offset))
	_bone_ids[label] = index
	return index


func _make_skin() -> Skin:
	var result := Skin.new()
	for i in skeleton.get_bone_count():
		result.add_bind(i, skeleton.get_bone_global_rest(i).affine_inverse())
	return result


func _new_geometry() -> Dictionary:
	return {"vertices": PackedVector3Array(), "normals": PackedVector3Array(), "uvs": PackedVector2Array(), "indices": PackedInt32Array(), "bones": PackedInt32Array(), "weights": PackedFloat32Array()}


func _geometry_arrays(geo: Dictionary) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = geo["vertices"]
	arrays[Mesh.ARRAY_NORMAL] = geo["normals"]
	arrays[Mesh.ARRAY_TEX_UV] = geo["uvs"]
	arrays[Mesh.ARRAY_INDEX] = geo["indices"]
	var colors := PackedColorArray()
	for vertex in geo.vertices:
		var c := Color(0,0,0,0)
		var channel := 0 if vertex.y > .32 else (1 if vertex.y > -.15 else 2)
		if absf(vertex.x) > .31:
			channel = 3
		c[channel] = 1.0
		colors.append(c)
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_BONES] = geo["bones"]
	arrays[Mesh.ARRAY_WEIGHTS] = geo["weights"]
	return arrays


func _ellipsoid(geo: Dictionary, center: Vector3, radius: Vector3, primary: int, secondary: int) -> void:
	const RINGS := 10
	const SEGMENTS := 16
	var v: PackedVector3Array = geo["vertices"]
	var n: PackedVector3Array = geo["normals"]
	var uv: PackedVector2Array = geo["uvs"]
	var ix: PackedInt32Array = geo["indices"]
	var bi: PackedInt32Array = geo["bones"]
	var bw: PackedFloat32Array = geo["weights"]
	var start := v.size()
	for ring in RINGS + 1:
		var lat := -PI * .5 + PI * float(ring) / RINGS
		for segment in SEGMENTS + 1:
			var lon := TAU * float(segment) / SEGMENTS
			var unit := Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
			v.append(center + unit * radius)
			n.append(Vector3(unit.x / radius.x, unit.y / radius.y, unit.z / radius.z).normalized())
			uv.append(Vector2(float(segment) / SEGMENTS, float(ring) / RINGS))
			var blend := 0.0
			if primary != secondary:
				blend = clampf((unit.y + 1.0) * .5, .08, .92)
			bi.append(primary); bi.append(secondary); bi.append(0); bi.append(0)
			bw.append(1.0 - blend if primary != secondary else 1.0); bw.append(blend); bw.append(0.0); bw.append(0.0)
	for ring in RINGS:
		for segment in SEGMENTS:
			var a := start + ring * (SEGMENTS + 1) + segment
			var b := a + SEGMENTS + 1
			ix.append_array(PackedInt32Array([a, a + 1, b, a + 1, b + 1, b]))
	geo["vertices"] = v
	geo["normals"] = n
	geo["uvs"] = uv
	geo["indices"] = ix
	geo["bones"] = bi
	geo["weights"] = bw


func _add_face_details(eye_material: Material, hair_material: Material) -> void:
	var face_attachment := _attach("head", "FaceDetails")
	for side in [-1, 1]:
		var eye := MeshInstance3D.new()
		eye.name = "Eye_L" if side < 0 else "Eye_R"
		var sphere := SphereMesh.new()
		eye.mesh = sphere
		eye.scale = Vector3(.052, .052, .026)
		eye.position = Vector3(side * .064, -.09, .137)
		eye.material_override = eye_material
		face_attachment.add_child(eye)
	var fringe := MeshInstance3D.new()
	fringe.name = "Hair_Cap"
	var cap := SphereMesh.new()
	cap.radius = .5; cap.height = 1.0
	fringe.mesh = cap
	fringe.scale = Vector3(.367, .253, .354)
	fringe.position = Vector3(0, .019, -.024)
	fringe.material_override = hair_material
	face_attachment.add_child(fringe)
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color("482b35")
	for side in [-1,1]:
		var brow := MeshInstance3D.new()
		brow.mesh = SphereMesh.new()
		brow.scale = Vector3(.07,.009,.014)
		brow.position = Vector3(.062*side,-.044,.141)
		brow.rotation.z = -.16*side
		brow.material_override = dark
		face_attachment.add_child(brow)
	var mouth := MeshInstance3D.new()
	mouth.mesh = SphereMesh.new()
	mouth.scale = Vector3(.075,.012,.014)
	mouth.position = Vector3(0,-.199,.135)
	mouth.material_override = dark
	face_attachment.add_child(mouth)


func _add_cape(material: Material) -> void:
	var cape_mesh := MeshInstance3D.new()
	cape_mesh.name = "Cape"
	var plane := PlaneMesh.new()
	plane.size = Vector2(.55, .78)
	plane.orientation = PlaneMesh.FACE_Z
	plane.subdivide_width = 32
	plane.subdivide_depth = 24
	cape_mesh.mesh = plane
	cape_mesh.position = Vector3(0, -.40, -.19)
	cape_mesh.material_override = material
	_attach("chest", "CapeAttachment").add_child(cape_mesh)


func _attach(bone_label: String, label: String) -> BoneAttachment3D:
	var attachment := BoneAttachment3D.new()
	attachment.name = label
	attachment.bone_name = bone_label
	skeleton.add_child(attachment)
	return attachment


func _surface(geo: Dictionary, rows: Array, side := 1) -> void:
	const SEGMENTS := 24
	var first: int = geo.vertices.size()
	for i in rows.size():
		var r: Array = rows[i]
		var prev: Array = rows[maxi(i-1,0)]
		var next: Array = rows[mini(i+1,rows.size()-1)]
		for j in SEGMENTS+1:
			var u := float(j)/SEGMENTS
			var angle := TAU*u - PI*.5
			var x := cos(angle)
			var z := sin(angle)
			var along := Vector3(side*(next[1]-prev[1])+x*(next[2]-prev[2]),next[0]-prev[0],z*(next[3]-prev[3]))
			var around := Vector3(-z*r[2],0,x*r[3])
			geo.vertices.append(Vector3(side*r[1]+x*r[2],r[0],r[3]*z))
			geo.normals.append(along.cross(around).normalized())
			geo.uvs.append(Vector2(u,1.0-float(i)/(rows.size()-1)))
			geo.bones.append_array(PackedInt32Array([r[4],r[5],0,0]))
			geo.weights.append_array(PackedFloat32Array([1.0-r[6],r[6],0,0]))
			if i and j:
				var b := first+i*(SEGMENTS+1)+j
				var a := b-SEGMENTS-2
				geo.indices.append_array(PackedInt32Array([a,a+1,b-1,a+1,b,b-1]))
