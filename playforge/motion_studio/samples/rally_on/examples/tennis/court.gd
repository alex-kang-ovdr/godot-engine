extends Node3D

var view := "baseline"
var camera := Camera3D.new()
var ball: MeshInstance3D
var shadow: MeshInstance3D
var landing := Node3D.new()
var aim := Node3D.new()
var trail := []
const LIME = "dfff49"
const WHITE = "fffef1"
const NAVY = "122d46"

static func mesh(parent: Node3D,geo: PrimitiveMesh,at: Vector3,color: String,flat := false) -> MeshInstance3D:
	var obj := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color)
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	if flat: mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	geo.material = mat
	obj.mesh = geo
	parent.add_child(obj)
	obj.position = at
	return obj

static func bar(parent: Node3D,at: Vector3,dims: Vector3,color: String,flat := false) -> MeshInstance3D:
	var geo := BoxMesh.new()
	geo.size = dims
	return mesh(parent,geo,at,color,flat)

static func globe(parent: Node3D,at: Vector3,r: float,color: String,flat := false) -> MeshInstance3D:
	var geo := SphereMesh.new()
	geo.radius = r
	geo.height = r*2
	geo.radial_segments = 16
	geo.rings = 8
	return mesh(parent,geo,at,color,flat)

static func hoop(parent: Node3D,r: float,width: float,color: String) -> MeshInstance3D:
	var torus := TorusMesh.new()
	torus.inner_radius = r-width
	torus.outer_radius = r+width
	torus.rings = 40
	return mesh(parent,torus,Vector3.ZERO,color,true)

static func racket(rig: Skeleton3D,color: String) -> Node3D:
	var grip := BoneAttachment3D.new()
	rig.add_child(grip)
	grip.bone_name = "Racquet_Bone"
	bar(grip,Vector3(.065,0,0),Vector3(.25,.038,.038),NAVY)
	for d in [-1,1]:
		bar(grip,Vector3(.26,0,d*.044),Vector3(.19,.023,.023),color).rotation.y = -d*.48
	var face := Node3D.new()
	grip.add_child(face)
	face.position.x = .51
	hoop(face,.15,.015,color).scale.x = 1.27
	for i in range(-5,6):
		var t := i/6.0
		var w := sqrt(1-t*t)
		bar(face,Vector3(0,0,t*.15),Vector3(.38*w,.004,.005),WHITE)
		bar(face,Vector3(t*.19,0,0),Vector3(.005,.004,.3*w),WHITE)
	return face

func _ready():
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("96d2ef")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("e2edff")
	env.ambient_light_energy = 0.57
	camera.environment = env
	camera.position = Vector3(0,10.6,26.9)
	camera.fov = 33.5
	get_viewport().msaa_3d = Viewport.MSAA_4X
	add_child(camera)
	camera.look_at(Vector3(0,0,6.1))
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-51,-39,0)
	sun.light_color = Color("fff4e5")
	sun.light_energy = 0.85
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 58
	sun.shadow_bias = 0.035
	sun.shadow_blur = 1.5
	add_child(sun)
	add_child(load("res://.local-assets/RallyPlayer/Stadium.scn").instantiate())
	for sign_z in [-1,1]:
		bar(self,Vector3(6.325*sign_z,.55,0),Vector3(.105,1.12,.105),NAVY)
		bar(self,Vector3(sign_z*3.16,.992,0),Vector3(6.33,.055,.042),WHITE).rotation.z = .02465*sign_z
	for i in range(-63,64):
		var h := .91+.00246*absf(i)
		bar(self,Vector3(i*.1,h*.5,0),Vector3(.012,h,.012),"13253c")
	for i in range(1,10):
		bar(self,Vector3(0,.094*i,0),Vector3(12.65,.012,.012),"142940")
	bar(self,Vector3(0,.47,.01),Vector3(.044,.94,.024),WHITE)
	ball = globe(self,Vector3.ZERO,.097,"e4ff28",true)
	var rim := globe(ball,Vector3.ZERO,.113,NAVY,true)
	rim.mesh.material.cull_mode = BaseMaterial3D.CULL_FRONT
	rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shadow = globe(self,Vector3.ZERO,.105,"142f47")
	shadow.scale.y = .035
	shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shadow.mesh.material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow.mesh.material.albedo_color = Color("071a29aa")
	for i in 7:
		var dot := globe(self,Vector3.ZERO,.057-i*.006,"edffac",true)
		dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		dot.mesh.material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		dot.mesh.material.albedo_color.a = .84-i*.11
		trail.append(dot)
	add_child(landing)
	add_child(aim)
	hoop(landing,.33,.053,NAVY)
	hoop(landing,.33,.031,WHITE).position.y = .032
	hoop(aim,.36,.064,NAVY)
	hoop(aim,.36,.036,LIME).position.y = .04
	hoop(aim,.10,.022,LIME)

func show_ball(pos: Vector3,path: PackedVector3Array,index: int):
	ball.position = pos
	shadow.position = Vector3(pos.x,.065,pos.z)
	for i in trail.size():
		trail[i].visible = index>i
		if index>i: trail[i].position = path[index-i-1].lerp(pos,.48)

func follow(player: Vector3, cut := false):
	var weight := 1.0 if cut else .1
	var x := lerpf(camera.position.x,player.x*.32,1.0 if cut else .065)
	var z := 26.4+maxf(0,player.z-12.1)*1.24
	var eye := Vector3(x,10.6,z)
	var focus := Vector3(x*.42,0,6.1)
	var fov := 33.5
	match view:
		"low":
			eye = Vector3(player.x*.65,4.0,player.z+8.0)
			focus = Vector3(player.x*.32,1,2)
			fov = 41.0
		"top":
			eye = Vector3(0,18,35)
			focus = Vector3(0,0,3)
			fov = 31.0
		"impact":
			eye = player+Vector3(4.1,2.35,3.5)
			focus = player+Vector3(0,1.25,-1.2)
			fov = 40.0
	var next := Transform3D(Basis.IDENTITY,eye).looking_at(focus)
	camera.transform = camera.transform.interpolate_with(next,weight)
	if view=="baseline": camera.position.x = x
	camera.fov = lerpf(camera.fov,fov,weight)
