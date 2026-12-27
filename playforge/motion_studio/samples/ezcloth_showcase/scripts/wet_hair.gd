extends RefCounted
const Profile = preload("res://scripts/ezcloth_profiles/wet.gd")
## 같은 물방울로 인접한 가닥도 젖는다. 강도와 건조 시간은 가닥별로 유지한다.
const HOLD = Profile.HOLD
const DRY = Profile.DRY
const RADIUS = Profile.RADIUS
var wet := 0.0
var _actor
var _cut
var lanes: Array[int] = []
var _amount := PackedFloat32Array()
var _peak := PackedFloat32Array()
var _age := PackedFloat32Array()

func setup(actor, cut) -> void:
	_actor = actor
	_cut = cut
	if cut._is_shogun:
		for sid in actor.get_cut_strip_count():
			if actor.get_cut_strip(sid).hair_lane >= 0:
				lanes.append(sid)
	else:
		lanes.assign(range(actor.hair.strands.size()))
	for values in [_amount, _peak, _age]:
		values.resize(lanes.size())

func reset() -> void:
	wet = 0.0
	_amount.fill(0.0)
	_peak.fill(0.0)
	_age.fill(0.0)
	if _cut._is_shogun:
		for i in lanes.size():
			_actor.get_hair_lane_panel(i).wetness = 0.0
	else:
		_actor.hair.strand_wetness = PackedFloat32Array()

func rows(lane: int) -> int:
	if _cut._is_shogun:
		return 0 if _actor.cut_hair_lanes.has(lane) else int(_actor.get_cut_strip(lanes[lane]).rows)
	return int(_cut._limits.get(lane, _actor.hair.strands[lane].rows))

func strength(lane: int) -> float:
	return _amount[lane]

func soak(lane: int, row: int) -> void:
	if rows(lane) <= row:
		return
	var impact: Vector3 = _cut.center(lanes[lane], row)
	for i in lanes.size():
		var n := rows(i)
		if n < 2:
			continue
		var distance := INF
		for r in range(1, n):
			distance = minf(distance, impact.distance_to(_cut.center(lanes[i], r)))
		if distance >= RADIUS:
			continue
		_amount[i] = minf(1.0, _amount[i] + Profile.SPLASH_GAIN * (1.0 - smoothstep(Profile.FULL_RADIUS, RADIUS, distance)))
		_peak[i] = _amount[i]
		_age[i] = 0.0
		wet = maxf(wet, _amount[i])

func advance(dt: float) -> void:
	wet = 0.0
	for i in lanes.size():
		if _amount[i] <= 0.0:
			continue
		_age[i] += dt
		_amount[i] = _peak[i] * (1.0 - smoothstep(HOLD, HOLD + DRY, _age[i])) if rows(i) >= 2 else 0.0
		wet = maxf(wet, _amount[i])
	if _cut._is_shogun:
		for i in lanes.size():
			_actor.get_hair_lane_panel(i).wetness = _amount[i]
	else:
		_actor.hair.strand_wetness = _amount if wet > 0.0 else PackedFloat32Array()
