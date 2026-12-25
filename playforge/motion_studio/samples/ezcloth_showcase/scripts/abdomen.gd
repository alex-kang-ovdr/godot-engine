extends RefCounted
## A separate skinned abdominal surface in metres. The grid is denser in the
## umbilical fold. Its four-weight profile follows the suit's centerline in bind pose.
const HALF := 44
const WIDTH := HALF*2+1
const BIND := ["Bip001-Pelvis","Bip001-Spine","Bip001-Spine1","Bip001-Spine2"]
const BAND := [1.04,1.080,1.097,1.114,1.142,1.157,1.180,1.205,1.235]
const WEIGHTS := [
	Vector4(.83,.17,0,0),Vector4(.624,.376,0,0),Vector4(.473,.522,.005,0),
	Vector4(.349,.627,.024,0),Vector4(.137,.739,.124,0),Vector4(.035,.754,.211,0),
	Vector4(0,.649,.330,.021),Vector4(0,.443,.467,.090),Vector4(0,.231,.550,.219)]
var node: MeshInstance3D
var material: ShaderMaterial
var center: float
var tachy := false

func _weight(y:float) -> Vector4:
	for i in range(1,BAND.size()):
		if y <= BAND[i]:
			return WEIGHTS[i-1].lerp(WEIGHTS[i],clampf(inverse_lerp(BAND[i-1],BAND[i],y),0,1))
	return WEIGHTS.back()

func _bell(x:float,y:float) -> float:
	return exp(-(x*x+y*y))

# Sculpt in mm. A curved superior hood overhangs the hollow, while a softer
# inferior pad breaks up the crease. Pigmentation and cavity occlusion are
# stored separately from the geometric normal.
func _profile(x:float,y:float) -> Vector3:
	var u := (x+0.075*y+0.36*sin(y*0.46))*(0.92 if tachy else 1.0)
	var v := y*(1.07 if tachy else 0.98)
	var basin := _bell(u/9.8,v/12.8)
	var radius := 3.45+0.72*tanh(v*0.7)
	var hollow := _bell(u/radius,(v-0.4+0.12*u)/5.5)
	var fold := v-3.3+0.129*u*u+0.14*u
	var arch := _bell(u/4.2,fold/1.33)
	var lip := _bell(u/5.5,(fold-1.87)/1.65)
	var lower := _bell((u-0.34)/2.85,(v+2.45+0.18*u)/2.45)
	var furrow := _bell((u+0.34)/1.64,(v-0.95)/3.15)
	var dz := -2.06*basin-4.3*hollow-1.46*arch+1.05*lip+1.98*lower-1.46*furrow
	var cavity := clampf(0.15*basin+0.48*hollow+0.21*arch+0.25*furrow-0.135*lower,0,1)
	return Vector3(dz,cavity,clampf(0.58*basin+0.45*arch+0.22*lower,0,1))

func _coord(i:int,scale:float) -> float:
	var t := float(i-HALF)/HALF
	return 12.5*t + scale*t*t*t

func setup(body:MeshInstance3D, rig:Skeleton3D, shader:ShaderMaterial, role:String) -> void:
	tachy = role=="tachy"
	center = 1.136 if tachy else 1.133
	var palette := PackedInt32Array()
	for key in BIND:
		var b := rig.find_bone(key)
		var idx := -1
		for j in body.skin.get_bind_count():
			if body.skin.get_bind_bone(j)==b:
				idx=j
				break
		if idx<0 or b<0: return
		palette.append(idx)
	var positions := PackedVector3Array()
	var coords := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var colors := PackedColorArray()
	var uv := PackedVector2Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var ids := PackedInt32Array()
	for row in WIDTH:
		var y := _coord(row,72.0)
		var h := center+0.001*y
		var w := _weight(h)
		for col in WIDTH:
			var x := _coord(col,73.0)
			var shape := _profile(x,y)
			var z := (98.3 if tachy else 99.3)-0.00525*x*x-0.00086*y*y
			z -= 6.5*smoothstep(32.0,68.0,absf(x))
			z -= 0.72*_bell(x/5.6,y/57.0)
			z += 0.55*_bell((absf(x)-24.0)/16.0,y/39.0)
			positions.append(Vector3(x*0.001,h,(z+shape.x)*0.001))
			coords.append(Vector3(x*0.001,h,(110.0-0.00365*x*x)*0.001))
			colors.append(Color(shape.y,shape.z,0.0,1.0))
			uv.append(Vector2(x/170.0+0.5,y/170.0+0.5))
			bones.append_array(palette)
			weights.append(w.x)
			weights.append(w.y)
			weights.append(w.z)
			weights.append(w.w)
			if row>0 and col>0:
				var d := row*WIDTH+col
				ids.append_array(PackedInt32Array([d-WIDTH-1,d-1,d,d-WIDTH-1,d,d-WIDTH]))
	for i in positions.size():
		var t := (positions[i+1 if i%WIDTH<WIDTH-1 else i]-positions[i-1 if i%WIDTH>0 else i]).normalized()
		var v := positions[i+WIDTH if i+WIDTH<positions.size() else i]-positions[i-WIDTH if i>=WIDTH else i]
		normals.append(t.cross(v).normalized())
		tangents.append_array(PackedFloat32Array([t.x,t.y,t.z,1.0]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=positions
	arrays[Mesh.ARRAY_CUSTOM0]=coords.to_byte_array().to_float32_array()
	arrays[Mesh.ARRAY_NORMAL]=normals
	arrays[Mesh.ARRAY_TANGENT]=tangents
	arrays[Mesh.ARRAY_COLOR]=colors
	arrays[Mesh.ARRAY_TEX_UV]=uv
	arrays[Mesh.ARRAY_BONES]=bones
	arrays[Mesh.ARRAY_WEIGHTS]=weights
	arrays[Mesh.ARRAY_INDEX]=ids
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays,[],{},Mesh.ARRAY_CUSTOM_RGB_FLOAT<<Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	material=shader.duplicate()
	material.set_shader_parameter("waist_layer",true)
	mesh.surface_set_material(0,material)
	node=MeshInstance3D.new()
	node.name="Abdomen"
	node.visible=false
	node.mesh=mesh
	body.add_sibling(node)
	node.transform=body.transform
	node.skin=body.skin
	node.skeleton=body.skeleton

func update(paths:PackedVector4Array,bounds:PackedVector4Array,size:int) -> void:
	if not node:return
	node.visible = size>0
	if not node.visible:return
	material.set_shader_parameter("paths",paths)
	material.set_shader_parameter("bounds",bounds)
	material.set_shader_parameter("cut_count",size)
