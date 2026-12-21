extends RefCounted
## Turret side of ST batching: maps turrets to MotionStateBatch groups and turns group state
## changes into turret actions. Game logic, so it lives in the sample, not in the addon.
##
## The graph (Content/StateMachines/KeplerTurret.st.json) is authored in Motion Studio:
##   Idle -> Aim (HasPlayer) -> Fire (after 0.1) -> Cooldown (after 0.17) -> Aim/Idle (after 0.48)
##   any -> Destroyed (Destroyed, priority 10)
## Facts are per group. Members aim individually while their group is not Idle/Destroyed and
## fire together when the group enters Fire.
##
## Destroyed is a group fact: true once the group's live members drop below
## destroyed_fraction of its size. Destroyed has no outgoing edge in the graph, so when
## respawns bring the group back above the line the driver puts it back to the initial state.

var batch: MotionStateBatch
var group_of := PackedInt32Array()
## Groups that entered Fire in the last advance() call.
var fire_groups := PackedInt32Array()
## Groups that entered Destroyed / were revived in the last advance() call.
var destroyed_groups := PackedInt32Array()
var revived_groups := PackedInt32Array()
var destroyed_fraction := 0.25

var _fact_has_player := -1
var _fact_destroyed := -1
var _state_idle := -1
var _state_fire := -1
var _state_destroyed := -1
var _member_begin := PackedInt32Array() # CSR over _members
var _members := PackedInt32Array()
var _alive := PackedInt32Array() # live members per group


func setup(p_batch: MotionStateBatch, p_group_of: PackedInt32Array, group_count: int, now: float) -> void:
	batch = p_batch
	group_of = p_group_of
	_fact_has_player = batch.fact_index("HasPlayer")
	_fact_destroyed = batch.fact_index("Destroyed")
	_state_idle = batch.state_index("Idle")
	_state_fire = batch.state_index("Fire")
	_state_destroyed = batch.state_index("Destroyed")
	if _fact_has_player < 0 or _state_fire < 0:
		push_error("turret ST graph needs a HasPlayer fact and a Fire state")
	batch.clear_groups()
	batch.add_groups(group_count, now)

	var sizes := PackedInt32Array()
	sizes.resize(group_count)
	for g in group_of:
		sizes[g] += 1
	_member_begin.resize(group_count + 1)
	_member_begin[0] = 0
	for g in group_count:
		_member_begin[g + 1] = _member_begin[g] + sizes[g]
	_alive = sizes.duplicate()
	_members.resize(group_of.size())
	var cursor := _member_begin.duplicate()
	for id in group_of.size():
		var g := group_of[id]
		_members[cursor[g]] = id
		cursor[g] += 1


func group_count() -> int:
	return batch.group_count()


func members(group: int) -> PackedInt32Array:
	return _members.slice(_member_begin[group], _member_begin[group + 1])


func member_range(group: int) -> Vector2i:
	return Vector2i(_member_begin[group], _member_begin[group + 1])


func member_at(index: int) -> int:
	return _members[index]


func size_of(group: int) -> int:
	return _member_begin[group + 1] - _member_begin[group]


func alive_in(group: int) -> int:
	return _alive[group]


func on_destroyed(id: int) -> void:
	_alive[group_of[id]] -= 1


func on_respawned(id: int) -> void:
	_alive[group_of[id]] += 1


func is_destroyed_state(group: int) -> bool:
	return batch.state_of(group) == _state_destroyed


func set_has_player(group: int, value: bool) -> void:
	batch.set_fact(group, _fact_has_player, value)


func set_destroyed(group: int, value: bool) -> void:
	batch.set_fact(group, _fact_destroyed, value)


## Members keep tracking targets in Aim / Fire / Cooldown.
func is_tracking(group: int) -> bool:
	var s := batch.state_of(group)
	return s != _state_idle and s != _state_destroyed


func advance(now: float) -> void:
	fire_groups.clear()
	destroyed_groups.clear()
	revived_groups.clear()
	for g in batch.group_count():
		var size := size_of(g)
		var wiped := size > 0 and float(_alive[g]) < destroyed_fraction * float(size)
		set_destroyed(g, wiped)
		if not wiped and batch.state_of(g) == _state_destroyed:
			batch.force_state(g, batch.initial, now)
			revived_groups.append(g)
	batch.advance(now)
	for g in batch.changed:
		var s := batch.state_of(g)
		if s == _state_fire:
			fire_groups.append(g)
		elif s == _state_destroyed:
			destroyed_groups.append(g)


## Group count per state, for the HUD.
func state_histogram() -> PackedInt32Array:
	var h := PackedInt32Array()
	h.resize(batch.state_names.size())
	for s in batch.group_state:
		h[s] += 1
	return h
