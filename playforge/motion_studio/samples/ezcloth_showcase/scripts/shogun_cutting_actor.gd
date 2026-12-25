extends Node3D

const WetLoad = preload("res://scripts/wet_load.gd")

# Cutting Lab에서 개선된 파라곤 쇼군(LayeredSpring + 가죽 로인클로스 + 충돌 마스크 그래프 + 솔리드 충돌체 뷰)을
# 기존 솔버 모듈 복제 없이 그대로 구동하는 어댑터 액터.
const Paragon = preload("res://scripts/paragon_ten.gd")
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const Panels = preload("res://demo/web_debug/shogun_panels.gd")
const Waist = preload("res://demo/web_debug/shogun_waist.gd")
const PanelDebug = preload("res://demo/web_debug/shogun_debug.gd")
const Materials = preload("res://addons/paragon_materials/runtime/paragon_material_library.gd")

const SHOGUN_JSON := "res://local/paragon_characters/countess_shogun.json"
const SHOGUN_MOTION := "res://local/paragon_motions/countess.motion.json"
const SHOGUN_MANIFEST := "res://local/paragon_textures/countess_shogun/materials.json"
const SHOGUN_TEX_DIR := "res://local/paragon_textures/countess_shogun"
const PCK_CACHE_PATH := "user://shogun.pck"
const TEAR_SECTION_NAMES := ["M02_Upperbody", "M01_lowerbody", "M16_WaistCloth", "M00_ShogunHeadShoulder"]
const HAIR_SECTION_NAMES := ["M09_Hair", "M12_Hair_under_back", "M13_Hair_under_sides"]
const CLIP_LABELS := ["대기", "질주", "공격"]
const CLIP_KEYS := ["Idle_Relaxed", "Sprint_Fwd", "Primary_Attack_A_Normal"]

static var _pck_mounted := false

var source := "shogun"
var rig: Skeleton3D
var model: Paragon
var waist: Waist
var armor: Panels
var panel_debug: PanelDebug
var materials: Materials
var hair: Variant = null

var clip_index := 0
var anim_time := 0.0
var show_colliders := false
var last_col_stats := {"disabled": 0, "active": 0, "colliding": 0}
var last_wind_vec := Vector3.ZERO
var wind_params := [1.0, 0.0, 10.0, 0.45, 4.2]

var tear_meshes: Array[MeshInstance3D] = []
var hair_meshes: Array[Dictionary] = []
# 커팅 가능한 전체 EzCloth 메시(헤어 3종 + 허리천 M16 + 어깨/장식 M00 + 힙플랩/로인클로스 M01) 목록.
var cut_meshes: Array[Dictionary] = []
var skin_texture_mat: ShaderMaterial
var cut_hair_lanes := {}
# 전체 19개 EzCloth 스트립의 절단 상태 기록(strip_id -> {"mode": "partial"|"full", "row": int}).
var cut_strips := {}
var hair_pull_offsets := {}

var _skin := Skin.new()
var waist_wetness := 0.0
var gravity_vector := Vector3.DOWN
var _base_gravity := Vector3(0.0, -9.81, 0.0)
var _hair_lane_panels: Array[Dictionary] = []
var _cut_strips_meta: Array[Dictionary] = []
var _last_palette: Array[Transform3D] = []

static func is_pck_mounted() -> bool:
	return _pck_mounted

static func mount_pck(pck_bytes: PackedByteArray) -> bool:
	if _pck_mounted:
		return true
	if FileAccess.file_exists(SHOGUN_JSON) and FileAccess.file_exists(SHOGUN_MANIFEST):
		_pck_mounted = true
		return true
	if pck_bytes.is_empty():
		return false
	var f := FileAccess.open(PCK_CACHE_PATH, FileAccess.WRITE)
	if f == null:
		push_error("Cannot open " + PCK_CACHE_PATH + " for write")
		return false
	if not f.store_buffer(pck_bytes):
		f.close()
		push_error("Failed storing shogun.pck buffer")
		return false
	f.close()
	var ok := ProjectSettings.load_resource_pack(PCK_CACHE_PATH, false)
	if ok:
		_pck_mounted = true
	else:
		push_error("load_resource_pack failed for " + PCK_CACHE_PATH)
	return ok

func load_shogun(pck_bytes := PackedByteArray()) -> bool:
	if not mount_pck(pck_bytes):
		push_error("Shogun resource pack is not available")
		return false
	# 데스크톱 헤드리스 실행 시 GDExtension이 지연 로드될 수 있으므로 명시적으로 확장 로드 함수를 먼저 호출한다.
	if not Cloth.available():
		push_error("EzCloth native extension is required for Shogun")
		return false
	model = Paragon.new()
	if not model.load_character(SHOGUN_JSON, SHOGUN_MOTION):
		push_error("Shogun load_character failed: " + model.last_error)
		return false
	waist = Waist.new()
	armor = Panels.new()
	if not waist.build(model, model.bone_names.size() + Panels.HAIR_BONES):
		push_error("Shogun waist build failed")
		return false
	if not armor.build(model, 4):
		push_error("Shogun panels build failed")
		return false
	armor.set_layered_enabled(true)
	_base_gravity = model.cloak_cloth.acceleration

	materials = Materials.new()
	# UE 공식 매칭 내장 프리셋을 우선 로드해 구형 외부 materials.json 의존을 제거한다.
	if not materials.load_preset("countess_shogun", SHOGUN_TEX_DIR):
		if not materials.load_from_manifest(SHOGUN_MANIFEST):
			push_error("Shogun materials failed: " + materials.last_error)
			return false

	# 기존 armor.bind_hair(data) 재사용을 위해 섹션 복사본 딕셔너리 생성.
	var data_sections: Array = []
	for sec in model.sections:
		var sname := str(sec.get("name", ""))
		if sname == "PROCEDURAL_SKIRT":
			continue
		data_sections.append({
			"name": sname,
			"vertices": sec.vertices,
			"indices": sec.indices,
			"bones": sec.bones.duplicate(),
			"weights": sec.weights.duplicate(),
		})
	var hair_data := {"bone_count": model.bone_names.size(), "sections": data_sections}
	armor.bind_hair(hair_data)
	var hair_lookup := {}
	for dsec in data_sections:
		hair_lookup[str(dsec.name)] = dsec

	# 평면 스켈레톤 구성: 본(바디) + 헤어 10본 + 허리천 32본. 모든 본 parent=-1로 평면 팔레트 바인딩.
	rig = Skeleton3D.new()
	rig.name = "ShogunRig"
	add_child(rig)
	_skin = Skin.new()
	for i in model.bone_names.size():
		rig.add_bone(str(model.bone_names[i]))
		_skin.add_bind(i, Transform3D.IDENTITY)
	for hi in Panels.HAIR_BONES:
		var id := rig.get_bone_count()
		rig.add_bone("hair_c_%02d" % hi)
		_skin.add_bind(id, Transform3D.IDENTITY)
	for wi in waist.rest.size():
		var id := rig.get_bone_count()
		rig.add_bone("waist_%02d" % wi)
		_skin.add_bind(id, Transform3D.IDENTITY)

	# 섹션별 메시 생성. suit_tear.gd가 surface_get_material(0)으로 읽고 교체할 수 있도록 material_override 미사용.
	tear_meshes.clear()
	hair_meshes.clear()
	cut_meshes.clear()
	skin_texture_mat = materials.get_material("M14_Shogun_ShoulderSkin")
	for sec in model.sections:
		var sname := str(sec.get("name", ""))
		if sname == "PROCEDURAL_SKIRT":
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = sec.vertices
		arrays[Mesh.ARRAY_INDEX] = sec.indices
		if not sec.uvs.is_empty():
			arrays[Mesh.ARRAY_TEX_UV] = sec.uvs
		# UE 와인딩 반전 보정(replay.gd와 동일 규약: 법선 반전 + 탄젠트 w 부호 반전).
		var normals: PackedVector3Array = sec.normals.duplicate()
		for i in normals.size():
			normals[i] = -normals[i]
		arrays[Mesh.ARRAY_NORMAL] = normals
		var tangents: PackedFloat32Array = sec.get("tangents", PackedFloat32Array()).duplicate()
		if tangents.size() == sec.vertices.size() * 4:
			for i in range(3, tangents.size(), 4):
				tangents[i] = -tangents[i]
			arrays[Mesh.ARRAY_TANGENT] = tangents
		if sname == "M16_WaistCloth":
			arrays[Mesh.ARRAY_BONES] = waist.indices
			arrays[Mesh.ARRAY_WEIGHTS] = waist.weights
		elif sname in HAIR_SECTION_NAMES and hair_lookup.has(sname):
			var hd: Dictionary = hair_lookup[sname]
			arrays[Mesh.ARRAY_BONES] = hd.bones
			arrays[Mesh.ARRAY_WEIGHTS] = hd.weights
		else:
			arrays[Mesh.ARRAY_BONES] = sec.bones
			arrays[Mesh.ARRAY_WEIGHTS] = sec.weights

		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mat: Material = materials.get_material(sname)
		if mat == null:
			var fallback := StandardMaterial3D.new()
			fallback.cull_mode = BaseMaterial3D.CULL_DISABLED
			fallback.albedo_color = Color("7b8490")
			mat = fallback
		mesh.surface_set_material(0, mat)
		mesh.surface_set_name(0, sname)

		var node := MeshInstance3D.new()
		node.name = sname
		node.mesh = mesh
		node.skin = _skin
		node.skeleton = NodePath("..")
		node.custom_aabb = AABB(Vector3(-3, -2, -3), Vector3(6, 6, 6))
		rig.add_child(node)
		if sname in TEAR_SECTION_NAMES:
			tear_meshes.append(node)
		if sname in HAIR_SECTION_NAMES:
			hair_meshes.append({
				"node": node,
				"slot": 0,
				"mat": mat,
				"arr": arrays,
				"ids": (sec.indices as PackedInt32Array).duplicate(),
				"original": mesh,
				"name": sname,
			})
		if sname in HAIR_SECTION_NAMES or sname in ["M16_WaistCloth", "M00_ShogunHeadShoulder", "M01_lowerbody"]:
			cut_meshes.append({
				"node": node,
				"slot": 0,
				"group_cards": sname in HAIR_SECTION_NAMES,
				"name": sname,
			})

	# 5레인 헤어 패널 인덱스 캐시(BL, BC, BR, SL, SR) 및 전체 19개 EzCloth 커팅 스트립 메타 등록.
	_hair_lane_panels.clear()
	_cut_strips_meta.clear()
	for p in armor.panels:
		var pkind := str(p.get("kind", ""))
		var pid := str(p.get("panel_id", ""))
		if pkind == "hair":
			_hair_lane_panels.append(p)
		var mesh_names: Array = []
		if pkind == "hair":
			mesh_names = HAIR_SECTION_NAMES.duplicate()
		elif pid.begins_with("shoulderpad") or pid.begins_with("tassle"):
			mesh_names = ["M00_ShogunHeadShoulder"]
		elif pid.begins_with("hip_flap") or pid.begins_with("loincloth"):
			mesh_names = ["M01_lowerbody"]
		var ids_p: PackedInt32Array = p.ids
		var rests_p: Array = p.bone_rests
		_cut_strips_meta.append({
			"name": pid,
			"kind": pkind,
			"ids": ids_p,
			"rests": rests_p,
			"rows": ids_p.size(),
			"is_waist": false,
			"waist_cols": [],
			"mesh_names": mesh_names,
			"hair_lane": (_hair_lane_panels.size() - 1) if pkind == "hair" else -1,
		})
	for wi in waist._island_meta.size():
		var wm: Dictionary = waist._island_meta[wi]
		var first_local := int(wm.first)
		var w_cols: Array = []
		var w_ids := PackedInt32Array()
		var w_rests: Array = []
		for r in Waist.LEVELS_PER_ISLAND:
			var bl := waist._base + first_local + r * Waist.COLS_PER_ISLAND
			var br := bl + 1
			var rl: Vector3 = waist.rest[first_local + r * Waist.COLS_PER_ISLAND]
			var rr: Vector3 = waist.rest[first_local + r * Waist.COLS_PER_ISLAND + 1]
			w_cols.append({"bl": bl, "br": br, "rl": rl, "rr": rr})
			w_ids.append(bl)
			w_rests.append(0.5 * (rl + rr))
		_cut_strips_meta.append({
			"name": "waist_%d" % wi,
			"kind": "waist",
			"ids": w_ids,
			"rests": w_rests,
			"rows": Waist.LEVELS_PER_ISLAND,
			"is_waist": true,
			"waist_cols": w_cols,
			"mesh_names": ["M16_WaistCloth"],
			"hair_lane": -1,
		})

	# 솔리드 충돌체 & 3상태 파티클 디버그 렌더러 바인딩.
	panel_debug = PanelDebug.new()
	panel_debug.bind(rig)

	# 초기 포즈 및 5° 안전거리 가죽 로인클로스 세팅 완료.
	return step_sim(0.0, Vector3.ZERO, true)

func clip_label() -> String:
	return CLIP_LABELS[clampi(clip_index, 0, CLIP_LABELS.size() - 1)]

func current_clip_name() -> String:
	if model and model.motion and clip_index >= 0 and clip_index < model.motion.names.size():
		return str(model.motion.names[clip_index])
	return CLIP_KEYS[clampi(clip_index, 0, CLIP_KEYS.size() - 1)]

func cycle_motion() -> void:
	set_clip((clip_index + 1) % 3)

func set_clip(idx: int) -> void:
	clip_index = posmod(idx, 3)
	anim_time = 0.0
	step_sim(0.0, Vector3.ZERO, true)

func set_wind_params(values: Array) -> void:
	if values.size() == 5:
		wind_params = values.duplicate()

# Cutting Lab 바람 파라미터를 쇼군 로컬 공간 가속도 벡터로 변환(터너테이블 이중 회전 방지).
func compute_wind(t: float) -> Vector3:
	var strength := float(wind_params[0])
	if strength <= 0.005:
		last_wind_vec = Vector3.ZERO
		return Vector3.ZERO
	var az := deg_to_rad(float(wind_params[1]))
	var el := deg_to_rad(float(wind_params[2]))
	var gust := float(wind_params[3])
	var freq := float(wind_params[4])
	var world_dir := Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))
	var pulse := maxf(0.0, 0.75 + gust * (0.65 * sin(t * freq) + 0.35 * cos(t * freq * 1.63)))
	var world_wind := world_dir * (strength * 2.2 * pulse)
	var local_wind := basis.transposed() * world_wind
	last_wind_vec = local_wind
	return local_wind

func get_hair_lane_count() -> int:
	return _hair_lane_panels.size()

func get_hair_lane_panel(lane: int) -> Dictionary:
	if lane >= 0 and lane < _hair_lane_panels.size():
		return _hair_lane_panels[lane]
	return {}

func get_cut_strip_count() -> int:
	return _cut_strips_meta.size()

func get_cut_strip(idx: int) -> Dictionary:
	if idx >= 0 and idx < _cut_strips_meta.size():
		return _cut_strips_meta[idx]
	return {}

func link_count() -> int:
	# 전체 19개 EzCloth 스트립의 활성 세그먼트 합계(부분 절단 -1, 완전/단계 절단은 남은 행 수 반영).
	var total := 0
	for idx in _cut_strips_meta.size():
		var st: Dictionary = _cut_strips_meta[idx]
		var segs := maxi(1, int(st.rows) - 1)
		if cut_strips.has(idx):
			var info: Dictionary = cut_strips[idx]
			if str(info.get("mode", "full")) == "full":
				var kept_r := clampi(int(info.get("row", 0)), 0, segs - 1)
				total += kept_r
			else:
				total += maxi(0, segs - 1)
		else:
			total += segs
	return total

func last_layered_inv() -> int:
	if armor == null:
		return 0
	var st := armor.get_layered_telemetry()
	return int(st.get("post_inversions", 0))

func get_debug_collider_shapes() -> Array:
	if model == null or armor == null:
		return []
	var out: Array = []
	var raw_shapes: Array = model.active_shapes
	var grps: Array = model.active_shape_groups
	for i in raw_shapes.size():
		var grp := str(grps[i]) if i < grps.size() else ""
		if grp == "upper_leg" or grp == "lower_leg":
			continue
		out.append(raw_shapes[i])
	out.append_array(armor._build_loincloth_leg_shapes(model, 0.0))
	return out

static func _classify_point_contact(p: Vector3, pr_m: float, shapes: Array, ground_y: float, contact_eps := 0.006) -> Dictionary:
	var best_sd := INF
	var best_n := Vector3.UP
	var hit := false
	for sh in shapes:
		if not sh is Array or (sh as Array).size() < 4:
			continue
		var ra := float(sh[2])
		var rb := float(sh[3])
		if ra <= 0.0 or rb <= 0.0 or ra > 2.0 or rb > 2.0:
			continue
		var a: Vector3 = sh[0]
		var b: Vector3 = sh[1]
		var ab := b - a
		var ab2 := ab.length_squared()
		var t := clampf((p - a).dot(ab) / ab2, 0.0, 1.0) if ab2 > 1e-10 else 0.0
		var c := a + ab * t
		var r := ra + (rb - ra) * t
		var diff := p - c
		var dist := diff.length()
		var sd := dist - (r + pr_m)
		if sd < best_sd:
			best_sd = sd
			best_n = (diff / dist) if dist > 1e-6 else Vector3.UP
			if sd <= contact_eps:
				hit = true
	var sd_g := p.y - (ground_y + pr_m)
	if sd_g < best_sd:
		best_sd = sd_g
		best_n = Vector3.UP
	if sd_g <= contact_eps:
		hit = true
	return {"hit": hit, "normal": best_n}

func _collect_collider_particles() -> Dictionary:
	var dis_pos := PackedVector3Array()
	var act_pos := PackedVector3Array()
	var hit_pos := PackedVector3Array()
	var hit_nrm := PackedVector3Array()
	var shapes := get_debug_collider_shapes()
	var lc_legs: Array = armor._build_loincloth_leg_shapes(model, 0.0)
	var gy := 0.0

	# 허리천(메인 천) 입자 분류
	var main_pr := clampf(float(model.sim_settings.get("particleRadius", 1.0)) * 0.01, 0.0, 0.05)
	for i in mini(model.sim_points.size(), model.sim_alpha.size()):
		if model.sim_alpha[i] <= Paragon.FIXED_ALPHA_THRESHOLD:
			continue
		var ct := _classify_point_contact(model.sim_points[i], main_pr, shapes, gy)
		if bool(ct.hit):
			hit_pos.append(model.sim_points[i])
			hit_nrm.append(ct.normal as Vector3)
		else:
			act_pos.append(model.sim_points[i])

	# 쇼군 갑옷/로인클로스/어깨장식/헤어 패널 입자 분류(뿌리 비활성 collision_mask 반영)
	for panel in armor.panels:
		var gt: Dictionary = armor.group_tuning.get(panel.kind, Panels.default_group_params(str(panel.kind)))
		if not bool(gt.get("enabled", true)):
			continue
		var pts: PackedVector3Array = panel.get("points", PackedVector3Array())
		var mask: PackedFloat32Array = panel.get("mask", PackedFloat32Array())
		var cm: PackedFloat32Array = panel.get("collision_mask", PackedFloat32Array())
		var is_lc := bool(panel.get("is_loincloth", false))
		var p_shapes := lc_legs if is_lc else shapes
		var pr_m := 0.005 if is_lc else clampf(float(gt.get("particle_radius", 0.7)) * 0.01, 0.0, 0.05)
		for i in mini(pts.size(), mask.size()):
			if mask[i] <= 0.04:
				continue
			var col_on := (i >= cm.size()) or (cm[i] >= 0.5)
			var p := pts[i]
			if not col_on:
				dis_pos.append(p)
			else:
				var ct := _classify_point_contact(p, pr_m, p_shapes, gy)
				if bool(ct.hit):
					hit_pos.append(p)
					hit_nrm.append(ct.normal as Vector3)
				else:
					act_pos.append(p)

	return {
		"disabled_pos": dis_pos,
		"active_pos": act_pos,
		"colliding_pos": hit_pos,
		"colliding_nrm": hit_nrm,
		"disabled_count": dis_pos.size(),
		"active_count": act_pos.size(),
		"colliding_count": hit_pos.size(),
	}

func _refresh_debug_overlay() -> void:
	if panel_debug == null:
		return
	if not show_colliders:
		last_col_stats = {"disabled": 0, "active": 0, "colliding": 0}
		panel_debug.draw([], [], false, false, false, PackedVector3Array(), PackedFloat32Array(), false, PackedFloat32Array(), PackedInt32Array(), PackedVector3Array(), false, PackedVector3Array(), false, 0.0, {})
		return
	var col_shapes := get_debug_collider_shapes()
	var col_pts := _collect_collider_particles()
	last_col_stats = {
		"disabled": int(col_pts.get("disabled_count", 0)),
		"active": int(col_pts.get("active_count", 0)),
		"colliding": int(col_pts.get("colliding_count", 0)),
	}
	panel_debug.draw(col_shapes, [], true, false, false, PackedVector3Array(), PackedFloat32Array(), false, PackedFloat32Array(), PackedInt32Array(), PackedVector3Array(), false, PackedVector3Array(), true, 0.0, col_pts)

func set_show_colliders(on: bool) -> void:
	show_colliders = on
	_refresh_debug_overlay()

func apply_hair_pull_offsets() -> void:
	if rig == null or _last_palette.is_empty():
		return
	var palette := _last_palette.duplicate()
	for lane in hair_pull_offsets:
		var off: Vector3 = hair_pull_offsets[lane]
		if off.length_squared() <= 1e-8 or cut_hair_lanes.has(lane):
			continue
		var p := get_hair_lane_panel(int(lane))
		if p.is_empty():
			continue
		var ids: PackedInt32Array = p.ids
		for k in ids.size():
			var bi := ids[k]
			if bi >= 0 and bi < palette.size():
				var gain := 0.45 if k == 0 else 1.0
				palette[bi].origin += off * gain
	for i in palette.size():
		rig.set_bone_pose(i, palette[i])

# 피킹 삼각형의 스키닝 가중치로 EzCloth가 구동하는 천만 구분한다.
func wet_cloth_target(pins: Array) -> String:
	var weights := {}
	for pin in pins:
		var bone: int = pin[0]
		var target := ""
		if bone >= waist._base and bone < waist._base + waist.rest.size():
			target = "waist"
		else:
			for panel in armor.panels:
				if (panel.kind == "tassel" or panel.is_loincloth) and bone in panel.ids:
					target = panel.panel_id
					break
		weights[target] = float(weights.get(target, 0.0)) + float(pin[2])
	var best := ""
	for target in weights:
		if weights[target] > float(weights.get(best, 0.0)):
			best = target
	return best

func set_cloth_wetness(amounts: Dictionary) -> void:
	waist_wetness = amounts.get("waist", 0.0)
	for panel in armor.panels:
		if panel.kind == "tassel" or panel.is_loincloth:
			panel.wetness = amounts.get(panel.panel_id, 0.0)

func step_sim(dt: float, wind_vec: Vector3, reset := false) -> bool:
	if model == null or armor == null or waist == null or rig == null:
		return false
	if not reset and dt > 0.0:
		anim_time += dt
	# 액터 노드 자체가 turntable rotation.y를 따르므로 stage_xf는 IDENTITY로 두어 이중 회전을 방지한다.
	model.stage_yaw = 0.0
	model.stage_xf = Transform3D.IDENTITY
	var local_gravity := global_basis.orthonormalized().transposed() * gravity_vector
	var gravity := local_gravity * _base_gravity.length()
	model.cloak_cloth.acceleration = WetLoad.load_accel(model.cloak_cloth,gravity,wind_vec,WetLoad.WAIST,waist_wetness)
	for i in model.strap_chains.size():
		model.strap_chains[i].cloth.acceleration = gravity + wind_vec
	# armor.step()은 armor.skin을 직접 갱신하므로 반드시 step 호출 직전에 바디 팔레트 + 헤어 슬롯으로 시드한다.
	var key := current_clip_name()
	if not model.step(key, anim_time, 1.0 / 60.0, reset, true, Paragon.MODE_SIM_ONLY):
		return false
	armor.skin = model.skin_xforms.duplicate()
	for i in Panels.HAIR_BONES:
		armor.skin.append(armor.skin[armor.head])
	armor.gravity_direction = local_gravity.normalized()
	if not armor.step(model, wind_vec, gravity_vector.length(), reset):
		return false
	var palette := armor.skin.duplicate()
	waist.append_pose(palette, model.sim_points)
	_last_palette = palette
	for i in palette.size():
		rig.set_bone_pose(i, palette[i])
	if not hair_pull_offsets.is_empty():
		apply_hair_pull_offsets()
	_refresh_debug_overlay()
	return true

func reset_sim() -> void:
	anim_time = 0.0
	hair_pull_offsets.clear()
	step_sim(0.0, Vector3.ZERO, true)
