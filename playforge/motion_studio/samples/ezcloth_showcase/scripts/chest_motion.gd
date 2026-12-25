extends RefCounted

const WALK := {"eve": "eve/Proto_Lockon_Walk_Forward", "tachy": "tachy/P_Eve_Tachy_Battle_Walk"}
const HZ := 1.75
const CYCLES := {
	"turn_fast": 4, "turn_ultra": 8,
	"vertical_fast": 4, "vertical_ultra": 8,
	"depth_fast": 4, "depth_ultra": 8,
}
const TURN_LIMIT := 25.0
const TRAVEL := 0.05
const CYCLE_TICKS := 480
static var TICKS := _take_lengths()

static func _take_lengths() -> Dictionary:
	var lengths := {"sway": 720, "walk": 288, "run": 300, "jump": 408}
	for key in CYCLES:
		lengths[key] = CYCLE_TICKS
	return lengths

const Oda = preload("res://core/oda_motion.gd")
static var oda := Oda.new()

static func is_periodic(take: String) -> bool:
	return CYCLES.has(take)

static func trace_axis(take: String) -> int:
	if take.begins_with("turn_"):
		return Vector3.AXIS_X
	return Vector3.AXIS_Z if take.begins_with("depth_") else Vector3.AXIS_Y

static func load_oda() -> bool:
	return oda.read_file("res://local/oda_rig_motions.json") and oda.clips.has("oda_female_walk") and oda.clips.has("oda_female_run") and oda.clips.has("oda_female_jump")

# ODA records global rotation deltas. Retain each Bip001 limb's own length.
static func _retarget(actor, take: String, t: float) -> void:
	var rig: Skeleton3D = actor.rig
	var clip: Dictionary = oda.clips["oda_female_" + take]
	var frames: Array = clip.frames
	var f := fposmod(t / float(clip.duration), 1.0) * frames.size()
	if take == "jump":
		# Stretch anticipation and landing, hold the last pose for recovery.
		if t < 0.45:
			f = t / 0.45 * 3
		elif t < 1.2:
			f = 3 + (t - 0.45) / 0.75 * 21
		else:
			f = minf(41, 24 + (t - 1.2) * 17.0)
	var j := floori(f)
	var a: Dictionary = frames[j]
	var b: Dictionary = frames[(j+1) % frames.size()]
	var w := f-j
	for i in range(1, oda.order.size()):
		var key: String = oda.order[i]
		var id: int = actor.bones[key]
		var rotation := Oda._quat(a.q[i]).slerp(Oda._quat(b.q[i]), w)
		var pose := rig.get_bone_global_pose(id)
		pose.basis = Basis(rotation) * rig.get_bone_global_rest(id).basis
		if key == "LowerTorso":
			var delta := Oda._vec(a.lt).lerp(Oda._vec(b.lt), w)
			if take == "jump":
				# The source has a held airborne height. Use a continuous flight
				# arc, and keep its actual anticipation and landing joint poses.
				var u := clampf((t - 0.31) / 0.94, 0, 1)
				delta.y = 1.72 * u * (1-u) - 0.04
				delta.y -= 0.20 * exp(-pow((t - 0.18) / 0.095, 2))
				delta.y -= 0.36 * exp(-pow((t - 1.43) / 0.19, 2))
			pose.origin = rig.get_bone_global_rest(id).origin + delta / actor.unit
		rig.set_bone_global_pose(id, pose)
	if actor.source != "himeko":
		actor._apply_finger_curl()

# Deliberately drive only the torso, never the monitored bones. The stationary
# last second is part of the input and measures residual drift.
static func sample(actor, motion, take: String, t: float) -> void:
	if take in ["run", "jump"] or (actor.source == "himeko" and take == "walk"):
		_retarget(actor, take, t)
		return
	if is_periodic(take):
		# Translate the whole character so the solver sees world-space acceleration.
		var period: float = CYCLE_TICKS / (120.0 * CYCLES[take])
		var wave := cos(TAU * t / period)
		if take.begins_with("turn_"):
			actor.rotation.y = deg_to_rad(TURN_LIMIT) * wave
		else:
			actor.position = (Vector3.UP if take.begins_with("vertical_") else Vector3.BACK) * TRAVEL * wave
		t = 0.0
	elif take != "sway":
		var clip: String = WALK[actor.source] if take == "walk" else actor.source + "/" + take
		actor.apply_animation_pose(motion.sample(clip, t), 0)
		return
	var rig: Skeleton3D = actor.rig
	var envelope := smoothstep(0.0, 0.50, t) * (1.0 - smoothstep(4.35, 5.0, t))
	var phase := TAU * HZ * t
	var roll := envelope * (0.245 * sin(phase * 0.5) + 0.045 * sin(phase - 0.4))
	var yaw := envelope * 0.31 * sin(phase * 0.5 - 1.1)
	var pitch := envelope * (0.12 * sin(phase - 0.9) + 0.075)
	var mmd: bool = actor.source == "himeko"
	var root := rig.find_bone("Hips" if mmd else "Bip001")
	var shift := Vector3(0.035 * sin(phase * 0.5 + 0.35), 0.030 * (cos(phase) - 1), 0)
	rig.set_bone_pose_position(root, rig.get_bone_rest(root).origin + shift * envelope / actor.unit)
	var parts := [["Bip001-Spine", 0.30], ["Bip001-Spine1", 0.38], ["Bip001-Spine2", 0.32],
			["Bip001-Neck", -0.24], ["Bip001-Head", -0.26]]
	if mmd:
		parts = [["Spine", 0.48], ["Chest", 0.52], ["Neck", -0.24], ["Head", -0.26]]
	for part in parts:
		var bone := rig.find_bone(part[0])
		var basis := rig.get_bone_global_rest(rig.get_bone_parent(bone)).basis.orthonormalized()
		var turn := Basis.from_euler(Vector3(pitch, yaw, roll) * float(part[1]))
		var local := basis.transposed() * turn * basis * rig.get_bone_rest(bone).basis
		rig.set_bone_pose_rotation(bone, local.get_rotation_quaternion())
	for side in ["L", "R"]:
		var upper := rig.find_bone("UpperArm." + side if mmd else "Bip001-" + side + "-UpperArm")
		var parent := rig.get_bone_global_rest(rig.get_bone_parent(upper)).basis.orthonormalized()
		var sign_x := 1.0 if side == "L" else -1.0
		var rotate := Basis(Vector3.BACK, -sign_x * (0.62 if mmd else 0.30) - roll * 0.48)
		rotate *= Basis(Vector3.RIGHT, 0.045 + sign_x * yaw * 0.5)
		rig.set_bone_pose_rotation(upper, (parent.transposed() * rotate * parent * rig.get_bone_rest(upper).basis).get_rotation_quaternion())
