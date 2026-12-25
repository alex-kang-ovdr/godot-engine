extends SceneTree

# Run headless with -- <live input folder> [rounds] [frames per clip] [actor ...].
# Only the CPU work through draw_sample is timed. Excludes GPU and frame pacing.
const Viewer = preload("res://demo/web_debug/live.gd")
const DEFAULT_IDS := [
	"ten_01", "ten_02", "ten_03", "ten_05", "ten_06", "ten_07",
	"ten_09", "ten_10", "ten_12", "ten_13", "ten_14", "ten_16",
	"toon_ellen", "toon_firefly", "toon_hayakawa", "countess_shogun", "sparrow_rogue"]
const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")
var failed := false

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or (args.size() > 1 and int(args[1]) < 1) or (args.size() > 2 and int(args[2]) < 2):
		quit(1)
		return
	var ids := args.slice(3) if args.size() > 3 else PackedStringArray(DEFAULT_IDS)
	for id in ids:
		if not _compare(id, args[0], int(args[1]) if args.size() > 1 else 2, int(args[2]) if args.size() > 2 else 240):
			push_error("Mapping comparison failed: " + id)
			failed = true
	quit(1 if failed else 0)

func _stats(values: Array) -> Array:
	values.sort()
	return [values[values.size() >> 1], values[ceili(values.size() * 0.95) - 1]]

func _compare(id: String, folder: String, rounds: int, frames: int) -> bool:
	var view := Viewer.new()
	root.add_child(view)
	view.set_process(false)
	view.model = id
	var ok := _measure(view, id, folder, rounds, frames)
	view.free()
	return ok

func _measure(view: Viewer, id: String, folder: String, rounds: int, frames: int) -> bool:
	var solver := view.solver
	if not solver.configure(id, folder) or solver.bone_count == 0:
		return false
	var header: Dictionary = bytes_to_var(FileAccess.get_file_as_bytes(folder.path_join("../replay/" + id + ".bin")))
	view.bind_model(header)
	if not view.skinned:
		return false
	var results := [[[], [], []], [[], [], []]]
	var hashes := {}
	var lengths := Viewer.Live.lengths(solver.model)
	var max_error := 0.0
	var sum_sq := 0.0
	var count := 0
	var surfaces := {}
	for run in range(-1, rounds):
		for mode in [0, 1] if run % 2 == 0 else [1, 0]:
			solver.bone_mode = mode == 1
			for clip in mini(3, lengths.size()):
				for frame in mini(frames if run >= 0 else 16, lengths[clip]):
					var start := Time.get_ticks_usec()
					var sample := solver.step(clip, frame, frame == 0)
					var step_end := Time.get_ticks_usec()
					if sample.is_empty() or sample.cloth.is_empty() != solver.bone_mode:
						return false
					view.draw_sample(sample)
					var end := Time.get_ticks_usec()
					if run < 0:
						continue
					var key := Vector2i(clip, frame)
					var h := hash(sample.sim)
					if hashes.get(key, h) != h:
						push_error("Particle mismatch %s %s" % [id, key])
						return false
					hashes[key] = h
					if run == 0 and frame % 15 == 0 and solver.ten_skin != null:
						if not solver.bone_mode:
							surfaces[key] = hash(sample.cloth)
						else:
							var bones: Array = sample.skin
							for part in solver.model.parts:
								if part.has("proxy") and not part.targets.is_empty():
									return false
							solver.bone_mode = false
							solver.map_sample(sample)
							if hash(sample.cloth) != surfaces[key]:
								push_error("Surface restore mismatch %s %s" % [id, key])
								return false
							solver.bone_mode = true
							solver.map_sample(sample)
							if sample.skin != bones or hash(sample.sim) != h:
								return false
							solver.bone_mode = false
							solver.map_sample(sample)
							for i in view.dynamic.size():
								var dyn: Dictionary = view.dynamic[i]
								var pts := Binding.skin(dyn.rest_vertices, dyn.skin_bones, dyn.skin_weights, bones)
								if pts.is_empty():
									return false
								for v in pts.size():
									var vi: int = v if dyn.render_map.is_empty() else dyn.render_map[v]
									var err := pts[v].distance_to(sample.cloth[i][vi]) * 1000
									if not is_finite(err):
										return false
									max_error = maxf(max_error, err)
									sum_sq += err * err
									count += 1
							solver.bone_mode = true
					if frame == 0:
						continue
					results[mode][0].append(step_end - start)
					results[mode][1].append(end - step_end)
					results[mode][2].append(end - start)
	if count:
		if solver.ten_skin.generated and max_error > 1.0:
			push_error("Generated mapping exceeds 1 mm: " + id)
			return false
		print("GEOMETRY ", id, " n=", count, " rms_mm=", sqrt(sum_sq / count), " max_mm=", max_error)
	for mode in 2:
		print("BENCH ", id, " bones=",solver.bone_count, " mode=",mode," n=",results[mode][2].size()," step_us=",_stats(results[mode][0])," draw_us=",_stats(results[mode][1])," total_us=",_stats(results[mode][2]))
	return true
