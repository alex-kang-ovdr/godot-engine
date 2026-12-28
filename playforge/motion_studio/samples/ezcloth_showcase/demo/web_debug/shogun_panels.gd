extends RefCounted

var _bone_map: RefCounted = ClassDB.instantiate("EzClothBoneMap")
const WetLoad = preload("res://scripts/wet_load.gd")

# Each independent strip is a 3-column EzCloth sheet. Only orthonormal
# segment poses reach the plate bones, never the stretch of a contact vertex.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const SimGraphs = preload("res://scripts/sim_graphs.gd")
const ShogunProfile = preload("res://scripts/ezcloth_profiles/shogun.gd")
const DT := 1.0 / 60.0
const HAIR_BONES := ShogunProfile.HAIR_BONES
const HAIR_TOP := ShogunProfile.HAIR_TOP
const DEFAULT_GROUP_CURVE := ShogunProfile.DEFAULT_GROUP_CURVE
const DEFAULT_SPRING_CURVE := ShogunProfile.DEFAULT_SPRING_CURVE
const SPRING_CURVE_KEYS := ShogunProfile.SPRING_CURVE_KEYS
const GROUP_TUNING_FALLBACKS := ShogunProfile.DEFAULT_GROUP_VALUES
# 로인클로스 기본 충돌 활성 그래프: 가랑이/뿌리(row 1, t=0.25~0.33)는 비활성(<0.5), 하단(rows 2..end)은 활성(>=0.5).

var panels: Array[Dictionary] = []
var skin: Array[Transform3D] = []
var segments := ShogunProfile.DEFAULT_SEGMENTS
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
# Per-part editor exclusions use stable indices into actor.active_shapes. Empty
# maps leave the normal solver inputs untouched.
var editor_collider_disabled: Dictionary = {}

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
	if curves.has("contact"): next.contact = curves.contact.duplicate(true)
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
static func default_group_params(kind: String) -> Dictionary:
	return ShogunProfile.panel_group_defaults(kind)

func build(actor: RefCounted, divisions: int) -> bool:
	if divisions not in [2, 4]:
		return false
	segments = divisions
	panels.clear()
	head = actor.bone_names.find("head")
	# 허리천(144정점, 4개 아일랜드) 휴지 좌표/인덱스를 LayeredSpring 내곽 참조로 캐시한다.
	_waist_rest = actor.sim_rest.duplicate()
	_waist_indices = actor.sim_indices.duplicate()
	for spec in ShogunProfile.PANEL_CHAINS:
		if not _chain(actor, spec.pattern, int(spec.start), int(spec.end), float(spec.width), str(spec.kind)):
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
		tip += tail_dir.normalized() * float(ShogunProfile.PANEL_TIP_EXTENSIONS.fr)
	elif "loincloth_bk" in pattern:
		# 뒤쪽 로인클로스 실제 렌더 메시 하단(y≈0.936)까지 스트립을 연장한다.
		tip += tail_dir.normalized() * float(ShogunProfile.PANEL_TIP_EXTENSIONS.bk)
	else:
		tip += tail_dir
	var transverse := Vector3.RIGHT if "loincloth" in pattern or kind == "tassel" else Vector3.BACK
	return _sheet(kind, actor.bone_parents[ids[0]], ids, root, tip, transverse, width, labels, rests, parents)

func _build_panel_cloth(kind: String, root: Vector3, tip: Vector3, transverse: Vector3, width: float, divisions: int, gt: Dictionary, panel_id: String) -> Dictionary:
	var hard := kind == "armor"
	var defaults: Dictionary = ShogunProfile.panel_group_defaults(kind)
	var fit: Dictionary = ShogunProfile.PANEL_FIT.get(panel_id, {})
	if not fit.is_empty():
		gt = gt.duplicate()
		for key in ShogunProfile.LOIN_TUNING:
			if gt.get(key, defaults[key]) == defaults[key]:
				gt[key] = ShogunProfile.LOIN_TUNING[key]
	var side := transverse.slide(root.direction_to(tip)).normalized() * width
	var bind_rest := PackedVector3Array()
	var mask := PackedFloat32Array()
	var travel := PackedFloat32Array()
	var dist_mask := PackedFloat32Array()
	var use_curve := bool(gt.get("use_alpha_curve", defaults.use_alpha_curve))
	var curve: Dictionary = gt.get("alpha_curve", defaults.alpha_curve)
	var fe := clampf(float(curve.get("fixed_end", 0.10)), 0.0, 0.92)
	var en_range := bool(gt.get("enable_local_range", defaults.enable_local_range))
	var range_scale := clampf(float(gt.get("local_range_scale", defaults.local_range_scale)), 0.2, 3.0)
	var rng_cv: Dictionary = gt.get("local_range_curve", defaults.local_range_curve)
	var range_factor := float(ShogunProfile.PANEL_LOCAL_RANGE_FACTORS.get(kind, 62.0))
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
		if SimGraphs.fixed(curves, t, root.distance_to(tip) * t * 100.0):
			m = 0.0
			tr = 0.0
		if en_range and m > 0.0:
			tr = SimGraphs.travel_cm(curves,t,maxf(tr * eval_spring_curve(t, rng_cv), 0.05))
		if not en_range and m > 0.0:
			tr = 500.0
		var dm := 1.0 if (en_range and m > 0.0 and (divisions < 3 or row <= root_rows)) else 0.0
		for lane in [-1, 0, 1]:
			var point: Vector3 = p + side * lane
			if not fit.is_empty():
				point += fit.offset * t
				point.x *= lerpf(1.0, fit.width_scale, t)
			bind_rest.append(point)
			mask.append(m)
			travel.append(tr)
			dist_mask.append(dm * SimGraphs.distance_strength(curves,t))
	var rest := bind_rest.duplicate()
	var eff_bend := float(gt.get("bend_stiffness", defaults.bend_stiffness))
	var eff_stretch := float(gt.get("allowed_stretch", defaults.allowed_stretch))
	var eff_local_k := float(gt.get("local_range_stiffness", defaults.local_range_stiffness))
	var eff_damping := float(gt.get("damping", defaults.damping))
	var eff_radius := float(gt.get("particle_radius", defaults.particle_radius))
	var eff_friction := float(gt.get("particle_friction", defaults.particle_friction))
	var eff_wd_loc := float(gt.get("world_damp_loc", defaults.world_damp_loc))
	var eff_wd_rot := float(gt.get("world_damp_rot", defaults.world_damp_rot))
	var eff_sim_method := int(gt.get("simulation_method", defaults.simulation_method))
	var eff_substeps := mini(clampi(int(gt.get("substeps", defaults.substeps)), 1, 4), 2) if kind == "hair" else clampi(int(gt.get("substeps", defaults.substeps)), 1, 4)
	var collision_mask := mask.duplicate()
	if fit.get("center_contacts", false) and not curves.has("contact"):
		for i in collision_mask.size():
			if i % 3 != 1: collision_mask[i] = 0.0
	var cloth := Cloth.new()
	var config := {
		"travelCm": travel,
		"independentPins": true,
		"weightedTravel": curves.size() > int(curves.has("wind_scale")),
		"distanceMask": dist_mask,
		"collisionMask": collision_mask,
		"simulationMethod": eff_sim_method,
		"targetFramerate": 60,
		"useFixedTimeStep": true,
		"subSteps": eff_substeps,
		"enableStandard": bool(gt.get("enable_standard", defaults.enable_standard)),
		"enableStretch": bool(gt.get("enable_stretch", defaults.enable_stretch)),
		"enableBend": bool(gt.get("enable_bend", defaults.enable_bend)),
		"standardStiffness": curves.get("standard", gt.get("stiffness", defaults.stiffness)),
		"stretchStiffness": curves.get("stretch", gt.get("stretch_stiffness", defaults.stretch_stiffness)),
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
	if not fit.is_empty(): config.standardIterations = ShogunProfile.LOIN_PASSES
	SimGraphs.bind_options(config, curves)
	_spring_samples(config, kind, divisions, gt)
	var contact_depths := PackedFloat32Array()
	for row in range(divisions + 1):
		for lane in 3: contact_depths.append(float(row) / divisions)
	if curves.has("contact"):
		SimGraphs.bind_contact(config, curves.contact, contact_depths)
		collision_mask = config.collisionMask
	if not cloth.configure(rest, Cloth.grid_indices(3, divisions + 1), mask, config):
		return {}
	return {"rest": rest, "mask": mask, "collision_mask": collision_mask, "cloth": cloth}

func _sheet(kind: String, parent: int, ids: PackedInt32Array, root: Vector3, tip: Vector3, transverse: Vector3, width: float, labels: Array = [], rests: Array = [], parents: Array = []) -> bool:
	var hard := kind == "armor"
	# Preserve at least 3 segments on 6-bone front loincloth even when segments==2.
	var divisions := maxi(segments, 3 if ids.size() >= 5 else 2) if hard else 2
	var gt: Dictionary = group_tuning.get(kind, default_group_params(kind))
	var meta := _panel_layer_meta(labels)
	var built := _build_panel_cloth(kind, root, tip, transverse, width, divisions, gt, meta.panel_id)
	if built.is_empty():
		return false
	var faces: Array[PackedInt32Array] = []
	for k in divisions:
		var middle := k * 3 + 1
		faces.append(PackedInt32Array([middle, middle + 4, middle + 2]))
	panels.append({
		"faces": faces,
		"panel_id": meta.panel_id,
		"layered_source": meta.layered_source,
		"layered_hint": meta.layered_hint,
		"layered_options": meta.layered_options,
		"active_bone_rests": rests.duplicate(),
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
		"mask": built.mask,
		"collision_mask": built.collision_mask,
		"points": built.rest,
		"cloth": built.cloth, "wet_load": WetLoad.new(),
		"divisions": divisions,
	})
	return true

# 패널 본 이름에 따라 계층 ID와 내곽 참조 대상(허리천/어깨갑옷) 및 외곽 법선 힌트를 매핑한다.
static func _panel_layer_meta(labels: Array) -> Dictionary:
	var b0 := str(labels[0]) if not labels.is_empty() else ""
	var waist_opt: Dictionary = ShogunProfile.LAYER_WAIST_OPTIONS.duplicate(true)
	var tassel_opt: Dictionary = ShogunProfile.LAYER_TASSEL_OPTIONS.duplicate(true)
	# 어깨 장식(tassleA/B)은 어깨갑옷 판 아래쪽 측면에 매달려 있어 고정 ±Z 힌트를 주면
	# 좌우 미세 비대칭으로 법선이 뒤집힐 수 있으므로 Vector3.ZERO(휴지 자세 자동 정렬)를 사용한다.
	if b0.begins_with("shoulderpad_tassleA_") and b0.ends_with("_l"):
		return {"panel_id": "tassleA_l", "layered_source": "shoulderpad_l", "layered_hint": Vector3.ZERO, "layered_options": tassel_opt}
	if b0.begins_with("shoulderpad_tassleB_") and b0.ends_with("_l"):
		return {"panel_id": "tassleB_l", "layered_source": "shoulderpad_l", "layered_hint": Vector3.ZERO, "layered_options": tassel_opt}
	if b0.begins_with("shoulderpad_tassleA_") and b0.ends_with("_r"):
		return {"panel_id": "tassleA_r", "layered_source": "shoulderpad_r", "layered_hint": Vector3.ZERO, "layered_options": tassel_opt}
	if b0.begins_with("shoulderpad_tassleB_") and b0.ends_with("_r"):
		return {"panel_id": "tassleB_r", "layered_source": "shoulderpad_r", "layered_hint": Vector3.ZERO, "layered_options": tassel_opt}
	if b0.begins_with("shoulderpad_") and b0.ends_with("_l"):
		return {"panel_id": "shoulderpad_l", "layered_source": "", "layered_hint": Vector3.ZERO, "layered_options": {}}
	if b0.begins_with("shoulderpad_") and b0.ends_with("_r"):
		return {"panel_id": "shoulderpad_r", "layered_source": "", "layered_hint": Vector3.ZERO, "layered_options": {}}
	if b0.begins_with("hip_flap_") and b0.ends_with("_l"):
		return {"panel_id": "hip_flap_l", "layered_source": "waist", "layered_hint": Vector3(1, 0, 0), "layered_options": waist_opt}
	if b0.begins_with("hip_flap_") and b0.ends_with("_r"):
		return {"panel_id": "hip_flap_r", "layered_source": "waist", "layered_hint": Vector3(-1, 0, 0), "layered_options": waist_opt}
	if b0.begins_with("loincloth_bk_"):
		return {
			"panel_id": "loincloth_bk",
			"layered_source": "waist",
			"layered_hint": Vector3(0, 0, -1),
			"layered_options": waist_opt,
		}
	if b0.begins_with("loincloth_fr_"):
		return {"panel_id": "loincloth_fr", "layered_source": "", "layered_hint": Vector3.ZERO, "layered_options": {}}
	return {"panel_id": b0, "layered_source": "", "layered_hint": Vector3.ZERO, "layered_options": {}}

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
			next[ckey] = sc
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
			var built := _build_panel_cloth(kind, next_root, panel.tip, panel.transverse, panel.width, panel.divisions, next, panel.panel_id)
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
			p.mask = b.mask
			p.collision_mask = b.collision_mask
			p.points = b.rest
			b.cloth.solver.slow_motion_factor = p.cloth.solver.slow_motion_factor
			p.cloth = b.cloth
		# 패널이 재구성되었으므로 내곽 참조와 LayeredSpring 링크도 다시 결합한다.
		_bind_all_layered()
	group_tuning[kind] = next
	return true

func reset_group(kind: String) -> bool:
	if kind not in ["armor", "tassel", "hair"]:
		return false
	var def := default_group_params(kind)
	def["root_bones"] = _default_root_bones(kind)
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
		"enabled": bool(gt.get("enabled", GROUP_TUNING_FALLBACKS.enabled)),
		"enable_standard": bool(gt.get("enable_standard", GROUP_TUNING_FALLBACKS.enable_standard)),
		"enable_stretch": bool(gt.get("enable_stretch", GROUP_TUNING_FALLBACKS.enable_stretch)),
		"enable_bend": bool(gt.get("enable_bend", GROUP_TUNING_FALLBACKS.enable_bend)),
		"enable_stitch": bool(gt.get("enable_stitch", GROUP_TUNING_FALLBACKS.enable_stitch)),
		"enable_local_range": bool(gt.get("enable_local_range", GROUP_TUNING_FALLBACKS.enable_local_range)),
		"enable_collision": bool(gt.get("enable_collision", GROUP_TUNING_FALLBACKS.enable_collision)),
		"collision_active": float(gt.get("collision_active", GROUP_TUNING_FALLBACKS.collision_active)),
		"stiffness": float(gt.get("stiffness", GROUP_TUNING_FALLBACKS.stiffness)),
		"lateral_stiffness": float(gt.get("lateral_stiffness", GROUP_TUNING_FALLBACKS.lateral_stiffness)),
		"shear_stiffness": float(gt.get("shear_stiffness", GROUP_TUNING_FALLBACKS.shear_stiffness)),
		"stretch_limit": float(gt.get("stretch_limit", GROUP_TUNING_FALLBACKS.stretch_limit)),
		"compression_limit": float(gt.get("compression_limit", GROUP_TUNING_FALLBACKS.compression_limit)),
		"standard_use_substep": bool(gt.get("standard_use_substep", GROUP_TUNING_FALLBACKS.standard_use_substep)),
		"bend_stiffness": float(gt.get("bend_stiffness", GROUP_TUNING_FALLBACKS.bend_stiffness)),
		"bend_curvature": float(gt.get("bend_curvature", GROUP_TUNING_FALLBACKS.bend_curvature)),
		"bend_flatness": float(gt.get("bend_flatness", GROUP_TUNING_FALLBACKS.bend_flatness)),
		"bend_max_angle_deg": float(gt.get("bend_max_angle_deg", GROUP_TUNING_FALLBACKS.bend_max_angle_deg)),
		"bend_use_substep": bool(gt.get("bend_use_substep", GROUP_TUNING_FALLBACKS.bend_use_substep)),
		"stretch_stiffness": float(gt.get("stretch_stiffness", GROUP_TUNING_FALLBACKS.stretch_stiffness)),
		"allowed_stretch": float(gt.get("allowed_stretch", GROUP_TUNING_FALLBACKS.allowed_stretch)),
		"stretch_rigid_factor": float(gt.get("stretch_rigid_factor", GROUP_TUNING_FALLBACKS.stretch_rigid_factor)),
		"stretch_use_substep": bool(gt.get("stretch_use_substep", GROUP_TUNING_FALLBACKS.stretch_use_substep)),
		"stitch_stiffness": float(gt.get("stitch_stiffness", GROUP_TUNING_FALLBACKS.stitch_stiffness)),
		"allowed_stitch_distance": float(gt.get("allowed_stitch_distance", GROUP_TUNING_FALLBACKS.allowed_stitch_distance)),
		"stitch_use_substep": bool(gt.get("stitch_use_substep", GROUP_TUNING_FALLBACKS.stitch_use_substep)),
		"damping": float(gt.get("damping", GROUP_TUNING_FALLBACKS.damping)),
		"local_range_scale": float(gt.get("local_range_scale", GROUP_TUNING_FALLBACKS.local_range_scale)),
		"local_range_max_cm": float(gt.get("local_range_max_cm", GROUP_TUNING_FALLBACKS.local_range_max_cm)),
		"local_range_stiffness": float(gt.get("local_range_stiffness", GROUP_TUNING_FALLBACKS.local_range_stiffness)),
		"use_min_normal_dist": bool(gt.get("use_min_normal_dist", GROUP_TUNING_FALLBACKS.use_min_normal_dist)),
		"min_normal_dist": float(gt.get("min_normal_dist", GROUP_TUNING_FALLBACKS.min_normal_dist)),
		"use_max_normal_dist": bool(gt.get("use_max_normal_dist", GROUP_TUNING_FALLBACKS.use_max_normal_dist)),
		"max_normal_dist": float(gt.get("max_normal_dist", GROUP_TUNING_FALLBACKS.max_normal_dist)),
		"normal_stiffness": float(gt.get("normal_stiffness", GROUP_TUNING_FALLBACKS.normal_stiffness)),
		"pin_mode": int(gt.get("pin_mode", GROUP_TUNING_FALLBACKS.pin_mode)),
		"fixed_vertex_alpha": int(gt.get("fixed_vertex_alpha", GROUP_TUNING_FALLBACKS.fixed_vertex_alpha)),
		"top_pin_band": float(gt.get("top_pin_band", GROUP_TUNING_FALLBACKS.top_pin_band)),
		"particle_mass": float(gt.get("particle_mass", GROUP_TUNING_FALLBACKS.particle_mass)),
		"double_sided": bool(gt.get("double_sided", GROUP_TUNING_FALLBACKS.double_sided)),
		"dummy_bone_length": float(gt.get("dummy_bone_length", GROUP_TUNING_FALLBACKS.dummy_bone_length)),
		"limit_angle": float(gt.get("limit_angle", GROUP_TUNING_FALLBACKS.limit_angle)),
		"use_mesh_topology": bool(gt.get("use_mesh_topology", GROUP_TUNING_FALLBACKS.use_mesh_topology)),
		"use_substep_collidable": bool(gt.get("use_substep_collidable", GROUP_TUNING_FALLBACKS.use_substep_collidable)),
		"use_fixed_timestep": bool(gt.get("use_fixed_timestep", GROUP_TUNING_FALLBACKS.use_fixed_timestep)),
		"target_framerate": float(gt.get("target_framerate", GROUP_TUNING_FALLBACKS.target_framerate)),
		"teleport_velocity": float(gt.get("teleport_velocity", GROUP_TUNING_FALLBACKS.teleport_velocity)),
		"reset_after_teleport": bool(gt.get("reset_after_teleport", GROUP_TUNING_FALLBACKS.reset_after_teleport)),
		"slow_motion_factor": float(gt.get("slow_motion_factor", GROUP_TUNING_FALLBACKS.slow_motion_factor)),
		"use_blend_translation": bool(gt.get("use_blend_translation", GROUP_TUNING_FALLBACKS.use_blend_translation)),
		"min_translation_blend": float(gt.get("min_translation_blend", GROUP_TUNING_FALLBACKS.min_translation_blend)),
		"max_translation_blend": float(gt.get("max_translation_blend", GROUP_TUNING_FALLBACKS.max_translation_blend)),
		"simulation_method": int(gt.get("simulation_method", GROUP_TUNING_FALLBACKS.simulation_method)),
		"iterations": int(gt.get("iterations", GROUP_TUNING_FALLBACKS.iterations)),
		"substeps": int(gt.get("substeps", GROUP_TUNING_FALLBACKS.substeps)),
		"particle_friction": float(gt.get("particle_friction", GROUP_TUNING_FALLBACKS.particle_friction)),
		"particle_radius": float(gt.get("particle_radius", GROUP_TUNING_FALLBACKS.particle_radius)),
		"world_damp_loc": float(gt.get("world_damp_loc", GROUP_TUNING_FALLBACKS.world_damp_loc)),
		"world_damp_rot": float(gt.get("world_damp_rot", GROUP_TUNING_FALLBACKS.world_damp_rot)),
		"gravity_scale": float(gt.get("gravity_scale", GROUP_TUNING_FALLBACKS.gravity_scale)),
		"wind_scale": float(gt.get("wind_scale", GROUP_TUNING_FALLBACKS.wind_scale)),
		"use_alpha_curve": bool(gt.get("use_alpha_curve", GROUP_TUNING_FALLBACKS.use_alpha_curve)),
		"alpha_curve": (gt.get("alpha_curve", DEFAULT_GROUP_CURVE) as Dictionary).duplicate(true),
		"standard_curve": (gt.get("standard_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"stretch_curve": (gt.get("stretch_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"bend_curve": (gt.get("bend_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"stitch_curve": (gt.get("stitch_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"local_range_curve": (gt.get("local_range_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
		"collision_curve": (gt.get("collision_curve", DEFAULT_SPRING_CURVE) as Dictionary).duplicate(true),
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
		var pid := str(panel.get("panel_id", ""))
		var targets_w := sxf * targets if use_stage else targets
		var gt: Dictionary = group_tuning[panel.kind]
		var overrides: Dictionary = graph_overrides[panel.kind]
		if graph_active_part in [panel.kind, "all"] and (graph_active == "bend" or overrides.has(graph_active)):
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
		if not bool(gt.get("enabled", GROUP_TUNING_FALLBACKS.enabled)):
			panel.points = targets
			if pid == "shoulderpad_l" or pid == "shoulderpad_r":
				solved_panel_pts_w[pid] = targets_w
			continue
		var cloth: Cloth = panel.cloth
		# LayeredSpring 활성화 시 직전 단계에서 확정된 내곽 참조 정점을 갱신한다.
		var lsrc := str(panel.get("layered_source", ""))
		if layered_enabled and lsrc != "":
			if lsrc == "waist" and not waist_pts_w.is_empty():
				cloth.update_layered_reference(waist_pts_w)
			elif solved_panel_pts_w.has(lsrc):
				cloth.update_layered_reference(solved_panel_pts_w[lsrc])
		var panel_shapes_w: Array = shapes_w
		var disabled_ids: Dictionary = editor_collider_disabled.get(str(panel.kind), {})
		if not disabled_ids.is_empty():
			panel_shapes_w = []
			for shape_id in shapes_w.size():
				if not disabled_ids.has(shape_id): panel_shapes_w.append(shapes_w[shape_id])
		var xf_w := sxf * xf if use_stage else xf
		var frame := Transform3D(xf_w.basis, targets_w[1])
		var g_scale := gravity * float(gt.get("gravity_scale", GROUP_TUNING_FALLBACKS.gravity_scale))
		var w_scale := (0.35 if panel.kind == "armor" else 1.0) * float(gt.get("wind_scale", GROUP_TUNING_FALLBACKS.wind_scale))
		# 젖은 패널은 고정점과 중력을 유지하고 질량과 바람 반응만 조절한다.
		var wet := float(panel.get("wetness", 0.0))
		var region := WetLoad.SHORT_HAIR if panel.kind == "hair" else WetLoad.TASSEL
		cloth.acceleration = panel.wet_load.load_accel(cloth,gravity_direction * 9.81 * g_scale,wind * w_scale,region,wet,WetLoad.SHORT_HAIR_SHRINK if panel.kind == "hair" else WetLoad.SHRINK,overrides.get("wind_scale",1.0))
		var start := Time.get_ticks_usec()
		if not cloth.set_ground_plane(actor.collidable_groups.get("floor", true), actor.ground_plane_y): return false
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
		_pose(panel, targets, xf)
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

# Map native EzCloth particle rails directly to the bound panel bones.
# This is output mapping only: no collision search, projection, smoothing, or pose limits.
func _pose(panel: Dictionary, targets: PackedVector3Array, xf: Transform3D) -> void:
	var points: PackedVector3Array = panel.points
	var divisions := int(panel.divisions)
	var ids: PackedInt32Array = panel.ids
	if divisions <= 0 or points.size() < (divisions + 1) * 3 or ids.is_empty():
		return
	var poses: Array[Transform3D] = []
	poses.resize(divisions)
	# Preserve the authored joint lengths. Each segment inherits its pivot
	# from its parent and takes orientation from the native triangle binding.
	var parent := xf
	var animated := xf.basis.orthonormalized().get_rotation_quaternion()
	for k in divisions:
		var face: PackedInt32Array = panel.faces[k]
		var pose: Transform3D = _bone_map.triangle_pose(points, targets, face, Vector3.RIGHT, animated, PI)
		var pivot: Vector3 = panel.rest[face[0]]
		pose.origin = parent * pivot - pose.basis * pivot
		parent = pose
		poses[k] = pose
	for j in ids.size():
		var section := mini(floori(float(j) * float(divisions) / float(ids.size())), divisions - 1)
		skin[ids[j]] = poses[section]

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
