extends SceneTree
## Headless checks: Kepler GLB baking (asset contract kept), MultiMesh layout,
## CPU<->shader yaw contract, event-only uploads.
## Run: Godot --headless --path samples/turret_defense --script res://tests/turret_field_test.gd

const TurretField := preload("res://scripts/turret_field.gd")
const Placeholder := preload("res://scripts/placeholder_turrets.gd")
const Baker := preload("res://scripts/kepler_module_baker.gd")
const Specs := preload("res://scripts/kepler_specs.gd")
const Gameplay := preload("res://scripts/turret_gameplay.gd")
const TurretST := preload("res://scripts/turret_st.gd")
const Players := preload("res://scripts/turret_players.gd")

var _failed := false


func _initialize() -> void:
	run.call_deferred()


func check(cond: bool, msg: String) -> void:
	if cond:
		print("PASS: ", msg)
	else:
		printerr("FAIL: ", msg)
		_failed = true


func near(a: float, b: float, eps := 1.0e-4) -> bool:
	return absf(a - b) <= eps


func make_field(models: Array, n: int) -> Node3D:
	var kinds := PackedInt32Array()
	var xforms: Array = []
	for i in n:
		kinds.append(i % models.size())
		xforms.append(Transform3D(Basis(), Vector3(float(i % 50) * 6.0, 0, float(i / 50) * 6.0)))
	var field: Node3D = TurretField.new()
	field.auto_process = false
	root.add_child(field)
	field.build(models, kinds, xforms)
	return field


func mask_stats(mesh: ArrayMesh) -> Dictionary:
	var s := {"verts": 0, "r": 0, "g": 0, "b": 0, "a": 0}
	for i in mesh.get_surface_count():
		var cols: PackedColorArray = mesh.surface_get_arrays(i)[Mesh.ARRAY_COLOR]
		s.verts += cols.size()
		for c in cols:
			s.r += int(c.r > 0.5)
			s.g += int(c.g > 0.5)
			s.b += int(c.b > 0.5)
			s.a += int(c.a > 0.5)
	return s


func test_kepler_assets() -> void:
	var path := "res://assets/kepler/heavy_turret-after.glb"
	if not FileAccess.file_exists(path):
		print("SKIP: Kepler GLBs not fetched (tools/fetch_kepler_assets.py)")
		return
	var heavy: Resource = Baker.load_model(path, "heavy_turret")
	check(heavy != null, "heavy_turret-after.glb baked")
	if heavy == null:
		return
	var hs: Dictionary = mask_stats(heavy.mesh)
	check(heavy.mesh.get_surface_count() == 9, "heavy after: 9 material surfaces kept (got %d)" % heavy.mesh.get_surface_count())
	check(hs.r > 0 and hs.r < hs.verts and hs.g > 0 and hs.b > 0 and hs.a > 0, "heavy COLOR_0 kept: mount R=0, head R=1, 3 barrel masks %s" % str(hs))
	check(heavy.muzzles.size() == 3 and near(heavy.muzzles[1].z, -2.6909), "heavy Muzzle0..2 read from YawPivot (%s)" % str(heavy.muzzles))
	check(heavy.recoil_axes().x.is_equal_approx(Vector3(0, 0, 1)), "recoil axis = RecoilPivot - Muzzle = +Z")
	check(near(heavy.recoil_distance, 0.20) and near(heavy.burst_interval, 0.16) and near(heavy.reload, 2.8), "heavy uses Kepler RECOIL / BURST_INTERVAL / DELAYS")
	var mat: ShaderMaterial = heavy.mesh.surface_get_material(0)
	check(mat.get_shader_parameter(&"base_texture") != null and mat.get_shader_parameter(&"orm_texture") != null and mat.get_shader_parameter(&"use_normal_texture") == true,
		"after GLB PBR textures mapped (base, ORM, normal)")
	var has_tangent: int = heavy.mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_TANGENT
	check(has_tangent != 0, "normal-mapped surfaces have tangents")

	var before: Resource = Baker.load_model("res://assets/kepler/heavy_turret-before.glb", "heavy_turret")
	var bm: ShaderMaterial = before.mesh.surface_get_material(0)
	check(bm.get_shader_parameter(&"base_texture") == null and near(float(bm.get_shader_parameter(&"metalness")), 0.62, 1e-3),
		"before GLB: Kepler mapping only (base_color/metalness/roughness)")

	var cannon: Resource = Baker.load_model("res://assets/kepler/cannon-after.glb", "cannon")
	var cs: Dictionary = mask_stats(cannon.mesh)
	check(cannon.muzzles.size() == 2 and cs.g > 0 and cs.b > 0 and cs.a == 0, "cannon: 2 muzzles, barrel masks G/B only")
	check(near(cannon.burst_interval, 0.0), "cannon fires both barrels together")

	var aa: Resource = Baker.load_model("res://assets/kepler/aa_turret-after.glb", "aa_turret")
	var as_: Dictionary = mask_stats(aa.mesh)
	check(as_.r > 0 and as_.r < as_.verts and as_.g == 0, "aa_turret: R=1 generated under ScanHead, rest R=0")
	check(aa.recoil_mode == 2, "aa_turret has no recoil (not in Kepler RECOIL)")
	var am: ShaderMaterial = aa.mesh.surface_get_material(0)
	check(am.get_shader_parameter(&"use_uv2") == true, "aa_turret textures use TEXCOORD_1 -> UV2")
	var a: AABB = aa.mesh.get_aabb()
	check(near(a.position.y, 0.0, 0.05), "mount origin stays at ground (y min %.3f)" % a.position.y)


## OVDR optimized meshes (Kepler_Optimized_GLB) baked as one authored LOD chain.
func test_optimized_lods() -> void:
	var base := "res://assets/kepler/optimized/"
	if not FileAccess.file_exists(base + "heavy_turret_LOD0.glb"):
		print("SKIP: optimized LOD meshes not fetched (tools/fetch_kepler_assets.py --optimized-zip)")
		return
	var want := {"heavy_turret": [2923, 1549, 730, 3], "cannon": [2951, 1564, 738, 2], "aa_turret": [858, 456, 214, 0]}
	for kind in want:
		var paths := PackedStringArray()
		for l in 3:
			paths.append(base + "%s_LOD%d.glb" % [kind, l])
		var m: Resource = Baker.load_lod_chain(paths, kind)
		check(m != null and m.authored_lods == 3, "%s: LOD chain loaded" % kind)
		if m == null:
			continue
		var w: Array = want[kind]
		check(Array(m.lod_triangles) == w.slice(0, 3), "%s: triangles per LOD %s (OVDR README)" % [kind, m.lod_triangles])
		var lod0 := 0
		var lod_ok := true
		var mask := mask_stats(m.mesh)
		for s in m.mesh.get_surface_count():
			lod0 += (m.mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		check(lod0 == w[0], "%s: Godot LOD0 = authored LOD0 (%d)" % [kind, lod0])
		check(m.muzzles.size() == w[3], "%s: %d muzzles" % [kind, m.muzzles.size()])
		check(mask.r > 0 and mask.r < mask.verts, "%s: COLOR_0 yaw mask kept %s" % [kind, mask])
		check(m.build_lods() == 2, "%s: build_lods keeps the authored chain" % kind)
		var e1 := Baker.lod_edge(1.0, 0.24)
		check(near(e1 * 1080.0 * 0.24, 2.0), "UE screen size -> Godot edge conversion")


func run() -> void:
	test_kepler_assets()
	test_optimized_lods()

	# --- Placeholders follow the same contract ---
	var models := Placeholder.make_models()
	check(models.size() == 3, "3 turret kinds (heavy/cannon/aa)")
	var hs := mask_stats(models[0].mesh)
	check(hs.r > 0 and hs.r < hs.verts and hs.g > 0 and hs.b > 0 and hs.a > 0, "placeholder heavy: mount/head/3 barrel masks")

	# --- MultiMesh layout ---
	var field := make_field(models, 3000)
	var mmis := field.get_children().filter(func(n): return n is MultiMeshInstance3D)
	check(mmis.size() == 3, "one MultiMeshInstance3D per kind, got %d" % mmis.size())
	var mm: MultiMesh = (mmis[0] as MultiMeshInstance3D).multimesh
	check(mm.use_custom_data and mm.instance_count == 1000, "MultiMesh: custom data, 1000 instances")
	check(field.models[0].mesh.custom_aabb.size.x > 0.0, "culling AABB widened for yaw")
	field.flush()
	check(field.flush() == 0, "no upload when nothing changed")

	# --- Yaw contract (same closed form as the shader) ---
	var slew: float = models[0].turret_slew
	check(near(slew, Specs.TURRET_SLEW), "Kepler turret_slew 2.6 rad/s")
	field.set_yaw_immediate(0, 0.0)
	field.flush()
	field.aim_yaw(0, 2.0)
	check(field.flush() == 1, "aim change uploads exactly one kind buffer")
	field.advance(0.5)
	check(near(field.current_yaw(0), slew * 0.5), "yaw advances at turret_slew (%.4f)" % field.current_yaw(0))
	check(near(field.aim_remaining(0), 2.0 - slew * 0.5), "aim_remaining matches")
	var mid: float = field.current_yaw(0)
	field.aim_yaw(0, -1.0)
	check(near(field.current_yaw(0), mid), "retarget mid-turn is continuous")
	field.advance(10.0)
	check(near(field.current_yaw(0), -1.0) and field.aim_remaining(0) == 0.0, "reaches new target and stops")
	field.flush()
	field.aim_yaw(0, -1.0)
	check(field.flush() == 0, "re-aiming at the same target costs no upload")

	field.set_yaw_immediate(1, 3.0)
	field.aim_yaw(1, -3.0)
	field.advance(0.05)
	var y1 := wrapf(field.current_yaw(1), -PI, PI)
	check(y1 > 3.0 or y1 < -3.0, "rotates through PI (short way), yaw=%.3f" % y1)

	var p: Vector3 = field.pivot_of(2)
	field.aim_at_point(2, p + Vector3(10, 0, 0))
	field.advance(100.0)
	var yaw: float = field.current_yaw(2)
	check(Vector3(0, 0, -1).rotated(Vector3.UP, yaw).distance_to(Vector3.RIGHT) < 1.0e-3, "aim_at_point faces the target")

	field.fire(2)
	check(near(field.last_fire_time(2), field.sim_time()), "fire stores kepler_sim_time in custom.w")
	field.queue_free()

	# --- CPU cost at 5000 turrets (logic + buffer writes only) ---
	var big := make_field(models, 5000)
	var rng := RandomNumberGenerator.new()
	var t0 := Time.get_ticks_usec()
	for id in 5000:
		big.aim_yaw(id, rng.randf_range(-PI, PI))
	var aim_ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("INFO: 5000 aim_yaw %.2f ms" % aim_ms)
	check(aim_ms < 50.0, "5000 aim updates stay cheap (no per-write buffer copies)")
	big.queue_free()

	test_destroy(models)
	test_combat(models)
	test_players()
	test_chunks_and_lods(models)
	quit(1 if _failed else 0)


func test_chunks_and_lods(models: Array) -> void:
	var kinds := PackedInt32Array()
	var xforms: Array = []
	for i in 300:
		kinds.append(i % 3)
		xforms.append(Transform3D(Basis(), Vector3(float(i % 50) * 6.0, 0, float(i / 50) * 6.0)))
	var field: Node3D = TurretField.new()
	field.auto_process = false
	field.chunk_size = 48.0
	root.add_child(field)
	field.build(models, kinds, xforms)
	# 300 u x 36 u grid -> 7 x 1 chunks per kind
	check(field.batch_count() == 21, "chunked: 3 kinds x 7 chunks = %d MultiMeshes" % field.batch_count())
	check(field.kind_of(4) == 1 and field.model_of(4) == models[1], "kind lookup independent of chunk")
	field.aim_yaw(4, 1.0)
	field.advance(10.0)
	check(near(field.current_yaw(4), 1.0), "aim works in a chunk")
	field.destroy(4)
	check(field.alive_count(1) == 99 and field.alive_count() == 299, "alive per kind sums chunks")
	field.respawn(4)
	check(field.alive_count() == 300, "respawn in chunk")
	field.queue_free()

	var heavy: Resource = models[0].duplicate()
	var before: int = (heavy.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array).size()
	var levels: int = heavy.build_lods()
	check(levels > 0 and heavy.mesh.get_surface_count() == models[0].mesh.get_surface_count(), "LODs generated (%d levels), surfaces kept" % levels)
	var arrays: Array = heavy.mesh.surface_get_arrays(0)
	check((arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() == before and arrays[Mesh.ARRAY_COLOR] != null, "LOD0 unchanged, motion mask COLOR kept")
	check(heavy.mesh.surface_get_material(0) == models[0].mesh.surface_get_material(0), "materials kept")


func test_players() -> void:
	var pl: RefCounted = Players.new()
	pl.setup(4, 300.0, 6.0, 0.0)
	check(pl.count == 4, "4 players")
	var dirs_ok: bool = pl.dir[0] == Vector3.RIGHT and pl.dir[1] == Vector3.FORWARD and pl.dir[2] == Vector3.LEFT and pl.dir[3] == Vector3.BACK
	check(dirs_ok, "one player per side (W, S, E, N)")
	var start: PackedVector3Array = pl.pos.duplicate()
	var dt := 1.0 / 64.0
	var now := 0.0
	var moved_at := [-1.0, -1.0, -1.0, -1.0]
	for step in 64 * 4: # 4 s
		now += dt
		pl.step(dt, now)
		for i in 4:
			if moved_at[i] < 0.0 and pl.pos[i] != start[i]:
				moved_at[i] = now
	var stagger_ok := true
	for i in 4:
		stagger_ok = stagger_ok and absf(moved_at[i] - (0.75 * i + dt)) < dt * 1.5
	check(stagger_ok, "starts staggered by 0.75 s %s" % [moved_at])
	# Player 0 started at 0, reversed at 3 s: at 4 s it is 9 m/s * (3 - 1) = 18 m east of spawn.
	check(near(pl.pos[0].x - start[0].x, 18.0, 0.4), "reverses every 3 s (dx %.2f)" % (pl.pos[0].x - start[0].x))
	check(near(pl.pos[3].z - start[3].z, 9.0 * (4.0 - 2.25), 0.2), "player 4: started at 2.25 s, not yet reversed")
	pl.pos[0] = Vector3(10, 1, 0)
	pl.pos[1] = Vector3(-10, 1, 0)
	check(pl.nearest(Vector3(8, 0, 0)) == 0, "nearest of all")
	check(pl.nearest(Vector3(8, 0, 0), PackedInt32Array([1, 2])) == 1, "nearest among group candidates only")
	pl.respawn(0, now)
	check(pl.pos[0] == pl.spawn_pos[0] and pl.dir[0] == Vector3.RIGHT, "respawn at spawn")
	pl.human = 0
	pl.human_input = Vector3(0, 0, -1)
	var z0: float = pl.pos[0].z
	pl.step(0.5, now + 0.5)
	check(near(pl.pos[0].z, z0 - Players.HUMAN_SPEED * 0.5), "possessed player follows input")


## Swap-remove keeps every other turret's state; visible_instance_count tracks live slots.
func test_destroy(models: Array) -> void:
	var field := make_field(models, 30) # 10 per kind
	for id in 30:
		field.set_yaw_immediate(id, 0.01 * id)
	field.fire(3, 5.0)
	var mm: MultiMesh = (field.get_child(0) as MultiMeshInstance3D).multimesh
	field.flush()
	check(field.destroy(0) and not field.destroy(0), "destroy once")
	check(field.alive_count(0) == 9 and mm.visible_instance_count == 9 and field.alive_count() == 29, "kind 0 draws 9 of 10")
	field.destroy(6)
	field.destroy(26) # kind 2
	var ok := true
	for id in 30:
		if field.is_alive(id) and not near(field.current_yaw(id), 0.01 * id):
			ok = false
	check(ok, "surviving turrets keep their yaw after swaps")
	check(near(field.last_fire_time(3), 5.0), "surviving turret keeps its salvo time")
	check(field.flush() == 2, "destroys in two kinds upload two buffers")
	# Transforms follow their turret: slot of id 3 now holds id 3's mount.
	var buf: PackedFloat32Array = mm.buffer
	var found := false
	for slot in mm.visible_instance_count:
		if near(buf[slot * 16 + 3], field.pivot_of(3).x) and near(buf[slot * 16 + 11], field.pivot_of(3).z):
			found = true
	check(found, "moved turret's transform is still drawn")
	check(field.respawn(0, 1.0) and field.is_alive(0) and near(field.current_yaw(0), 1.0), "respawn with yaw")
	check(mm.visible_instance_count == 9 and field.alive_count(0) == 9, "kind 0: 0 back, 6 still gone")
	field.respawn(6)
	check(mm.visible_instance_count == -1, "all live again -> visible_instance_count reset to all")
	field.queue_free()


func test_combat(models: Array) -> void:
	var field := make_field(models, 300) # 50 cols x 6 rows, spacing 6
	var gp: RefCounted = Gameplay.new()
	gp.setup(field, 50, 6.0, Vector2.ZERO, 1)
	var p := Vector3(61.0, 1.0, 13.0)
	var brute := []
	for id in 300:
		var q: Vector3 = field.pivot_of(id)
		if Vector2(q.x - p.x, q.z - p.z).length() <= 20.0:
			brute.append(id)
	var near_ids := Array(gp.turrets_near(p, 20.0))
	near_ids.sort()
	check(near_ids == brute, "grid range query == brute force (%d turrets)" % brute.size())
	check(gp.nearest_turret(p, 20.0) == 110, "nearest turret = cell (col 10, row 2)")

	gp.begin_step(0.0)
	check(not gp.damage_turret(62, 60.0, 0.0) and gp.damage_turret(62, 60.0, 0.0), "100 hp: second 60 dmg hit destroys")
	check(not field.is_alive(62) and Array(gp.destroyed_now) == [62] and gp.kills == 1, "destroyed event")
	check(gp.nearest_turret(p, 20.0) != 62, "dead turrets are not targeted")
	gp.begin_step(Gameplay.TURRET_RESPAWN - 0.1)
	check(not field.is_alive(62), "still dead before respawn time")
	gp.begin_step(Gameplay.TURRET_RESPAWN)
	check(field.is_alive(62) and Array(gp.respawned_now) == [62] and near(gp.hp[62], 100.0), "respawned with full hp")

	# Salvo damage: Kepler DAMAGE x barrels, only within weapon_range.
	var heavy: Resource = field.model_of(0)
	check(near(heavy.salvo_damage(), 21.0) and near(field.model_of(1).salvo_damage(), 24.0), "salvo damage heavy 3x7, cannon 2x12")
	check(gp.turret_salvo(0, 0, Vector3(10, 0, 0)) and near(gp.runner_hp[0], Gameplay.RUNNER_HP - 21.0), "salvo in range hits")
	check(not gp.turret_salvo(0, 0, Vector3(100, 0, 0)), "salvo out of range misses")

	# Runner weapon kills with splash over a few seconds.
	var now := 0.0
	for i in 120:
		now += 1.0 / 30.0
		gp.begin_step(now)
		gp.step_runners([p], 1.0 / 30.0, now)
	check(gp.kills > 3, "runner destroys turrets over 4 s (kills %d)" % gp.kills)

	# ST group Destroyed fact: group 0 = first 150 turrets, wiped below 25%.
	var group_of := PackedInt32Array()
	for id in 300:
		group_of.append(0 if id < 150 else 1)
	var st: RefCounted = TurretST.new()
	st.setup(MotionStateBatch.load_json("res://Content/StateMachines/KeplerTurret.st.json"), group_of, 2, 0.0)
	st.set_has_player(0, true)
	st.advance(0.0)
	for id in 112:
		st.on_destroyed(id)
	st.advance(0.1)
	check(not st.is_destroyed_state(0), "112 dead of 150 (38 live >= 37.5): not yet Destroyed")
	st.on_destroyed(112)
	st.advance(0.2)
	check(st.is_destroyed_state(0) and Array(st.destroyed_groups) == [0] and not st.is_destroyed_state(1), "below 25% live -> Destroyed (priority 10)")
	st.advance(1.0)
	check(st.fire_groups.is_empty() and not st.is_tracking(0), "Destroyed group neither fires nor tracks")
	st.on_respawned(0)
	st.advance(1.1)
	check(Array(st.revived_groups) == [0] and st.is_tracking(0), "respawn above 25% -> back to Idle -> Aim")
	field.queue_free()
