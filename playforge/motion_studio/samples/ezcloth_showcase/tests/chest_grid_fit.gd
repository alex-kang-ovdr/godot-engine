extends SceneTree

const Lab = preload("res://demo/cutting_lab.tscn")
const Dynamics = preload("res://scripts/chest_dynamics.gd")
const SPACING_LIMIT := 0.040
const ROW_RATIO_LIMIT := 2.1
const EPSILON := 0.000001
const CENTER_DRIFT_LIMIT := 0.00001
const LOD_ROWS := [[0, 1, 2, 3, 4, 5, 6, 7], [0, 1, 2, 4, 6, 7], [0, 2, 4, 7]]
const LOD_COLS := [[0, 1, 2, 3, 4, 5, 6], [0, 2, 3, 4, 6], [0, 3, 6]]

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var lab: Node = Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	var failed := false
	for role in ["eve", "tachy"]:
		if lab.role != role:
			lab.load_actor(role)
		# Exercise the topology after E/D mode changes at every supported LOD.
		for lod in [0, 1, 2]:
			for mode in ["E", "D"]:
				if mode == "E" and not lab.ChestProfiler.MODES.has(mode): continue
				if not lab.set_chest_mode(mode) or not lab.set_lod_level(lod):
					push_error("Could not build %s mode %s LOD%d chest grid" % [role, mode, lod])
					failed = true
					continue
				var d: Dynamics = lab.dynamics
				var expected_rows: int = [8, 6, 4][lod]
				var expected_columns: int = [14, 10, 6][lod] if role == "tachy" else [7, 5, 3][lod]
				var expected_half_count: int = 2 * (expected_columns + expected_rows) - 4
				if d.rows != expected_rows or d.columns != expected_columns or d.rest.size() != expected_rows * expected_columns or d.surface_rest.size() != expected_rows * expected_columns * 2:
					push_error("%s %s LOD%d expected %dx%d per half, got %dx%d (%d points)" % [role, mode, lod, expected_rows, expected_columns, d.rows, d.columns, d.surface_rest.size()])
					failed = true
					continue
				if lod == 0:
					var after: Dictionary = _measure_grid(d.surface_rest, d.columns)
					print("CHEST_GRID ", role, " mirrored_points=", d.surface_rest.size(), " ", JSON.stringify(after))
					for row in range(1, 7):
						var max_spacing_m: float = after["max_spacing_m"][row]
						var ratio: float = after["ratio"][row]
						if max_spacing_m >= SPACING_LIMIT:
							push_error("%s row %d horizontal spacing %.2f mm reaches 40 mm" % [role, row, max_spacing_m * 1000.0])
							failed = true
						if ratio >= (1.15 if role == "tachy" else ROW_RATIO_LIMIT):
							push_error("%s row %d spacing ratio %.3f reaches 2.1" % [role, row, ratio])
							failed = true
				if d.surface_pins.size() != expected_half_count or d._centre_rest.size() != d.rows:
					push_error("%s %s LOD%d perimeter pins=%d expected=%d center pin rows=%d expected=%d" % [role, mode, lod, d.surface_pins.size(), expected_half_count, d._centre_rest.size(), d.rows])
					failed = true
				var pin_set: Dictionary = {}
				for pin_id in d.surface_pins:
					pin_set[pin_id] = true
				for row in range(d.rows):
					var center_id: int = row * d.columns
					if not pin_set.has(center_id) or d.surface_weights[center_id] != 0.0 or absf(d._centre_rest[row].x) > EPSILON:
						push_error("%s %s LOD%d invalid center pin row %d" % [role, mode, lod, row])
						failed = true
				if expected_half_count != ([40, 28, 16][lod] if role == "tachy" else [26, 18, 10][lod]):
					push_error("%s LOD%d unique pin total per half=%d expected=%d" % [role, lod, expected_half_count, ([40, 28, 16][lod] if role == "tachy" else [26, 18, 10][lod])])
					failed = true
				for row in d.rows:
					for col in d.columns:
						var index: int = row * d.columns + col
						var perimeter_pin: bool = row == 0 or row == d.rows - 1 or col == d.columns - 1
						if perimeter_pin:
							var source_row: int = LOD_ROWS[lod][row]
							var source_col: int = col
							var authored: Vector3 = Dynamics.grid_row(role, source_row, lod)[source_col] - Vector3(d.rig.get_bone_global_rest(d.tips[0]).origin.x, 0, d.rig.get_bone_global_rest(d.tips[0]).origin.z)
							if d.rest[index].distance_to(authored) > EPSILON:
								push_error("%s changed fixed rim point LOD%d row=%d col=%d" % [role, lod, row, col])
								failed = true
				for i in d.rest.size():
					var left: Vector3 = d.surface_rest[i]
					var right: Vector3 = d.surface_rest[d.rest.size() + i]
					if absf(left.x + right.x) > EPSILON or absf(left.y - right.y) > EPSILON or absf(left.z - right.z) > EPSILON:
						push_error("%s %s LOD%d mirrored halves differ at point %d" % [role, mode, lod, i])
						failed = true
				var triangle_ids: PackedInt32Array = d.patches[0].triangles
				for tri in range(0, triangle_ids.size(), 3):
					var a: Vector3 = d.surface_rest[triangle_ids[tri]]
					var b: Vector3 = d.surface_rest[triangle_ids[tri + 1]]
					var c: Vector3 = d.surface_rest[triangle_ids[tri + 2]]
					if (b - a).cross(c - a).length_squared() <= 1.0e-16:
						push_error("%s %s LOD%d degenerate triangle at index %d" % [role, mode, lod, tri / 3])
						failed = true
				if lod == 0:
					print("CHEST_GRID_PINS ", role, " mode=", mode, " LOD0 half=", expected_half_count, " mirrored_total=", expected_half_count * 2)
					print("CHEST_GRID_TRIANGLES ", role, " mode=", mode, " count=", triangle_ids.size() / 3, " degenerate=0")
				if mode == "D" and lod == 0:
					lab.idle.set_clip(lab.idle.ARM_FOLD)
					lab.elapsed = 0.0
					lab.pose(0.0)
					if lab.idle.clip_index != lab.idle.ARM_FOLD:
						push_error("%s failed to enable arm-fold animation" % role)
						failed = true
					for frame in 36:
						lab.pose(1.0 / 60.0)
						var expected_d: Dynamics = lab.dynamics
						var center_points: PackedVector3Array = expected_d.patches[0].points
						var spine_pose: Transform3D = expected_d.rig.global_transform * expected_d.rig.get_bone_global_pose(expected_d.spine) * expected_d.rig.get_bone_global_rest(expected_d.spine).affine_inverse()
						for center_row in range(expected_d.rows):
							var center_id: int = center_row * expected_d.columns
							var left_world: Vector3 = center_points[center_id]
							var right_world: Vector3 = center_points[expected_d.rest.size() + center_id]
							var spine_world: Vector3 = spine_pose * expected_d._centre_rest[center_row]
							if left_world.distance_to(right_world) > CENTER_DRIFT_LIMIT:
								push_error("%s folded frame %d center row %d halves diverged %.4f mm" % [role, frame, center_row, left_world.distance_to(right_world) * 1000.0])
								failed = true
							if left_world.distance_to(spine_world) > CENTER_DRIFT_LIMIT or right_world.distance_to(spine_world) > CENTER_DRIFT_LIMIT:
								push_error("%s folded frame %d center row %d drifted from animated spine" % [role, frame, center_row])
								failed = true
	lab.free()
	quit(1 if failed else 0)

func _measure_grid(points: PackedVector3Array, stride: int) -> Dictionary:
	var max_spacing := PackedFloat32Array()
	var ratios := PackedFloat32Array()
	max_spacing.resize(8)
	ratios.resize(8)
	for row in 8:
		var shortest := INF
		var longest := 0.0
		for col in range(stride-1):
			var a: Vector3 = points[row * stride + col]
			var b: Vector3 = points[row * stride + col + 1]
			var spacing := a.distance_to(b)
			shortest = minf(shortest, spacing)
			longest = maxf(longest, spacing)
			max_spacing[row] = maxf(max_spacing[row], spacing)
		ratios[row] = longest / shortest if shortest > 0.0 else INF
	return {"max_spacing_m": max_spacing, "ratio": ratios}
