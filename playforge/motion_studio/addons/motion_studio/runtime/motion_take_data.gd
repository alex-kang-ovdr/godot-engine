@tool
class_name MotionTakeData
extends Resource

# Decision D7=A: Godot native zstd binary Take v4 (*.take.res).
# Stores graph_id + semantic_hash + index_to_state_id/edge_id mapping recorded at capture start.
# Replay applies recorded bone poses directly with 0 live StateMachine/GDScript execution.

const MAX_BYTES := 134217728 # 128 MiB

@export var format_version: int = 4
@export var graph_id: String = ""
@export var semantic_hash: String = ""
@export var ragdoll_id: String = ""
@export var ragdoll_hash: String = ""
@export var rig_bone_hash: String = ""
@export var fps: float = 60.0
@export var bone_count: int = 0

@export var index_to_state_id: PackedStringArray = PackedStringArray()
@export var index_to_edge_id: PackedStringArray = PackedStringArray()
@export var frame_times: PackedFloat32Array = PackedFloat32Array()
@export var frame_state_idx: PackedInt32Array = PackedInt32Array()
@export var frame_root_xf: PackedFloat32Array = PackedFloat32Array() # 7 floats/frame (pos3 + quat4)
@export var frame_bone_poses: PackedFloat32Array = PackedFloat32Array() # 7 floats * bone_count * frame
@export var frame_events: Array = []

static func compute_rig_bone_hash(skeleton: Skeleton3D) -> String:
	if not is_instance_valid(skeleton):
		return ""
	var parts := PackedStringArray()
	for i in skeleton.get_bone_count():
		parts.append("%d:%s:%d" % [i, skeleton.get_bone_name(i), skeleton.get_bone_parent(i)])
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update("\n".join(parts).to_utf8_buffer())
	return ctx.finish().hex_encode()

func begin_capture(p_graph_id: String, p_semantic_hash: String, skeleton: Skeleton3D, state_list: Array, edge_list: Array, p_ragdoll_id: String = "", p_ragdoll_hash: String = "") -> void:
	format_version = 4
	graph_id = p_graph_id
	semantic_hash = p_semantic_hash
	ragdoll_id = p_ragdoll_id
	ragdoll_hash = p_ragdoll_hash
	rig_bone_hash = compute_rig_bone_hash(skeleton)
	bone_count = skeleton.get_bone_count() if is_instance_valid(skeleton) else 0
	index_to_state_id = PackedStringArray(state_list.map(func(x): return str(x)))
	index_to_edge_id = PackedStringArray(edge_list.map(func(x): return str(x)))
	frame_times = PackedFloat32Array()
	frame_state_idx = PackedInt32Array()
	frame_root_xf = PackedFloat32Array()
	frame_bone_poses = PackedFloat32Array()
	frame_events = []

func record_frame(t_sec: float, actor: Node3D, skeleton: Skeleton3D, state_id: String, events_now: Array = []) -> void:
	frame_times.append(t_sec)
	var s_idx := Array(index_to_state_id).find(state_id)
	frame_state_idx.append(s_idx)
	var root_p := actor.global_position if is_instance_valid(actor) else Vector3.ZERO
	var root_q := actor.global_basis.orthonormalized().get_rotation_quaternion() if is_instance_valid(actor) else Quaternion.IDENTITY
	frame_root_xf.append_array([root_p.x, root_p.y, root_p.z, root_q.x, root_q.y, root_q.z, root_q.w])
	if is_instance_valid(skeleton):
		for bi in bone_count:
			var bp := skeleton.get_bone_pose_position(bi)
			var bq := skeleton.get_bone_pose_rotation(bi).normalized()
			frame_bone_poses.append_array([bp.x, bp.y, bp.z, bq.x, bq.y, bq.z, bq.w])
	frame_events.append(events_now.duplicate())

func frame_count() -> int:
	return frame_times.size()

func matches_graph(current_graph_id: String, current_semantic_hash: String) -> bool:
	return graph_id == current_graph_id and semantic_hash == current_semantic_hash

func apply_frame(frame_idx: int, actor: Node3D, skeleton: Skeleton3D, replay_only: bool = true) -> Dictionary:
	if frame_idx < 0 or frame_idx >= frame_times.size():
		return {"ok": false, "error": "frame out of range"}
	if is_instance_valid(skeleton) and rig_bone_hash != "" and compute_rig_bone_hash(skeleton) != rig_bone_hash:
		return {"ok": false, "error": "rig bone hash mismatch"}
	var roff := frame_idx * 7
	if is_instance_valid(actor) and roff + 6 < frame_root_xf.size():
		var rp := Vector3(frame_root_xf[roff], frame_root_xf[roff + 1], frame_root_xf[roff + 2])
		var rq := Quaternion(frame_root_xf[roff + 3], frame_root_xf[roff + 4], frame_root_xf[roff + 5], frame_root_xf[roff + 6]).normalized()
		actor.global_transform = Transform3D(Basis(rq), rp)
	if is_instance_valid(skeleton) and bone_count > 0:
		var base := frame_idx * bone_count * 7
		if base + bone_count * 7 <= frame_bone_poses.size():
			for bi in bone_count:
				var o := base + bi * 7
				skeleton.set_bone_pose_position(bi, Vector3(frame_bone_poses[o], frame_bone_poses[o + 1], frame_bone_poses[o + 2]))
				skeleton.set_bone_pose_rotation(bi, Quaternion(frame_bone_poses[o + 3], frame_bone_poses[o + 4], frame_bone_poses[o + 5], frame_bone_poses[o + 6]).normalized())
	var s_idx := int(frame_state_idx[frame_idx])
	var s_id := str(index_to_state_id[s_idx]) if s_idx >= 0 and s_idx < index_to_state_id.size() else ""
	return {
		"ok": true,
		"replay_only": replay_only,
		"time": float(frame_times[frame_idx]),
		"state_id": s_id,
		"events": frame_events[frame_idx] if frame_idx < frame_events.size() else [],
	}
