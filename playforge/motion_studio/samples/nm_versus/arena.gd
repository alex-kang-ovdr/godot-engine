extends Node3D

const StageBackground = preload("res://addons/paragon_materials/runtime/stage_background.gd")

var current_background := "arena"
var stage_rig := {}

func mesh(shape: Mesh, pos: Vector3, tint: Color, glow := false) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.roughness = 0.64
	if glow:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	node.mesh = shape
	node.material_override = mat
	node.position = pos
	add_child(node)
	return node

func box(size: Vector3, at: Vector3, color: Color, glow := false) -> MeshInstance3D:
	var shape := BoxMesh.new()
	shape.size = size
	return mesh(shape, at, color, glow)

func ring(radius: float, color: Color) -> MeshInstance3D:
	var shape := TorusMesh.new()
	shape.inner_radius = radius - 0.008
	shape.outer_radius = radius + 0.008
	shape.rings = 96
	return mesh(shape, Vector3.ZERO, color, true)

func set_background(bg_id: String) -> String:
	current_background = StageBackground.apply(stage_rig, bg_id)
	return current_background

func _ready() -> void:
	var camera := Camera3D.new()
	camera.fov = 31
	camera.position = Vector3(0, 2.15, 6.65)
	add_child(camera)
	camera.look_at(Vector3(0, 1, 0))
	var floor_body := StaticBody3D.new()
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(16, 0.2, 12)
	collider.shape = shape
	floor_body.position.y = -0.1
	floor_body.add_child(collider)
	add_child(floor_body)
	stage_rig = StageBackground.setup(self, camera, true, current_background)
	current_background = str(stage_rig.get("current_bg", "arena"))
