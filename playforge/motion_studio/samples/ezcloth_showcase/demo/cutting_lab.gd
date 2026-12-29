extends Node3D
const PhysicsProfile = preload("res://scripts/ezcloth_profiles/common.gd")

const Avatar = preload("res://demo/web_debug/nm/avatar.gd")
const ShogunActor = preload("res://scripts/shogun_cutting_actor.gd")
const Idle = preload("res://scripts/cutting_idle.gd")
const Dynamics = preload("res://scripts/chest_dynamics.gd")
const Stage = preload("res://addons/paragon_materials/runtime/stage_turntable.gd")
const DEFAULT_WIND = PhysicsProfile.DEFAULT_WIND
var turntable := Stage.new()
var idle
var landing := preload("res://scripts/walk_landing.gd").new()
var _walk_framed := false
var walk_secondary_enabled := false:
	set(value):
		walk_secondary_enabled = value
		if not value: landing.reset(suit)
		elif idle and idle.clip_index == Idle.WALK: _frame_walk(true)
var dynamics
const ChestProfiler = preload("res://scripts/chest_profiler.gd")
var chest_profile := ChestProfiler.new()
const PLAYBACK_RATES := [0.0, 0.25, 0.5, 0.75, 1.0, 1.5]
const CLOTH_RATES = PhysicsProfile.CLOTH_RATES
const DEFAULT_CLOTH_SLOMO = PhysicsProfile.DEFAULT_CLOTH_SLOMO
var cloth_slomo := DEFAULT_CLOTH_SLOMO
var playback_rate := 1.0
var _wind_time := 0.0
var chest_mode := PhysicsProfile.DEFAULT_MAPPING
const DEFAULT_SOFT_MASK = PhysicsProfile.DEFAULT_SOFT_MASK
var soft_mask := DEFAULT_SOFT_MASK
var arm_fold_enabled: bool:
	get: return idle != null and idle.clip_index == Idle.ARM_FOLD
var view_mode := 0
var constraint_mode := 0
var lod_level := 0
var model_lod := preload("res://scripts/model_lod.gd").new()
var cloth_view := preload("res://scripts/cloth_view.gd").new()
var sim_graphs := preload("res://scripts/sim_graphs.gd").new()
var chest_debug_enabled := false
var contact_bone := false
const PartContacts = preload("res://scripts/part_contacts.gd")

func _focus_contacts(editing: bool) -> void:
	var part: String = sim_graphs.part
	sim_graphs.bone_focus = editing and part == "chest" and contact_bone
	var vcp_enabled := editing and not sim_graphs.bone_focus and sim_graphs.effective_virtual_collision_mode(self,part) < 2
	if role == "shogun":
		actor.panel_debug.editor_vcp = vcp_enabled
		actor.editor_colliders(part, editing)
		return
	if not editing or not dynamics:
		chest_debug.focus(false,[])
		return
	var bone := part == "chest" and contact_bone
	var ids := PartContacts.selection(self,part,bone)
	if bone and not dynamics.bone_options.enabled: ids = []
	var skip := range(dynamics.arm_shapes.size(),dynamics.garment_shapes.size()) if part == "chest" else []
	var virtual_ids := PartContacts.vcp_selection(self,part) if vcp_enabled else []
	chest_debug.focus(true,ids,skip,virtual_ids)

func toggle_contact(point: Vector2) -> bool:
	if not sim_graphs.overlay or sim_graphs.part_view != 3: return false
	var part: String = sim_graphs.part
	if role == "shogun":
		if not actor.toggle_editor_collider(part,camera,point): return false
		var ids := []
		for i in actor.model.active_shapes.size():
			if not actor._editor_collider_disabled[part].has(i): ids.append(i)
		sim_graphs.overrides[part].colliders = {"cloth":ids}
		sim_graphs._refresh()
		return true
	var bone := part == "chest" and contact_bone
	if bone and not dynamics.bone_options.enabled: return false
	var id: int = chest_debug.pick(camera,point)
	if id < 0 or not PartContacts.cycle(self,part,bone,id): return false
	_focus_contacts(true)
	return true

var chest_debug := preload("res://scripts/chest_debug.gd").new()
var spin := 0.0
# Front faces the default camera (+Z) in the cutting lab.
const GRAVITY_DIRECTIONS = PhysicsProfile.GRAVITY_DIRECTIONS
var gravity_dir := PhysicsProfile.GRAVITY_INDEX
var gravity_scale := PhysicsProfile.GRAVITY_SCALE
var wind := DEFAULT_WIND.duplicate()
var pitch := 0.0
var camera_mode := false
var orbiting := false
var fly := false
var fly_position := Vector3.ZERO
var fly_keys := {}
var light_yaw := 0.0
var backlight := 1.0
var lights: Array[DirectionalLight3D] = []
const Suit = preload("res://scripts/suit_tear.gd")
const HairTen = preload("res://scripts/hair_ten.gd")
const TieTen = preload("res://scripts/tie_ten.gd")
const Tie = preload("res://scripts/tie_cut.gd")
const HairCut = preload("res://scripts/hair_cut.gd")
const HairPull = preload("res://scripts/hair_pull.gd")
var hair_pull
const Pull = preload("res://scripts/fabric_pull.gd")
const Press = preload("res://scripts/fabric_press.gd")
var pressure
const Jet = preload("res://scripts/water_jet.gd")
const TOOLS := ["suit","hair","tie","pull","water","press"]
var pull
var water
const Hud = preload("res://demo/cutting_overlay.gd")
var actor
var suit
var tie
var hair_cut
var role := "tachy"
var tool_id := 0
var camera := Camera3D.new()
var hud := Hud.new()
var yaw := 0.0
var height := 1.36
var span := 1.0
var elapsed := 0.0
var paused := false
var dragging := false
const CUT_INTERVAL_MS := 300
const TEAR_INTERVAL_MS := 100
var _drag_started := 0
var _next_cut := 0
var _slow_cut := false
var _slow_hit := false
var _stroke_budget := {}
var _preview_at := 0
var _preview_tip := Vector2.INF
var start := Vector2.ZERO
var tip := Vector2.ZERO
var feedback := ""
var feedback_time := 0.0
var last_preview := false
var links := 0
# 최초 부팅 이후에는 캐릭터/메뉴 전환 시 카메라 각도·거리·모드를 변경하지 않는다.
var _camera_initialized := false
# 데스크톱에서 캐릭터 전환 시 1프레임 로딩 오버레이를 표시하기 위한 대상 캐릭터 ID.
var loading_role := ""
var contact_mode := PhysicsProfile.DEFAULT_CONTACT_MODE

func _ready() -> void:
	add_child(cloth_view)
	add_child(chest_debug)
	chest_debug.hide()
	get_viewport().msaa_3d = Viewport.MSAA_4X
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("273846")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("dce1ef")
	env.ambient_light_energy = 0.43
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.91
	camera.environment = env
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child(camera)
	add_child(turntable)
	turntable.camera = camera
	turntable.position.y = -Stage.TOP_Y
	for spec in [[Vector3(-31,-38,0),"ffe8d5",1.32],[Vector3(-15,42,0),"d7e6ff",0.52],[Vector3(-35,151,0),"b6ecff",2.05],[Vector3(7,-120,0),"ffc389",0.56]]:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = spec[0]
		light.light_color = Color(spec[1])
		light.light_energy = spec[2]
		add_child(light)
		lights.append(light)
	var backdrop := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(24,12)
	backdrop.mesh = quad
	camera.add_child(backdrop)
	backdrop.position.z = -6.0
	backdrop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled;
void fragment(){
	vec2 p = (SCREEN_UV-vec2(.596,.40))*vec2(1.38,.94);
	float halo=exp(-dot(p,p)*5.);
	float grain=fract(52.982*fract(dot(FRAGCOORD.xy,vec2(.06711,.005838))))-.5;
	vec3 rgb=mix(vec3(.055,.076,.10),vec3(.32,.39,.425),halo)+grain*.013;
	ALBEDO=OUTPUT_IS_SRGB?rgb:pow(rgb,vec3(2.2));
}"""
	backdrop.material_override = mat
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(hud)
	hud.lab = self
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_viewport().size_changed.connect(update_camera)
	load_actor("eve" if "eve" in OS.get_cmdline_user_args() else role)

func request_actor(id: String) -> void:
	# 데스크톱 메뉴/단축키 캐릭터 전환 시 로딩 오버레이가 먼저 그려지도록 1프레임 지연 로드한다.
	if id == role or not loading_role.is_empty():
		return
	cancel()
	loading_role = id
	hud.queue_redraw()
	call_deferred("_finish_deferred_load", id)

func _finish_deferred_load(id: String) -> void:
	await get_tree().process_frame
	if loading_role != id:
		return
	load_actor(id)

func load_actor(id: String) -> void:
	landing.reset(suit)
	if actor:
		if hair_cut:
			hair_cut.reset()
		actor.free()
	role = id
	# 쇼군 캐릭터는 기존 개선 솔버(LayeredSpring + 가죽 로인클로스 + 솔리드 충돌체) 어댑터를 사용한다.
	if id == "shogun":
		actor = ShogunActor.new()
		add_child(actor)
		if not actor.load_shogun():
			push_error("Missing Shogun assets for Cutting Lab")
			get_tree().quit(1)
			return
		_finish_actor()
		return
	actor = Avatar.new()
	actor.numbered_tail = true
	add_child(actor)
	if not actor.load_skin(role) or not actor.hair:
		push_error("Missing EzCloth character in res://local/nm/")
		get_tree().quit(1)
		return
	_finish_actor()

func _finish_actor() -> void:
	model_lod.entries.clear()
	chest_debug.hide()
	if role == "shogun":
		chest_debug_enabled = false
	chest_profile.reset(chest_mode)
	# 최초 부팅 때만 기본 프레이밍을 잡고, 이후 캐릭터 전환에서는 턴테이블과 카메라를 그대로 유지한다.
	if not _camera_initialized:
		turntable.rotation.y = 0
	actor.basis = Basis(Vector3.UP, turntable.rotation.y)
	if role == "shogun":
		idle = null
		dynamics = null
		set_wind(wind)
		links = actor.link_count()
		tie = Tie.new()
		tie.available = false
		tie.fabric = null
		suit = Suit.new()
		suit.setup(actor)
		pull = Pull.new()
		pull.setup(suit)
		pressure = Press.new()
		pressure.setup(suit)
		water = Jet.new()

		hair_cut = HairCut.new()
		hair_cut.setup(actor)
		if hair_cut.chest_panels: suit.rebuild_shogun_picker()
		water.setup(actor, suit, tie, hair_cut)
		hair_pull = HairPull.new()
		hair_pull.setup(actor, hair_cut)
		elapsed = 0.0
		_wind_time = 0.0
		feedback_time = 0
		dragging = false
		_apply_gravity()
		_apply_cloth_slomo()
		pose()
		sim_graphs.start(self)
		_set_view_mode(view_mode)
		loading_role = ""
		if not _camera_initialized:
			_camera_initialized = true
			framing(false)
		else:
			update_camera()
		return
	actor.hair.apply_preset("Natural")
	var hair_solver := HairTen.new()
	hair_solver.contact_mode = contact_mode
	hair_solver.slow_motion_factor = cloth_slomo
	if not actor.hair.set_solver(hair_solver):
		push_error("EzCloth hair solver unavailable for "+role)
		get_tree().quit(1)
		return
	set_wind(wind)
	idle = Idle.new()
	dynamics = Dynamics.new()
	if not idle.setup(actor) or not dynamics.setup(actor.rig,role,ChestProfiler.MODES[chest_mode],soft_mask,lod_level):
		push_error("Missing idle clip or EzCloth solver for "+role)
		get_tree().quit(1)
		return
	idle.sample(0.0)
	links = actor.hair.link_count()
	tie = Tie.new()
	tie.setup(actor)
	tie.collision_driver = dynamics
	if not actor.hair.ten.bind_body(actor.hair, dynamics.arm_shapes):
		push_error("EzCloth hair body binding failed")
	if tie.available and not tie.set_solver(TieTen.new()):
		push_error("EzCloth tie solver unavailable")
		get_tree().quit(1)
		return
	suit = Suit.new()
	suit.setup(actor)
	landing.bind_regions(suit)
	tie.share_wet_material(suit._material)
	pull=Pull.new()
	pull.setup(suit)
	pressure=Press.new()
	pressure.setup(suit)
	water=Jet.new()

	hair_cut = HairCut.new()
	hair_cut.setup(actor)
	model_lod.bind(actor,role)
	if lod_level != 0 and not model_lod.apply(lod_level,hair_cut):
		push_error("Model LOD unavailable")
	_bind_chest_surface()
	water.setup(actor, suit, tie, hair_cut)
	hair_pull=HairPull.new()
	hair_pull.setup(actor,hair_cut)
	elapsed = 0.0
	_wind_time = 0.0
	feedback_time = 0
	dragging = false
	_apply_gravity()
	_apply_cloth_slomo()
	sim_graphs.start(self)
	pose()
	_set_view_mode(view_mode)
	loading_role = ""
	if not _camera_initialized:
		_camera_initialized = true
		framing(false)
	else:
		update_camera()

func toggle_arm_fold() -> void:
	if not idle: return
	chest_profile.reset(chest_mode)
	idle.set_clip(0 if arm_fold_enabled else Idle.ARM_FOLD)
	elapsed = 0.0
	_wind_time = 0.0
	pose()
	hud.queue_redraw()

func _set_view_mode(mode: int) -> void:
	if mode not in [1,4]: sim_graphs.overlay = false
	view_mode = mode
	# Keep the editor open while hiding accessory, hair and chest mesh overlays.
	if sim_graphs.overlay and (role != "shogun" or sim_graphs.active == "reference_pose" or sim_graphs.part_view != 1):
		mode = 0
	var editing_contacts: bool = sim_graphs.overlay and sim_graphs.part_view == 3
	if editing_contacts: mode = 3
	_focus_contacts(editing_contacts)
	if role == "shogun":
		actor.mesh_focus = sim_graphs.part if sim_graphs.overlay else ""
		actor.show_sim_mesh = mode in [1,4]
		actor.set_show_colliders(mode in [3,4])
	else:
		chest_debug_enabled = mode != 0
		chest_debug.view_mode = mode if mode else 4
		_refresh_debug()
		var hair = actor.hair
		# ClothView owns mapped bone geometry. Keep the hair overlay mesh-only.
		hair.view_mode = 1
		hair.params.debug_sim_mesh = mode in [1,4]
		hair._draw_debug(actor.rig.global_transform * actor.rig.get_bone_global_pose(hair.head_bone))
	cloth_view.refresh(actor, tie, view_mode, role == "shogun", dynamics, constraint_mode, hair_cut)

func toggle_chest_debug() -> void:
	if not dynamics: return
	chest_debug_enabled = not chest_debug_enabled
	_refresh_debug()
	hud.queue_redraw()

func _refresh_debug() -> void:
	chest_debug.visible = chest_debug_enabled and chest_mode != "A"
	if chest_debug.visible:
		chest_debug.refresh(dynamics, actor.hair, view_mode in [2,4])

func _bind_chest_surface() -> void:
	dynamics.direct_surface = chest_mode == "D"
	suit.set_surface_mode(dynamics.direct_surface,lod_level)

func set_chest_mode(value: String) -> bool:
	if role == "shogun" or not dynamics or not ChestProfiler.MODES.has(value):
		return false
	if value == chest_mode:
		return true
	var mask := soft_mask if chest_mode in ["C","D"] else DEFAULT_SOFT_MASK
	return _replace_chest(value, mask if value in ["C","D"] else 0)

func set_soft_mask(mask: int) -> bool:
	if mask < 0 or mask > 7 or not dynamics or chest_mode not in ["C","D"] or role not in ["eve", "tachy"]:
		return false
	if mask == soft_mask:
		return true
	if not _replace_chest(chest_mode, mask): return false
	if sim_graphs.labels.has("chest"):
		sim_graphs.extra_defaults.chest.volume_enabled = bool(mask & 4)
		sim_graphs.overrides.chest.erase("volume_enabled")
		sim_graphs._refresh()
	return true

func supports_lod() -> bool:
	return role != "shogun" and chest_mode in ["C","D"]

func set_lod_level(level: int) -> bool:
	if level < 0 or level > 2 or not supports_lod(): return false
	if level == lod_level: return true
	return _replace_chest(chest_mode,soft_mask,level)

func _replace_chest(value: String, mask: int, level: int = -1, graph_edit: Variant = null) -> bool:
	if level < 0: level = lod_level
	var lod_changed := level != lod_level
	var next := Dynamics.new()
	next.bone_options = sim_graphs.bone_overrides.duplicate()
	if not next.setup(actor.rig, role, ChestProfiler.MODES[value], mask, level):
		return false
	var curves: Dictionary = sim_graphs.overrides.get("chest",{}) if graph_edit == null else graph_edit
	if next.mirrored_grid and not next.apply_surface_graphs(sim_graphs.runtime_curves(self,"chest",curves,level)): return false
	if level != lod_level and not model_lod.apply(level,hair_cut): return false
	lod_level = level
	dynamics.restore()
	dynamics = next
	dynamics.gravity_vector = GRAVITY_DIRECTIONS[gravity_dir] * gravity_scale
	tie.collision_driver = dynamics
	if not actor.hair.ten.bind_body(actor.hair, dynamics.arm_shapes):
		push_error("EzCloth hair body binding failed")
	chest_mode = value
	soft_mask = mask
	_bind_chest_surface()
	chest_profile.live = ChestProfiler.Samples.new(value)
	_apply_cloth_slomo()
	if lod_changed:
		if not sim_graphs.set_virtual_lod(self,level,true): push_warning("Could not apply virtual collision LOD")
		_apply_cloth_slomo()
	pose()
	if sim_graphs.overlay and sim_graphs.part_view == 3: _focus_contacts(true)
	hud.queue_redraw()
	return true

func start_chest_profile(pair := "AB") -> bool:
	if role == "shogun" or not dynamics:
		return false
	return chest_profile.start(actor.rig, role, pair)

func choose_tool(id: int) -> void:
	# 도구/메뉴 전환 시 카메라 위치·회전·줌·Fly 상태를 일절 변경하지 않는다.
	cancel()
	if not owns_remote("pull"): hair_pull.reset()
	if id == 2:
		# 넥타이 전용 도구는 통합 커팅(id=1)으로 단일화한다.
		id = 1
	feedback_time = 0
	tool_id = id
	camera_mode = false
	hud.queue_redraw()

func update_camera() -> void:
	camera.size = span
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE if fly else Camera3D.PROJECTION_ORTHOGONAL
	camera.fov=38.0
	camera.rotation=Vector3(-pitch,yaw,0)
	camera.position = fly_position if fly else Vector3(0,height,0)+camera.basis.z*3
	camera.h_offset = 0.0 if fly else -span*0.16
	hud.queue_redraw()

func toggle_fringe() -> void:
	if role != "eve" or tool_id != 1: return
	if cos(yaw-turntable.rotation.y) > 0.8:
		# 메뉴 선택 시 카메라를 자동 변경하지 않으므로, 앞머리 토글에서 직접 후면 시점으로 복귀시킨다.
		yaw = turntable.rotation.y + 2.53
		pitch = 0.0
		height = 1.08
		span = 1.48
		update_camera()
		return
	cancel()
	feedback_time = 0
	yaw = turntable.rotation.y
	pitch = 0.0
	height = 1.6
	span = 0.38
	update_camera()

func waist_view() -> void:
	var close := tool_id==0 and span<0.46
	choose_tool(0)
	if not close:
		height=1.137
		span=0.24
		update_camera()

func _damage_changed() -> void:
	hud.queue_redraw()

func _slow_segment(final: bool) -> void:
	# A stationary blade never repeats a cut. The next chord starts exactly
	# at the endpoint of the previous chord, including after a direction change.
	if start.distance_to(tip) < (3.0 if tool_id == 0 else 4.0): return
	var hit := stroke_at(TOOLS[tool_id], camera, start, tip, _stroke_budget)
	_slow_hit = _slow_hit or hit
	_segment_feedback(start, tip, final)
	start = tip
	_preview_tip = tip
	if hit: _damage_changed()

func _segment_feedback(_a: Vector2, _b: Vector2, _final: bool) -> void:
	pass

func _slow_tick(now: int) -> void:
	if not dragging or not _slow_cut or now < _next_cut: return
	# Stay on the original time grid. Never replay stale ticks after a stall.
	var interval := TEAR_INTERVAL_MS if tool_id == 0 else CUT_INTERVAL_MS
	_next_cut += (1 + int((now-_next_cut)/interval))*interval
	_slow_segment(false)

func finish_stroke() -> bool:
	if not _slow_cut: return stroke_at(TOOLS[tool_id], camera, start, tip)
	_slow_segment(true)
	if tool_id == 0: suit.cancel_preview()
	_slow_cut = false
	return _slow_hit

func stroke_at(tool: String, cam: Camera3D, first: Vector2, last: Vector2, gesture := {}) -> bool:
	if tool == "hair":
		# 통합 커팅: 이브 넥타이와 헤어/허리천/갑옷 장식 등 모든 EzCloth 부위를 한 번에 판정한다.
		var tie_hit: bool = tie.stroke(cam, first, last) if tie.available else false
		var cut_hit: bool = hair_cut.stroke(cam, first, last, gesture)
		return tie_hit or cut_hit
	return suit.stroke(cam, first, last, not gesture.is_empty())

func set_wind(values:Array) -> void:
	if values.size()!=5: return
	var limits := PhysicsProfile.WIND_LIMITS
	for i in 5: wind[i]=clampf(values[i],limits[i][0],limits[i][1])
	if role == "shogun":
		actor.set_wind_params(wind)
		hud.queue_redraw()
		return
	actor.hair.set_wind_angles(wind[1],wind[2])
	actor.hair.params.wind_strength=wind[0]
	actor.hair.params.wind_gust=wind[3]
	actor.hair.params.wind_freq=wind[4]
	hud.queue_redraw()

# Only pass the parameter on selection or solver replacement. All clocks,
# animation sampling and fixed step scheduling retain their normal cadence.
func _apply_cloth_slomo() -> void:
	if role == "shogun":
		actor.model.cloak_cloth.solver.slow_motion_factor = cloth_slomo
		for flap in hair_cut.hanging_flaps:
			if flap.has("patch"): flap.patch.cloth.solver.slow_motion_factor = cloth_slomo
		for chain in actor.model.strap_chains:
			chain.cloth.solver.slow_motion_factor = cloth_slomo
		for panel in actor.armor.panels:
			panel.cloth.solver.slow_motion_factor = cloth_slomo
		return
	actor.hair.ten.slow_motion_factor = cloth_slomo
	for ribbon in actor.hair.ten.ribbons:
		ribbon.cloth.solver.slow_motion_factor = cloth_slomo
	if tie.available and tie.ten:
		tie.ten.solver.slow_motion_factor = cloth_slomo
	if dynamics.bone_solver:
		dynamics.bone_solver.slow_motion_factor = cloth_slomo
	for patch in dynamics.patches:
		patch.solver.slow_motion_factor = cloth_slomo

func _apply_gravity() -> void:
	var gravity: Vector3 = GRAVITY_DIRECTIONS[gravity_dir] * gravity_scale
	if role == "shogun":
		actor.gravity_vector = gravity
	else:
		actor.hair.gravity_vector = gravity
		tie.gravity_vector = gravity
		dynamics.gravity_vector = gravity
	hair_cut.gravity_vector = gravity

func set_turn(degrees:float) -> void:
	turntable.rotation.y=wrapf(deg_to_rad(degrees),-PI,PI)
	actor.basis = Basis(Vector3.UP, turntable.rotation.y)
	hud.queue_redraw()

func gizmo_value(cmd:String) -> float:
	match cmd:
		"turn": return turntable.rotation_degrees.y
		"light": return light_yaw
		"yaw": return wrapf(rad_to_deg(yaw),-180,180)
		"azimuth": return wind[1]
		"strength": return wind[0]
		"backlight": return backlight
		"fly": return float(fly)
		"spin": return spin
	return 0.0

func gizmo(cmd:String,value:=0.0) -> void:
	match cmd:
		"gravity_dir":
			if not is_finite(value) or value != floorf(value) or value < 0 or value >= GRAVITY_DIRECTIONS.size():
				return
			gravity_dir = int(value)
			_apply_gravity()
		"gravity_scale":
			if not is_finite(value): return
			gravity_scale = clampf(value, 0.0, PhysicsProfile.GRAVITY_MAX)
			_apply_gravity()
		"lod": set_lod_level((lod_level+1)%3)
		"constraint_mode":
			sim_graphs.overlay = false
			constraint_mode = (constraint_mode + 1) % 5
			_set_view_mode(view_mode)
		"view_mode": _set_view_mode((view_mode + 1) % 5)
		"turn": set_turn(value)
		"motion":
			if role == "shogun":
				actor.cycle_motion()
			elif idle != null:
				chest_profile.reset(chest_mode)
				idle.cycle_motion()
				elapsed = 0.0
				_wind_time = 0.0
				pose(0.0)
		"collider":
			if role == "shogun":
				actor.set_show_colliders(not actor.show_colliders)
		"light":
			light_yaw=wrapf(value,-180,180)
			lights[0].rotation_degrees.y=-38.0+light_yaw
		"backlight":
			backlight=clampf(value,0,3)
			lights[2].light_energy=2.05*backlight
			lights[3].light_energy=0.56*backlight
		"yaw":
			yaw=deg_to_rad(value)
			update_camera()
		"spin": spin=clampf(value,-90,90)
		"azimuth","strength":
			var next:=wind.duplicate()
			next[1 if cmd=="azimuth" else 0]=value
			set_wind(next)
		"fly":
			cancel()
			camera_mode=true
			fly=value>0.5
			if fly:
				fly_position=Vector3(0,height,0)+camera.basis.z*(span*0.5/tan(deg_to_rad(19.0)))
				if hud.visible: fly_position+=camera.basis.x*camera.h_offset
			update_camera()
		"cloth_slomo":
			if value in CLOTH_RATES:
				cloth_slomo = value
				_apply_cloth_slomo()
		"speed":
			if value in PLAYBACK_RATES:
				playback_rate = value
		"home":
			set_lod_level(0)
			constraint_mode = 0
			_set_view_mode(0)
			gravity_dir = PhysicsProfile.GRAVITY_INDEX
			gravity_scale = PhysicsProfile.GRAVITY_SCALE
			_apply_gravity()
			playback_rate = 1.0
			cloth_slomo = DEFAULT_CLOTH_SLOMO
			_apply_cloth_slomo()
			paused=false
			elapsed = 0.0
			_wind_time = 0.0
			framing(false)
			choose_tool(0)
			gizmo("light",0)
			gizmo("backlight",1)
			set_wind(DEFAULT_WIND)
			reset()
		"full": framing(true)
	hud.queue_redraw()

func translate_camera(movement:Vector3) -> void:
	fly_position=(fly_position+camera.basis*movement).limit_length(12.0)
	update_camera()

func framing(full:bool) -> void:
	cancel()
	fly=false
	spin=0.0
	set_turn(0.0)
	yaw=0.0
	pitch=0.13 if full else 0.0
	height=(0.92 if full else 1.18) if role == "shogun" else (0.86 if full else 1.355)
	span=(2.08 if full else 1.45) if role == "shogun" else (2.05 if full else 0.96)
	update_camera()

func orbit(delta:Vector2) -> void:
	yaw-=delta.x*0.008
	pitch=clampf(pitch+delta.y*0.006,-1.35,1.35)
	update_camera()

func pull_target() -> String:
	if hair_pull.held: return "hair"
	if tie.grab_row>=0: return "tie"
	if pull.held: return "suit"
	return ""

func owns_remote(_tool: String) -> bool:
	return false

func begin_hold(tool: String, cam: Camera3D, p: Vector2) -> void:
	if tool == "pull":
		if not tie.grab(cam,p):
			if hair_pull.press(cam,p):
				var fabric:Dictionary=suit.impact(cam,p)
				if not fabric.is_empty() and cam.global_position.distance_to(fabric.world)+0.016<hair_pull.hit_distance:
					hair_pull.release()
					pull.press(cam,p,fabric)
			else:
				pull.press(cam,p)
	elif tool == "water":
		water.press(cam,p)
	elif tool == "press":
		pressure.press(cam,p)

func release_hold(tool: String) -> void:
	if tool == "pull":
		if pull.held: pull.release()
		hair_pull.release()
		tie.grab_row=-1
	elif tool == "water":
		water.held=false
	elif tool == "press":
		pressure.release()

func move_pull(cam: Camera3D, p: Vector2) -> void:
	if hair_pull.held: hair_pull.move(p)
	elif tie.grab_row>=0: tie.drag_grab(cam,p)
	elif pull.held:
		pull.move(p)
		if not pull.held: _damage_changed()

func begin_press(p:Vector2) -> void:
	if turntable.begin_pointer(p): return
	if camera_mode:
		orbiting=true
	elif tool_id in [3,4,5]:
		var tool: String = TOOLS[tool_id]
		if not owns_remote(tool): begin_hold(tool, camera, p)
	else:
		dragging=true
		_drag_started = Time.get_ticks_msec()
		if tool_id == 0: suit.begin_pick(p,camera)
		_next_cut = _drag_started + (TEAR_INTERVAL_MS if tool_id == 0 else CUT_INTERVAL_MS)
		_slow_cut = false
		_slow_hit = false
		_stroke_budget = {}
		_preview_at = 0
		_preview_tip = Vector2.INF
	start=p
	tip=p

func release_press() -> void:
	turntable.end_pointer()
	orbiting=false
	for tool in ["pull", "water", "press"]:
		if not owns_remote(tool): release_hold(tool)

func move_press(p:Vector2, elapsed_ms := -1) -> void:
	if turntable.drag_pointer(p):
		set_turn(turntable.rotation_degrees.y)
	elif orbiting: orbit(p-tip)
	elif pressure.held and not owns_remote("press"): pressure.move(camera,p)
	elif not owns_remote("pull") and not pull_target().is_empty(): move_pull(camera,p)
	elif dragging and tool_id in [0,1]:
		var now := Time.get_ticks_msec()
		var age := elapsed_ms if elapsed_ms >= 0 else now-_drag_started
		var size := get_viewport().get_visible_rect().size
		var travel := start.distance_to(p)/minf(size.x,size.y)
		var slow_age := 32 if tool_id == 0 else 120
		var min_travel := 0.008 if tool_id == 0 else 0.015
		if not _slow_cut and age >= slow_age and travel >= min_travel and travel*1000.0 < age and (tool_id != 0 or start.distance_to(p) >= 3.0):
			_slow_cut = true
			_stroke_budget = {"lanes":{}, "counts":{}, "faces":0}
			if tool_id == 0:
				# Commit the first deliberate movement immediately, then resume 10 Hz.
				tip = p
				_slow_segment(false)
				_next_cut = now + TEAR_INTERVAL_MS
		if tool_id == 0 and now >= _preview_at and _preview_tip.distance_to(p) >= 3.0:
			last_preview = suit.preview(camera,start,p,_slow_cut)
			_preview_at = now + 33
			_preview_tip = p
	tip=p
	hud.queue_redraw()

# Keep the same view for on/off comparisons. Never override a manual pan or zoom.
func _frame_walk(walking: bool) -> void:
	if walking == _walk_framed: return
	if walking and not walk_secondary_enabled: return
	var expected := 1.355 if walking else 0.96
	_walk_framed = false
	if fly or not is_equal_approx(span, 0.96) or not is_equal_approx(height, expected): return
	if not is_zero_approx(yaw) or not is_zero_approx(pitch): return
	_walk_framed = walking
	height = 0.96 if walking else 1.355
	update_camera()

func pose(dt:=0.0) -> void:
	if dt == 0.0: _frame_walk(role != "shogun" and idle.clip_index == Idle.WALK)
	if role == "shogun":
		var steps_s := maxi(1, roundi(dt / PhysicsProfile.FRAME_DT))
		for i in steps_s:
			var step_dt := 0.0 if dt == 0.0 else dt / steps_s
			var anim_dt := step_dt * playback_rate
			elapsed += anim_dt
			_wind_time += step_dt
			if not actor.step_sim(anim_dt, actor.compute_wind(_wind_time), dt == 0.0,step_dt):
				push_error("Shogun EzCloth simulation failed")
		hair_pull.advance(dt)
		hair_cut.advance(dt,dt*playback_rate)
		return
	_step_chest(dt, true)
	if walk_secondary_enabled:
		if idle.clip_index == Idle.WALK and dt > 0.0:
			landing.advance(actor, suit, dt)
		else:
			landing.reset(suit)
	var head_world: Transform3D = actor.rig.global_transform * actor.rig.get_bone_global_pose(actor.hair.head_bone)
	actor.hair.tick(head_world,PhysicsProfile.FRAME_DT)
	hair_pull.advance(dt)
	tie.wind=actor.hair.last_wind_vec
	hair_cut.advance(dt,dt*playback_rate)

func _upload_surface_pose() -> void:
	var start := Time.get_ticks_usec()
	dynamics.update_render_surface(suit)
	dynamics.last_step_us += Time.get_ticks_usec() - start

func _request_surface_pose() -> void:
	_upload_surface_pose()

func _step_chest(dt: float, animate: bool) -> void:
	if dynamics.contacts.revision != sim_graphs.revision and not dynamics.contacts.bind(self):
		push_error("Invalid shared collider selection")
	if dynamics.wind_enabled:
		var wind_world: Vector3 = actor.hair.last_wind_vec
		dynamics.bone_solver.set_wind(wind_world)
		for patch in dynamics.patches: patch.solver.set_wind(wind_world)
	var steps:=maxi(1,roundi(dt/Dynamics.DT))
	for i in steps:
		dynamics.restore()
		if animate:
			elapsed += dt * playback_rate / steps
			idle.sample(elapsed)
		if dt > 0.0 and chest_profile.status == "running":
			chest_profile.compare(i)
		if dt > 0.0: dynamics.set_contact(pressure, pull)
		if not dynamics.step(dt==0.0):
			push_error("EzCloth dynamics failed")
		else:
			if dynamics.direct_surface and i == steps-1:
				_request_surface_pose()
			if dt > 0.0: chest_profile.live.record(dynamics)
	if dt > 0.0:
		chest_profile.end_frame()
		if hud.visible and Engine.get_physics_frames() % 12 == 0:
			hud.queue_redraw()
	var head_world: Transform3D = actor.rig.global_transform * actor.rig.get_bone_global_pose(actor.hair.head_bone)
	if not actor.hair.ten.update_body(actor.rig, head_world, dynamics.arm_poses):
		push_error("EzCloth hair body poses failed")
	if not dynamics.contacts.sets.is_empty(): dynamics.contacts.update_body(dynamics,actor.hair)
	_refresh_debug()

func _physics_process(dt: float) -> void:
	if not actor or (role != "shogun" and not actor.hair): return
	if fly and not fly_keys.is_empty():
		var move:=Vector3(float(fly_keys.has("D"))-float(fly_keys.has("A")),
			float(fly_keys.has("E"))-float(fly_keys.has("Q")),float(fly_keys.has("S"))-float(fly_keys.has("W")))
		translate_camera(move.normalized()*dt*1.2)
	if dragging and _slow_cut:
		_slow_tick(Time.get_ticks_msec())
	# Repairs share clip time. Turntable motion and cloth keep the global step at 0×.
	_simulation_tick(dt)
	if view_mode != 0 or constraint_mode != 0:
		cloth_view.refresh(actor, tie, view_mode, role == "shogun", dynamics, constraint_mode, hair_cut)

func _simulation_tick(dt: float) -> void:
	var old_count:int=suit.count+tie.count
	water.advance(dt,paused)
	pressure.advance(dt)
	if pull.active or pull.held: pull.advance(dt)
	# A suit stroke uses one posed picking mesh. Only a live EzCloth
	# cut needs motion between segments.
	if not paused and (not dragging or (_slow_cut and tool_id == 1)):
		if not pull.held and not pressure.held:
			if not turntable.pointer_claimed and not water.held and not hair_pull.held and tie.grab_row < 0:
				if spin != 0.0: set_turn(turntable.rotation_degrees.y + spin * dt)
			water.advance_hair(dt)
			pose(dt)
			water.pose_hair()
			tie.advance(dt,dt*playback_rate)
		elif dynamics:
			# Keep the picked pose stable while its local contact is simulated.
			_step_chest(dt, false)
		suit.advance(dt*playback_rate)
	if old_count!=suit.count+tie.count: _damage_changed()
	feedback_time -= dt
	if feedback_time >= -dt or dragging: hud.queue_redraw()

func cancel() -> void:
	fly_keys.clear()
	release_press()
	dragging = false
	_slow_cut = false
	last_preview = false
	suit.cancel_preview()
	hud.queue_redraw()

func reset() -> void:
	cancel()
	pull.reset()
	hair_pull.reset()
	water.reset()
	pressure.reset()
	suit.reset()
	hair_cut.reset()
	if role == "shogun":
		actor.reset_sim()
	else:
		pose()
		tie.reset()
	notice("Restored")

func notice(message: String) -> void:
	feedback = message
	feedback_time = 1.8
	hud.queue_redraw()

func _unhandled_input(event: InputEvent) -> void:
	if fly and event is InputEventKey and event.keycode in [KEY_W,KEY_A,KEY_S,KEY_D,KEY_Q,KEY_E]:
		var key:=OS.get_keycode_string(event.keycode)
		if event.pressed: fly_keys[key]=true
		else: fly_keys.erase(key)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1: request_actor("eve")
			KEY_2: request_actor("tachy")
			KEY_3: request_actor("shogun")
			KEY_M: gizmo("motion")
			KEY_K: gizmo("collider")
			KEY_F: choose_tool(0)
			KEY_P: choose_tool(3)
			KEY_W: choose_tool(4)
			KEY_B: choose_tool(5)
			KEY_C:
				cancel()
				camera_mode=true
			KEY_HOME: gizmo("home")
			KEY_G: framing(true)
			KEY_H: choose_tool(1)
			KEY_T: choose_tool(1)
			KEY_V:
				if tool_id==1: toggle_fringe()
				else: waist_view()
			KEY_R: reset()
			KEY_SPACE: paused = not paused
			KEY_ESCAPE: cancel()
		hud.queue_redraw()
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				if hud.visible and event.double_click and hud.double_click(event.position): return
				if hud.visible and hud.click(event.position): return
				begin_press(event.position)
			else:
				if hud.sliding>=0: hud.end_slide(event.position)
				if pull.held and not owns_remote("pull"): pull.move(event.position)
				release_press()
			if not event.pressed and dragging:
				dragging = false
				tip = event.position
				var ok := finish_stroke()
				if ok:
					if tool_id == 0:
						notice("Armor scratched & dented" if suit.last_hit_armor else "Fabric torn")
					else:
						notice("Cut")
				else:
					notice("Drag across fabric or armor" if tool_id == 0 else "Cross a live cloth, tie, or hair strand")
			hud.queue_redraw()
		elif event.pressed and not dragging and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			var direction:=1.0 if event.button_index==MOUSE_BUTTON_WHEEL_UP else -1.0
			if hud.visible and hud.wheel(event.position,direction): return
			if fly:
				translate_camera(Vector3.FORWARD*direction*0.09)
				return
			if event.button_index == MOUSE_BUTTON_WHEEL_UP: span = maxf(0.16,span*0.9)
			if event.button_index == MOUSE_BUTTON_WHEEL_DOWN: span = minf(2.6,span/0.9)
			update_camera()
	if event is InputEventMouseMotion:
		if hud.sliding>=0:
			if event.button_mask & MOUSE_BUTTON_MASK_LEFT: hud.slide(event.position)
			else: hud.sliding=-1
		elif dragging or orbiting or turntable.pointer_claimed or not pull_target().is_empty() or water.held or pressure.held:
			if not event.button_mask & MOUSE_BUTTON_MASK_LEFT: cancel()
			else: move_press(event.position)
		elif event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			turn_drag(event.relative / Vector2(get_viewport().size))

func turn_drag(delta: Vector2, zoom := 1.0) -> void:
	set_turn(turntable.rotation_degrees.y + delta.x * 360.0)
	height = clampf(height + delta.y * camera.size, 0.12, 1.87)
	span = clampf(span * zoom, 0.16, 2.6)
	update_camera()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and suit:
		hud.sliding=-1
		cancel()
