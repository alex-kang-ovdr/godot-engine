extends RefCounted

# Browser and desktop share the same GDExtension, topology and input motion.
const Paragon = preload("../../runtime/paragon_ten.gd")
const Ten = preload("../../runtime/ten.gd")
const CLIPS := ["oda_female_run", "oda_kick", "oda_female_jump"]
const DT := 1.0/60.0

var model: RefCounted
var wind := Vector3.ZERO
var gravity_scale := 1.0
var _gravity: Array[Vector3] = []

func configure(id: String, folder: String) -> bool:
	var path := folder.path_join(id + ".json")
	_gravity.clear()
	if id.begins_with("ten_"):
		var ten := Ten.new()
		if not ten.load_character(path, false, true, true):
			return false
		for part in ten.parts:
			if not part.has("motion"):
				return false
			var g: Array = part.cloth.settings.tenProfile.gravity
			_gravity.append(Vector3(g[0], g[1], g[2]))
		model = ten
	else:
		var actor := Paragon.new()
		if not actor.load_character(path, folder.path_join("oda.json")):
			return false
		_gravity.append(actor.cloak_cloth.acceleration)
		for ch in actor.strap_chains:
			_gravity.append(ch.cloth.acceleration)
		model = actor
	return true

func step(clip: int, frame: int, reset: bool) -> Dictionary:
	if model is Paragon:
		model.cloak_cloth.acceleration = _gravity[0] * gravity_scale + wind
		for i in model.strap_chains.size():
			model.strap_chains[i].cloth.acceleration = _gravity[i+1] * gravity_scale + wind
		return paragon_frame(model, CLIPS[clip], frame, reset)
	if model is Ten:
		# TEN source clips use Z-up. The rendered avatar and controls use Y-up.
		var force := Vector3(wind.x, -wind.z, wind.y)
		for i in model.parts.size():
			var g := _gravity[i] * gravity_scale + force
			model.parts[i].cloth.settings.tenProfile.gravity = [g.x, g.y, g.z]
		return ten_frame(model, Ten.CLIPS[clip]+frame, reset)
	return {}

static func paragon_frame(model: Paragon, clip: String, f: int, reset: bool) -> Dictionary:
	if not model.step(clip, f*DT, DT, reset, true, Paragon.MODE_SURFACE):
		return {}
	return {
		"skin": model.skin_xforms.duplicate(), "cloth": [model.cloak_points],
		"sim": model.sim_points, "us": (model.main_ns + model.rails_ns)*0.001 if not reset else 0.0,
	}

static func ten_frame(model: Ten, f: int, reset: bool) -> Dictionary:
	if not model.sample(f, reset, true):
		return {}
	var row: Array = model.poses[f]
	var skin: Array[Transform3D] = []
	for k in range(0, row.size(), 7):
		var q := Quaternion(row[k+3], row[k+4], row[k+5], row[k+6]).normalized()
		skin.append(Transform3D(Basis(q), Vector3(row[k], row[k+1], row[k+2])))
	var sim := PackedVector3Array()
	var cloth := []
	var ns := 0
	for part in model.parts:
		if part.kind == "body":
			continue
		ns += part.cloth.solver.read_ns()
		cloth.append(part.points)
		# The source clips use Z-up. Apply just the displacement, as in
		# transfer_clip(), to the Y-up skinned proxy in display coordinates.
		var p: Dictionary = part.proxy
		var world: PackedVector3Array = part.cloth.solver.skin_proxy(p.vertices, p.joints, p.weights, skin)
		if world.size() != part.cloth.points.size():
			return {}
		var motion = part.motion
		motion.stream.seek(f*motion.stride)
		var goals: PackedVector3Array = motion.stream.get_data(world.size()*12)[1].to_vector3_array()
		for i in world.size():
			var d: Vector3 = part.cloth.points[i] - goals[i]
			world[i] += Vector3(d.x, d.z, -d.y)
		sim.append_array(world)
	return {"skin": skin, "cloth": cloth, "sim": sim, "us": 0.0 if reset else ns*0.001}
