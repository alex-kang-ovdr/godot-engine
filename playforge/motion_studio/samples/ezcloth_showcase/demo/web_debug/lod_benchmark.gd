extends RefCounted
# One controller per viewer. Explicit character LOD input also works without a camera.
const Ten = preload("res://scripts/ten.gd")
const Policy = preload("res://addons/motion_studio_ezcloth/runtime/cloth_lod.gd")
const LABELS := ["Hull 64", "Hull 32", "Hull 16", "Simple", "OFF"]
const WARMUP := 8
const FRAMES := 60

var lod := {"character": 0, "cloth": "auto", "collision": -1, "parts": {}, "parts_available": []}
var triangle_contact := false
var benchmark := {"status": "idle", "progress": 0.0, "rows": []}
var policy := Policy.new()
var groups := {}
var frame := 0
var level := 0
var count := 0
var _times: Array[float] = []
var _totals := {}
var _seen := {}
var _actor := ""

func running() -> bool:
	return benchmark.status == "running"

func bind(live) -> void:
	if _actor != live.character_id:
		_actor = live.character_id
		lod.parts.clear()
		benchmark = {"status": "idle", "progress": 0.0, "rows": []}
	groups.clear()
	var meta: Array = live.get_parts_meta()
	lod.parts_available = meta.slice(1)
	if live.model is Ten:
		for i in live.model.parts.size():
			var part: Dictionary = live.model.parts[i]
			var id := str(live.ten_parts[i].id)
			if part.has("ribbons"):
				for rib in part.ribbons:
					_add(id, rib.cloth)
			else:
				_add(id, part.cloth)
	else:
		_add("main", live.model.cloak_cloth)
		for chain in live.model.strap_chains:
			_add("straps", chain.cloth)
		if live.armor:
			for panel in live.armor.panels:
				if panel.has("cloth"):
					_add(str(panel.kind), panel.cloth)
	apply()

func _add(id: String, cloth) -> void:
	if cloth == null or not cloth.solver:
		return
	if not groups.has(id):
		groups[id] = []
	if not groups[id].has(cloth):
		groups[id].append(cloth)

func apply() -> void:
	policy.global_cloth_override = Policy.AUTO if str(lod.cloth) == "auto" else int(lod.cloth)
	policy.global_collision_override = Policy.AUTO if str(lod.collision) == "auto" else int(lod.collision)
	policy.part_overrides = lod.parts
	for id in groups:
		var levels := policy.resolve_level(lod.character, id)
		var c := int(levels.cloth)
		var k := level if running() else int(levels.collision)
		var opts := policy.settings_for(c)
		for cloth in groups[id]:
			if not cloth.apply_lod_settings(c, k, opts):
				push_error("Cannot apply cloth LOD to " + str(id))
				continue
			cloth.set_triangle_contact(triangle_contact)
			cloth.solver.set_collision_measurement(running())

func set_lod(cmd: Dictionary) -> void:
	if cmd.has("character_lod"):
		lod.character = clampi(int(cmd.character_lod), 0, 4)
	var id := str(cmd.get("part", ""))
	if id != "" and not groups.has(id):
		return
	var dest: Dictionary = lod if id == "" else lod.parts.get(id, {})
	for key in ["cloth", "collision"]:
		var field: String = key + "_lod"
		if not cmd.has(field):
			continue
		var v = cmd[field]
		if str(v) == "inherit" and id != "":
			dest.erase(key)
		elif str(v) == "auto":
			dest[key] = "auto"
		elif (v is int or v is float) and v == int(v):
			dest[key] = clampi(int(v), -1 if key == "collision" else 0, 4)
	if id != "":
		if dest.is_empty():
			lod.parts.erase(id)
		else:
			lod.parts[id] = dest
	apply()

func start(length: int) -> void:
	count = mini(FRAMES + WARMUP, length)
	if count <= WARMUP or groups.is_empty():
		benchmark.status = "error"
		return
	benchmark = {"status": "running", "progress": 0.0, "rows": []}
	level = 0
	_begin_case()

func _begin_case() -> void:
	frame = 0
	_times.clear()
	_seen.clear()
	_totals = {"cloth_ms": 0.0, "collision_ms": 0.0, "contacts": 0, "particles": 0,
		"penetration_mm": 0.0, "gap_sum": 0.0, "samples": 0}
	apply()

func finish(status: String) -> void:
	benchmark.status = status
	apply()

# Measure only fresh native steps. A skipped 15/30 Hz tick costs zero, never
# charge the last solve twice. Geometry audit runs outside both native timers.
func sample() -> void:
	var us := 0.0
	var particles := 0
	for group in groups.values():
		for cloth in group:
			var s: Dictionary = cloth.solver.get_collision_stats()
			particles += int(s.particles)
			var id: int = cloth.solver.get_instance_id()
			if _seen.get(id, -1) == s.serial:
				continue
			_seen[id] = s.serial
			if frame < WARMUP:
				continue
			us += float(s.cloth_us)
			_totals.collision_ms += float(s.collision_us) / 1000.0
			_totals.contacts += int(s.contacts)
			_totals.penetration_mm = maxf(_totals.penetration_mm, s.penetration_mm)
			_totals.gap_sum += s.gap_sum_mm
			_totals.samples += s.samples
	if frame >= WARMUP:
		_times.append(us / 1000.0)
		_totals.cloth_ms += us / 1000.0
		_totals.particles = particles
	frame += 1
	benchmark.progress = (level + float(frame) / count) / LABELS.size()
	if frame < count:
		return
	_times.sort()
	var n := _times.size()
	_totals.label = LABELS[level]
	_totals.cloth_ms /= n
	_totals.collision_ms /= n
	_totals.contacts = float(_totals.contacts) / n
	_totals.p95_ms = _times[ceili(n * 0.95) - 1]
	_totals.gap_mm = _totals.gap_sum / maxi(1, _totals.samples)
	benchmark.rows.append(_totals)
	level += 1
	if level == LABELS.size():
		finish("complete")
	else:
		_begin_case()
