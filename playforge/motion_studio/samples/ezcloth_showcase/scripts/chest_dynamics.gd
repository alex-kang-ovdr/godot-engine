extends RefCounted

# Fixed-rate, additive chest pass for the Bip001 and MMD skins. Call restore BEFORE
# sampling animation, then step AFTER the upper body pose has been evaluated.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const DT := 1.0 / 120.0
enum Mode { SKIN, SHARED, CONTOUR, DYNAMIC }
const DYNAMIC_PROFILES := {
	"himeko": {"gain": 1.18, "damping": 0.096, "travel": 0.036, "tilt": 0.38, "hz": 3.85},
	"eve": {"gain": 1.32, "damping": 0.088, "travel": 0.044, "tilt": 0.48, "hz": 3.65},
	"tachy": {"gain": 1.16, "damping": 0.095, "travel": 0.039, "tilt": 0.44, "hz": 3.95},
}
const PROFILES := {
	"himeko": {"gain": 0.54, "damping": 0.110, "travel": 0.019, "tilt": 0.30},
	"eve": {"gain": 0.64, "damping": 0.100, "travel": 0.024, "tilt": 0.40},
	"tachy": {"gain": 0.55, "damping": 0.115, "travel": 0.020, "tilt": 0.34},
}
const SHARED := {"gain": 0.68, "damping": 0.120, "travel": 0.032, "tilt": 0.0}
const WEIGHTS := [0, 0, 0, 0.72, 0.89, 0.73, 0.88, 1.0, 0.90, 0.75, 0.94, 0.78]

var rig: Skeleton3D
var mode: int
var profile: Dictionary
var spine: int
var lever_length := 0.093
var tips: Array[int] = []
var patches: Array = []
var rest := PackedVector3Array()
var base: Array[Transform3D] = []
var anchors := PackedVector3Array()
var speeds := PackedVector3Array()
var offsets := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var frames: Array[Transform3D] = []
var follow := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var velocity := PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
var pin_error := 0.0
var range_error := 0.0

func setup(skeleton: Skeleton3D, role: String, method: int) -> bool:
	if not PROFILES.has(role) or method < Mode.SKIN or method > Mode.DYNAMIC:
		return false
	rig = skeleton
	mode = method
	profile = SHARED if mode == Mode.SHARED else PROFILES[role]
	if mode == Mode.DYNAMIC:
		profile = DYNAMIC_PROFILES[role]
	if role == "himeko":
		spine = rig.find_bone("Chest")
		tips = [rig.find_bone("Bust_2.L"), rig.find_bone("Bust_2.R")]
		lever_length = 0.054
	else:
		spine = rig.find_bone("Bip001-Spine2")
		tips = [rig.find_bone("Ab-L-Breast"), rig.find_bone("Ab-R-Breast")]
	if spine < 0 or -1 in tips:
		return false
	if mode == Mode.SKIN:
		return true
	# The three fixed vertices follow the collar. Columns run medial to
	# lateral. Solve in metres around a moving, mirrored chest frame.
	for row in 4:
		for col in 3:
			rest.append(Vector3((col - 1) * 0.039, (2 - row) * 0.038,
				[0.032, 0.069, 0.093, 0.065][row] * (lever_length / 0.093) - absf(col - 1) * 0.016))
	var settings := {
		"targetFramerate": 120, "subSteps": 1, "gravity": {"z": 0},
		"damping": profile.damping, "stiffness": 0.025 if mode in [Mode.SHARED, Mode.DYNAMIC] else 0.010,
		"standardStiffness": 0.012, "bendStiffness": 0.004,
		"enableStretch": false, "maxTravelCm": profile.travel * 100.0,
	}
	for side in (1 if mode == Mode.SHARED else 2):
		var cloth := Cloth.new()
		if not cloth.configure(rest, Cloth.grid_indices(3, 4), PackedFloat32Array(WEIGHTS), settings):
			return false
		patches.append(cloth)
		anchors.append(Vector3.ZERO)
		speeds.append(Vector3.ZERO)
	return true

func restore() -> void:
	for i in base.size():
		rig.set_bone_pose(tips[i], base[i])
	base.clear()

# Follow the simulated surface in its own chest frame. A damped response
# creates a short recoil on direction changes without driving an idle cycle.
func _rebound(i: int, target: Vector3, cut: bool) -> Vector3:
	if cut:
		follow[i] = Vector3.ZERO
		velocity[i] = Vector3.ZERO
		return Vector3.ZERO
	var omega := TAU * float(profile.hz)
	var accel := (target - follow[i]) * omega * omega - velocity[i] * (2.0 * 0.44 * omega)
	velocity[i] = (velocity[i] + accel * DT).limit_length(0.65)
	follow[i] += velocity[i] * DT
	var radius: float = profile.travel
	if follow[i].length() > radius:
		var n := follow[i].normalized()
		follow[i] = n * radius
		velocity[i] -= n * maxf(0, velocity[i].dot(n))
	# Roll off the last 15% of travel before the physical stop.
	var knee := radius * 0.85
	var excess := follow[i].length() - knee
	if excess > 0.0:
		return follow[i].normalized() * (knee + (radius - knee) * tanh(excess / (radius - knee)))
	return follow[i]

func step(reset := false) -> bool:
	if mode == Mode.SKIN:
		return true
	if not base.is_empty():
		return false
	var chest := rig.global_transform * rig.get_bone_global_pose(spine)
	var axes := chest.basis.orthonormalized()
	var values := PackedVector3Array()
	frames.clear()
	for i in 2:
		base.append(rig.get_bone_pose(tips[i]))
		var pivot := rig.global_transform * rig.get_bone_global_pose(tips[i]).origin
		var mirror := Vector3(1 if i == 0 else -1, 1, 1)
		frames.append(Transform3D(axes * Basis.from_scale(mirror), pivot))
	for i in patches.size():
		var f := frames[i]
		if mode == Mode.SHARED:
			f.origin = (frames[0].origin + frames[1].origin) * 0.5
		# Sample acceleration at the surface, including angular inertia. Filter
		# the 30 Hz clip's velocity corners before applying the inertial force.
		var anchor := f * Vector3(0, 0, minf(0.075, lever_length))
		var delta := anchor - anchors[i]
		var cut := reset or delta.length() > 0.12
		var v := Vector3.ZERO if cut else speeds[i].lerp(delta / DT, 0.24)
		var force := f.basis.transposed() * ((speeds[i] - v) / DT)
		anchors[i] = anchor
		speeds[i] = v
		var patch = patches[i]
		patch.acceleration = Vector3.ZERO if cut else force * (float(profile.gain) / sqrt(1.0 + force.length_squared() / 100.0))
		if not patch.step(rest, Transform3D.IDENTITY, [], DT, cut):
			return false
		var p: PackedVector3Array = patch.points
		for k in p.size():
			if not p[k].is_finite():
				return false
			var d := p[k].distance_to(rest[k])
			if k < 3:
				pin_error = maxf(pin_error, d)
			range_error = maxf(range_error, d - WEIGHTS[k] * float(profile.travel))
		var shift := (p[7] - rest[7]) * 0.68 + (p[4] - rest[4]) * 0.12 + (p[10] - rest[10]) * 0.20
		if mode == Mode.CONTOUR:
			shift *= Vector3(0.55, 1.0, 0.48)
			shift.z -= 0.17 * shift.y
		elif mode == Mode.DYNAMIC:
			shift *= Vector3(0.62, 1.0, 0.52)
			shift.z -= 0.22 * shift.y
			shift = _rebound(i, shift, cut)
		values.append(f.basis * shift)
	for i in 2:
		var d := values[0] if mode == Mode.SHARED else values[i].lerp(values[1-i], 0.09 if mode == Mode.DYNAMIC else 0.14)
		offsets[i] = axes.transposed() * d
		var parent := rig.global_transform * rig.get_bone_global_pose(rig.get_bone_parent(tips[i]))
		# Measure the lever from the driven joint to the front of the garment.
		var lever := axes.z * lever_length
		var swing := Quaternion.IDENTITY.slerp(Quaternion(lever.normalized(), (lever + d).normalized()), profile.tilt)
		var pose := base[i]
		pose.origin += parent.basis.inverse() * (d - (swing * lever - lever))
		var r := parent.basis.orthonormalized()
		pose.basis = r.transposed() * Basis(swing) * r * pose.basis
		rig.set_bone_pose(tips[i], pose)
	return true
