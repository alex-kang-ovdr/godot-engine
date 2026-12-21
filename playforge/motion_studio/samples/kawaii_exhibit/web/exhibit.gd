@tool
extends Node3D

# Show the same skinned meshes in the editor without running the simulation.
func _ready() -> void:
	if not Engine.is_editor_hint(): return
	var path := "res://local/kawaii-map/%s.bytes" % name
	if not FileAccess.file_exists(path): return
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if doc.append_from_buffer(FileAccess.get_file_as_bytes(path), "", state) != OK: return
	var model := doc.generate_scene(state)
	if model:
		add_child(model)
		for player in model.find_children("*", "AnimationPlayer", true, false):
			if player.has_animation("Run"):
				player.play("Run")
				player.seek(0.12, true)
				player.pause()
