extends Node3D

const WetLoad = preload("res://scripts/wet_load.gd")
var _wet_load := WetLoad.new()

# Cutting Lab에서 개선된 파라곤 쇼군(LayeredSpring + 가죽 로인클로스 + 충돌 마스크 그래프 + 솔리드 충돌체 뷰)을
# 기존 솔버 모듈 복제 없이 그대로 구동하는 어댑터 액터.
const Paragon = preload("res://scripts/paragon_ten.gd")
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const Panels = preload("res://demo/web_debug/shogun_panels.gd")
const Waist = preload("res://demo/web_debug/shogun_waist.gd")
const PanelDebug = preload("res://demo/web_debug/shogun_debug.gd")
const Materials = preload("res://addons/paragon_materials/runtime/paragon_material_library.gd")
const ShogunProfile = preload("res://scripts/ezcloth_profiles/shogun.gd")

const SHOGUN_JSON := ShogunProfile.ACTOR_DATA.json
const SHOGUN_MOTION := ShogunProfile.ACTOR_DATA.motion
const SHOGUN_MANIFEST := ShogunProfile.ACTOR_DATA.manifest
const SHOGUN_TEX_DIR := ShogunProfile.ACTOR_DATA.texture_dir
const PCK_CACHE_PATH := ShogunProfile.ACTOR_DATA.pck_cache
const TEAR_SECTION_NAMES := ShogunProfile.ACTOR_DATA.tear_sections
const HAIR_SECTION_NAMES := ShogunProfile.ACTOR_DATA.hair_sections
const CLIP_LABELS := ShogunProfile.ACTOR_DATA.clip_labels
const CLIP_KEYS := ShogunProfile.ACTOR_DATA.clip_keys

static var _pck_mounted := false

var source := "shogun"
var rig: Skeleton3D
var model: Paragon
var waist: Waist
var armor: Panels
var chest_cloth: RefCounted
var panel_debug: PanelDebug
var materials: Materials
var hair: Variant = null

var clip_index := 0
var anim_time := 0.0
var show_colliders := false
var show_sim_mesh := false
var mesh_focus := ""
var _editor_collider_part := ""
var _editor_collider_disabled: Dictionary = {"hair": {}, "armor": {}, "tassel": {}}
var last_col_stats := {"disabled": 0, "active": 0, "colliding": 0}
var last_wind_vec := Vector3.ZERO
var wind_params: Array = ShogunProfile.ACTOR_DATA.wind_params.duplicate(true)

var tear_meshes: Array[MeshInstance3D] = []
var hair_meshes: Array[Dictionary] = []
# 커팅 가능한 전체 EzCloth 메시(헤어 3종 + 허리천 M16 + 어깨/장식 M00 + 힙플랩/로인클로스 M01) 목록.
var cut_meshes: Array[Dictionary] = []
var skin_texture_mat: ShaderMaterial
var cut_hair_lanes := {}
# 전체 19개 EzCloth 스트립의 절단 상태 기록(strip_id -> {"mode": "partial"|"full", "row": int}).
var cut_strips := {}

var _skin := Skin.new()
var waist_wetness := 0.0
var gravity_vector := Vector3.DOWN
var _base_gravity: Vector3 = ShogunProfile.BASE_GRAVITY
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
	if not armor.build(model, ShogunProfile.DEFAULT_SEGMENTS):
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
	# Keep the Shogun complexion warm and readable under the showcase's neutral lighting.
	for skin_name in ["M14_Shogun_ShoulderSkin", "M15_Shogun_HeadSkin"]:
		var skin_mat := materials.get_material(skin_name)
		if skin_mat != null:
			skin_mat.set_shader_parameter("base_tint", Color(1.0, 0.94, 0.88))
			skin_mat.set_shader_parameter("colour_scale", 0.72)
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
		if sname == "M07_Eyeshadow":
			# Keep the small eye makeup layer subtle until its source material is present in the preset.
			var shadow := StandardMaterial3D.new()
			shadow.albedo_color = Color(0.20, 0.095, 0.11, 0.48)
			shadow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			shadow.cull_mode = BaseMaterial3D.CULL_DISABLED
			shadow.roughness = 0.72
			mat = shadow
		elif sname == "M10_Tear_duct":
			var tear_duct := StandardMaterial3D.new()
			tear_duct.albedo_color = Color(0.48, 0.24, 0.25)
			tear_duct.cull_mode = BaseMaterial3D.CULL_DISABLED
			tear_duct.roughness = 0.48
			mat = tear_duct
		elif sname == "M06_Eyewetness":
			# The UE wetness overlay is a clear corneal layer. A grey opaque fallback hides the iris.
			var wetness := StandardMaterial3D.new()
			wetness.albedo_color = Color(1.0, 1.0, 1.0, 0.08)
			wetness.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			wetness.cull_mode = BaseMaterial3D.CULL_DISABLED
			wetness.roughness = 0.035
			wetness.clearcoat_enabled = true
			wetness.clearcoat = 1.0
			wetness.clearcoat_roughness = 0.025
			mat = wetness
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
	if strength <= float(ShogunProfile.WIND.deadzone):
		last_wind_vec = Vector3.ZERO
		return Vector3.ZERO
	var az := deg_to_rad(float(wind_params[1]))
	var el := deg_to_rad(float(wind_params[2]))
	var gust := float(wind_params[3])
	var freq := float(wind_params[4])
	var world_dir := Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el))
	var pulse := maxf(0.0, float(ShogunProfile.WIND.base_pulse) + gust * (float(ShogunProfile.WIND.gust_sine) * sin(t * freq) + float(ShogunProfile.WIND.gust_cosine) * cos(t * freq * float(ShogunProfile.WIND.frequency_ratio))))
	var world_wind := world_dir * (strength * float(ShogunProfile.WIND.acceleration_scale) * pulse)
	last_wind_vec = world_wind
	return world_wind

func get_hair_lane_count() -> int:
	return _hair_lane_panels.size()

func graph_parts() -> Dictionary:
	if armor == null or armor.panels.is_empty():
		return {}
	var parts := {"hair": "머리카락", "armor": "갑옷·로인클로스", "tassel": "술 장식"}
	if chest_cloth: parts.chest = "가슴"
	return parts

func apply_graphs(part: String, curves: Dictionary, active: String) -> bool:
	if armor == null or not graph_parts().has(part):
		return false
	# curves is a sparse override set; an empty dictionary restores the group's original tuning.
	if part == "chest": return chest_cloth.configure(curves)
	if not armor.set_graphs(part, curves, active):
		return false
	# Rebuild cloth state so row-range and stiffness graph edits take effect immediately.
	return step_sim(0.0, Vector3.ZERO, true)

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
	return model.active_shapes

# Editor mode displays only common body colliders used by this panel group.
# The per-part exclusions remain in memory when the normal overlay is restored.
func editor_colliders(part: String, editing: bool) -> void:
	_editor_collider_part = part if editing and part in ["hair", "armor", "tassel", "chest"] and _editor_part_has_enabled_panels(part) else ""
	if armor != null:
		armor.editor_collider_disabled = _editor_collider_disabled
	panel_debug.editor_disabled = _editor_collider_disabled.get(_editor_collider_part,{})
	panel_debug.editor_focus = not _editor_collider_part.is_empty()
	_refresh_debug_overlay()

func set_contact_ids(part: String, ids: Array) -> void:
	var disabled := {}
	for i in model.active_shapes.size():
		if not ids.has(i) and not ids.has(float(i)): disabled[i] = true
	_editor_collider_disabled[part] = disabled
	armor.editor_collider_disabled = _editor_collider_disabled

func toggle_editor_collider(part: String, camera: Camera3D, screen: Vector2) -> bool:
	if model == null or armor == null or camera == null or part != _editor_collider_part or not _editor_part_has_enabled_panels(part):
		return false
	var inv := rig.global_transform.affine_inverse()
	var ray_origin := inv * camera.project_ray_origin(screen)
	var ray_end := ray_origin + inv.basis * camera.project_ray_normal(screen) * float(ShogunProfile.COLLIDER_PICK.ray_length)
	var best_id := -1
	var best_distance := INF
	for i in model.active_shapes.size():
		var shape: Array = model.active_shapes[i]
		if shape.size() < 4:
			continue
		if maxf(float(shape[2]),float(shape[3])) > float(ShogunProfile.COLLIDER_PICK.max_shape_radius): continue
		var shape_a: Vector3 = shape[0]
		var shape_b: Vector3 = shape[1]
		var closest := Geometry3D.get_closest_points_between_segments(ray_origin, ray_end, shape_a, shape_b)
		if closest.size() < 2:
			continue
		var ray_point: Vector3 = closest[0]
		var collider_point: Vector3 = closest[1]
		var ray_distance := ray_origin.distance_to(ray_point)
		var axis_len_sq := shape_b.distance_squared_to(shape_a)
		var axis_t := clampf(((collider_point - shape_a).dot(shape_b - shape_a)) / maxf(axis_len_sq, float(ShogunProfile.COLLIDER_PICK.axis_epsilon)), 0.0, 1.0)
		var radius := lerpf(float(shape[2]), float(shape[3]), axis_t)
		if ray_point.distance_to(collider_point) <= radius and ray_distance < best_distance:
			best_distance = ray_distance
			best_id = i
	if best_id < 0:
		return false
	var disabled: Dictionary = _editor_collider_disabled.get(part, {})
	if disabled.has(best_id):
		disabled.erase(best_id)
	else:
		disabled[best_id] = true
	_editor_collider_disabled[part] = disabled
	armor.editor_collider_disabled = _editor_collider_disabled
	panel_debug.editor_disabled = disabled
	_refresh_debug_overlay()
	return true

func _editor_part_has_enabled_panels(part: String) -> bool:
	if part == "chest": return chest_cloth != null
	if armor == null:
		return false
	var gt: Dictionary = armor.group_tuning.get(part, {})
	if not bool(gt.get("enabled", true)):
		return false
	for panel in armor.panels:
		if str(panel.kind) == part:
			return true
	return false

static func _group_particles(cloth, points: PackedVector3Array, groups: Array) -> void:
	if not cloth or not cloth.solver: return
	var states: PackedByteArray = cloth.solver.read_particle_states()
	for i in mini(states.size(), points.size()):
		groups[states[i]].append(points[i])

func _collect_collider_particles() -> Dictionary:
	var groups := [PackedVector3Array(), PackedVector3Array(), PackedVector3Array()]
	_group_particles(model.cloak_cloth, model.sim_points, groups)
	for panel in armor.panels:
		var gt: Dictionary = armor.group_tuning.get(panel.kind, Panels.default_group_params(str(panel.kind)))
		if gt.get("enabled", true):
			_group_particles(panel.cloth, panel.points, groups)
	# Keep the existing bridge keys for pinned, free and contacting particles.
	return {
		"disabled_pos": groups[0], "active_pos": groups[1], "colliding_pos": groups[2],
		"disabled_count": groups[0].size(), "active_count": groups[1].size(), "colliding_count": groups[2].size(),
	}

func _refresh_debug_overlay() -> void:
	if panel_debug == null:
		return
	if not show_colliders and not show_sim_mesh:
		last_col_stats = {"disabled": 0, "active": 0, "colliding": 0}
		panel_debug.draw([], [], false, false, false, PackedVector3Array(), PackedFloat32Array(), false, PackedFloat32Array(), PackedInt32Array(), PackedVector3Array(), false, PackedVector3Array(), false, 0.0, {})
		return
	var col_shapes := get_debug_collider_shapes() if show_colliders else []
	var col_pts := _collect_collider_particles() if show_colliders and _editor_collider_part.is_empty() else {}
	last_col_stats = {
		"disabled": int(col_pts.get("disabled_count", 0)),
		"active": int(col_pts.get("active_count", 0)),
		"colliding": int(col_pts.get("colliding_count", 0)),
	}
	var panels: Array = armor.panels if show_sim_mesh else []
	if mesh_focus not in ["","all"]:
		panels = panels.filter(func(panel): return panel.kind == mesh_focus)
	panel_debug.draw(col_shapes, panels, show_colliders, false, show_sim_mesh, model.sim_points, model.sim_alpha, show_sim_mesh and mesh_focus in ["","all"], PackedFloat32Array(), model.sim_indices, PackedVector3Array(), false, PackedVector3Array(), show_colliders, 0.0, col_pts)

func set_show_colliders(on: bool) -> void:
	show_colliders = on
	_refresh_debug_overlay()

func set_hair_pull_attachment(lane: int, particle: int, target: Vector3, strength: float) -> bool:
	if cut_hair_lanes.has(lane):
		return false
	var panel: Dictionary = get_hair_lane_panel(lane)
	if panel.is_empty() or particle < 0 or particle >= panel.cloth.points.size():
		return false
	return panel.cloth.solver.set_dynamic_attachment(particle, target, strength)

func clear_hair_pull_attachment(lane: int, particle: int) -> void:
	var panel: Dictionary = get_hair_lane_panel(lane)
	if panel.is_empty() or particle < 0 or particle >= panel.cloth.points.size():
		return
	panel.cloth.solver.remove_dynamic_attachment(particle)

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
				if (panel.kind == "tassel" or str(panel.get("panel_id", "")).begins_with("loincloth_")) and bone in panel.ids:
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
		if panel.kind == "tassel" or str(panel.get("panel_id", "")).begins_with("loincloth_"):
			panel.wetness = amounts.get(panel.panel_id, 0.0)

func step_sim(dt: float, wind_vec: Vector3, reset := false, cloth_dt := -1.0) -> bool:
	if cloth_dt < 0: cloth_dt = dt
	if model == null or armor == null or waist == null or rig == null:
		return false
	if not reset and dt > 0.0:
		anim_time += dt
	# Solve in stage space. Both cloth paths return actor-local points for skinning.
	var yaw := rotation.y
	model.stage_yaw = yaw if reset else model.stage_yaw + wrapf(yaw - model.stage_yaw,-PI,PI)
	model.stage_xf = Transform3D(basis.orthonormalized(),Vector3.ZERO)
	var gravity := gravity_vector * _base_gravity.length()
	model.cloak_cloth.acceleration = _wet_load.load_accel(model.cloak_cloth,gravity,wind_vec,WetLoad.WAIST,waist_wetness)
	for i in model.strap_chains.size():
		model.strap_chains[i].cloth.acceleration = gravity
		if not model.strap_chains[i].cloth.solver.set_wind(wind_vec): return false
	# armor.step()은 armor.skin을 직접 갱신하므로 반드시 step 호출 직전에 바디 팔레트 + 헤어 슬롯으로 시드한다.
	var key := current_clip_name()
	if not model.step(key, anim_time, 1.0 / 60.0, reset, true, Paragon.MODE_SIM_ONLY):
		return false
	armor.skin = model.skin_xforms.duplicate()
	for i in Panels.HAIR_BONES:
		armor.skin.append(armor.skin[armor.head])
	armor.gravity_direction = gravity_vector.normalized()
	if not armor.step(model, wind_vec, gravity_vector.length(), reset):
		return false
	var palette := armor.skin.duplicate()
	waist.append_pose(palette, model.sim_points)
	_last_palette = palette
	if chest_cloth and chest_cloth.dressing:
		if not chest_cloth.step_dressing(dt): return false
	elif chest_cloth and (chest_cloth.released(0) or chest_cloth.released(1)):
		var shapes := []
		for i in model.active_shapes.size():
			if _editor_collider_disabled.get("chest",{}).has(i): continue
			var shape: Array = model.active_shapes[i]
			if shape.size() >= 4 and maxf(shape[2],shape[3]) < 0.06:
				shapes.append([model.stage_xf*shape[0],model.stage_xf*shape[1],shape[2],shape[3]])
		if not chest_cloth.advance(model.stage_xf*palette[chest_cloth.spine],model.stage_xf.basis.inverse(),gravity,wind_vec,shapes,cloth_dt,reset): return false
	for i in palette.size():
		rig.set_bone_pose(i, palette[i])
	_refresh_debug_overlay()
	return true

func reset_sim() -> void:
	anim_time = 0.0
	step_sim(0.0, Vector3.ZERO, true)
