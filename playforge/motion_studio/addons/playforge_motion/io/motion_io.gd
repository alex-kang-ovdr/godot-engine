@tool
extends RefCounted
## Native animation resources and FBX transport. Canonical TRS is absolute bone-local,
## meters, Y-up, Euler degrees with Rz * Ry * Rx. No JavaScript runtime is required.

const AXES = ["x", "y", "z"]
const PROPERTIES = ["translation", "rotation", "scale"]
const FBX_PROPERTIES = {"translation": "Lcl Translation", "rotation": "Lcl Rotation", "scale": "Lcl Scaling"}
const KTIME = 46186158000
const MAX_FILE_BYTES = 16777216
const MAX_KEYS = 100000
const VERSION = "playforge.native-animation-io/1"

static func _fail(code: String, message: String) -> Dictionary:
	return {"ok": false, "error": {"code": code, "message": message}}

static func _array(v: Vector3) -> Array:
	return [v.x, v.y, v.z]

static func _vector(v: Array) -> Vector3:
	return Vector3(float(v[0]), float(v[1]), float(v[2]))

static func rotation_basis(degrees: Array) -> Basis:
	var v = _vector(degrees) * PI / 180.0
	return Basis(Vector3.BACK, v.z) * Basis(Vector3.UP, v.y) * Basis(Vector3.RIGHT, v.x)

static func _degrees(basis: Basis) -> Array:
	return _array(basis.orthonormalized().get_euler(EULER_ORDER_ZYX) * 180.0 / PI)

static func _hash(bytes: PackedByteArray) -> String:
	var hashing = HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(bytes)
	return hashing.finish().hex_encode()

static func _safe_id(text: String) -> String:
	var regex = RegEx.new()
	regex.compile("[^A-Za-z0-9_.:-]")
	var value = regex.sub(text, "_", true).substr(0, 80)
	return value if not value.is_empty() else "Bone"

static func _bone_names(skeleton: Dictionary) -> Dictionary:
	var result = {}
	var used = {}
	for i in range(skeleton.bones.size()):
		var bone = skeleton.bones[i]
		var name = str(bone.id).replace(":", "_").replace("/", "_").replace(".", "_")
		if name.is_empty() or used.has(name):
			name = "Bone_%03d" % i
		used[name] = true
		result[bone.id] = name
	return result

static func _collect(node: Node, kind: String, out: Array) -> void:
	if node.is_class(kind):
		out.append(node)
	for child in node.get_children():
		_collect(child, kind, out)

static func _ancestor_transform(node: Node3D, scene_root: Node) -> Transform3D:
	var result = node.transform
	var parent = node.get_parent()
	while parent != null:
		if parent is Node3D:
			result = parent.transform * result
		if parent == scene_root:
			break
		parent = parent.get_parent()
	return result

static func _load_fbx(path: String, fps: float = 30.0) -> Dictionary:
	if not FileAccess.file_exists(path):
		return _fail("FILE_NOT_FOUND", "FBX 파일을 찾을 수 없습니다: " + path)
	var file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _fail("FILE_READ_FAILED", "FBX 파일을 읽을 수 없습니다.")
	var size = file.get_length()
	if size < 24 or size > MAX_FILE_BYTES:
		return _fail("FILE_SIZE_LIMIT", "FBX 파일은 24 bytes–16 MiB 범위여야 합니다.")
	var bytes = file.get_buffer(size)
	file.close()
	var binary = bytes.slice(0, 22).get_string_from_ascii().begins_with("Kaydara FBX Binary")
	var source = "" if binary else bytes.get_string_from_utf8()
	var metadata = {}
	var warnings = []
	if not binary:
		for line in source.split("\n"):
			if line.begins_with("; PlayForgeMeta: "):
				var decoded = Marshalls.base64_to_utf8(line.trim_prefix("; PlayForgeMeta: ").strip_edges())
				var parsed = JSON.parse_string(decoded)
				if parsed is Dictionary and parsed.get("schema", "") == "playforge.fbx-identity/v1":
					metadata = parsed
				break
	var import_path = path
	var legacy = not binary and source.contains('Creator: "PlayForge Motion Studio ASCII FBX codec 1.0"') and source.contains('P: "FrontAxisSign", "int", "", "", -1')
	if legacy:
		# The v4 web writer intended canonical +X/+Y/+Z but declared -Z front.
		# Correct only that exact creator/profile in a temporary copy, never the source.
		source = source.replace('P: "FrontAxisSign", "int", "", "", -1', 'P: "FrontAxisSign", "int", "", "", 1')
		import_path = "user://playforge_legacy_%s.fbx" % _hash(bytes).substr(0, 16)
		var temporary = FileAccess.open(import_path, FileAccess.WRITE)
		if temporary == null:
			return _fail("TEMP_FILE_FAILED", "Legacy FBX 축 선언 보정용 임시 파일을 만들 수 없습니다.")
		temporary.store_string(source)
		temporary.close()
		warnings.append("v4 PlayForge Creator 프로필의 FrontAxisSign을 임시 사본에서 +1로 보정했습니다. 원본 파일은 변경하지 않았습니다.")
	var state = FBXState.new()
	state.handle_binary_image_mode = 0
	state.create_animations = true
	var loader = FBXDocument.new()
	var err = loader.append_from_file(ProjectSettings.globalize_path(import_path), state)
	if legacy:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(import_path))
	if err != OK:
		return _fail("NATIVE_FBX_IMPORT_FAILED", "Godot FBXDocument: " + error_string(err))
	var scene = loader.generate_scene(state, fps)
	if scene == null:
		return _fail("FBX_SCENE_FAILED", "Godot에서 FBX scene을 생성하지 못했습니다.")
	var skeletons = []
	var players = []
	_collect(scene, "Skeleton3D", skeletons)
	_collect(scene, "AnimationPlayer", players)
	if skeletons.size() != 1:
		scene.free()
		return _fail("SKELETON_COUNT", "이번 편집기는 한 FBX의 단일 Skeleton을 사용합니다. 감지된 수: %d" % skeletons.size())
	if skeletons[0].get_bone_count() < 1 or skeletons[0].get_bone_count() > 128:
		scene.free()
		return _fail("BONE_LIMIT", "1–128본 스켈레톤만 편집할 수 있습니다.")
	var takes = []
	for player in players:
		for name in player.get_animation_list():
			if str(name) == "RESET":
				continue
			var animation = player.get_animation(name)
			takes.append({"name": str(name), "index": takes.size(), "duration": animation.length, "animation": animation, "player": player})
	if takes.is_empty():
		scene.free()
		return _fail("NO_ANIMATION_TAKES", "FBX에 가져올 AnimationStack이 없습니다.")
	return {"ok": true, "scene": scene, "skeleton_node": skeletons[0], "takes": takes, "source_format": "binary" if binary else "ascii", "bytes": size, "sha256": _hash(bytes), "metadata": metadata, "warnings": warnings}

static func inspect_fbx(path: String) -> Dictionary:
	var loaded = _load_fbx(path)
	if not loaded.ok:
		return loaded
	var takes = []
	for take in loaded.takes:
		takes.append({"name": take.name, "index": take.index, "duration": take.duration})
	var result = {"ok": true, "takes": takes, "bone_count": loaded.skeleton_node.get_bone_count(), "format": loaded.source_format, "bytes": loaded.bytes, "sha256": loaded.sha256, "suggested_fps": 30, "warnings": loaded.warnings, "adapter": VERSION}
	loaded.scene.free()
	return result

static func import_fbx(path: String, options: Dictionary = {}) -> Dictionary:
	var fps = int(options.get("fps", 30))
	if fps < 1 or fps > 120:
		return _fail("INVALID_FPS", "FPS는 1–120 정수여야 합니다.")
	var loaded = _load_fbx(path, fps)
	if not loaded.ok:
		return loaded
	var take_index = int(options.get("take_index", 0))
	if take_index < 0 or take_index >= loaded.takes.size():
		loaded.scene.free()
		return _fail("INVALID_TAKE", "선택한 Take가 없습니다.")
	var take = loaded.takes[take_index]
	var animation: Animation = take.animation
	var skel: Skeleton3D = loaded.skeleton_node
	var frames = maxi(1, roundi(animation.length * fps))
	if frames > 4095:
		loaded.scene.free()
		return _fail("BAKE_KEY_LIMIT", "가져오기 샘플링은 트랙당 최대 4096키입니다. 소스 구간이나 FPS를 줄이세요.")
	var metadata = loaded.metadata
	var bone_metadata = metadata.get("bones", [])
	if not bone_metadata is Array:
		bone_metadata = []
	var bone_ids = []
	var display_names = []
	var bones = []
	var seen = {}
	var rig_transform = _ancestor_transform(skel, loaded.scene)
	for i in range(skel.get_bone_count()):
		var native_name = skel.get_bone_name(i)
		var bone_id = _safe_id(native_name)
		var display_name = native_name
		for record in bone_metadata:
			if record is Dictionary and record.get("fbx_name", "") == native_name:
				bone_id = _safe_id(str(record.get("id", bone_id)))
				display_name = str(record.get("name", display_name))
		if seen.has(bone_id):
			bone_id += "_%d" % i
		seen[bone_id] = true
		bone_ids.append(bone_id)
		display_names.append(display_name)
	for i in range(skel.get_bone_count()):
		var rest = skel.get_bone_rest(i)
		if skel.get_bone_parent(i) == -1:
			rest = rig_transform * rest
		var scale = rest.basis.get_scale()
		if rest.basis.determinant() <= 0.00000001 or scale.x <= 0.0 or scale.y <= 0.0 or scale.z <= 0.0:
			loaded.scene.free()
			return _fail("UNSUPPORTED_SCALE", "반사·음수·특이 scale은 canonical 편집 전에 변환해야 합니다.")
		bones.append({"id": bone_ids[i], "name": display_names[i], "parentId": null if skel.get_bone_parent(i) == -1 else bone_ids[skel.get_bone_parent(i)], "translation": _array(rest.origin), "rotation": _degrees(rest.basis), "scale": _array(scale)})
	var root_count = 0
	for bone in bones:
		if bone.parentId == null:
			root_count += 1
	if root_count != 1:
		loaded.scene.free()
		return _fail("ROOT_COUNT", "하나의 root bone이 필요합니다.")
	var skeleton_id = str(options.get("skeleton_id", metadata.get("skeleton_id", "rig:fbx_" + loaded.sha256.substr(0, 12))))
	var skeleton = {"id": skeleton_id, "name": str(metadata.get("skeleton_name", path.get_file().get_basename() + " Skeleton")), "unit": "m", "upAxis": "Y", "rotationOrder": "XYZ", "bones": bones}
	var clip_id = str(options.get("clip_id", "clip:fbx_" + loaded.sha256.substr(0, 12) + "_%d" % take_index))
	var clip = {"id": clip_id, "name": str(options.get("name", take.name)), "skeletonId": skeleton_id, "fps": fps, "durationFrames": frames, "rangeStart": 0, "rangeEnd": frames, "loop": bool(metadata.get("loop", false)), "rootMotion": str(options.get("root_motion", "preserve")), "tracks": {}, "source": {"kind": "fbx", "fileName": path.get_file(), "contentSha256": loaded.sha256, "format": loaded.source_format, "adapter": VERSION, "recipe": {"take_index": take_index, "take_name": take.name, "fps": fps, "sampled": true}}}
	var track_map = {}
	var ignored = 0
	for ti in range(animation.get_track_count()):
		var node_path = animation.track_get_path(ti)
		if node_path.get_subname_count() != 1:
			ignored += 1
			continue
		var index = skel.find_bone(str(node_path.get_subname(0)))
		var property = ""
		match animation.track_get_type(ti):
			Animation.TYPE_POSITION_3D: property = "translation"
			Animation.TYPE_ROTATION_3D: property = "rotation"
			Animation.TYPE_SCALE_3D: property = "scale"
		if index < 0 or property.is_empty():
			ignored += 1
			continue
		track_map[str(index) + ":" + property] = ti
	var key_count = 0
	for bi in range(bones.size()):
		var has_tracks = false
		for property in PROPERTIES:
			if track_map.has(str(bi) + ":" + property): has_tracks = true
		if not has_tracks:
			continue
		var sampled = {"translation": [], "rotation": [], "scale": []}
		for frame in range(frames + 1):
			var time = minf(float(frame) / fps, animation.length)
			var rest = skel.get_bone_rest(bi)
			var position = rest.origin
			var rotation = rest.basis.orthonormalized().get_rotation_quaternion()
			var scale = rest.basis.get_scale()
			if track_map.has(str(bi) + ":translation"):
				position = animation.position_track_interpolate(track_map[str(bi) + ":translation"], time)
			if track_map.has(str(bi) + ":rotation"):
				rotation = animation.rotation_track_interpolate(track_map[str(bi) + ":rotation"], time)
			if track_map.has(str(bi) + ":scale"):
				scale = animation.scale_track_interpolate(track_map[str(bi) + ":scale"], time)
			var transform = Transform3D(Basis(rotation).scaled_local(scale), position)
			if skel.get_bone_parent(bi) == -1:
				transform = rig_transform * transform
			sampled.translation.append(_array(transform.origin))
			sampled.rotation.append(_degrees(transform.basis))
			sampled.scale.append(_array(transform.basis.get_scale()))
		for property in PROPERTIES:
			# Preserve channels that were animated even when numerically constant.
			if not track_map.has(str(bi) + ":" + property) and skel.get_bone_parent(bi) != -1:
				continue
			for ai in range(3):
				var values = []
				var varying = false
				var previous = float(sampled[property][0][ai])
				for frame in range(frames + 1):
					var value = float(sampled[property][frame][ai])
					if property == "rotation" and frame > 0:
						value = previous + wrapf(value - previous, -180.0, 180.0)
					if absf(value - float(bones[bi][property][ai])) > 0.000001:
						varying = true
					values.append(value)
					previous = value
				if not varying:
					continue
				var track_id = "%s.%s.%s" % [bone_ids[bi], property, AXES[ai]]
				var keys = []
				for frame in range(frames + 1):
					keys.append({"id": "key_%d" % frame, "frame": frame, "value": values[frame], "interpolation": "linear", "inTangent": 0.0, "outTangent": 0.0})
				key_count += keys.size()
				if key_count > MAX_KEYS:
					loaded.scene.free()
					return _fail("TOTAL_KEY_LIMIT", "샘플링 결과가 전체 100,000키 제한을 넘습니다.")
				clip.tracks[track_id] = {"id": track_id, "boneId": bone_ids[bi], "property": property, "axis": AXES[ai], "keys": keys}
	var warnings = loaded.warnings.duplicate()
	warnings.append("Godot FBXDocument 결과를 %d FPS의 linear 채널로 샘플링합니다. 원본 곡선·제약·메시·스킨은 편집 문서에 보존하지 않습니다." % fps)
	if ignored > 0:
		warnings.append("본 TRS가 아닌 %d개 트랙을 제외했습니다." % ignored)
	var result = {"ok": true, "clip": clip, "skeleton": skeleton, "report": {"adapter": VERSION, "format": loaded.source_format, "take": take.name, "boneCount": bones.size(), "curveCount": clip.tracks.size(), "keyCount": key_count, "fps": fps, "durationFrames": frames, "warnings": warnings, "sha256": loaded.sha256}}
	loaded.scene.free()
	return result

static func sample_track(track: Dictionary, frame: float, fallback: float = 0.0) -> float:
	var keys = track.get("keys", [])
	if keys.is_empty(): return fallback
	if frame <= float(keys[0].frame): return float(keys[0].value)
	if frame >= float(keys[-1].frame): return float(keys[-1].value)
	for i in range(1, keys.size()):
		var b = keys[i]
		if frame == float(b.frame): return float(b.value)
		if frame < float(b.frame):
			var a = keys[i - 1]
			var span = float(b.frame - a.frame)
			var t = (frame - float(a.frame)) / span
			if a.interpolation == "step": return float(a.value)
			if a.interpolation == "cubic":
				return (2*t*t*t-3*t*t+1)*float(a.value)+(t*t*t-2*t*t+t)*span*float(a.get("outTangent",0)) + (-2*t*t*t+3*t*t)*float(b.value)+(t*t*t-t*t)*span*float(b.get("inTangent",0))
			return lerpf(float(a.value), float(b.value), t)
	return fallback

static func _track(clip: Dictionary, bone_id: String, property: String, axis: String) -> Dictionary:
	for track in clip.get("tracks", {}).values():
		if track.boneId == bone_id and track.property == property and track.axis == axis:
			return track
	return {}

static func _value(clip: Dictionary, bone: Dictionary, property: String, ai: int, frame: float) -> float:
	return sample_track(_track(clip, bone.id, property, AXES[ai]), frame, float(bone[property][ai]))

static func _local(clip: Dictionary, bone: Dictionary, frame: float, root_policy: String, range_start: int) -> Transform3D:
	var position = Vector3.ZERO
	var rotation = []
	var scale = Vector3.ONE
	for ai in range(3):
		var source_frame = range_start if root_policy != "preserve" and bone.parentId == null and ai != 1 else frame
		position[ai] = _value(clip, bone, "translation", ai, source_frame)
		rotation.append(_value(clip, bone, "rotation", ai, frame))
		scale[ai] = _value(clip, bone, "scale", ai, frame)
	return Transform3D(rotation_basis(rotation).scaled_local(scale), position)

static func to_animation(clip: Dictionary, skeleton: Dictionary) -> Animation:
	if not _validate_export(clip, skeleton).ok:
		return null
	var frames = int(clip.durationFrames)
	if (frames + 1) * skeleton.bones.size() * 3 > MAX_KEYS:
		return null
	var animation = Animation.new()
	animation.resource_name = str(clip.name)
	var fps_f := float(clip.fps)
	var inv_fps := 1.0 / fps_f
	animation.length = float(frames) * inv_fps
	animation.loop_mode = Animation.LOOP_LINEAR if clip.loop else Animation.LOOP_NONE
	var names = _bone_names(skeleton)
	# Pre-index tracks once in O(T) instead of O(bones * frames * 9 * tracks) linear scans.
	var track_map: Dictionary = {} # boneId -> Array[9] (tx,ty,tz, rx,ry,rz, sx,sy,sz)
	for track in clip.get("tracks", {}).values():
		var bid := str(track.boneId)
		var slot: Array
		if track_map.has(bid):
			slot = track_map[bid]
		else:
			slot = [null, null, null, null, null, null, null, null, null]
			track_map[bid] = slot
		var p_off := 0 if track.property == "translation" else (3 if track.property == "rotation" else 6)
		var a_off := 0 if track.axis == "x" else (1 if track.axis == "y" else 2)
		slot[p_off + a_off] = track
	var root_policy := str(clip.rootMotion)
	var range_start := float(clip.rangeStart)
	var lock_root_xz := (root_policy != "preserve")
	for bone in skeleton.bones:
		var bid := str(bone.id)
		var position = animation.add_track(Animation.TYPE_POSITION_3D)
		var rotation = animation.add_track(Animation.TYPE_ROTATION_3D)
		var scale = animation.add_track(Animation.TYPE_SCALE_3D)
		var track_path := NodePath("Skeleton3D:" + names[bid])
		animation.track_set_path(position, track_path)
		animation.track_set_path(rotation, track_path)
		animation.track_set_path(scale, track_path)
		animation.track_set_interpolation_type(position, Animation.INTERPOLATION_LINEAR)
		animation.track_set_interpolation_type(rotation, Animation.INTERPOLATION_LINEAR)
		animation.track_set_interpolation_type(scale, Animation.INTERPOLATION_LINEAR)
		var rest_t: Array = bone.translation
		var rest_r: Array = bone.rotation
		var rest_s: Array = bone.scale
		var tx0 := float(rest_t[0]); var ty0 := float(rest_t[1]); var tz0 := float(rest_t[2])
		var rx0 := float(rest_r[0]); var ry0 := float(rest_r[1]); var rz0 := float(rest_r[2])
		var sx0 := float(rest_s[0]); var sy0 := float(rest_s[1]); var sz0 := float(rest_s[2])
		if not track_map.has(bid):
			var rest_pos := Vector3(tx0, ty0, tz0)
			var rest_quat := Basis.from_euler(Vector3(deg_to_rad(rx0), deg_to_rad(ry0), deg_to_rad(rz0)), EULER_ORDER_ZYX).get_rotation_quaternion()
			var rest_scl := Vector3(sx0, sy0, sz0)
			animation.position_track_insert_key(position, 0.0, rest_pos)
			animation.rotation_track_insert_key(rotation, 0.0, rest_quat)
			animation.scale_track_insert_key(scale, 0.0, rest_scl)
			if frames > 0:
				animation.position_track_insert_key(position, animation.length, rest_pos)
				animation.rotation_track_insert_key(rotation, animation.length, rest_quat)
				animation.scale_track_insert_key(scale, animation.length, rest_scl)
			continue
		var slot: Array = track_map[bid]
		var is_root: bool = (bone.parentId == null)
		var lock_xz: bool = lock_root_xz and is_root
		var base_tx := tx0 if slot[0] == null else sample_track(slot[0], range_start, tx0)
		var base_tz := tz0 if slot[2] == null else sample_track(slot[2], range_start, tz0)
		for frame in range(frames + 1):
			var f_f := float(frame)
			var time := f_f * inv_fps
			var px := base_tx if lock_xz else (tx0 if slot[0] == null else sample_track(slot[0], f_f, tx0))
			var py := ty0 if slot[1] == null else sample_track(slot[1], f_f, ty0)
			var pz := base_tz if lock_xz else (tz0 if slot[2] == null else sample_track(slot[2], f_f, tz0))
			var rx := rx0 if slot[3] == null else sample_track(slot[3], f_f, rx0)
			var ry := ry0 if slot[4] == null else sample_track(slot[4], f_f, ry0)
			var rz := rz0 if slot[5] == null else sample_track(slot[5], f_f, rz0)
			var sx := sx0 if slot[6] == null else sample_track(slot[6], f_f, sx0)
			var sy := sy0 if slot[7] == null else sample_track(slot[7], f_f, sy0)
			var sz := sz0 if slot[8] == null else sample_track(slot[8], f_f, sz0)
			animation.position_track_insert_key(position, time, Vector3(px, py, pz))
			animation.rotation_track_insert_key(rotation, time, Basis.from_euler(Vector3(deg_to_rad(rx), deg_to_rad(ry), deg_to_rad(rz)), EULER_ORDER_ZYX).get_rotation_quaternion())
			animation.scale_track_insert_key(scale, time, Vector3(sx, sy, sz))
	animation.set_meta("playforge_clip_id", clip.id)
	animation.set_meta("playforge_skeleton_id", skeleton.id)
	animation.set_meta("playforge_source_fps", clip.fps)
	animation.set_meta("playforge_root_motion", clip.rootMotion)
	return animation

static func _resource_library(library: Dictionary, skeleton_id: String = "") -> Dictionary:
	var result = AnimationLibrary.new()
	var mapping = {}
	for clip in library.get("clips", {}).values():
		if not skeleton_id.is_empty() and clip.skeletonId != skeleton_id: continue
		if not library.get("skeletons", {}).has(clip.skeletonId): return _fail("MISSING_SKELETON", "클립 Skeleton이 없습니다.")
		var animation = to_animation(clip, library.skeletons[clip.skeletonId])
		if animation == null: return _fail("ANIMATION_BAKE_LIMIT", "Animation 리소스 생성 실패: 데이터 또는 100,000개 출력키 제한을 확인하세요.")
		var name = str(clip.name).replace("/", "_").replace(":", "_").replace(",", "_").replace("[", "_").replace("]", "_")
		if result.has_animation(name): name += "_" + str(mapping.size())
		result.add_animation(name, animation)
		mapping[clip.id] = name
	return {"ok": true, "resource": result, "mapping": mapping}

static func save_animation_library(library: Dictionary, path: String, skeleton_id: String = "") -> Dictionary:
	if not path.get_extension().to_lower() in ["tres", "res"]: return _fail("INVALID_EXTENSION", "AnimationLibrary는 .tres 또는 .res로 저장하세요.")
	var result = _resource_library(library, skeleton_id)
	if not result.ok: return result
	var error = ResourceSaver.save(result.resource, path)
	if error != OK: return _fail("RESOURCE_SAVE_FAILED", error_string(error))
	return {"ok": true, "path": path, "animation_count": result.mapping.size(), "mapping": result.mapping, "resource_type": "AnimationLibrary"}

static func build_preview_scene(library: Dictionary, clip_id: String) -> Node3D:
	if not library.get("clips", {}).has(clip_id): return null
	var clip = library.clips[clip_id]
	var skeleton = library.skeletons.get(clip.skeletonId, {})
	var library_result = _resource_library(library, clip.skeletonId)
	if not library_result.ok: return null
	var root = Node3D.new()
	root.name = "PlayForgeMotionPreview"
	var node = Skeleton3D.new()
	node.name = "Skeleton3D"
	root.add_child(node)
	node.owner = root
	var names = _bone_names(skeleton)
	var indices = {}
	for bone in skeleton.bones:
		node.add_bone(names[bone.id])
		indices[bone.id] = node.get_bone_count() - 1
	for bone in skeleton.bones:
		var i = indices[bone.id]
		if bone.parentId != null: node.set_bone_parent(i, indices[bone.parentId])
		var rest = Transform3D(rotation_basis(bone.rotation).scaled_local(_vector(bone.scale)), _vector(bone.translation))
		node.set_bone_rest(i, rest)
		node.set_bone_pose_position(i, rest.origin)
		node.set_bone_pose_rotation(i, rest.basis.orthonormalized().get_rotation_quaternion())
		node.set_bone_pose_scale(i, rest.basis.get_scale())
	var material = StandardMaterial3D.new()
	material.albedo_color = Color("a6cbb2")
	material.metallic = 0.25
	material.roughness = 0.45
	for bone in skeleton.bones:
		var attachment = BoneAttachment3D.new()
		attachment.name = "Joint_" + names[bone.id]
		attachment.bone_name = names[bone.id]
		node.add_child(attachment)
		attachment.owner = root
		var sphere = MeshInstance3D.new()
		var mesh = SphereMesh.new()
		mesh.radius = 0.04
		mesh.height = 0.08
		sphere.mesh = mesh
		sphere.material_override = material
		attachment.add_child(sphere)
		sphere.owner = root
		for child_bone in skeleton.bones:
			if child_bone.parentId != bone.id: continue
			var direction = _vector(child_bone.translation)
			if direction.length() < 0.001: continue
			var limb = MeshInstance3D.new()
			var cylinder = CylinderMesh.new()
			cylinder.top_radius = 0.025
			cylinder.bottom_radius = 0.035
			cylinder.height = direction.length()
			limb.mesh = cylinder
			limb.material_override = material
			limb.position = direction * 0.5
			limb.quaternion = Quaternion(Vector3.UP, direction.normalized())
			attachment.add_child(limb)
			limb.owner = root
	var player = AnimationPlayer.new()
	player.name = "AnimationPlayer"
	root.add_child(player)
	player.owner = root
	player.root_node = NodePath("..")
	player.add_animation_library("", library_result.resource)
	player.autoplay = library_result.mapping[clip_id]
	var camera = Camera3D.new()
	camera.name = "Camera3D"
	root.add_child(camera)
	camera.owner = root
	camera.position = Vector3(2.7, 1.8, 3.7)
	camera.transform = camera.transform.looking_at(Vector3(0, 0.9, 0), Vector3.UP)
	camera.current = true
	var light = DirectionalLight3D.new()
	light.name = "KeyLight"
	light.rotation_degrees = Vector3(-38, -30, 0)
	light.light_energy = 1.5
	root.add_child(light)
	light.owner = root
	var environment_node = WorldEnvironment.new()
	environment_node.name = "WorldEnvironment"
	var environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("172a35")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("afc2d0")
	environment.ambient_light_energy = 0.7
	environment_node.environment = environment
	root.add_child(environment_node)
	environment_node.owner = root
	return root

static func save_preview_scene(library: Dictionary, clip_id: String, path: String) -> Dictionary:
	if not path.get_extension().to_lower() in ["tscn", "scn"]: return _fail("INVALID_EXTENSION", "프리뷰 씬은 .tscn 또는 .scn으로 저장하세요.")
	var scene = build_preview_scene(library, clip_id)
	if scene == null: return _fail("SCENE_BUILD_FAILED", "클립·Skeleton·출력키 수를 확인하세요.")
	var packed = PackedScene.new()
	var result = packed.pack(scene)
	if result == OK: result = ResourceSaver.save(packed, path)
	scene.free()
	if result != OK: return _fail("SCENE_SAVE_FAILED", error_string(result))
	return {"ok": true, "path": path, "resource_type": "PackedScene", "clip_id": clip_id}

static func _validate_export(clip: Dictionary, skeleton: Dictionary) -> Dictionary:
	if skeleton.get("unit", "") != "m" or skeleton.get("upAxis", "") != "Y": return _fail("COORDINATES", "meter / Y-up Skeleton이 필요합니다.")
	if not skeleton.get("bones", null) is Array or skeleton.bones.is_empty() or skeleton.bones.size() > 128: return _fail("BONE_LIMIT", "1–128본이 필요합니다.")
	if int(clip.get("fps", 0)) < 1 or int(clip.get("fps", 0)) > 120 or int(clip.get("durationFrames", 0)) < 1: return _fail("INVALID_CLIP", "클립 FPS·길이를 확인하세요.")
	if not clip.get("tracks", null) is Dictionary: return _fail("INVALID_TRACKS", "클립 트랙을 확인하세요.")
	var names = {}
	var channels = {}
	for bone in skeleton.bones:
		if not bone is Dictionary or not bone.has("id") or names.has(bone.id): return _fail("INVALID_BONE", "중복되거나 유효하지 않은 본입니다.")
		names[bone.id] = true
		for property in PROPERTIES:
			if not bone.get(property, null) is Array or bone[property].size() != 3: return _fail("INVALID_TRS", "본 local TRS 배열이 필요합니다.")
			for value in bone[property]:
				if not (value is float or value is int) or not is_finite(float(value)) or (property == "scale" and value <= 0): return _fail("INVALID_TRS", "유한한 local TRS와 양수 scale이 필요합니다.")
	var root_count = 0
	for bone in skeleton.bones:
		if bone.get("parentId") == null: root_count += 1
		elif not names.has(bone.parentId): return _fail("MISSING_PARENT", "본 부모를 찾을 수 없습니다.")
		var visited = {}
		var current = bone
		while current.get("parentId") != null:
			if visited.has(current.id): return _fail("BONE_CYCLE", "본 계층 순환을 처리할 수 없습니다.")
			visited[current.id] = true
			for candidate in skeleton.bones:
				if candidate.id == current.parentId:
					current = candidate
					break
	if root_count != 1: return _fail("ROOT_COUNT", "하나의 root bone이 필요합니다.")
	for track in clip.tracks.values():
		if not names.has(track.get("boneId", "")) or not track.get("property", "") in PROPERTIES or not track.get("axis", "") in AXES: return _fail("INVALID_TRACK", "트랙의 본·속성·축이 올바르지 않습니다.")
		var channel = str(track.boneId) + ":" + str(track.property) + ":" + str(track.axis)
		if channels.has(channel): return _fail("DUPLICATE_CHANNEL", "중복 채널이 있습니다.")
		channels[channel] = true
		var last = -1.0
		if not track.get("keys", null) is Array: return _fail("INVALID_KEYS", "키 배열이 필요합니다.")
		for key in track.keys:
			if not key is Dictionary or not key.has("frame") or not key.has("value") or not is_finite(float(key.value)) or float(key.frame) <= last or float(key.frame) < 0 or float(key.frame) > float(clip.durationFrames): return _fail("INVALID_KEYS", "정렬된 유한한 키가 필요합니다.")
			if not key.get("interpolation", "") in ["linear", "step", "cubic"]: return _fail("INTERPOLATION", "키 보간을 확인하세요.")
			last = float(key.frame)
	return {"ok": true}

static func _q(value: String) -> String:
	return '"' + value.replace('\\', '\\\\').replace('"', '\\"').replace('\r', '\\r').replace('\n', '\\n') + '"'

static func _n(value) -> String:
	return str(value) if value is int else "%.12f" % float(value)

static func _pv(name: String, kind: String, values: Array, flag: String = "") -> String:
	var result = '\t\t\tP: ' + _q(name) + ', ' + _q(kind) + ', "", ' + _q(flag)
	for value in values:
		result += ', ' + (_q(value) if value is String else _n(value))
	return result + '\n'

static func _arr(name: String, values: Array) -> String:
	var strings = PackedStringArray()
	for value in values: strings.append(_n(value))
	return '\t\t' + name + ': *' + str(values.size()) + ' {\n\t\t\ta: ' + ','.join(strings) + '\n\t\t}\n'

static func export_fbx(clip: Dictionary, skeleton: Dictionary, path: String, options: Dictionary = {}) -> Dictionary:
	var validation = _validate_export(clip, skeleton)
	if not validation.ok: return validation
	if path.get_extension().to_lower() != "fbx": return _fail("INVALID_EXTENSION", "FBX 출력 경로는 .fbx 확장자를 사용하세요.")
	var start = 0 if options.get("range", "work") == "full" else int(clip.rangeStart)
	var end = int(clip.durationFrames) if options.get("range", "work") == "full" else int(clip.rangeEnd)
	var frames = end - start
	if start < 0 or end > int(clip.durationFrames) or frames < 1 or frames > 4095: return _fail("EXPORT_RANGE", "출력 구간은 1–4095프레임이며 클립 안에 있어야 합니다.")
	var policy = str(options.get("root_motion", clip.get("rootMotion", "preserve")))
	if not policy in ["preserve", "in_place", "extract"]: return _fail("ROOT_POLICY", "Root Motion 정책을 확인하세요.")
	var tracks = []
	for track in clip.tracks.values():
		if not track.keys.is_empty(): tracks.append(track)
	if tracks.is_empty(): return _fail("NO_TRACKS", "내보낼 키프레임 트랙이 없습니다.")
	if tracks.size() * (frames + 1) > MAX_KEYS: return _fail("BAKE_KEY_LIMIT", "출력은 전체 100,000키 이내여야 합니다.")
	var names = _bone_names(skeleton)
	var ids = {}
	var objects = []
	var connections = []
	var groups = []
	var metadata = {"schema": "playforge.fbx-identity/v1", "skeleton_id": skeleton.id, "skeleton_name": skeleton.name, "clip_id": clip.id, "loop": clip.loop, "bones": []}
	var root_bone = {}
	for i in range(skeleton.bones.size()):
		ids[skeleton.bones[i].id] = 1000 + i * 2
	for bone in skeleton.bones:
		if bone.parentId == null: root_bone = bone
		metadata.bones.append({"fbx_name": names[bone.id], "id": bone.id, "name": bone.name})
		var model_id = int(ids[bone.id])
		var attribute_id = model_id + 1
		objects.append('\tNodeAttribute: %d, %s, "LimbNode" {\n\t\tTypeFlags: "Skeleton"\n\t\tSkeletonType: %d\n\t\tProperties70: {\n%s\t\t}\n\t}\n' % [attribute_id, _q("NodeAttribute::" + names[bone.id]), 0 if bone.parentId == null else 1, _pv("Size", "double", [10])])
		objects.append('\tModel: %d, %s, "LimbNode" {\n\t\tVersion: 232\n\t\tProperties70: {\n%s\t\t}\n\t\tShading: T\n\t\tCulling: "CullingOff"\n\t}\n' % [model_id, _q("Model::" + names[bone.id]), _pv("Lcl Translation", "Lcl Translation", _array(_vector(bone.translation) * 100.0), "A") + _pv("Lcl Rotation", "Lcl Rotation", bone.rotation, "A") + _pv("Lcl Scaling", "Lcl Scaling", bone.scale, "A") + _pv("RotationOrder", "enum", [0]) + _pv("RotationActive", "bool", [1]) + _pv("InheritType", "enum", [1]) + _pv("PlayForgeBoneId", "KString", [str(bone.id)], "U")])
		connections.append('\tC: "OO", %d, %d' % [attribute_id, model_id])
		connections.append('\tC: "OO", %d, %d' % [model_id, 0 if bone.parentId == null else ids[bone.parentId]])
	var ticks_end = roundi(float(frames) / float(clip.fps) * KTIME)
	objects.append('\tAnimationStack: 20000, %s, "" {\n\t\tProperties70: {\n%s\t\t}\n\t}\n' % [_q("AnimStack::" + str(clip.name)), _pv("LocalStart", "KTime", [0]) + _pv("LocalStop", "KTime", [ticks_end]) + _pv("ReferenceStart", "KTime", [0]) + _pv("ReferenceStop", "KTime", [ticks_end]) + _pv("PlayForgeClipId", "KString", [str(clip.id)], "U")])
	objects.append('\tAnimationLayer: 20001, "AnimLayer::BaseLayer", "" {\n\t\tProperties70: {\n%s\t\t}\n\t}\n' % (_pv("Weight", "Number", [100]) + _pv("Mute", "bool", [0]) + _pv("BlendMode", "enum", [1])))
	connections.append('\tC: "OO", 20001, 20000')
	for track in tracks:
		var found = false
		for group in groups:
			if group.boneId == track.boneId and group.property == track.property: found = true
		if not found: groups.append({"boneId": track.boneId, "property": track.property})
	var curve_index = 0
	for gi in range(groups.size()):
		var group = groups[gi]
		var bone = {}
		for candidate in skeleton.bones:
			if candidate.id == group.boneId: bone = candidate
		var curve_node_id = 21000 + gi
		var factor = 100.0 if group.property == "translation" else 1.0
		var properties = ""
		for ai in range(3): properties += _pv("d|" + AXES[ai].to_upper(), "Number", [_value(clip, bone, group.property, ai, start) * factor], "A")
		objects.append('\tAnimationCurveNode: %d, %s, "" {\n\t\tProperties70: {\n%s\t\t}\n\t}\n' % [curve_node_id, _q("AnimCurveNode::" + names[bone.id] + "_" + group.property), properties])
		connections.append('\tC: "OO", %d, 20001' % curve_node_id)
		connections.append('\tC: "OP", %d, %d, %s' % [curve_node_id, ids[bone.id], _q(FBX_PROPERTIES[group.property])])
		for track in tracks:
			if track.boneId != bone.id or track.property != group.property: continue
			var times = []
			var values = []
			var flags = []
			var attributes = []
			var refs = []
			var frozen = policy != "preserve" and bone.parentId == null and track.property == "translation" and track.axis != "y"
			for frame in range(start, end + 1):
				times.append(roundi(float(frame - start) / float(clip.fps) * KTIME))
				values.append(_value(clip, bone, track.property, AXES.find(track.axis), start if frozen else frame) * factor)
				flags.append(4)
				attributes.append_array([0, 0, 0, 0])
				refs.append(1)
			var curve_id = 30000 + curve_index
			curve_index += 1
			objects.append('\tAnimationCurve: %d, %s, "" {\n\t\tDefault: %s\n\t\tKeyVer: 4008\n%s\t}\n' % [curve_id, _q("AnimCurve::" + names[bone.id] + "_" + track.property + "_" + track.axis), _n(values[0]), _arr("KeyTime", times) + _arr("KeyValueFloat", values) + _arr("KeyAttrFlags", flags) + _arr("KeyAttrDataFloat", attributes) + _arr("KeyAttrRefCount", refs)])
			connections.append('\tC: "OP", %d, %d, %s' % [curve_id, curve_node_id, _q("d|" + str(track.axis).to_upper())])
	var global_props = ""
	for axis in [["UpAxis", 1], ["UpAxisSign", 1], ["FrontAxis", 2], ["FrontAxisSign", 1], ["CoordAxis", 0], ["CoordAxisSign", 1]]: global_props += _pv(axis[0], "int", [axis[1]])
	global_props += _pv("UnitScaleFactor", "double", [1]) + _pv("OriginalUnitScaleFactor", "double", [1]) + _pv("TimeMode", "enum", [14]) + _pv("CustomFrameRate", "double", [clip.fps]) + _pv("TimeSpanStart", "KTime", [0]) + _pv("TimeSpanStop", "KTime", [ticks_end])
	var definitions = ""
	for definition in [["Model", skeleton.bones.size()], ["NodeAttribute", skeleton.bones.size()], ["AnimationStack", 1], ["AnimationLayer", 1], ["AnimationCurveNode", groups.size()], ["AnimationCurve", curve_index]]: definitions += '\tObjectType: %s {\n\t\tCount: %d\n\t}\n' % [_q(definition[0]), definition[1]]
	var text = '; FBX 7.4.0 project file\n; PlayForge native animation-only ASCII writer.\n; PlayForgeMeta: ' + Marshalls.utf8_to_base64(JSON.stringify(metadata)) + '\nFBXHeaderExtension: {\n\tFBXHeaderVersion: 1003\n\tFBXVersion: 7400\n\tCreator: "PlayForge Godot Native FBX writer 1.0"\n}\nGlobalSettings: {\n\tVersion: 1000\n\tProperties70: {\n' + global_props + '\t}\n}\nDocuments: {\n\tCount: 1\n\tDocument: 100, "Scene", "Scene" {\n\t\tProperties70: {\n' + _pv("SourceObject", "object", []) + _pv("ActiveAnimStackName", "KString", [str(clip.name)]) + '\t\t}\n\t\tRootNode: 0\n\t}\n}\nReferences: {\n}\nDefinitions: {\n\tVersion: 100\n\tCount: ' + str(objects.size()) + '\n' + definitions + '}\nObjects: {\n' + ''.join(objects) + '}\nConnections: {\n' + '\n'.join(connections) + '\n}\nTakes: {\n\tCurrent: ' + _q(str(clip.name)) + '\n\tTake: ' + _q(str(clip.name)) + ' {\n\t\tFileName: ""\n\t\tLocalTime: 0,' + str(ticks_end) + '\n\t\tReferenceTime: 0,' + str(ticks_end) + '\n\t}\n}\n'
	var file = FileAccess.open(path, FileAccess.WRITE)
	if file == null: return _fail("FILE_WRITE_FAILED", "FBX 출력 파일을 열 수 없습니다: " + path)
	file.store_string(text)
	file.flush()
	var write_error = file.get_error()
	file.close()
	if write_error != OK: return _fail("FILE_WRITE_FAILED", error_string(write_error))
	var sidecar_path = ""
	var warnings = ["본 계층과 TRS 애니메이션만 출력합니다. 메시·스킨·제약은 포함하지 않습니다.", "곡선을 매 프레임 linear 키로 Bake합니다. 프레임 사이 값은 근사됩니다."]
	if policy == "extract":
		var samples = []
		for frame in range(start, end + 1): samples.append({"frame": frame - start, "translation": [_value(clip, root_bone, "translation", 0, frame) - _value(clip, root_bone, "translation", 0, start), 0, _value(clip, root_bone, "translation", 2, frame) - _value(clip, root_bone, "translation", 2, start)]})
		sidecar_path = path.get_basename() + ".root-motion.json"
		var sidecar = FileAccess.open(sidecar_path, FileAccess.WRITE)
		if sidecar != null:
			sidecar.store_string(JSON.stringify({"schema": "playforge.root-motion/v1", "clipId": clip.id, "fps": clip.fps, "unit": "m", "sourceRange": {"start": start, "end": end}, "samples": samples}, "\t"))
			sidecar.close()
		else:
			warnings.append("FBX는 저장했으나 root motion sidecar 파일 저장에 실패했습니다.")
			sidecar_path = ""
	var bytes = text.to_utf8_buffer()
	var receipt = {"kind": "fbx-export", "filename": path.get_file(), "bytes": bytes.size(), "sha256": _hash(bytes), "clipId": clip.id, "profile": "ASCII FBX 7.4 / native Godot TRS", "createdAt": Time.get_datetime_string_from_system(true), "rootMotion": policy, "range": str(options.get("range", "work"))}
	return {"ok": true, "path": path, "receipt": receipt, "sidecar_path": sidecar_path, "report": {"adapter": VERSION, "format": "ascii", "fbxVersion": 7400, "boneCount": skeleton.bones.size(), "curveCount": curve_index, "keyCount": tracks.size() * (frames + 1), "fps": clip.fps, "sourceRange": {"start": start, "end": end}, "rootMotion": policy, "warnings": warnings}}
