extends SceneTree

# Godot 4 · res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension
const DT := 1.0 / 60.0

func _initialize() -> void:
	if not ClassDB.class_exists("EzClothSolver"):
		GDExtensionManager.load_extension("res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension")
	if not _run():
		push_error("EzCloth example failed")
		quit(1)
		return
	quit(0)

func _run() -> bool:
	var cloth := ClassDB.instantiate("EzClothSolver") as RefCounted
	var mapping := ClassDB.instantiate("EzClothBoneMap") as RefCounted
	var rest := PackedVector3Array([Vector3(-0.05, 0, 0), Vector3(0.05, 0, 0),
			Vector3(-0.05, -0.2, 0), Vector3(0.05, -0.2, 0)])
	var faces := PackedInt32Array([0, 2, 1, 1, 2, 3])
	var weights := PackedFloat32Array([0, 0, 1, 1])
	if not cloth.configure(rest, faces, weights, {"subSteps": 2, "maxTravelCm": 8.0}):
		return false
	var triangle := PackedInt32Array([1, 2, 3])
	var capsules := PackedVector4Array()
	var peak := 0.0
	for frame in 120:
		# Use the freshly sampled animation, never last frame's simulated pose.
		var anim := Transform3D(Basis.IDENTITY, Vector3(0.05 * sin(frame * DT * 6.0), 0, 0))
		var parent := anim
		var targets := parent * rest
		var points: PackedVector3Array = cloth.advance(targets, capsules, parent,
				Vector3(0, -9.8, 4), DT, frame == 0)
		if points.size() != 4 or points[0].distance_to(targets[0]) > 0.00001:
			return false
		var output: Transform3D = mapping.triangle_pose(points, targets, triangle,
				Vector3(0, 0.5, 0.5), parent.basis.get_rotation_quaternion(), deg_to_rad(35.0))
		if not output.is_finite():
			return false
		# The mapped bone is at the midpoint of the lower edge.
		peak = maxf(peak, output.origin.distance_to((targets[2] + targets[3]) * 0.5))
	print("a_particle frames=120 peak_m=", peak)
	return peak > 0.00001
