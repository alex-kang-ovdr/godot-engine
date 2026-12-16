extends Node3D

const Specimen := preload("specimen.gd")
const IDS := Specimen.Materials.IDS + Specimen.Samples.IDS
var specimen := Specimen.new()
var post := preload("post.gd").new()
var camera := Camera3D.new()


func _ready() -> void:
	get_viewport().use_hdr_2d = false
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("192330")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("cfddff")
	env.ambient_light_energy = .37
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	world.environment = env
	add_child(world)
	camera.fov = 34
	camera.position.z = 5.42
	add_child(camera)
	for side in [1,-1]:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = Vector3(-33,32,0) if side == 1 else Vector3(-12,-128,0)
		light.light_color = Color("fff0dc") if side == 1 else Color("86ccff")
		light.light_energy = 1.6 if side == 1 else 2.0
		add_child(light)
	add_child(specimen)
	add_child(post)
