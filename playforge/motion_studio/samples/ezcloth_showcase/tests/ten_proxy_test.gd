extends SceneTree

const Ten = preload("res://scripts/ten.gd")

func _initialize() -> void:
	for id in ["02", "03"]:
		if not _exercise(id):
			quit(1)
			return
	quit()

func _exercise(id: String) -> bool:
	var model := Ten.new()
	if not model.load_character("res://local/ten_" + id + ".json", false, true, true):
		return false
	if not model.using_proxy or not model.using_links:
		return false
	var reference := []
	var moving := {}
	var starts := {}
	for frame in 660:
		if not model.sample(frame):
			return false
		for part in model.parts:
			if not part.has("proxy"):
				if id != "02" or not part.has("ribbons"):
					return false
				continue
			if part.cloth.settings.subSteps != 1:
				return false
			if part.cloth.settings.has("constraintProfile"):
				var profile: Dictionary = part.cloth.settings.constraintProfile
				if profile.tethers.is_empty() or profile.quads.is_empty() or profile.normalCm.size() != part.cloth.points.size():
					return false
				if frame == 0 and part.cloth.solver.set_reference_normals(PackedVector3Array()):
					return false
				if frame == 0 and part.cloth.solver.set_collider_frames([Transform3D.IDENTITY]):
					return false
			var proxy: Dictionary = part.proxy
			var s: RefCounted = part.cloth.solver
			var limits: PackedFloat32Array = proxy.travel
			if part.points.size() != part.vertices.size() or part.cloth.points.size() >= part.points.size():
				return false
			if part.has("motion") and frame in Ten.CLIPS:
				starts[part.name + str(frame)] = part.points
			# Havok 2015.1 displacement relative to the animated skin (metres).
			# A missed glancing contact at 265 affects a neighbouring vertex
			# at 266. Also guard the later sphere-to-leg handoff.
			if part.has("motion") and part.name == "F_CL_Z2" and frame in [266, 389]:
				var index := 254 if frame == 266 else 212
				var expected := Vector3(0.013559, 0.076634, -0.067396) if frame == 266 else Vector3(-0.001226, 0.008236, -0.179552)
				var displacement: Vector3 = part.points[index] - part.targets[index]
				var error_mm := displacement.distance_to(expected) * 1000.0
				var detail := "frame %d, vertex %d (%.3f mm)" % [frame, index, error_mm]
				if error_mm > 10.0:
					push_error("TEN_02 skirt contact regression at " + detail)
					return false
				print("PASS TEN_02 skirt contact at ", detail)
			if frame == 497:
				reference.append(part.points)
			var peak := 0.0
			for i in part.points.size():
				var d: float = part.points[i].distance_to(part.targets[i])
				if not is_finite(d):
					return false
				if part.has("motion"):
					# The original data constrains the simulation mesh. Head
					# triangles can extend past the retargeted display bounds.
					if d > 0.6 or (part.kind != "hair" and not limits[i] and d > 0.00001):
						return false
				elif d > limits[i]*0.01 + 0.00001:
					return false
				elif (frame in Ten.CLIPS or not limits[i]) and d > 0.00001:
					return false
				peak = maxf(peak, d)
			if peak > 0.0001:
				moving[part.name] = moving.get(part.name, 0) + 1
			if frame == 0:
				if not s.transfer(PackedVector3Array()).is_empty():
					return false
				if s.bind_render(PackedInt32Array([-1]), PackedFloat32Array([1]), PackedFloat32Array([1])):
					return false
				if s.bind_render(PackedInt32Array([0]), PackedFloat32Array([0.5]), PackedFloat32Array([1])):
					return false
	for start in [480, 240, 0]:
		if not model.sample(start, true):
			return false
		for part in model.parts:
			if part.has("motion") and part.points != starts[part.name + str(start)]:
				return false
	if not model.seek(497):
		return false
	for part in model.parts:
		if not part.has("proxy"):
			continue
		if part.points != reference.pop_front() or moving.get(part.name, 0) < 500:
			return false
		var solver: RefCounted = part.cloth.solver
		var skin_ns: int = solver.read_skin_ns()
		if solver.read_ns() <= 0 or solver.read_transfer_ns() <= 0 or (skin_ns == 0) != part.has("motion"):
			return false
		if solver.read_ns() != 0 or solver.read_transfer_ns() != 0 or solver.read_skin_ns() != 0:
			return false
		print("PASS ", part.name, " proxy ", part.cloth.points.size(), " -> ", part.points.size(),
				" vertices, moving frames ", moving[part.name])
	return true
