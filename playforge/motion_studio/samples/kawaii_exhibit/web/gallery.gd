@tool
extends Node3D

# One floor plan for the editor, native player and Web export. Keep off-camera
# anchors but only bind solvers for the current exhibit on memory-limited devices.
const DIR := "res://local/kawaii-map/"
var entries: Array = []
var menu := [{"title":"GrayChan · Kano", "group":"시작"}]
var templates := {}
var stages: Array[Node3D] = []

func _ready() -> void:
	if not FileAccess.file_exists(DIR + "gallery.json"): return
	entries = JSON.parse_string(FileAccess.get_file_as_string(DIR + "gallery.json"))
	for i in entries.size():
		var info: Dictionary = entries[i]
		menu.append({"group":info.group, "title":info.title})
		var stage := Node3D.new()
		stage.name = "Exhibit_%02d" % (i+1)
		stage.position = Vector3(12 * ((i % 7) - 3), 0, -10 * (1 + floori(i / 7.0)))
		stage.visible = Engine.is_editor_hint()
		add_child(stage)
		stages.append(stage)
		var slots: Array = info.items
		var columns := slots.size() / 2 if slots.size() > 5 else slots.size()
		for j in slots.size():
			var data: Dictionary = slots[j]
			var anchor := Node3D.new()
			anchor.name = "Slot_%02d_%s" % [j+1,data.model]
			var col := floori(j/2.0) if slots.size() > 5 else j
			var row := j % 2 if slots.size() > 5 else 0
			anchor.position = Vector3((col - (columns-1)*0.5)*1.72, row*2.18, 0)
			stage.add_child(anchor)
			var label := Label3D.new()
			label.text = data.label
			label.name = "Caption"
			label.font_size = 44
			label.pixel_size = 0.0036
			label.outline_size = 9
			label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			label.position.y = 1.88
			label.modulate = Color("b6bedd")
			anchor.add_child(label)
			if Engine.is_editor_hint():
				var model := copy_model(data.model)
				if model:
					anchor.add_child(model)
					model.position.y = mount_height(data.model)
		if Engine.is_editor_hint():
			var title := Label3D.new()
			title.text = "%02d    %s" % [i+1, info.title]
			title.position.y = 4.8 if slots.size() > 5 else 2.6
			title.pixel_size = 0.009
			stage.add_child(title)

func mount_height(model: String) -> float:
	return 1.57 if model == "Chain" else (0.47 if model == "Skirt" else 0.0)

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
