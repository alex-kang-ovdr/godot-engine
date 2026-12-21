extends RefCounted

# Each independent strip is a 3-column EzCloth sheet. Only orthonormal
# segment poses reach the plate bones, never the stretch of a contact vertex.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const DT := 1.0 / 60.0
const HAIR_BONES := 6
const HAIR_TOP := 1.61
const DEFAULT_GROUP_CURVE := {
	"fixed_end": 0.10,
	"free_start": 0.56,
	"mid_x": 0.34,
	"mid_y": 0.42,
	"free_floor": 0.20,
}

var panels: Array[Dictionary] = []
var skin: Array[Transform3D] = []
var segments := 4
var solve_us := 0.0
var hair_base := 0
var head := -1
var group_tuning: Dictionary = {}

func _init() -> void:
	for kind in ["armor", "tassel", "hair"]:
		group_tuning[kind] = default_group_params(kind)

static func eval_alpha_curve(t: float, curve: Dictionary) -> float:
	var fe := clampf(float(curve.get("fixed_end", 0.10)), 0.0, 0.92)
	var fs := clampf(float(curve.get("free_start", 0.75)), fe + 0.04, 1.0)
	var fl := clampf(float(curve.get("free_floor", 0.08)), 0.0, 0.95)
	if t <= fe:
		return 1.0
	if t >= fs:
		return fl
	var u := (t - fe) / (fs - fe)
	var u_mid := clampf((float(curve.get("mid_x", 0.5 * (fe + fs))) - fe) / (fs - fe), 0.08, 0.92)
	var y_mid := clampf((float(curve.get("mid_y", 0.5 * (1.0 + fl))) - fl) / maxf(1.0 - fl, 0.01), 0.04, 0.96)
	var px := log(0.5) / log(u_mid)
	var s := pow(clampf(u, 0.0, 1.0), px)
	var h := clampf(1.0 - (3.0 * s * s - 2.0 * s * s * s), 0.0, 1.0)
	var py := log(y_mid) / log(0.5)
	return lerpf(fl, 1.0, pow(maxf(h, 0.0), py))

static func sanitize_curve(curve: Dictionary, base: Dictionary) -> Dictionary:
	var fe := clampf(float(curve.get("fixed_end", base.get("fixed_end", 0.10))), 0.0, 0.92)
	var fs := clampf(float(curve.get("free_start", base.get("free_start", 0.56))), fe + 0.04, 1.0)
	var mx := clampf(float(curve.get("mid_x", base.get("mid_x", 0.5 * (fe + fs)))), fe + 0.01, fs - 0.01)
	var my := clampf(float(curve.get("mid_y", base.get("mid_y", 0.42))), 0.0, 1.0)
	var fl := clampf(float(curve.get("free_floor", base.get("free_floor", 0.20))), 0.0, 0.95)
	return {
		"fixed_end": snappedf(fe, 0.001),
		"free_start": snappedf(fs, 0.001),
		"mid_x": snappedf(mx, 0.001),
		"mid_y": snappedf(my, 0.001),
		"free_floor": snappedf(fl, 0.001),
	}

static func default_group_params(kind: String) -> Dictionary:
	var hard := kind == "armor"
	return {
		"enabled": true,
		"enable_standard": true,
		"enable_stretch": true,
		"enable_bend": true,
		"enable_local_range": true,
		"stiffness": 0.99 if hard else 0.90,
		"stretch_stiffness": 1.0,
		"bend_stiffness": 0.96 if hard else 0.16,
		"damping": 0.11 if hard else 0.055,
		"particle_friction": 0.28,
		"local_range_scale": 1.0,
		"gravity_scale": 1.0,
		"wind_scale": 1.0,
		"use_alpha_curve": false,
		"alpha_curve": DEFAULT_GROUP_CURVE.duplicate(true),
	}

func build(actor: RefCounted, divisions: int) -> bool:
	if divisions not in [2, 4]:
		return false
	segments = divisions
	panels.clear()
	head = actor.bone_names.find("head")
	for side in ["l", "r"]:
		# The first shoulder bone stays on the arm. The two hanging ornaments
		# use the solved last plate as their root, so the knots cannot detach.
		if not _chain(actor, "shoulderpad_%02d_SHOGUN_" + side, 2, 5, 0.102):
			return false
		for tag in ["A", "B"]:
			if not _chain(actor, "shoulderpad_tassle" + tag + "_%02d_SHOGUN_" + side, 1, 2, 0.012, "tassel"):
				return false
		if not _chain(actor, "hip_flap_%02d_SHOGUN_" + side, 1, 3, 0.065):
			return false
	for part in ["fr", "bk"]:
		if not _chain(actor, "loincloth_" + part + "_SHOGUN_%02d", 1, 6 if part == "fr" else 4, 0.075):
			return false
	return _hair(actor)

func _chain(actor: RefCounted, pattern: String, start: int, end: int, width: float, kind := "armor") -> bool:
	var ids := PackedInt32Array()
	for j in range(start, end + 1):
		var id: int = actor.bone_names.find(pattern % j)
		if id < 0:
			return false
		ids.append(id)
	var root: Vector3 = actor.bone_rest[ids[0]]
	var tip: Vector3 = actor.bone_rest[ids[-1]]
	tip += tip - actor.bone_rest[ids[-2]]
	var transverse := Vector3.RIGHT if "loincloth" in pattern or kind == "tassel" else Vector3.BACK
	return _sheet(kind, actor.bone_parents[ids[0]], ids, root, tip, transverse, width)

func _build_panel_cloth(kind: String, root: Vector3, tip: Vector3, transverse: Vector3, width: float, divisions: int, gt: Dictionary) -> Dictionary:
	var hard := kind == "armor"
	var side := transverse.slide(root.direction_to(tip)).normalized() * width
	var rest := PackedVector3Array()
	var mask := PackedFloat32Array()
	var travel := PackedFloat32Array()
	var use_curve := bool(gt.get("use_alpha_curve", false))
	var curve: Dictionary = gt.get("alpha_curve", DEFAULT_GROUP_CURVE)
	var fe := clampf(float(curve.get("fixed_end", 0.10)), 0.0, 0.92)
	var en_range := bool(gt.get("enable_local_range", true))
	var range_scale := clampf(float(gt.get("local_range_scale", 1.0)), 0.2, 3.0)
	var range_cm := root.distance_to(tip) * (22.0 if hard else 62.0) * range_scale
	for row in divisions + 1:
		var t := float(row) / divisions
		var p := root.lerp(tip, t)
		var m := 0.0 if row == 0 else 1.0
		var tr := t * range_cm
		if use_curve:
			if row == 0 or t <= fe + 0.002:
				m = 0.0
				tr = 0.0
			else:
				var s := eval_alpha_curve(t, curve)
				var mob := clampf(1.0 - s, 0.0, 1.0)
				if mob <= 0.04:
					m = 0.0
					tr = 0.0
				else:
					m = mob
					tr = t * range_cm * (0.15 + 0.85 * mob)
		if not en_range and m > 0.0:
			tr = 500.0
		for lane in [-1, 0, 1]:
			rest.append(p + side * lane)
			mask.append(m)
			travel.append(tr)
	var cloth := Cloth.new()
	var config := {
		"travelCm": travel,
		"targetFramerate": 60,
		"useFixedTimeStep": true,
		"subSteps": 3,
		"enableStandard": bool(gt.get("enable_standard", true)),
		"enableStretch": bool(gt.get("enable_stretch", true)),
		"enableBend": bool(gt.get("enable_bend", true)),
		"standardStiffness": clampf(float(gt.get("stiffness", 0.99 if hard else 0.9)), 0.0, 1.0),
		"stretchStiffness": clampf(float(gt.get("stretch_stiffness", 1.0)), 0.0, 1.0),
		"bendStiffness": clampf(float(gt.get("bend_stiffness", 0.96 if hard else 0.16)), 0.0, 1.0),
		"allowedStretch": 0.012 if hard else 0.045,
		"damping": clampf(float(gt.get("damping", 0.11 if hard else 0.055)), 0.0, 1.0),
		"worldDampingLocation": 0.28,
		"worldDampingRotation": 0.28,
		"particleRadius": 0.7 if hard else 0.45,
		"particleFriction": clampf(float(gt.get("particle_friction", 0.28)), 0.0, 1.0),
		"fixedVertexAlpha": 10,
	}
	if not cloth.configure(rest, Cloth.grid_indices(3, divisions + 1), mask, config):
		return {}
	return {"rest": rest, "mask": mask, "cloth": cloth}

func _sheet(kind: String, parent: int, ids: PackedInt32Array, root: Vector3, tip: Vector3, transverse: Vector3, width: float) -> bool:
	var hard := kind == "armor"
	var divisions := segments if hard else 2
	var gt: Dictionary = group_tuning.get(kind, default_group_params(kind))
	var built := _build_panel_cloth(kind, root, tip, transverse, width, divisions, gt)
	if built.is_empty():
		return false
	panels.append({
		"kind": kind,
		"ids": ids,
		"parent": parent,
		"root": root,
		"tip": tip,
		"transverse": transverse,
		"width": width,
		"rest": built.rest,
		"mask": built.mask,
		"points": built.rest,
		"cloth": built.cloth,
		"divisions": divisions,
	})
	return true

func set_group_tuning(kind: String, cfg: Dictionary, use_curve: bool, curve: Dictionary) -> bool:
	if kind not in ["armor", "tassel", "hair"]:
		return false
	var prev: Dictionary = group_tuning.get(kind, default_group_params(kind)).duplicate(true)
	var next: Dictionary = prev.duplicate(true)
	for key in ["enabled", "enable_standard", "enable_stretch", "enable_bend", "enable_local_range", "stiffness", "stretch_stiffness", "bend_stiffness", "damping", "particle_friction", "local_range_scale", "gravity_scale", "wind_scale"]:
		if not cfg.has(key):
			continue
		if key in ["enabled", "enable_standard", "enable_stretch", "enable_bend", "enable_local_range"]:
			next[key] = bool(cfg[key])
		elif key == "local_range_scale":
			next[key] = clampf(float(cfg[key]), 0.2, 3.0)
		elif key == "gravity_scale":
			next[key] = clampf(float(cfg[key]), 0.0, 2.0)
		elif key == "wind_scale":
			next[key] = clampf(float(cfg[key]), 0.0, 2.5)
		else:
			next[key] = clampf(float(cfg[key]), 0.0, 1.0)
	next["use_alpha_curve"] = use_curve
	next["alpha_curve"] = sanitize_curve(curve, prev.get("alpha_curve", DEFAULT_GROUP_CURVE))
	var rebuild := use_curve != bool(prev.get("use_alpha_curve", false))
	if not rebuild:
		for key in ["enable_standard", "enable_stretch", "enable_bend", "enable_local_range"]:
			if bool(next.get(key, true)) != bool(prev.get(key, true)):
				rebuild = true
				break
	if not rebuild:
		for key in ["stiffness", "stretch_stiffness", "bend_stiffness", "damping", "particle_friction", "local_range_scale"]:
			if not is_equal_approx(float(next[key]), float(prev[key])):
				rebuild = true
				break
	if not rebuild and use_curve:
		var pc: Dictionary = prev.get("alpha_curve", DEFAULT_GROUP_CURVE)
		var nc: Dictionary = next["alpha_curve"]
		for key in ["fixed_end", "free_start", "mid_x", "mid_y", "free_floor"]:
			if not is_equal_approx(float(nc[key]), float(pc[key])):
				rebuild = true
				break
	if rebuild:
		var staged: Array[Dictionary] = []
		for i in panels.size():
			var panel: Dictionary = panels[i]
			if panel.kind != kind:
				continue
			var built := _build_panel_cloth(kind, panel.root, panel.tip, panel.transverse, panel.width, panel.divisions, next)
			if built.is_empty():
				return false
			staged.append({"index": i, "built": built})
		for item in staged:
			var p: Dictionary = panels[int(item.index)]
			var b: Dictionary = item.built
			p.rest = b.rest
			p.mask = b.mask
			p.points = b.rest
			p.cloth = b.cloth
	group_tuning[kind] = next
	return true

func reset_group(kind: String) -> bool:
	if kind not in ["armor", "tassel", "hair"]:
		return false
	var def := default_group_params(kind)
	return set_group_tuning(kind, def, false, def.alpha_curve)

func get_group_telemetry(kind: String) -> Dictionary:
	var gt: Dictionary = group_tuning.get(kind, default_group_params(kind))
	var p_cnt := 0
	var b_cnt := 0
	var s_cnt := 0
	var max_rows := 0
	var lock_cnt := 0
	var act_cnt := 0
	for panel in panels:
		if panel.kind != kind:
			continue
		s_cnt += 1
		b_cnt += (panel.ids as PackedInt32Array).size()
		var mask: PackedFloat32Array = panel.get("mask", PackedFloat32Array())
		p_cnt += mask.size()
		max_rows = maxi(max_rows, int(panel.divisions) + 1)
		for m in mask:
			if m <= 0.04:
				lock_cnt += 1
			else:
				act_cnt += 1
	return {
		"enabled": bool(gt.get("enabled", true)),
		"enable_standard": bool(gt.get("enable_standard", true)),
		"enable_stretch": bool(gt.get("enable_stretch", true)),
		"enable_bend": bool(gt.get("enable_bend", true)),
		"enable_local_range": bool(gt.get("enable_local_range", true)),
		"stiffness": float(gt.get("stiffness", 0.9)),
		"bend_stiffness": float(gt.get("bend_stiffness", 0.16)),
		"stretch_stiffness": float(gt.get("stretch_stiffness", 1.0)),
		"damping": float(gt.get("damping", 0.055)),
		"local_range_scale": float(gt.get("local_range_scale", 1.0)),
		"particle_friction": float(gt.get("particle_friction", 0.28)),
		"gravity_scale": float(gt.get("gravity_scale", 1.0)),
		"wind_scale": float(gt.get("wind_scale", 1.0)),
		"use_alpha_curve": bool(gt.get("use_alpha_curve", false)),
		"alpha_curve": (gt.get("alpha_curve", DEFAULT_GROUP_CURVE) as Dictionary).duplicate(true),
		"particles": p_cnt,
		"bones": b_cnt,
		"strands": s_cnt,
		"rows": max_rows,
		"locked_count": lock_cnt,
		"active_count": act_cnt,
	}

func step(actor: RefCounted, wind: Vector3, gravity: float, reset: bool) -> bool:
	skin = actor.skin_xforms.duplicate()
	for i in HAIR_BONES:
		skin.append(skin[head])
	solve_us = 0.0
	for panel in panels:
		var xf := skin[panel.parent]
		var targets: PackedVector3Array = xf * panel.rest
		var gt: Dictionary = group_tuning.get(panel.kind, default_group_params(panel.kind))
		if not bool(gt.get("enabled", true)):
			panel.points = targets
			continue
		var cloth: Cloth = panel.cloth
		var frame := Transform3D(xf.basis, targets[1])
		var g_scale := gravity * float(gt.get("gravity_scale", 1.0))
		var w_scale := (0.35 if panel.kind == "armor" else 1.0) * float(gt.get("wind_scale", 1.0))
		cloth.acceleration = Vector3.DOWN * 9.81 * g_scale + wind * w_scale
		var start := Time.get_ticks_usec()
		if not cloth.step(targets, frame, actor.active_shapes, DT, reset):
			return false
		solve_us += Time.get_ticks_usec() - start
		panel.points = cloth.points
		_pose(panel, targets, xf)
	return true

func _pose(panel: Dictionary, targets: PackedVector3Array, xf: Transform3D) -> void:
	var hard: bool = panel.kind == "armor"
	var points: PackedVector3Array = panel.points
	var poses: Array[Transform3D] = []
	var anchor := targets[1]
	var previous := Quaternion.IDENTITY
	for k in panel.divisions:
		var a: int = k * 3
		var axis := targets[a+1].direction_to(targets[a+4])
		# Average all three rails to avoid rotating an entire plate around a
		# single particle caught on the arm. Keep adjacent hinges continuous.
		var delta := Vector3.ZERO
		for j in 3:
			delta += points[a+j+3] - points[a+j]
		var q := Quaternion.IDENTITY if delta.is_zero_approx() else Quaternion(axis, delta.normalized())
		q = _limit(Quaternion.IDENTITY, q, 14.0 if hard else 38.0)
		if k > 0:
			q = _limit(previous, q, 5.0 if hard else 24.0)
		previous = q
		var turn := Basis(q)
		poses.append(Transform3D(turn, anchor - turn * targets[a+1]) * xf)
		anchor += turn * (targets[a+4] - targets[a+1])
	var ids: PackedInt32Array = panel.ids
	for j in ids.size():
		var section := mini(floori(float(j) * poses.size() / ids.size()), poses.size()-1)
		skin[ids[j]] = poses[section]

static func _limit(from: Quaternion, to: Quaternion, degrees: float) -> Quaternion:
	var angle := from.angle_to(to)
	return from.slerp(to, deg_to_rad(degrees) / angle).normalized() if angle > deg_to_rad(degrees) else to

# Top cards and headgear retain their original head/neck weights. Six new
# palette slots cover the free tips at the nape and beside the two cheeks.
func _hair(actor: RefCounted) -> bool:
	hair_base = actor.bone_names.size()
	if head < 0:
		return false
	for lane in [-1, 0, 1]:
		var start := Vector3(lane * 0.062, HAIR_TOP, -0.065 if lane == 0 else 0.018)
		var tip := start + Vector3(lane * 0.008, -0.105, -0.012)
		var id: int = hair_base + 2 * (lane + 1)
		if not _sheet("hair", head, PackedInt32Array([id, id+1]), start, tip,
				Vector3.RIGHT if lane == 0 else Vector3.BACK, 0.018):
			return false
	return true

func bind_hair(data: Dictionary) -> void:
	data.bone_count += HAIR_BONES
	for section in data.sections:
		if section.name not in ["M09_Hair", "M12_Hair_under_back", "M13_Hair_under_sides"]:
			continue
		var bones: PackedInt32Array = section.bones.duplicate()
		var weights: PackedFloat32Array = section.weights.duplicate()
		for i in section.vertices.size():
			var p: Vector3 = section.vertices[i]
			if p.y >= HAIR_TOP:
				continue
			var lane := 1 if section.name == "M12_Hair_under_back" or (p.z < -0.02 and absf(p.x) < 0.05) else (0 if p.x < 0 else 2)
			var depth := clampf((HAIR_TOP - p.y) / 0.105, 0.0, 1.0)
			var blend := smoothstep(0.0, 0.6, depth)
			var tip := smoothstep(0.35, 1.0, depth)
			var sum := weights[4*i] + weights[4*i+1]
			if sum < 0.00001:
				continue
			for k in 2:
				weights[4*i+k] *= (1.0 - blend) / sum
			bones[4*i+2] = hair_base + lane*2
			bones[4*i+3] = hair_base + lane*2 + 1
			weights[4*i+2] = blend * (1.0 - tip)
			weights[4*i+3] = blend * tip
		section.bones = bones
		section.weights = weights
