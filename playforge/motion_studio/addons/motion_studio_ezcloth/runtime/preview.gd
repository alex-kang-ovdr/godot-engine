extends "grid.gd"

const Cloth = preload("cloth.gd")
var cloth := Cloth.new()
var rest := PackedVector3Array()
var weights := PackedFloat32Array()
var using_native := false

func _init() -> void:
	place(Vector3.ZERO)
	rest = points
	for i in rest.size():
		weights.append(weight(floorf(float(i) / COLS) / (ROWS - 1)))
	using_native = cloth.configure(rest, Cloth.grid_indices(COLS, ROWS), weights, {
		"gravity": {"z": -350}, "standardStiffness": 0.96, "bendStiffness": 0.32,
		"stretchStiffness": 0.7, "damping": 0.13, "stiffness": 0.06,
		"worldDampingLocation": 0.45, "worldDampingRotation": 0.48,
		"subSteps": 3, "particleRadius": 0.8
	})

static func torso_frame(pose: Dictionary) -> Transform3D:
	var up: Vector3 = (pose.Head - pose.UpperTorso02).normalized()
	var across: Vector3 = pose.get("LeftUpperArm", Vector3.RIGHT) - pose.get("RightUpperArm", Vector3.ZERO)
	var back := across.cross(up).normalized()
	var basis := Basis.IDENTITY
	if not back.is_zero_approx():
		basis = Basis(up.cross(back), up, back)
	return Transform3D(basis, pose.UpperTorso02)

func preview(pose: Dictionary, height: float, dt: float, restart: bool, bone: Callable, mesh: ImmediateMesh) -> String:
	if not using_native:
		super.preview(pose, height, dt, restart, bone, mesh)
		return "    /    ezCloth grid (native build missing)"
	var frame := torso_frame(pose).translated_local(Vector3(0, 0.18, -0.13))
	var targets := frame * rest
	var body := [[pose.LowerTorso, pose.UpperTorso02, 0.10, 0.095],
			[pose.UpperTorso02, pose.Head, 0.095, 0.06]]
	if not cloth.step(targets, frame, body, dt, restart):
		return "    /    ezCloth invalid frame"
	points = cloth.points
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in cloth.triangles:
		mesh.surface_set_color(Color("ffac52").lerp(Color("ed526b"), weights[i]).lightened((i % COLS) * 0.024))
		mesh.surface_add_vertex(points[i])
	mesh.surface_end()
	return "    /    ezCloth Phase P"
