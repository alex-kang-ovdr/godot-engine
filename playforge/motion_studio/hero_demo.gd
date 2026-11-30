extends Node3D
## Standalone 85-bone Hero Demo & Authoring Process Replay Scene inside Motion Studio.
## Runs 100% independently of animation_studio: combines real 85-bone textured GLB Hero,
## test terrain (LevelGround/Steps/Slope), 9-step deterministic Authoring Process Replay
## (c000..c008 forward & rewind), and live MotionRuntime (PoseGraph + Quintic Inertialization
## + Masked Layer + Two-Bone IK + Behaviour Events + Pelvis PD + 300f Rewind + 200-agent Benchmark).

const HeroDemoBuilder = preload("res://samples/hero/hero_demo_builder.gd")
const MotionRuntime = preload("res://addons/playforge_motion/runtime/motion_runtime.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const IO = preload("res://addons/playforge_motion/io/motion_io.gd")

var session_data: Dictionary = {}
var entries: Array = []
var steps_meta: Array = []
var runtime: MotionRuntime = null

var mode: String = "authoring" # "authoring" | "runtime"
var authoring_playing: bool = true
var authoring_time: float = 0.0
var step_duration: float = 1.4
var current_step_index: int = 0

var runtime_playing: bool = true
var runtime_auto_255: bool = true
var runtime_tick: int = 0
var runtime_speed: float = 1.8

var _hero_root: Node3D = null
var _skeleton: Skeleton3D = null
var _skin_nodes: Array[MeshInstance3D] = []
var _wireframe_mi: MeshInstance3D = null
var _terrain_root: Node3D = null
var _camera: Camera3D = null
var _cam_yaw: float = 0.42
var _cam_dist: float = 3.8

var _hud_title: Label = null
var _hud_step: Label = null
var _hud_detail: Label = null
var _step_slider: HSlider = null
var _rewind_slider: HSlider = null
var _mode_btn: Button = null
var _play_btn: Button = null
var _syncing_ui: bool = false


static func hero_255_speed_profile(tick: int) -> float:
	if tick < 35:
		return 0.0
	if tick < 100:
		return 1.8
	if tick < 175:
		return 4.5
	if tick < 215:
		return 1.8
	return 0.0


func _ready() -> void:
	_build_environment_and_terrain()
	var built := HeroDemoBuilder.build_hero_authoring_session()
	if not built.get("ok", false):
		push_error("Hero demo build failed: " + str(built))
		return
	session_data = built.session
	entries = session_data.get("commits", [])
	steps_meta = built.get("steps_meta", [])

	_hero_root = Node3D.new()
	_hero_root.name = "HeroRoot"
	add_child(_hero_root)

	var final_doc: Dictionary = built.document
	var skel_dict: Dictionary = final_doc.animationLibrary.skeletons[HeroDemoBuilder.HERO_RIG_ID]
	_skeleton = MotionRuntime._build_skeleton3d(skel_dict)
	_skeleton.name = "HeroSkeleton85"
	_hero_root.add_child(_skeleton)

	var skin_res := HeroDemoBuilder.load_hero_skin_on_skeleton(_skeleton)
	if skin_res.get("ok", false):
		for n in skin_res.get("nodes", []):
			if n is MeshInstance3D:
				_skin_nodes.append(n)

	_wireframe_mi = MeshInstance3D.new()
	_wireframe_mi.name = "HeroWireframe"
	var wire_mat := StandardMaterial3D.new()
	wire_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	wire_mat.albedo_color = Color("7ad7be")
	wire_mat.no_depth_test = true
	_wireframe_mi.material_override = wire_mat
	_hero_root.add_child(_wireframe_mi)

	runtime = MotionRuntime.new()
	runtime.compile_document(final_doc, {"skeleton": _skeleton, "rewind_capacity": 300})

	_build_hud()
	apply_authoring_step(0)


func _build_environment_and_terrain() -> void:
	var env_node := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("16262f")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("b7cad1")
	env.ambient_light_energy = 0.75
	env_node.environment = env
	add_child(env_node)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-42, -32, 0)
	light.light_energy = 1.4
	light.shadow_enabled = true
	add_child(light)

	_camera = Camera3D.new()
	_camera.fov = 45.0
	_camera.current = true
	add_child(_camera)
	_update_camera()

	_terrain_root = Node3D.new()
	_terrain_root.name = "HeroTestTerrain"
	add_child(_terrain_root)

	var ground := MeshInstance3D.new()
	var gm := PlaneMesh.new()
	gm.size = Vector2(40, 40)
	ground.mesh = gm
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color("243740")
	gmat.roughness = 0.92
	ground.material_override = gmat
	_terrain_root.add_child(ground)

	# Hero test course: FirstStep (+0.16m), SecondStep (+0.32m), Slope (-10 deg)
	var step_mat := StandardMaterial3D.new()
	step_mat.albedo_color = Color("3a535e")
	for spec in [
		{"name": "FirstStep", "size": Vector3(2.8, 0.16, 1.4), "pos": Vector3(0.0, 0.08, -2.2), "rot_x": 0.0},
		{"name": "SecondStep", "size": Vector3(2.8, 0.32, 1.6), "pos": Vector3(0.0, 0.16, -3.7), "rot_x": 0.0},
		{"name": "Slope10Deg", "size": Vector3(2.8, 0.18, 3.2), "pos": Vector3(0.0, 0.20, -6.0), "rot_x": deg_to_rad(-10.0)},
	]:
		var mi := MeshInstance3D.new()
		mi.name = str(spec.name)
		var bm := BoxMesh.new()
		bm.size = spec.size
		mi.mesh = bm
		mi.material_override = step_mat
		mi.position = spec.pos
		mi.rotation.x = float(spec.rot_x)
		_terrain_root.add_child(mi)


func _build_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var panel := PanelContainer.new()
	panel.position = Vector2(14, 58)
	panel.custom_minimum_size = Vector2(560, 0)
	canvas.add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)

	_hud_title = Label.new()
	_hud_title.text = "PLAYFORGE MOTION STUDIO · HERO 85본 데모 & 제작과정 다시 보기"
	box.add_child(_hud_title)

	_hud_step = Label.new()
	box.add_child(_hud_step)

	_hud_detail = Label.new()
	_hud_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_hud_detail)

	var top_btns := HBoxContainer.new()
	box.add_child(top_btns)
	_mode_btn = Button.new()
	_mode_btn.text = "모드 전환 → 실시간 Animation Runtime"
	_mode_btn.pressed.connect(toggle_mode)
	top_btns.add_child(_mode_btn)
	_play_btn = Button.new()
	_play_btn.text = "Pause"
	_play_btn.pressed.connect(func():
		if mode == "authoring": authoring_playing = not authoring_playing
		else: runtime_playing = not runtime_playing
		_play_btn.text = "Pause" if (authoring_playing if mode == "authoring" else runtime_playing) else "Play")
	top_btns.add_child(_play_btn)
	var prev_btn := Button.new()
	prev_btn.text = "‹ 이전 단계"
	prev_btn.pressed.connect(func(): set_authoring_step(current_step_index - 1))
	top_btns.add_child(prev_btn)
	var next_btn := Button.new()
	next_btn.text = "다음 단계 ›"
	next_btn.pressed.connect(func(): set_authoring_step(current_step_index + 1))
	top_btns.add_child(next_btn)

	_step_slider = HSlider.new()
	_step_slider.min_value = 0
	_step_slider.max_value = maxi(0, entries.size() - 1)
	_step_slider.step = 1
	_step_slider.value_changed.connect(func(v: float):
		if not _syncing_ui:
			authoring_playing = false
			set_authoring_step(int(v)))
	box.add_child(_step_slider)

	var rt_btns := HBoxContainer.new()
	box.add_child(rt_btns)
	for pair in [["Idle", 0.0], ["Walk", 1.8], ["Run", 4.5]]:
		var b := Button.new()
		b.text = str(pair[0])
		var spd: float = float(pair[1])
		b.pressed.connect(func():
			set_mode("runtime")
			runtime_auto_255 = false
			runtime_speed = spd)
		rt_btns.add_child(b)
	var auto_btn := Button.new()
	auto_btn.text = "255틱 자동 시퀀스"
	auto_btn.pressed.connect(func():
		set_mode("runtime")
		runtime_auto_255 = true
		runtime_tick = 0)
	rt_btns.add_child(auto_btn)
	var bench_btn := Button.new()
	bench_btn.text = "200체 85본 벤치"
	bench_btn.pressed.connect(func():
		if runtime != null and runtime.is_compiled():
			var res := runtime.run_crowd_benchmark("clip:hero_run", 200, 8, true)
			_hud_detail.text = "200체 × 85본 (17,000본/틱) · %s · p50=%.3fms · 메모리 %.1f%% 절감" % [
				str(res.get("backend", "")), float(res.get("p50_main_total_ms", 0.0)), float(res.get("memory_saving_pct", 0.0))])
	rt_btns.add_child(bench_btn)

	_rewind_slider = HSlider.new()
	_rewind_slider.min_value = 0
	_rewind_slider.max_value = 0
	_rewind_slider.step = 1
	_rewind_slider.editable = false
	_rewind_slider.value_changed.connect(func(v: float):
		if not _syncing_ui and runtime != null and runtime.is_compiled():
			runtime_playing = false
			var rw := runtime.rewind_to_frame(int(v))
			if rw.get("ok", false):
				_update_wireframe(rw.skeleton, rw.world)
				_hud_detail.text = "REWIND Frame #%d · state=%s" % [int(v), str(rw.meta.get("state", ""))])
	box.add_child(_rewind_slider)


func toggle_mode() -> void:
	set_mode("runtime" if mode == "authoring" else "authoring")


func set_mode(next_mode: String) -> void:
	mode = next_mode
	if _mode_btn != null:
		_mode_btn.text = "모드 전환 → 제작과정 다시 보기" if mode == "runtime" else "모드 전환 → 실시간 Animation Runtime"
	if mode == "runtime":
		for n in _skin_nodes:
			n.visible = true
		if is_instance_valid(_terrain_root):
			_terrain_root.visible = true
		if is_instance_valid(_wireframe_mi):
			_wireframe_mi.visible = false
	else:
		apply_authoring_step(current_step_index)


func set_authoring_step(index: int) -> void:
	if entries.is_empty():
		return
	var clamped := clampi(index, 0, entries.size() - 1)
	authoring_time = float(clamped) * step_duration
	apply_authoring_step(clamped)


func apply_authoring_step(index: int) -> Dictionary:
	if entries.is_empty():
		return {}
	current_step_index = clampi(index, 0, entries.size() - 1)
	var commit: Dictionary = entries[current_step_index]
	var snap_doc: Dictionary = commit.get("snapshot", {})
	var meta: Dictionary = steps_meta[current_step_index] if current_step_index < steps_meta.size() else {}

	# Progressive visual assembly during Authoring Replay:
	# step 0: wireframe + skin preview, step >= 1: full skin + terrain
	var show_skin := current_step_index >= 1
	var show_wire := current_step_index <= 1 or current_step_index == 7
	var show_terrain := current_step_index >= 2
	for n in _skin_nodes:
		n.visible = show_skin
	if is_instance_valid(_wireframe_mi):
		_wireframe_mi.visible = show_wire
	if is_instance_valid(_terrain_root):
		_terrain_root.visible = show_terrain

	var sample_t := 0.25 + float(current_step_index) * 0.08
	var eval := Graph.evaluate(snap_doc, sample_t)
	if eval.get("ok", false):
		_apply_world_to_skeleton(eval.skeleton, eval.world)
		if show_wire:
			_update_wireframe(eval.skeleton, eval.world)

	_syncing_ui = true
	if _step_slider != null:
		_step_slider.value = current_step_index
	_syncing_ui = false

	if _hud_step != null:
		_hud_step.text = "[제작과정 %d/%d] %s  (%s · %s · 변경 %d건)" % [
			current_step_index + 1, entries.size(),
			str(commit.get("label", "")),
			str(commit.get("id", "")),
			str(meta.get("role", commit.get("source", "user"))),
			(commit.get("changes", []) as Array).size(),
		]
	if _hud_detail != null:
		var ik_tag := " · FootIK Active" if eval.get("ok", false) and not eval.get("ik", {}).is_empty() else ""
		_hud_detail.text = "%s\n클립 %d개 · 본 %d개 · Speed=%.1f%s" % [
			str(meta.get("summary", "")),
			(snap_doc.get("animationLibrary", {}).get("clips", {}) as Dictionary).size(),
			_skeleton.get_bone_count(),
			float(snap_doc.get("defaultParameters", {}).get("speed", 0.0)),
			ik_tag,
		]
	return {"ok": eval.get("ok", false), "step": current_step_index, "commit_id": str(commit.get("id", ""))}


func step_runtime_tick(delta: float = 1.0 / 60.0) -> Dictionary:
	if runtime == null or not runtime.is_compiled():
		return {}
	if runtime_auto_255:
		runtime_speed = hero_255_speed_profile(runtime_tick)
		runtime_tick = (runtime_tick + 1) % 255
	var s := runtime.step(delta, {"speed": runtime_speed}, true)
	if s.get("ok", false):
		_syncing_ui = true
		if _rewind_slider != null:
			var rwc: int = int(s.get("rewind_frames", 0))
			_rewind_slider.editable = rwc > 1
			_rewind_slider.max_value = maxi(0, rwc - 1)
			_rewind_slider.value = maxi(0, rwc - 1)
		_syncing_ui = false
		if _hud_step != null:
			_hud_step.text = "[실시간 Animation Runtime] State=%s%s · Speed=%.1f · Tick=%d/255" % [
				str(s.get("state", "")),
				" (Inertial %.0f%%)" % (float(s.get("inertial_progress", 1.0)) * 100.0) if bool(s.get("inertial_active", false)) else "",
				runtime_speed, runtime_tick,
			]
		if _hud_detail != null:
			var ev_ids: Array = s.get("events", {}).get("active_ids", [])
			var pd: Dictionary = s.get("physics_drive", {})
			_hud_detail.text = "Clips=%d · IK=%d · Events[%df]=%s · Pelvis PD=%.1f°/%.1fNm · Rewind=%df" % [
				int(s.get("total_clips_evaluated", 1)),
				(s.get("ik", {}) as Dictionary).size(),
				int(s.get("event_frame", 0)),
				", ".join(ev_ids),
				float(pd.get("angle_deg", 0.0)),
				float(pd.get("torque", 0.0)),
				int(s.get("rewind_frames", 0)),
			]
	return s


func _process(delta: float) -> void:
	_cam_yaw += delta * 0.12
	_update_camera()
	if mode == "authoring":
		if authoring_playing and not entries.is_empty():
			var total := float(entries.size()) * step_duration
			authoring_time = fmod(authoring_time + delta, total)
			var idx := clampi(int(floor(authoring_time / step_duration)), 0, entries.size() - 1)
			if idx != current_step_index:
				apply_authoring_step(idx)
	elif runtime_playing:
		step_runtime_tick(delta)


func _update_camera() -> void:
	if not is_instance_valid(_camera):
		return
	var focus := Vector3(0.0, 1.0, 0.0)
	_camera.position = focus + Vector3(sin(_cam_yaw) * _cam_dist, 1.1, cos(_cam_yaw) * _cam_dist)
	_camera.look_at(focus, Vector3.UP)


func _apply_world_to_skeleton(skeleton_dict: Dictionary, world: Dictionary) -> void:
	if not is_instance_valid(_skeleton):
		return
	for bone in skeleton_dict.get("bones", []):
		var bid := str(bone.id)
		var idx := _skeleton.find_bone(bid)
		if idx < 0 or not world.has(bid):
			continue
		var w_cur: Transform3D = world[bid]
		var pid = bone.get("parentId")
		var local_xf := w_cur
		if pid != null and world.has(str(pid)):
			local_xf = (world[str(pid)] as Transform3D).affine_inverse() * w_cur
		_skeleton.set_bone_pose_position(idx, local_xf.origin)
		_skeleton.set_bone_pose_rotation(idx, local_xf.basis.orthonormalized().get_rotation_quaternion().normalized())
		_skeleton.set_bone_pose_scale(idx, local_xf.basis.get_scale())


func _update_wireframe(skeleton_dict: Dictionary, world: Dictionary) -> void:
	if not is_instance_valid(_wireframe_mi):
		return
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for bone in skeleton_dict.get("bones", []):
		var bid := str(bone.id)
		var pid = bone.get("parentId")
		if pid == null or not world.has(bid) or not world.has(str(pid)):
			continue
		im.surface_add_vertex((world[str(pid)] as Transform3D).origin)
		im.surface_add_vertex((world[bid] as Transform3D).origin)
	im.surface_end()
	_wireframe_mi.mesh = im


func _exit_tree() -> void:
	if runtime != null:
		runtime.dispose()
		runtime = null
	HeroDemoBuilder.clear_caches()
