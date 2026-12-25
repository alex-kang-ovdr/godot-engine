extends RefCounted
## P5 combat rules for the turret demo (sample game logic, no rendering).
##
##   turret hull   max_hp per kind (Kepler health 100). Destroyed at 0 -> TurretField.destroy
##                 (swap-remove, visible_instance_count shrinks); back after TURRET_RESPAWN s.
##   turret salvo  hits the runner it fired at if within the kind's weapon_range at fire time
##                 (salvo_damage = Kepler DAMAGE x barrels; no projectile flight).
##   runners       RUNNER_FIRE_RATE shots/s at the nearest live turret within RUNNER_RANGE,
##                 RUNNER_DAMAGE to it, RUNNER_SPLASH to live turrets within SPLASH_RADIUS.
##                 At 0 hp a runner respawns at its spawn point with full hp.
##
## Turrets sit on the demo grid (id = row * cols + col), so range queries scan grid cells
## instead of every turret. Events of the last step are listed in destroyed_now /
## respawned_now for the ST layer (group Destroyed fact).

const TURRET_RESPAWN := 40.0
const RUNNER_HP := 20000.0 # demo value: two runners against thousands of turrets
const RUNNER_RANGE := 30.0
const RUNNER_FIRE_RATE := 4.0
const RUNNER_DAMAGE := 60.0
const RUNNER_SPLASH := 30.0
const SPLASH_RADIUS := 6.0

var field: Node3D
var hp := PackedFloat32Array()
var destroyed_now := PackedInt32Array()
var respawned_now := PackedInt32Array()

var runner_hp := PackedFloat32Array()
var runner_cool := PackedFloat32Array()
var runner_deaths := PackedInt32Array()
## Last shot per runner: target id (-1 = none) and time, for tracers.
var runner_shot_target := PackedInt32Array()
var runner_shot_time := PackedFloat64Array()

var kills := 0
var damage_to_runners := 0.0

var _cols := 1
var _spacing := 1.0
var _origin := Vector2.ZERO # world xz of cell (0, 0)
var _respawn_ids := PackedInt32Array() # FIFO, constant delay keeps it time-ordered
var _respawn_at := PackedFloat64Array()
var _respawn_head := 0


## cols/spacing/origin describe the grid turret i was placed on (col = i % cols, row = i / cols).
func setup(p_field: Node3D, cols: int, spacing: float, origin: Vector2, runner_count: int) -> void:
	field = p_field
	_cols = cols
	_spacing = spacing
	_origin = origin
	var n: int = field.count()
	hp.resize(n)
	for id in n:
		hp[id] = field.model_of(id).max_hp
	_respawn_ids.clear()
	_respawn_at.clear()
	_respawn_head = 0
	runner_hp.resize(runner_count)
	runner_hp.fill(RUNNER_HP)
	runner_cool.resize(runner_count)
	runner_cool.fill(0.0)
	runner_deaths.resize(runner_count)
	runner_deaths.fill(0)
	runner_shot_target.resize(runner_count)
	runner_shot_target.fill(-1)
	runner_shot_time.resize(runner_count)
	runner_shot_time.fill(-1.0e6)
	kills = 0
	damage_to_runners = 0.0
	destroyed_now.clear()
	respawned_now.clear()


## Call once per frame before gameplay uses destroyed_now / respawned_now.
func begin_step(now: float) -> void:
	destroyed_now.clear()
	respawned_now.clear()
	while _respawn_head < _respawn_ids.size() and _respawn_at[_respawn_head] <= now:
		var id := _respawn_ids[_respawn_head]
		_respawn_head += 1
		hp[id] = field.model_of(id).max_hp
		if field.respawn(id, randf_range(-PI, PI)):
			respawned_now.append(id)
	if _respawn_head > 1024 and _respawn_head * 2 > _respawn_ids.size():
		_respawn_ids = _respawn_ids.slice(_respawn_head)
		_respawn_at = _respawn_at.slice(_respawn_head)
		_respawn_head = 0


func damage_turret(id: int, amount: float, now: float) -> bool:
	if not field.is_alive(id):
		return false
	hp[id] -= amount
	if hp[id] > 0.0:
		return false
	field.destroy(id)
	destroyed_now.append(id)
	_respawn_ids.append(id)
	_respawn_at.append(now + TURRET_RESPAWN)
	kills += 1
	return true


## Live turrets whose mount is within radius of p (xz), via the grid cells around p.
func turrets_near(p: Vector3, radius: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	var n: int = field.count()
	var rows := (n + _cols - 1) / _cols
	var c := Vector2(p.x, p.z) - _origin
	var r_cells := int(ceil(radius / _spacing))
	var cx := int(round(c.x / _spacing))
	var cz := int(round(c.y / _spacing))
	var r2 := radius * radius
	for row in range(maxi(cz - r_cells, 0), mini(cz + r_cells, rows - 1) + 1):
		for col in range(maxi(cx - r_cells, 0), mini(cx + r_cells, _cols - 1) + 1):
			var id := row * _cols + col
			if id >= n or not field.is_alive(id):
				continue
			var q: Vector3 = field.pivot_of(id)
			if Vector2(q.x - p.x, q.z - p.z).length_squared() <= r2:
				out.append(id)
	return out


func nearest_turret(p: Vector3, radius: float) -> int:
	var best := -1
	var best_d := INF
	for id in turrets_near(p, radius):
		var q: Vector3 = field.pivot_of(id)
		var d := Vector2(q.x - p.x, q.z - p.z).length_squared()
		if d < best_d:
			best_d = d
			best = id
	return best


## Runner weapons. positions[r] is runner r's world position.
func step_runners(positions: Array, delta: float, now: float) -> void:
	for r in positions.size():
		runner_cool[r] -= delta
		if runner_cool[r] > 0.0:
			continue
		var p: Vector3 = positions[r]
		var target := nearest_turret(p, RUNNER_RANGE)
		if target < 0:
			continue
		runner_cool[r] = 1.0 / RUNNER_FIRE_RATE
		runner_shot_target[r] = target
		runner_shot_time[r] = now
		var at: Vector3 = field.pivot_of(target)
		damage_turret(target, RUNNER_DAMAGE, now)
		for id in turrets_near(at, SPLASH_RADIUS):
			if id != target:
				damage_turret(id, RUNNER_SPLASH, now)


## A turret salvo aimed at runner r (runner at p). Returns true if it hit.
## Callers decide when a turret fires; this only applies the range check and damage.
func turret_salvo(id: int, r: int, p: Vector3) -> bool:
	var m: Resource = field.model_of(id)
	var q: Vector3 = field.pivot_of(id)
	if Vector2(q.x - p.x, q.z - p.z).length_squared() > m.weapon_range * m.weapon_range:
		return false
	var dmg: float = m.salvo_damage()
	runner_hp[r] -= dmg
	damage_to_runners += dmg
	return true


## Returns the runners that died since the last call (hp restored; caller moves them).
func take_downed_runners() -> PackedInt32Array:
	var out := PackedInt32Array()
	for r in runner_hp.size():
		if runner_hp[r] <= 0.0:
			runner_hp[r] = RUNNER_HP
			runner_deaths[r] += 1
			out.append(r)
	return out


func pending_respawns() -> int:
	return _respawn_ids.size() - _respawn_head
