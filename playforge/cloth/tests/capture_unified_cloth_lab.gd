extends SceneTree

var _frames := 0
var _scene: Node = null


func _initialize() -> void:
	var packed: PackedScene = load("res://demo/unified_cloth_lab.tscn")
	_scene = packed.instantiate()
	root.add_child(_scene)
	process_frame.connect(_on_frame)


func _on_frame() -> void:
	_frames += 1
	if _frames == 50:
		# Turn on Show Sim Mesh briefly? No, keep clean shaded visual with all 5 stations active!
		var img: Image = root.get_viewport().get_texture().get_image()
		var out_path := ProjectSettings.globalize_path("res://tests/unified_cloth_lab.png")
		var err := img.save_png(out_path)
		print("UNIFIED_CAPTURE ok=%s path=%s size=%dx%d" % [str(err == OK), out_path, img.get_width(), img.get_height()])
		quit(0 if err == OK else 1)
