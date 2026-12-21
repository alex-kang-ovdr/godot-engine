extends "replay.gd"

# Reuse camera/skin/material drawing only. No precomputed cloth frame is
# loaded in this mode. Each animation sample advances the GDExtension once.
const Live = preload("live_solver.gd")
const WebSkin = preload("web_skin.gd")
const PanelDebug = preload("shogun_debug.gd")
const Asset = preload("web_asset.gd")
var lengths := [240,240,180]
const TICK := 1.0/60.0
const INPUT_DIR := "user://ezcloth-input"
var solver := Live.new()
var manifest := {}
var clip_id := 0
var seek_to := -1
var last_sample := {}
var pending_draw := false
var credit := 0.0
var solve_total := 0.0
var solve_steps := 0
var mean_us := -1.0
var step_count := 0
var error_text := ""
var sample_hashes: Array[int] = []
var skinned: WebSkin
var show_bones := false
var show_colliders := false
var show_stiff_map := false
var tuning_defaults := {}
var panel_debug: PanelDebug
var map_total := 0.0
var mean_map_us := -1.0
var looping := true
var auto_cycle := false

func _orbit() -> void:
	var follow := clampf(1.0 - (distance - 1.0) * 0.22, 0.35, 0.88)
	var center := Vector3(0, height + solver.jump_y * follow, 0)
	camera.position = center + Vector3(sin(yaw)*cos(pitch), sin(pitch), cos(yaw)*cos(pitch))*distance
	camera.look_at(center)

func bind_model(data: Dictionary) -> void:
	if solver.armor:
		solver.armor.bind_hair(data)
	super.bind_model(data)
	panel_debug = null
	tuning_defaults.clear()
	if solver.model is Live.Paragon:
		var defaults: Dictionary = solver.model.default_settings
		tuning_defaults = {"stiffness":defaults.standardStiffness, "stretch_stiffness":defaults.stretchStiffness,
			"bend_stiffness":defaults.bendStiffness, "damping":defaults.damping, "particle_friction":defaults.particleFriction,
			"gravity_scale":1.0, "travel_scale":1.0, "local_range_scale":1.0, "radius_scale":1.0, "wind_scale":1.0, "enabled":true,
			"enable_standard":true, "enable_stretch":true, "enable_bend":true, "enable_local_range":true}
		panel_debug = PanelDebug.new()
		panel_debug.bind(rig)
	skinned = null
	if solver.bone_count > 0 and dynamic.size() == 1:
		skinned = WebSkin.new()
		skinned.bind(rig, solver, dynamic[0].arrays)

func draw_sample(sample: Dictionary) -> void:
	if skinned:
		var node: MeshInstance3D = dynamic[0].node
		if solver.bone_mode:
			if node.mesh != skinned.mesh:
				node.mesh = skinned.mesh
				node.skin = skinned.skin
				node.skeleton = NodePath("..")
				node.custom_aabb = AABB(Vector3(-3,-2,-3),Vector3(6,6,6))
			skinned.apply(rig, sample.skin, show_bones)
		elif node.mesh == skinned.mesh:
			node.skin = null
			node.skeleton = NodePath()
		if not solver.bone_mode:
			skinned.overlay.visible = show_bones
			if show_bones:
				# Draw the projected joints independently of the chosen render mapping.
				var projected := {"sim":sample.sim}
				solver.bone_mode = true
				solver.map_sample(projected)
				solver.bone_mode = false
				skinned.apply(rig, projected.skin, true)
	super.draw_sample(sample)
	if panel_debug:
		panel_debug.draw(solver.model.active_shapes, solver.armor.panels if solver.armor else [], show_colliders,
				show_bones, wire.visible, sample.sim, solver.model.sim_alpha, show_stiff_map)

func _inputs(id: String, token: int) -> bool:
	if manifest.is_empty():
		var raw := await Asset.fetch(self, "/live/manifest.json?v=paragon2")
		var parsed: Variant = JSON.parse_string(raw.get_string_from_utf8())
		if not parsed is Dictionary:
			return false
		manifest = parsed
	if not manifest.has(id) or DirAccess.make_dir_recursive_absolute(INPUT_DIR) != OK:
		return false
	# The desktop loaders take paths. Stage only skeleton/rig/animation input
	# into Godot's virtual filesystem, never the solved frame archive.
	var urls := {}
	for name in manifest[id]:
		if name != name.get_file() or not name.begins_with(id + "."):
			return false
		urls[name] = "/live/" + name
	var inputs := await Asset.fetch_all(self, urls)
	if token != generation or inputs.is_empty():
		return false
	for name in inputs:
		var file := FileAccess.open(INPUT_DIR.path_join(name),FileAccess.WRITE)
		if not file or not file.store_buffer(inputs[name]):
			return false
		file.close()
	var ok := solver.configure(id, INPUT_DIR)
	for name in inputs:
		DirAccess.remove_absolute(INPUT_DIR.path_join(name))
	return ok

func select_clip(id: String, clip: int) -> void:
	if id not in IDS or clip < 0 or clip >= lengths.size():
		return
	generation += 1
	var token := generation
	status = "loading"
	rig.visible = false
	last_sample.clear()
	shown = -1
	seek_to = -1
	wire.mesh = null
	if model != id:
		if not ClassDB.class_exists("EzClothTen") or not ClassDB.class_exists("EzClothPhaseP"):
			_fail("EzCloth WebAssembly 모듈을 불러오지 못했습니다.")
			return
		var header := await _fetch(id)
		if token != generation:
			return
		if not header.has("sections"):
			_fail("표시 메시를 불러오지 못했습니다.")
			return
		# A concurrent switch must not reuse the preceding rig with this new solver.
		model = ""
		var ok := await _inputs(id, token)
		if token != generation:
			return
		if not ok:
			model = ""
			_fail("솔버 입력을 준비하지 못했습니다.")
			return
		ok = await prepare_model(id, header)
		if token != generation:
			return
		if not ok:
			model = ""
			_fail("파라곤 재질을 불러오지 못했습니다.")
			return
		_reset_camera()
		if solver.cape != null and solver.bone_mode:
			yaw = PI + 0.25
			_orbit()
	lengths = Live.lengths(solver.model)
	clip_id = clip
	credit = 0
	step_count = 0
	error_text = ""
	rig.visible = true
	status = "playing"
	_restart(0)

func _fail(message: String) -> void:
	status = "error"
	error_text = message
	push_error(message)

func _restart(target: int) -> void:
	credit = 0
	sample_hashes.clear()
	_reset_stats()
	shown = -1
	seek_to = clampi(target,0,lengths[clip_id]-1)

func _reset_stats() -> void:
	solve_steps = 0
	solve_total = 0
	mean_us = -1
	map_total = 0
	mean_map_us = -1

func _advance(index: int) -> bool:
	last_sample = solver.step(clip_id,index,index == 0)
	if last_sample.is_empty():
		_fail("물리 계산에 실패했습니다.")
		return false
	var target_y := Turntable.TOP_Y + solver.jump_y
	rig.position.y = target_y
	wire.position.y = target_y
	_orbit()
	shown = index
	pending_draw = true
	if index > 0:
		step_count += 1
		solve_total += last_sample.us
		map_total += last_sample.get("map_us", 0.0)
		solve_steps += 1
		# Web timer precision can exceed a single step. Average over a
		# block of solver calls, excluding rendering and animation work.
		if solve_steps == 30:
			mean_us = solve_total / solve_steps
			mean_map_us = map_total / solve_steps
			map_total = 0
			solve_total = 0
			solve_steps = 0
	return true

func command(cmd: Dictionary) -> void:
	match cmd.get("type"):
		"set_turntable":
			if bool(cmd.get("reset", false)):
				turntable.rotation_degrees.y = 0.0
			if cmd.has("yaw"):
				turntable.rotation_degrees.y = clampf(float(cmd.yaw), -180.0, 180.0)
		"set_camera":
			match str(cmd.get("preset", "")):
				"face":
					yaw = deg_to_rad(12.0); pitch = deg_to_rad(4.0); distance = 1.08; height = 1.50
				"upper":
					yaw = deg_to_rad(14.0); pitch = deg_to_rad(7.0); distance = 2.05; height = 1.24
				"full":
					yaw = deg_to_rad(16.0); pitch = deg_to_rad(9.0); distance = 3.55; height = 0.94
				"side":
					yaw = deg_to_rad(84.0); pitch = deg_to_rad(7.0); distance = 2.65; height = 1.08
				"back":
					yaw = deg_to_rad(176.0); pitch = deg_to_rad(10.0); distance = 2.55; height = 1.16
			if cmd.has("yaw"):
				yaw = deg_to_rad(float(cmd.yaw))
			if cmd.has("pitch"):
				pitch = clampf(deg_to_rad(float(cmd.pitch)), -1.35, 1.35)
			if cmd.has("zoom_factor"):
				distance = clampf(distance * float(cmd.zoom_factor), 0.35, 7.5)
			if cmd.has("dist"):
				distance = clampf(float(cmd.dist), 0.35, 7.5)
			if cmd.has("orbit_dx"):
				yaw -= float(cmd.orbit_dx) * 0.008
			if cmd.has("orbit_dy"):
				pitch = clampf(pitch + float(cmd.orbit_dy) * 0.006, -1.35, 1.35)
			if cmd.has("pan_dy"):
				height = clampf(height + float(cmd.pan_dy) * distance * 0.001, -0.4, 2.5)
			if cmd.has("target_y"):
				height = clampf(float(cmd.target_y), -0.4, 2.5)
			_orbit()
		"set_playback":
			if cmd.has("playing"):
				playing = bool(cmd.playing)
			if cmd.has("speed"):
				speed = clampf(float(cmd.speed), 0.05, 2.0)
			if cmd.has("loop"):
				looping = bool(cmd.loop)
			if cmd.has("auto_cycle"):
				auto_cycle = bool(cmd.auto_cycle)
			if cmd.has("seek") and not lengths.is_empty():
				playing = false
				_restart(roundi(clampf(float(cmd.seek), 0.0, 1.0) * (lengths[clip_id] - 1)))
			if cmd.has("step_frames") and not lengths.is_empty():
				playing = false
				var base := seek_to if seek_to >= 0 else maxi(shown, 0)
				_restart(clampi(base + int(cmd.step_frames), 0, lengths[clip_id] - 1))
		"trigger_jump":
			solver.trigger_jump(float(cmd.get("velocity", 4.31277173)))
		"tuning":
			if status != "playing" or cmd.get("id") != model or not solver.model is Live.Paragon:
				return
			if not solver.apply_tuning(cmd.params):
				_fail("물리 설정을 적용하지 못했습니다.")
				return
			if not playing:
				_restart(seek_to if seek_to >= 0 else shown)
		"colliders":
			show_colliders = bool(cmd.value)
			pending_draw = true
		"stiff_map":
			show_stiff_map = bool(cmd.value)
			pending_draw = true
		"select_cloth_part":
			solver.selected_part = str(cmd.get("part", "all"))
		"set_ezcloth_part":
			if status != "playing" or not solver.model is Live.Paragon:
				return
			var part_p := str(cmd.get("part", "all"))
			var ok_p := true
			if bool(cmd.get("reset_part", false)):
				ok_p = solver.reset_part(part_p)
			else:
				ok_p = solver.apply_part_tuning(part_p, cmd)
			if not ok_p:
				_fail("부위 물리 설정을 적용하지 못했습니다.")
				return
			if not playing:
				_restart(seek_to if seek_to >= 0 else shown)
			pending_draw = true
		"armor":
			var count := 2 if int(cmd.get("segments", 4)) == 2 else 4
			var scale := clampf(float(cmd.get("radius_scale", solver.radius_scale)), 0.8, 1.2)
			show_colliders = bool(cmd.get("show_colliders", show_colliders))
			var changed := solver.segments != count or not is_equal_approx(solver.radius_scale, scale)
			solver.segments = count
			solver.radius_scale = scale
			if solver.armor and changed:
				solver.model.collider_radius_scale = scale
				if solver.armor.segments != count and not solver.armor.build(solver.model, count):
					_fail("쇼군 갑옷 시뮬레이션을 구성할 수 없습니다.")
					return
				if status == "playing":
					_restart(seek_to if seek_to >= 0 else shown)
			pending_draw = true
		"mapping":
			var next := str(cmd.get("value", "surface")) == "bone"
			show_bones = bool(cmd.get("show_bones", false))
			if solver.bone_mode != next:
				solver.bone_mode = next
				_reset_stats()
				if status == "playing" and skinned:
					solver.map_sample(last_sample)
			pending_draw = true
		"seek":
			if status == "playing":
				playing = false
				_restart(int(cmd.frame))
		"force":
			solver.wind.x = clampf(float(cmd.wind),-15.0,15.0)
			solver.gravity_scale = clampf(float(cmd.gravity),0.0,2.0)
			if status == "playing" and not playing:
				_restart(seek_to if seek_to >= 0 else shown)
		"restart":
			if status == "playing":
				_restart(0)
		"wire":
			wire.visible = bool(cmd.value)
			pending_draw = true
		_:
			super.command(cmd)

func _tick(dt: float) -> void:
	# Bound catch-up work; never skip a constraint step or use a huge dt.
	if seek_to >= 0:
		for i in 8:
			if not _advance(shown + 1):
				return
			if shown == seek_to:
				seek_to = -1
				break
	elif playing:
		credit = minf(credit + dt*speed, 4*TICK)
		while credit >= TICK:
			credit -= TICK
			var next := shown + 1
			if next >= lengths[clip_id]:
				if looping:
					next = 0
				elif auto_cycle:
					select_clip(model, (clip_id + 1) % lengths.size())
					return
				else:
					playing = false
					credit = 0.0
					break
			if not _advance(next):
				return
	if pending_draw and not last_sample.is_empty():
		draw_sample(last_sample)
		sample_hashes.clear()
		pending_draw = false

func _process(dt: float) -> void:
	if not OS.has_feature("web"):
		return
	var raw: String = JavaScriptBridge.eval("window.__gdDrainCmds()")
	if raw != "[]":
		for cmd in JSON.parse_string(raw):
			command(cmd)
	solver.advance_jump(dt)
	var target_y := Turntable.TOP_Y + solver.jump_y
	if rig.position.y != target_y:
		rig.position.y = target_y
		wire.position.y = target_y
		_orbit()
	if status == "playing":
		_tick(dt)
	elapsed += dt
	if elapsed < 0.05:
		return
	elapsed = 0
	var state := {"status":status, "frame":shown, "count":lengths[clip_id], "lengths":lengths,
		"playing":playing, "loop":looping, "auto_cycle":auto_cycle, "fps":1.0/TICK, "speed":speed,
		"cam_dist":distance, "jump_active":solver.jump_active, "jump_y":solver.jump_y,
		"turntable_degrees":turntable.rotation_degrees.y, "camera_yaw":yaw,
		"mapping":"bone" if solver.bone_mode and skinned else "surface",
		"bone_count":solver.bone_count if solver.bone_mode else 0, "map_us":mean_map_us,
		"show_bones":show_bones,
		"model":model, "background":background_id, "labels":clip_labels, "alpha":translucent, "wire":wire.visible, "cards":cards.size(),
		"live":true, "clip":clip_id, "us":mean_us, "steps":step_count, "error":error_text,
		"wind":solver.wind.x, "gravity":solver.gravity_scale, "seeking":seek_to >= 0}
	if panel_debug:
		state.tuning_defaults = tuning_defaults
		state.tuning_part = solver.model.cloak_section.name
		state.tuning = solver._tuning
		state.show_colliders = show_colliders
		state.show_stiff_map = show_stiff_map
		state.selected_part = solver.selected_part
		state.parts_meta = solver.get_parts_meta()
		state.part_params = solver.get_parts_telemetry()
		state.radius_scale = solver.model.collider_radius_scale
		state.collider_count = solver.model.active_shapes.size()
	if solver.armor:
		state.segments = solver.armor.segments
		state.panel_count = solver.armor.panels.size()
	if not last_sample.is_empty():
		var points: PackedVector3Array = last_sample.sim
		state.particles = points.size()
		# On pause compare every point, including vertices reconstructed
		# from the proxy. This also makes a fixed-frame check independent
		# of which particle happens to be pinned.
		if not playing and seek_to < 0:
			if sample_hashes.is_empty():
				sample_hashes.assign([hash(points), hash(last_sample.skin if last_sample.cloth.is_empty() else last_sample.cloth)])
			state.sim_hash = sample_hashes[0]
			state.cloth_hash = sample_hashes[1]
	JavaScriptBridge.eval("window.__gdPushState(" + JSON.stringify(state) + ")")
