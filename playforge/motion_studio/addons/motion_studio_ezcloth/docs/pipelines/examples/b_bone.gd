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
	var bones := ClassDB.instantiate("EzClothBoneSolver") as RefCounted
	if not bones.configure(PackedInt32Array([-1]), PackedVector3Array([Vector3.DOWN * 0.2]),
			{"targetFramerate": 60, "angularLimit": 25.0, "stiffness": 0.08, "damping": 0.18}):
		return false
	var peak := 0.0
	for frame in 120:
		# Use the freshly sampled animation, never last frame's simulated pose.
		var anim := Transform3D(Basis.IDENTITY, Vector3(0.05 * sin(frame * DT * 6.0), 0, 0))
		var pose: Array = bones.advance([anim], Vector3(0, 0, 3), DT, frame == 0)
		if pose.size() != 1:
			return false
		var parent: Transform3D = pose[0]
		if not parent.is_finite() or not parent.origin.is_equal_approx(anim.origin):
			return false
		var swing := parent.basis.get_rotation_quaternion().get_angle()
		if swing > deg_to_rad(25.01):
			return false
		peak = maxf(peak, swing)
	print("b_bone frames=120 peak_rad=", peak)
	return peak > 0.00001
