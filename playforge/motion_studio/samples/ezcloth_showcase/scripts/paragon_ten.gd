extends "sparrow_rogue.gd"

# Keep the imported APEX render binding, including signed barycentric weights
# and the offset along the face normal. Only the low mesh goes to EzClothSolver.
# Local-space accessories inherit rig rotation only. Fade discontinuous jumps in degrees/s.
const RIG_ROTATION := [0, 0, 0, 0, 0, 0, 1, 1000, 2400, 0.85, 0]
const MOTION := [0, 1, 2, 6, 0, 1, 1, 90, 180, 0, 1]
var _last_shapes := {}
var collider_frames: Array[Transform3D] = []
var main_ns := 0
var rails_ns := 0

const HeroMotion = preload("paragon_motion.gd")
const SimGraphs = preload("res://scripts/sim_graphs.gd")
var graph_curves: Dictionary = {}

func _load_motion(path: String, id: String) -> OdaMotion:
	# An explicit file keeps the historical cross-character benchmark reproducible.
	if not path.is_empty() and not path.ends_with(".motion.json"):
		return super._load_motion(path, id)
	var source := HeroMotion.new()
	var file := path if not path.is_empty() else "res://local/paragon_motions/" + id.get_slice("_", 0) + ".motion.json"
	if not source.setup(id, file):
		last_error = "Missing or invalid Paragon motion: " + file
		return null
	return source

func _build_skeleton_pose(clip_key: String, time: float) -> void:
	if motion is HeroMotion:
		(motion as HeroMotion).pose(self, clip_key, time)
	else:
		super._build_skeleton_pose(clip_key, time)

func load_character(json_path: String, motion_path: String = "") -> bool:
	_last_shapes.clear()
	if not super.load_character(json_path, motion_path):
		return false
	if motion is HeroMotion and not (motion as HeroMotion).bind_rig(bone_names):
		last_error = "Missing required Paragon bone tracks: " + character_id
		_loaded = false
		return false
	# The original secondary chains use a 3-wide rail. Keep that topology
	# and the authored angle limits, with the same clock as the main cloth.
	for chain in strap_chains:
		var opts: Dictionary = chain.cloth.settings.duplicate(true)
		opts.subSteps = 1
		opts.packedConstraints = true
		var rail := Cloth.new()
		var mask := PackedFloat32Array()
		for distance in opts.travelCm:
			mask.append(1.0 if distance > 0 else 0.0)
		if not rail.configure(chain.rest, chain.cloth.triangles, mask, opts):
			last_error = "Cannot configure TEN rail " + str(chain.name)
			_loaded = false
			return false
		chain.cloth = rail
	return true

func _ten_defaults() -> void:
	var hair := "hair" in str(cloak_section.name).to_lower()
	default_settings.merge({
		"targetFramerate": 60, "useFixedTimeStep": true, "subSteps": 1,
		"gravity": {"x": 0.0, "y": 0.0, "z": -981.0},
		"particleMass": 1.0 if hair else 0.03, "particleFriction": 0.42,
		"particleRadius": 0.9 if hair else 0.8, "damping": 0.055 if hair else 0.048,
		"worldDampingLocation": 0.18 if hair else 0.22,
		"worldDampingRotation": 0.22 if hair else 0.28,
		"standardStiffness": 0.98 if hair else 0.94,
		"stretchStiffness": 1.0 if hair else 0.98, "bendStiffness": 0.24 if hair else 0.26,
		"allowedStretch": 0.03 if hair else 0.04, "simulationMethod": SIM_PHASE_P_PROJECT,
		"distanceRootBand": 0.40 if character_id == "sparrow_rogue" else (0.50 if hair else 0.28),
	}, true)
	# The waist hem needs a travel bound through the last row, even on fast turns.
	var waist := character_id == "countess_shogun" and not hair
	if waist:
		default_settings.distanceRootBand = 1.0
		default_settings.travelCapCm = 10.0
		default_settings.damping = 0.97 # Damping per second, not per step.
	sim_settings = default_settings.duplicate(true)
	# Respect small authored ranges at the roots (notably Countess hair)
	# without restoring the uncapped 3 m travel of the Rogue cape.
	for i in sim_travel_cm.size():
		sim_travel_cm[i] = minf(sim_travel_cm[i], sim_raw_max_dist_cm[i])
	sim_default_travel_cm = sim_travel_cm.duplicate()

func reconfigure_cloak_alpha() -> bool:
	# The base loader calls this after decoding the mesh, before marking it ready.
	if not _loaded:
		_ten_defaults()
	# Imported studio presets may contain a different solver or tick rate.
	simulation_method = SIM_PHASE_P_PROJECT
	sim_settings.simulationMethod = simulation_method
	sim_settings.subSteps = 1
	sim_settings.targetFramerate = 60
	sim_settings.useFixedTimeStep = true
	var cfg := sim_settings.duplicate(true)
	# Preserve the original mobility field used by render skinning and cut picking.
	cfg.travelCm = sim_travel_cm
	if cfg.has("travelCapCm"):
		var capped := sim_travel_cm.duplicate()
		for i in capped.size(): capped[i] = minf(capped[i],cfg.travelCapCm)
		cfg.travelCm = capped
	cfg.sourceMotion = true
	cfg.constraintProfile = _profile()
	if cfg.constraintProfile.has("distanceMask"):
		cfg.distanceMask = cfg.constraintProfile.distanceMask
	# 충돌 활성 그래프 마스크가 전달된 경우 TEN 솔버 설정에 그대로 포워딩한다.
	if sim_settings.has("collisionMask"):
		cfg.collisionMask = sim_settings.collisionMask
	var cloth := Cloth.new()
	if cfg.constraintProfile.is_empty() or not cloth.configure(sim_rest, sim_indices, sim_alpha, cfg):
		return false
	cloak_cloth = cloth
	_last_shapes.clear()
	_update_alpha_counts()
	return true

func set_simulation_method(method: int) -> bool:
	# The base studio's other methods require a different solver.
	return method == SIM_PHASE_P_PROJECT

func import_settings_dict(data: Dictionary, reset_sim := false) -> bool:
	if data.get("characterId", character_id) != character_id:
		last_error = "Select the matching Paragon character before loading this preset"
		return false
	return super.import_settings_dict(data, reset_sim)

func step(clip_key: String, time: float, dt: float, reset: bool, enable_straps := true, mapping_mode := MODE_SURFACE) -> bool:
	main_ns = 0
	rails_ns = 0
	if reset:
		_last_shapes.clear()
	if not super.step(clip_key, time, dt, reset, enable_straps, mapping_mode):
		return false
	main_ns = cloak_cloth.solver.read_ns()
	if enable_straps:
		for chain in strap_chains:
			rails_ns += chain.cloth.solver.read_ns()
	return true

func _build_colliders() -> Array:
	var shapes := super._build_colliders()
	# Match the active geometry by sphere IDs, including after a group is
	# toggled. An isolated sphere still needs the angular velocity of its bone.
	var frames: Array[Transform3D] = []
	var current := {}
	for pair in connection_defs:
		var a: int = pair[0]
		var b: int = pair[1]
		if collidable_groups[sphere_defs[a].group] or collidable_groups[sphere_defs[b].group]:
			_add_frame(a, b, shapes, frames, current)
	for i in standalone_ids:
		if collidable_groups[sphere_defs[i].group]:
			_add_frame(i, i, shapes, frames, current)
	_last_shapes = current
	collider_frames = frames
	if not cloak_cloth.solver.set_collider_frames(frames):
		push_error("Invalid Paragon collider frames")
	return shapes

func _add_frame(a: int, b: int, shapes: Array, frames: Array[Transform3D], current: Dictionary) -> void:
	var key := Vector2i(a, b)
	var shape: Array = shapes[current.size()]
	if str(sphere_defs[a].group) == "floor":
		var floor_xf := Transform3D(Basis.IDENTITY, (shape[0] + shape[1]) * 0.5)
		frames.append(floor_xf)
		frames.append(floor_xf)
		current[key] = floor_xf
		return
	var rotation := skin_xforms[sphere_defs[a].bone].basis
	var now := Transform3D(rotation, (shape[0] + shape[1]) * 0.5)
	if stage_xf != Transform3D.IDENTITY:
		now = stage_xf * now
	frames.append(_last_shapes.get(key, now))
	frames.append(now)
	current[key] = now

static func _eval_spring_curve(t: float, curve: Dictionary) -> float:
	var tt := clampf(t, 0.0, 1.0)
	var ry := clampf(float(curve.get("root_y", 1.0)), 0.0, 1.0)
	var mx := clampf(float(curve.get("mid_x", 0.5)), 0.08, 0.92)
	var my := clampf(float(curve.get("mid_y", 1.0)), 0.0, 1.0)
	var ty := clampf(float(curve.get("tip_y", 1.0)), 0.0, 1.0)
	if tt <= mx:
		var u := tt / mx
		var s := u * u * (3.0 - 2.0 * u)
		return lerpf(ry, my, s)
	var u2 := (tt - mx) / (1.0 - mx)
	var s2 := u2 * u2 * (3.0 - 2.0 * u2)
	return lerpf(my, ty, s2)

func _profile() -> Dictionary:
	var count := sim_rest.size()
	var links := PackedFloat32Array()
	var quads := PackedFloat32Array()
	var tethers := PackedFloat32Array()
	var neighbours: Array[Array] = []
	var movable := PackedInt32Array()
	for i in count:
		neighbours.append([])
		movable.append(int(sim_alpha[i] > FIXED_ALPHA_THRESHOLD and (sim_travel_cm[i] > 0 or sim_settings.get("independentPins",false))))
	var mass := float(sim_settings.particleMass)
	var stiffness := float(sim_settings.standardStiffness) if sim_settings.enableStandard else 0.0
	var lat_k := clampf(float(sim_settings.get("lateralStiffness", 1.0)), 0.0, 1.0)
	var std_cv: Dictionary = sim_settings.get("standardCurve", {})
	var str_cv: Dictionary = sim_settings.get("stretchCurve", {})
	var bnd_cv: Dictionary = sim_settings.get("bendCurve", {})
	var opposite := {}
	for k in range(0, sim_indices.size(), 3):
		for j in 3:
			var a := sim_indices[k + j]
			var b := sim_indices[k + (j + 1) % 3]
			var c := sim_indices[k + (j + 2) % 3]
			if mini(a, mini(b, c)) < 0 or maxi(a, maxi(b, c)) >= count:
				return {}
			var key := Vector2i(mini(a, b), maxi(a, b))
			if opposite.has(key):
				_hinge(quads, movable, c, opposite[key], a, b, bnd_cv)
				continue
			opposite[key] = c
			neighbours[a].append(b)
			neighbours[b].append(a)
			var free := movable[a] + movable[b]
			if free and stiffness > 0.0:
				var cm := sim_rest[a].distance_to(sim_rest[b]) * 100.0
				var depth := 0.5 * (sim_depth_t[a] + sim_depth_t[b])
				var k_edge := stiffness * (_eval_spring_curve(depth, std_cv) if not std_cv.is_empty() else 1.0)
				if lat_k < 0.999 and cm > 1e-4:
					var ed := (sim_rest[b] - sim_rest[a]).normalized()
					if absf(ed.y) < 0.5:
						k_edge *= lat_k
				if k_edge > 0.0:
					links.append_array([a, b, cm, k_edge * mass / free])

	# Waist panels and leg panels form separate islands. A tether may only
	# select a pin on the same connected component, even at folded seams.
	var seen := {}
	var stretch := float(sim_settings.stretchStiffness) if sim_settings.enableStretch else 0.0
	for start in count:
		if seen.has(start):
			continue
		var island := [start]
		var pins: Array[int] = []
		seen[start] = true
		var cursor := 0
		while cursor < island.size():
			var i: int = island[cursor]
			cursor += 1
			if not movable[i]:
				pins.append(i)
			for other in neighbours[i]:
				if not seen.has(other):
					seen[other] = true
					island.append(other)
		if pins.is_empty() or stretch <= 0.0:
			continue
		for i in island:
			if not movable[i]:
				continue
			var nearest := -1
			var length := INF
			for pin in pins:
				var d := sim_rest[i].distance_to(sim_rest[pin])
				if d < length:
					length = d
					nearest = pin
			var k_teth := stretch * (_eval_spring_curve(sim_depth_t[i], str_cv) if not str_cv.is_empty() else 1.0)
			if k_teth > 0.0:
				tethers.append_array([nearest, i, length * 100.0 * (1.0 + float(sim_settings.allowedStretch)), k_teth])
	if count < 3:
		return {}
	var normal_cm := sim_travel_cm
	if bool(sim_settings.get("useMaxNormalDist", false)):
		var cap_cm := maxf(0.0, float(sim_settings.get("maxNormalDistCm", 25.0)))
		normal_cm = PackedFloat32Array()
		normal_cm.resize(sim_travel_cm.size())
		for i in sim_travel_cm.size():
			normal_cm[i] = minf(sim_travel_cm[i], cap_cm)
	# Long-chain optimization: keep distance/normal constraints active only near fixed roots.
	var en_dist := bool(sim_settings.get("enableLocalRange", true))
	var is_hair := "hair" in str(cloak_section.name).to_lower()
	var root_band := clampf(float(sim_settings.get("distanceRootBand", 0.40 if character_id == "sparrow_rogue" else (0.50 if is_hair else 0.28))), 0.0, 1.0)
	var dist_mask := PackedFloat32Array()
	dist_mask.resize(count)
	for i in count:
		if not en_dist or not movable[i]:
			dist_mask[i] = 0.0
		else:
			dist_mask[i] = 1.0 if sim_depth_t[i] <= root_band else 0.0
	return {"links": links, "tethers": tethers, "quads": quads, "normalCm": normal_cm,
		"distanceMask": dist_mask,
		"motion": PackedFloat32Array(MOTION), "transferMotion": true,
		"dampingPerSecond": float(sim_settings.damping)}

func _hinge(out: PackedFloat32Array, movable: PackedInt32Array, a: int, b: int, c: int, d: int, bnd_cv: Dictionary = {}) -> void:
	# Opposite vertices a,b share edge c,d. Preserve the signed rest fold,
	# not a flat target. The profile stores inverse centimetres.
	var edge := sim_rest[d] - sim_rest[c]
	var u := sim_rest[a] - sim_rest[c]
	var v := sim_rest[b] - sim_rest[c]
	var n := edge.cross(u)
	var m := v.cross(edge)
	if n.length_squared() < 1e-16 or m.length_squared() < 1e-16:
		return
	var wa := m.length() / (n.length() + m.length())
	var wb := 1.0 - wa
	var center := u * wa + v * wb
	var wd := -center.dot(edge) / edge.length_squared()
	var wc := -1.0 - wd
	var total := wa*wa*movable[a] + wb*wb*movable[b] + wc*wc*movable[c] + wd*wd*movable[d]
	if total < 1e-8:
		return
	var bisector := (n.normalized() + m.normalized()).normalized()
	var inv_area := edge.length_squared() / (n.length() * m.length())
	var curvature := -center.dot(bisector) * inv_area * 0.01
	var bend := float(sim_settings.bendStiffness) if sim_settings.enableBend else 0.0
	if bend <= 0.0:
		return
	if not bnd_cv.is_empty():
		var t_q := 0.25 * (sim_depth_t[a] + sim_depth_t[b] + sim_depth_t[c] + sim_depth_t[d])
		bend *= _eval_spring_curve(t_q, bnd_cv)
	if graph_curves.has("bend"):
		var graph_depth := 0.25 * (sim_depth_t[a] + sim_depth_t[b] + sim_depth_t[c] + sim_depth_t[d])
		bend *= SimGraphs.sample(graph_curves.bend, graph_depth)
	if bend <= 0.0:
		return
	out.append_array([a, b, c, d, wa, wb, wc, wd, -bend * sim_settings.particleMass / total, curvature])
