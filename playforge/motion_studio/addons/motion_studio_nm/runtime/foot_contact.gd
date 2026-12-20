extends RefCounted

func preview(pose: Dictionary, height: float, _dt: float, restart: bool, bone: Callable, _mesh: ImmediateMesh) -> String:
	if restart: grounded.clear()
	update(pose, height)
	var result := ""
	for foot in grounded:
		var point: Vector3 = pose[foot] - Vector3.UP * height
		bone.call(pose[foot], point, 0.035, Color("68edb9") if grounded[foot] else Color("ffbd67"))
		result += "    /    %s %s" % [foot, "contact" if grounded[foot] else "air"]
	return result

# Preview on a flat plane. Enter/exit hysteresis avoids flicker at the threshold.
var grounded := {}

func update(pose: Dictionary, ankle_height: float, ground_y := 0.0) -> Dictionary:
	for foot in ["LeftFoot", "RightFoot"]:
		var gap: float = pose[foot].y - ankle_height - ground_y
		grounded[foot] = gap <= (0.04 if grounded.get(foot, false) else 0.02)
	return grounded
