extends RefCounted

const Motion = preload("res://demo/web_debug/nm/sb_motion.gd")
const DATA_PATH := "res://local/cutting_idle.json"
const ARM_FOLD := 1
const WALK := 2
const ATTACK := 3
const CLIP_LABELS := ["대기", "팔 모으기", "걷기", "공격"]
const TRACKS := [0, 0, 1, 2]
const ROLE_CLIPS := {
	"eve": [
		"eve/Eve_Sword_Beta_Idle",
		"eve/Proto_Lockon_Walk_Forward",
		"eve/P_Eve_Sword_Normal_LightAttack1_Connect1_Rfront",
	],
	"tachy": [
		"tachy/P_Eve_Tachy_Idle",
		"tachy/P_Eve_Tachy_Battle_Walk",
		"tachy/P_Eve_Tachy_Normal_LightAttack3",
	],
}
const CLIPS := {
	"eve": "eve/Eve_Sword_Beta_Idle",
	"tachy": "tachy/P_Eve_Tachy_Idle",
}

var _spine := -1
var _folded: Array[Dictionary] = []
var role_key := ""
var clip_index := 0
var clip_name := ""
var actor
var motion = Motion.new()
var base := {}
var reference := {}
var indices := PackedInt32Array()

func setup(target) -> bool:
	actor = target
	role_key = str(actor.source).to_lower()
	clip_index = 0
	if not ROLE_CLIPS.has(role_key) or not motion.load_file(DATA_PATH):
		clip_name = ""
		return false
	var list: Array = ROLE_CLIPS[role_key]
	for cname in list:
		if not motion.has_clip(str(cname)):
			clip_name = ""
			return false
	clip_name = str(list[0])
	base.clear()
	reference.clear()
	indices = PackedInt32Array()
	if actor.source == "eve":
		# 이브의 대기와 팔 모으기는 타키의 기립 자세에 이브의 움직임을 더한다.
		base = motion.sample(CLIPS.tachy, 0.0)
		reference = motion.sample(clip_name, 0.0)
		for i in base.bones.size():
			var bone: String = base.bones[i]
			indices.append(reference.bones.find(bone))
			# Retarget standing clips in Eve's own bind axes before adding motion.
			if bone in ["Ab-R-Deltoid", "Ab-L-Breast", "Ab-R-Breast"]:
				var idx: int = actor.rig.find_bone(bone)
				if idx >= 0:
					base.q[i] = actor.rig.get_bone_rest(idx).basis.get_rotation_quaternion()
	_folded.clear()
	_build_folded_arms()
	return motion.has_clip(clip_name)

func clip_label() -> String:
	return CLIP_LABELS[clampi(clip_index, 0, CLIP_LABELS.size() - 1)]

func set_clip(idx: int) -> void:
	if not ROLE_CLIPS.has(role_key):
		return
	var list: Array = ROLE_CLIPS[role_key]
	clip_index = posmod(idx, CLIP_LABELS.size())
	if clip_index == ARM_FOLD and _folded.is_empty():
		clip_index = WALK
	clip_name = str(list[TRACKS[clip_index]])

func cycle_motion() -> void:
	set_clip(clip_index + 1)

func sample(t: float) -> bool:
	if not actor or clip_name.is_empty():
		return false
	var pose: Dictionary = motion.sample(clip_name, t)
	if pose.is_empty():
		return false
	# 공격 루프 말미(0.18초)를 시작 포즈로 부드럽게 블렌드해 EzCloth 스프링 튐을 방지한다.
	if clip_index == ATTACK:
		var dur := motion.duration(clip_name)
		if dur > 0.36:
			var t_mod := fposmod(t, dur)
			var tail_start := dur - 0.18
			if t_mod > tail_start:
				var wrap_alpha := clampf((t_mod - tail_start) / 0.18, 0.0, 1.0)
				pose = Motion.blend_poses(pose, motion.sample(clip_name, 0.0), wrap_alpha)
	if TRACKS[clip_index] == 0 and not base.is_empty():
		var standing: Dictionary = base.duplicate(true)
		for i in indices.size():
			var j := indices[i]
			if j >= 0:
				var delta: Quaternion = reference.q[j].inverse() * pose.q[j]
				standing.q[i] = (base.q[i] * delta).normalized()
		standing.bp += pose.bp - reference.bp
		pose = standing
	actor.apply_animation_pose(pose, 0)
	if clip_index == ARM_FOLD:
		_fold_arms(_test_fold_amount(t))
	return true

static func _test_fold_amount(t: float) -> float:
	var phase := fposmod(t, 5.0)
	if phase < 0.5 or phase >= 4.5:
		return 0.0
	if phase < 2.0:
		return smoothstep(0.5, 2.0, phase)
	if phase < 3.0:
		return 1.0
	return 1.0 - smoothstep(3.0, 4.5, phase)

# Build once in bind space. The two elbows have distinct heights and depths
# so that the lower forearm can pass under the other one without stretching.
func _build_folded_arms() -> void:
	var rig: Skeleton3D = actor.rig
	_spine = rig.find_bone("Bip001-Spine2")
	if _spine < 0:
		return
	var spine_rest := rig.get_bone_global_rest(_spine).basis.orthonormalized()
	for side in ["Left", "Right"]:
		var left: bool = side == "Left"
		var sign_x := 1.0 if left else -1.0
		var prefix := "Bip001-L-" if left else "Bip001-R-"
		var ids := [rig.find_bone(prefix + "UpperArm"), rig.find_bone(prefix + "Forearm"),
			rig.find_bone(prefix + "Hand"), rig.find_bone(prefix + "Finger2"),
			rig.find_bone(prefix + "Finger1"), rig.find_bone(prefix + "Finger4"),
			rig.find_bone(prefix + "Clavicle")]
		if -1 in ids:
			_folded.clear()
			return
		var rest: Array[Transform3D] = []
		for id in ids:
			rest.append(rig.get_bone_global_rest(id))
		# Roll both shoulders forward to reach the opposite upper arm.
		var shoulder := (rest[0].origin - rest[6].origin).normalized()
		var roll := Basis(Quaternion(shoulder, Vector3(sign_x, -0.15, 0.32).normalized()))
		var clavicle := spine_rest.transposed() * roll * rest[6].basis.orthonormalized()
		_folded.append({"id": ids[6], "parent": rig.get_bone_parent(ids[6]),
			"basis": clavicle, "leading": left, "outer": false})
		var upper := rest[1].origin - rest[0].origin
		var lower := rest[2].origin - rest[1].origin
		# Chest-relative directions in mm. Keep the inner forearm below the chest.
		var toward_elbow := Vector3(33, -212, 120) if left else Vector3(-39, -219, 106)
		var toward_wrist := Vector3(-210, 87, 100) if left else Vector3(191, 152, 20)
		var hand := rest[3].origin - rest[2].origin
		var thumb_side := rest[4].origin - rest[5].origin
		var reach := Vector3(-64, 23, -47) if left else Vector3(80, -5, 23)
		var thumb_hint := Vector3.UP
		if role_key == "tachy":
			if left:
				# Leave room for the supporting palm above the outer forearm.
				toward_wrist = Vector3(-210, -24, 180)
			else:
				toward_elbow = Vector3(-85, -219, 44)
				toward_wrist = Vector3(191, 66, 90)
				reach = Vector3(80, 0, 15)
				thumb_hint = Vector3(0, 0.8, 1)
		var turns := [
			_axes(toward_elbow, toward_wrist) * _axes(upper, lower).transposed(),
			_axes(toward_wrist, -toward_elbow) * _axes(lower, -upper).transposed(),
			_axes(reach, thumb_hint) * _axes(hand, thumb_side).transposed()
		]
		for i in 3:
			var local: Basis = spine_rest.transposed() * turns[i] * rest[i].basis.orthonormalized()
			# Bring the inner forearm up to the garment instead of lifting at a distance.
			if not left:
				var contact := Basis(Vector3.BACK, 0.055)
				if i == 0:
					contact = Basis(Vector3.BACK, 0.021) * Basis(Vector3.RIGHT, 0.018)
				local = spine_rest.transposed() * contact * spine_rest * local
			if role_key == "tachy" and not left and i == 2:
				# Start with the thumb upright, then turn the palm up before contact.
				var approach := _axes(reach, Vector3(0, 2.5, 1)) * _axes(hand, thumb_side).transposed()
				var entry := spine_rest.transposed() * Basis(Vector3.BACK, 0.055) * approach * rest[i].basis.orthonormalized()
				_folded.append({"id": ids[i], "parent": rig.get_bone_parent(ids[i]),
					"basis": local, "entry": entry, "leading": false, "outer": false})
				continue
			_folded.append({"id": ids[i], "parent": rig.get_bone_parent(ids[i]),
				"basis": local, "leading": left, "outer": left and i > 0})

static func _axes(direction: Vector3, hint: Vector3) -> Basis:
	var x := direction.normalized()
	var z := x.cross(hint).normalized()
	return Basis(x, z.cross(x), z)

func _fold_arms(amount: float = 1.0) -> void:
	var rig: Skeleton3D = actor.rig
	var chest := rig.get_bone_global_pose(_spine).basis.orthonormalized()
	# Separate the wrist paths on entry and reverse that timing on release.
	var upper := smoothstep(0.20, 1.0, amount)
	var lower := smoothstep(0.0, 0.85, amount)
	var sweep := Basis(Vector3.UP, 0.55 * sin(PI * upper * upper))
	for joint in _folded:
		var parent := rig.get_bone_global_pose(joint.parent).basis.orthonormalized()
		var goal: Basis = joint.basis
		if joint.has("entry"):
			var entry: Basis = joint.entry
			goal = entry.slerp(goal, smoothstep(0.28, 0.46, amount))
		var local: Basis = parent.transposed() * chest * (sweep * goal if joint.outer else goal)
		var target := local.orthonormalized().get_rotation_quaternion()
		var sampled := rig.get_bone_pose_rotation(joint.id)
		rig.set_bone_pose_rotation(joint.id, sampled.slerp(target, upper if joint.leading else lower).normalized())
	for fingers in actor.finger_bones.values():
		for item in fingers:
			var target: Quaternion = item.rest_rot * Quaternion(item.axis, item.angle * 0.43)
			var sampled := rig.get_bone_pose_rotation(item.idx)
			rig.set_bone_pose_rotation(item.idx, sampled.slerp(target, amount).normalized())
