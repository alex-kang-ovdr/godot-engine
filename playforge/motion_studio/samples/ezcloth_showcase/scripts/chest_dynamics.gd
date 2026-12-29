extends RefCounted
const Deform = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")
const ChestProfile = preload("res://scripts/ezcloth_profiles/chest.gd")

# Fixed-rate, additive chest pass for the Bip001 and MMD skins. Call restore BEFORE
# sampling animation, then step AFTER the upper body pose has been evaluated.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const DT = ChestProfile.SOLVER.dt
enum Mode { SKIN, SHARED, CONTOUR, DYNAMIC, BONE, COMBINED }
const PROFILES = ChestProfile.PROFILES
const WEIGHTS = ChestProfile.WEIGHTS
const SURFACE_ROWS = ChestProfile.SURFACE_ROWS

# Bind-space horizontal sections in mm. Each row stores joint-relative Y
# followed by seven (X,Z) pairs. Interior points follow the suit arc to the
# rearward arm-side pin. Mirror one half so the central edges meet at X=0.
var columns := ChestProfile.GRID.columns
var rows := ChestProfile.GRID.rows
var mirrored_grid := false
var surface_pins := PackedInt32Array()
var _centre_rest := PackedVector3Array()
var bone_options := {}
var _bone_defaults := {}
var surface_active := true
var _surface_settings := {}
var pin_distances_cm := PackedFloat32Array()
var _surface_weights := PackedFloat32Array()
var surface_weights := PackedFloat32Array(WEIGHTS.duplicate())
var surface_rest := PackedVector3Array()
var reference_mode := "skinned"
var _reference_active := false
var _spine_inverse := Transform3D.IDENTITY
var _tip_inverse: Array[Transform3D] = []
var _palette: Array[Transform3D] = [Transform3D.IDENTITY,Transform3D.IDENTITY,Transform3D.IDENTITY]
var samples := PackedInt32Array([7,4,10])
var shell_center: Vector3 = ChestProfile.SURFACE_DEFAULT.center
var shell_radius: float = ChestProfile.SURFACE_DEFAULT.radius

var rig: Skeleton3D
var mode: int
var profile: Dictionary
# The authored standing rest pose already includes normal downward sag.
var gravity_vector := Vector3.DOWN
var wind_enabled := false

func set_wind_scale(value: float) -> void:
	wind_enabled = value > 0
	bone_solver.wind_scale = value
	for patch in patches:
		patch.solver.wind_scale = value

var spine: int
var lever_length := ChestProfile.DYNAMIC.leverLength
var tips: Array[int] = []
var patches: Array = []
var rest := PackedVector3Array()
var base: Array[Transform3D] = []
var anchors := PackedVector3Array()
var speeds := PackedVector3Array()
var offsets := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var frames: Array[Transform3D] = []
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
# Endpoints in upper-arm bone space (metres), fitted to the skinned arm.
# Mirror X on the right. Both chest solvers and garment/hair use these poses.
const UPPER_ARM = ChestProfile.UPPER_ARM
var _upper_arm_bind: Array[Transform3D] = []
var _arm_ids := PackedInt32Array()
var _hands: Array[RefCounted] = []
var contacts := preload("res://scripts/part_contacts.gd").new()
var _drivers: Array[Transform3D] = []
var _volume_enabled := false
var _region_shift := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var sync_shift := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
const TOUCH_LIMIT = ChestProfile.CONTACT.touchLimit
const PRESS_GAIN = ChestProfile.CONTACT.pressGain
const PULL_GAIN = ChestProfile.CONTACT.pullGain

# Reuse the picker’s interpolated skin weights. World-space tool displacements
# remain aligned with the camera even when the actor is turned.
func set_contact(press, pull) -> void:
	if bone_solver == null or _inputs.size() != 2:
		return
	if press.depth != 0.0:
		_add_contact(press.contact_pins, press.displacement * ChestProfile.DYNAMIC.pressDisplacementScale, PRESS_GAIN)
	if pull.active:
		_add_contact(pull.contact_pins, pull.offsets[0] * ChestProfile.DYNAMIC.pullDisplacementScale, PULL_GAIN)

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
			var force := (displacement * weights[side] / TOUCH_LIMIT).limit_length(1.0) * gain
			bone_solver.apply_local_force(side, force)

const CONTACT_RADIUS = ChestProfile.CONTACT.radius
const SOFT_DEPTH = ChestProfile.CONTACT.softDepth
const SURFACE_RADIUS = ChestProfile.CONTACT.surfaceRadius
var _reset_next := true
var last_step_us := 0

const LOD_ROWS = ChestProfile.LOD_ROWS
const LOD_COLS = ChestProfile.LOD_COLS

# Bind coordinates in metres. Y is relative to the chest joint.
static func surface_point(role: String, row: int, col: int) -> Vector3:
	var data: Array = SURFACE_ROWS[role][row]
	return Vector3(data[1+2*col],data[0],data[2+2*col])*0.001

const SURFACE_CAPACITY = ChestProfile.SURFACE_CAPACITY

static func grid_columns(role: String, lod: int) -> int:
	return LOD_COLS[lod].size() * (2 if role == "tachy" else 1)

# Sample the authored contour by arc length only at bind time. Physics and
# triangle lookup use the same positions, including the two exact end pins.
static func grid_row(role: String, row: int, lod: int) -> PackedVector3Array:
	var result := PackedVector3Array()
	if role != "tachy":
		for c in LOD_COLS[lod]: result.append(surface_point(role,row,c))
		return result
	var arc := PackedFloat32Array([0.0])
	var points := PackedVector3Array([surface_point(role,row,0)])
	for c in range(1,7):
		var p := surface_point(role,row,c)
		arc.append(arc[-1] + points[-1].distance_to(p))
		points.append(p)
	var count := grid_columns(role,lod)
	var segment := 0
	result.append(points[0])
	for c in range(1,count-1):
		var length := arc[-1] * c / (count-1)
		while segment < 5 and length > arc[segment+1]: segment += 1
		var t := inverse_lerp(arc[segment],arc[segment+1],length)
		result.append(points[segment].lerp(points[segment+1],t))
	result.append(points[-1])
	return result

var direct_surface := false
var _surface_drivers: Array[Transform3D] = [Transform3D.IDENTITY,Transform3D.IDENTITY]
var render_deltas := PackedVector3Array()

func update_render_surface(suit) -> void:
	# Once after the last substep. Upload one contiguous buffer.
	if render_deltas.is_empty(): render_deltas.resize(SURFACE_CAPACITY)
	if not surface_active:
		render_deltas.fill(Vector3.ZERO)
		suit.upload_surface(render_deltas)
		return
	var points: PackedVector3Array = patches[0].points
	for side in 2:
		var driver := _surface_drivers[side]
		var start := side*rest.size()
		for id in range(start,start+rest.size()):
			render_deltas[id] = points[id] - driver * surface_rest[id]
	suit.upload_surface(render_deltas)

static func surface_mobility(role: String, row: int, col: int, lod: int) -> float:
	var last := grid_columns(role,lod)-1
	if row == 0 or row == 7 or col == 0 or col == last: return 0.0
	var t := float(col)/last if role == "tachy" else float(LOD_COLS[lod][col])/6.0
	return ChestProfile.DYNAMIC.rowMobility[row] * (1.0 - 0.2 * absf(2*t-1))

func _build_surface(role: String, lod: int) -> void:
	if role in ["eve", "tachy"]:
		var origin := rig.get_bone_global_rest(tips[0]).origin
		var shell: Dictionary = ChestProfile.SHELL[role]
		var center: Vector3 = shell.center
		shell_center = center - Vector3(origin.x,0,origin.z)
		shell_radius = shell.radius
		if mode == Mode.COMBINED:
			mirrored_grid = true
			columns = grid_columns(role,lod)
			rows = LOD_ROWS[lod].size()
			var col_peak: int = roundi((columns-1)/3.0) if role == "tachy" else LOD_COLS[lod].find(2) if lod < 2 else 1
			samples = PackedInt32Array([LOD_ROWS[lod].find(4)*columns+col_peak,LOD_ROWS[lod].find(2)*columns+col_peak,(rows-2)*columns+col_peak])
			surface_weights.clear()
			surface_pins.clear()
			for row in LOD_ROWS[lod]:
				var line := grid_row(role,row,lod)
				for col in columns:
					rest.append(line[col] - Vector3(origin.x,0,origin.z))
					var mobility := surface_mobility(role,row,col,lod)
					if mobility == 0.0: surface_pins.append(rest.size()-1)
					surface_weights.append(mobility)
			return
	# Legacy non-combined profiles use the original light grid.
	surface_pins = PackedInt32Array(range(columns))
	for row in rows:
		for col in columns:
			var grid: Dictionary = ChestProfile.GRID
			rest.append(Vector3((col - 1) * grid.legacyXStep, (2 - row) * grid.legacyYStep,
				grid.legacyZ[row] * (lever_length / grid.legacyZLever) - absf(col - 1) * grid.legacySideZ))

func setup(skeleton: Skeleton3D, role: String, method: int, mask: int = 0, lod: int = 0) -> bool:
	if lod < 0 or lod >= LOD_ROWS.size(): return false
	if not PROFILES.has(role) or method < Mode.SKIN or method > Mode.COMBINED:
		return false
	if mask < 0 or mask > 7 or (mask != 0 and (method != Mode.COMBINED or role not in ["eve", "tachy"])):
		return false
	rig = skeleton
	mode = method
	profile = PROFILES[role]
	if role == "himeko":
		spine = rig.find_bone("Chest")
		tips = [rig.find_bone("Bust_2.L"), rig.find_bone("Bust_2.R")]
		lever_length = ChestProfile.DYNAMIC.himekoLeverLength
	else:
		spine = rig.find_bone("Bip001-Spine2")
		tips = [rig.find_bone("Ab-L-Breast"), rig.find_bone("Ab-R-Breast")]
	if spine < 0 or -1 in tips:
		return false
	if mode == Mode.SKIN:
		return true
	if mode in [Mode.SHARED, Mode.CONTOUR]:
		return false
	if mode == Mode.COMBINED:
		_build_surface(role, lod)
	var settings: Dictionary = ChestProfile.SURFACE_SETTINGS.duplicate(true)
	settings.damping = profile.damping * ChestProfile.SURFACE_SETTINGS.dampingScale
	settings.maxTravelCm = profile.travel * 100.0
	settings.erase("dampingScale")
	if mode == Mode.DYNAMIC or mode >= Mode.BONE:
		if mask != 0:
			var soft := {}
			if mask & 1:
				soft.restOffsetLocalM = ChestProfile.DYNAMIC.softRestOffsetM
			if mask & 2:
				soft.nonlinearStretch = ChestProfile.DYNAMIC.nonlinearStretch.duplicate(true)
			if mask & 4:
				_volume_enabled = true
				soft.volume = {"depthM": shell_radius, "boundary": "back", "strength": ChestProfile.DYNAMIC.volumeStrength, "separation": [{
					"regions": PackedInt32Array([0, 1]), "axisBones": PackedInt32Array([0, 1]), "gapM": ChestProfile.DYNAMIC.volumeGapM
				}]}
			settings.softBody = soft
		settings.virtualCollisionMode = preload("res://scripts/sim_graphs.gd").vcp_mode(lod)
		_build_arm_shapes(role)
		if not _setup_native(settings):
			return false
		return mask == 0 or soft_stats().get("mask", 0) == mask
	return false

func _build_arm_shapes(role: String) -> void:
	const HandShapes = preload("res://scripts/hand_shapes.gd")
	for side in ["L", "R"]:
		for part in ["UpperArm", "Forearm", "Hand"]:
			var id := rig.find_bone("Bip001-" + side + "-" + part)
			if id < 0:
				_arm_ids.clear()
				return
			_arm_ids.append(id)
	for i in _arm_ids.size():
		if i % 3 != 2:
			var a := rig.get_bone_global_rest(_arm_ids[i]).origin
			var b := rig.get_bone_global_rest(_arm_ids[i + 1]).origin
			var shape := {"type": "taperedCapsule", "source": arm_shapes.size(), "virtualCollisionPointCollisionEnabled": false,
				"height": (rig.global_basis * (b - a)).length(),
				"radius": ChestProfile.BONE_SOLVER.armRadius if i % 3 == 0 else ChestProfile.BONE_SOLVER.forearmRadius,
				"endRadius": ChestProfile.BONE_SOLVER.armEndRadius if i % 3 == 0 else ChestProfile.BONE_SOLVER.forearmEndRadius}
			if i % 3 == 0 and UPPER_ARM.has(role):
				var fit: Array = UPPER_ARM[role]
				var mirror := Vector3(1 if i == 0 else -1, 1, 1)
				var start: Vector3 = fit[0] * mirror
				var end: Vector3 = fit[1] * mirror
				shape.height = start.distance_to(end)
				shape.radius = fit[2]
				shape.endRadius = fit[3]
				_upper_arm_bind.append(Transform3D(Basis(Quaternion(Vector3.UP, start.direction_to(end))), (start + end) * 0.5))
			arm_shapes.append(shape)
			arm_poses.append(Transform3D.IDENTITY)
	for side in ["L", "R"]:
		var hand_shapes = HandShapes.new()
		if not hand_shapes.build(rig, side, arm_shapes.size(), role):
			arm_shapes.clear()
			arm_poses.clear()
			return
		_hands.append(hand_shapes)
		for shape in hand_shapes.shapes:
			arm_shapes.append(shape)
			arm_poses.append(Transform3D.IDENTITY)
	_drivers.resize(arm_shapes.size())
	garment_shapes.assign(arm_shapes)
	for side in 2:
		garment_shapes.append({"type": "sphere", "source": arm_shapes.size() + side, "radius": shell_radius, "virtualCollisionPointCollisionEnabled": false})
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
		if i % 3 != 2:
			var shape_index := i - int(i / 3)
			if i % 3 == 0 and not _upper_arm_bind.is_empty():
				arm_poses[shape_index] = joint.orthonormalized() * _upper_arm_bind[i / 3]
			else:
				arm_poses[shape_index] = Transform3D(Basis(Quaternion(Vector3.UP, (end - p).normalized())), (p + end) * 0.5)
			_drivers[shape_index] = arm_poses[shape_index]
		end = p
	var offset := 4
	for hand in _hands:
		hand.update(rig, world, arm_poses, _drivers, offset)
		offset += hand.shapes.size()

func tune_motion(values: Dictionary) -> bool:
	var next := _bone_defaults.duplicate()
	next.merge(values,true)
	if not bone_solver.set_motion_options({"stiffness":next.stiffness,"damping":next.damping,
			"alpha":next.alpha if next.enabled else 0.0,"angularLimit":next.angle,
			"syncGain":next.sync,"collisionSoftDepthM":next.soft_mm * 0.001}): return false
	if bone_options.get("enabled",true) != next.enabled:
		_reset_next = true
		sync_shift.fill(Vector3.ZERO)
		offsets.fill(Vector3.ZERO)
	bone_options = next
	return true

func _setup_native(settings: Dictionary) -> bool:
	if not Cloth.available() or not ClassDB.class_exists("EzClothBoneSolver"):
		return false
	bone_solver = ClassDB.instantiate("EzClothBoneSolver")
	var arm := Vector3.BACK * lever_length
	var omega := TAU * float(profile.hz)
	var defaults := ChestProfile.BONE_DEFAULTS.duplicate(true)
	defaults.stiffness = pow(omega * DT * ChestProfile.BONE_DEFAULTS.stiffnessFrequencyScale, 2)
	defaults.damping = ChestProfile.BONE_DEFAULTS.dampingScale * profile.damping
	defaults.angle = rad_to_deg(2.0 * asin(profile.travel / (2.0 * lever_length)))
	defaults.soft_mm = ChestProfile.BONE_DEFAULTS.softMm
	defaults.erase("softMm")
	# Derived authored bone settings complete the data defaults above.
	_bone_defaults = defaults
	var sync: Array = ChestProfile.BONE_SOLVER.sync.duplicate(true)
	if not bone_solver.configure(PackedInt32Array([-1, -1]), PackedVector3Array([arm, arm]), {
			"targetFramerate": ChestProfile.BONE_SOLVER.targetFramerate, "windScale": ChestProfile.BONE_SOLVER.windScale,
			"colliders": arm_shapes, "boneRadius": CONTACT_RADIUS, "collisionSubdivisions": ChestProfile.BONE_SOLVER.collisionSubdivisions,
			"syncBones": sync if not arm_shapes.is_empty() else [],
			"maxTipTravelM": profile.travel, "teleportDistance": ChestProfile.BONE_SOLVER.teleportDistance}) or not tune_motion(bone_options):
		return false
	for id in tips:
		# Align the virtual arm with model forward, independent of mirrored joint axes.
		_bind_axes.append(rig.get_bone_global_rest(id).basis.orthonormalized().transposed())
		_inputs.append(Transform3D.IDENTITY)
	if mode == Mode.BONE or mode == Mode.DYNAMIC:
		return true
	# Both chest halves share one native surface solve.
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
	settings.maxTravelCm = ChestProfile.SOLVER.maxTravelCm
	settings.particleRadius = ChestProfile.SOLVER.particleRadiusCm
	settings.contactIterations = ChestProfile.SOLVER.contactIterations
	settings.boundedVirtualContacts = ChestProfile.SOLVER.boundedVirtualContacts
	settings.volumeIterations = ChestProfile.SOLVER.volumeIterations
	settings.stiffness = ChestProfile.SOLVER.stiffness
	settings.damping = ChestProfile.SOLVER.damping
	settings.windScale = ChestProfile.SOLVER.windScale
	_surface_settings = settings.duplicate(true)
	_surface_weights = surface_weights.duplicate()
	pin_distances_cm = preload("res://addons/motion_studio_ezcloth/runtime/profile.gd").anchor_distances_cm(
			surface_rest.slice(0, _surface_weights.size()), _surface_weights)
	var patch := Cloth.new()
	if not patch.configure(vertices, triangles, weights, settings) or not bone_solver.bind_surface(ids, vertices):
		return false
	if mirrored_grid:
		# Separate volume patches share a single spine-driven centre line.
		# Both copies of a row use exactly the same bind point, including the corners.
		_spine_inverse = rig.get_bone_global_rest(spine).affine_inverse()
		var centre_ids := PackedInt32Array()
		var centre_points := PackedVector3Array()
		var bind_origin := rig.get_bone_global_rest(tips[0]).origin
		for row in rows:
			var k := row*columns
			var p := bind_origin+surface_rest[k]
			p.x = 0.0
			_centre_rest.append(p)
			for side in 2:
				centre_ids.append(side*rest.size()+k)
				centre_points.append(p)
		if not bone_solver.bind_surface_pins(centre_ids,centre_points): return false
		if not _bind_reference(patch,settings,{}): return false
	patch.solver.set_collision_set(contacts.sets.get("chest",bone_solver.get_collision_set()))
	if _volume_enabled:
		patch.solver.set_region_separation_enabled(true)
	patches.append(patch)
	return true

# Both halves share the authored mobility coordinate, including after a LOD change.
func graph_depth(i: int) -> float:
	return _surface_weights[i % _surface_weights.size()]

# Both halves share the spine and each uses its own solved joint. Use the
# authored SimMesh gradient, independent of the editable pins and Dist mask.
func _bind_reference(patch, settings: Dictionary, curves: Dictionary) -> bool:
	reference_mode = "rest" if curves.get("use_rest_pos",false) else curves.get("reference_mode","skinned")
	_reference_active = curves.get("ref_enabled",true) or curves.get("min_normal",false)
	if not _reference_active: return true
	_tip_inverse.clear()
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var weights := PackedFloat32Array()
	var shift: Vector3 = settings.get("softBody",{}).get("restOffsetLocalM",Vector3.ZERO)
	for side in 2:
		var origin := rig.get_bone_global_rest(tips[side]).origin
		# Solved joint frames already have the bind rotation removed.
		_tip_inverse.append(Transform3D(Basis.IDENTITY,-origin))
		for j in rest.size():
			var k := side*rest.size()+j
			var w := _surface_weights[j]
			vertices.append(_centre_rest[j/columns] if j%columns == 0 else origin+surface_rest[k]+shift*w)
			indices.append(0)
			indices.append(side+1)
			weights.append(1.0-w)
			weights.append(w)
			var col := j%columns
			var u := surface_rest[k+int(col<columns-1)]-surface_rest[k-int(col>0)]
			var v := surface_rest[k+(columns if j<rest.size()-columns else 0)]-surface_rest[k-(columns if j>=columns else 0)]
			var normal := v.cross(u).normalized()
			normals.append(normal if side == 0 else -normal)
	return patch.solver.bind_reference_skin(vertices,normals,indices,weights)

func apply_surface_graphs(curves: Dictionary) -> bool:
	if not mirrored_grid or patches.is_empty(): return false
	const Graphs = preload("res://scripts/sim_graphs.gd")
	var cfg := _surface_settings.duplicate(true)
	var soft: Dictionary = cfg.get("softBody",{})
	var volume: Dictionary = soft.get("volume",{})
	Graphs.bind_options(cfg,curves)
	if not curves.get("ref_enabled",true): soft.erase("restOffsetLocalM")
	cfg.standardStiffness = curves.get("standard",cfg.standardStiffness)
	cfg.stretchStiffness = curves.get("stretch",ChestProfile.STRETCH_STIFFNESS)
	if not cfg.get("enableStandard",true) or cfg.standardStiffness == 0:
		soft.erase("nonlinearStretch")
	if not volume.is_empty():
		volume.strength = curves.get("volume",ChestProfile.DYNAMIC.surfaceDefaultVolume)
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
		if Graphs.fixed(curves,t,pin_distances_cm[i]): weights[i] = 0
		depths.append(t)
		travel.append(Graphs.travel_cm(curves,t,cfg.maxTravelCm*t))
		mask.append(Graphs.distance_strength(curves,t))
	if curves.has("base") or curves.has("reference_pose") or curves.has("ref_enabled"):
		cfg.travelCm = travel + travel
		cfg.distanceMask = mask + mask
		cfg.weightedTravel = ChestProfile.FLAGS.weightedTravel
		cfg.independentPins = ChestProfile.FLAGS.independentPins
	if curves.has("bend"):
		cfg.springDepth = depths + depths
		var values := PackedFloat32Array()
		for i in 65: values.append(Graphs.sample(curves.bend,i/64.0))
		cfg.bendScaleSamples = values
	Graphs.bind_contact(cfg, curves.get("contact", {}), depths + depths)
	var patch := Cloth.new()
	if not patch.configure(surface_rest,patches[0].triangles,weights + weights,cfg): return false
	if not _bind_reference(patch,cfg,curves): return false
	patch.solver.set_collision_set(contacts.sets.get("chest",bone_solver.get_collision_set()))
	_volume_enabled = soft.has("volume")
	if _volume_enabled: patch.solver.set_region_separation_enabled(true)
	# No active surface constraints means follow the animated targets exactly.
	surface_active = cfg.get("enableStandard",true) and cfg.standardStiffness > 0 or (
		cfg.enableStretch and cfg.stretchStiffness > 0) or cfg.get("enableBend",true) or (
		curves.get("ref_enabled",true) or curves.get("min_normal",false) or _volume_enabled)
	surface_weights = weights
	patches[0] = patch
	set_wind_scale(curves.get("wind_scale",ChestProfile.SOLVER.windScale))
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
	if (contacts.sets.has("chest") or contacts.sets.has("bone")) and not contacts.update_surface(self): return false
	for i in 2:
		base.append(rig.get_bone_pose(tips[i]))
		var anim := world * rig.get_bone_global_pose(tips[i])
		_inputs[i] = Transform3D(anim.basis.orthonormalized() * _bind_axes[i], anim.origin)
	var restart := reset or _reset_next
	var simulate: bool = bone_options.enabled
	if not arm_shapes.is_empty():
		var frame := _inputs[0]
		if restart:
			if not bone_solver.set_driver_poses(_drivers, frame) or bone_solver.advance(_inputs, Vector3.ZERO, DT, true).is_empty():
				return false
		if not bone_solver.set_driver_poses(_drivers, frame):
			return false
	var inputs := _inputs
	# Alpha zero already passes the animation through. Resetting every tick also
	# resets advance_from_bones and prevents the independent surface solve.
	var reset_bones := restart and (not simulate or arm_shapes.is_empty())
	var solved: Array = bone_solver.advance(inputs, (gravity_vector - Vector3.DOWN) * 9.81, DT, reset_bones, _inputs)
	if solved.size() != 2:
		return false
	if mode == Mode.COMBINED:
		var patch = patches[0]
		if mirrored_grid:
			_palette[0] = world * rig.get_bone_global_pose(spine) * _spine_inverse
			if not bone_solver.set_surface_pin_frame(_palette[0]): return false
		if _reference_active and surface_active:
			var skinned := reference_mode == "skinned"
			if skinned:
				for i in 2: _palette[i+1] = solved[i] * _tip_inverse[i]
			if not patch.solver.update_reference_pose(_palette,skinned): return false
		var points: PackedVector3Array = patch.solver.advance_from_bones(bone_solver, _capsules,
				world, Vector3.ZERO, DT, restart) if surface_active else bone_solver.surface_targets()
		if points.size() != 2 * rest.size():
			return false
		patch.points = points
		for i in 2:
			var parent: Transform3D = solved[i]
			_region_shift[i] = patch.solver.get_region_shift(i) if surface_active and _volume_enabled else Vector3.ZERO
			parent.origin += _region_shift[i]
			var first := i * rest.size()
			for k in surface_pins:
				var expected := _palette[0] * _centre_rest[k/columns] if mirrored_grid and k%columns == 0 else parent * surface_rest[first+k]
				pin_error = maxf(pin_error, points[first+k].distance_to(expected))
			_surface_drivers[i] = solved[i]
	if not simulate:
		_reset_next = false
		return true
	for i in 2:
		var joint: Transform3D = solved[i]
		var arm := _inputs[i].basis.z * lever_length
		sync_shift[i] = joint.origin - inputs[i].origin
		# The native output drives both skinning and the rig. Region separation
		# is already in the particle positions for direct surface mapping.
		var translation := joint.origin - _inputs[i].origin
		var delta := joint.basis.z * lever_length - arm + translation
		var rotation := joint.basis * _inputs[i].basis.transposed()
		if not delta.is_finite():
			return false
		var parent := world * rig.get_bone_global_pose(rig.get_bone_parent(tips[i]))
		var pose := base[i]
		var r := parent.basis.orthonormalized()
		pose.basis = r.transposed() * rotation * r * pose.basis
		pose.origin += parent.basis.inverse() * translation
		rig.set_bone_pose(tips[i], pose)
		offsets[i] = _inputs[i].basis.transposed() * delta
	_reset_next = false
	return true

func restore() -> void:
	for i in base.size():
		rig.set_bone_pose(tips[i], base[i])
	base.clear()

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
	if mode == Mode.DYNAMIC or mode >= Mode.BONE:
		return _native_step(reset)
	return false
