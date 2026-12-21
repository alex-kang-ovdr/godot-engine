extends RefCounted

const SbMotion = preload("sb_motion.gd")
const LocomotionCurve = preload("locomotion_curve.gd")

# Data-driven, cross-fading Motion Graph for 1v1 fighting gameplay.
# All clip_start/clip_end windows are grounded in extracted PSA peak-velocity telemetry.

var role := "eve"
var motions: SbMotion
var nodes: Dictionary = {}
var root_motion_enabled := true
var tuning: Dictionary = {
	"anim_speed": 1.15,
	"blend_scale": 1.00,
	"cancel_open_shift": 0.00,
	"parry_window": 0.16,
	"hitstop_scale": 1.00,
	"root_motion_scale": 0.85,
}

var state := "Idle"
var node_time := 0.0
var blend_time := 1.0
var blend_dur := 0.08
var _prev_pose: Dictionary = {}
var _last_pose: Dictionary = {}
var _prev_clip_t := 0.0
var _buf_action := ""
var _buf_timer := 0.0
var _hit_confirmed := false
var history: PackedStringArray = PackedStringArray()

static func _eve_nodes() -> Dictionary:
	return {
		"Idle": {"clip": "eve/Eve_Sword_Beta_Idle", "loop": true, "clip_start": 0.0, "clip_end": 3.33, "speed": 1.0, "blend_in": 0.12},
		"WalkFwd": {"clip": "eve/Proto_Lockon_Walk_Forward", "loop": true, "clip_start": 0.0, "clip_end": 1.20, "speed": 1.15, "blend_in": 0.10, "move_vel": 2.35},
		"WalkBack": {"clip": "eve/Proto_Lockon_Walk_Backward", "loop": true, "clip_start": 0.0, "clip_end": 1.20, "speed": 1.10, "blend_in": 0.10, "move_vel": -1.85},
		"EvadeFwd": {"clip": "eve/Proto_Lockon_Evade_Forward", "loop": false, "clip_start": 0.0, "clip_end": 0.62, "speed": 1.15, "blend_in": 0.06, "iframe": [0.04, 0.30], "move_vel": 4.4, "vel_window": [0.02, 0.42], "cancel": [0.30, 0.54], "stamina_cost": 18.0, "snappy_blend": true},
		"EvadeBack": {"clip": "eve/Proto_Lockon_Evade_Backward", "loop": false, "clip_start": 0.0, "clip_end": 0.62, "speed": 1.15, "blend_in": 0.06, "iframe": [0.04, 0.30], "move_vel": -4.0, "vel_window": [0.02, 0.42], "cancel": [0.32, 0.54], "stamina_cost": 16.0, "snappy_blend": true},
		"SidestepIn": {"clip": "eve/Proto_Lockon_Evade_Left", "loop": false, "clip_start": 0.0, "clip_end": 0.56, "speed": 1.20, "blend_in": 0.05, "sidestep_win": [0.04, 0.34], "side_vel": -2.9, "vel_window": [0.02, 0.40], "cancel": [0.22, 0.50], "stamina_cost": 12.0, "snappy_blend": true},
		"SidestepOut": {"clip": "eve/Proto_Lockon_Evade_Right", "loop": false, "clip_start": 0.0, "clip_end": 0.56, "speed": 1.20, "blend_in": 0.05, "sidestep_win": [0.04, 0.34], "side_vel": 2.9, "vel_window": [0.02, 0.40], "cancel": [0.22, 0.50], "stamina_cost": 12.0, "snappy_blend": true},
		"Light1": {"clip": "eve/P_Eve_Sword_Normal_LightAttack1_Connect1_Rfront", "loop": false, "clip_start": 0.0, "clip_end": 0.78, "speed": 1.25, "blend_in": 0.06, "active": [0.08, 0.28], "cancel": [0.22, 0.56], "dmg": 9.0, "posture": 14.0, "push": 0.22, "hitstop": 0.045, "reach": 2.05, "level": "light", "next_light": "Light2", "next_heavy": "Heavy", "attack": true, "tracking": true, "snappy_blend": true, "stamina_cost": 8.0},
		"Light2": {"clip": "eve/P_Eve_Sword_Normal_LIghtAttack2_2", "loop": false, "clip_start": 0.55, "clip_end": 1.38, "speed": 1.25, "blend_in": 0.06, "active": [0.18, 0.38], "cancel": [0.28, 0.60], "dmg": 11.0, "posture": 16.0, "push": 0.26, "hitstop": 0.050, "reach": 2.15, "level": "light", "next_light": "Light3", "next_heavy": "Heavy", "attack": true, "tracking": true, "snappy_blend": true, "stamina_cost": 10.0},
		"Light3": {"clip": "eve/P_Eve_Sword_Normal_LIghtAttack3_2", "loop": false, "clip_start": 0.25, "clip_end": 1.25, "speed": 1.20, "blend_in": 0.06, "active": [0.24, 0.46], "cancel": [0.54, 0.78], "evade_only_cancel": true, "dmg": 16.0, "posture": 24.0, "push": 0.42, "hitstop": 0.068, "reach": 2.25, "level": "heavy", "attack": true, "tracking": false, "snappy_blend": true, "stamina_cost": 14.0},
		"Heavy": {"clip": "eve/Eve_Sword_CrescentSlash", "loop": false, "clip_start": 0.15, "clip_end": 1.35, "speed": 1.18, "blend_in": 0.08, "active": [0.26, 0.52], "cancel": [0.68, 0.94], "evade_only_cancel": true, "dmg": 24.0, "posture": 42.0, "push": 0.58, "hitstop": 0.080, "reach": 2.40, "level": "heavy", "attack": true, "tracking": false, "snappy_blend": true, "stamina_cost": 22.0},
		"DashAttack": {"clip": "eve/P_Eve_Sword_Normal_DashAttackCombo2", "loop": false, "clip_start": 0.65, "clip_end": 1.55, "speed": 1.20, "blend_in": 0.06, "active": [0.22, 0.44], "cancel": [0.46, 0.72], "dmg": 14.0, "posture": 22.0, "push": 0.36, "hitstop": 0.058, "reach": 2.30, "level": "light", "next_light": "Light2", "next_heavy": "Heavy", "move_vel": 2.2, "vel_window": [0.02, 0.32], "attack": true, "tracking": false, "snappy_blend": true, "stamina_cost": 14.0},
		"ParryCounter": {"clip": "eve/P_Eve_Sword_JustParry_StrongAttack1", "loop": false, "clip_start": 0.95, "clip_end": 1.95, "speed": 1.25, "blend_in": 0.04, "active": [0.20, 0.44], "cancel": [0.58, 0.78], "evade_only_cancel": true, "dmg": 26.0, "posture": 38.0, "push": 0.55, "hitstop": 0.085, "reach": 2.45, "level": "counter", "attack": true, "tracking": false, "snappy_blend": true, "stamina_cost": 0.0},
		"GuardHold": {"clip": "eve/Eve_Sword_DoubleParry_Loop", "loop": true, "clip_start": 0.0, "clip_end": 0.70, "speed": 1.0, "blend_in": 0.07},
		"GuardHit": {"clip": "eve/P_Eve_Guard_Hit_Strong_Back", "loop": false, "clip_start": 0.0, "clip_end": 0.52, "speed": 1.30, "blend_in": 0.04, "cancel": [0.28, 0.40], "snappy_blend": true},
		"JustParry": {"clip": "eve/P_Eve_Sword_Normal_JustParryLeft", "loop": false, "clip_start": 0.0, "clip_end": 0.62, "speed": 1.35, "blend_in": 0.04, "cancel": [0.08, 0.45], "parry_counter": true, "snappy_blend": true},
		"HitLight": {"clip": "eve/Result_Hit_Stand_Light_Bw", "loop": false, "clip_start": 0.0, "clip_end": 0.58, "speed": 1.35, "blend_in": 0.04, "reaction": true, "snappy_blend": true},
		"HitHeavy": {"clip": "eve/Result_Hit_Stand_Strong_Bw", "loop": false, "clip_start": 0.0, "clip_end": 0.88, "speed": 1.25, "blend_in": 0.05, "reaction": true, "snappy_blend": true},
		"ParryStagger": {"clip": "eve/Result_Hit_JustParry", "loop": false, "clip_start": 0.0, "clip_end": 1.05, "speed": 1.25, "blend_in": 0.05, "reaction": true, "snappy_blend": true},
		"Groggy": {"clip": "eve/Result_Groggy_Start", "loop": false, "clip_start": 0.0, "clip_end": 0.83, "hold_dur": 1.25, "speed": 1.0, "blend_in": 0.07, "reaction": true, "snappy_blend": true},
		"KnockDown": {"clip": "eve/Result_State_KnockDown_S_Bw", "loop": false, "clip_start": 0.0, "clip_end": 2.45, "speed": 1.15, "blend_in": 0.08, "clamp_end": true, "reaction": true, "snappy_blend": true},
	}

static func _tachy_nodes() -> Dictionary:
	return {
		"Idle": {"clip": "tachy/P_Eve_Tachy_Idle", "loop": true, "clip_start": 0.0, "clip_end": 5.00, "speed": 1.0, "blend_in": 0.12},
		"WalkFwd": {"clip": "tachy/P_Eve_Tachy_Battle_Walk", "loop": true, "clip_start": 0.0, "clip_end": 1.20, "speed": 1.15, "blend_in": 0.10, "move_vel": 2.30},
		"WalkBack": {"clip": "tachy/M_Tachy_Caution_Bw", "loop": true, "clip_start": 0.0, "clip_end": 1.60, "speed": 1.10, "blend_in": 0.10, "move_vel": -1.80},
		"EvadeFwd": {"clip": "tachy/M_Tachy_Dash", "loop": false, "clip_start": 1.05, "clip_end": 1.75, "speed": 1.20, "blend_in": 0.06, "iframe": [0.04, 0.30], "move_vel": 4.6, "vel_window": [0.02, 0.42], "cancel": [0.30, 0.56], "stamina_cost": 18.0, "snappy_blend": true},
		"EvadeBack": {"clip": "tachy/M_Tachy_BackDashChain", "loop": false, "clip_start": 0.50, "clip_end": 1.18, "speed": 1.20, "blend_in": 0.06, "iframe": [0.04, 0.30], "move_vel": -4.1, "vel_window": [0.02, 0.42], "cancel": [0.32, 0.56], "stamina_cost": 16.0, "snappy_blend": true},
		"SidestepIn": {"clip": "tachy/M_Tachy_Caution_Lw", "loop": false, "clip_start": 0.0, "clip_end": 0.62, "speed": 1.25, "blend_in": 0.05, "sidestep_win": [0.04, 0.34], "side_vel": -2.9, "vel_window": [0.02, 0.40], "cancel": [0.22, 0.50], "stamina_cost": 12.0, "snappy_blend": true},
		"SidestepOut": {"clip": "tachy/M_Tachy_Caution_Rw", "loop": false, "clip_start": 0.0, "clip_end": 0.62, "speed": 1.25, "blend_in": 0.05, "sidestep_win": [0.04, 0.34], "side_vel": 2.9, "vel_window": [0.02, 0.40], "cancel": [0.22, 0.50], "stamina_cost": 12.0, "snappy_blend": true},
		"Light1": {"clip": "tachy/P_Eve_Tachy_Normal_LightAttack1", "loop": false, "clip_start": 0.10, "clip_end": 0.92, "speed": 1.25, "blend_in": 0.06, "active": [0.16, 0.36], "cancel": [0.28, 0.58], "dmg": 9.0, "posture": 14.0, "push": 0.22, "hitstop": 0.045, "reach": 2.10, "level": "light", "next_light": "Light2", "next_heavy": "Heavy", "attack": true, "tracking": true, "snappy_blend": true, "stamina_cost": 8.0},
		"Light2": {"clip": "tachy/P_Eve_Tachy_Normal_LightAttack2", "loop": false, "clip_start": 0.10, "clip_end": 0.94, "speed": 1.25, "blend_in": 0.06, "active": [0.15, 0.35], "cancel": [0.26, 0.58], "dmg": 11.0, "posture": 16.0, "push": 0.26, "hitstop": 0.050, "reach": 2.15, "level": "light", "next_light": "Light3", "next_heavy": "Heavy", "attack": true, "tracking": true, "snappy_blend": true, "stamina_cost": 10.0},
		"Light3": {"clip": "tachy/P_Eve_Tachy_Normal_LightAttack3", "loop": false, "clip_start": 0.25, "clip_end": 1.25, "speed": 1.20, "blend_in": 0.06, "active": [0.26, 0.48], "cancel": [0.56, 0.80], "evade_only_cancel": true, "dmg": 16.0, "posture": 24.0, "push": 0.42, "hitstop": 0.068, "reach": 2.28, "level": "heavy", "attack": true, "tracking": false, "snappy_blend": true, "stamina_cost": 14.0},
		"Heavy": {"clip": "tachy/M_Tachy_StrongSlash", "loop": false, "clip_start": 1.35, "clip_end": 2.55, "speed": 1.18, "blend_in": 0.08, "active": [0.24, 0.50], "cancel": [0.68, 0.94], "evade_only_cancel": true, "dmg": 24.0, "posture": 42.0, "push": 0.58, "hitstop": 0.080, "reach": 2.42, "level": "heavy", "attack": true, "tracking": false, "snappy_blend": true, "stamina_cost": 22.0},
		"DashAttack": {"clip": "tachy/P_Eve_Tachy_Normal_DashAttack1", "loop": false, "clip_start": 0.70, "clip_end": 1.60, "speed": 1.20, "blend_in": 0.06, "active": [0.20, 0.42], "cancel": [0.46, 0.72], "dmg": 14.0, "posture": 22.0, "push": 0.36, "hitstop": 0.058, "reach": 2.30, "level": "light", "next_light": "Light2", "next_heavy": "Heavy", "move_vel": 3.4, "vel_window": [0.02, 0.36], "attack": true, "tracking": false, "snappy_blend": true, "stamina_cost": 14.0},
		"ParryCounter": {"clip": "tachy/M_Tachy_ParrySlash", "loop": false, "clip_start": 2.55, "clip_end": 3.55, "speed": 1.25, "blend_in": 0.04, "active": [0.22, 0.46], "cancel": [0.58, 0.78], "evade_only_cancel": true, "dmg": 26.0, "posture": 38.0, "push": 0.55, "hitstop": 0.085, "reach": 2.45, "level": "counter", "attack": true, "tracking": false, "snappy_blend": true, "stamina_cost": 0.0},
		"GuardHold": {"clip": "tachy/P_Eve_Tachy_Normal_Guard1_L", "loop": true, "clip_start": 0.0, "clip_end": 1.30, "speed": 1.0, "blend_in": 0.07},
		"GuardHit": {"clip": "tachy/P_Eve_Tachy_Guard_Hit_Strong_Back", "loop": false, "clip_start": 0.0, "clip_end": 0.52, "speed": 1.30, "blend_in": 0.04, "cancel": [0.28, 0.40], "snappy_blend": true},
		"JustParry": {"clip": "tachy/P_Eve_Tachy_Guard_Hit_Strong_Back", "loop": false, "clip_start": 0.0, "clip_end": 0.60, "speed": 1.40, "blend_in": 0.04, "cancel": [0.08, 0.43], "parry_counter": true, "snappy_blend": true},
		"HitLight": {"clip": "tachy/Result_Hit_Stand_Light_Bw", "loop": false, "clip_start": 0.0, "clip_end": 0.58, "speed": 1.35, "blend_in": 0.04, "reaction": true, "snappy_blend": true},
		"HitHeavy": {"clip": "tachy/Result_Hit_Stand_Strong_Bw", "loop": false, "clip_start": 0.0, "clip_end": 0.88, "speed": 1.25, "blend_in": 0.05, "reaction": true, "snappy_blend": true},
		"ParryStagger": {"clip": "tachy/Result_Hit_JustParry", "loop": false, "clip_start": 0.0, "clip_end": 1.05, "speed": 1.25, "blend_in": 0.05, "reaction": true, "snappy_blend": true},
		"Groggy": {"clip": "tachy/Result_State_Groggy_S", "loop": false, "clip_start": 0.0, "clip_end": 0.83, "hold_dur": 1.25, "speed": 1.0, "blend_in": 0.07, "reaction": true, "snappy_blend": true},
		"KnockDown": {"clip": "tachy/Result_State_KnockDown_S_Bw", "loop": false, "clip_start": 0.0, "clip_end": 2.45, "speed": 1.15, "blend_in": 0.08, "clamp_end": true, "reaction": true, "snappy_blend": true},
	}

func setup(char_role: String, loader: SbMotion, avatar) -> void:
	role = char_role
	motions = loader
	nodes = _eve_nodes() if char_role == "eve" else _tachy_nodes()
	for node in nodes.values():
		if not node.has("move_vel") and not node.has("side_vel"):
			continue
		var clip: Dictionary = motions.clips.get(node.clip, {})
		if clip.is_empty() or clip.frames.is_empty():
			continue
		var curve := LocomotionCurve.new()
		curve.bake(node, clip, avatar)
		node.travel = curve
	avatar.reset_pose()
	reset()

func reset() -> void:
	state = "Idle"
	node_time = 0.0
	blend_time = 1.0
	blend_dur = 0.08
	_buf_action = ""
	_buf_timer = 0.0
	_hit_confirmed = false
	history = PackedStringArray(["Idle"])
	var n: Dictionary = nodes["Idle"]
	_prev_clip_t = float(n.clip_start)
	_last_pose = motions.sample(str(n.clip), _prev_clip_t) if motions and motions.loaded else {}
	_prev_pose = {}

func current_node() -> Dictionary:
	return nodes.get(state, {})

func notify_hit_connected() -> void:
	_hit_confirmed = true

func node_duration(node_name := "") -> float:
	var nm: String = state if node_name == "" else node_name
	var n: Dictionary = nodes.get(nm, {})
	if n.is_empty():
		return 0.5
	if n.has("hold_dur"):
		return float(n.hold_dur) / maxf(0.5, float(tuning.anim_speed))
	var raw_span: float = maxf(0.05, float(n.clip_end) - float(n.clip_start))
	var spd: float = maxf(0.35, float(n.get("speed", 1.0)) * float(tuning.anim_speed))
	return raw_span / spd

func queue_input(action: String) -> void:
	_buf_action = action
	_buf_timer = 0.18

func consume_buffer() -> void:
	_buf_action = ""
	_buf_timer = 0.0

func transition_to(next_state: String, force := false) -> bool:
	if not nodes.has(next_state):
		return false
	if not force and next_state == state:
		return false
	var prev_state := state
	var prev_dur: float = maxf(0.05, node_duration())
	var prev_norm: float = fposmod(node_time / prev_dur, 1.0)
	var target: Dictionary = nodes[next_state]
	_prev_pose = _last_pose
	blend_time = 0.0
	blend_dur = maxf(0.02, float(target.get("blend_in", 0.08)) * float(tuning.blend_scale))
	state = next_state
	var phase_match: bool = (prev_state in ["WalkFwd", "WalkBack"] and next_state in ["WalkFwd", "WalkBack"])
	if phase_match:
		var next_dur: float = maxf(0.05, node_duration(next_state))
		var next_spd: float = maxf(0.35, float(target.get("speed", 1.0)) * float(tuning.anim_speed))
		var span: float = maxf(0.05, float(target.clip_end) - float(target.clip_start))
		node_time = prev_norm * next_dur
		_prev_clip_t = float(target.clip_start) + fposmod(node_time * next_spd, span)
	else:
		node_time = 0.0
		_prev_clip_t = float(target.clip_start)
	_hit_confirmed = false
	history.append(next_state)
	while history.size() > 6:
		history.remove_at(0)
	return true

func is_attacking() -> bool:
	return bool(current_node().get("attack", false))

func is_in_reaction() -> bool:
	return bool(current_node().get("reaction", false))

func is_neutral() -> bool:
	return state in ["Idle", "WalkFwd", "WalkBack", "GuardHold"]

func phase_info() -> Dictionary:
	var n: Dictionary = current_node()
	var dur: float = maxf(0.05, node_duration())
	var raw_span: float = maxf(0.05, float(n.clip_end) - float(n.clip_start))
	var spd: float = maxf(0.35, float(n.get("speed", 1.0)) * float(tuning.anim_speed))
	var t_norm: float = clampf(node_time / dur, 0.0, 1.0)
	var phase := "LOOP" if bool(n.get("loop", false)) else "MOVE"
	var active_hit := false
	var iframe := false
	var sidestep_active := false
	var can_cancel := false
	var is_loop: bool = bool(n.get("loop", false))
	var recovery_cancel: bool = (not is_loop and bool(n.get("attack", false)) and t_norm >= 0.78)

	if n.has("iframe"):
		var ifr: Array = n.iframe
		var i0: float = float(ifr[0]) / spd
		var i1: float = float(ifr[1]) / spd
		if node_time >= i0 and node_time <= i1:
			iframe = true
			phase = "IFRAME"

	if n.has("sidestep_win"):
		var sw: Array = n.sidestep_win
		var s0: float = float(sw[0]) / spd
		var s1: float = float(sw[1]) / spd
		if node_time >= s0 and node_time <= s1:
			sidestep_active = true
			phase = "SIDESTEP"

	if n.has("active"):
		var act: Array = n.active
		var a0: float = float(act[0]) / spd
		var a1: float = float(act[1]) / spd
		if node_time < a0:
			phase = "STARTUP"
		elif node_time <= a1:
			phase = "ACTIVE"
			active_hit = true
		else:
			phase = "RECOVERY"

	if n.has("cancel"):
		var cn: Array = n.cancel
		var shift: float = float(tuning.cancel_open_shift)
		var c0: float = maxf(0.02, float(cn[0]) / spd + shift)
		if _hit_confirmed:
			c0 = maxf(0.02, c0 - 0.04)
		var c1: float = float(cn[1]) / spd + 0.08
		if node_time >= c0 and node_time <= c1:
			can_cancel = true
			if not active_hit and phase != "IFRAME" and phase != "SIDESTEP":
				phase = "CANCEL"

	if bool(n.get("reaction", false)):
		phase = "KO" if state == "KnockDown" else ("GROGGY" if state == "Groggy" else "STUN")
	elif state == "JustParry":
		phase = "PARRY"
	elif state == "GuardHold":
		phase = "GUARD"

	return {
		"phase": phase,
		"norm_time": t_norm,
		"active_hitbox": active_hit,
		"iframe": iframe,
		"sidestep_active": sidestep_active,
		"can_cancel": can_cancel,
		"recovery_cancel": recovery_cancel,
		"raw_span": raw_span,
		"spd": spd,
		"dur": dur,
	}

func _try_buffered_transition(stamina: float) -> bool:
	if _buf_action == "":
		return false
	var n: Dictionary = current_node()
	var info: Dictionary = phase_info()
	var can_c: bool = bool(info.can_cancel)
	var rec_c: bool = bool(info.recovery_cancel)
	var evade_only: bool = bool(n.get("evade_only_cancel", false))

	# From neutral (Idle/Walk/GuardHold).
	if is_neutral():
		match _buf_action:
			"light":
				if stamina >= 4.0 and transition_to("Light1"):
					consume_buffer()
					return true
			"heavy":
				if stamina >= 12.0 and transition_to("Heavy"):
					consume_buffer()
					return true
			"evade_fwd":
				if stamina >= 10.0 and transition_to("EvadeFwd"):
					consume_buffer()
					return true
			"evade_back":
				if stamina >= 10.0 and transition_to("EvadeBack"):
					consume_buffer()
					return true
			"sidestep_in":
				if stamina >= 10.0 and transition_to("SidestepIn"):
					consume_buffer()
					return true
			"sidestep_out":
				if stamina >= 10.0 and transition_to("SidestepOut"):
					consume_buffer()
					return true
		return false

	# From JustParry: instant ParryCounter cancel!
	if bool(n.get("parry_counter", false)) and can_c:
		if _buf_action in ["light", "heavy"]:
			if transition_to("ParryCounter"):
				consume_buffer()
				return true

	# From EvadeFwd: dash attack cancel!
	if state == "EvadeFwd" and can_c and _buf_action in ["light", "heavy"]:
		if stamina >= 8.0 and transition_to("DashAttack"):
			consume_buffer()
			return true

	# From Sidestep: Side Punish cancel directly into Light1 or Heavy!
	if state in ["SidestepIn", "SidestepOut"] and can_c:
		if _buf_action == "light" and stamina >= 4.0 and transition_to("Light1"):
			consume_buffer()
			return true
		if _buf_action == "heavy" and stamina >= 12.0 and transition_to("Heavy"):
			consume_buffer()
			return true

	# From attack/evade/guardhit cancel windows.
	if can_c or rec_c:
		if _buf_action == "sidestep_in" and stamina >= 10.0 and transition_to("SidestepIn"):
			consume_buffer()
			return true
		if _buf_action == "sidestep_out" and stamina >= 10.0 and transition_to("SidestepOut"):
			consume_buffer()
			return true
		if _buf_action == "evade_back" and stamina >= 10.0 and transition_to("EvadeBack"):
			consume_buffer()
			return true
	if can_c:
		if _buf_action == "evade_fwd" and stamina >= 10.0 and transition_to("EvadeFwd"):
			consume_buffer()
			return true
		if not evade_only:
			if _buf_action == "light" and n.has("next_light") and stamina >= 4.0:
				if transition_to(str(n.next_light)):
					consume_buffer()
					return true
			if _buf_action == "heavy" and n.has("next_heavy") and stamina >= 12.0:
				if transition_to(str(n.next_heavy)):
					consume_buffer()
					return true
	return false

func step(dt: float, move_dir: float, guard_held: bool, guard_locked: bool, stamina: float) -> Dictionary:
	if _buf_timer > 0.0:
		_buf_timer = maxf(0.0, _buf_timer - dt)
		if _buf_timer <= 0.0:
			_buf_action = ""

	# Evaluate buffered cancels / triggers first.
	if state != "KnockDown" and not is_in_reaction():
		_try_buffered_transition(stamina)

	# Early recovery cancel into GuardHold when guard is held.
	if state != "KnockDown" and not is_in_reaction() and guard_held and not guard_locked:
		var pre_info: Dictionary = phase_info()
		if bool(pre_info.recovery_cancel):
			transition_to("GuardHold", true)

	# Neutral locomotion & guard state selection.
	if is_neutral():
		if guard_held and not guard_locked:
			if state != "GuardHold":
				transition_to("GuardHold")
		elif move_dir > 0.15:
			if state != "WalkFwd":
				transition_to("WalkFwd")
		elif move_dir < -0.15:
			if state != "WalkBack":
				transition_to("WalkBack")
		else:
			if state != "Idle":
				transition_to("Idle")

	var n: Dictionary = current_node()
	var spd: float = maxf(0.35, float(n.get("speed", 1.0)) * float(tuning.anim_speed))
	var dur: float = maxf(0.05, node_duration())
	var is_loop: bool = bool(n.get("loop", false))
	var clip_start: float = float(n.clip_start)
	var clip_end: float = float(n.clip_end)

	var previous_time := node_time
	node_time += dt
	var finished := false
	if not is_loop and node_time >= dur:
		if bool(n.get("clamp_end", false)):
			node_time = dur
		else:
			finished = true
			node_time = dur

	var clip_t: float = clip_start + node_time * spd
	if is_loop:
		var span: float = maxf(0.05, clip_end - clip_start)
		clip_t = clip_start + fposmod(node_time * spd, span)
	else:
		clip_t = clampf(clip_t, clip_start, clip_end)

	var curr_pose: Dictionary = motions.sample(str(n.clip), clip_t) if motions and motions.loaded else {}

	# Compute forward & lateral root-motion deltas.
	var root_dx := 0.0
	var side_dz := 0.0
	if root_motion_enabled and n.has("travel"):
		var curve: LocomotionCurve = n.travel
		var delta := curve.position_at(node_time * spd) - curve.position_at(previous_time * spd)
		delta *= float(tuning.root_motion_scale)
		if n.has("side_vel"):
			side_dz = delta
		else:
			root_dx = delta
	elif n.has("move_vel") or n.has("side_vel"):
		# Fixed-speed controls are exclusive with animation travel, including DashAttack.
		var window: Array = n.get("vel_window", [])
		if window.is_empty() or (node_time * spd >= window[0] and node_time * spd <= window[1]):
			root_dx = float(n.get("move_vel", 0.0)) * dt
			side_dz = float(n.get("side_vel", 0.0)) * dt
	elif root_motion_enabled and not is_loop and bool(n.get("attack", false)) and motions and motions.loaded:
		var c_data: Dictionary = motions.clips.get(str(n.clip), {})
		var frames: Array = c_data.get("frames", [])
		if not frames.is_empty():
			var fps: float = float(c_data.get("fps", 30.0))
			var i0: int = clampi(int(floorf(_prev_clip_t * fps)), 0, frames.size() - 1)
			var i1: int = clampi(int(floorf(clip_t * fps)), 0, frames.size() - 1)
			var sum_rm := 0.0
			if i1 > i0:
				for fi in range(i0 + 1, i1 + 1):
					sum_rm += float(frames[fi].get("rm", 0.0))
			root_dx += sum_rm * float(tuning.root_motion_scale)
	# Keep sampling time current while disabled so re-enabling never replays skipped travel.
	_prev_clip_t = clip_t

	# Asymmetric cross-fade curve: snappy attack/react transitions vs smooth locomotion/recovery.
	var out_pose: Dictionary = curr_pose
	if blend_time < blend_dur and not _prev_pose.is_empty():
		blend_time = minf(blend_dur, blend_time + dt)
		var bt: float = clampf(blend_time / maxf(0.001, blend_dur), 0.0, 1.0)
		var alpha: float = pow(bt, 0.65) if bool(n.get("snappy_blend", false)) else smoothstep(0.0, 1.0, bt)
		out_pose = SbMotion.blend_poses(_prev_pose, curr_pose, alpha)
	_last_pose = out_pose

	var info: Dictionary = phase_info()
	if finished:
		if guard_held and not guard_locked:
			transition_to("GuardHold", true)
		else:
			transition_to("Idle", true)
		info = phase_info()

	return {
		"pose": out_pose,
		"root_dx": root_dx,
		"side_dz": side_dz,
		"state": state,
		"phase": str(info.phase),
		"norm_time": float(info.norm_time),
		"active_hitbox": bool(info.active_hitbox),
		"iframe": bool(info.iframe),
		"sidestep_active": bool(info.sidestep_active),
		"can_cancel": bool(info.can_cancel),
		"finished": finished,
		"node": n,
	}

func transition_summary() -> String:
	return " → ".join(history)
