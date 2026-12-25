@tool
extends Node3D

# Read the numbered views from OVDR's C.Views. Coordinates match KawaiiDemoClient.world.
const DIR := "res://local/kawaii-map/"
var entries: Array = []
var menu := [{"title":"GrayChan · Kano", "group":"시작"}]
var templates := {}
var stages: Array[Node3D] = []
var materials := {}

static func world(p: Array) -> Vector3:
	return Vector3(p[1], p[2], -p[0]) * 0.01

static func orientation(slot: Dictionary) -> Basis:
	var forward := world(slot.target) - world(slot.p)
	var facing := Basis.looking_at(forward,Vector3.UP)
	# The exported skinned GLBs face +Z. The chain is authored along -Y.
	if slot.model != "Chain":
		facing *= Basis(Vector3.UP, PI/2)
	if slot.model == "SkirtFinal":
		# UE's exported FBX has an extra -90 degree X transform above the rig.
		facing *= Basis(Vector3.RIGHT, PI/2)
	return facing * Basis(Vector3.BACK, deg_to_rad(slot.roll))

func _ready() -> void:
	if not FileAccess.file_exists(DIR + "gallery.json"): return
	entries = JSON.parse_string(FileAccess.get_file_as_string(DIR + "gallery.json"))
	for entry in entries:
		menu.append({"group":entry.group, "title":entry.title})
		var stage := Node3D.new()
		stage.name = entry.id
		stage.position = world(entry.target) * Vector3(1,0,1)
		stage.visible = Engine.is_editor_hint()
		add_child(stage)
		stages.append(stage)
		for slot in entry.items:
			var anchor := Node3D.new()
			anchor.name = slot.name
			anchor.position = world(slot.p) - stage.position
			stage.add_child(anchor)
			if Engine.is_editor_hint():
				var model := copy_model(slot.model)
				if model:
					anchor.add_child(model)
					model.basis = orientation(slot)
					for player in model.find_children("*","AnimationPlayer",true,false):
						if player.has_animation(slot.get("clip","")):
							player.play(slot.clip)
							player.seek(0.1,true)
							player.pause()
		_deck(stage,entry)
		for part in entry.parts:
			var c: Array = part.color
			var center := world(part.p)-stage.position
			var color := Color8(c[0],c[1],c[2])
			if part.has("text"):
				var width := int(part.size[1])
				var block := _prop(stage, part.name, "Placard_%d" % width, center, color)
				_text(block,part.text,Vector3(0,0,0.021),width*0.01-0.11,0.149)
				for slot in entry.items:
					if is_equal_approx(float(slot.p[1]),float(part.p[1])):
						stage.get_node(slot.name).set_meta("sign",block)
			else:
				_block(stage,part.name,center,world(part.size).abs(),color)
	position.z = -15 # Leave space for the standalone two-character preview.

func _block(parent: Node, title: String, center: Vector3, size: Vector3, color: Color) -> MeshInstance3D:
	var obj := MeshInstance3D.new()
	obj.name = title
	obj.position = center
	var box := BoxMesh.new()
	box.size = size
	if not materials.has(color):
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		materials[color] = material
	box.material = materials[color]
	obj.mesh = box
	parent.add_child(obj)
	return obj

func _text(parent: Node, caption: String, center: Vector3, width: float, height: float) -> Label3D:
	var text := Label3D.new()
	text.name = "Caption"
	text.font_size = 48
	text.outline_size = 0
	text.position = center
	text.text = caption
	var max_width := 1.0
	for line in caption.split("\n"):
		max_width = maxf(max_width, ThemeDB.fallback_font.get_string_size(line,HORIZONTAL_ALIGNMENT_LEFT,-1,48).x)
	text.pixel_size = minf(height / 48.0, width / max_width)
	parent.add_child(text)
	return text

func _prop(stage: Node3D, title: String, model: String, center: Vector3, color: Color) -> Node3D:
	var anchor := Node3D.new()
	anchor.name = title
	anchor.position = center
	stage.add_child(anchor)
	var prop := copy_model("SM_KPS_" + model)
	prop.rotation.y = PI/2
	anchor.add_child(prop)
	if not materials.has(color):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		materials[color] = mat
	for mesh in prop.find_children("*","MeshInstance3D",true,false):
		mesh.material_override = materials[color]
	return anchor

func _deck(stage: Node3D, info: Dictionary) -> void:
	_block(stage,"Walkway",Vector3(0,-0.06,3.25),Vector3(21,0.12,15),Color("242a40"))
	_prop(stage,"Floor","Pedestal",Vector3(0,0,-0.05),Color("444a63"))
	_prop(stage,"Frame","BoardFrame",Vector3.ZERO,Color("545c78"))
	var board := _block(stage,"Board",Vector3(0,3.05,-1.94),Vector3(6.24,2.34,0.03),Color("101829"))
	var title := _text(board,info.title,Vector3(0,0.84,0.022),5.95,0.28)
	title.modulate = Color("90f9dc")
	var lines := float(info.description.count("\n")+1)
	var description := str(info.description).replace("Blue = collision shape", "Orange = collision shape")
	_text(board,description,Vector3(0,-0.21,0.022),5.95,minf(0.184,1.32/lines))

func copy_model(model: String) -> Node3D:
	if not templates.has(model):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
		var bytes := FileAccess.get_file_as_bytes(DIR + model + ".bytes")
		if doc.append_from_buffer(bytes, "", state) != OK: return null
		var template := doc.generate_scene(state)
		if not template: return null
		templates[model] = template
	return templates[model].duplicate() as Node3D

func _exit_tree() -> void:
	for model in templates.values(): model.free()
	templates.clear()
