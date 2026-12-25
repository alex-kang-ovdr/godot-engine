extends SceneTree

# NM modifier runtime checks (OVDR-18047 NM port spec 2026-12-17, P1: sections 2 and 7).
#   A) stack: per-state weights, 0 -> >0 reset, file-order before_physics, dt clamp, pose skip while
#      simulating, unimplemented type warns once and idles, EntrySpeed axis, Kawaii chain scope
#   B) live character (needs a project with Content/Characters/Orcs_Captain.character.json, e.g.
#      samples/havok_demos): state entry -> weights, full-ragdoll entry adds EntrySpeed to every body,
#      before_physics runs on the ragdoll ticks only, v6 entrySpeed round trip
# Run: godot --headless --path samples/havok_demos --script res://addons/motion_studio/tools/nm_runtime_test.gd

const Stack := preload("res://addons/motion_studio/runtime/nm_modifier_stack.gd")
const Codec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")
const V6 := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
const KAWAII_MOD_PATH := "res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd"
const KAWAII_CODEC_PATH := "res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd"
const Builder := preload("res://addons/motion_studio/map_builder.gd")

class Recorder:
	static var log: Array = []

class MockPhysical:
	var id := ""
	var resets := 0
	func setup(entry: Dictionary, _ctx: Dictionary) -> String:
		id = str(entry.id)
		return ""
	func reset() -> void:
		resets += 1
	func before_physics(weight: float, dt: float, ctx: Dictionary) -> void:
		var anchor_v := Vector3.ZERO
		var bodies: Dictionary = ctx.get("bodies", {})
		var rig = ctx.get("rig", null)
		if rig != null and is_instance_valid(rig.anchor):
			anchor_v = rig.anchor.linear_velocity
		var actor_basis := Basis.IDENTITY
		if ctx.get("actor") is Node3D:
			actor_basis = ctx.actor.global_basis
		Recorder.log.append({"id": id, "w": weight, "dt": dt, "bodies": bodies.size(), "v": anchor_v, "basis": actor_basis})

class MockPose:
	var calls := 0
	func setup(_entry: Dictionary, _ctx: Dictionary) -> String:
		return ""
	func evaluate_pose(_weight: float, _delta: float, _ctx: Dictionary) -> void:
		calls += 1

class MockRefuses:
	func setup(entry: Dictionary, _ctx: Dictionary) -> String:
		return "%s (%s): no LeftUpperArm, RightUpperArm bones in this skeleton; the modifier stays idle." % [entry.name, entry.type]

var _failed := 0
var _passed := 0

func _initialize() -> void:
	run.call_deferred()

func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("PASS: ", msg)
	else:
		_failed += 1
		printerr("FAIL: ", msg)

func _doc(states_a: Variant, states_b: Variant) -> Dictionary:
	var a := {"type": "Test.PhysA", "version": 1, "name": "A", "alpha": 1.0}
	var b := {"type": "Test.PhysB", "version": 1, "name": "B", "alpha": 0.5}
	if states_a != null: a.states = states_a
	if states_b != null: b.states = states_b
	return {"id": "rt", "kind": "Modifiers", "version": 6, "order": ["b", "pose", "a", "nm", "refuse"], "modifiers": {
		"a": a, "b": b,
		"pose": {"type": "Test.Pose", "version": 1, "name": "Pose", "alpha": 0.8, "states": ["Idle"]},
		"nm": {"type": "NM.CoordinatedBalance", "version": 1, "name": "Coord", "states": ["React"]},
		"refuse": {"type": "Test.Refuses", "version": 1, "name": "Arms"},
	}}

func run() -> void:
	Stack.register_type("Test.PhysA", MockPhysical)
	Stack.register_type("Test.PhysB", MockPhysical)
	Stack.register_type("Test.Pose", MockPose)
	Stack.register_type("Test.Refuses", MockRefuses)
	_part_a()
	await _part_b()
	print("NM_RUNTIME_TEST passed=%d failed=%d" % [_passed, _failed])
	if _failed == 0:
		print("ALL_NM_RUNTIME_PASS")
	quit(1 if _failed > 0 else 0)

func _part_a() -> void:
	var known := {"Idle": true, "React": true, "Recover": true}
	var s := Stack.new()
	var parsed := s.load_document(_doc(["React"], null), known)
	_check(parsed.ok and s.entries.size() == 5, "stack builds every typed record in file order (%s)" % parsed.error)
	var ids := []
	for rec in s.entries: ids.append(rec.id)
	_check(ids == ["b", "pose", "a", "nm", "refuse"], "stack order = file order")
	_check(s.warnings.size() == 2, "unimplemented NM type and a refusing setup each warn once (%s)" % str(s.warnings))
	_check(s.entries[3].idle and s.entries[4].idle and not s.entries[0].idle, "idle entries have no implementation")

	s.set_modifier_state("Idle")
	_check(s.weight_of("a") == 0.0 and is_equal_approx(s.weight_of("b"), 0.5) and is_equal_approx(s.weight_of("pose"), 0.8), "Idle weights: A(React)=0, B(all)=alpha, Pose(Idle)=alpha")
	var resets_idle := s.resets
	Recorder.log.clear()
	_check(s.before_physics(1.0 / 60.0, {}) == 1 and Recorder.log[0].id == "b", "Idle physics tick runs only B")
	_check(s.evaluate_pose(1.0 / 60.0, {}, true) == 0, "pose modifiers skipped while simulating")
	_check(s.evaluate_pose(1.0 / 60.0, {}, false) == 1, "pose modifier runs while not simulating")

	var woke := s.set_modifier_state("React")
	_check(woke and s.resets == resets_idle + 1 and s.entries[2].impl.resets >= 1, "A waking up (0 -> 1) resets the stack dynamics")
	_check(not s.set_modifier_state("React"), "re-entering the same state does not reset again")
	Recorder.log.clear()
	s.before_physics(1.0 / 1000.0, {})
	_check(Recorder.log.size() == 2 and Recorder.log[0].id == "b" and Recorder.log[1].id == "a", "React tick runs B then A (file order)")
	_check(is_equal_approx(Recorder.log[0].dt, 1.0 / 240.0), "dt clamps up to 1/240")
	Recorder.log.clear()
	s.before_physics(1.0, {})
	_check(is_equal_approx(Recorder.log[0].dt, 1.0 / 15.0), "dt clamps down to 1/15")
	_check(not s.set_modifier_state("Recover"), "going to a state where something only sleeps does not reset")
	_check(s.weight_of("a") == 0.0 and s.weight_of("pose") == 0.0, "Recover: React- and Idle-scoped modifiers weigh 0")

	_check(not s.load_document(_doc(["Nope"], null), known).ok, "stack refuses a document with an unknown state")
	_check(s.entries.size() == 5, "a refused document keeps the previous stack")

	# EntrySpeed: UE actor +Y -> Godot actor forward (-Z), cm/s -> m/s
	var v0 := Stack.entry_speed_velocity(120.0, Basis.IDENTITY)
	_check(v0.is_equal_approx(Vector3(0, 0, -1.2)), "EntrySpeed 120 cm/s -> (0, 0, -1.2) m/s (%s)" % str(v0))
	var v90 := Stack.entry_speed_velocity(120.0, Basis(Vector3.UP, PI / 2.0))
	_check(v90.is_equal_approx(Vector3(-1.2, 0, 0)), "EntrySpeed follows actor yaw (%s)" % str(v90))
	var bodies := {"a": RigidBody3D.new(), "b": RigidBody3D.new()}
	bodies.a.linear_velocity = Vector3(0, -1, 0)
	_check(Stack.apply_entry_speed(bodies, 120.0, Basis.IDENTITY) == 2 and bodies.a.linear_velocity.is_equal_approx(Vector3(0, -1, -1.2)), "EntrySpeed is added to every body")
	_check(Stack.apply_entry_speed(bodies, 0.0, Basis.IDENTITY) == 0, "EntrySpeed 0 leaves bodies alone")
	for k in bodies: bodies[k].free()

	# Kawaii chain scope (exercised when optional motion_studio_kawaii addon is installed)
	if ResourceLoader.exists(KAWAII_MOD_PATH) and ResourceLoader.exists(KAWAII_CODEC_PATH):
		var kc := load(KAWAII_CODEC_PATH)
		var km_script := load(KAWAII_MOD_PATH)
		if kc != null and kc.has_method("register_with_core"):
			kc.register_with_core()
		var skel := Skeleton3D.new()
		skel.add_bone("Root")
		skel.add_bone("C0")
		skel.set_bone_parent(1, 0)
		skel.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3(0.1, 0, 0)))
		skel.add_bone("C1")
		skel.set_bone_parent(2, 1)
		skel.set_bone_rest(2, Transform3D(Basis.IDENTITY, Vector3(0.1, 0, 0)))
		var km: Node = km_script.new()
		skel.add_child(km)
		root.add_child(skel)
		var kp := Codec.parse_document({"schemaVersion": 6, "modifiers": [
			{"id": "hair", "name": "Hair", "rootBone": "C0"},
			{"id": "tail", "name": "Tail", "rootBone": "C0", "states": ["React"]},
		]}, known)
		km.set_modifiers(kp.modifiers)
		_check(km._chain_in_scope(kp.modifiers[1]), "Kawaii: no state yet -> every chain runs")
		km.set_modifier_state("Idle")
		_check(km._chain_in_scope(kp.modifiers[0]) and not km._chain_in_scope(kp.modifiers[1]), "Kawaii Idle: unscoped runs, React-scoped sleeps")
		for c in km._chains: c.initialized = true
		km.set_modifier_state("React")
		_check(km._chains.size() == 2 and km._chains[0].initialized and not km._chains[1].initialized, "Kawaii: chain waking in React restarts from the pose; running chain untouched")
		skel.queue_free()
	else:
		print("SKIP: motion_studio_kawaii not installed; skipping Kawaii chain scope check")

	# v6 state codec keeps EntrySpeed in UE units
	var g := V6.v6_st_and_layout_to_graph({"initial": "Idle", "states": {"r": {"name": "React", "entrySpeed": 120}, "i": {"name": "Idle"}}, "transitions": {}})
	_check(is_equal_approx(float(g.nodes.r.get("entry_speed", 0.0)), 120.0) and not g.nodes.i.has("entry_speed"), "st entrySpeed -> graph node entry_speed (cm/s)")
	var back: Dictionary = V6.graph_to_v6_st_and_layout(g, "x", "x").st
	_check(is_equal_approx(float(back.states.r.get("entrySpeed", 0.0)), 120.0) and not back.states.i.has("entrySpeed"), "graph -> st writes entrySpeed only when non-zero")

func _part_b() -> void:
	var char_path := "res://Content/Characters/Orcs_Captain.character.json"
	if not FileAccess.file_exists(char_path):
		print("SKIP: live ragdoll part needs %s (run with --path samples/havok_demos)" % char_path)
		return
	var world := Node3D.new()
	root.add_child(world)
	var b := Builder.new()
	b.add_floor(world)
	b.add_light(world)
	b.add_camera(world)
	var lv: Dictionary = b.load_v6_character(world, char_path)
	_check(bool(lv.get("ok", false)) and str(b.actor.physics_asset) != "", "Orcs_Captain loads with its ragdoll (%s)" % b.error)
	if not bool(lv.get("ok", false)):
		return
	var actor = b.actor
	actor.graph.nodes.Ragdoll.entry_speed = 300.0 # 3 m/s along the actor's forward
	var mres: Dictionary = actor.load_modifier_document({"id": "orc", "kind": "Modifiers", "version": 6, "order": ["phys", "always"], "modifiers": {
		"phys": {"type": "Test.PhysA", "version": 1, "name": "RagdollOnly", "states": ["Ragdoll"]},
		"always": {"type": "Test.PhysB", "version": 1, "name": "Always", "alpha": 0.5},
	}})
	_check(mres.ok and actor.nm_stack.entries.size() == 2, "actor accepts a modifier document scoped to its states (%s)" % mres.get("error", ""))
	_check(not actor.load_modifier_document({"kind": "Modifiers", "version": 6, "modifiers": {"x": {"type": "Test.PhysA", "states": ["React"]}}}).ok, "actor rejects a scope naming a state its graph lacks")
	Recorder.log.clear()
	actor.start()
	for _i in 10:
		await physics_frame
	_check(actor.modifier_state_name() == "Idle" and actor.nm_stack.weight_of("phys") == 0.0 and is_equal_approx(actor.nm_stack.weight_of("always"), 0.5), "Idle entry: ragdoll-scoped modifier weighs 0")
	_check(Recorder.log.is_empty(), "no before_physics while the character is animated (%d calls)" % Recorder.log.size())
	var resets_before: int = actor.nm_stack.resets
	actor.raise_live_event("FallEv")
	actor.set_key("Z", true)
	var entered := false
	for _i in 60:
		await physics_frame
		if str(actor.state) == "Ragdoll":
			entered = true
			break
	actor.set_key("Z", false)
	_check(entered, "character enters the full-ragdoll state (state=%s)" % str(actor.state))
	if not entered:
		return
	for _i in 3:
		await physics_frame
	_check(actor.nm_stack.weight_of("phys") == 1.0 and actor.nm_stack.resets == resets_before + 1, "Ragdoll entry: scoped modifier wakes and resets the stack once")
	_check(not actor.physical.bodies.is_empty(), "ragdoll bodies exist (%d)" % actor.physical.bodies.size())
	var first_a := {}
	var b_calls := 0
	for e in Recorder.log:
		if e.id == "phys" and first_a.is_empty(): first_a = e
		if e.id == "always": b_calls += 1
	_check(not first_a.is_empty() and first_a.bodies == actor.physical.bodies.size(), "before_physics runs on ragdoll ticks with every body in context")
	_check(b_calls > 0 and Recorder.log[0].id == "phys", "file order holds on the live path (phys before always)")
	_check(not first_a.is_empty() and is_equal_approx(first_a.dt, 1.0 / float(Engine.physics_ticks_per_second)), "live dt = physics step (%s)" % str(first_a.get("dt")))
	if not first_a.is_empty():
		var fwd: Vector3 = -(first_a.basis as Basis).z
		var along := (first_a.v as Vector3).dot(fwd)
		_check(along > 2.5 and along < 3.5, "entry tick: anchor carries EntrySpeed along the actor forward (%.3f m/s, expect ~3)" % along)
	world.queue_free()
