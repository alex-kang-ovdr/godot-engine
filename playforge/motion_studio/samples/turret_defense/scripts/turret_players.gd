extends RefCounted
## P6 players: 1-4 runners simulated in-process (no nodes, no networking).
##
## Bots follow the UE 4-player rush pattern: each enters from a different side of the grid
## (west, south, east, north, offset lanes), starts START_STAGGER s after the previous one and
## reverses every TURN_PERIOD s. One player can be possessed (driven by input instead).

const MAX_PLAYERS := 4
const SPEED := 9.0
const HUMAN_SPEED := 14.0
const TURN_PERIOD := 3.0
const START_STAGGER := 0.75
const HEIGHT := 1.0
const COLORS := [Color(0.2, 0.6, 1.0), Color(1.0, 0.3, 0.3), Color(0.35, 0.9, 0.35), Color(1.0, 0.85, 0.2)]

var count := 0
var pos := PackedVector3Array()
var dir := PackedVector3Array()
var spawn_pos := PackedVector3Array()
var spawn_dir := PackedVector3Array()
var start_at := PackedFloat64Array()
var turn_at := PackedFloat64Array()
## Index of the possessed player (-1 = all bots) and its move input (xz, length <= 1).
var human := -1
var human_input := Vector3.ZERO

var _bound := 0.0


## extent = grid width; players stay within extent/2 - spacing of the center.
func setup(n: int, extent: float, spacing: float, now: float) -> void:
	count = clampi(n, 1, MAX_PLAYERS)
	var half := extent * 0.5
	_bound = maxf(half - spacing, 0.0)
	var lane := 2.0 * spacing
	var spawns := [
		[Vector3(-half * 0.6, HEIGHT, 0.0), Vector3.RIGHT],
		[Vector3(0.0, HEIGHT, half * 0.6), Vector3.FORWARD],
		[Vector3(half * 0.6, HEIGHT, lane), Vector3.LEFT],
		[Vector3(lane, HEIGHT, -half * 0.6), Vector3.BACK],
	]
	# Resize each packed array directly: putting them in an Array literal would resize copies.
	pos.resize(count)
	dir.resize(count)
	spawn_pos.resize(count)
	spawn_dir.resize(count)
	start_at.resize(count)
	turn_at.resize(count)
	for i in count:
		spawn_pos[i] = spawns[i][0]
		spawn_dir[i] = spawns[i][1]
		pos[i] = spawn_pos[i]
		dir[i] = spawn_dir[i]
		start_at[i] = now + START_STAGGER * i
		turn_at[i] = start_at[i] + TURN_PERIOD
	if human >= count:
		human = -1


func step(delta: float, now: float) -> void:
	for i in count:
		var v: Vector3
		if i == human:
			v = human_input * HUMAN_SPEED
		elif now < start_at[i]:
			continue
		else:
			while now >= turn_at[i]:
				dir[i] = -dir[i]
				turn_at[i] += TURN_PERIOD
			v = dir[i] * SPEED
		var p := pos[i] + v * delta
		p.x = clampf(p.x, -_bound, _bound)
		p.z = clampf(p.z, -_bound, _bound)
		pos[i] = p


## Back to the spawn point; a bot restarts its turn clock (no stagger).
func respawn(i: int, now: float) -> void:
	pos[i] = spawn_pos[i]
	dir[i] = spawn_dir[i]
	start_at[i] = now
	turn_at[i] = now + TURN_PERIOD


## Nearest player to p (xz). among = candidate indices; empty = all players.
func nearest(p: Vector3, among := PackedInt32Array()) -> int:
	var best := -1
	var best_d := INF
	if among.is_empty():
		for i in count:
			var d := Vector2(pos[i].x - p.x, pos[i].z - p.z).length_squared()
			if d < best_d:
				best_d = d
				best = i
	else:
		for i in among:
			var d := Vector2(pos[i].x - p.x, pos[i].z - p.z).length_squared()
			if d < best_d:
				best_d = d
				best = i
	return best
