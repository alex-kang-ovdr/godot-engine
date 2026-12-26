extends RefCounted

const WetLoad = preload("res://scripts/wet_load.gd")

# Each independent strip is a 3-column EzCloth sheet. Only orthonormal
# segment poses reach the plate bones, never the stretch of a contact vertex.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const SimGraphs = preload("res://scripts/sim_graphs.gd")
const DT := 1.0 / 60.0
const HAIR_BONES := 10
const HAIR_TOP := 1.63
const DEFAULT_GROUP_CURVE := {
	"fixed_end": 0.10,
	"free_start": 0.56,
	"mid_x": 0.34,
	"mid_y": 0.42,
	"free_floor": 0.20,
}
const DEFAULT_SPRING_CURVE := {
	"root_y": 1.0,
	"mid_x": 0.5,
	"mid_y": 1.0,
	"tip_y": 1.0,
}
const SPRING_CURVE_KEYS := ["standard_curve", "stretch_curve", "bend_curve", "stitch_curve", "local_range_curve", "collision_curve"]
# 로인클로스 기본 충돌 활성 그래프: 가랑이/뿌리(row 1, t=0.25~0.33)는 비활성(<0.5), 하단(rows 2..end)은 활성(>=0.5).
const DEFAULT_LOINCLOTH_COLLISION_CURVE := {
	"root_y": 0.0,
	"mid_x": 0.42,
	"mid_y": 0.52,
	"tip_y": 1.0,
}

var panels: Array[Dictionary] = []
var skin: Array[Transform3D] = []
var segments := 4
var solve_us := 0.0
var hair_base := 0
var head := -1
var group_tuning: Dictionary = {}
var graph_overrides: Dictionary = {}
var graph_active_part := ""
var graph_active := ""
# LayeredSpring 런타임 제어 플래그 및 허리천(내곽 참조 메시) 휴지 캐시.
var layered_enabled := true
var _waist_rest := PackedVector3Array()
var _waist_indices := PackedInt32Array()
var _last_layered_stats := {}
# 다리 사이 앞/뒤 단단한 갑옷(loincloth_fr/bk) 전용 안전거리·자유 굽힘 상수.
const LOINCLOTH_REST_STANDOFF_DEG := 5.0   # 기본 포즈에서도 외곽으로 5도 세워 안전거리 확보
const LOINCLOTH_WORLD_MAX_ELEV_DEG := 95.0 # 월드 수평(90도) + 5도 여유까지 허용
const LOINCLOTH_PELVIS_MAX_DEG := 142.0    # Sprint_Fwd 골반 전경 시에도 월드 수평까지 들리도록 골반 기준 상한 확보
const LOINCLOTH_HINGE_MAX_DEG := 32.0      # 뿌리부터 수평까지 자연스럽게 휘어지는 인접 관절 굽힘 한계
const LOINCLOTH_LEG_MARGIN_M := 0.006      # 실제 허벅지/종아리 메시 표면 대비 최소 6mm 안전 간격
var _leg_bones := {}
var _actor_sections: Array = []

func _init() -> void:
	for kind in ["armor", "tassel", "hair"]:
		group_tuning[kind] = default_group_params(kind)
		graph_overrides[kind] = {}

func set_graphs(kind: String, curves: Dictionary, active: String) -> bool:
	if kind not in ["armor", "tassel", "hair"]:
		return false
	var next := {}
	for key in ["base", "reference_pose", "bend"]:
		if curves.has(key):
			var curve: Variant = curves[key]
			if not curve is Dictionary or not curve.has("points") or not curve.points is Array or curve.points.size() < 3 or curve.points.size() > 5:
				return false
			next[key] = curve.duplicate(true)
	for param in SimGraphs.PARAMS:
		if curves.has(param): next[param] = curves[param]
	var tuned: Dictionary = group_tuning[kind]
	var prev_graphs: Dictionary = graph_overrides[kind]
	graph_overrides[kind] = next
	if not set_group_tuning(kind, {}, tuned.get("use_alpha_curve", false), tuned.get("alpha_curve", DEFAULT_GROUP_CURVE), true):
		graph_overrides[kind] = prev_graphs
		return false
	graph_active_part = kind
	graph_active = active if active in ["", "base", "reference_pose", "bend"] else ""
	return true

# On the three-column grid, every edge midpoint and hinge centroid falls
# on a quarter-row. Bake both authored and interactive curves at those sites.
func _spring_samples(config: Dictionary, kind: String, divisions: int, gt: Dictionary) -> void:
	var curves: Dictionary = graph_overrides.get(kind, {})
	var steps := 4 * divisions
	for spec in [["stretch", ""], ["bend", "bend"]]:
		var authored: Dictionary = gt.get(spec[0] + "_curve", DEFAULT_SPRING_CURVE)
		if not curves.has(spec[1]) and _is_flat_spring_curve(authored): continue
		if not config.has("springDepth"):
			var depth := PackedFloat32Array()
			for row in divisions + 1:
				for lane in 3: depth.append(float(row) / divisions)
			config.springDepth = depth
		var samples := PackedFloat32Array()
		for i in steps + 1:
			var t := float(i) / steps
			var factor := _graph_value(kind, spec[1], t)
			var scale := eval_spring_curve(t, authored) * factor
			samples.append(clampf(scale, 0.0, 1.0))
		config[spec[0] + "ScaleSamples"] = samples

func _graph_value(kind: String, key: String, t: float) -> float:
	var curves: Dictionary = graph_overrides.get(kind, {})
	return SimGraphs.sample(curves[key], t) if curves.has(key) else 1.0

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

static func sanitize_spring_curve(curve: Dictionary, base: Dictionary = DEFAULT_SPRING_CURVE) -> Dictionary:
	var ry := clampf(float(curve.get("root_y", base.get("root_y", 1.0))), 0.0, 1.0)
	var mx := clampf(float(curve.get("mid_x", base.get("mid_x", 0.5))), 0.08, 0.92)
	var my := clampf(float(curve.get("mid_y", base.get("mid_y", 1.0))), 0.0, 1.0)
	var ty := clampf(float(curve.get("tip_y", base.get("tip_y", 1.0))), 0.0, 1.0)
	return {
		"root_y": snappedf(ry, 0.001),
		"mid_x": snappedf(mx, 0.001),
		"mid_y": snappedf(my, 0.001),
		"tip_y": snappedf(ty, 0.001),
	}

static func eval_spring_curve(t: float, curve: Dictionary) -> float:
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

static func mean_spring_curve(curve: Dictionary) -> float:
	var acc := 0.0
	for s in [0.0, 0.25, 0.5, 0.75, 1.0]:
		acc += eval_spring_curve(s, curve)
	return acc * 0.2

# 스프링/충돌 그래프가 전체 구간 1.0 평탄 기본값인지 판정한다.
static func _is_flat_spring_curve(curve: Dictionary) -> bool:
	return absf(float(curve.get("root_y", 1.0)) - 1.0) < 0.001 and absf(float(curve.get("mid_y", 1.0)) - 1.0) < 0.001 and absf(float(curve.get("tip_y", 1.0)) - 1.0) < 0.001

# 그래프(collision_curve)와 토글/강도 값을 입자별 0/1 충돌 활성 마스크(>=0.5 활성)로 변환한다.
static func _compute_collision_mask(gt: Dictionary, mask: PackedFloat32Array, divisions: int, is_loincloth: bool) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(mask.size())
	var en_col := bool(gt.get("enable_collision", true))
	var col_act := clampf(float(gt.get("collision_active", 1.0)), 0.0, 1.0)
	var raw_cv: Dictionary = gt.get("collision_curve", DEFAULT_SPRING_CURVE)
	# 로인클로스는 사용자가 그래프를 직접 수정하기 전까지 뿌리(row 1) 비활성 기본 그래프를 자동 적용한다.
	var eff_cv: Dictionary = DEFAULT_LOINCLOTH_COLLISION_CURVE if (is_loincloth and not bool(gt.get("collision_curve_custom", false)) and _is_flat_spring_curve(raw_cv)) else raw_cv
	for row in divisions + 1:
		var t := float(row) / float(maxi(divisions, 1))
		var active_row := en_col and (eval_spring_curve(t, eff_cv) * col_act >= 0.5)
		for lane in 3:
			var idx := row * 3 + lane
			if idx < mask.size():
				out[idx] = 1.0 if (active_row and mask[idx] > 0.04) else 0.0
	return out

# 각 강체 세그먼트(k: row k->k+1)의 하단 파티클 행이 충돌 활성 상태인지 계산한다.
static func _build_seg_col_active(col_mask: PackedFloat32Array, divisions: int) -> Array[bool]:
	var out: Array[bool] = []
	out.resize(divisions)
	for k in divisions:
		var base := (k + 1) * 3
		var on := false
		for lane in 3:
			if base + lane < col_mask.size() and col_mask[base + lane] >= 0.5:
				on = true
				break
		out[k] = on
	return out

static func default_group_params(kind: String) -> Dictionary:
	var hard := kind == "armor"
	return {
		"enabled": true,
		"enable_standard": true,
		"enable_stretch": true,
		"enable_bend": true,
		"enable_stitch": false,
		"enable_local_range": true,
		"enable_collision": true,
		"collision_active": 1.0,
		"stiffness": 0.99 if hard else 0.90,
		"lateral_stiffness": 1.0,
		"shear_stiffness": 1.0,
		"stretch_limit": 1.0,
		"compression_limit": 1.0,
		"standard_use_substep": false,
		"stretch_stiffness": 1.0,
		"allowed_stretch": 0.012 if hard else 0.045,
		"stretch_rigid_factor": 0.0,
		"stretch_use_substep": false,
		"bend_stiffness": 0.96 if hard else 0.16,
		"bend_curvature": 1.0,
		"bend_flatness": 0.0,
		"bend_max_angle_deg": 180.0,
		"bend_use_substep": false,
		"stitch_stiffness": 0.0,
		"allowed_stitch_distance": 0.05,
		"stitch_use_substep": false,
		"damping": 0.11 if hard else 0.055,
		"particle_friction": 0.28,
		"particle_radius": 0.7 if hard else 0.45,
		"world_damp_loc": 0.28,
		"world_damp_rot": 0.28,
		"local_range_scale": 1.0,
		"local_range_max_cm": -1.0,
		"local_range_stiffness": 0.016,
		"use_min_normal_dist": false,
		"min_normal_dist": -0.04,
		"use_max_normal_dist": false,
		"max_normal_dist": 0.25,
		"normal_stiffness": 1.0,
		"pin_mode": 0,
		"fixed_vertex_alpha": 10,
		"top_pin_band": 0.10,
		"particle_mass": 15.0,
		"double_sided": true,
		"dummy_bone_length": 0.0,
		"limit_angle": 180.0,
		"use_mesh_topology": true,
		"use_substep_collidable": true,
		"use_fixed_timestep": true,
		"target_framerate": 60.0,
		"teleport_velocity": 1500.0,
		"reset_after_teleport": true,
		"slow_motion_factor": 1.0,
		"use_blend_translation": false,
		"min_translation_blend": 0.0,
		"max_translation_blend": 1.0,
		"simulation_method": 0,
		"iterations": 3,
		"substeps": 3,
		"gravity_scale": 1.0,
		"wind_scale": 1.0,
		"use_alpha_curve": false,
		"alpha_curve": DEFAULT_GROUP_CURVE.duplicate(true),
		"standard_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"stretch_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"bend_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"stitch_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"local_range_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"collision_curve": DEFAULT_SPRING_CURVE.duplicate(true),
		"collision_curve_custom": false,
		"root_bones": [],
	}

func build(actor: RefCounted, divisions: int) -> bool:
	if divisions not in [2, 4]:
		return false
	segments = divisions
	panels.clear()
	head = actor.bone_names.find("head")
	# 허리천(144정점, 4개 아일랜드) 휴지 좌표/인덱스를 LayeredSpring 내곽 참조로 캐시한다.
	_waist_rest = actor.sim_rest.duplicate()
	_waist_indices = actor.sim_indices.duplicate()
	# 로인클로스 갑옷-다리 충돌 검수/보정용 다리 본 인덱스와 메시 섹션 참조를 캐시한다.
	_actor_sections = actor.sections
	_leg_bones.clear()
	for bname in ["thigh_l", "calf_l", "foot_l", "thigh_r", "calf_r", "foot_r"]:
		var bi: int = actor.bone_names.find(bname)
		if bi >= 0:
			_leg_bones[bname] = bi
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
		# 후면 로인클로스 판은 좌우로 최대 ±0.091m까지 퍼지므로 폭을 넓혀 맞춘다.
		var w := 0.075 if part == "fr" else 0.085
		if not _chain(actor, "loincloth_" + part + "_SHOGUN_%02d", 1, 6 if part == "fr" else 4, w):
			return false
	var ok_hair := _hair(actor)
	if ok_hair:
		for kind in ["armor", "tassel", "hair"]:
			group_tuning[kind]["root_bones"] = _default_root_bones(kind)
		# 모든 패널과 허리천 참조가 준비된 뒤 계층별 LayeredSpring 바인딩을 수행한다.
		_bind_all_layered()
	return ok_hair

func _default_root_bones(kind: String) -> Array:
	var out: Array = []
	for panel in panels:
		if panel.kind != kind:
			continue
		var labels: Array = panel.get("bone_labels", [])
		if not labels.is_empty():
			var b0 := str(labels[0])
			if not out.has(b0):
				out.append(b0)
	return out

func _available_root_bones(kind: String) -> Array:
	var out: Array = []
	var seen := {}
	var max_len := 0
	for panel in panels:
		if panel.kind == kind:
			max_len = maxi(max_len, (panel.get("all_ids", panel.ids) as PackedInt32Array).size())
	for depth in range(maxi(0, max_len - 1)):
		for panel in panels:
			if panel.kind != kind:
				continue
			var labels: Array = panel.get("bone_labels", [])
			var rests: Array = panel.get("bone_rests", [])
			if depth >= labels.size() - 1:
				continue
			var bn := str(labels[depth])
			if seen.has(bn):
				continue
			seen[bn] = true
			var ry := (rests[depth] as Vector3).y if depth < rests.size() else 0.0
			out.append({"id": bn, "label": bn, "depth": depth, "y": snappedf(ry, 0.001), "is_default": depth == 0})
	return out

func _chain(actor: RefCounted, pattern: String, start: int, end: int, width: float, kind := "armor") -> bool:
	var ids := PackedInt32Array()
	var labels: Array = []
	var rests: Array = []
	var parents: Array = []
	for j in range(start, end + 1):
		var bname := pattern % j
		var id: int = actor.bone_names.find(bname)
		if id < 0:
			return false
		ids.append(id)
		labels.append(bname)
		rests.append(actor.bone_rest[id])
		parents.append(actor.bone_parents[id])
	var root: Vector3 = actor.bone_rest[ids[0]]
	var tip: Vector3 = actor.bone_rest[ids[-1]]
	var tail_dir: Vector3 = actor.bone_rest[ids[-1]] - actor.bone_rest[ids[-2]]
	if "loincloth_fr" in pattern:
		# 앞쪽 로인클로스 실제 렌더 메시 하단(y≈0.779)까지 스트립을 연장한다.
		tip += tail_dir.normalized() * 0.126
	elif "loincloth_bk" in pattern:
		# 뒤쪽 로인클로스 실제 렌더 메시 하단(y≈0.936)까지 스트립을 연장한다.
		tip += tail_dir.normalized() * 0.098
	else:
		tip += tail_dir
	var transverse := Vector3.RIGHT if "loincloth" in pattern or kind == "tassel" else Vector3.BACK
	return _sheet(kind, actor.bone_parents[ids[0]], ids, root, tip, transverse, width, labels, rests, parents)

func _build_panel_cloth(kind: String, root: Vector3, tip: Vector3, transverse: Vector3, width: float, divisions: int, gt: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var hard := kind == "armor"
	var is_loincloth := bool(opts.get("is_loincloth", false))
	var outward_sign := float(opts.get("outward_sign", 0.0))
	var standoff_deg := float(opts.get("rest_standoff_deg", 0.0))
	var side := transverse.slide(root.direction_to(tip)).normalized() * width
	var bind_rest := PackedVector3Array()
	var mask := PackedFloat32Array()
	var travel := PackedFloat32Array()
	var dist_mask := PackedFloat32Array()
	var use_curve := bool(gt.get("use_alpha_curve", false))
	var curve: Dictionary = gt.get("alpha_curve", DEFAULT_GROUP_CURVE)
	var fe := clampf(float(curve.get("fixed_end", 0.10)), 0.0, 0.92)
	var en_range := bool(gt.get("enable_local_range", true))
	var range_scale := clampf(float(gt.get("local_range_scale", 1.0)), 0.2, 3.0)
	var rng_cv: Dictionary = gt.get("local_range_curve", DEFAULT_SPRING_CURVE)
	# 로인클로스 갑옷은 Sprint_Fwd 골반 전경 시에도 수평까지 크게 스윙할 수 있도록 이동 반경을 넓힌다.
	var range_factor := 220.0 if is_loincloth else (22.0 if hard else 62.0)
	var range_cm := root.distance_to(tip) * range_factor * range_scale
	var curves: Dictionary = graph_overrides.get(kind,{})
	var root_rows := maxi(1, int(ceil(float(divisions) * 0.4)))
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
		if SimGraphs.fixed(curves,t):
			m = 0.0
			tr = 0.0
		if en_range and m > 0.0:
			tr = SimGraphs.travel_cm(curves,t,maxf(tr * eval_spring_curve(t, rng_cv), 0.05))
		if not en_range and m > 0.0:
			tr = 500.0
		# 로인클로스 갑옷은 뿌리부터 자유롭게 휘어지도록 근위부 거리 제한(distanceMask)을 해제한다.
		var dm := 0.0 if is_loincloth else (1.0 if (en_range and m > 0.0 and (divisions < 3 or row <= root_rows)) else 0.0)
		for lane in [-1, 0, 1]:
			bind_rest.append(p + side * lane)
			mask.append(m)
			travel.append(tr)
			dist_mask.append(dm * SimGraphs.distance_strength(curves,t))
	var rest := bind_rest.duplicate()
	if is_loincloth and absf(standoff_deg) > 0.001 and absf(outward_sign) > 0.001:
		# 오른손 Y-up 기준: +X축 주위 -각도(fr)는 +Z 전방 외곽, +각도(bk)는 -Z 후방 외곽으로 기울인다.
		# 0행(고정 핀)은 root + lane*side 로 회전축(+X) 위에 놓여 바인드 좌표와 오차 0.0000m를 유지한다.
		var standoff_axis := transverse.normalized()
		var q_standoff := Quaternion(standoff_axis, deg_to_rad(-standoff_deg * outward_sign))
		for i in bind_rest.size():
			rest[i] = root + q_standoff * (bind_rest[i] - root)
	var raw_bend := float(gt.get("bend_stiffness", 0.96 if hard else 0.16))
	# 앞/뒤 로인클로스가 철판이 아닌 묵직한 두꺼운 가죽처럼 휘어지도록 굽힘 강성(0.14/0.96)과 점성 감쇠를 균형 조정한다.
	# 전면 판(loincloth_fr)은 로컬 복원 강성을 0.004로 낮춰 더 자유롭게 휘고, 후면 판(loincloth_bk)은 레이어드 관통 0 유지를 위해 0.008 상한을 유지한다.
	var is_lc_fr := str(opts.get("panel_id", "")) == "loincloth_fr"
	var eff_bend := (clampf(raw_bend * (0.14 / 0.96), 0.0, 1.0) if hard else raw_bend) if is_loincloth else raw_bend
	var raw_stretch := float(gt.get("allowed_stretch", 0.012 if hard else 0.045))
	var eff_stretch := maxf(raw_stretch, 0.030) if is_loincloth else raw_stretch
	var raw_local_k := float(gt.get("local_range_stiffness", 0.016))
	var eff_local_k := minf(raw_local_k, 0.004 if is_lc_fr else 0.008) if is_loincloth else raw_local_k
	var raw_damping := float(gt.get("damping", 0.11 if hard else 0.055))
	# 묵직한 가죽의 점성 감쇠(>=0.15)와 월드 감쇠(>=0.28)로 대기 자세 잔떨림을 억제한다.
	var eff_damping := maxf(raw_damping, 0.15) if is_loincloth else raw_damping
	var raw_radius := float(gt.get("particle_radius", 0.7 if hard else 0.45))
	# 좌/우 허벅지 캡슐 간 간격(12mm)을 침범하지 않도록 파티클 반경을 0.5cm(5mm)로 고정한다.
	var eff_radius := 0.5 if is_loincloth else raw_radius
	var raw_friction := float(gt.get("particle_friction", 0.28))
	var eff_friction := maxf(raw_friction, 0.35) if is_loincloth else raw_friction
	var eff_wd_loc := maxf(float(gt.get("world_damp_loc", 0.28)), 0.28) if is_loincloth else float(gt.get("world_damp_loc", 0.28))
	var eff_wd_rot := maxf(float(gt.get("world_damp_rot", 0.28)), 0.28) if is_loincloth else float(gt.get("world_damp_rot", 0.28))
	var eff_sim_method := 1 if is_loincloth else int(gt.get("simulation_method", 0))
	var eff_substeps := mini(clampi(int(gt.get("substeps", 3)), 1, 4), 2) if is_loincloth or kind == "hair" else clampi(int(gt.get("substeps", 3)), 1, 4)
	var collision_mask := _compute_collision_mask(gt, mask, divisions, is_loincloth)
	var cloth := Cloth.new()
	var config := {
		"travelCm": travel,
		"independentPins": true,
		"weightedTravel": not curves.is_empty(),
		"distanceMask": dist_mask,
		"collisionMask": collision_mask,
		"simulationMethod": eff_sim_method,
		"targetFramerate": 60,
		"useFixedTimeStep": true,
		"subSteps": eff_substeps,
		"enableStandard": bool(gt.get("enable_standard", true)),
		"enableStretch": bool(gt.get("enable_stretch", true)),
		"enableBend": bool(gt.get("enable_bend", true)),
		"standardStiffness": curves.get("standard", gt.get("stiffness", 0.99 if hard else 0.9)),
		"stretchStiffness": curves.get("stretch", gt.get("stretch_stiffness", 1.0)),
		"bendStiffness": clampf(eff_bend, 0.0, 1.0),
		"allowedStretch": clampf(eff_stretch, 0.0, 0.5),
		"stiffness": clampf(eff_local_k, 0.0, 1.0),
		"damping": clampf(eff_damping, 0.0, 1.0),
		"worldDampingLocation": clampf(eff_wd_loc, 0.0, 1.0),
		"worldDampingRotation": clampf(eff_wd_rot, 0.0, 1.0),
		"particleRadius": clampf(eff_radius, 0.0, 5.0),
		"particleFriction": clampf(eff_friction, 0.0, 1.0),
		"fixedVertexAlpha": 10,
	}
	config.enableMinNormal = curves.get("min_normal",false)
	if config.enableMinNormal: config.minNormalSlackCm = 0.0
	SimGraphs.bind_options(config, curves)
	_spring_samples(config, kind, divisions, gt)
	if not cloth.configure(rest, Cloth.grid_indices(3, divisions + 1), mask, config):
		return {}
	return {"rest": rest, "bind_rest": bind_rest, "mask": mask, "collision_mask": collision_mask, "cloth": cloth}

func _sheet(kind: String, parent: int, ids: PackedInt32Array, root: Vector3, tip: Vector3, transverse: Vector3, width: float, labels: Array = [], rests: Array = [], parents: Array = []) -> bool:
	var hard := kind == "armor"
	# Preserve at least 3 segments on 6-bone front loincloth even when segments==2.
	var divisions := maxi(segments, 3 if ids.size() >= 5 else 2) if hard else 2
	var gt: Dictionary = group_tuning.get(kind, default_group_params(kind))
	var meta := _panel_layer_meta(labels)
	var built := _build_panel_cloth(kind, root, tip, transverse, width, divisions, gt, meta)
	if built.is_empty():
		return false
	var is_lc := bool(meta.get("is_loincloth", false))
	var check_pts: Array = _extract_loincloth_seg_check_pts(ids, divisions, float(meta.get("outward_sign", 0.0))) if is_lc else []
	var proxy_pts: Array = _extract_loincloth_seg_proxy_pts(check_pts) if is_lc else []
	var bone_check_pts: Array = _extract_loincloth_bone_check_pts(ids, float(meta.get("outward_sign", 0.0))) if is_lc else []
	panels.append({
		"panel_id": meta.panel_id,
		"layered_source": meta.layered_source,
		"layered_hint": meta.layered_hint,
		"layered_options": meta.layered_options,
		"is_loincloth": is_lc,
		"outward_sign": float(meta.get("outward_sign", 0.0)),
		"rest_standoff_deg": float(meta.get("rest_standoff_deg", 0.0)),
		"plate_inner_offset_m": float(meta.get("plate_inner_offset_m", 0.0)),
		"seg_check_pts": check_pts,
		"seg_proxy_pts": proxy_pts,
		"bone_check_pts": bone_check_pts,
		"active_bone_rests": rests.duplicate(),
		"prev_drape_u": [],
		"prev_base_th": float(meta.get("rest_standoff_deg", LOINCLOTH_REST_STANDOFF_DEG)),
		"prev_base_sw": 0.0,
		"prev_rel_q": [],
		"kind": kind,
		"ids": ids,
		"all_ids": ids.duplicate(),
		"bone_labels": labels.duplicate(),
		"bone_rests": rests.duplicate(),
		"bone_parents": parents.duplicate(),
		"parent": parent,
		"all_parent": parent,
		"root": root,
		"default_root": root,
		"tip": tip,
		"transverse": transverse,
		"width": width,
		"rest": built.rest,
		"bind_rest": built.bind_rest,
		"mask": built.mask,
		"collision_mask": built.collision_mask,
		"seg_col_active": _build_seg_col_active(built.collision_mask, divisions),
		"prev_seg_q_loc": [],
		"has_prev_pose": false,
		"points": built.rest,
		"cloth": built.cloth,
		"divisions": divisions,
	})
	return true

# 실제 렌더 메시에서 로인클로스 세그먼트별 내면 대표 정점(X 3구간 x Y 2구간 + 최하단 팁)을 추출한다.
func _extract_loincloth_seg_check_pts(ids: PackedInt32Array, divisions: int, outward_sign: float) -> Array:
	var out: Array = []
	out.resize(divisions)
	for s in divisions:
		out[s] = PackedVector3Array()
	if ids.is_empty() or _actor_sections.is_empty():
		return out
	var id_to_j := {}
	for j in ids.size():
		id_to_j[int(ids[j])] = j
	var seg_verts: Array = []
	seg_verts.resize(divisions)
	for s in divisions:
		seg_verts[s] = []
	for sec in _actor_sections:
		var verts: PackedVector3Array = sec.get("vertices", PackedVector3Array())
		var bones: PackedInt32Array = sec.get("bones", PackedInt32Array())
		var weights: PackedFloat32Array = sec.get("weights", PackedFloat32Array())
		var vc := verts.size()
		if vc == 0 or bones.size() < vc * 4 or weights.size() < vc * 4:
			continue
		for vi in vc:
			var tot_w := 0.0
			var dom_j := -1
			var dom_w := 0.0
			var base := vi * 4
			for k in 4:
				var bi := int(bones[base + k])
				var wi := float(weights[base + k])
				if wi > 0.0 and id_to_j.has(bi):
					tot_w += wi
					if wi > dom_w:
						dom_w = wi
						dom_j = int(id_to_j[bi])
			if tot_w > 0.25 and dom_j >= 0:
				var seg := mini(floori(float(dom_j) * float(divisions) / float(ids.size())), divisions - 1)
				(seg_verts[seg] as Array).append(verts[vi])
	for s in divisions:
		var pts: Array = seg_verts[s]
		if pts.is_empty():
			continue
		var min_x := INF; var max_x := -INF
		var min_y := INF; var max_y := -INF
		for v_var in pts:
			var v := v_var as Vector3
			min_x = minf(min_x, v.x); max_x = maxf(max_x, v.x)
			min_y = minf(min_y, v.y); max_y = maxf(max_y, v.y)
		var span_x := maxf(max_x - min_x, 1e-4)
		var span_y := maxf(max_y - min_y, 1e-4)
		var buckets := {}
		var outer_buckets := {}
		var x_min_by_y := {}
		var x_max_by_y := {}
		var y_min_by_x := {}
		var y_max_by_x := {}
		for v_var in pts:
			var v := v_var as Vector3
			# 세그먼트가 수평 이상 회전해 상/외면 및 좌우 모서리가 허벅지에 닿는 경우까지 막도록
			# X 5 x Y 4 내면·외면 정점에 더해 Y 6구간 좌/우 끝, X 6구간 상/하 끝 경계 정점을 모두 포함한다.
			var bx := clampi(int(floor(((v.x - min_x) / span_x) * 5.0)), 0, 4)
			var by := clampi(int(floor(((v.y - min_y) / span_y) * 4.0)), 0, 3)
			var key := Vector2i(bx, by)
			# 전방(outward_sign>0)은 최소 Z, 후방(outward_sign<0)은 최대 Z가 허벅지를 향하는 내면이다.
			var inner_metric := v.z if outward_sign > 0.0 else -v.z
			if not buckets.has(key) or inner_metric < float(buckets[key][0]):
				buckets[key] = [inner_metric, v]
			if not outer_buckets.has(key) or inner_metric > float(outer_buckets[key][0]):
				outer_buckets[key] = [inner_metric, v]
			var by6 := clampi(int(floor(((v.y - min_y) / span_y) * 6.0)), 0, 5)
			if not x_min_by_y.has(by6) or v.x < (x_min_by_y[by6] as Vector3).x:
				x_min_by_y[by6] = v
			if not x_max_by_y.has(by6) or v.x > (x_max_by_y[by6] as Vector3).x:
				x_max_by_y[by6] = v
			var bx6 := clampi(int(floor(((v.x - min_x) / span_x) * 6.0)), 0, 5)
			if not y_min_by_x.has(bx6) or v.y < (y_min_by_x[bx6] as Vector3).y:
				y_min_by_x[bx6] = v
			if not y_max_by_x.has(bx6) or v.y > (y_max_by_x[bx6] as Vector3).y:
				y_max_by_x[bx6] = v
		var packed := PackedVector3Array()
		for key in buckets:
			packed.append(buckets[key][1] as Vector3)
		for dict_ext in [outer_buckets, x_min_by_y, x_max_by_y, y_min_by_x, y_max_by_x]:
			for ek in dict_ext:
				var ev: Vector3 = (dict_ext[ek][1] as Vector3) if dict_ext == outer_buckets else (dict_ext[ek] as Vector3)
				var dup := false
				for pv in packed:
					if pv.distance_squared_to(ev) < 1e-8:
						dup = true
						break
				if not dup:
					packed.append(ev)
		out[s] = packed
	return out

# 실제 렌더 메시에서 로인클로스 본별(6본 fr / 4본 bk) 내면·외면·경계 대표 정점을 추출한다.
# 관절 경계에서 가중치가 섞이는 정점을 놓치지 않도록 지배 본과 가중치 >0.25인 모든 관련 본에 함께 등록한다.
func _extract_loincloth_bone_check_pts(ids: PackedInt32Array, outward_sign: float) -> Array:
	var nb := ids.size()
	var out: Array = []
	out.resize(nb)
	for j in nb:
		out[j] = PackedVector3Array()
	if nb == 0 or _actor_sections.is_empty():
		return out
	var id_to_j := {}
	for j in nb:
		id_to_j[int(ids[j])] = j
	var bone_verts: Array = []
	bone_verts.resize(nb)
	for j in nb:
		bone_verts[j] = []
	for sec in _actor_sections:
		var verts: PackedVector3Array = sec.get("vertices", PackedVector3Array())
		var bones: PackedInt32Array = sec.get("bones", PackedInt32Array())
		var weights: PackedFloat32Array = sec.get("weights", PackedFloat32Array())
		var vc := verts.size()
		if vc == 0 or bones.size() < vc * 4 or weights.size() < vc * 4:
			continue
		for vi in vc:
			var tot_w := 0.0
			var dom_j := -1
			var dom_w := 0.0
			var w_by_j := {}
			var base := vi * 4
			for k in 4:
				var bi := int(bones[base + k])
				var wi := float(weights[base + k])
				if wi > 0.0 and id_to_j.has(bi):
					var bj := int(id_to_j[bi])
					tot_w += wi
					w_by_j[bj] = float(w_by_j.get(bj, 0.0)) + wi
					if wi > dom_w:
						dom_w = wi
						dom_j = bj
			if tot_w > 0.25 and dom_j >= 0:
				var v := verts[vi]
				(bone_verts[dom_j] as Array).append(v)
				for bj_k in w_by_j:
					var bj := int(bj_k)
					if bj != dom_j and float(w_by_j[bj]) > 0.25:
						(bone_verts[bj] as Array).append(v)
	for j in nb:
		var pts: Array = bone_verts[j]
		if pts.is_empty():
			continue
		var min_x := INF; var max_x := -INF
		var min_y := INF; var max_y := -INF
		for v_var in pts:
			var v := v_var as Vector3
			min_x = minf(min_x, v.x); max_x = maxf(max_x, v.x)
			min_y = minf(min_y, v.y); max_y = maxf(max_y, v.y)
		var span_x := maxf(max_x - min_x, 1e-4)
		var span_y := maxf(max_y - min_y, 1e-4)
		var buckets := {}
		var outer_buckets := {}
		var x_min_by_y := {}
		var x_max_by_y := {}
		var y_min_by_x := {}
		var y_max_by_x := {}
		for v_var in pts:
			var v := v_var as Vector3
			var bx := clampi(int(floor(((v.x - min_x) / span_x) * 5.0)), 0, 4)
			var by := clampi(int(floor(((v.y - min_y) / span_y) * 4.0)), 0, 3)
			var key := Vector2i(bx, by)
			var inner_metric := v.z if outward_sign > 0.0 else -v.z
			if not buckets.has(key) or inner_metric < float(buckets[key][0]):
				buckets[key] = [inner_metric, v]
			if not outer_buckets.has(key) or inner_metric > float(outer_buckets[key][0]):
				outer_buckets[key] = [inner_metric, v]
			var by6 := clampi(int(floor(((v.y - min_y) / span_y) * 6.0)), 0, 5)
			if not x_min_by_y.has(by6) or v.x < (x_min_by_y[by6] as Vector3).x:
				x_min_by_y[by6] = v
			if not x_max_by_y.has(by6) or v.x > (x_max_by_y[by6] as Vector3).x:
				x_max_by_y[by6] = v
			var bx6 := clampi(int(floor(((v.x - min_x) / span_x) * 6.0)), 0, 5)
			if not y_min_by_x.has(bx6) or v.y < (y_min_by_x[bx6] as Vector3).y:
				y_min_by_x[bx6] = v
			if not y_max_by_x.has(bx6) or v.y > (y_max_by_x[bx6] as Vector3).y:
				y_max_by_x[bx6] = v
		var packed := PackedVector3Array()
		for key in buckets:
			packed.append(buckets[key][1] as Vector3)
		for dict_ext in [outer_buckets, x_min_by_y, x_max_by_y, y_min_by_x, y_max_by_x]:
			for ek in dict_ext:
				var ev: Vector3 = (dict_ext[ek][1] as Vector3) if dict_ext == outer_buckets else (dict_ext[ek] as Vector3)
				var dup := false
				for pv in packed:
					if pv.distance_squared_to(ev) < 1e-8:
						dup = true
						break
				if not dup:
					packed.append(ev)
		out[j] = packed
	return out

# 실제 M01_lowerbody 정점 단면 기준으로 맞춘 좌/우 허벅지·종아리 해부학 캡슐을 생성한다.
func _build_loincloth_leg_shapes(actor: RefCounted, pad_m: float) -> Array:
	var shapes: Array = []
	for side_pair in [["l", 1.0], ["r", -1.0]]:
		var side: String = side_pair[0]
		var s: float = side_pair[1]
		var th_key := "thigh_" + side
		var cf_key := "calf_" + side
		var ft_key := "foot_" + side
		if not _leg_bones.has(th_key) or not _leg_bones.has(cf_key) or not _leg_bones.has(ft_key):
			continue
		var th_i: int = int(_leg_bones[th_key])
		var cf_i: int = int(_leg_bones[cf_key])
		var ft_i: int = int(_leg_bones[ft_key])
		if th_i >= skin.size() or cf_i >= skin.size() or ft_i >= skin.size():
			continue
		var a := skin[th_i] * Vector3(0.094 * s, 0.960, 0.024)
		var b := skin[cf_i] * Vector3(0.104 * s, 0.620, 0.022)
		# 좌/우 허벅지 사이 12mm 비중첩 간격을 확보해 가랑이 충돌체 씹힘을 원천 제거한다.
		shapes.append([a, b, 0.088 + pad_m, 0.074 + pad_m])
		var c := skin[cf_i] * Vector3(0.111 * s, 0.580, -0.003)
		var d := skin[ft_i] * Vector3(0.127 * s, 0.160, -0.039)
		shapes.append([c, d, 0.074 + pad_m, 0.048 + pad_m])
	return shapes

# 로인클로스 물리 스텝 전용 충돌체: 바닥 평면 + 비중첩 다리 캡슐만 포함해 골반/상체 중첩 버블을 제외한다.
func _build_loincloth_physics_shapes(actor: RefCounted) -> Array:
	var out: Array = []
	for sh in actor.active_shapes:
		if float(sh[2]) >= 10.0 or float(sh[3]) >= 10.0:
			out.append(sh)
	out.append_array(_build_loincloth_leg_shapes(actor, 0.0))
	return out

# 패널 본 이름에 따라 계층 ID와 내곽 참조 대상(허리천/어깨갑옷) 및 외곽 법선 힌트를 매핑한다.
static func _panel_layer_meta(labels: Array) -> Dictionary:
	var b0 := str(labels[0]) if not labels.is_empty() else ""
	var waist_opt := {
		"minGapCm": 0.8,
		"minGapFloorCm": 0.35,
		"restGapRatio": 0.70,
		"maxBindDistCm": 14.0,
		"stiffness": 0.92,
		"clampToRestGap": true,
	}
	var tassel_opt := {
		"minGapCm": 0.6,
		"minGapFloorCm": 0.30,
		"restGapRatio": 0.65,
		"maxBindDistCm": 18.0,
		"stiffness": 0.88,
		"clampToRestGap": true,
	}
	# 어깨 장식(tassleA/B)은 어깨갑옷 판 아래쪽 측면에 매달려 있어 고정 ±Z 힌트를 주면
	# 좌우 미세 비대칭으로 법선이 뒤집힐 수 있으므로 Vector3.ZERO(휴지 자세 자동 정렬)를 사용한다.
	if b0.begins_with("shoulderpad_tassleA_") and b0.ends_with("_l"):
		return {"panel_id": "tassleA_l", "layered_source": "shoulderpad_l", "layered_hint": Vector3.ZERO, "layered_options": tassel_opt, "is_loincloth": false, "outward_sign": 0.0, "rest_standoff_deg": 0.0, "plate_inner_offset_m": 0.0}
	if b0.begins_with("shoulderpad_tassleB_") and b0.ends_with("_l"):
		return {"panel_id": "tassleB_l", "layered_source": "shoulderpad_l", "layered_hint": Vector3.ZERO, "layered_options": tassel_opt, "is_loincloth": false, "outward_sign": 0.0, "rest_standoff_deg": 0.0, "plate_inner_offset_m": 0.0}
	if b0.begins_with("shoulderpad_tassleA_") and b0.ends_with("_r"):
		return {"panel_id": "tassleA_r", "layered_source": "shoulderpad_r", "layered_hint": Vector3.ZERO, "layered_options": tassel_opt, "is_loincloth": false, "outward_sign": 0.0, "rest_standoff_deg": 0.0, "plate_inner_offset_m": 0.0}
	if b0.begins_with("shoulderpad_tassleB_") and b0.ends_with("_r"):
		return {"panel_id": "tassleB_r", "layered_source": "shoulderpad_r", "layered_hint": Vector3.ZERO, "layered_options": tassel_opt, "is_loincloth": false, "outward_sign": 0.0, "rest_standoff_deg": 0.0, "plate_inner_offset_m": 0.0}
	if b0.begins_with("shoulderpad_") and b0.ends_with("_l"):
		return {"panel_id": "shoulderpad_l", "layered_source": "", "layered_hint": Vector3.ZERO, "layered_options": {}, "is_loincloth": false, "outward_sign": 0.0, "rest_standoff_deg": 0.0, "plate_inner_offset_m": 0.0}
	if b0.begins_with("shoulderpad_") and b0.ends_with("_r"):
		return {"panel_id": "shoulderpad_r", "layered_source": "", "layered_hint": Vector3.ZERO, "layered_options": {}, "is_loincloth": false, "outward_sign": 0.0, "rest_standoff_deg": 0.0, "plate_inner_offset_m": 0.0}
	if b0.begins_with("hip_flap_") and b0.ends_with("_l"):
		return {"panel_id": "hip_flap_l", "layered_source": "waist", "layered_hint": Vector3(1, 0, 0), "layered_options": waist_opt, "is_loincloth": false, "outward_sign": 0.0, "rest_standoff_deg": 0.0, "plate_inner_offset_m": 0.0}
	if b0.begins_with("hip_flap_") and b0.ends_with("_r"):
		return {"panel_id": "hip_flap_r", "layered_source": "waist", "layered_hint": Vector3(-1, 0, 0), "layered_options": waist_opt, "is_loincloth": false, "outward_sign": 0.0, "rest_standoff_deg": 0.0, "plate_inner_offset_m": 0.0}
	if b0.begins_with("loincloth_bk_"):
		return {
			"panel_id": "loincloth_bk",
			"layered_source": "waist",
			"layered_hint": Vector3(0, 0, -1),
			"layered_options": waist_opt,
			"is_loincloth": true,
			"outward_sign": -1.0,
			"rest_standoff_deg": LOINCLOTH_REST_STANDOFF_DEG,
			"plate_inner_offset_m": 0.015,
		}
	if b0.begins_with("loincloth_fr_"):
		return {
			"panel_id": "loincloth_fr",
			"layered_source": "",
			"layered_hint": Vector3.ZERO,
			"layered_options": {},
			"is_loincloth": true,
			"outward_sign": 1.0,
			"rest_standoff_deg": LOINCLOTH_REST_STANDOFF_DEG,
			"plate_inner_offset_m": 0.032,
		}
	return {"panel_id": b0, "layered_source": "", "layered_hint": Vector3.ZERO, "layered_options": {}, "is_loincloth": false, "outward_sign": 0.0, "rest_standoff_deg": 0.0, "plate_inner_offset_m": 0.0}

# 등록된 모든 외곽 패널을 해당 내곽 참조(허리천 또는 어깨갑옷)에 LayeredSpring으로 바인딩한다.
func _bind_all_layered() -> void:
	var by_id := {}
	for p in panels:
		by_id[str(p.get("panel_id", ""))] = p
	for p in panels:
		var cloth: Cloth = p.cloth
		if not layered_enabled:
			cloth.clear_layered_links()
			continue
		_bind_panel_layered(p, by_id)

func _bind_panel_layered(panel: Dictionary, by_id: Dictionary) -> int:
	var src := str(panel.get("layered_source", ""))
	if src == "":
		return 0
	var cloth: Cloth = panel.cloth
	var opts: Dictionary = (panel.get("layered_options", {}) as Dictionary).duplicate()
	opts["outwardHint"] = panel.get("layered_hint", Vector3.ZERO)
	opts["append"] = false
	opts["innerVertexOffset"] = 0
	if src == "waist":
		if _waist_rest.is_empty() or _waist_indices.is_empty():
			return 0
		return cloth.bind_layered_external(_waist_rest, _waist_indices, opts)
	if by_id.has(src):
		var ref_p: Dictionary = by_id[src]
		var ref_rest: PackedVector3Array = ref_p.rest
		var ref_tris := Cloth.grid_indices(3, int(ref_p.divisions) + 1)
		return cloth.bind_layered_external(ref_rest, ref_tris, opts)
	return 0

# 런타임/A-B 벤치마크용 LayeredSpring ON/OFF 즉시 전환.
func set_layered_enabled(enabled: bool) -> void:
	layered_enabled = enabled
	_bind_all_layered()

# 직전 스텝의 쇼군 패널별/합산 LayeredSpring 통계를 반환한다.
func get_layered_telemetry() -> Dictionary:
	return _last_layered_stats.duplicate(true)

func set_group_tuning(kind: String, cfg: Dictionary, use_curve: bool, curve: Dictionary, force_rebuild := false) -> bool:
	if kind not in ["armor", "tassel", "hair"]:
		return false
	var prev: Dictionary = group_tuning.get(kind, default_group_params(kind)).duplicate(true)
	var next: Dictionary = prev.duplicate(true)
	for key in ["enabled", "enable_standard", "enable_stretch", "enable_bend", "enable_stitch", "enable_local_range", "enable_collision", "collision_active", "stiffness", "lateral_stiffness", "shear_stiffness", "stretch_limit", "compression_limit", "standard_use_substep", "stretch_stiffness", "allowed_stretch", "stretch_rigid_factor", "stretch_use_substep", "bend_stiffness", "bend_curvature", "bend_flatness", "bend_max_angle_deg", "bend_use_substep", "stitch_stiffness", "allowed_stitch_distance", "stitch_use_substep", "damping", "particle_friction", "particle_radius", "world_damp_loc", "world_damp_rot", "local_range_scale", "local_range_max_cm", "local_range_stiffness", "use_min_normal_dist", "min_normal_dist", "use_max_normal_dist", "max_normal_dist", "normal_stiffness", "pin_mode", "fixed_vertex_alpha", "top_pin_band", "particle_mass", "double_sided", "dummy_bone_length", "limit_angle", "use_mesh_topology", "use_substep_collidable", "use_fixed_timestep", "target_framerate", "teleport_velocity", "reset_after_teleport", "slow_motion_factor", "use_blend_translation", "min_translation_blend", "max_translation_blend", "simulation_method", "iterations", "substeps", "gravity_scale", "wind_scale"]:
		if not cfg.has(key):
			continue
		if key in ["enabled", "enable_standard", "enable_stretch", "enable_bend", "enable_stitch", "enable_local_range", "enable_collision", "use_min_normal_dist", "use_max_normal_dist", "standard_use_substep", "stretch_use_substep", "bend_use_substep", "stitch_use_substep", "double_sided", "use_mesh_topology", "use_substep_collidable", "use_fixed_timestep", "reset_after_teleport", "use_blend_translation"]:
			next[key] = bool(cfg[key])
		elif key in ["iterations", "pin_mode", "fixed_vertex_alpha", "simulation_method"]:
			next[key] = int(cfg[key])
		elif key == "substeps":
			next[key] = clampi(int(cfg[key]), 1, 4)
		elif key in ["stretch_limit", "bend_curvature"]:
			next[key] = clampf(float(cfg[key]), 0.0, 2.0)
		elif key in ["bend_max_angle_deg", "limit_angle"]:
			next[key] = clampf(float(cfg[key]), 0.0, 180.0)
		elif key in ["local_range_max_cm"]:
			next[key] = clampf(float(cfg[key]), -1.0, 100.0)
		elif key in ["particle_mass", "dummy_bone_length"]:
			next[key] = clampf(float(cfg[key]), 0.0, 50.0)
		elif key in ["target_framerate"]:
			next[key] = clampf(float(cfg[key]), 15.0, 240.0)
		elif key in ["teleport_velocity"]:
			next[key] = clampf(float(cfg[key]), 0.0, 5000.0)
		elif key in ["slow_motion_factor"]:
			next[key] = clampf(float(cfg[key]), 0.05, 2.0)
		elif key in ["min_normal_dist"]:
			next[key] = clampf(float(cfg[key]), -0.20, 0.05)
		elif key in ["max_normal_dist"]:
			next[key] = clampf(float(cfg[key]), 0.0, 0.35)
		elif key in ["allowed_stretch", "allowed_stitch_distance", "top_pin_band"]:
			next[key] = clampf(float(cfg[key]), 0.0, 0.5)
		elif key == "particle_radius":
			next[key] = clampf(float(cfg[key]), 0.0, 5.0)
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
	for ckey in SPRING_CURVE_KEYS:
		if cfg.has(ckey) and cfg[ckey] is Dictionary:
			var sc := sanitize_spring_curve(cfg[ckey], prev.get(ckey, DEFAULT_SPRING_CURVE))
			if sc != prev.get(ckey, DEFAULT_SPRING_CURVE):
				rebuild = true
			if ckey == "collision_curve":
				# 사용자가 collision_curve를 명시적으로 전달하면 로인클로스 기본 그래프 자동 치환을 해제한다.
				next["collision_curve_custom"] = true
				if not bool(prev.get("collision_curve_custom", false)):
					rebuild = true
			next[ckey] = sc
	if cfg.has("collision_curve_custom"):
		var cc_flag := bool(cfg["collision_curve_custom"])
		if cc_flag != bool(prev.get("collision_curve_custom", false)):
			rebuild = true
		next["collision_curve_custom"] = cc_flag
	var roots_changed := false
	if cfg.has("root_bones") and cfg.root_bones is Array:
		var valid_rb := {}
		for opt in _available_root_bones(kind):
			valid_rb[str(opt.id)] = true
		var next_rb: Array = []
		for bv in cfg.root_bones:
			var bs := str(bv)
			if valid_rb.has(bs) and not next_rb.has(bs):
				next_rb.append(bs)
		if next_rb.is_empty():
			next_rb = _default_root_bones(kind)
		if next_rb != prev.get("root_bones", []):
			next["root_bones"] = next_rb
			roots_changed = true
			rebuild = true
	if not rebuild:
		for key in ["enable_standard", "enable_stretch", "enable_bend", "enable_local_range", "enable_collision"]:
			if bool(next.get(key, true)) != bool(prev.get(key, true)):
				rebuild = true
				break
	if not rebuild:
		for key in ["stiffness", "stretch_stiffness", "allowed_stretch", "bend_stiffness", "damping", "particle_friction", "particle_radius", "world_damp_loc", "world_damp_rot", "local_range_scale", "local_range_stiffness", "collision_active", "substeps"]:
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
	if rebuild or force_rebuild:
		var sel_rb_set := {}
		for bv in next.get("root_bones", _default_root_bones(kind)):
			sel_rb_set[str(bv)] = true
		var staged: Array[Dictionary] = []
		for i in panels.size():
			var panel: Dictionary = panels[i]
			if panel.kind != kind:
				continue
			var all_ids: PackedInt32Array = panel.get("all_ids", panel.ids)
			var b_labels: Array = panel.get("bone_labels", [])
			var b_rests: Array = panel.get("bone_rests", [])
			var b_parents: Array = panel.get("bone_parents", [])
			var start_k := 0
			for k in range(maxi(0, all_ids.size() - 1)):
				if k < b_labels.size() and sel_rb_set.has(str(b_labels[k])):
					start_k = k
			var next_ids := all_ids.slice(start_k)
			var next_root: Vector3 = (b_rests[start_k] as Vector3) if (roots_changed or start_k > 0) and start_k < b_rests.size() else (panel.get("default_root", panel.root) as Vector3)
			var next_parent: int = int(b_parents[start_k]) if (roots_changed or start_k > 0) and start_k < b_parents.size() else int(panel.get("all_parent", panel.parent))
			var built := _build_panel_cloth(kind, next_root, panel.tip, panel.transverse, panel.width, panel.divisions, next, panel)
			if built.is_empty():
				return false
			staged.append({"index": i, "built": built, "ids": next_ids, "root": next_root, "parent": next_parent, "start_k": start_k})
		for item in staged:
			var p: Dictionary = panels[int(item.index)]
			var b: Dictionary = item.built
			p.ids = item.ids
			p.root = item.root
			p.parent = item.parent
			p.rest = b.rest
			p.bind_rest = b.bind_rest
			p.mask = b.mask
			p.collision_mask = b.collision_mask
			p.seg_col_active = _build_seg_col_active(b.collision_mask, int(p.divisions))
			p.prev_seg_q_loc = []
			p.prev_drape_u = []
			p.prev_base_th = float(p.get("rest_standoff_deg", LOINCLOTH_REST_STANDOFF_DEG))
			p.prev_base_sw = 0.0
			p.prev_rel_q = []
			p.has_prev_pose = false
			p.points = b.rest
			b.cloth.solver.slow_motion_factor = p.cloth.solver.slow_motion_factor
			p.cloth = b.cloth
			if bool(p.get("is_loincloth", false)):
				p.seg_check_pts = _extract_loincloth_seg_check_pts(item.ids, int(p.divisions), float(p.get("outward_sign", 0.0)))
				p.seg_proxy_pts = _extract_loincloth_seg_proxy_pts(p.seg_check_pts)
				p.bone_check_pts = _extract_loincloth_bone_check_pts(item.ids, float(p.get("outward_sign", 0.0)))
				p.active_bone_rests = (p.get("bone_rests", []) as Array).slice(int(item.start_k))
		# 패널이 재구성되었으므로 내곽 참조와 LayeredSpring 링크도 다시 결합한다.
		_bind_all_layered()
	group_tuning[kind] = next
	return true

func reset_group(kind: String) -> bool:
	if kind not in ["armor", "tassel", "hair"]:
		return false
	var def := default_group_params(kind)
	def["root_bones"] = _default_root_bones(kind)
	def["collision_curve_custom"] = false
	return set_group_tuning(kind, def, false, def.alpha_curve)

func get_group_telemetry(kind: String) -> Dictionary:
	var gt: Dictionary = group_tuning.get(kind, default_group_params(kind))
	var p_cnt := 0
	var b_cnt := 0
	var s_cnt := 0
	var max_rows := 0
	var lock_cnt := 0
	var act_cnt := 0
	var col_cnt := 0
	for panel in panels:
		if panel.kind != kind:
			continue
		s_cnt += 1
		b_cnt += (panel.ids as PackedInt32Array).size()
		var mask: PackedFloat32Array = panel.get("mask", PackedFloat32Array())
		var cmask: PackedFloat32Array = panel.get("collision_mask", PackedFloat32Array())
		p_cnt += mask.size()
		max_rows = maxi(max_rows, int(panel.divisions) + 1)
		for mi in mask.size():
			var m := mask[mi]
			if m <= 0.04:
				lock_cnt += 1
			else:
				act_cnt += 1
				if mi >= cmask.size() or cmask[mi] >= 0.5:
					col_cnt += 1
	return {
		"enabled": bool(gt.get("enabled", true)),
		"enable_standard": bool(gt.get("enable_standard", true)),
		"enable_stretch": bool(gt.get("enable_stretch", true)),
		"enable_bend": bool(gt.get("enable_bend", true)),
		"enable_stitch": bool(gt.get("enable_stitch", false)),
		"enable_local_range": bool(gt.get("enable_local_range", true)),
		"enable_collision": bool(gt.get("enable_collision", true)),
		"collision_active": float(gt.get("collision_active", 1.0)),
		"stiffness": float(gt.get("stiffness", 0.9)),
		"lateral_stiffness": float(gt.get("lateral_stiffness", 1.0)),
		"shear_stiffness": float(gt.get("shear_stiffness", 1.0)),
		"stretch_limit": float(gt.get("stretch_limit", 1.0)),
		"compression_limit": float(gt.get("compression_limit", 1.0)),
		"standard_use_substep": bool(gt.get("standard_use_substep", false)),
		"bend_stiffness": float(gt.get("bend_stiffness", 0.16)),
		"bend_curvature": float(gt.get("bend_curvature", 1.0)),
		"bend_flatness": float(gt.get("bend_flatness", 0.0)),
		"bend_max_angle_deg": float(gt.get("bend_max_angle_deg", 180.0)),
		"bend_use_substep": bool(gt.get("bend_use_substep", false)),
		"stretch_stiffness": float(gt.get("stretch_stiffness", 1.0)),
		"allowed_stretch": float(gt.get("allowed_stretch", 0.045)),
		"stretch_rigid_factor": float(gt.get("stretch_rigid_factor", 0.0)),
		"stretch_use_substep": bool(gt.get("stretch_use_substep", false)),
		"stitch_stiffness": float(gt.get("stitch_stiffness", 0.0)),
		"allowed_stitch_distance": float(gt.get("allowed_stitch_distance", 0.05)),
		"stitch_use_substep": bool(gt.get("stitch_use_substep", false)),
		"damping": float(gt.get("damping", 0.055)),
		"local_range_scale": float(gt.get("local_range_scale", 1.0)),
		"local_range_max_cm": float(gt.get("local_range_max_cm", -1.0)),
		"local_range_stiffness": float(gt.get("local_range_stiffness", 0.016)),
		"use_min_normal_dist": bool(gt.get("use_min_normal_dist", false)),
		"min_normal_dist": float(gt.get("min_normal_dist", -0.04)),
		"use_max_normal_dist": bool(gt.get("use_max_normal_dist", false)),
		"max_normal_dist": float(gt.get("max_normal_dist", 0.25)),
		"normal_stiffness": float(gt.get("normal_stiffness", 1.0)),
		"pin_mode": int(gt.get("pin_mode", 0)),
		"fixed_vertex_alpha": int(gt.get("fixed_vertex_alpha", 10)),
		"top_pin_band": float(gt.get("top_pin_band", 0.10)),
		"particle_mass": float(gt.get("particle_mass", 15.0)),
		"double_sided": bool(gt.get("double_sided", true)),
		"dummy_bone_length": float(gt.get("dummy_bone_length", 0.0)),
		"limit_angle": float(gt.get("limit_angle", 180.0)),
		"use_mesh_topology": bool(gt.get("use_mesh_topology", true)),
		"use_substep_collidable": bool(gt.get("use_substep_collidable", true)),
		"use_fixed_timestep": bool(gt.get("use_fixed_timestep", true)),
		"target_framerate": float(gt.get("target_framerate", 60.0)),
		"teleport_velocity": float(gt.get("teleport_velocity", 1500.0)),
		"reset_after_teleport": bool(gt.get("reset_after_teleport", true)),
		"slow_motion_factor": float(gt.get("slow_motion_factor", 1.0)),
		"use_blend_translation": bool(gt.get("use_blend_translation", false)),
		"min_translation_blend": float(gt.get("min_translation_blend", 0.0)),
		"max_translation_blend": float(gt.get("max_translation_blend", 1.0)),
		"simulation_method": int(gt.get("simulation_method", 0)),
		"iterations": int(gt.get("iterations", 3)),
		"substeps": int(gt.get("substeps", 3)),
		"particle_friction": float(gt.get("particle_friction", 0.28)),
		"particle_radius": float(gt.get("particle_radius", 0.45)),
		"world_damp_loc": float(gt.get("world_damp_loc", 0.28)),
		"world_damp_rot": float(gt.get("world_damp_rot", 0.28)),
		"gravity_scale": float(gt.get("gravity_scale", 1.0)),
		"wind_scale": float(gt.get("wind_scale", 1.0)),
		"use_alpha_curve": bool(gt.get("use_alpha_curve", false)),
		"alpha_curve": (gt.get("alpha_curve", DEFAULT_GROUP_CURVE) as Dictionary).duplicate(true),
		"standard_curve": (gt.get("standard_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"stretch_curve": (gt.get("stretch_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"bend_curve": (gt.get("bend_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"stitch_curve": (gt.get("stitch_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"local_range_curve": (gt.get("local_range_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"collision_curve": (gt.get("collision_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"collision_curve_custom": bool(gt.get("collision_curve_custom", false)),
		"particles": p_cnt,
		"bones": b_cnt,
		"strands": s_cnt,
		"rows": max_rows,
		"locked_count": lock_cnt,
		"active_count": act_cnt,
		"collidable_count": col_cnt,
		"root_bones": (gt.get("root_bones", _default_root_bones(kind)) as Array).duplicate(),
		"available_root_bones": _available_root_bones(kind),
	}

static func _xf_shapes(shapes: Array, xf: Transform3D) -> Array:
	if xf == Transform3D.IDENTITY:
		return shapes
	var out: Array = []
	out.resize(shapes.size())
	for i in shapes.size():
		var sh: Array = shapes[i]
		out[i] = [xf * (sh[0] as Vector3), xf * (sh[1] as Vector3), sh[2], sh[3]]
	return out

func get_root_bone_positions(kind_filter := "all") -> PackedVector3Array:
	var out := PackedVector3Array()
	for panel in panels:
		if kind_filter != "all" and panel.kind != kind_filter:
			continue
		if int(panel.parent) >= 0 and int(panel.parent) < skin.size():
			out.append(skin[int(panel.parent)] * (panel.root as Vector3))
	return out

var gravity_direction := Vector3.DOWN

func step(actor: RefCounted, wind: Vector3, gravity: float, reset: bool) -> bool:
	skin = actor.skin_xforms.duplicate()
	for i in HAIR_BONES:
		skin.append(skin[head])
	var sxf: Transform3D = actor.stage_xf
	var use_stage := sxf != Transform3D.IDENTITY
	var sxf_inv := sxf.affine_inverse() if use_stage else Transform3D.IDENTITY
	var shapes_w: Array = _xf_shapes(actor.active_shapes, sxf) if use_stage else actor.active_shapes
	# 로인클로스 갑옷 내면 보정용 실제 해부학 다리 캡슐(액터 로컬 공간, 6mm 여유 포함) 및 물리용 비중첩 충돌체를 1회 계산한다.
	var leg_shapes_mesh := _build_loincloth_leg_shapes(actor, LOINCLOTH_LEG_MARGIN_M)
	var lc_phys_shapes_w := _xf_shapes(_build_loincloth_physics_shapes(actor), sxf) if use_stage else _build_loincloth_physics_shapes(actor)
	# 내곽 허리천 라이브 정점을 스테이지 월드 공간으로 1회 변환해 외곽 패널들이 공유한다.
	var waist_pts_w := PackedVector3Array()
	if layered_enabled and actor.sim_points.size() == _waist_rest.size():
		waist_pts_w = sxf * actor.sim_points if use_stage else actor.sim_points
	var solved_panel_pts_w := {}
	var total_links := 0
	var total_corr := 0
	var total_pre_inv := 0
	var total_post_inv := 0
	var total_ns := 0
	var min_post_mm := INF
	var min_pre_mm := INF
	var panel_stats := {}
	solve_us = 0.0
	for panel in panels:
		var xf := skin[panel.parent]
		var targets: PackedVector3Array = xf * panel.rest
		var is_lc := bool(panel.get("is_loincloth", false))
		var bind_targets: PackedVector3Array = (xf * (panel.get("bind_rest", panel.rest) as PackedVector3Array)) if is_lc else targets
		var pid := str(panel.get("panel_id", ""))
		var targets_w := sxf * targets if use_stage else targets
		var gt: Dictionary = group_tuning.get(panel.kind, default_group_params(panel.kind))
		if graph_active_part in [panel.kind, "all"] and (graph_active == "bend" or graph_overrides.get(panel.kind, {}).has(graph_active)):
			var heat := PackedFloat32Array()
			heat.resize(panel.points.size())
			var rows: int = panel.points.size() / 3
			for row in rows:
				var hv := _graph_value(panel.kind, graph_active, float(row) / float(maxi(rows - 1, 1)))
				for lane in 3:
					heat[row * 3 + lane] = hv
			panel.heat = heat
		else:
			panel.erase("heat")
		if not bool(gt.get("enabled", true)):
			panel.points = targets
			if pid == "shoulderpad_l" or pid == "shoulderpad_r":
				solved_panel_pts_w[pid] = targets_w
			if is_lc:
				# 물리를 꺼도 기본 5도 외곽 회전 안전거리와 다리 겹침 방지 보정은 유지한다.
				_pose(panel, bind_targets, xf, leg_shapes_mesh, reset, gravity * float(gt.get("gravity_scale", 1.0)))
			continue
		var cloth: Cloth = panel.cloth
		# LayeredSpring 활성화 시 직전 단계에서 확정된 내곽 참조 정점을 갱신한다.
		var lsrc := str(panel.get("layered_source", ""))
		if layered_enabled and lsrc != "":
			if lsrc == "waist" and not waist_pts_w.is_empty():
				cloth.update_layered_reference(waist_pts_w)
			elif solved_panel_pts_w.has(lsrc):
				cloth.update_layered_reference(solved_panel_pts_w[lsrc])
		# 로인클로스는 골반·상체 중첩 버블을 제외한 바닥+비중첩 다리 캡슐만 물리 충돌체로 사용한다.
		var panel_shapes_w := lc_phys_shapes_w if is_lc else shapes_w
		var xf_w := sxf * xf if use_stage else xf
		var frame := Transform3D(xf_w.basis, targets_w[1])
		var g_scale := gravity * float(gt.get("gravity_scale", 1.0))
		# 로인클로스는 두꺼운 가죽처럼 바람에도 자연스럽게 휘도록 갑옷(0.35)보다 높은 풍력 계수(0.70)를 쓴다.
		var w_scale := (0.70 if is_lc else (0.35 if panel.kind == "armor" else 1.0)) * float(gt.get("wind_scale", 1.0))
		# 젖은 패널은 고정점과 중력을 유지하고 질량과 바람 반응만 조절한다.
		var wet := float(panel.get("wetness", 0.0))
		var region := WetLoad.LONG if panel.kind == "hair" else (WetLoad.LEATHER if is_lc else WetLoad.TASSEL)
		cloth.acceleration = WetLoad.load_accel(cloth,gravity_direction * 9.81 * g_scale,wind * w_scale,region,wet,WetLoad.SHORT_HAIR_SHRINK if panel.kind == "hair" else WetLoad.SHRINK)
		var start := Time.get_ticks_usec()
		if not cloth.step(targets_w, frame, panel_shapes_w, DT, reset):
			return false
		solve_us += Time.get_ticks_usec() - start
		if pid == "shoulderpad_l" or pid == "shoulderpad_r":
			solved_panel_pts_w[pid] = cloth.points
		if layered_enabled and lsrc != "":
			var st := cloth.read_layered_stats()
			var cnt := int(st.get("count", 0))
			if cnt > 0:
				total_links += cnt
				total_corr += int(st.get("corrections", 0))
				total_pre_inv += int(st.get("pre_inversions", 0))
				total_post_inv += int(st.get("post_inversions", 0))
				total_ns += int(st.get("solve_ns", 0))
				min_pre_mm = minf(min_pre_mm, float(st.get("pre_min_gap_mm", 0.0)))
				min_post_mm = minf(min_post_mm, float(st.get("min_gap_mm", 0.0)))
				panel_stats[pid] = st
		panel.points = sxf_inv * cloth.points if use_stage else cloth.points
		var fy_p: float = float(actor.ground_plane_y) - float(actor.stage_jump_y) + 0.005
		var pts_p := panel.points as PackedVector3Array
		var p_changed := false
		for pi in range(3, pts_p.size()):
			if pts_p[pi].y < fy_p:
				pts_p[pi].y = fy_p
				p_changed = true
		if p_changed:
			panel.points = pts_p
		_pose(panel, bind_targets, xf, leg_shapes_mesh, reset, g_scale)
	_last_layered_stats = {
		"enabled": layered_enabled,
		"links": total_links,
		"corrections": total_corr,
		"pre_inversions": total_pre_inv,
		"post_inversions": total_post_inv,
		"pre_min_gap_mm": min_pre_mm if min_pre_mm < 1e8 else 0.0,
		"min_gap_mm": min_post_mm if min_post_mm < 1e8 else 0.0,
		"solve_ns": total_ns,
		"panels": panel_stats,
	}
	return true

func _pose(panel: Dictionary, targets: PackedVector3Array, xf: Transform3D, leg_shapes: Array = [], reset := false, gravity_eff := 1.0) -> void:
	if bool(panel.get("is_loincloth", false)):
		_pose_loincloth(panel, targets, xf, leg_shapes, reset, gravity_eff)
		return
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

# 골반 +X축 기준 외곽 방향 부호각(fr=+Z, bk=-Z 방향이 양수)을 계산한다.
static func _outward_pitch_rad(from_dir: Vector3, to_dir: Vector3, hinge_right: Vector3, out_sign: float) -> float:
	var a_p := from_dir.slide(hinge_right)
	var d_p := to_dir.slide(hinge_right)
	if a_p.length_squared() < 1e-10 or d_p.length_squared() < 1e-10:
		return 0.0
	a_p = a_p.normalized()
	d_p = d_p.normalized()
	return -out_sign * atan2(a_p.cross(d_p).dot(hinge_right), a_p.dot(d_p))

# 세그먼트 대표 내면 정점들과 해부학 다리 캡슐들 사이의 최소 부호 거리를 구한다.
static func _seg_min_leg_sd(pose_xf: Transform3D, check_pts: PackedVector3Array, leg_shapes: Array) -> float:
	if check_pts.is_empty() or leg_shapes.is_empty():
		return INF
	var min_sd := INF
	for v in check_pts:
		var p := pose_xf * v
		for sh in leg_shapes:
			var a: Vector3 = sh[0]
			var b: Vector3 = sh[1]
			var ra: float = float(sh[2])
			var rb: float = float(sh[3])
			var ab := b - a
			var ab2 := ab.length_squared()
			var t := clampf((p - a).dot(ab) / ab2, 0.0, 1.0) if ab2 > 1e-10 else 0.0
			var c := a + ab * t
			var r := ra + (rb - ra) * t
			min_sd = minf(min_sd, p.distance_to(c) - r)
	return min_sd

# 세그먼트 대표 내면 정점들과 해부학 다리 캡슐들 사이의 최악 충돌(거리·다리 인덱스·외곽 법선)을 반환한다.
static func _seg_worst_leg_contact(pose_xf: Transform3D, check_pts: PackedVector3Array, leg_shapes: Array) -> Dictionary:
	var min_sd := INF
	var worst_li := -1
	var worst_nrm := Vector3.UP
	if check_pts.is_empty() or leg_shapes.is_empty():
		return {"sd": min_sd, "leg_idx": worst_li, "normal": worst_nrm}
	for v in check_pts:
		var p := pose_xf * v
		for li in leg_shapes.size():
			var sh: Array = leg_shapes[li]
			var a: Vector3 = sh[0]
			var b: Vector3 = sh[1]
			var ra: float = float(sh[2])
			var rb: float = float(sh[3])
			var ab := b - a
			var ab2 := ab.length_squared()
			var t := clampf((p - a).dot(ab) / ab2, 0.0, 1.0) if ab2 > 1e-10 else 0.0
			var c := a + ab * t
			var r := ra + (rb - ra) * t
			var diff := p - c
			var dist := diff.length()
			var sd := dist - r
			if sd < min_sd:
				min_sd = sd
				worst_li = li
				worst_nrm = (diff / dist) if dist > 1e-6 else Vector3.UP
	return {"sd": min_sd, "leg_idx": worst_li, "normal": worst_nrm}

# 세그먼트별 대표 내면 정점에서 고속 거친 탐색(Coarse Search)용 극값 프록시 정점(최대 8개)을 추출한다.
static func _extract_loincloth_seg_proxy_pts(seg_check_pts: Array) -> Array:
	var out: Array = []
	out.resize(seg_check_pts.size())
	for s in seg_check_pts.size():
		var src: PackedVector3Array = seg_check_pts[s]
		var dst := PackedVector3Array()
		if src.is_empty():
			out[s] = dst
			continue
		var min_x := src[0]; var max_x := src[0]
		var min_y := src[0]; var max_y := src[0]
		var min_z := src[0]; var max_z := src[0]
		var corner_lo := src[0]; var corner_hi := src[0]
		for v in src:
			if v.x < min_x.x: min_x = v
			if v.x > max_x.x: max_x = v
			if v.y < min_y.y: min_y = v
			if v.y > max_y.y: max_y = v
			if v.z < min_z.z: min_z = v
			if v.z > max_z.z: max_z = v
			if (v.x + v.y) < (corner_lo.x + corner_lo.y): corner_lo = v
			if (v.x + v.y) > (corner_hi.x + corner_hi.y): corner_hi = v
		for cand in [min_x, max_x, min_y, max_y, min_z, max_z, corner_lo, corner_hi]:
			var dup := false
			for pv in dst:
				if pv.distance_squared_to(cand) < 1e-8:
					dup = true
					break
			if not dup:
				dst.append(cand)
		out[s] = dst
	return out

# 로인클로스 체인(root pitch + true lateral sweep + 상대 굴곡 rel_q)의 활성 세그먼트 다리 최소 부호 거리를 평가한다.
static func _eval_lc_chain_pose(
	th_deg: float, sw_deg: float, rel_q_arr: Array, active_flags: Array,
	bind_targets: PackedVector3Array, xf: Transform3D, pelvis_right: Vector3,
	pel_ax0: Vector3, q_pel: Quaternion, q_pel_inv: Quaternion, out_sign: float,
	max_pelvis_rad: float, max_world_elev_rad: float, check_arr: Array, leg_shapes: Array,
	pad_extra: float = 0.0
) -> Array:
	var divs := check_arr.size()
	var qp := Quaternion(pelvis_right, -deg_to_rad(th_deg) * out_sign).normalized()
	var dir_p := (Basis(qp) * pel_ax0).normalized()
	var sw_ax := pelvis_right.cross(dir_p)
	if sw_ax.length_squared() < 1e-10:
		sw_ax = (xf.basis.z * out_sign).normalized()
	else:
		sw_ax = sw_ax.normalized()
	var q_root := (Quaternion(sw_ax, deg_to_rad(sw_deg)) * qp).normalized()
	if q_root.angle_to(Quaternion.IDENTITY) > max_pelvis_rad:
		return [false, -999.0, q_root, 999.0, -1]
	var root_elev := acos(clampf((Basis(q_root) * pel_ax0).normalized().dot(Vector3.DOWN), -1.0, 1.0))
	if root_elev > max_world_elev_rad:
		return [false, -999.0, q_root, root_elev, -1]
	# Phase A 루트 솔버와 일치하도록 고피치(120°+)에서는 말단 상대 굴곡을 0으로 감쇠한다.
	var flex_w := clampf((120.0 - th_deg) / 45.0, 0.0, 1.0)
	var min_sd := INF
	var worst_li := -1
	var max_elev := root_elev
	var anchor := bind_targets[1]
	var has_legs := not leg_shapes.is_empty()
	for k in divs:
		var a: int = k * 3
		var rq: Quaternion = rel_q_arr[k] if k < rel_q_arr.size() else Quaternion.IDENTITY
		var q_k := q_root
		if k > 0 and flex_w > 0.001:
			var r_loc := Quaternion.IDENTITY.slerp(rq, flex_w).normalized()
			var r_w := (q_pel * r_loc * q_pel_inv).normalized()
			q_k = (q_root * r_w).normalized()
			var ax_k := bind_targets[a + 1].direction_to(bind_targets[a + 4])
			var elev_k := acos(clampf((Basis(q_k) * ax_k).normalized().dot(Vector3.DOWN), -1.0, 1.0))
			if elev_k > max_world_elev_rad:
				# 팁만 수평을 살짝 넘는 경우에는 flex_w 대신 해당 세그먼트를 q_root 쪽으로 좁힌다.
				var excess_t := clampf((elev_k - max_world_elev_rad) / maxf(elev_k - root_elev, 1e-4), 0.0, 1.0)
				q_k = q_k.slerp(q_root, excess_t).normalized()
				elev_k = acos(clampf((Basis(q_k) * ax_k).normalized().dot(Vector3.DOWN), -1.0, 1.0))
			max_elev = maxf(max_elev, elev_k)
		var turn_k := Basis(q_k).orthonormalized()
		if has_legs and bool(active_flags[k]):
			var pts_k: PackedVector3Array = check_arr[k]
			if not pts_k.is_empty():
				var pose_k := Transform3D(turn_k, anchor - turn_k * bind_targets[a + 1]) * xf
				for v in pts_k:
					var p := pose_k * v
					for li in leg_shapes.size():
						var sh: Array = leg_shapes[li]
						var sa: Vector3 = sh[0]
						var sb: Vector3 = sh[1]
						var ra: float = float(sh[2]) + pad_extra
						var rb: float = float(sh[3]) + pad_extra
						var ab := sb - sa
						var ab2 := ab.length_squared()
						var t := clampf((p - sa).dot(ab) / ab2, 0.0, 1.0) if ab2 > 1e-10 else 0.0
						var sd := p.distance_to(sa + ab * t) - (ra + (rb - ra) * t)
						if sd < min_sd:
							min_sd = sd
							worst_li = li
		anchor += turn_k * (bind_targets[a + 4] - bind_targets[a + 1])
	var ok_sd := (min_sd >= 0.0) if min_sd < 1e8 else true
	return [ok_sd, min_sd if min_sd < 1e8 else 1.0, q_root, max_elev, worst_li]

# start_j 본부터 끝단 본까지 q_cand 방향을 유지해 연장할 때 모든 활성 본 대표 정점이 다리 캡슐 바깥인지 검사한다.
# 귀납적으로 u=0(prev_q)이 항상 통과하므로 Phase B 드레이프 중 전체 폴백 스냅(drape_ok=false)을 원천 차단한다.
static func _eval_suffix_leg_ok(
	q_cand: Quaternion, start_j: int, start_anchor: Vector3, b_rests: Array[Vector3],
	xf: Transform3D, bone_col_active: Array[bool], bone_check_pts: Array, leg_shapes: Array
) -> bool:
	if leg_shapes.is_empty():
		return true
	var nb := b_rests.size()
	var turn_c := Basis(q_cand).orthonormalized()
	var anchor := start_anchor
	for m in range(start_j, nb):
		var rest_mw := xf * b_rests[m]
		if bone_col_active[m] and m < bone_check_pts.size():
			var pts_m: PackedVector3Array = bone_check_pts[m]
			if not pts_m.is_empty():
				var pose_m := Transform3D(turn_c, anchor - turn_c * rest_mw) * xf
				for v in pts_m:
					var p := pose_m * v
					for sh in leg_shapes:
						var sa: Vector3 = sh[0]
						var sb: Vector3 = sh[1]
						var ra: float = float(sh[2])
						var rb: float = float(sh[3])
						var ab := sb - sa
						var ab2 := ab.length_squared()
						var t := clampf((p - sa).dot(ab) / ab2, 0.0, 1.0) if ab2 > 1e-10 else 0.0
						if p.distance_to(sa + ab * t) < (ra + (rb - ra) * t):
							return false
		if m + 1 < nb:
			anchor += turn_c * (xf.basis * (b_rests[m + 1] - b_rests[m]))
	return true

# 앞/뒤 로인클로스 전용 2-Phase 두꺼운 가죽(Thick Leather) 연쇄 체인 솔버:
# Phase A) 보수적 루트(rel_q_root)로 벨트 고정(이탈 0mm) 상태에서 관통 0·연속 단일 분기 루트(final_th, final_sw)를 확정한다.
# Phase B) 모든 개별 본(fr 6본 / bk 4본)을 순회하며 EzCloth 물리 굽힘 + 중력 드레이프 + 본별 무릎 감싸기 보정을 적용해
#          철판이 아닌 두꺼운 가죽처럼 매끄러운 곡선으로 휘게 만든다(극단 자세 실패 시 Phase A 폴백).
func _pose_loincloth(panel: Dictionary, bind_targets: PackedVector3Array, xf: Transform3D, leg_shapes: Array, reset := false, gravity_eff := 1.0) -> void:
	var points: PackedVector3Array = panel.points
	var divs: int = int(panel.divisions)
	var out_sign: float = float(panel.get("outward_sign", 1.0))
	var standoff_deg := float(panel.get("rest_standoff_deg", LOINCLOTH_REST_STANDOFF_DEG))
	var standoff_rad := deg_to_rad(standoff_deg)
	var max_pelvis_rad := deg_to_rad(LOINCLOTH_PELVIS_MAX_DEG)
	# 두꺼운 가죽의 물리적 곡률을 온전히 보존하도록 1단계 힌지/처짐 허용 각도를 24°(누적 56°)까지 열어 둔다.
	var max_hinge_deg := 24.0
	var max_world_elev_rad := deg_to_rad(LOINCLOTH_WORLD_MAX_ELEV_DEG)
	var non_hook_rad := deg_to_rad(24.0)
	var pelvis_right := xf.basis.x.normalized()
	var q_pel := xf.basis.orthonormalized().get_rotation_quaternion().normalized()
	var q_pel_inv := q_pel.inverse()
	var axis0 := bind_targets[1].direction_to(bind_targets[4])
	var seg_col_active: Array = panel.get("seg_col_active", [])
	var active_flags: Array = []
	active_flags.resize(divs)
	var has_active_seg := false
	for k in divs:
		var on := bool(seg_col_active[k]) if seg_col_active.size() == divs else true
		active_flags[k] = on
		if on:
			has_active_seg = true
	var prev_rel_arr: Array = panel.get("prev_rel_q", [])
	var has_prev := (not reset) and bool(panel.get("has_prev_pose", false)) and prev_rel_arr.size() == divs
	var prev_base_th := float(panel.get("prev_base_th", standoff_deg))
	var prev_base_sw := float(panel.get("prev_base_sw", 0.0))

	# 1단계: 물리 스트립에서 두꺼운 가죽 굽힘이 살아 있는 세그먼트 회전 및 (phys_th, phys_sw, rel_q_loc) 추출.
	var seg_q_phys: Array[Quaternion] = []
	seg_q_phys.resize(divs)
	var previous := Quaternion.IDENTITY
	var prev_pitch := standoff_rad
	for k in divs:
		var a: int = k * 3
		var axis := bind_targets[a + 1].direction_to(bind_targets[a + 4])
		var avg_dir := Vector3.ZERO
		var rail_pitch_max := -INF
		for j in 3:
			var d_j := points[a + j + 3] - points[a + j]
			if d_j.length_squared() > 1e-10:
				var dn := d_j.normalized()
				avg_dir += dn
				rail_pitch_max = maxf(rail_pitch_max, _outward_pitch_rad(axis, dn, pelvis_right, out_sign))
		var eff_dir := axis if avg_dir.length_squared() < 1e-10 else avg_dir.normalized()
		var avg_pitch := _outward_pitch_rad(axis, eff_dir, pelvis_right, out_sign)
		var eff_pitch := lerpf(avg_pitch, maxf(avg_pitch, rail_pitch_max), 0.70) if rail_pitch_max > -1e8 else avg_pitch
		if eff_pitch > avg_pitch + 1e-4:
			eff_dir = (Quaternion(pelvis_right, -(eff_pitch - avg_pitch) * out_sign) * eff_dir).normalized()
		# 말단 세그먼트(k > 0)는 아래쪽으로 -18°까지 처질 수 있게 허용해 중력/바람에 따른 자연스러운 커브를 살린다.
		var min_pitch_k := standoff_rad if k == 0 else deg_to_rad(-18.0)
		var pitch_clamped := clampf(eff_pitch, min_pitch_k, max_pelvis_rad)
		var q_hinge := Quaternion(pelvis_right, -pitch_clamped * out_sign).normalized()
		var q := q_hinge
		if eff_pitch > min_pitch_k:
			var lat_blend := smoothstep(min_pitch_k, min_pitch_k + deg_to_rad(10.0), eff_pitch)
			var q_dir := Quaternion(axis, eff_dir)
			var q_lat := (q_dir * q_hinge.inverse()).normalized()
			var lat_ang := q_lat.angle_to(Quaternion.IDENTITY)
			var max_lat := deg_to_rad(16.0 if k == 0 else 22.0) * lat_blend
			if lat_ang > max_lat and lat_ang > 1e-6:
				q_lat = Quaternion.IDENTITY.slerp(q_lat, max_lat / lat_ang).normalized()
			elif lat_blend < 1.0:
				q_lat = Quaternion.IDENTITY.slerp(q_lat, lat_blend).normalized()
			q = (q_lat * q_hinge).normalized()
		var seg_dir := (Basis(q) * axis).normalized()
		var elev := acos(clampf(seg_dir.dot(Vector3.DOWN), -1.0, 1.0))
		if elev > max_world_elev_rad:
			var q_back := (Quaternion(pelvis_right, (elev - max_world_elev_rad) * out_sign) * q).normalized()
			var back_dir := (Basis(q_back) * axis).normalized()
			if acos(clampf(back_dir.dot(Vector3.DOWN), -1.0, 1.0)) < elev and _outward_pitch_rad(axis, back_dir, pelvis_right, out_sign) >= min_pitch_k:
				q = q_back
		var cur_pitch := _outward_pitch_rad(axis, (Basis(q) * axis).normalized(), pelvis_right, out_sign)
		if k > 0:
			var min_tip_pitch := maxf(min_pitch_k, prev_pitch - non_hook_rad)
			if cur_pitch < min_tip_pitch:
				var q_lift := (Quaternion(pelvis_right, -(min_tip_pitch - cur_pitch) * out_sign) * q).normalized()
				var lift_dir := (Basis(q_lift) * axis).normalized()
				if acos(clampf(lift_dir.dot(Vector3.DOWN), -1.0, 1.0)) <= max_world_elev_rad and q_lift.angle_to(Quaternion.IDENTITY) <= max_pelvis_rad:
					q = q_lift
			q = _limit(previous, q, max_hinge_deg)
		previous = q
		prev_pitch = _outward_pitch_rad(axis, (Basis(q) * axis).normalized(), pelvis_right, out_sign)
		seg_q_phys[k] = q

	# 물리 루트(seg 0)의 피치(phys_th) 및 진성 횡방향 스윕(phys_sw)을 분해한다.
	var dir0 := (Basis(seg_q_phys[0]) * axis0).normalized()
	var phys_th_rad := clampf(_outward_pitch_rad(axis0, dir0, pelvis_right, out_sign), standoff_rad, max_pelvis_rad)
	var qp0 := Quaternion(pelvis_right, -phys_th_rad * out_sign).normalized()
	var dir_p0 := (Basis(qp0) * axis0).normalized()
	var sw_ax0 := pelvis_right.cross(dir_p0)
	var phys_sw_rad := 0.0
	if sw_ax0.length_squared() >= 1e-10:
		sw_ax0 = sw_ax0.normalized()
		phys_sw_rad = clampf(atan2(dir_p0.cross(dir0).dot(sw_ax0), clampf(dir_p0.dot(dir0), -1.0, 1.0)), deg_to_rad(-16.0), deg_to_rad(16.0))
	var phys_th := clampf(rad_to_deg(phys_th_rad), standoff_deg, LOINCLOTH_PELVIS_MAX_DEG)
	# 고피치(Sprint 등 무릎 상승 구간)에서는 물리 횡드리프트가 스윕 여유 각도를 잠식하지 않도록 0°로 감쇠한다.
	var sw_fade := clampf((85.0 - maxf(phys_th, prev_base_th if has_prev else 0.0)) / 35.0, 0.0, 1.0)
	var phys_sw := clampf(rad_to_deg(phys_sw_rad), -8.0, 8.0) * sw_fade
	var q_root_phys := (Quaternion(sw_ax0.normalized() if sw_ax0.length_squared() >= 1e-10 else (xf.basis.z * out_sign).normalized(), deg_to_rad(phys_sw)) * qp0).normalized()
	# 월드 수평 상한(95°)을 만족하는 물리 루트 피치 상한으로 사전 제한한다.
	var phys_elev := acos(clampf((Basis(q_root_phys) * axis0).normalized().dot(Vector3.DOWN), -1.0, 1.0))
	if phys_elev > max_world_elev_rad:
		phys_th = maxf(standoff_deg, phys_th - rad_to_deg(phys_elev - max_world_elev_rad))
		qp0 = Quaternion(pelvis_right, -deg_to_rad(phys_th) * out_sign).normalized()
		dir_p0 = (Basis(qp0) * axis0).normalized()
		sw_ax0 = pelvis_right.cross(dir_p0)
		q_root_phys = (Quaternion(sw_ax0.normalized() if sw_ax0.length_squared() >= 1e-10 else (xf.basis.z * out_sign).normalized(), deg_to_rad(phys_sw)) * qp0).normalized()

	# 골반 로컬 상대 굴곡(rel_q_loc): 가죽 곡률 보존을 위해 인접 24° 이하, 누적 56° 이하로 확장한다.
	var rel_q_loc: Array = []
	rel_q_loc.resize(divs)
	rel_q_loc[0] = Quaternion.IDENTITY
	var q_root_phys_inv := q_root_phys.inverse()
	for k in range(1, divs):
		var rw := (q_root_phys_inv * seg_q_phys[k]).normalized()
		var rl := (q_pel_inv * rw * q_pel).normalized()
		rl = _limit(Quaternion.IDENTITY, rl, 56.0)
		rl = _limit(rel_q_loc[k - 1] as Quaternion, rl, max_hinge_deg)
		rel_q_loc[k] = rl
	# 시간 감쇠(slerp 0.18)와 세그먼트별 변화율 제한(<=0.9*k°/frame)으로 대기 잔떨림을 3.0° 미만으로 억제하면서 누적 가죽 곡률(56°)은 유지한다.
	var rel_q_final: Array = []
	rel_q_final.resize(divs)
	rel_q_final[0] = Quaternion.IDENTITY
	for k in range(1, divs):
		var rq_sm: Quaternion = rel_q_loc[k]
		if has_prev:
			rq_sm = (prev_rel_arr[k] as Quaternion).slerp(rq_sm, 0.18).normalized()
			rq_sm = _limit(prev_rel_arr[k] as Quaternion, rq_sm, 0.9 * float(k))
		rq_sm = _limit(Quaternion.IDENTITY, rq_sm, 56.0)
		rq_sm = _limit(rel_q_final[k - 1] as Quaternion, rq_sm, max_hinge_deg)
		rel_q_final[k] = rq_sm
	# Phase A 루트 탐색에는 보수적 상대 굴곡(인접 12° / 누적 14°)만 사용해 팁 처짐으로 인한 과도한 허리 들림을 막는다.
	var rel_q_root: Array = []
	rel_q_root.resize(divs)
	rel_q_root[0] = Quaternion.IDENTITY
	for k in range(1, divs):
		var rr_c: Quaternion = _limit(Quaternion.IDENTITY, rel_q_final[k] as Quaternion, 14.0)
		rr_c = _limit(rel_q_root[k - 1] as Quaternion, rr_c, 12.0)
		rel_q_root[k] = rr_c

	# 연속 감쇠 후보(cand_th, cand_sw)를 먼저 계산해 Check 0이 허벅지 반대편으로 순간 터널링하지 않게 하고 하강 보폭도 ±12°로 제한한다.
	var damp_rate := 0.22
	var cand_th := clampf(lerpf(prev_base_th, phys_th, damp_rate), prev_base_th - 12.0, prev_base_th + 12.0) if has_prev else phys_th
	var cand_sw := clampf(lerpf(prev_base_sw, phys_sw, damp_rate), prev_base_sw - 12.0, prev_base_sw + 12.0) if has_prev else phys_sw

	# Phase A (2단계): 루트 오프셋 이탈 0 상태에서 활성 세그먼트만 고속 프록시 탐색 -> 전체 메쉬 보장.
	var seg_check_pts: Array = panel.get("seg_check_pts", [])
	var seg_proxy_pts: Array = panel.get("seg_proxy_pts", seg_check_pts)
	var use_col := has_active_seg and (not leg_shapes.is_empty()) and (seg_check_pts.size() == divs)
	var win_th := cand_th
	var win_sw := cand_sw
	var lifted_any := false
	if use_col:
		# 옆으로 스윕된 상태(|prev_base_sw| >= 8°)에서는 Check 0을 건너뛰고 2-B로 보내
		# 피치(th)를 높이 유지한 채 스윕(|sw| -> 0°)부터 먼저 풀게 해 허벅지 뒤쪽 막다른 주머니 진입을 막는다.
		var swept_out := has_prev and absf(prev_base_sw) >= 8.0
		var high_pitch := has_prev and prev_base_th >= 100.0
		var sw_target := 0.0 if (swept_out or high_pitch) else cand_sw
		var sw_w := 1.45 if swept_out else 1.15
		var th_drop_lim := 3.0 if swept_out else 20.0
		var th_min_ref := maxf(standoff_deg, prev_base_th - th_drop_lim) if has_prev else standoff_deg
		var th_max_ref := minf(LOINCLOTH_PELVIS_MAX_DEG, prev_base_th + 20.0) if has_prev else LOINCLOTH_PELVIS_MAX_DEG
		var r0: Array = [false] if swept_out else _eval_lc_chain_pose(cand_th, cand_sw, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_check_pts, leg_shapes, 0.0)
		if not bool(r0[0]):
			lifted_any = true
			var found := false
			# 2-A: 직전 스윕이 없고 저피치(<=115°)일 때만 빠른 1D 피치 스캔으로 Idle/Attack을 즉시 해소한다.
			#      고피치(Sprint 등 >115°)는 2-B로 넘겨 한 프레임 일찍 자연스럽게 횡방향 스윕을 시작한다.
			if ((not has_prev) or absf(prev_base_sw) < 1.0) and cand_th <= 115.0:
				var scan_lo := maxf(cand_th, standoff_deg)
				var scan_hi := 115.0
				var win_1d := -1.0
				var th_scan := scan_lo + 6.0
				while th_scan <= scan_hi + 0.01:
					var tc := minf(th_scan, scan_hi)
					var rp1: Array = _eval_lc_chain_pose(tc, cand_sw, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_proxy_pts, leg_shapes, 0.0)
					if bool(rp1[0]):
						win_1d = tc
						break
					if tc >= scan_hi:
						break
					th_scan += 6.0
				if win_1d >= 0.0:
					var lo1 := maxf(scan_lo, win_1d - 6.0)
					var hi1 := win_1d
					for _bi1 in 5:
						var mid1 := 0.5 * (lo1 + hi1)
						var rm1: Array = _eval_lc_chain_pose(mid1, cand_sw, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_proxy_pts, leg_shapes, 0.0)
						if bool(rm1[0]):
							hi1 = mid1
						else:
							lo1 = mid1
					# 전체 대표 메쉬(seg_check_pts) 검증 및 필요 시 1°~4° 상향 보정.
					for bump in [0.0, 1.0, 2.0, 3.0, 4.0]:
						var tb := minf(hi1 + bump, scan_hi)
						var rf1: Array = _eval_lc_chain_pose(tb, cand_sw, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_check_pts, leg_shapes, 0.0)
						if bool(rf1[0]):
							win_th = tb
							win_sw = cand_sw
							found = true
							break
			# 2-B: 1D 피치만으로 부족하거나 고피치/스윕 중이면 연속 국소 2D 탐색(상부 통과 후 스윕 복귀 보장).
			if not found and has_prev:
				var best_c := INF
				var th_lo := int(th_min_ref)
				var th_hi := int(th_max_ref)
				var sw_lo := int(maxf(-60.0, prev_base_sw - 32.0))
				var sw_hi := int(minf(60.0, prev_base_sw + 32.0))
				for th_i in range(th_lo, th_hi + 1, 4):
					var th := float(th_i)
					for sw_i in range(sw_lo, sw_hi + 1, 4):
						var sw := float(sw_i)
						var rr: Array = _eval_lc_chain_pose(th, sw, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_proxy_pts, leg_shapes, 0.0)
						if bool(rr[0]):
							var d_prev := sqrt((th - prev_base_th) * (th - prev_base_th) + (sw - prev_base_sw) * (sw - prev_base_sw))
							var c := 0.8 * d_prev + 0.25 * absf(th - cand_th) + sw_w * absf(sw - sw_target)
							if c < best_c:
								best_c = c
								win_th = th
								win_sw = sw
								found = true
			# 2-C: 초기화 프레임(reset/f=0) 또는 국소 탐색 실패 시 전역 격자 탐색(step 6°).
			if not found:
				var best_cg := INF
				var fb_sd := -INF
				var fb_th := cand_th
				var fb_sw := cand_sw
				for th_i in range(int(standoff_deg), int(LOINCLOTH_PELVIS_MAX_DEG) + 1, 6):
					var th := float(th_i)
					for sw_i in range(-60, 61, 6):
						var sw := float(sw_i)
						var rg: Array = _eval_lc_chain_pose(th, sw, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_proxy_pts, leg_shapes, 0.0)
						if bool(rg[0]):
							var cg := (0.25 * th + 3.0 * absf(sw)) if (not has_prev) else (2.5 * sqrt((th - prev_base_th) * (th - prev_base_th) + (sw - prev_base_sw) * (sw - prev_base_sw)) + 0.20 * th + 0.80 * absf(sw) + (3.0 * maxf(0.0, th_min_ref - th) if swept_out else 0.0))
							if cg < best_cg:
								best_cg = cg
								win_th = th
								win_sw = sw
								found = true
						elif float(rg[1]) > fb_sd:
							fb_sd = float(rg[1])
							fb_th = th
							fb_sw = sw
				if not found:
					win_th = fb_th
					win_sw = fb_sw
			# 프록시 승리 지점을 전체 대표 메쉬(seg_check_pts)로 엄격 검증하고 필요 시 ±2..16° 최소 비용 보정(필요 시 전역 구출).
			var rf_chk: Array = _eval_lc_chain_pose(win_th, win_sw, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_check_pts, leg_shapes, 0.0)
			if not bool(rf_chk[0]):
				var best_f_sd := float(rf_chk[1])
				var best_f_th := win_th
				var best_f_sw := win_sw
				var fixed_full := false
				for rad_d in [2.0, 4.0, 6.0, 8.0, 12.0, 16.0]:
					var best_rc := INF
					var best_rt := win_th
					var best_rs := win_sw
					for off in [Vector2(1, 0), Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, -1), Vector2(1, 1), Vector2(-1, -1), Vector2(-1, 1)]:
						var ct := clampf(win_th + off.x * rad_d, th_min_ref, LOINCLOTH_PELVIS_MAX_DEG)
						var cs := clampf(win_sw + off.y * rad_d, -60.0, 60.0)
						var rfc: Array = _eval_lc_chain_pose(ct, cs, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_check_pts, leg_shapes, 0.0)
						if bool(rfc[0]):
							var d_pr := sqrt((ct - prev_base_th) * (ct - prev_base_th) + (cs - prev_base_sw) * (cs - prev_base_sw)) if has_prev else 0.0
							var rc := 0.8 * d_pr + 0.25 * absf(ct - cand_th) + sw_w * absf(cs - sw_target)
							if rc < best_rc:
								best_rc = rc
								best_rt = ct
								best_rs = cs
								fixed_full = true
						elif float(rfc[1]) > best_f_sd:
							best_f_sd = float(rfc[1])
							best_f_th = ct
							best_f_sw = cs
					if fixed_full:
						win_th = best_rt
						win_sw = best_rs
						break
				if not fixed_full:
					# 프록시와 실제 메쉬가 모두 어긋난 극단 자세에서는 전체 메쉬 전역 격자(8°)로 관통 0 해를 구출한다.
					var best_rg := INF
					var rescued := false
					for th_i in range(int(standoff_deg), int(LOINCLOTH_PELVIS_MAX_DEG) + 1, 8):
						var th := float(th_i)
						for sw_i in range(-60, 61, 8):
							var sw := float(sw_i)
							var rrs: Array = _eval_lc_chain_pose(th, sw, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_check_pts, leg_shapes, 0.0)
							if bool(rrs[0]):
								var cg_r := (0.25 * th + 3.0 * absf(sw)) if (not has_prev) else (2.5 * sqrt((th - prev_base_th) * (th - prev_base_th) + (sw - prev_base_sw) * (sw - prev_base_sw)) + 0.20 * th + 0.80 * absf(sw) + (3.0 * maxf(0.0, th_min_ref - th) if swept_out else 0.0))
								if cg_r < best_rg:
									best_rg = cg_r
									best_f_th = th
									best_f_sw = sw
									rescued = true
							elif (not rescued) and float(rrs[1]) > best_f_sd:
								best_f_sd = float(rrs[1])
								best_f_th = th
								best_f_sw = sw
					win_th = best_f_th
					win_sw = best_f_sw
			# 5단계 좌표 미세 최적화(2.0° -> 0.125°)로 격자 계단 현상을 제거하고 연속적 부드러움을 확보한다.
			var step_r := 2.0
			for _ri in 5:
				var cur_cost := (0.25 * absf(win_th - cand_th) + sw_w * absf(win_sw - sw_target)) + ((0.8 * sqrt((win_th - prev_base_th) * (win_th - prev_base_th) + (win_sw - prev_base_sw) * (win_sw - prev_base_sw))) if has_prev else 0.0)
				for dir in [Vector2(-1, 0), Vector2(0, -1), Vector2(0, 1), Vector2(1, 0)]:
					var ct := clampf(win_th + dir.x * step_r, th_min_ref, th_max_ref)
					var cs := clampf(win_sw + dir.y * step_r, -60.0, 60.0)
					var c_new := (0.25 * absf(ct - cand_th) + sw_w * absf(cs - sw_target)) + ((0.8 * sqrt((ct - prev_base_th) * (ct - prev_base_th) + (cs - prev_base_sw) * (cs - prev_base_sw))) if has_prev else 0.0)
					if c_new < cur_cost - 1e-4:
						var rr2: Array = _eval_lc_chain_pose(ct, cs, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_check_pts, leg_shapes, 0.0)
						if bool(rr2[0]):
							win_th = ct
							win_sw = cs
							cur_cost = c_new
				step_r *= 0.5

	# Phase A (3단계): 비대칭 시간 감쇠(Check 0 통과 시 cand 유지, 보정 발생 시에만 0.35 lerp 후 관통 방지 이진 전진).
	var final_th := win_th
	var final_sw := win_sw
	if lifted_any and has_prev:
		var sm_th := lerpf(prev_base_th, win_th, 0.35)
		var sm_sw := lerpf(prev_base_sw, win_sw, 0.35)
		if bool(_eval_lc_chain_pose(sm_th, sm_sw, rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_check_pts, leg_shapes, 0.0)[0]):
			final_th = sm_th
			final_sw = sm_sw
		else:
			var lo_t := 0.35
			var hi_t := 1.0
			for _bs in 6:
				var mid_t := 0.5 * (lo_t + hi_t)
				if bool(_eval_lc_chain_pose(lerpf(prev_base_th, win_th, mid_t), lerpf(prev_base_sw, win_sw, mid_t), rel_q_root, active_flags, bind_targets, xf, pelvis_right, axis0, q_pel, q_pel_inv, out_sign, max_pelvis_rad, max_world_elev_rad, seg_check_pts, leg_shapes, 0.0)[0]):
					hi_t = mid_t
				else:
					lo_t = mid_t
			final_th = lerpf(prev_base_th, win_th, hi_t)
			final_sw = lerpf(prev_base_sw, win_sw, hi_t)

	# 확정된 루트 회전 및 Phase A 안전 폴백 세그먼트/본 포즈 생성.
	var qp_f := Quaternion(pelvis_right, -deg_to_rad(final_th) * out_sign).normalized()
	var dir_pf := (Basis(qp_f) * axis0).normalized()
	var sw_ax_f := pelvis_right.cross(dir_pf)
	var q_root_f := (Quaternion(sw_ax_f.normalized() if sw_ax_f.length_squared() >= 1e-10 else (xf.basis.z * out_sign).normalized(), deg_to_rad(final_sw)) * qp_f).normalized()
	var root_elev_f := acos(clampf((Basis(q_root_f) * axis0).normalized().dot(Vector3.DOWN), -1.0, 1.0))
	var flex_w_base := clampf((120.0 - final_th) / 45.0, 0.0, 1.0)
	var base_seg_q: Array[Quaternion] = []
	base_seg_q.resize(divs)
	for k in divs:
		var q_k := q_root_f
		if k > 0 and flex_w_base > 0.001:
			var r_loc_f := Quaternion.IDENTITY.slerp(rel_q_root[k] as Quaternion, flex_w_base).normalized()
			var r_w_f := (q_pel * r_loc_f * q_pel_inv).normalized()
			q_k = (q_root_f * r_w_f).normalized()
			var a_f: int = k * 3
			var ax_kf := bind_targets[a_f + 1].direction_to(bind_targets[a_f + 4])
			var elev_kf := acos(clampf((Basis(q_k) * ax_kf).normalized().dot(Vector3.DOWN), -1.0, 1.0))
			if elev_kf > max_world_elev_rad:
				var excess_tf := clampf((elev_kf - max_world_elev_rad) / maxf(elev_kf - root_elev_f, 1e-4), 0.0, 1.0)
				q_k = q_k.slerp(q_root_f, excess_tf).normalized()
		if k > 0:
			q_k = _limit(base_seg_q[k - 1], q_k, 12.0)
		base_seg_q[k] = q_k

	var base_seg_poses: Array[Transform3D] = []
	base_seg_poses.resize(divs)
	var base_anchor := bind_targets[1]
	for k in divs:
		var a: int = k * 3
		var turn_b := Basis(base_seg_q[k]).orthonormalized()
		base_seg_poses[k] = Transform3D(turn_b, base_anchor - turn_b * bind_targets[a + 1]) * xf
		base_anchor += turn_b * (bind_targets[a + 4] - bind_targets[a + 1])

	var ids: PackedInt32Array = panel.ids
	var nb := ids.size()
	var base_bone_poses: Array[Transform3D] = []
	base_bone_poses.resize(nb)
	for j in nb:
		var sec_j := mini(floori(float(j) * float(divs) / float(maxi(nb, 1))), divs - 1)
		base_bone_poses[j] = base_seg_poses[sec_j]

	# Phase B: 개별 본(fr 6본 / bk 4본) 순회로 두꺼운 가죽 EzCloth 굽힘 + 중력 드레이프 + 본별 무릎 감싸기를 적용한다.
	var b_rests_src: Array = panel.get("active_bone_rests", panel.get("bone_rests", []))
	var b_rests: Array[Vector3] = []
	b_rests.resize(nb)
	if b_rests_src.size() == nb:
		for j in nb:
			b_rests[j] = b_rests_src[j] as Vector3
	else:
		# 방어 폴백: 본 휴지 좌표가 어긋난 경우 bind_targets 기준 선형 보간 좌표를 로컬 공간으로 환원한다.
		var xf_inv_b := xf.affine_inverse()
		var r0_loc := xf_inv_b * bind_targets[1]
		var r1_loc := xf_inv_b * bind_targets[divs * 3 + 1]
		for j in nb:
			b_rests[j] = r0_loc.lerp(r1_loc, float(j) / float(maxi(nb - 1, 1)))

	var bone_check_pts: Array = panel.get("bone_check_pts", [])
	var has_bone_pts := bone_check_pts.size() == nb
	var bone_col_active: Array[bool] = []
	bone_col_active.resize(nb)
	for j in nb:
		var sec_c := mini(floori(float(j) * float(divs) / float(maxi(nb, 1))), divs - 1)
		bone_col_active[j] = (j > 0) and bool(active_flags[sec_c])

	var prev_drape_u_in: Array = panel.get("prev_drape_u", [])
	var next_drape_u: Array[float] = []
	next_drape_u.resize(nb)
	for j in nb:
		next_drape_u[j] = 1.0

	var bone_hinge_deg := 18.0 if nb >= 5 else 24.0
	var grav_w := clampf(gravity_eff, 0.0, 1.5)
	var flex_w_b := clampf((145.0 - final_th) / 55.0, 0.45, 1.0)
	var bone_rel_loc: Array[Quaternion] = []
	bone_rel_loc.resize(nb)
	for j in nb:
		var u_seg := (float(j) / float(maxi(nb - 1, 1))) * float(maxi(divs - 1, 0))
		var s0 := clampi(int(floor(u_seg)), 0, maxi(divs - 1, 0))
		var s1 := clampi(s0 + 1, 0, maxi(divs - 1, 0))
		var frac_s := clampf(u_seg - float(s0), 0.0, 1.0)
		var r_raw := (rel_q_final[s0] as Quaternion).slerp(rel_q_final[s1] as Quaternion, frac_s).normalized()
		bone_rel_loc[j] = Quaternion.IDENTITY.slerp(r_raw, flex_w_b).normalized()

	var bone_q: Array[Quaternion] = []
	bone_q.resize(nb)
	var bone_poses: Array[Transform3D] = []
	bone_poses.resize(nb)
	var drape_ok := nb > 0
	if drape_ok:
		bone_q[0] = q_root_f
		var b_anchor := xf * b_rests[0]
		var turn0 := Basis(bone_q[0]).orthonormalized()
		bone_poses[0] = Transform3D(turn0, b_anchor - turn0 * (xf * b_rests[0])) * xf
		if nb > 1:
			b_anchor += turn0 * (xf.basis * (b_rests[1] - b_rests[0]))
		for j in range(1, nb):
			var prev_q := bone_q[j - 1]
			var prev_u := float(prev_drape_u_in[j]) if (has_prev and prev_drape_u_in.size() == nb) else 1.0
			# 1) EzCloth 물리 상대 회전 증분을 현재 본에 부드럽게 전달한다.
			var d_rel_loc := (bone_rel_loc[j - 1].inverse() * bone_rel_loc[j]).normalized()
			var d_rel_w := (q_pel * d_rel_loc * q_pel_inv).normalized()
			var q_phys_j := (prev_q * d_rel_w).normalized()
			# 2) 두꺼운 가죽 중력 드레이프: 수평에 가까워질수록(sin(elev)) 아래쪽으로 묵직하게 말려 떨어진다.
			var q_target_j := q_phys_j
			var rest_dir_j := (b_rests[j] - b_rests[j - 1]) if j == nb - 1 else (b_rests[j + 1] - b_rests[j])
			var seg_axis_j := (xf.basis * rest_dir_j)
			seg_axis_j = axis0 if seg_axis_j.length_squared() < 1e-10 else seg_axis_j.normalized()
			var prev_dir := (Basis(prev_q) * seg_axis_j).normalized()
			var prev_elev := acos(clampf(prev_dir.dot(gravity_direction), -1.0, 1.0))
			if grav_w > 0.001 and prev_elev > deg_to_rad(5.0):
				var frac_j := float(j) / float(maxi(nb - 1, 1))
				# 4~5mm 두꺼운 안장 가죽 수준의 중력 드레이프로 과도한 쳐짐 없이 자연스러운 곡선을 형성한다.
				var drape_cap := (lerpf(6.5, 11.5, frac_j) if nb >= 5 else lerpf(7.0, 12.0, frac_j)) * grav_w
				var drape_rad := minf(prev_elev - deg_to_rad(3.0), deg_to_rad(drape_cap) * sin(prev_elev))
				if drape_rad > 1e-4:
					var drape_ax := prev_dir.cross(gravity_direction)
					if drape_ax.length_squared() > 1e-8:
						q_target_j = (Quaternion(drape_ax.normalized(), drape_rad) * q_phys_j).normalized()
			var targ_elev := acos(clampf((Basis(q_target_j) * seg_axis_j).normalized().dot(Vector3.DOWN), -1.0, 1.0))
			if targ_elev > max_world_elev_rad:
				var et_j := clampf((targ_elev - max_world_elev_rad) / maxf(targ_elev - prev_elev, 1e-4), 0.0, 1.0)
				q_target_j = q_target_j.slerp(prev_q, et_j).normalized()
			q_target_j = _limit(Quaternion.IDENTITY, q_target_j, LOINCLOTH_PELVIS_MAX_DEG)
			q_target_j = _limit(prev_q, q_target_j, bone_hinge_deg)

			# 3) 본별 귀납적 접미사 충돌 검사(비활성 j=1이 활성 j=2..5를 허벅지 안으로 밀지 않도록 모든 j>=1에서 수행).
			var q_j := q_target_j
			var has_next_j := (j + 1) < nb
			if use_col and has_bone_pts:
				if _eval_suffix_leg_ok(q_target_j, j, b_anchor, b_rests, xf, bone_col_active, bone_check_pts, leg_shapes):
					var u_ease := lerpf(prev_u, 1.0, 0.20) if has_prev else 1.0
					var q_ease := prev_q.slerp(q_target_j, u_ease).normalized()
					if _eval_suffix_leg_ok(q_ease, j, b_anchor, b_rests, xf, bone_col_active, bone_check_pts, leg_shapes):
						q_j = q_ease
						next_drape_u[j] = u_ease
					else:
						q_j = q_target_j
						next_drape_u[j] = 1.0
				elif _eval_suffix_leg_ok(prev_q, j, b_anchor, b_rests, xf, bone_col_active, bone_check_pts, leg_shapes):
					var lo_u := 0.0
					var hi_u := 1.0
					for _bu in 5:
						var mid_u := 0.5 * (lo_u + hi_u)
						var q_mid := prev_q.slerp(q_target_j, mid_u).normalized()
						if _eval_suffix_leg_ok(q_mid, j, b_anchor, b_rests, xf, bone_col_active, bone_check_pts, leg_shapes):
							lo_u = mid_u
						else:
							hi_u = mid_u
					var u_fin := lo_u
					if has_prev and lo_u > prev_u:
						u_fin = lerpf(prev_u, lo_u, 0.20)
						if not _eval_suffix_leg_ok(prev_q.slerp(q_target_j, u_fin).normalized(), j, b_anchor, b_rests, xf, bone_col_active, bone_check_pts, leg_shapes):
							u_fin = lo_u
					q_j = prev_q.slerp(q_target_j, u_fin).normalized()
					next_drape_u[j] = u_fin
				else:
					# 드문 극단 자세에서는 외곽으로 2°~18° 세밀하게 감아 올려 무릎 위를 매끄럽게 감싼다.
					var wrapped := false
					for out_d in [2.0, 4.0, 6.0, 9.0, 12.0, 15.0, 18.0]:
						var q_out := (Quaternion(pelvis_right, -deg_to_rad(out_d) * out_sign) * prev_q).normalized()
						q_out = _limit(Quaternion.IDENTITY, q_out, LOINCLOTH_PELVIS_MAX_DEG)
						q_out = _limit(prev_q, q_out, bone_hinge_deg)
						var elev_out := acos(clampf((Basis(q_out) * seg_axis_j).normalized().dot(Vector3.DOWN), -1.0, 1.0))
						if elev_out <= max_world_elev_rad and _eval_suffix_leg_ok(q_out, j, b_anchor, b_rests, xf, bone_col_active, bone_check_pts, leg_shapes):
							q_j = q_out
							next_drape_u[j] = 0.0
							wrapped = true
							break
					if not wrapped:
						drape_ok = false
						break
			else:
				var u_free := lerpf(prev_u, 1.0, 0.20) if has_prev else 1.0
				q_j = prev_q.slerp(q_target_j, u_free).normalized()
				next_drape_u[j] = u_free

			q_j = _limit(prev_q, q_j, bone_hinge_deg)
			q_j = _limit(Quaternion.IDENTITY, q_j, LOINCLOTH_PELVIS_MAX_DEG)
			bone_q[j] = q_j
			var turn_j := Basis(q_j).orthonormalized()
			bone_poses[j] = Transform3D(turn_j, b_anchor - turn_j * (xf * b_rests[j])) * xf
			if has_next_j:
				b_anchor += turn_j * (xf.basis * (b_rests[j + 1] - b_rests[j]))

	panel.prev_base_th = final_th
	panel.prev_base_sw = final_sw
	panel.prev_rel_q = rel_q_final
	panel.has_prev_pose = true

	# 최종 본 포즈 반영 및 디버그/텔레메트리 포인트 동기화(루트 오프셋 0 고정).
	var sync_pts := points.duplicate() if lifted_any else PackedVector3Array()
	if drape_ok:
		panel.prev_drape_u = next_drape_u
		for j in nb:
			skin[ids[j]] = bone_poses[j]
		if lifted_any:
			var sync_anchor := bind_targets[1]
			for k in divs:
				var u_k := (float(k) / float(maxi(divs - 1, 1))) * float(maxi(nb - 1, 0))
				var j0 := clampi(int(floor(u_k)), 0, maxi(nb - 1, 0))
				var j1 := clampi(j0 + 1, 0, maxi(nb - 1, 0))
				var turn_s := Basis(bone_q[j0].slerp(bone_q[j1], clampf(u_k - float(j0), 0.0, 1.0)).normalized()).orthonormalized()
				var a: int = k * 3
				for lane in 3:
					sync_pts[a + lane + 3] = sync_anchor + turn_s * (bind_targets[a + lane + 3] - bind_targets[a + 1])
				sync_anchor += turn_s * (bind_targets[a + 4] - bind_targets[a + 1])
			panel.points = sync_pts
	else:
		var zero_u: Array[float] = []
		zero_u.resize(nb)
		for j in nb:
			zero_u[j] = 0.0
			skin[ids[j]] = base_bone_poses[j]
		panel.prev_drape_u = zero_u
		if lifted_any:
			var sync_anchor_b := bind_targets[1]
			for k in divs:
				var a: int = k * 3
				var turn_sb := Basis(base_seg_q[k]).orthonormalized()
				for lane in 3:
					sync_pts[a + lane + 3] = sync_anchor_b + turn_sb * (bind_targets[a + lane + 3] - bind_targets[a + 1])
				sync_anchor_b += turn_sb * (bind_targets[a + 4] - bind_targets[a + 1])
			panel.points = sync_pts

static func _limit(from: Quaternion, to: Quaternion, degrees: float) -> Quaternion:
	var angle := from.angle_to(to)
	return from.slerp(to, deg_to_rad(degrees) / angle).normalized() if angle > deg_to_rad(degrees) else to

# Top cards and headgear retain original weights. Five lanes (10 bones) cover
# the real hair volume (Back-L/C/R, Side-L/R) derived from connected card centroids,
# preserving ALL 4 original body-skin slots (zero dropped weights).
func _hair(actor: RefCounted) -> bool:
	hair_base = actor.bone_names.size()
	if head < 0:
		return false
	var lane_specs := [
		{"tag": "BL", "start": Vector3(-0.055, HAIR_TOP, -0.055), "tip": Vector3(-0.062, HAIR_TOP - 0.115, -0.072), "side": Vector3.RIGHT},
		{"tag": "BC", "start": Vector3(0.000, HAIR_TOP, -0.070), "tip": Vector3(0.000, HAIR_TOP - 0.120, -0.088), "side": Vector3.RIGHT},
		{"tag": "BR", "start": Vector3(0.055, HAIR_TOP, -0.055), "tip": Vector3(0.062, HAIR_TOP - 0.115, -0.072), "side": Vector3.RIGHT},
		{"tag": "SL", "start": Vector3(-0.072, HAIR_TOP, 0.015), "tip": Vector3(-0.080, HAIR_TOP - 0.105, 0.005), "side": Vector3.BACK},
		{"tag": "SR", "start": Vector3(0.072, HAIR_TOP, 0.015), "tip": Vector3(0.080, HAIR_TOP - 0.105, 0.005), "side": Vector3.BACK},
	]
	for li in lane_specs.size():
		var spec: Dictionary = lane_specs[li]
		var id: int = hair_base + 2 * li
		var tag := str(spec.tag)
		if not _sheet("hair", head, PackedInt32Array([id, id + 1]), spec.start, spec.tip, spec.side, 0.018,
				["hair_" + tag + "_0", "hair_" + tag + "_1"],
				[spec.start, spec.tip],
				[head, id]):
			return false
	return true

static func _uf_find(p: PackedInt32Array, x: int) -> int:
	while p[x] != x:
		p[x] = p[p[x]]
		x = p[x]
	return x

static func _classify_hair_lane(sec_name: String, cen: Vector3) -> int:
	if sec_name == "M12_Hair_under_back" or cen.z < -0.025:
		if cen.x < -0.032:
			return 0 # BL
		if cen.x > 0.032:
			return 2 # BR
		return 1 # BC
	return 3 if cen.x < 0.0 else 4 # SL / SR

func bind_hair(data: Dictionary) -> void:
	data.bone_count += HAIR_BONES
	for section in data.sections:
		var sname := str(section.name)
		if sname not in ["M09_Hair", "M12_Hair_under_back", "M13_Hair_under_sides"]:
			continue
		var verts: PackedVector3Array = section.vertices
		var idxs: PackedInt32Array = section.indices
		var n := verts.size()
		# Group triangles into intact cards via Union-Find so no card splits mid-strand.
		var uf := PackedInt32Array()
		uf.resize(n)
		for i in n:
			uf[i] = i
		for k in range(0, idxs.size() - 2, 3):
			var a := idxs[k]; var b := idxs[k + 1]; var c := idxs[k + 2]
			if a >= 0 and b >= 0 and c >= 0 and a < n and b < n and c < n:
				var ra := _uf_find(uf, a); var rb := _uf_find(uf, b); var rc := _uf_find(uf, c)
				if ra != rb: uf[rb] = ra
				if ra != rc: uf[rc] = ra
		var sums := {}
		var cnts := {}
		for i in n:
			var r := _uf_find(uf, i)
			sums[r] = (sums.get(r, Vector3.ZERO) as Vector3) + verts[i]
			cnts[r] = int(cnts.get(r, 0)) + 1
		var orig_b: PackedInt32Array = section.bones
		var orig_w: PackedFloat32Array = section.weights
		var bones := orig_b.duplicate()
		var weights := orig_w.duplicate()
		for i in n:
			var p: Vector3 = verts[i]
			if p.y >= HAIR_TOP:
				continue
			var r := _uf_find(uf, i)
			var cen: Vector3 = (sums[r] as Vector3) / float(cnts[r])
			var lane := _classify_hair_lane(sname, cen)
			var depth := clampf((HAIR_TOP - p.y) / 0.115, 0.0, 1.0)
			var blend := smoothstep(0.0, 0.6, depth)
			var tip := smoothstep(0.35, 1.0, depth)
			if blend <= 0.0001:
				continue
			# Preserve ALL 4 original skin slots before merging with the hair chain.
			var mix := {}
			var orig_sum := 0.0
			for k in 4:
				var ow := orig_w[4 * i + k]
				if ow > 0.00001:
					orig_sum += ow
			if orig_sum < 0.00001:
				continue
			var keep_scale := (1.0 - blend) / orig_sum
			for k in 4:
				var ow := orig_w[4 * i + k]
				if ow > 0.00001:
					var ob := orig_b[4 * i + k]
					mix[ob] = mix.get(ob, 0.0) + ow * keep_scale
			var b0 := hair_base + lane * 2
			mix[b0] = mix.get(b0, 0.0) + blend * (1.0 - tip)
			mix[b0 + 1] = mix.get(b0 + 1, 0.0) + blend * tip
			var ids := mix.keys()
			ids.sort_custom(func(a, b): return mix[a] > mix[b])
			var wsum := 0.0
			var keep := mini(4, ids.size())
			for k in keep:
				wsum += float(mix[ids[k]])
			if wsum <= 1e-6:
				continue
			for k in 4:
				bones[4 * i + k] = int(ids[k]) if k < keep else 0
				weights[4 * i + k] = float(mix[ids[k]]) / wsum if k < keep else 0.0
		section.bones = bones
		section.weights = weights
