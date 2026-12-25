extends RefCounted

const Motion = preload("res://demo/web_debug/nm/sb_motion.gd")
const DATA_PATH := "res://local/cutting_idle.json"
# 쇼군과 동일하게 대기/질주/공격 3단계 모션 순환을 이브·타키에도 제공한다.
const CLIP_LABELS := ["대기", "질주", "공격"]
const CLIP_SPEEDS := [1.0, 1.45, 1.0]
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
		# 이브 기본 대기 자세는 깊은 검술 웅크림이므로, 대기(clip_index==0)에서만 타키 기립 자세에 델타를 이식한다.
		base = motion.sample(CLIPS.tachy, 0.0)
		reference = motion.sample(clip_name, 0.0)
		for i in base.bones.size():
			var bone: String = base.bones[i]
			indices.append(reference.bones.find(bone))
			# 이브 우측 삼각근 헬퍼 본의 바인드 축 차이를 보존해 기본 자세 뒤틀림을 막는다.
			if bone == "Ab-R-Deltoid":
				var idx: int = actor.rig.find_bone(bone)
				if idx >= 0:
					base.q[i] = actor.rig.get_bone_rest(idx).basis.get_rotation_quaternion()
	return motion.has_clip(clip_name)

func clip_label() -> String:
	return CLIP_LABELS[clampi(clip_index, 0, CLIP_LABELS.size() - 1)]

func set_clip(idx: int) -> void:
	if not ROLE_CLIPS.has(role_key):
		return
	var list: Array = ROLE_CLIPS[role_key]
	clip_index = posmod(idx, list.size())
	clip_name = str(list[clip_index])

func cycle_motion() -> void:
	set_clip(clip_index + 1)

func sample(t: float) -> bool:
	if not actor or clip_name.is_empty():
		return false
	var speed: float = CLIP_SPEEDS[clampi(clip_index, 0, CLIP_SPEEDS.size() - 1)]
	var scaled_t := t * speed
	var pose: Dictionary = motion.sample(clip_name, scaled_t)
	if pose.is_empty():
		return false
	# 공격 루프 말미(0.18초)를 시작 포즈로 부드럽게 블렌드해 EzCloth 스프링 튐을 방지한다.
	if clip_index == 2:
		var dur := motion.duration(clip_name)
		if dur > 0.36:
			var t_mod := fposmod(scaled_t, dur)
			var tail_start := dur - 0.18
			if t_mod > tail_start:
				var wrap_alpha := clampf((t_mod - tail_start) / 0.18, 0.0, 1.0)
				pose = Motion.blend_poses(pose, motion.sample(clip_name, 0.0), wrap_alpha)
	if clip_index == 0 and not base.is_empty():
		var standing: Dictionary = base.duplicate(true)
		for i in indices.size():
			var j := indices[i]
			if j >= 0:
				var delta: Quaternion = reference.q[j].inverse() * pose.q[j]
				standing.q[i] = (base.q[i] * delta).normalized()
		standing.bp += pose.bp - reference.bp
		pose = standing
	actor.apply_animation_pose(pose, 0)
	return true
