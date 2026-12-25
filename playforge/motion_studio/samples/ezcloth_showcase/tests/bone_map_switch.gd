extends SceneTree

# Run with --headless --path . -s res://tests/bone_map_switch.gd -- <dist/live>
const Viewer = preload("res://demo/web_debug/live.gd")
const MODELS := ["toon_ellen", "ten_02", "toon_firefly", "ten_03", "toon_hayakawa",
	"countess_shogun", "sparrow_rogue", "ten_02", "toon_ellen"]

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Expected live asset directory")
		quit(1)
		return
	var viewer := Viewer.new()
	root.add_child(viewer)
	viewer.set_process(false)
	for id in MODELS:
		if not _check(viewer, args[0], id):
			push_error("Binding or mapping regression for " + id)
			viewer.free()
			quit(1)
			return
		print("PASS ", id, " bones=", viewer.solver.bone_count)
	viewer.free()
	quit(0)

func _check(viewer: Viewer, folder: String, id: String) -> bool:
	var solver = viewer.solver
	if not solver.configure(id, folder):
		return false
	viewer.model = id
	var file := folder.path_join("../replay/" + id + ".bin")
	viewer.bind_model(bytes_to_var(FileAccess.get_file_as_bytes(file)))
	if viewer.skinned == null or viewer.dynamic.is_empty():
		return false
	if (solver.ten_skin != null and solver.ten_skin.generated) != id.begins_with("ten_"):
		return false
	var count: int = viewer.rig.get_bone_count()
	var sample: Dictionary = solver.step(0, 0, true)
	if sample.is_empty():
		return false
	viewer.status = "playing"
	viewer.last_sample = sample
	var before := hash(sample.sim)
	for mode in ["bone", "surface", "bone", "surface", "bone"]:
		viewer.command({"type": "mapping", "value": mode, "show_bones": true})
		viewer.draw_sample(sample)
		if hash(sample.sim) != before or viewer.rig.get_bone_count() != count:
			return false
		if sample.cloth.is_empty() != (mode == "bone"):
			return false
		for dyn in viewer.dynamic:
			if dyn.node.mesh == null or dyn.node.mesh.get_surface_count() == 0:
				return false
			if (dyn.node.skin != null) != (mode == "bone"):
				return false
	return true
