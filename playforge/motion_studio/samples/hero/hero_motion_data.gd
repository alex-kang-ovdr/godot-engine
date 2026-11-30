@tool
extends Resource
## Standalone Godot binary Resource storing the internalized 85-bone Hero skeleton
## rest hierarchy and 5 locomotion clips (idle, idle_to_walk, walk, run, turn)
## inside PlayForge Motion Studio (zero dependency on animation_studio or external SDKs).

const NATIVE_MOTION_RES := "res://samples/hero/hero_motion.res"
const NATIVE_SKIN_GLB := "res://samples/hero/hero_skin.glb"

@export var schema_version: int = 1
@export var bone_names: PackedStringArray = PackedStringArray()
@export var bone_parents: PackedInt32Array = PackedInt32Array()
@export var bone_binds: PackedFloat32Array = PackedFloat32Array()
@export var packed_clips: Dictionary = {}


func to_motion_dict() -> Dictionary:
	var bones_out: Array = []
	var n_bones := bone_names.size()
	bones_out.resize(n_bones)
	for i in n_bones:
		var o := i * 10
		bones_out[i] = {
			"name": bone_names[i],
			"parent": bone_parents[i],
			"bind": {
				"translation": [bone_binds[o + 0], bone_binds[o + 1], bone_binds[o + 2]],
				"rotation": [bone_binds[o + 3], bone_binds[o + 4], bone_binds[o + 5], bone_binds[o + 6]],
				"scale": [bone_binds[o + 7], bone_binds[o + 8], bone_binds[o + 9]],
			},
		}

	var clips_out: Dictionary = {}
	for clip_key in packed_clips:
		var pc: Dictionary = packed_clips[clip_key]
		var t_bones: PackedInt32Array = pc.track_bones
		var t_counts: PackedInt32Array = pc.track_key_counts
		var t_data: PackedFloat32Array = pc.track_data
		var tracks_out: Array = []
		tracks_out.resize(t_bones.size())
		var cursor := 0
		for ti in t_bones.size():
			var cnt := t_counts[ti]
			var keys_out: Array = []
			keys_out.resize(cnt)
			for ki in cnt:
				keys_out[ki] = {
					"time": t_data[cursor + 0],
					"translation": [t_data[cursor + 1], t_data[cursor + 2], t_data[cursor + 3]],
					"rotation": [t_data[cursor + 4], t_data[cursor + 5], t_data[cursor + 6], t_data[cursor + 7]],
					"scale": [t_data[cursor + 8], t_data[cursor + 9], t_data[cursor + 10]],
				}
				cursor += 11
			tracks_out[ti] = {"bone": t_bones[ti], "keys": keys_out}

		var r_data: PackedFloat32Array = pc.root_data
		var r_count := r_data.size() / 8
		var r_keys: Array = []
		r_keys.resize(r_count)
		for ri in r_count:
			var ro := ri * 8
			r_keys[ri] = {
				"time": r_data[ro + 0],
				"translation": [r_data[ro + 1], r_data[ro + 2], r_data[ro + 3]],
				"rotation": [r_data[ro + 4], r_data[ro + 5], r_data[ro + 6], r_data[ro + 7]],
			}

		clips_out[str(clip_key)] = {
			"duration": float(pc.duration),
			"frame_count": int(pc.get("frame_count", 0)),
			"tracks": tracks_out,
			"root_motion": {"keys": r_keys} if not r_keys.is_empty() else null,
		}

	return {
		"schema_version": schema_version,
		"skeleton": {"bones": bones_out},
		"clips": clips_out,
	}


static func load_motion_dict() -> Dictionary:
	if not FileAccess.file_exists(NATIVE_MOTION_RES):
		return {}
	var res = ResourceLoader.load(NATIVE_MOTION_RES)
	if res != null and res.has_method("to_motion_dict"):
		return res.call("to_motion_dict")
	return {}
