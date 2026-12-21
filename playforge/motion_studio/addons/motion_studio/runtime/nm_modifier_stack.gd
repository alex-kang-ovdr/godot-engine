extends RefCounted

# Runtime stack for typed (NM.*) modifiers: OVDR-18047 NM port spec 2026-12-17, sections 2 and 7.
# Shared by the editor preview and the game runtime (both drive character_controller/locomotion).
#
# Hook order per the spec:
#   1. state entry      -> set_modifier_state(name): weight = runsIn(state) ? alpha : 0; any 0 -> >0
#                          change resets every modifier's dynamic state
#   2. full-ragdoll entry tick -> entry_speed_velocity() added to every body (partial ragdoll: none)
#   3. every physics tick while simulating -> before_physics(dt), in file `order`
#   4. pose modifiers   -> evaluate_pose() only while NOT simulating
#
# Modifier implementations register per type (register_type). An implementation is any object with:
#   setup(entry: Dictionary, ctx: Dictionary) -> String   # "" or a warning; non-empty = stays idle
#   reset() -> void
#   before_physics(weight: float, dt: float, ctx: Dictionary) -> void   # physical modifiers
#   evaluate_pose(weight: float, delta: float, ctx: Dictionary) -> void # pose modifiers
# A type without an implementation logs one warning and stays idle.

const Codec := preload("motion_modifiers_codec.gd")
const DT_MIN := 1.0 / 240.0
const DT_MAX := 1.0 / 15.0

static var _registry := {}

var entries: Array[Dictionary] = [] # {id, type, entry, impl, weight, idle}
var state := ""
var warnings: PackedStringArray = []
var resets := 0 # times the dynamic state was reset (diagnostics / tests)
var document_id := ""

static func register_type(type_name: String, factory: Variant) -> void:
	_registry[type_name] = factory

static func unregister_type(type_name: String) -> void:
	_registry.erase(type_name)

static func has_type(type_name: String) -> bool:
	return _registry.has(type_name)

## Parses a modifier document (graph.modifiers.json or flat kawaii_modifiers.json) and builds the stack
## from its typed records. `known_states` (name -> true) enforces the `states` membership rule.
func load_document(doc: Dictionary, known_states: Dictionary = {}, ctx: Dictionary = {}) -> Dictionary:
	var parsed := Codec.parse_document(doc, known_states)
	if parsed.ok:
		configure(parsed, ctx)
	return parsed

func configure(parsed: Dictionary, ctx: Dictionary = {}) -> void:
	entries.clear()
	warnings.clear()
	document_id = str(parsed.get("id", ""))
	var by_id := {}
	for p in parsed.get("passthrough", []):
		by_id[str(p.id)] = p
	var ids: Array = parsed.get("order", [])
	for raw_id in ids:
		var pid := str(raw_id)
		if not by_id.has(pid):
			continue # Kawaii chains run in KawaiiPhysicsModifier
		var p: Dictionary = by_id[pid]
		var rec := {"id": pid, "type": str(p.type), "entry": p, "impl": null, "weight": 0.0, "idle": true}
		var factory = _registry.get(rec.type, null)
		if factory == null:
			_warn("%s (%s): not implemented in Godot yet; the modifier stays idle." % [p.name, rec.type])
		else:
			var impl: Object = factory.new() if (factory is Script or factory is GDScript) else factory.call()
			var problem := ""
			if impl.has_method("setup"):
				problem = str(impl.setup(p, ctx))
			if problem != "":
				_warn(problem)
			else:
				rec.impl = impl
				rec.idle = false
		entries.append(rec)
	var keep := state
	state = ""
	if keep != "":
		set_modifier_state(keep)

func _warn(msg: String) -> void:
	if not warnings.has(msg):
		warnings.append(msg)
		push_warning(msg)

func is_empty() -> bool:
	return entries.is_empty()

## Section 2: recompute weights on every state entry. Returns true when the dynamics were reset.
func set_modifier_state(state_name: String) -> bool:
	state = state_name
	var woke := false
	for rec in entries:
		var w := Codec.modifier_weight(rec.entry, state_name)
		if rec.weight <= 0.0 and w > 0.0:
			woke = true
		rec.weight = w
	if woke:
		reset_dynamics()
	return woke

func reset_dynamics() -> void:
	resets += 1
	for rec in entries:
		if rec.impl != null and rec.impl.has_method("reset"):
			rec.impl.reset()

func weight_of(id: String) -> float:
	for rec in entries:
		if rec.id == id:
			return rec.weight
	return 0.0

static func clamp_dt(dt: float) -> float:
	return clampf(dt, DT_MIN, DT_MAX)

## Section 7 step 3: before every physics step while bodies simulate, in file order.
func before_physics(dt: float, ctx: Dictionary) -> int:
	var step := clamp_dt(dt)
	var ran := 0
	for rec in entries:
		if rec.weight <= 0.0 or rec.impl == null or not rec.impl.has_method("before_physics"):
			continue
		rec.impl.before_physics(rec.weight, step, ctx)
		ran += 1
	return ran

## Section 7 step 4: pose modifiers (Posture, Balance) only while nothing simulates.
func evaluate_pose(delta: float, ctx: Dictionary, simulating: bool) -> int:
	if simulating:
		return 0
	var ran := 0
	for rec in entries:
		if rec.weight <= 0.0 or rec.impl == null or not rec.impl.has_method("evaluate_pose"):
			continue
		rec.impl.evaluate_pose(rec.weight, delta, ctx)
		ran += 1
	return ran

## Section 7 step 2: UE `EntrySpeed` (cm/s along actor +Y in UE axes) as a Godot world velocity (m/s).
## UE +Y maps to Godot -Z through the shared (x, z, -y) conversion, i.e. the actor's forward.
static func entry_speed_velocity(entry_speed_cm_s: float, actor_basis: Basis) -> Vector3:
	if absf(entry_speed_cm_s) <= 0.0:
		return Vector3.ZERO
	var local := Codec.ue_vec_cm_to_godot_m({"x": 0.0, "y": entry_speed_cm_s, "z": 0.0})
	return actor_basis.orthonormalized() * local

## Adds the entry velocity to every simulated body. Returns how many bodies received it.
static func apply_entry_speed(bodies: Dictionary, entry_speed_cm_s: float, actor_basis: Basis) -> int:
	var v := entry_speed_velocity(entry_speed_cm_s, actor_basis)
	if v == Vector3.ZERO:
		return 0
	var n := 0
	for key in bodies:
		var b = bodies[key]
		if b is RigidBody3D:
			b.linear_velocity += v
			n += 1
	return n
