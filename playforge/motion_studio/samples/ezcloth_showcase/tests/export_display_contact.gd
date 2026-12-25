extends SceneTree

# Offline only. Read the same pose once and compare both outputs without a second step.
const Live = preload("res://demo/web_debug/live_solver.gd")
const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")
const SECTIONS := {
	"countess_default": "M00_Head_shoulders",
	"countess_shogun": "M01_lowerbody",
}

var _contact_mode := ""

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[-1] in ["--local", "--swept", "--both"]:
		_contact_mode = args[-1]
		args.remove_at(args.size() - 1)
	if (args.size() < 2 or args.size() > 4 or (args.size() == 4 and args[3] != "--stress")
			or not args[1].is_absolute_path() or FileAccess.file_exists(args[1])):
		push_error("Expected live folder, new absolute output file, [frames] [--stress] [--local|--swept|--both]")
		quit(1)
		return
	var count := int(args[2]) if args.size() > 2 else 45
	if count < 1:
		push_error("Expected a positive frame count")
		quit(1)
		return
	var file := FileAccess.open(args[1], FileAccess.WRITE)
	if not file:
		push_error("Cannot open contact output")
		quit(1)
		return
	file.store_line("EZCONTACT1")
	for id in SECTIONS:
		for clip in 3:
			if not _write_clip(file, args[0], id, clip, count, args.size() == 4):
				push_error("Invalid contact sample %s clip=%d" % [id, clip])
				quit(1)
				return
	file.store_line("END")
	file.close()
	print("PASS contact export")
	quit(0)

func _write_clip(file: FileAccess, folder: String, id: String, clip: int, count: int, stress: bool) -> bool:
	var solver := Live.new()
	if not solver.configure(id, folder) or not solver.model.has_cloth_render:
		return false
	if not solver.set_patch_contact(_contact_mode in ["--local", "--both"], _contact_mode in ["--swept", "--both"]):
		return false
	var actor = solver.model
	var body: Dictionary = {}
	for section in actor.sections:
		if section.name == SECTIONS[id]:
			body = section
	if body.is_empty() or not body.visibleByDefault or count > Live.lengths(actor)[clip]:
		return false
	var cloth: Dictionary = actor.cloak_section
	var verts: PackedVector3Array = cloth.vertices
	var active := PackedByteArray()
	for i in verts.size():
		var free := false
		for j in 3:
			var src: int = actor.map_src_idx[3*i+j]
			if actor.sim_travel_cm[src] > 0.0 and actor.map_bary_dist[4*i+j] > 0.0:
				free = true
		active.append(1 if free else 0)
	var meta := {"id":id, "clip":clip, "motion":Live.motion_keys(actor)[clip], "frames":count,
		"body":body.name, "cloth":cloth.name, "nb":body.vertices.size(), "nc":verts.size(),
		"ib":body.indices.size(), "ic":cloth.indices.size(), "ns":actor.sim_rest.size(), "stress":stress}
	file.store_line(JSON.stringify(meta))
	file.store_buffer(body.indices.to_byte_array())
	file.store_buffer(cloth.indices.to_byte_array())
	file.store_buffer(active)
	for f in count:
		if stress:
			# Turn 90 degrees, release the crosswind, then settle after a short jump.
			solver.wind = Vector3(12.0, 1.5, -4.0) if f >= 8 and f < 34 else Vector3.ZERO
			var yaw := smoothstep(5.0, 30.0, float(f)) * PI * 0.5
			var t := clampf((f - 12.0) / 30.0, 0.0, 1.0)
			solver.set_stage_transform(yaw, 0.8 * t * (1.0 - t))
		solver.bone_mode = false
		var sample := solver.step(clip, f, f == 0)
		if sample.is_empty() or sample.cloth.size() != 1:
			return false
		var surface: PackedVector3Array = sample.cloth[0]
		var original := Binding.skin(verts, cloth.bones, cloth.weights, sample.skin)
		var skin := Binding.skin(body.vertices, body.bones, body.weights, sample.skin)
		solver.bone_mode = true
		solver.map_sample(sample)
		var mapped := Binding.skin(verts, solver.bone_indices, solver.bone_weights, sample.skin)
		if (skin.size() != meta.nb or surface.size() != meta.nc or original.size() != meta.nc
				or mapped.size() != meta.nc or sample.sim.size() != meta.ns):
			return false
		for points in [skin, original, surface, mapped, sample.sim]:
			file.store_buffer(points.to_byte_array())
	print("CONTACT ", id, " ", meta.motion, " frames=", count)
	return file.get_error() == OK
