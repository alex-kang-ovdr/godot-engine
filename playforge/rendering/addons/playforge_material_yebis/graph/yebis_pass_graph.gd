@tool
class_name YebisPassGraph
extends RefCounted

## Lightweight Render-Graph validator and scheduler for PlayForgeYebis (G04 contract compliant).

var _descriptors: Array[YebisPassDescriptor] = []
var _last_errors: PackedStringArray = PackedStringArray()
var _last_schedule: Array[StringName] = []


func clear() -> void:
	_descriptors.clear()
	_last_errors.clear()
	_last_schedule.clear()


func add_pass(desc: YebisPassDescriptor) -> void:
	if desc != null:
		_descriptors.append(desc)


func get_last_errors() -> PackedStringArray:
	return _last_errors


func get_last_schedule() -> Array[StringName]:
	return _last_schedule


func compile(external_inputs: PackedStringArray = PackedStringArray(["scene_color", "scene_depth", "scene_velocity", "lut_strip"])) -> bool:
	_last_errors.clear()
	_last_schedule.clear()

	var seen_ids := {}
	var active: Array[YebisPassDescriptor] = []
	for d in _descriptors:
		if d.pass_id == &"":
			_last_errors.append("Pass descriptor has empty pass_id.")
			continue
		if seen_ids.has(d.pass_id):
			_last_errors.append("Duplicate pass_id: %s" % String(d.pass_id))
			continue
		seen_ids[d.pass_id] = true
		if d.enabled:
			active.append(d)

	# Track producer of each written resource; allow multi-pass ping-pong via explicit order,
	# while rejecting undeclared inputs or simultaneous read/write hazard within the same pass.
	var available := {}
	for res_name in external_inputs:
		available[res_name] = &"__external__"

	var adjacency := {}
	var in_degree := {}
	for d in active:
		adjacency[d.pass_id] = []
		in_degree[d.pass_id] = 0

	for d in active:
		for r in d.reads:
			if d.writes.has(r):
				_last_errors.append("Pass '%s' declares read/write hazard on '%s'." % [String(d.pass_id), r])
			elif not available.has(r):
				_last_errors.append("Pass '%s' reads undeclared resource '%s'." % [String(d.pass_id), r])
			else:
				var producer: StringName = available[r]
				if producer != &"__external__" and producer != d.pass_id:
					if not adjacency[producer].has(d.pass_id):
						adjacency[producer].append(d.pass_id)
						in_degree[d.pass_id] += 1
		for w in d.writes:
			available[w] = d.pass_id

	# Kahn's topological sort for cycle detection.
	var queue: Array[StringName] = []
	for d in active:
		if in_degree[d.pass_id] == 0:
			queue.append(d.pass_id)

	while not queue.is_empty():
		var curr: StringName = queue.pop_front()
		_last_schedule.append(curr)
		for nxt in adjacency[curr]:
			in_degree[nxt] -= 1
			if in_degree[nxt] == 0:
				queue.append(nxt)

	if _last_schedule.size() != active.size():
		_last_errors.append("Cycle detected in YebisPassGraph (%d/%d scheduled)." % [_last_schedule.size(), active.size()])

	return _last_errors.is_empty()


static func build_standard_graph(profile: YebisProfile, is_mobile: bool) -> YebisPassGraph:
	var g := YebisPassGraph.new()
	profile.ensure_subresources()
	var current_color := "scene_color"

	if profile.motion_lens.motion_blur_enabled:
		var mb_reads := PackedStringArray([current_color, "scene_depth"])
		if not is_mobile:
			mb_reads.append("scene_velocity")
		g.add_pass(YebisPassDescriptor.new(
			&"yebis_motion_blur",
			mb_reads,
			PackedStringArray(["work_a"]),
			1.0,
			YebisPassDescriptor.HistoryPolicy.RESET_ON_CAMERA_CUT,
			true
		))
		current_color = "work_a"

	if profile.dof.enabled:
		g.add_pass(YebisPassDescriptor.new(
			&"yebis_bokeh_coc",
			PackedStringArray([current_color, "scene_depth"]),
			PackedStringArray(["coc_tex"]),
			1.0,
			YebisPassDescriptor.HistoryPolicy.NONE,
			true
		))
		var dof_out := "work_b" if current_color == "work_a" else "work_a"
		g.add_pass(YebisPassDescriptor.new(
			&"yebis_bokeh_gather",
			PackedStringArray([current_color, "coc_tex"]),
			PackedStringArray([dof_out]),
			1.0 if not is_mobile else 0.5,
			YebisPassDescriptor.HistoryPolicy.NONE,
			true
		))
		current_color = dof_out

	if profile.exposure.auto_exposure_enabled or profile.local_exposure.enabled:
		g.add_pass(YebisPassDescriptor.new(
			&"yebis_histogram_ae",
			PackedStringArray([current_color]),
			PackedStringArray(["exposure_ssbo", "local_luma"]),
			0.25,
			YebisPassDescriptor.HistoryPolicy.RESET_ON_CAMERA_CUT,
			true
		))

	if profile.glare.enabled:
		g.add_pass(YebisPassDescriptor.new(
			&"yebis_glare_pipeline",
			PackedStringArray([current_color]),
			PackedStringArray(["glare_accum"]),
			0.5,
			YebisPassDescriptor.HistoryPolicy.NONE,
			true
		))

	var final_reads := PackedStringArray([current_color, "lut_strip"])
	if profile.exposure.auto_exposure_enabled or profile.local_exposure.enabled:
		final_reads.append("exposure_ssbo")
		final_reads.append("local_luma")
	if profile.glare.enabled:
		final_reads.append("glare_accum")

	g.add_pass(YebisPassDescriptor.new(
		&"yebis_final_composite",
		final_reads,
		PackedStringArray(["scene_color_out"]),
		1.0,
		YebisPassDescriptor.HistoryPolicy.NONE,
		true
	))
	return g
