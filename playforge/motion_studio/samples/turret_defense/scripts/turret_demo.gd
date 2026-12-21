extends Node3D
## N Kepler turrets (heavy_turret / cannon / aa_turret mixed) on a grid, rendered by TurretField.
##
## Modes
##   track  - runner bots (players) move through the grid; every turret aims at the nearest one and
##            fires with the Kepler Flight rule (|aim error| < 0.13 rad and reload elapsed)
##   random - random retarget + fire, same as the UE KeplerSweep stress test
##   st     - ST batching: turrets split into GROUPS spatial groups, each running the Motion
##            Studio graph Content/StateMachines/KeplerTurret.st.json once per frame through
##            MotionStateBatch (addon). HasPlayer is a group fact (a runner within
##            ENGAGE_RANGE of the group's tile); members aim individually while the group is in
##            Aim/Fire/Cooldown and fire together on entering Fire (if aligned).
##
## Combat (P5, scripts/turret_gameplay.gd; off with --no-combat): runners shoot the nearest
## turret (splash), turret salvos hit runners in weapon range, destroyed turrets are swap-removed
## from their MultiMesh and respawn after 40 s. In st mode a group whose live members fall
## under 25% gets the Destroyed fact and stops.
##
## Players (P6, scripts/turret_players.gd): --players=1..4 bots in-process, UE 4-player rush
## pattern (one per side, start 0.75 s apart, reverse every 3 s). In st mode each group first
## collects the players within ENGAGE_RANGE of its tile (HasPlayer = any), and its members pick
## their nearest target among those candidates only. P possesses player 1 (WASD, chase camera).
##
## track/random are plain per-turret GDScript, the baseline for st. Per-turret aiming runs in
## staggered slices in every mode.
##
## User args (after --):  --count=2500 --mode=track|random|st --groups=16 --assets=after|before|optimized|placeholder
##                        --players=2 --possess --chunk=48 --no-lod --shadow-mode=pssm4|pssm2|ortho
##                        --shadow-dist=260 --lod-threshold=1 --slew=kepler|ue --closeup --no-shadows --no-combat
##                        --bench=7 --warmup=2 --out=res://test-results/bench.json
## Keys: 1-6 = 500/1000/1500/2000/2500/5000, M = mode, N = player count, P = possess player 1,
##       C = camera, H = shadows, V = mask view

const TurretField := preload("res://scripts/turret_field.gd")
const Placeholder := preload("res://scripts/placeholder_turrets.gd")
const Baker := preload("res://scripts/kepler_module_baker.gd")
const TurretST := preload("res://scripts/turret_st.gd")
const Gameplay := preload("res://scripts/turret_gameplay.gd")
const Players := preload("res://scripts/turret_players.gd")
const ST_GRAPH := "res://Content/StateMachines/KeplerTurret.st.json"
const MODES := ["track", "random", "st"]
const ENGAGE_RANGE := 45.0

const KINDS := ["heavy_turret", "cannon", "aa_turret"]
const ASSET_DIR := "res://assets/kepler/"
const COUNT_KEYS := {KEY_1: 500, KEY_2: 1000, KEY_3: 1500, KEY_4: 2000, KEY_5: 2500, KEY_6: 5000}
const SLICES := 4 # each turret's logic runs every SLICES frames

var count := 2500
var mode := "track"
var groups := 16 # st mode; rounded down to a square (k x k tiles)
var assets := "optimized" # OVDR LOD meshes when fetched, else Kepler after GLBs
var slew := "kepler"
var closeup := false
var shadows := true
var show_mask := false
var combat := true
var player_count := 2
var _possess_on_start := false
# P7 render options (tools/profile.py): chunked MultiMesh + mesh LODs are the defaults
# (3.3x at 5000 turrets); --chunk=0 --no-lod restores the P3 single-MultiMesh-per-kind path.
var chunk := 48.0
var lod := true
var lod_threshold := -1.0
var shadow_mode := "pssm4"
var shadow_dist := 260.0

var field: Node3D
var models: Array
var camera: Camera3D
var hud: Label
var light: DirectionalLight3D
var runners: Array[Node3D] = [] # visuals for players.pos
var players: RefCounted # Players

var _rng := RandomNumberGenerator.new()
var _slice := 0
var _next_retarget := PackedFloat32Array()
var _spacing := 4.0
var _extent := 0.0
var _logic_usec := 0
var _hud_timer := 0.0
var _st: RefCounted # TurretST
var _st_batch: MotionStateBatch
var _group_rects: Array[Rect2] = []
var _st_fired := 0
var _st_usec := 0
var gameplay: RefCounted # Gameplay
var _group_cands: Array[PackedInt32Array] = [] # st: players near each group's tile
var _tracers: ImmediateMesh

# bench
var _bench_secs := 0.0
var _warmup_secs := 2.0
var _bench_out := ""
var _bench_elapsed := 0.0
var _samples: Array[Dictionary] = []
var _last_ticks := 0


func _ready() -> void:
	_parse_args()
	_rng.seed = 18217
	models = load_models(assets, slew)
	assets = "placeholder" if models[0].source_path == "placeholder" else assets
	if assets == "optimized" and models[0].authored_lods <= 1:
		assets = "after" if models[0].source_path != "placeholder" else assets
	_spacing = _grid_spacing(models)
	if lod:
		for m in models:
			print("LOD %s: %d levels" % [m.id, m.build_lods()])
	if lod_threshold >= 0.0:
		get_viewport().mesh_lod_threshold = lod_threshold
	elif models[0].authored_lods > 1:
		# UE screen-size semantics for authored LODs (see Baker.lod_edge)
		get_viewport().size_changed.connect(_apply_ue_lod_threshold)
		_apply_ue_lod_threshold()
	_build_environment()
	field = TurretField.new()
	field.name = "TurretField"
	add_child(field)
	_rebuild()
	_last_ticks = Time.get_ticks_usec()
	if _bench_secs > 0.0:
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)


## Kepler GLBs from assets/kepler/<kind>-<variant>.glb; placeholders when missing.
## variant "optimized": the OVDR LOD meshes assets/kepler/optimized/<kind>_LOD0..2.glb as one
## authored LOD chain (tools/fetch_kepler_assets.py --optimized-zip).
static func load_models(variant: String, slew_preset: String) -> Array:
	if variant == "optimized":
		var out := []
		for kind in KINDS:
			var paths := PackedStringArray()
			for lod in 3:
				paths.append(ASSET_DIR + "optimized/%s_LOD%d.glb" % [kind, lod])
			if not FileAccess.file_exists(paths[0]):
				push_warning("%s missing, run tools/fetch_kepler_assets.py --optimized-zip; using after assets" % paths[0])
				return load_models("after", slew_preset)
			var m: Resource = Baker.load_lod_chain(paths, kind, slew_preset)
			if m == null:
				return load_models("after", slew_preset)
			out.append(m)
		return out
	if variant != "placeholder":
		var out := []
		for kind in KINDS:
			var path := ASSET_DIR + "%s-%s.glb" % [kind, variant]
			if not FileAccess.file_exists(path):
				push_warning("%s missing, run tools/fetch_kepler_assets.py; using placeholders" % path)
				out.clear()
				break
			var m: Resource = Baker.load_model(path, kind, slew_preset)
			if m == null:
				out.clear()
				break
			out.append(m)
		if out.size() == KINDS.size():
			return out
	return Placeholder.make_models(slew_preset)


static func _grid_spacing(p_models: Array) -> float:
	var s := 0.0
	for m in p_models:
		var a: AABB = m.mesh.get_aabb()
		s = maxf(s, maxf(a.size.x, a.size.z))
	return s + 0.6


func _apply_ue_lod_threshold() -> void:
	get_viewport().mesh_lod_threshold = float(get_viewport().get_visible_rect().size.y) / Baker.LOD_REFERENCE_HEIGHT


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		var kv := arg.trim_prefix("--").split("=", true, 1)
		var key := kv[0]
		var val := kv[1] if kv.size() > 1 else ""
		match key:
			"count": count = int(val)
			"mode": mode = val
			"groups": groups = maxi(int(val), 1)
			"assets": assets = val
			"slew": slew = val
			"closeup": closeup = true
			"no-shadows": shadows = false
			"no-combat": combat = false
			"players": player_count = clampi(int(val), 1, 4)
			"possess": _possess_on_start = true
			"chunk": chunk = float(val)
			"lod": lod = true
			"no-lod": lod = false
			"lod-threshold": lod_threshold = float(val)
			"shadow-mode": shadow_mode = val
			"shadow-dist": shadow_dist = float(val)
			"bench": _bench_secs = float(val)
			"warmup": _warmup_secs = float(val)
			"out": _bench_out = val


func _build_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	light = DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, -35, 0)
	light.shadow_enabled = shadows
	light.directional_shadow_max_distance = shadow_dist
	light.directional_shadow_mode = {"ortho": DirectionalLight3D.SHADOW_ORTHOGONAL,
		"pssm2": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS}.get(shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	add_child(light)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(1400, 1400)
	ground.mesh = plane
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.16, 0.17, 0.16)
	gmat.roughness = 0.95
	ground.material_override = gmat
	add_child(ground)

	camera = Camera3D.new()
	camera.far = 3000.0
	add_child(camera)

	var layer := CanvasLayer.new()
	hud = Label.new()
	hud.position = Vector2(16, 12)
	hud.add_theme_font_size_override(&"font_size", 18)
	hud.add_theme_color_override(&"font_outline_color", Color.BLACK)
	hud.add_theme_constant_override(&"outline_size", 4)
	layer.add_child(hud)
	add_child(layer)

	_tracers = ImmediateMesh.new()
	var tracer_node := MeshInstance3D.new()
	tracer_node.mesh = _tracers
	tracer_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var tmat := StandardMaterial3D.new()
	tmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tmat.albedo_color = Color(1.0, 0.85, 0.3)
	tracer_node.material_override = tmat
	add_child(tracer_node)

	players = Players.new()
	players.human = 0 if _possess_on_start else -1
	for i in Players.MAX_PLAYERS:
		var bot := MeshInstance3D.new()
		var cap := CapsuleMesh.new()
		cap.radius = 0.6
		cap.height = 2.0
		bot.mesh = cap
		var bmat := StandardMaterial3D.new()
		bmat.albedo_color = Players.COLORS[i]
		bmat.emission_enabled = true
		bmat.emission = bmat.albedo_color * 0.6
		bot.material_override = bmat
		add_child(bot)
		runners.append(bot)


func _rebuild() -> void:
	var cols := int(ceil(sqrt(float(count))))
	_extent = float(cols) * _spacing
	var half := _extent * 0.5
	var kinds := PackedInt32Array()
	var xforms: Array = []
	kinds.resize(count)
	for i in count:
		kinds[i] = i % models.size()
		var x := float(i % cols) * _spacing - half + _spacing * 0.5
		var z := float(i / cols) * _spacing - half + _spacing * 0.5
		xforms.append(Transform3D(Basis(), Vector3(x, 0, z)))
	field.cast_shadows = shadows
	field.chunk_size = chunk
	field.build(models, kinds, xforms)
	for i in count:
		field.set_yaw_immediate(i, _rng.randf_range(-PI, PI))
	_next_retarget.resize(count)
	for i in count:
		_next_retarget[i] = _rng.randf_range(0.0, 2.0)
	players.setup(player_count, _extent, _spacing, field.sim_time())
	_sync_runner_nodes()
	gameplay = Gameplay.new()
	gameplay.setup(field, cols, _spacing, Vector2(-half + _spacing * 0.5, -half + _spacing * 0.5), players.count)
	_build_groups(cols)
	_place_camera()


## Square tiles over the grid; group g owns the turrets on tile g. One MotionStateBatch group
## per tile, all sharing the compiled graph.
func _build_groups(cols: int) -> void:
	if _st_batch == null:
		_st_batch = MotionStateBatch.load_json(ST_GRAPH)
		if _st_batch == null:
			push_error("cannot load %s" % ST_GRAPH)
			return
	var k := maxi(int(floor(sqrt(float(groups)))), 1)
	var tile := _extent / float(k)
	var half := _extent * 0.5
	var group_of := PackedInt32Array()
	group_of.resize(count)
	for i in count:
		var gx := mini(int(i % cols) * k / cols, k - 1)
		var gz := mini(int(i / cols) * k / cols, k - 1)
		group_of[i] = gz * k + gx
	_group_rects.clear()
	for g in k * k:
		_group_rects.append(Rect2(-half + float(g % k) * tile, -half + float(g / k) * tile, tile, tile))
	_st = TurretST.new()
	_st.setup(_st_batch, group_of, k * k, field.sim_time())

func _place_camera() -> void:
	if closeup:
		var s := _spacing
		camera.position = Vector3(-1.6 * s, 1.4 * s, 2.2 * s)
		camera.look_at(Vector3(0.6 * s, 0.2 * s, -0.4 * s))
	else:
		var half := _extent * 0.5
		camera.position = Vector3(0, half * 0.85 + 12.0, half * 1.15 + 10.0)
		camera.look_at(Vector3(0, 0, -half * 0.1))


func _process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	var now: float = field.sim_time()
	if combat:
		gameplay.begin_step(now)
		for id in gameplay.respawned_now:
			_st.on_respawned(id)
	_read_human_input()
	players.step(delta, now)
	if combat:
		gameplay.step_runners(Array(players.pos), delta, now)
		for id in gameplay.destroyed_now:
			_st.on_destroyed(id)
	match mode:
		"random": _logic_random()
		"st": _logic_st()
		_: _logic_track()
	if combat:
		for r in gameplay.take_downed_runners():
			players.respawn(r, now)
	_sync_runner_nodes()
	_slice = (_slice + 1) % SLICES
	_logic_usec = Time.get_ticks_usec() - t0
	_draw_tracers(now)
	_update_hud(delta)
	_bench_tick()


func _sync_runner_nodes() -> void:
	for i in runners.size():
		runners[i].visible = i < players.count
		if i < players.count:
			runners[i].position = players.pos[i]
	if players.human >= 0:
		var p: Vector3 = players.pos[players.human]
		camera.position = p + Vector3(0, 18, 22)
		camera.look_at(p)


## WASD / arrows move the possessed player on the ground plane, relative to the camera.
func _read_human_input() -> void:
	if players.human < 0:
		return
	var v := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP): v.y -= 1
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN): v.y += 1
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT): v.x -= 1
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT): v.x += 1
	var fwd := -camera.global_transform.basis.z
	fwd = Vector3(fwd.x, 0, fwd.z).normalized()
	var right := Vector3(-fwd.z, 0, fwd.x)
	var m := right * v.x - fwd * v.y
	players.human_input = m.normalized() if m.length() > 1.0 else m


func _logic_track() -> void:
	var now: float = field.sim_time()
	for id in range(_slice, count, SLICES):
		if not field.is_alive(id):
			continue
		var r: int = players.nearest(field.pivot_of(id))
		field.aim_at_point(id, players.pos[r])
		_try_fire(id, now, r)


func _logic_random() -> void:
	var now: float = field.sim_time()
	for id in range(_slice, count, SLICES):
		if not field.is_alive(id):
			continue
		if now >= _next_retarget[id]:
			field.aim_yaw(id, _rng.randf_range(-PI, PI))
			_next_retarget[id] = now + _rng.randf_range(1.5, 4.0)
		_try_fire(id, now, -1)


func _logic_st() -> void:
	if _st == null:
		return
	var now: float = field.sim_time()
	var range2 := ENGAGE_RANGE * ENGAGE_RANGE
	_group_cands.resize(_group_rects.size())
	for g in _group_rects.size():
		var cands := PackedInt32Array()
		for i in players.count:
			var p: Vector3 = players.pos[i]
			if _rect_dist2(_group_rects[g], Vector2(p.x, p.z)) <= range2:
				cands.append(i)
		_group_cands[g] = cands
		_st.set_has_player(g, not cands.is_empty())
	var t0 := Time.get_ticks_usec()
	_st.advance(now)
	_st_usec = Time.get_ticks_usec() - t0
	# Fire entry: the whole group fires in one pass; members still slewing hold fire.
	_st_fired = 0
	for g in _st.fire_groups:
		var span: Vector2i = _st.member_range(g)
		for i in range(span.x, span.y):
			var id: int = _st.member_at(i)
			if field.is_alive(id) and field.aim_remaining(id) < field.model_of(id).aim_tolerance:
				_fire(id, players.nearest(field.pivot_of(id), _group_cands[g]))
				_st_fired += 1
	for id in range(_slice, count, SLICES):
		var g: int = _st.group_of[id]
		if not field.is_alive(id) or not _st.is_tracking(g):
			continue
		# Cooldown can outlast HasPlayer by one cycle: then any player is a target.
		var r: int = players.nearest(field.pivot_of(id), _group_cands[g])
		field.aim_at_point(id, players.pos[r])


static func _rect_dist2(r: Rect2, p: Vector2) -> float:
	var d := Vector2(maxf(maxf(r.position.x - p.x, 0.0), p.x - r.end.x),
		maxf(maxf(r.position.y - p.y, 0.0), p.y - r.end.y))
	return d.length_squared()


## Kepler Flight: fire when |angle_difference(heading, target)| < 0.13 and the reload is over.
func _try_fire(id: int, now: float, runner: int) -> void:
	var m: Resource = field.model_of(id)
	if now - field.last_fire_time(id) < maxf(m.reload, m.salvo_duration()):
		return
	if field.aim_remaining(id) >= m.aim_tolerance:
		return
	_fire(id, runner)


## Salvo (GPU recoil) plus, with combat on, its hit on the runner it was aimed at.
func _fire(id: int, runner: int) -> void:
	field.fire(id)
	if combat and runner >= 0:
		gameplay.turret_salvo(id, runner, players.pos[runner])


func _draw_tracers(now: float) -> void:
	_tracers.clear_surfaces()
	if not combat:
		return
	var any := false
	for r in players.count:
		var t: int = gameplay.runner_shot_target[r]
		if t < 0 or now - gameplay.runner_shot_time[r] > 0.08:
			continue
		if not any:
			_tracers.surface_begin(Mesh.PRIMITIVE_LINES)
			any = true
		_tracers.surface_add_vertex(players.pos[r])
		_tracers.surface_add_vertex(field.pivot_of(t) + Vector3(0, 0.8, 0))
	if any:
		_tracers.surface_end()


func _update_hud(delta: float) -> void:
	_hud_timer += delta
	if _hud_timer < 0.25:
		return
	_hud_timer = 0.0
	hud.text = "Turrets %d, players %d  (%s, %s assets, %s slew)   FPS %d\nlogic %.2f ms   upload %.3f ms (%d buffers)   draw calls %d\n%s1-6 count  M mode  N players  P possess  C camera  H shadows  V mask" % [
		count, players.count, mode, assets, slew, Engine.get_frames_per_second(),
		_logic_usec / 1000.0, field.stats_flush_usec / 1000.0, field.stats_uploads,
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		_st_hud_line() + _combat_hud_line(),
	]


func _combat_hud_line() -> String:
	if not combat:
		return ""
	var ps := PackedStringArray()
	for i in players.count:
		ps.append("P%d%s %d hp, %d deaths" % [i + 1, "*" if i == players.human else "",
			gameplay.runner_hp[i], gameplay.runner_deaths[i]])
	return "alive %d/%d  kills %d  respawning %d\n%s\n" % [
		field.alive_count(), count, gameplay.kills, gameplay.pending_respawns(), "   ".join(ps)]


func _st_hud_line() -> String:
	if mode != "st" or _st == null:
		return ""
	var h: PackedInt32Array = _st.state_histogram()
	var parts := PackedStringArray()
	for s in h.size():
		parts.append("%s %d" % [_st_batch.state_names[s], h[s]])
	return "ST groups %d: %s\n" % [_st.group_count(), "  ".join(parts)]


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if COUNT_KEYS.has(key.keycode):
		count = COUNT_KEYS[key.keycode]
		_rebuild()
	elif key.keycode == KEY_M:
		mode = MODES[(MODES.find(mode) + 1) % MODES.size()]
	elif key.keycode == KEY_N:
		player_count = player_count % Players.MAX_PLAYERS + 1
		_rebuild()
	elif key.keycode == KEY_P:
		players.human = -1 if players.human >= 0 else 0
		players.human_input = Vector3.ZERO
		if players.human < 0:
			_place_camera()
	elif key.keycode == KEY_C and players.human < 0:
		closeup = not closeup
		_place_camera()
	elif key.keycode == KEY_H:
		shadows = not shadows
		light.shadow_enabled = shadows
		_rebuild()
	elif key.keycode == KEY_V:
		show_mask = not show_mask
		for m in models:
			for mat in m.materials():
				mat.set_shader_parameter(&"show_mask", show_mask)


func _bench_tick() -> void:
	if _bench_secs <= 0.0:
		return
	var now := Time.get_ticks_usec()
	var frame_ms := (now - _last_ticks) / 1000.0
	_last_ticks = now
	_bench_elapsed += frame_ms / 1000.0
	if _bench_elapsed < _warmup_secs:
		return
	_samples.append({
		"frame_ms": frame_ms,
		"logic_ms": _logic_usec / 1000.0,
		"st_ms": _st_usec / 1000.0,
		"upload_ms": field.stats_flush_usec / 1000.0,
		"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"gpu_ms": RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()),
		"render_cpu_ms": RenderingServer.viewport_get_measured_render_time_cpu(get_viewport().get_viewport_rid()) + RenderingServer.get_frame_setup_time_cpu(),
	})
	if _bench_elapsed >= _warmup_secs + _bench_secs:
		_write_bench()
		get_tree().quit(0)


func _write_bench() -> void:
	var frames := PackedFloat32Array()
	var logic := 0.0
	var upload := 0.0
	var draws := 0.0
	var prims := 0.0
	var gpu := 0.0
	var rcpu := 0.0
	var st_ms := 0.0
	for s in _samples:
		st_ms += s.st_ms
		frames.append(s.frame_ms)
		logic += s.logic_ms
		upload += s.upload_ms
		draws += s.draw_calls
		prims += s.primitives
		gpu += s.gpu_ms
		rcpu += s.render_cpu_ms
	var n := maxi(_samples.size(), 1)
	var sorted := frames.duplicate()
	sorted.sort()
	var total := 0.0
	for f in frames:
		total += f
	var tris := 0
	for m in models:
		for s in m.mesh.get_surface_count():
			tris += (m.mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var result := {
		"engine": "godot-" + Engine.get_version_info().string,
		"renderer": str(ProjectSettings.get_setting("rendering/renderer/rendering_method")),
		"gpu": RenderingServer.get_video_adapter_name(),
		"count": count,
		"mode": mode,
		"groups": _st.group_count() if mode == "st" and _st != null else 0,
		"combat": combat,
		"players": players.count,
		"alive_at_end": field.alive_count(),
		"kills": gameplay.kills if combat else 0,
		"runner_deaths": Array(gameplay.runner_deaths) if combat else [],
		"assets": assets,
		"slew": slew,
		"shadows": shadows,
		"chunk": chunk,
		"batches": field.batch_count(),
		"lod": lod,
		"shadow_mode": shadow_mode,
		"shadow_dist": shadow_dist,
		"triangles_per_3_kinds": tris,
		"frames": _samples.size(),
		"avg_fps": 1000.0 * float(_samples.size()) / maxf(total, 0.001),
		"avg_frame_ms": total / n,
		"p95_frame_ms": sorted[int(0.95 * (sorted.size() - 1))] if sorted.size() > 0 else 0.0,
		"avg_logic_ms": logic / n,
		"avg_upload_ms": upload / n,
		"avg_st_advance_ms": st_ms / n,
		"avg_draw_calls": draws / n,
		"avg_primitives": prims / n,
		"avg_gpu_ms": gpu / n,
		"avg_render_cpu_ms": rcpu / n,
		"resolution": str(get_viewport().get_visible_rect().size),
	}
	var path := _bench_out if _bench_out != "" else "res://test-results/bench_%d.json" % count
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path).get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(result, "  "))
	print("BENCH ", JSON.stringify(result))
