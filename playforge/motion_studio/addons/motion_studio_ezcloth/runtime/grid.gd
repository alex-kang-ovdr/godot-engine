extends RefCounted

# Reference mesh for the pin weight preview. Solver state belongs to each player.
const ROWS := 9
const COLS := 7
const SPACING := 0.065
var points := PackedVector3Array()

static func weight(t: float) -> float:
	return clampf(t / 0.30, 0.0, 1.0)

func place(anchor: Vector3) -> void:
	points.resize(ROWS * COLS)
	for i in points.size():
		points[i] = anchor + Vector3(i % COLS - (COLS - 1) * 0.5, -floorf(float(i) / COLS), 0) * SPACING

func preview(pose: Dictionary, _height: float, _dt: float, _restart: bool, _bone: Callable, mesh: ImmediateMesh) -> String:
	place(pose.UpperTorso02 + Vector3(0, 0.18, -0.11))
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for y in ROWS - 1:
		for x in COLS - 1:
			var k := y * COLS + x
			for i in [k, k+1, k+COLS, k+1, k+COLS+1, k+COLS]:
				var w := weight(floorf(float(i) / COLS) / (ROWS - 1))
				mesh.surface_set_color(Color(w, w, w))
				mesh.surface_add_vertex(points[i])
	mesh.surface_end()
	return ""
