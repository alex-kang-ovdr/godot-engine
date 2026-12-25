extends SceneTree
## Headless: MotionStateBatch vs the Motion Studio Luau export of the same ST.
##   godot --headless --path . -s res://tests/st_batch_test.gd
##
## tests/fixtures/KeplerST.lua is the generated Luau for Content/StateMachines/KeplerTurret.st.json
## (what the UE/UGC runtime executes). Its transition table is parsed here and run by a direct
## port of its advance(); both runtimes get the same random fact/time stream and must agree.

const ST_PATH := "res://Content/StateMachines/KeplerTurret.st.json"
const LUA_PATH := "res://tests/fixtures/KeplerST.lua"
const TurretST := preload("res://scripts/turret_st.gd")

var failures := 0
var checks := 0


func check(cond: bool, what: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		printerr("FAIL: ", what)


func _init() -> void:
	var batch := MotionStateBatch.load_json(ST_PATH)
	check(batch != null, "ST loads")
	if batch == null:
		quit(1)
		return
	check(batch.state_names == PackedStringArray(["Idle", "Aim", "Fire", "Cooldown", "Destroyed"]), "state order %s" % batch.state_names)
	check(batch.state_name_of(batch.add_groups(1)) == "Idle", "initial = Idle")
	check(batch.fact_names.size() == 2, "facts %s" % batch.fact_names)
	batch.clear_groups()

	var lua := _parse_luau(FileAccess.get_file_as_string(LUA_PATH))
	check(lua.transitions.size() == 5, "luau table parsed (%d states)" % lua.transitions.size())
	check(lua.initial == "Idle", "luau initial")

	# Edge order per state must equal the Luau export (priority desc, then transitionOrder).
	for s in batch.state_names.size():
		var mine := []
		for e in range(batch.edge_begin[s], batch.edge_begin[s + 1]):
			var f: int = batch.edge_fact[e]
			mine.append([batch.state_names[batch.edge_to[e]], snappedf(batch.edge_after[e], 0.0001),
				"" if f < 0 else batch.fact_names[f], batch.edge_expected[e] == 1])
		var theirs := []
		for edge in lua.transitions[batch.state_names[s]]:
			theirs.append([edge[0], snappedf(edge[1], 0.0001), edge[2], edge[3]])
		check(mine == theirs, "%s edges %s == %s" % [batch.state_names[s], mine, theirs])

	_fuzz(batch, lua)
	_scripted(batch)
	_bench(batch)

	print("st_batch_test: %d checks, %d failures" % [checks, failures])
	quit(1 if failures > 0 else 0)


## Same random stream into MotionStateBatch and the Luau port; every state/entered must match.
func _fuzz(batch: MotionStateBatch, lua: Dictionary) -> void:
	const GROUPS := 64
	const STEPS := 4000
	var rng := RandomNumberGenerator.new()
	rng.seed = 18217
	batch.clear_groups()
	batch.add_groups(GROUPS, 0.0)
	var ref := []
	for g in GROUPS:
		ref.append({"state": lua.initial, "entered": 0.0})
	var has_player := batch.fact_index("HasPlayer")
	var destroyed := batch.fact_index("Destroyed")
	var now := 0.0
	var mismatches := 0
	var transitions := 0
	var visited := {}
	for step in STEPS:
		now += rng.randf_range(0.0, 0.12)
		for g in GROUPS:
			var facts := {"HasPlayer": rng.randf() < 0.7, "Destroyed": rng.randf() < 0.002}
			batch.set_fact(g, has_player, facts.HasPlayer)
			batch.set_fact(g, destroyed, facts.Destroyed)
			_lua_advance(lua, ref[g], now, facts)
		transitions += batch.advance(now)
		for g in GROUPS:
			visited[batch.state_name_of(g)] = true
			if batch.state_name_of(g) != ref[g].state or not is_equal_approx(batch.entered_at(g), ref[g].entered):
				mismatches += 1
		if step % 500 == 499: # revive so Destroyed does not absorb everything
			for g in GROUPS:
				if ref[g].state == "Destroyed":
					ref[g] = {"state": lua.initial, "entered": now}
					batch.force_state(g, batch.initial, now)
	check(mismatches == 0, "fuzz: %d state mismatches over %d steps x %d groups" % [mismatches, STEPS, GROUPS])
	check(visited.size() == 5, "fuzz visited all states %s" % [visited.keys()])
	check(transitions > STEPS, "fuzz transitions %d" % transitions)


## Hand-checked timeline of one group against the graph timings (Aim 0.1, Fire 0.17, Cooldown 0.48).
func _scripted(batch: MotionStateBatch) -> void:
	batch.clear_groups()
	var g := batch.add_groups(1, 0.0)
	var hp := batch.fact_index("HasPlayer")
	var trace := []
	# Times are binary-exact so after thresholds are not decided by rounding.
	var expect := [[0.0, "Idle"], [0.5, "Aim"], [0.5625, "Aim"], [0.625, "Fire"], [0.75, "Fire"],
		[0.8125, "Cooldown"], [1.25, "Cooldown"], [1.375, "Aim"], [1.5, "Idle"]]
	for row in expect:
		var t: float = row[0]
		batch.set_fact(g, hp, t >= 0.5 and t < 1.5)
		batch.advance(t)
		trace.append([t, batch.state_name_of(g)])
	check(trace == expect, "scripted timeline %s" % [trace])

	# The turret driver: Fire entry is reported once, with members fired at that time.
	var st := TurretST.new()
	st.setup(batch, PackedInt32Array([0, 0, 1, 1]), 2, 0.0)
	st.set_has_player(0, true)
	var fired := []
	for i in 16:
		var t := 0.0625 * float(i)
		st.advance(t)
		if st.fire_groups.size() > 0:
			fired.append([t, Array(st.fire_groups)])
	# Idle->Aim at 0, Fire at 0.125, Cooldown at 0.3125, Aim at 0.8125, Fire again at 0.9375.
	check(fired == [[0.125, [0]], [0.9375, [0]]], "fire entries %s" % [fired])
	check(Array(st.members(0)) == [0, 1] and Array(st.members(1)) == [2, 3], "membership")
	check(not st.is_tracking(1) and st.is_tracking(0), "tracking per state")


func _bench(batch: MotionStateBatch) -> void:
	batch.clear_groups()
	batch.add_groups(5000, 0.0)
	var hp := batch.fact_index("HasPlayer")
	for g in 5000:
		batch.set_fact(g, hp, g % 3 != 0)
	var t0 := Time.get_ticks_usec()
	var n := 0
	for i in 100:
		n += batch.advance(0.05 * float(i))
	var per := (Time.get_ticks_usec() - t0) / 100.0
	print("st_batch_test: advance(5000 groups) %.3f ms, %d transitions" % [per / 1000.0, n])
	check(n > 0, "bench transitions")


# --- Luau reference ---------------------------------------------------------------------------

static func _parse_luau(src: String) -> Dictionary:
	var out := {"transitions": {}, "initial": ""}
	var state_re := RegEx.create_from_string("\\[\"(\\w+)\"\\]\\s*=\\s*\\{([^}]*(?:\\}[^}]*?)*?)\\n    \\}")
	var edge_re := RegEx.create_from_string("\\{\"(\\w+)\",\\s*([0-9.]+),\\s*\"(\\w*)\",\\s*(true|false)\\}")
	var table_end := src.find("local initial")
	for m in state_re.search_all(src.substr(0, table_end)):
		var edges := []
		for e in edge_re.search_all(m.get_string(2)):
			edges.append([e.get_string(1), float(e.get_string(2)), e.get_string(3), e.get_string(4) == "true"])
		out.transitions[m.get_string(1)] = edges
	var init_re := RegEx.create_from_string("local initial = \"(\\w+)\"")
	var im := init_re.search(src)
	if im:
		out.initial = im.get_string(1)
	return out


## Port of the generated advance(group, now, facts).
static func _lua_advance(lua: Dictionary, group: Dictionary, now: float, facts: Dictionary) -> void:
	if now < group.entered:
		return
	for edge in lua.transitions[group.state]:
		if now - group.entered >= edge[1] and (edge[2] == "" or (facts.get(edge[2], false) == true) == edge[3]):
			group.state = edge[0]
			group.entered = now
			return
