extends RefCounted

const Cloth = preload("cloth.gd")
const Binding = preload("binding.gd")
const Ribbon = preload("chain.gd")
const CLIPS := [0, 240, 480, 660]
var bones := PackedStringArray()
var rest := PackedVector3Array()
var poses := []
var parts := []
var root := Transform3D.IDENTITY
var previous := -1
var name: String

static func vectors(flat: Array) -> PackedVector3Array:
	var result := PackedVector3Array()
	for k in range(0, flat.size(), 3):
		result.append(Vector3(flat[k], flat[k+1], flat[k+2]))
	return result

func load_character(path: String, body := true) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or data.get("version") != 1 or data.poses.size() != CLIPS.back():
		return false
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
		if item.has("kp") and item.settings.get("mapToBones", false):
			part.ribbons = []
			part.kp_joints = PackedInt32Array(item.kp.joints)
			part.kp_weights = PackedFloat32Array(item.kp.weights)
			part.settings = item.settings
			for chain in item.kp.chains:
				var ribbon := Ribbon.new()
				if not ribbon.configure(chain, part.vertices, part.kp_joints, part.kp_weights, item.settings):
					return false
				part.ribbons.append(ribbon)
		elif part.kind != "body":
			var cloth := Cloth.new()
			var settings: Dictionary = item.settings
			settings.travelCm = PackedFloat32Array(item.travelCm)
			if not cloth.configure(part.vertices, part.indices, part.alpha, settings):
				push_error("Cannot configure section " + part.name)
				return false
			part.cloth = cloth
		parts.append(part)
	return not parts.is_empty()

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
		if part.has("ribbons"):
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
			if not cloth.step(targets, root, shapes, 1.0 / 60.0, reset):
				return false
			part.points = cloth.points
		else:
			part.points = targets
	previous = index
	return true
