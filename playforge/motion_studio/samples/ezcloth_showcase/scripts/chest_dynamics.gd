extends RefCounted
const Deform = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")

# Fixed-rate, additive chest pass for the Bip001 and MMD skins. Call restore BEFORE
# sampling animation, then step AFTER the upper body pose has been evaluated.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const DT := 1.0 / 120.0
enum Mode { SKIN, SHARED, CONTOUR, DYNAMIC, BONE, COMBINED }
const DYNAMIC_PROFILES := {
	"himeko": {"gain": 1.18, "damping": 0.096, "travel": 0.036, "tilt": 0.38, "hz": 3.85},
	"eve": {"gain": 1.32, "damping": 0.088, "travel": 0.044, "tilt": 0.48, "hz": 3.65},
	"tachy": {"gain": 1.16, "damping": 0.095, "travel": 0.039, "tilt": 0.44, "hz": 3.95},
}
const PROFILES := {
	"himeko": {"gain": 0.54, "damping": 0.110, "travel": 0.019, "tilt": 0.30},
	"eve": {"gain": 0.64, "damping": 0.100, "travel": 0.024, "tilt": 0.40},
	"tachy": {"gain": 0.55, "damping": 0.115, "travel": 0.020, "tilt": 0.34},
}
const SHARED := {"gain": 0.68, "damping": 0.120, "travel": 0.032, "tilt": 0.0}
const WEIGHTS := [0, 0, 0, 0.72, 0.89, 0.73, 0.88, 1.0, 0.90, 0.75, 0.94, 0.78]

# Shared half-surface in mm. Fit Eve's width per row before mirroring.
# Inner/outer X, joint-relative Y, then seven depth samples.
const SURFACE_ROWS := [
	[18,85,58,73,74,74,73,68,60,49],
	[10,100,34,88,94,97,97,92,79,51],
	[6,110,12,99,110,119,123,122,114,63],
	[5,117,-5,104,119,130,135,135,125,98],
	[5,121,-20,106,122,135,140,139,131,98],
	[5,121,-37,109,118,134,140,136,130,95],
	[8,113,-54,112,112,123,131,133,127,98],
	[20,95,-72,115,114,114,106,96,72,41]]
const EVE_OUTER_X := [80,93,104,111,114,109,99,91]
var columns := 3
var rows := 4
const SAMPLE_WEIGHTS := [0.68, 0.12, 0.20]
var mirrored_grid := false
var surface_pins := PackedInt32Array()
var bone_options := {}
var _bone_defaults := {}
var surface_active := true
var _surface_settings := {}
var _surface_weights := PackedFloat32Array()
var surface_weights := PackedFloat32Array(WEIGHTS)
var surface_rest := PackedVector3Array()
var samples := PackedInt32Array([7,4,10])
var shell_center := Vector3(0,-0.010,0.0465)
var shell_radius := 0.046

var rig: Skeleton3D
var mode: int
var profile: Dictionary
# The authored standing rest pose already includes normal downward sag.
var gravity_vector := Vector3.DOWN
var spine: int
var lever_length := 0.093
var tips: Array[int] = []
var patches: Array = []
var rest := PackedVector3Array()
var base: Array[Transform3D] = []
var anchors := PackedVector3Array()
var speeds := PackedVector3Array()
var offsets := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var frames: Array[Transform3D] = []
var follow := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var velocity := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var pin_error := 0.0
var range_error := 0.0
var bone_solver: RefCounted
var _inputs: Array[Transform3D] = []
var _bind_axes: Array[Basis] = []
var _capsules := PackedVector4Array()
var arm_shapes: Array[Dictionary] = []
var arm_poses: Array[Transform3D] = []
# Outward colliders for garments. Keep them out of the chest's own solve.
var garment_shapes: Array[Dictionary] = []
var garment_poses: Array[Transform3D] = []
var _arm_ids := PackedInt32Array()
var _palm_offsets := PackedVector3Array()
var _drivers: Array[Transform3D] = []
var _upper_midpoints := PackedVector3Array()
var _upper_world := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var _contact_inputs: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY]
var forearm_support := false:
	set(value):
		if forearm_support != value and _volume_enabled and not patches.is_empty():
			patches[0].solver.set_region_separation_enabled(value)
		forearm_support = value
var _volume_enabled := false
var _region_shift := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var _support_target := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var sync_shift := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
const TOUCH_LIMIT := 0.008
const PRESS_GAIN := 3.0
const PULL_GAIN := 1.5
var touch_shift := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var _touch_target := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])

# Reuse the picker’s interpolated skin weights. World-space tool displacements
# remain aligned with the camera even when the actor is turned.
func set_contact(press, pull) -> void:
	_touch_target.fill(Vector3.ZERO)
	if press.depth != 0.0:
		_add_contact(press.contact_pins, press.displacement * 0.18, PRESS_GAIN)
	if pull.active:
		_add_contact(pull.contact_pins, pull.offsets[0] * 0.20, PULL_GAIN)

func _add_contact(pins: Array, displacement: Vector3, gain: float) -> void:
	# Sum the picked triangle's weights before applying the original cap.
	# Scale each tool separately so a releasing contact keeps its own gain.
	var weights := Vector2.ZERO
	for pin in pins:
		var side := tips.find(pin[0])
		if side >= 0:
			weights[side] += float(pin[2])
	for side in 2:
		if weights[side] > 0.0:
			_touch_target[side] += (displacement * weights[side]).limit_length(TOUCH_LIMIT) * gain

const CONTACT_RADIUS := 0.033
const SOFT_DEPTH := 0.008
const SURFACE_RADIUS := 0.003
var _reset_next := true
var last_step_us := 0
var surface_delta := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])

const LOD_ROWS := [[0,1,2,3,4,5,6,7],[0,1,2,4,6,7],[0,2,4,7]]
const LOD_COLS := [[0,1,2,3,4,5,6],[0,2,3,4,6],[0,3,6]]

# Bind coordinates in metres. Y is relative to the chest joint.
static func surface_point(role: String, row: int, col: int) -> Vector3:
	var data: Array = SURFACE_ROWS[row]
	var outer: float = EVE_OUTER_X[row] if role == "eve" else data[1]
	return Vector3(lerpf(data[0],outer,col/6.0),data[2],data[3+col]+(1 if role == "eve" else 0))*0.001

var direct_surface := false
var _surface_drivers: Array[Transform3D] = [Transform3D.IDENTITY,Transform3D.IDENTITY]
var render_deltas := PackedVector3Array()

func update_render_surface(suit) -> void:
	# Once after the last substep. Only 112 vectors cross the render boundary.
	if render_deltas.is_empty(): render_deltas.resize(Deform.Limits.SURFACE_CAPACITY)
	var points: PackedVector3Array = patches[0].points
	for side in 2:
		var driver := _surface_drivers[side]
		var start := side*rest.size()
		for id in range(start,start+rest.size()):
			render_deltas[id] = points[id] - driver * surface_rest[id]
	suit.upload_surface(render_deltas)

func _build_surface(role: String, lod: int) -> void:
	if role in ["eve", "tachy"]:
		var origin := rig.get_bone_global_rest(tips[0]).origin
		var center := Vector3(0.056,-0.018,0.068) if role == "eve" else Vector3(0.063,-0.023,0.068)
		shell_center = center - Vector3(origin.x,0,origin.z)
		shell_radius = 0.071 if role == "eve" else 0.070
		if mode == Mode.COMBINED:
			mirrored_grid = true
			columns = LOD_COLS[lod].size()
			rows = LOD_ROWS[lod].size()
			var col_peak := 4 - lod if lod < 2 else 1
			samples = PackedInt32Array([LOD_ROWS[lod].find(4)*columns+col_peak,LOD_ROWS[lod].find(2)*columns+col_peak,(rows-2)*columns+col_peak])
			surface_weights.clear()
			surface_pins.clear()
			for row in LOD_ROWS[lod]:
				for col in LOD_COLS[lod]:
					var t := float(col)/6.0
					rest.append(surface_point(role,row,col) - Vector3(origin.x,0,origin.z))
					# Columns run from sternum to arm on both mirrored halves.
					if row == 0 or row == 7 or col == 6:
						surface_pins.append(rest.size()-1)
						surface_weights.append(0.0)
						continue
					var mobility: float = [0,0.46,0.80,0.95,1,0.96,0.85,0][row]
					surface_weights.append(mobility * (1.0 - 0.2 * absf(2*t-1)))
			return
	# Legacy non-combined profiles use the original light grid.
	surface_pins = PackedInt32Array(range(columns))
	for row in rows:
		for col in columns:
			rest.append(Vector3((col - 1) * 0.039, (2 - row) * 0.038,
				[0.032, 0.069, 0.093, 0.065][row] * (lever_length / 0.093) - absf(col - 1) * 0.016))

func setup(skeleton: Skeleton3D, role: String, method: int, mask: int = 0, lod: int = 0) -> bool:
	if lod < 0 or lod >= LOD_ROWS.size(): return false
	if not PROFILES.has(role) or method < Mode.SKIN or method > Mode.COMBINED:
		return false
	if mask < 0 or mask > 7 or (mask != 0 and (method != Mode.COMBINED or role not in ["eve", "tachy"])):
		return false
	rig = skeleton
	mode = method
	profile = SHARED if mode == Mode.SHARED else PROFILES[role]
	if mode >= Mode.DYNAMIC:
		profile = DYNAMIC_PROFILES[role]
	if role == "himeko":
		spine = rig.find_bone("Chest")
		tips = [rig.find_bone("Bust_2.L"), rig.find_bone("Bust_2.R")]
		lever_length = 0.054
	else:
		spine = rig.find_bone("Bip001-Spine2")
		tips = [rig.find_bone("Ab-L-Breast"), rig.find_bone("Ab-R-Breast")]
	if spine < 0 or -1 in tips:
		return false
	if mode == Mode.SKIN:
		return true
	_build_surface(role, lod)
	var settings := {
		"targetFramerate": 120, "subSteps": 1, "gravity": {"z": 0},
		"damping": profile.damping, "stiffness": 0.025 if mode in [Mode.SHARED, Mode.DYNAMIC] else 0.010,
		"standardStiffness": 0.012, "bendStiffness": 0.004,
		"enableStretch": false, "maxTravelCm": profile.travel * 100.0,
	}
	if mode >= Mode.BONE:
		if mask != 0:
			var soft := {}
			if mask & 1:
				soft.restOffsetLocalM = Vector3(0, 0.003, 0)
			if mask & 2:
				soft.nonlinearStretch = {"start": 0.05, "end": 0.2, "low": 0.2, "high": 0.9}
			if mask & 4:
				_volume_enabled = true
				soft.volume = {"depthM": shell_radius, "boundary": "back", "strength": 0.8, "separation": [{
					"regions": PackedInt32Array([0, 1]), "axisBones": PackedInt32Array([0, 1]), "gapM": 0.0015
				}]}
			settings.softBody = soft
		if not _setup_native(settings):
			return false
		return mask == 0 or soft_stats().get("mask", 0) == mask
	for side in (1 if mode == Mode.SHARED else 2):
		var cloth := Cloth.new()
		if not cloth.configure(rest, Cloth.grid_indices(3, 4), PackedFloat32Array(WEIGHTS), settings):
			return false
		patches.append(cloth)
		anchors.append(Vector3.ZERO)
		speeds.append(Vector3.ZERO)
	return true

func _build_arm_shapes() -> void:
	for side in ["L", "R"]:
		for part in ["UpperArm", "Forearm", "Hand"]:
			var id := rig.find_bone("Bip001-" + side + "-" + part)
			if id < 0:
				_arm_ids.clear()
				return
			_arm_ids.append(id)
		# Fixed bind-space lever. Only UpperArm transforms it at runtime.
		_upper_midpoints.append(rig.get_bone_rest(_arm_ids[-2]).origin * 0.5)
		var hand := rig.get_bone_global_rest(_arm_ids[-1])
		var knuckle := rig.find_bone("Bip001-" + side + "-Finger2")
		var offset := Vector3.ZERO
		if knuckle >= 0:
			offset = hand.affine_inverse() * rig.get_bone_global_rest(knuckle).origin
		_palm_offsets.append(offset * 0.5)
	for i in _arm_ids.size():
		var shape := {"type": "sphere", "source": i, "radius": 0.034}
		if i % 3 != 2:
			var a := rig.get_bone_global_rest(_arm_ids[i]).origin
			var b := rig.get_bone_global_rest(_arm_ids[i + 1]).origin
			shape = {"type": "taperedCapsule", "source": i,
				"height": (rig.global_basis * (b - a)).length(),
				"radius": 0.049 if i % 3 == 0 else 0.037,
				"endRadius": 0.037 if i % 3 == 0 else 0.025}
		arm_shapes.append(shape)
		arm_poses.append(Transform3D.IDENTITY)
	_drivers.resize(arm_shapes.size() + 2)
	garment_shapes.assign(arm_shapes)
	for side in 2:
		garment_shapes.append({"type": "sphere", "source": arm_shapes.size() + side, "radius": shell_radius})
	garment_poses.resize(garment_shapes.size())

func update_garment_poses() -> void:
	for i in arm_poses.size():
		garment_poses[i] = arm_poses[i]
	for i in 2:
		var joint := rig.global_transform * rig.get_bone_global_pose(tips[i])
		var local := shell_center
		if i == 1: local.x = -local.x
		var center := joint.origin + joint.basis.orthonormalized() * _bind_axes[i] * local
		garment_poses[arm_poses.size() + i] = Transform3D(Basis.IDENTITY, center)

func _update_arm_shapes(world: Transform3D) -> void:
	# Traverse wrist to shoulder, reusing the previous endpoint on each side.
	var end := Vector3.ZERO
	for i in range(_arm_ids.size() - 1, -1, -1):
		var joint := world * rig.get_bone_global_pose(_arm_ids[i])
		var p := joint.origin
		if i % 3 == 0:
			_upper_world[i / 3] = joint * _upper_midpoints[i / 3]
		if i % 3 == 2:
			# Keep the forearm endpoint at the wrist, not the palm centre.
			arm_poses[i] = Transform3D(Basis.IDENTITY, joint * _palm_offsets[i / 3])
		else:
			arm_poses[i] = Transform3D(Basis(Quaternion(Vector3.UP, (end - p).normalized())), (p + end) * 0.5)
		end = p
		_drivers[i] = arm_poses[i]

# One ipsilateral upper-arm driver per side. Forward swing closes the gap
# to the chest. Abduction fades it out, even with arms raised in front.
func _sync_driver(i: int) -> Vector3:
	var local := _inputs[i].affine_inverse() * _upper_world[i]
	var forward := smoothstep(-0.045, 0.025, local.z)
	var inward := 1.0 - smoothstep(0.090, 0.150, absf(local.x))
	var amount := forward * inward * 0.02
	return Vector3(-amount if i == 0 else amount, amount, -amount)

func tune_motion(values: Dictionary) -> bool:
	var next := _bone_defaults.duplicate()
	next.merge(values,true)
	if not bone_solver.set_motion_options({"stiffness":next.stiffness,"damping":next.damping,
			"alpha":next.alpha if next.enabled else 0.0,"angularLimit":next.angle,
			"syncGain":next.sync,"collisionSoftDepthM":next.soft_mm * 0.001}): return false
	if bone_options.get("enabled",true) != next.enabled:
		_reset_next = true
		touch_shift.fill(Vector3.ZERO)
		sync_shift.fill(Vector3.ZERO)
		offsets.fill(Vector3.ZERO)
	bone_options = next
	return true

func _setup_native(settings: Dictionary) -> bool:
	if not Cloth.available() or not ClassDB.class_exists("EzClothBoneSolver"):
		return false
	bone_solver = ClassDB.instantiate("EzClothBoneSolver")
	_build_arm_shapes()
	var arm := Vector3.BACK * lever_length
	var omega := TAU * float(profile.hz)
	var defaults := {"enabled":true,"stiffness":pow(omega * DT, 2),"damping":1.7 * profile.damping,
		"angle":rad_to_deg(2.0 * asin(profile.travel / (2.0 * lever_length))),
		"alpha":1.0,"sync":1.0,"soft_mm":SOFT_DEPTH * 1000.0}
	_bone_defaults = defaults
	var sync := []
	if not arm_shapes.is_empty():
		for i in 2:
			sync.append({"source": 6 + i, "target": i, "scale": Vector3(0.35, 1.05, 0.25),
				"direction": Vector3(-1 if i == 0 else 1, 1, -1)})
	if not bone_solver.configure(PackedInt32Array([-1, -1]), PackedVector3Array([arm, arm]), {
			"targetFramerate": 120,
			"colliders": arm_shapes, "boneRadius": CONTACT_RADIUS, "collisionSubdivisions": 2,
			"syncBones": sync,
			"teleportDistance": 0.12}) or not tune_motion(bone_options):
		return false
	for id in tips:
		# Align the virtual arm with model forward, independent of mirrored joint axes.
		_bind_axes.append(rig.get_bone_global_rest(id).basis.orthonormalized().transposed())
		_inputs.append(Transform3D.IDENTITY)
	if mode == Mode.BONE:
		return true
	# Disconnected grids in one solve. Each point has one prebound driver.
	var ids := PackedInt32Array()
	var vertices := PackedVector3Array()
	var weights := PackedFloat32Array()
	var triangles := PackedInt32Array()
	for i in 2:
		for k in rest.size():
			ids.append(i)
			var p := rest[k]
			if i == 1 and mirrored_grid: p.x = -p.x
			vertices.append(p)
			weights.append(surface_weights[k])
		for index in Cloth.grid_indices(columns, rows):
			triangles.append(i * rest.size() + index)
	surface_rest = vertices
	settings.maxTravelCm = 1.2
	settings.particleRadius = SURFACE_RADIUS * 100.0
	settings.contactIterations = 2
	settings.stiffness = 0.26
	settings.damping = 0.36
	_surface_settings = settings.duplicate(true)
	_surface_weights = surface_weights.duplicate()
	var patch := Cloth.new()
	if not patch.configure(vertices, triangles, weights, settings) or not bone_solver.bind_surface(ids, vertices):
		return false
	patch.solver.set_collision_set(bone_solver.get_collision_set())
	if _volume_enabled:
		patch.solver.set_region_separation_enabled(forearm_support)
	patches.append(patch)
	return true

# Both halves share the authored mobility coordinate, including after a LOD change.
func graph_depth(i: int) -> float:
	return _surface_weights[i % _surface_weights.size()]

func apply_surface_graphs(curves: Dictionary) -> bool:
	if not mirrored_grid or patches.is_empty(): return false
	const Graphs = preload("res://scripts/sim_graphs.gd")
	var cfg := _surface_settings.duplicate(true)
	var soft: Dictionary = cfg.get("softBody",{})
	var volume: Dictionary = soft.get("volume",{})
	Graphs.bind_options(cfg,curves)
	cfg.standardStiffness = curves.get("standard",cfg.standardStiffness)
	cfg.stretchStiffness = curves.get("stretch",0.78)
	if not cfg.get("enableStandard",true) or cfg.standardStiffness == 0:
		soft.erase("nonlinearStretch")
	if not volume.is_empty():
		volume.strength = curves.get("volume",0.8)
		if volume.strength == 0: soft.erase("volume")
	cfg.erase("softBody")
	if not soft.is_empty(): cfg.softBody = soft
	if curves.get("min_normal",false): cfg.minNormalSlackCm = curves.get("min_cm",0.0)
	var weights := _surface_weights.duplicate()
	var depths := PackedFloat32Array()
	var travel := PackedFloat32Array()
	var mask := PackedFloat32Array()
	for i in weights.size():
		var t := graph_depth(i)
		if Graphs.fixed(curves,t): weights[i] = 0
		depths.append(t)
		travel.append(Graphs.travel_cm(curves,t,cfg.maxTravelCm*t))
		mask.append(Graphs.distance_strength(curves,t))
	if curves.has("base") or curves.has("reference_pose") or curves.has("ref_enabled"):
		cfg.travelCm = travel + travel
		cfg.distanceMask = mask + mask
		cfg.weightedTravel = true
		cfg.independentPins = true
	if curves.has("bend"):
		cfg.springDepth = depths + depths
		var values := PackedFloat32Array()
		for i in 65: values.append(Graphs.sample(curves.bend,i/64.0))
		cfg.bendScaleSamples = values
	var patch := Cloth.new()
	if not patch.configure(surface_rest,patches[0].triangles,weights + weights,cfg): return false
	patch.solver.set_collision_set(bone_solver.get_collision_set())
	_volume_enabled = soft.has("volume")
	if _volume_enabled: patch.solver.set_region_separation_enabled(forearm_support)
	# No active surface constraints means follow the animated targets exactly.
	surface_active = cfg.get("enableStandard",true) and cfg.standardStiffness > 0 or (
		cfg.enableStretch and cfg.stretchStiffness > 0) or cfg.get("enableBend",true) or (
		curves.get("ref_enabled",true) or curves.get("min_normal",false) or _volume_enabled)
	surface_weights = weights
	patches[0] = patch
	_reset_next = true
	return true

func soft_stats() -> Dictionary:
	if mode != Mode.COMBINED or patches.is_empty():
		return {}
	var solver: RefCounted = patches[0].solver
	if not solver.has_method("get_soft_body_version") or not solver.has_method("get_soft_body_stats"):
		return {}
	if solver.get_soft_body_version() != 1:
		return {}
	return solver.get_soft_body_stats()

func _native_step(reset: bool) -> bool:
	var world := rig.global_transform
	_update_arm_shapes(world)
	for i in 2:
		base.append(rig.get_bone_pose(tips[i]))
		var anim := world * rig.get_bone_global_pose(tips[i])
		_inputs[i] = Transform3D(anim.basis.orthonormalized() * _bind_axes[i], anim.origin)
	var restart := reset or _reset_next
	var simulate: bool = bone_options.enabled
	if not simulate and not arm_shapes.is_empty():
		for j in range(6, _drivers.size()): _drivers[j] = _inputs[0]
		if not bone_solver.set_driver_poses(_drivers,_inputs[0]): return false
	elif not arm_shapes.is_empty():
		var frame := _inputs[0]
		# A mode switch can happen with arms already folded. Always bind at zero pressure.
		if restart:
			for j in range(6, _drivers.size()):
				_drivers[j] = frame
			touch_shift.fill(Vector3.ZERO)
			if not bone_solver.set_driver_poses(_drivers, frame) or bone_solver.advance(_inputs, Vector3.ZERO, DT, true).is_empty():
				return false
		for i in 2:
			var drive := _sync_driver(i)
			if not restart:
				drive = _support_target[i].lerp(drive, 1.0 - exp(-14.0 * DT))
			_support_target[i] = drive
			_drivers[i + 6] = frame.translated_local(drive)
			var target := _touch_target[i].limit_length(TOUCH_LIMIT * maxf(PRESS_GAIN, PULL_GAIN))
			touch_shift[i] = touch_shift[i].lerp(target, 1.0 - exp(-32.0 * DT))
			if touch_shift[i].length_squared() < 1.0e-12:
				touch_shift[i] = Vector3.ZERO
			# Touch translates the animated input directly, outside Sync.
			_contact_inputs[i] = _inputs[i].translated(touch_shift[i])
		if not bone_solver.set_driver_poses(_drivers, frame):
			return false
	var inputs := _inputs if not simulate or arm_shapes.is_empty() else _contact_inputs
	# Alpha zero already passes the animation through. Resetting every tick also
	# resets advance_from_bones and prevents the independent surface solve.
	var reset_bones := restart and (not simulate or arm_shapes.is_empty())
	var solved: Array = bone_solver.advance(inputs, (gravity_vector - Vector3.DOWN) * 9.81, DT, reset_bones)
	if solved.size() != 2:
		return false
	if mode == Mode.COMBINED:
		var patch = patches[0]
		var points: PackedVector3Array = patch.solver.advance_from_bones(bone_solver, _capsules,
				world, Vector3.ZERO, DT, restart) if surface_active else bone_solver.surface_targets()
		if points.size() != 2 * rest.size():
			return false
		patch.points = points
		for i in 2:
			var parent: Transform3D = solved[i]
			_region_shift[i] = patch.solver.get_region_shift(i) if surface_active and forearm_support and _volume_enabled else Vector3.ZERO
			parent.origin += _region_shift[i]
			var first := i * rest.size()
			for k in surface_pins:
				pin_error = maxf(pin_error, points[first + k].distance_to(parent * surface_rest[first + k]))
			surface_delta[i] = Vector3.ZERO
			if direct_surface:
				_surface_drivers[i] = parent if simulate else solved[i]
				continue
			for j in samples.size():
				var id := first + samples[j]
				surface_delta[i] += (points[id] - parent * surface_rest[id]) * SAMPLE_WEIGHTS[j]
	if not simulate:
		_reset_next = false
		return true
	for i in 2:
		var joint: Transform3D = solved[i]
		var arm := _inputs[i].basis.z * lever_length
		sync_shift[i] = joint.origin - inputs[i].origin
		var translation := sync_shift[i] + touch_shift[i] + _region_shift[i]
		var delta := joint.basis.z * lever_length - arm + surface_delta[i] + translation
		if not delta.is_finite():
			return false
		delta = delta.limit_length(profile.travel)
		var swing := Quaternion(arm.normalized(), (arm + delta - translation).normalized())
		var parent := world * rig.get_bone_global_pose(rig.get_bone_parent(tips[i]))
		var pose := base[i]
		var r := parent.basis.orthonormalized()
		pose.basis = r.transposed() * Basis(swing) * r * pose.basis
		pose.origin += parent.basis.inverse() * (arm + delta - swing * arm)
		rig.set_bone_pose(tips[i], pose)
		offsets[i] = _inputs[i].basis.transposed() * delta
	_reset_next = false
	return true

func restore() -> void:
	for i in base.size():
		rig.set_bone_pose(tips[i], base[i])
	base.clear()

# Follow the simulated surface in its own chest frame. A damped response
# creates a short recoil on direction changes without driving an idle cycle.
func _rebound(i: int, target: Vector3, cut: bool) -> Vector3:
	if cut:
		follow[i] = Vector3.ZERO
		velocity[i] = Vector3.ZERO
		return Vector3.ZERO
	var omega := TAU * float(profile.hz)
	var accel := (target - follow[i]) * omega * omega - velocity[i] * (2.0 * 0.44 * omega)
	velocity[i] = (velocity[i] + accel * DT).limit_length(0.65)
	follow[i] += velocity[i] * DT
	var radius: float = profile.travel
	if follow[i].length() > radius:
		var n := follow[i].normalized()
		follow[i] = n * radius
		velocity[i] -= n * maxf(0, velocity[i].dot(n))
	# Roll off the last 15% of travel before the physical stop.
	var knee := radius * 0.85
	var excess := follow[i].length() - knee
	if excess > 0.0:
		return follow[i].normalized() * (knee + (radius - knee) * tanh(excess / (radius - knee)))
	return follow[i]

func step(reset := false) -> bool:
	var start := Time.get_ticks_usec()
	var ok := _solve(reset)
	last_step_us = Time.get_ticks_usec() - start
	return ok

func _solve(reset: bool) -> bool:
	if mode == Mode.SKIN:
		return true
	if not base.is_empty():
		return false
	if mode >= Mode.BONE:
		return _native_step(reset)
	var chest := rig.global_transform * rig.get_bone_global_pose(spine)
	var axes := chest.basis.orthonormalized()
	var values := PackedVector3Array()
	frames.clear()
	for i in 2:
		base.append(rig.get_bone_pose(tips[i]))
		var pivot := rig.global_transform * rig.get_bone_global_pose(tips[i]).origin
		var mirror := Vector3(1 if i == 0 else -1, 1, 1)
		frames.append(Transform3D(axes * Basis.from_scale(mirror), pivot))
	for i in patches.size():
		var f := frames[i]
		if mode == Mode.SHARED:
			f.origin = (frames[0].origin + frames[1].origin) * 0.5
		# Sample acceleration at the surface, including angular inertia. Filter
		# the 30 Hz clip's velocity corners before applying the inertial force.
		var anchor := f * Vector3(0, 0, minf(0.075, lever_length))
		var delta := anchor - anchors[i]
		var cut := reset or delta.length() > 0.12
		var v := Vector3.ZERO if cut else speeds[i].lerp(delta / DT, 0.24)
		var force := f.basis.transposed() * ((speeds[i] - v) / DT)
		anchors[i] = anchor
		speeds[i] = v
		var patch = patches[i]
		patch.acceleration = Vector3.ZERO if cut else f.basis.transposed() * (gravity_vector - Vector3.DOWN) * 9.81 + force * (float(profile.gain) / sqrt(1.0 + force.length_squared() / 100.0))
		if not patch.step(rest, Transform3D.IDENTITY, [], DT, cut):
			return false
		var p: PackedVector3Array = patch.points
		for k in p.size():
			if not p[k].is_finite():
				return false
			var d := p[k].distance_to(rest[k])
			if k < 3:
				pin_error = maxf(pin_error, d)
			range_error = maxf(range_error, d - WEIGHTS[k] * float(profile.travel))
		var shift := (p[7] - rest[7]) * 0.68 + (p[4] - rest[4]) * 0.12 + (p[10] - rest[10]) * 0.20
		if mode == Mode.CONTOUR:
			shift *= Vector3(0.55, 1.0, 0.48)
			shift.z -= 0.17 * shift.y
		elif mode == Mode.DYNAMIC:
			shift *= Vector3(0.62, 1.0, 0.52)
			shift.z -= 0.22 * shift.y
			shift = _rebound(i, shift, cut)
		values.append(f.basis * shift)
	for i in 2:
		var d := values[0] if mode == Mode.SHARED else values[i].lerp(values[1-i], 0.09 if mode == Mode.DYNAMIC else 0.14)
		offsets[i] = axes.transposed() * d
		var parent := rig.global_transform * rig.get_bone_global_pose(rig.get_bone_parent(tips[i]))
		# Measure the lever from the driven joint to the front of the garment.
		var lever := axes.z * lever_length
		var swing := Quaternion.IDENTITY.slerp(Quaternion(lever.normalized(), (lever + d).normalized()), profile.tilt)
		var pose := base[i]
		pose.origin += parent.basis.inverse() * (d - (swing * lever - lever))
		var r := parent.basis.orthonormalized()
		pose.basis = r.transposed() * Basis(swing) * r * pose.basis
		rig.set_bone_pose(tips[i], pose)
	return true
