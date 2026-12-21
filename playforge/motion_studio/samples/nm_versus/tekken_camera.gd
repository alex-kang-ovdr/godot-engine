extends RefCounted

# Critically damped Tekken-style dynamic 3D combat camera.
# Uses stable core body anchors (no hand AABB jitter), continuous floating-point
# back-wall yaw clamping, priority-guarded events, and 2nd-order smooth damping.

const MAX_TOTAL_YAW_DEG := 26.0
const ASPECT_RATIO := 1152.0 / 720.0
const BACKWALL_HALF_X := 6.65
const BACKWALL_Z := -4.8

const EVENT_PRIORITY := {
	"NEUTRAL": 0,
	"COMBO_PUNCH": 1,
	"SIDE_PUNISH": 2,
	"JUST_PARRY": 3,
	"GUARD_BREAK": 4,
	"KO_ORBIT": 5,
}

var params: Dictionary = {
	"enabled": true,
	"orbit_yaw_deg": 14.0,
	"zoom_strength": 1.0,
	"dutch_roll_deg": 4.5,
	"slowmo_rate": 0.28,
	"cam_damping": 10.0,
}

var event_name := "NEUTRAL"
var event_timer := 0.0
var event_dur := 0.0
var event_side := 1.0
var event_focus := Vector3.ZERO
var _ko_start_yaw := 0.0
var _ko_end_yaw := 18.0

var _cur_yaw_deg := 0.0
var _cur_fov := 31.0
var _cur_dist := 5.3
var _cur_roll_deg := 0.0
var _cur_pitch_deg := 9.5
var _cur_look := Vector3(0.0, 1.02, 0.0)
var _cur_time_scale := 1.0

var _vel_yaw := 0.0
var _vel_fov := 0.0
var _vel_dist := 0.0
var _vel_roll := 0.0
var _vel_pitch := 0.0
var _vel_look := Vector3.ZERO
var _initialized := false

static func _smooth_damp(cur: float, target: float, vel: float, smooth_time: float, max_speed: float, dt: float) -> Vector2:
	if dt <= 0.0:
		return Vector2(cur, vel)
	var st: float = maxf(0.02, smooth_time)
	var omega: float = 2.0 / st
	var x: float = omega * dt
	var exp_f: float = 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
	var change: float = clampf(cur - target, -max_speed * st, max_speed * st)
	var adj_target: float = cur - change
	var temp: float = (vel + omega * change) * dt
	var new_vel: float = (vel - omega * temp) * exp_f
	var out: float = adj_target + (change + temp) * exp_f
	if (target - cur > 0.0) == (out > target):
		out = target
		new_vel = 0.0
	return Vector2(out, new_vel)

func reset() -> void:
	event_name = "NEUTRAL"
	event_timer = 0.0
	event_dur = 0.0
	event_side = 1.0
	event_focus = Vector3.ZERO
	_ko_start_yaw = 0.0
	_ko_end_yaw = 18.0
	_cur_yaw_deg = 0.0
	_cur_fov = 31.0
	_cur_dist = 5.3
	_cur_roll_deg = 0.0
	_cur_pitch_deg = 9.5
	_cur_look = Vector3(0.0, 1.02, 0.0)
	_cur_time_scale = 1.0
	_vel_yaw = 0.0
	_vel_fov = 0.0
	_vel_dist = 0.0
	_vel_roll = 0.0
	_vel_pitch = 0.0
	_vel_look = Vector3.ZERO
	_initialized = false

func trigger(ev: String, side_sign := 1.0, focus := Vector3.ZERO) -> void:
	var new_prio: int = int(EVENT_PRIORITY.get(ev, 0))
	var cur_prio: int = int(EVENT_PRIORITY.get(event_name, 0))
	if ev != "NEUTRAL" and event_name != "NEUTRAL" and new_prio < cur_prio:
		return
	var s := 1.0 if side_sign >= 0.0 else -1.0
	if ev == event_name and event_name == "KO_ORBIT":
		return
	if ev == event_name and event_name != "NEUTRAL":
		event_timer = minf(event_timer, event_dur * 0.30)
		event_focus = focus
		return
	event_name = ev if EVENT_PRIORITY.has(ev) else "NEUTRAL"
	event_timer = 0.0
	event_side = s
	event_focus = focus
	match event_name:
		"COMBO_PUNCH":
			event_dur = 0.42
		"SIDE_PUNISH":
			event_dur = 0.58
		"JUST_PARRY":
			event_dur = 0.72
		"GUARD_BREAK":
			event_dur = 0.82
		"KO_ORBIT":
			event_dur = 3.50
			_ko_start_yaw = _cur_yaw_deg
			if focus.x > 0.8:
				_ko_end_yaw = 20.0
			elif focus.x < -0.8:
				_ko_end_yaw = -20.0
			else:
				_ko_end_yaw = clampf(_ko_start_yaw + 18.0 * s, -22.0, 22.0)
				if absf(_ko_end_yaw - _ko_start_yaw) < 10.0:
					_ko_end_yaw = -20.0 * (1.0 if _ko_start_yaw >= 0.0 else -1.0)
		_:
			event_dur = 0.0

func _compute_time_scale() -> float:
	if not bool(params.enabled) or event_name == "NEUTRAL":
		return 1.0
	var slow_r: float = clampf(float(params.slowmo_rate), 0.15, 1.0)
	match event_name:
		"SIDE_PUNISH":
			if event_timer < 0.18:
				return lerpf(0.68, 1.0, smoothstep(0.08, 0.18, event_timer))
		"JUST_PARRY":
			if event_timer < 0.24:
				return lerpf(slow_r, 1.0, smoothstep(0.10, 0.24, event_timer))
		"GUARD_BREAK":
			var gb_rate: float = lerpf(slow_r, 0.55, 0.35)
			if event_timer < 0.26:
				return lerpf(gb_rate, 1.0, smoothstep(0.12, 0.26, event_timer))
		"KO_ORBIT":
			if event_timer < 0.85:
				return lerpf(slow_r, 0.65, smoothstep(0.35, 0.85, event_timer))
			return 0.65
	return 1.0

func effective_time_scale() -> float:
	return _cur_time_scale

func _min_safe_distance_pts(pts: PackedVector3Array, look_target: Vector3, cam_dir: Vector3, fov_deg: float) -> float:
	var cam_right: Vector3 = Vector3.UP.cross(cam_dir).normalized()
	if cam_right.is_zero_approx():
		cam_right = Vector3.RIGHT
	var cam_up: Vector3 = cam_dir.cross(cam_right).normalized()
	var tan_v: float = tan(deg_to_rad(fov_deg * 0.5))
	var tan_h: float = tan_v * ASPECT_RATIO
	var pad_h := 0.78
	var pad_v := 0.44
	var pad_w := 0.45
	var max_d := 0.0
	for c in pts:
		var rel: Vector3 = c - look_target
		var w_i: float = rel.dot(cam_dir) + pad_w
		var u_i: float = absf(rel.dot(cam_right)) + pad_h
		var v_i: float = absf(rel.dot(cam_up)) + pad_v
		var req_h: float = u_i / maxf(0.05, tan_h * 0.80)
		var req_v: float = v_i / maxf(0.05, tan_v * 0.78)
		max_d = maxf(max_d, w_i + maxf(req_h, req_v))
	return max_d

func _wall_x_span(yaw_deg: float, look_target: Vector3, ref_dist: float, half_h_rad: float) -> Vector2:
	var yr: float = deg_to_rad(yaw_deg)
	var cam_x: float = look_target.x + ref_dist * sin(yr)
	var dz_wall: float = maxf(0.1, look_target.z + ref_dist * cos(yr) - BACKWALL_Z)
	var x_left: float = cam_x + dz_wall * tan(-yr - half_h_rad)
	var x_right: float = cam_x + dz_wall * tan(-yr + half_h_rad)
	return Vector2(x_left, x_right)

func _clamp_yaw_to_backwall(desired_yaw_deg: float, look_target: Vector3, ref_dist: float, fov_deg: float) -> float:
	var half_h_rad: float = atan(tan(deg_to_rad(fov_deg * 0.5)) * ASPECT_RATIO)
	# x_right(yaw) decreases monotonically as yaw increases -> find yaw_min where x_right <= BACKWALL_HALF_X.
	var lo_r: float = -MAX_TOTAL_YAW_DEG
	var hi_r: float = MAX_TOTAL_YAW_DEG
	if _wall_x_span(lo_r, look_target, ref_dist, half_h_rad).y <= BACKWALL_HALF_X:
		lo_r = -MAX_TOTAL_YAW_DEG
	elif _wall_x_span(hi_r, look_target, ref_dist, half_h_rad).y > BACKWALL_HALF_X:
		lo_r = MAX_TOTAL_YAW_DEG
	else:
		var a := lo_r
		var b := hi_r
		for _it in 14:
			var m: float = 0.5 * (a + b)
			if _wall_x_span(m, look_target, ref_dist, half_h_rad).y > BACKWALL_HALF_X:
				a = m
			else:
				b = m
		lo_r = b

	# x_left(yaw) decreases monotonically as yaw increases -> find yaw_max where x_left >= -BACKWALL_HALF_X.
	var hi_l: float = MAX_TOTAL_YAW_DEG
	if _wall_x_span(hi_l, look_target, ref_dist, half_h_rad).x >= -BACKWALL_HALF_X:
		hi_l = MAX_TOTAL_YAW_DEG
	elif _wall_x_span(-MAX_TOTAL_YAW_DEG, look_target, ref_dist, half_h_rad).x < -BACKWALL_HALF_X:
		hi_l = -MAX_TOTAL_YAW_DEG
	else:
		var a2: float = -MAX_TOTAL_YAW_DEG
		var b2: float = MAX_TOTAL_YAW_DEG
		for _it in 14:
			var m2: float = 0.5 * (a2 + b2)
			if _wall_x_span(m2, look_target, ref_dist, half_h_rad).x < -BACKWALL_HALF_X:
				b2 = m2
			else:
				a2 = m2
		hi_l = a2

	if lo_r > hi_l:
		return clampf(0.5 * (lo_r + hi_l), -MAX_TOTAL_YAW_DEG, MAX_TOTAL_YAW_DEG)
	return clampf(desired_yaw_deg, lo_r, hi_l)

func update(cam: Camera3D, dt_real: float, eve_pts: PackedVector3Array, tachy_pts: PackedVector3Array, axis_yaw_rad: float, shake_offset: Vector3) -> void:
	if not cam:
		return
	var dt := maxf(0.0, dt_real)
	if event_name != "NEUTRAL":
		event_timer += dt
		if event_dur > 0.0 and event_timer >= event_dur:
			if event_name != "KO_ORBIT":
				event_name = "NEUTRAL"
				event_timer = 0.0
				event_dur = 0.0

	_cur_time_scale = _compute_time_scale()

	var all_pts := PackedVector3Array()
	all_pts.append_array(eve_pts)
	all_pts.append_array(tachy_pts)
	var e_pel: Vector3 = eve_pts[1] if eve_pts.size() > 1 else Vector3(-1.0, 0.95, 0.0)
	var t_pel: Vector3 = tachy_pts[1] if tachy_pts.size() > 1 else Vector3(1.0, 0.95, 0.0)
	var mid_pel: Vector3 = (e_pel + t_pel) * 0.5
	var look_target := Vector3(
		clampf(mid_pel.x, -3.5, 3.5),
		clampf(mid_pel.y + 0.14, 0.82, 1.12),
		clampf(mid_pel.z, -1.0, 1.0)
	)

	var enabled: bool = bool(params.enabled)
	var orbit_amp: float = float(params.orbit_yaw_deg)
	var zoom_s: float = float(params.zoom_strength)
	var roll_amp: float = float(params.dutch_roll_deg)
	var damping: float = maxf(2.0, float(params.cam_damping))
	var st_scale: float = clampf(10.0 / damping, 0.55, 2.2)

	var target_yaw_deg := 0.0
	var target_fov := 31.0
	var target_dist := 5.3
	var target_roll_deg := 0.0
	var target_pitch_deg := 9.5

	if enabled:
		var base_axis_deg: float = rad_to_deg(axis_yaw_rad) * 0.55
		target_yaw_deg = base_axis_deg
		var ev_u: float = clampf(event_timer / maxf(0.05, event_dur), 0.0, 1.0) if event_dur > 0.0 else 0.0
		var env: float = smoothstep(0.0, 0.25, ev_u) * (1.0 - smoothstep(0.55, 1.0, ev_u))
		match event_name:
			"COMBO_PUNCH":
				target_yaw_deg += 0.38 * orbit_amp * event_side * env
				target_dist -= 0.65 * zoom_s * env
				target_fov = lerpf(31.0, 29.5, env)
				target_roll_deg = 0.45 * roll_amp * event_side * env
			"SIDE_PUNISH":
				target_yaw_deg += 0.85 * orbit_amp * event_side * env
				target_dist -= 0.80 * zoom_s * env
				target_fov = lerpf(31.0, 29.0, env)
				target_roll_deg = 0.70 * roll_amp * event_side * env
			"JUST_PARRY":
				target_yaw_deg += 1.15 * orbit_amp * event_side * env
				target_dist -= 1.15 * zoom_s * env
				target_fov = lerpf(31.0, 28.5, env)
				target_roll_deg = 1.00 * roll_amp * event_side * env
			"GUARD_BREAK":
				target_yaw_deg += 0.75 * orbit_amp * event_side * env
				target_dist -= 1.25 * zoom_s * env
				target_fov = lerpf(31.0, 28.0, env)
				target_roll_deg = -0.90 * roll_amp * event_side * env
			"KO_ORBIT":
				var ko_u: float = smoothstep(0.0, 1.0, ev_u)
				target_yaw_deg = lerpf(_ko_start_yaw, _ko_end_yaw, ko_u)
				target_dist -= 0.90 * zoom_s * smoothstep(0.0, 0.45, ev_u)
				target_fov = lerpf(31.0, 30.0, smoothstep(0.0, 0.35, ev_u))
				target_roll_deg = 0.85 * roll_amp * event_side * smoothstep(0.0, 0.25, ev_u) * (1.0 - 0.35 * ev_u)
				target_pitch_deg = lerpf(9.5, 12.5, smoothstep(0.0, 0.45, ev_u))
		target_yaw_deg = clampf(target_yaw_deg, -MAX_TOTAL_YAW_DEG, MAX_TOTAL_YAW_DEG)
		var ref_dist: float = clampf(_cur_dist if _initialized else 5.6, 4.5, 8.2)
		target_yaw_deg = _clamp_yaw_to_backwall(target_yaw_deg, look_target, ref_dist, target_fov)

	var yaw_rad: float = deg_to_rad(target_yaw_deg)
	var pitch_rad: float = deg_to_rad(target_pitch_deg)
	var target_dir := Vector3(
		sin(yaw_rad) * cos(pitch_rad),
		sin(pitch_rad),
		cos(yaw_rad) * cos(pitch_rad)
	).normalized()
	var safe_dist: float = _min_safe_distance_pts(all_pts, look_target, target_dir, target_fov)
	target_dist = clampf(maxf(target_dist, safe_dist + 0.15), 4.0, 8.8)

	if not _initialized:
		_initialized = true
		_cur_yaw_deg = target_yaw_deg
		_cur_fov = target_fov
		_cur_dist = target_dist
		_cur_roll_deg = target_roll_deg
		_cur_pitch_deg = target_pitch_deg
		_cur_look = look_target
		_vel_yaw = 0.0
		_vel_fov = 0.0
		_vel_dist = 0.0
		_vel_roll = 0.0
		_vel_pitch = 0.0
		_vel_look = Vector3.ZERO
	else:
		var ry: Vector2 = _smooth_damp(_cur_yaw_deg, target_yaw_deg, _vel_yaw, 0.28 * st_scale, 32.0, dt)
		_cur_yaw_deg = ry.x; _vel_yaw = ry.y

		var d_st: float = (0.22 if target_dist > _cur_dist else 0.34) * st_scale
		var rd: Vector2 = _smooth_damp(_cur_dist, target_dist, _vel_dist, d_st, 2.2, dt)
		_cur_dist = rd.x; _vel_dist = rd.y

		var rf: Vector2 = _smooth_damp(_cur_fov, target_fov, _vel_fov, 0.24 * st_scale, 18.0, dt)
		_cur_fov = rf.x; _vel_fov = rf.y

		var rr: Vector2 = _smooth_damp(_cur_roll_deg, target_roll_deg, _vel_roll, 0.28 * st_scale, 16.0, dt)
		_cur_roll_deg = rr.x; _vel_roll = rr.y

		var rp: Vector2 = _smooth_damp(_cur_pitch_deg, target_pitch_deg, _vel_pitch, 0.28 * st_scale, 18.0, dt)
		_cur_pitch_deg = rp.x; _vel_pitch = rp.y

		var lx: Vector2 = _smooth_damp(_cur_look.x, look_target.x, _vel_look.x, 0.20 * st_scale, 2.8, dt)
		var ly: Vector2 = _smooth_damp(_cur_look.y, look_target.y, _vel_look.y, 0.20 * st_scale, 2.8, dt)
		var lz: Vector2 = _smooth_damp(_cur_look.z, look_target.z, _vel_look.z, 0.20 * st_scale, 2.8, dt)
		_cur_look = Vector3(lx.x, ly.x, lz.x)
		_vel_look = Vector3(lx.y, ly.y, lz.y)

	var cy: float = deg_to_rad(_cur_yaw_deg)
	var cp: float = deg_to_rad(_cur_pitch_deg)
	var cam_dir := Vector3(sin(cy) * cos(cp), sin(cp), cos(cy) * cos(cp)).normalized()

	cam.fov = _cur_fov
	cam.position = _cur_look + cam_dir * _cur_dist + shake_offset
	cam.look_at(_cur_look, Vector3.UP)
	if enabled and absf(_cur_roll_deg) > 0.01:
		cam.rotate_object_local(Vector3.BACK, deg_to_rad(_cur_roll_deg))

func telemetry() -> Dictionary:
	return {
		"event": event_name,
		"yaw_deg": _cur_yaw_deg,
		"fov": _cur_fov,
		"dist": _cur_dist,
		"roll_deg": _cur_roll_deg,
		"time_scale": _cur_time_scale,
		"enabled": bool(params.enabled),
	}
