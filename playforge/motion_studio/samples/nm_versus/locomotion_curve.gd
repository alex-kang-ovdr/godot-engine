extends RefCounted

# Cumulative metres along the action axis, sampled at the source clip's frame rate.
# The first/last gameplay samples may fall between source frames.
var _distance := PackedFloat64Array()
var _fps: float
var _start: float
var _span: float
var _origin: float
var _stride: float
var _loop: bool

func _sample(t: float) -> float:
	var frame := clampf(t * _fps, 0.0, _distance.size() - 1)
	var i := floori(frame)
	return lerpf(_distance[i], _distance[mini(i + 1, _distance.size() - 1)], frame - i)

func position_at(elapsed: float) -> float:
	if not _loop:
		return _sample(_start + clampf(elapsed, 0.0, _span)) - _origin
	var cycles := floorf(elapsed / _span)
	return cycles * _stride + _sample(_start + fposmod(elapsed, _span)) - _origin

func bake(node: Dictionary, clip: Dictionary, avatar) -> void:
	_fps = clip.fps
	_start = node.clip_start
	_span = node.clip_end - _start
	_loop = node.loop
	var frames: Array = clip.frames
	var first := floori(_start * _fps)
	var last := mini(ceili(node.clip_end * _fps), frames.size() - 1)
	_distance.resize(last + 1)
	var lateral := node.has("side_vel")
	var direction := signf(float(node.side_vel if lateral else node.move_vel))
	# The export stores pelvis travel in rm and the centred Root offset in rp.
	# Adding the offset change back removes pelvis sway from authored root travel.
	if not lateral:
		for i in range(first + 1, last + 1):
			var dz: float = frames[i].rp.z - frames[i - 1].rp.z
			_distance[i] = _distance[i - 1] + float(frames[i].rm) + dz
	if lateral or (_sample(node.clip_end) - _sample(_start)) * direction < 0.01:
		_bake_in_place(avatar, clip, first, last, lateral, direction)
	_origin = _sample(_start)
	_stride = _sample(node.clip_end) - _origin

func _bake_in_place(avatar, clip: Dictionary, first: int, last: int, lateral: bool, direction: float) -> void:
	# Reconstruct the missing translation once at setup. Blend support between
	# the feet over 8 cm of height difference to avoid a snap at foot exchange.
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	for i in range(first, last + 1):
		var frame: Dictionary = clip.frames[i].duplicate()
		frame.bones = clip.bones
		var pts: Dictionary = avatar.apply_animation_pose(frame, 0.0, 0.0)
		var left: Vector3 = (pts.LeftFoot + pts.LeftToe) * 0.5
		var right: Vector3 = (pts.RightFoot + pts.RightToe) * 0.5
		if i > first:
			var height_diff := (prev_r.y + right.y - prev_l.y - left.y) * 0.5
			var support := clampf(0.5 + height_diff / 0.08, 0.0, 1.0)
			var travel := (prev_r - right).lerp(prev_l - left, support)
			# Rig +X points left. Reject recovery in the opposite direction
			# and bound spikes from a fast foot swing during airborne frames.
			var along := (-travel.x if lateral else travel.z) * direction
			_distance[i] = _distance[i - 1] + direction * clampf(along, 0.0, 6.0 / _fps)
		prev_l = left
		prev_r = right
