extends "replay.gd"

# Reuse camera/skin/material drawing only. No precomputed cloth frame is
# loaded in this mode. Each animation sample advances the GDExtension once.
const Live = preload("live_solver.gd")
const Asset = preload("web_asset.gd")
const LENGTHS := [240,240,180]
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

func _inputs(id: String, token: int) -> bool:
	if manifest.is_empty():
		var raw := await Asset.fetch(self, "/live/manifest.json")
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
		if name != name.get_file() or (name != "oda.json" and not name.begins_with(id + ".")):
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
	if id not in IDS or clip < 0 or clip >= LENGTHS.size():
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
		var ok := await _inputs(id, token)
		if token != generation:
			return
		if not ok:
			model = ""
			_fail("솔버 입력을 준비하지 못했습니다.")
			return
		model = id
		bind_model(header)
		_reset_camera()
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
	solve_steps = 0
	solve_total = 0
	mean_us = -1
	shown = -1
	seek_to = clampi(target,0,LENGTHS[clip_id]-1)

func _advance(index: int) -> bool:
	last_sample = solver.step(clip_id,index,index == 0)
	if last_sample.is_empty():
		_fail("물리 계산에 실패했습니다.")
		return false
	shown = index
	pending_draw = true
	if index > 0:
		step_count += 1
		solve_total += last_sample.us
		solve_steps += 1
		# Web timer precision can exceed a single step. Average over a
		# block of solver calls, excluding rendering and animation work.
		if solve_steps == 30:
			mean_us = solve_total / solve_steps
			solve_total = 0
			solve_steps = 0
	return true

func command(cmd: Dictionary) -> void:
	match cmd.get("type"):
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
			if not _advance((shown+1)%LENGTHS[clip_id]):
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
	if status == "playing":
		_tick(dt)
	elapsed += dt
	if elapsed < 0.05:
		return
	elapsed = 0
	var state := {"status":status, "frame":shown, "count":LENGTHS[clip_id], "playing":playing,
		"model":model, "alpha":translucent, "wire":wire.visible, "cards":cards.size(),
		"live":true, "clip":clip_id, "us":mean_us, "steps":step_count, "error":error_text,
		"wind":solver.wind.x, "gravity":solver.gravity_scale, "seeking":seek_to >= 0}
	if not last_sample.is_empty():
		var points: PackedVector3Array = last_sample.sim
		state.particles = points.size()
		# On pause compare every point, including vertices reconstructed
		# from the proxy. This also makes a fixed-frame check independent
		# of which particle happens to be pinned.
		if not playing and seek_to < 0:
			if sample_hashes.is_empty():
				sample_hashes.assign([hash(points), hash(last_sample.cloth)])
			state.sim_hash = sample_hashes[0]
			state.cloth_hash = sample_hashes[1]
	JavaScriptBridge.eval("window.__gdPushState(" + JSON.stringify(state) + ")")
