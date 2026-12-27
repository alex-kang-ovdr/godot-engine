extends RefCounted

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")
const Motion = preload("ten_motion.gd")
const Ribbon = preload("res://addons/motion_studio_ezcloth/runtime/chain.gd")
const ViewerProfile = preload("res://scripts/ezcloth_profiles/viewers.gd")
const CLIPS := [0, 240, 480, 660]
var bones := PackedStringArray()
var rest := PackedVector3Array()
var poses := []
var parts := []
var root := Transform3D.IDENTITY
var previous := -1
var using_links := false
var using_proxy := false
var name: String

static func vectors(flat: Array) -> PackedVector3Array:
	var result := PackedVector3Array()
	for k in range(0, flat.size(), 3):
		result.append(Vector3(flat[k], flat[k+1], flat[k+2]))
	return result

func load_character(path: String, body := true, packed_links := true, use_proxy := false) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or data.get("version") != 1 or data.poses.size() != CLIPS.back():
		return false
	using_links = packed_links and Cloth.available()
	if packed_links and not using_links:
		push_warning("Packed constraints unavailable. Using the generic default configuration.")
	using_proxy = false
	var proxies := {}
	if use_proxy:
		var sidecar := path.get_basename() + ".proxy.json"
		if not using_links or not FileAccess.file_exists(sidecar):
			return false
		var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(sidecar))
		if not info is Dictionary or info.get("version") != 1 or info.get("name") != data.name or not info.get("parts") is Dictionary:
			return false
		if info.has("animationHash") and FileAccess.get_sha256(path) != info.animationHash:
			push_error("TEN animation changed. Rebuild the matching motion inputs.")
			return false
		proxies = info.parts
	bones = PackedStringArray(data.bones)
	rest = vectors(data.rest)
	poses = data.poses
	name = data.name
	previous = -1
	parts.clear()
	for item in data.parts:
		if item.kind == "body" and not body:
			continue
		var part := {
			"name": item.name, "kind": item.kind, "vertices": vectors(item.vertices),
			"joints": PackedInt32Array(item.joints), "weights": PackedFloat32Array(item.weights),
			"indices": PackedInt32Array(item.indices), "alpha": PackedFloat32Array(item.alpha),
			"points": PackedVector3Array(), "targets": PackedVector3Array()
		}
		if item.has("cloth_rig"):
			part.cloth_rig = item.cloth_rig
		if item.has("kp") and item.settings.get("mapToBones", false) and not proxies.has(item.name):
			part.ribbons = []
			part.kp_joints = PackedInt32Array(item.kp.joints)
			part.kp_weights = PackedFloat32Array(item.kp.weights)
			part.settings = item.settings.duplicate(true)
			if using_links and not part.settings.has("constraintProfile"):
				part.settings.packedConstraints = true
			if use_proxy:
				part.settings.subSteps = int(ViewerProfile.TEN_PROXY_OVERRIDES.use_proxy_substeps)
			for chain in item.kp.chains:
				var ribbon := Ribbon.new()
				if not ribbon.configure(chain, part.vertices, part.kp_joints, part.kp_weights, part.settings):
					return false
				part.ribbons.append(ribbon)
		elif part.kind != "body":
			var cloth: Cloth = Cloth.new()
			var settings: Dictionary = item.settings.duplicate(true)
			if using_links and not settings.has("constraintProfile"):
				settings.packedConstraints = true
			settings.travelCm = PackedFloat32Array(item.travelCm)
			if use_proxy:
				if not proxies.has(item.name) or not _bind_proxy(part, cloth, proxies[item.name], settings):
					push_error("Invalid TEN simulation proxy for " + item.name)
					return false
				if proxies[item.name].has("motion"):
					if not cloth.settings.has("constraintProfile") or not proxies[item.name].motion is Dictionary or item.name != item.name.get_file():
						return false
					var motion := Motion.new()
					var input_path: String = path.get_basename() + "." + item.name + ".tenmotion"
					if not motion.configure(input_path, proxies[item.name].motion, cloth.solver,
							part.proxy.vertices.size(), poses.size()):
						return false
					part.motion = motion
				using_proxy = true
			elif item.has("proxy") and using_links:
				if not _bind_proxy(part, cloth, item.proxy, settings):
					push_error("Invalid embedded TEN simulation proxy for " + item.name)
					return false
			elif not cloth.configure(part.vertices, part.indices, part.alpha, settings):
				push_error("Cannot configure section " + part.name)
				return false
			part.cloth = cloth
		parts.append(part)
	return not parts.is_empty()

# Simulate a separate skinned surface, then add its displacements to the
# original render mesh. The ribbon path already has its own control mesh.
func _bind_proxy(part: Dictionary, cloth: Cloth, mesh: Dictionary, settings: Dictionary) -> bool:
	for key in ["vertices", "indices", "joints", "weights", "travelCm", "ids", "influence"]:
		if not mesh.get(key) is Array:
			return false
	if mesh.vertices.size() % 3 or mesh.vertices.size() != mesh.travelCm.size() * 3:
		return false
	var low := vectors(mesh.vertices)
	var travel := PackedFloat32Array(mesh.travelCm)
	var mask := PackedFloat32Array()
	for distance in travel:
		mask.append(1.0 if distance > 0 else 0.0)
	var options := settings.duplicate()
	options.travelCm = travel
	options.subSteps = int(settings.get("subSteps", 1))
	if mesh.has("profile"):
		if not mesh.profile is Dictionary or not mesh.profile.get("gravity") is Array or mesh.profile.gravity.size() != 3:
			return false
		var profile: Dictionary = mesh.profile.duplicate()
		for key in ["links", "tethers", "quads", "normalCm", "motion"]:
			if not profile.get(key) is Array:
				return false
			profile[key] = PackedFloat32Array(profile[key])
		var g: Array = profile.gravity
		var gravity_scale := float(ViewerProfile.TEN_PROXY_OVERRIDES.gravity_to_solver_scale)
		options.gravity = {"x": g[0]*gravity_scale, "y": -g[1]*gravity_scale, "z": g[2]*gravity_scale}
		options.simpleExternalForce = {}
		options.targetFramerate = ViewerProfile.TEN_PROXY_OVERRIDES.targetFramerate
		options.resetAfterTeleport = ViewerProfile.TEN_PROXY_OVERRIDES.resetAfterTeleport
		for key in ViewerProfile.TEN_PROXY_OVERRIDES.profile_float_fields:
			if not profile.get(key) is float and not profile.get(key) is int:
				return false
			options[key] = profile[key]
		options.constraintProfile = profile
		options.sourceMotion = mesh.has("motion")
		options.erase("packedConstraints")
	if not options.has("constraintProfile"):
		options.packedConstraints = true
	if not cloth.configure(low, PackedInt32Array(mesh.indices), mask, options):
		return false
	if not cloth.solver.has_method("bind_render") or not cloth.solver.bind_render(
			PackedInt32Array(mesh.ids), PackedFloat32Array(mesh.influence), settings.travelCm):
		return false
	part.proxy = {
		"vertices": low, "indices": PackedInt32Array(mesh.indices),
		"weights": PackedFloat32Array(mesh.weights), "joints": PackedInt32Array(mesh.joints),
		"alpha": mask, "travelCm": travel,
		"ids": PackedInt32Array(mesh.ids), "influence": PackedFloat32Array(mesh.influence),
		"travel": settings.travelCm,
	}
	return true

# Reconstruct solver history on a seek. Skipping rigid pieces during warm-up
# does not change the animated bones or any collision shape.
func seek(index: int) -> bool:
	if index < 0 or index >= poses.size():
		return false
	var start := 0
	for boundary in CLIPS:
		if boundary <= index:
			start = boundary
	if previous >= start and previous < index:
		start = previous + 1
	for i in range(start, index):
		if not sample(i, false, true):
			return false
	return sample(index)

func sample(index: int, reset := false, skip_body := false) -> bool:
	if index < 0 or index >= poses.size():
		return false
	var row: Array = poses[index]
	var skin: Array[Transform3D] = []
	var world := {}
	for i in bones.size():
		var k := i * 7
		var q := Quaternion(row[k+3], row[k+4], row[k+5], row[k+6]).normalized()
		var xf := Transform3D(Basis(q), Vector3(row[k], row[k+1], row[k+2]))
		skin.append(xf)
		world[bones[i]] = Transform3D(xf.basis, xf * rest[i])
	root = world.LowerTorso
	reset = reset or previous + 1 != index or index in CLIPS
	for part in parts:
		if skip_body and part.kind == "body":
			continue
		var targets := Binding.skin(part.vertices, part.joints, part.weights, skin)
		if targets.is_empty():
			return false
		part.targets = targets
		if part.has("motion"):
			if not part.motion.sample(part, index, reset):
				return false
		elif part.has("ribbons"):
			var palette := skin.duplicate()
			var shapes := Binding.colliders(part.settings, world)
			for ribbon in part.ribbons:
				palette.resize(palette.size() + ribbon.ids.size())
			for ribbon in part.ribbons:
				if not ribbon.apply(skin[bones.find("Head")], palette, shapes, reset):
					return false
			part.points = Binding.skin(part.vertices, part.kp_joints, part.kp_weights, palette)
			if part.points.is_empty():
				return false
		elif part.has("cloth"):
			var cloth: Cloth = part.cloth
			var shapes := Binding.colliders(cloth.settings, world)
			var goals := targets
			if part.has("proxy"):
				var mesh: Dictionary = part.proxy
				goals = cloth.solver.skin_proxy(mesh.vertices, mesh.joints, mesh.weights, skin)
				if cloth.settings.has("constraintProfile") and shapes.size() == cloth.settings.limits.size():
					# Retargeted capsules rotate with their driving bones. Preserve
					# that rotation even for spheres or a twist around the axis.
					var current: Array[Transform3D] = []
					var pairs: Array[Transform3D] = []
					for k in shapes.size():
						var bone: Transform3D = world.get(cloth.settings.limits[k].drivingBone, Transform3D.IDENTITY)
						var center: Vector3 = (shapes[k][0] + shapes[k][1]) * 0.5
						current.append(Transform3D(bone.basis, center))
						if not reset and mesh.has("frames") and mesh.frames.size() == shapes.size():
							pairs.append(mesh.frames[k])
							pairs.append(current[k])
					mesh.frames = current
					if not cloth.solver.set_collider_frames(pairs):
						return false
			if not cloth.step(goals, root, shapes, 1.0 / 60.0, reset):
				return false
			part.points = cloth.solver.transfer(targets) if part.has("proxy") else cloth.points
			if part.points.size() != targets.size():
				return false
		else:
			part.points = targets
	previous = index
	return true
