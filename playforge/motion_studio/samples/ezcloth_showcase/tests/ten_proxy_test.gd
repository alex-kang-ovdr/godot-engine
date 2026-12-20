extends SceneTree

const Ten = preload("../runtime/ten.gd")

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
			if part.cloth.settings.has("tenProfile"):
				var profile: Dictionary = part.cloth.settings.tenProfile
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
			if frame == 497:
				reference.append(part.points)
			var peak := 0.0
			for i in part.points.size():
				var d: float = part.points[i].distance_to(part.targets[i])
				if not is_finite(d) or d > limits[i]*0.01 + 0.00001:
					return false
				if (frame in Ten.CLIPS or not limits[i]) and d > 0.00001:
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
	if not model.seek(497):
		return false
	for part in model.parts:
		if not part.has("proxy"):
			continue
		if part.points != reference.pop_front() or moving.get(part.name, 0) < 500:
			return false
		var solver: RefCounted = part.cloth.solver
		if solver.read_ns() <= 0 or solver.read_transfer_ns() <= 0 or solver.read_skin_ns() <= 0:
			return false
		if solver.read_ns() != 0 or solver.read_transfer_ns() != 0 or solver.read_skin_ns() != 0:
			return false
		print("PASS ", part.name, " proxy ", part.cloth.points.size(), " -> ", part.points.size(),
				" vertices, moving frames ", moving[part.name])
	return true
