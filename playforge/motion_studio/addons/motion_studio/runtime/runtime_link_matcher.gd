@tool
class_name RuntimeLinkMatcher
extends RefCounted

# Motion Studio Common Spec (Dev-Only Standalone Read-Only Runtime Link):
# - Protocol compatibility handshake (major/minor)
# - Same-PC Behavior path & document ID resolution (NO strict hash gate; mismatch -> warning allowed)
# - GUID -> Unique Name -> Unambiguous topological link matching for States, Flow nodes, Transitions
# - Unmatched items -> "Unknown" display & highlight omitted only
# - Strict bounds checking for external array indices (never trust raw remote indices)
# - Skeleton mismatch detection -> degrades 3D preview ONLY while keeping Graph/Flow/Vars/Timeline live

const PROTOCOL_NAME := "motionflow.livelink"
const PROTOCOL_MAJOR := 2
const PROTOCOL_MINOR := 0
const UNKNOWN_LABEL := "Unknown"
const SKELETON_OVERLAP_MIN := 0.5

static func check_protocol_compatibility(remote_name: String, remote_major: int, remote_minor: int) -> Dictionary:
	if remote_name != "" and remote_name != PROTOCOL_NAME:
		return {
			"ok": false,
			"code": "PROTOCOL_INCOMPATIBLE",
			"warning": "",
			"message": "프로토콜 불일치: expected %s, got %s" % [PROTOCOL_NAME, remote_name],
		}
	if remote_major != PROTOCOL_MAJOR:
		return {
			"ok": false,
			"code": "PROTOCOL_INCOMPATIBLE",
			"warning": "",
			"message": "프로토콜 메이저 버전 불일치: local v%d.%d vs remote v%d.%d" % [
				PROTOCOL_MAJOR, PROTOCOL_MINOR, remote_major, remote_minor
			],
		}
	var warn := ""
	if remote_minor != PROTOCOL_MINOR:
		warn = "프로토콜 마이너 버전 차이 (local v%d.%d vs remote v%d.%d) — 호환 모드로 계속 연결" % [
			PROTOCOL_MAJOR, PROTOCOL_MINOR, remote_major, remote_minor
		]
	return {
		"ok": true,
		"code": "OK",
		"warning": warn,
		"message": "",
	}

static func _norm_path(p: String) -> String:
	var s := p.strip_edges().replace("\\", "/")
	while s.ends_with("/") and s.length() > 1:
		s = s.left(s.length() - 1)
	if OS.get_name() == "Windows":
		return s.to_lower()
	return s

static func evaluate_document_match(local_info: Dictionary, remote_info: Dictionary) -> Dictionary:
	# Never enforces hash equality. Prioritizes same-PC actual Behavior path & document ID;
	# any mismatch is explicitly allowed with a clear warning.
	var l_path := _norm_path(str(local_info.get("behavior_path", "")))
	var r_path := _norm_path(str(remote_info.get("behavior_path", "")))
	var l_doc := str(local_info.get("document_id", "")).strip_edges()
	var r_doc := str(remote_info.get("document_id", "")).strip_edges()
	var l_file := str(local_info.get("behavior_file", "")).get_file().to_lower()
	var r_file := str(remote_info.get("behavior_file", "")).get_file().to_lower()

	if l_path != "" and r_path != "" and l_path == r_path:
		var warn := ""
		if l_doc != "" and r_doc != "" and l_doc != r_doc:
			warn = "문서 ID 불일치 (경로는 일치: local=%s, remote=%s) — 경고 허용" % [l_doc, r_doc]
		return {"allowed": true, "matched": true, "matched_by": "path", "warning": warn}

	if l_doc != "" and r_doc != "" and l_doc == r_doc:
		var warn := ""
		if l_path != "" and r_path != "" and l_path != r_path:
			warn = "Behavior 경로 불일치 (문서 ID 일치: %s) — 경고 허용" % l_doc
		return {"allowed": true, "matched": true, "matched_by": "document_id", "warning": warn}

	if l_file != "" and r_file != "" and l_file == r_file:
		return {
			"allowed": true,
			"matched": true,
			"matched_by": "filename",
			"warning": "Behavior 파일명만 일치 (경로/문서 ID 상이) — 경고 허용",
		}

	var r_desc := str(remote_info.get("behavior_path", remote_info.get("behavior_file", remote_info.get("document_id", "unknown"))))
	var l_desc := str(local_info.get("behavior_path", local_info.get("behavior_file", local_info.get("document_id", "none"))))
	return {
		"allowed": true,
		"matched": false,
		"matched_by": "mismatch",
		"warning": "Behavior 불일치 (remote=%s vs local=%s) — 해시 강제 없이 경고 허용, 읽기 전용 연동 유지" % [r_desc, l_desc],
	}

static func resolve_state(local_graph: Dictionary, remote_guid: String, remote_name: String) -> Dictionary:
	var nodes: Dictionary = local_graph.get("nodes", {}) if local_graph.get("nodes") is Dictionary else {}
	if nodes.is_empty():
		return {"matched": false, "local_id": "", "display": UNKNOWN_LABEL, "matched_by": "unknown"}

	var g := remote_guid.strip_edges()
	var nm := remote_name.strip_edges()

	# 1. GUID exact match (node.guid or exact state ID matching GUID)
	if g != "":
		for sid in nodes.keys():
			var nd = nodes[sid]
			if nd is Dictionary and str(nd.get("guid", "")) == g:
				return {"matched": true, "local_id": str(sid), "display": str(nd.get("name", sid)), "matched_by": "guid"}
		if nodes.has(g):
			var nd_g = nodes[g]
			return {"matched": true, "local_id": g, "display": str(nd_g.get("name", g)) if nd_g is Dictionary else g, "matched_by": "guid"}

	# 2. Unique Name / State ID match (ambiguous duplicates do NOT blindly match)
	if nm != "":
		if nodes.has(nm):
			var nd_id = nodes[nm]
			return {"matched": true, "local_id": nm, "display": str(nd_id.get("name", nm)) if nd_id is Dictionary else nm, "matched_by": "unique_id"}
		var name_hits: Array = []
		for sid in nodes.keys():
			var nd = nodes[sid]
			if nd is Dictionary and str(nd.get("name", "")) == nm:
				name_hits.append(str(sid))
		if name_hits.size() == 1:
			var only_sid: String = name_hits[0]
			var only_nd: Dictionary = nodes[only_sid]
			return {"matched": true, "local_id": only_sid, "display": str(only_nd.get("name", only_sid)), "matched_by": "unique_name"}

	return {"matched": false, "local_id": "", "display": UNKNOWN_LABEL, "matched_by": "unknown"}

static func resolve_flow_node(local_graph: Dictionary, remote_guid: String, remote_name: String, remote_parent_local_id: String = "") -> Dictionary:
	# Flow nodes in MotionStudio include states + child generator/modifier entries attached to states.
	var st_hit := resolve_state(local_graph, remote_guid, remote_name)
	if bool(st_hit.matched):
		return st_hit

	var nodes: Dictionary = local_graph.get("nodes", {}) if local_graph.get("nodes") is Dictionary else {}
	var g := remote_guid.strip_edges()
	var nm := remote_name.strip_edges()

	# Check explicit flow_nodes / child clips & modifiers across states
	var guid_hits: Array = []
	var name_hits: Array = []
	var parent_hits: Array = []
	for sid in nodes.keys():
		var nd = nodes[sid]
		if not (nd is Dictionary):
			continue
		var children: Array = []
		if nd.has("flow_nodes") and nd.flow_nodes is Array:
			children.append_array(nd.flow_nodes)
		var clip_name := str(nd.get("clip", ""))
		if clip_name != "":
			children.append({"guid": str(nd.get("clip_guid", "")), "id": str(sid) + "::clip", "name": clip_name, "parent": str(sid)})
		var layer_clip := str(nd.get("layer_clip", ""))
		if layer_clip != "":
			children.append({"guid": str(nd.get("layer_guid", "")), "id": str(sid) + "::layer", "name": layer_clip, "parent": str(sid)})
		for ch in children:
			if not (ch is Dictionary):
				continue
			var cid := str(ch.get("id", ch.get("name", "")))
			var cname := str(ch.get("name", cid))
			var cguid := str(ch.get("guid", ""))
			if g != "" and cguid != "" and cguid == g:
				guid_hits.append({"id": cid, "name": cname})
			if nm != "" and (cname == nm or cid == nm):
				name_hits.append({"id": cid, "name": cname, "parent": str(sid)})
				if remote_parent_local_id != "" and str(sid) == remote_parent_local_id:
					parent_hits.append({"id": cid, "name": cname})

	if guid_hits.size() == 1:
		return {"matched": true, "local_id": guid_hits[0].id, "display": guid_hits[0].name, "matched_by": "guid"}
	if name_hits.size() == 1:
		return {"matched": true, "local_id": name_hits[0].id, "display": name_hits[0].name, "matched_by": "unique_name"}
	if parent_hits.size() == 1:
		return {"matched": true, "local_id": parent_hits[0].id, "display": parent_hits[0].name, "matched_by": "relation"}
	return {"matched": false, "local_id": "", "display": UNKNOWN_LABEL, "matched_by": "unknown"}

static func resolve_transition(
	local_graph: Dictionary,
	remote_guid: String,
	remote_name: String,
	from_local_id: String = "",
	to_local_id: String = "",
	event_name: String = ""
) -> Dictionary:
	var edges: Dictionary = local_graph.get("edges", {}) if local_graph.get("edges") is Dictionary else {}
	if edges.is_empty():
		return {"matched": false, "local_id": "", "display": UNKNOWN_LABEL, "matched_by": "unknown"}

	var g := remote_guid.strip_edges()
	var nm := remote_name.strip_edges()

	# 1. GUID exact match
	if g != "":
		for eid in edges.keys():
			var ed = edges[eid]
			if ed is Dictionary and str(ed.get("guid", "")) == g:
				return {"matched": true, "local_id": str(eid), "display": str(ed.get("name", eid)), "matched_by": "guid"}
		if edges.has(g):
			return {"matched": true, "local_id": g, "display": g, "matched_by": "guid"}

	# 2. Unique Name / Edge ID match
	if nm != "":
		if edges.has(nm):
			return {"matched": true, "local_id": nm, "display": nm, "matched_by": "unique_id"}
		var name_hits: Array = []
		for eid in edges.keys():
			var ed = edges[eid]
			if ed is Dictionary and str(ed.get("name", "")) == nm:
				name_hits.append(str(eid))
		if name_hits.size() == 1:
			return {"matched": true, "local_id": name_hits[0], "display": nm, "matched_by": "unique_name"}

	# 3. Unambiguous topological connection (from -> to, narrowed by event_name if needed)
	if from_local_id != "" and to_local_id != "":
		var link_hits: Array = []
		var ev_hits: Array = []
		for eid in edges.keys():
			var ed = edges[eid]
			if not (ed is Dictionary):
				continue
			var ef := str(ed.get("from", ""))
			var et := str(ed.get("to", ""))
			var src_ok := (ef == from_local_id)
			if not src_ok and ef == "*":
				src_ok = true
				var exs = ed.get("exclude_from", [])
				if exs is Array and from_local_id in exs:
					src_ok = false
				else:
					var fgs = ed.get("from_groups", [])
					if fgs is Array and not fgs.is_empty():
						src_ok = false
						var nodes_d: Dictionary = local_graph.get("nodes", {}) if local_graph.get("nodes") is Dictionary else {}
						var sg: String = str(nodes_d.get(from_local_id, {}).get("group", ""))
						for fg_v in fgs:
							var fg := str(fg_v)
							if fg != "" and (sg == fg or sg.begins_with(fg + "/")):
								src_ok = true
								break
				if src_ok and str(ed.get("guard", "")).strip_edges() != "":
					var mg := preload("res://addons/motion_studio/runtime/motion_graph.gd")
					if mg.static_eval_guard(local_graph, from_local_id, str(ed.guard)) == 0:
						src_ok = false
			if src_ok and et == to_local_id:
				link_hits.append(str(eid))
				var eev := str(ed.get("event_name", eid))
				if event_name != "" and (eev == event_name or str(eid) == event_name):
					ev_hits.append(str(eid))
		if ev_hits.size() == 1:
			return {"matched": true, "local_id": ev_hits[0], "display": ev_hits[0], "matched_by": "relation_event"}
		if link_hits.size() == 1:
			return {"matched": true, "local_id": link_hits[0], "display": link_hits[0], "matched_by": "relation"}

	return {"matched": false, "local_id": "", "display": UNKNOWN_LABEL, "matched_by": "unknown"}

static func safe_array_get(arr: Array, idx: int, fallback = null):
	if idx < 0 or idx >= arr.size():
		return fallback
	return arr[idx]

static func build_skeleton_bone_map(remote_bones: Array, local_skeleton: Skeleton3D) -> Dictionary:
	# Maps remote pose array entries by bone name (strictly bounds-checked), never blindly trusting external indices.
	if not is_instance_valid(local_skeleton):
		return {
			"compatible": false,
			"preview_3d_limited": true,
			"matched_count": 0,
			"remote_count": remote_bones.size(),
			"local_count": 0,
			"overlap_ratio": 0.0,
			"pairs": [],
			"reason": "로컬 3D 스켈레톤 없음 — 3D 프리뷰만 제한",
		}
	var local_count: int = local_skeleton.get_bone_count()
	if local_count <= 0 or remote_bones.is_empty():
		return {
			"compatible": false,
			"preview_3d_limited": true,
			"matched_count": 0,
			"remote_count": remote_bones.size(),
			"local_count": local_count,
			"overlap_ratio": 0.0,
			"pairs": [],
			"reason": "스켈레톤 본 정보 비어 있음 (remote=%d, local=%d) — 3D 프리뷰만 제한" % [remote_bones.size(), local_count],
		}
	var local_by_name := {}
	for li in local_count:
		local_by_name[local_skeleton.get_bone_name(li)] = li
	var pairs: Array = []
	for ri in remote_bones.size():
		var bname := str(remote_bones[ri])
		if local_by_name.has(bname):
			var li: int = int(local_by_name[bname])
			if li >= 0 and li < local_count:
				pairs.append([ri, li])
	var denom := maxi(remote_bones.size(), local_count)
	var ratio: float = float(pairs.size()) / float(maxi(1, denom))
	var ok := pairs.size() > 0 and ratio >= SKELETON_OVERLAP_MIN
	return {
		"compatible": ok,
		"preview_3d_limited": not ok,
		"matched_count": pairs.size(),
		"remote_count": remote_bones.size(),
		"local_count": local_count,
		"overlap_ratio": snappedf(ratio, 0.001),
		"pairs": pairs,
		"reason": "" if ok else "스켈레톤 불일치 (일치 본 %d/%d, %.0f%%) — 3D 프리뷰만 제한하고 그래프·모니터링 유지" % [
			pairs.size(), denom, ratio * 100.0
		],
	}

static func apply_pose_safely(local_skeleton: Skeleton3D, pose_arr: Array, bone_map: Dictionary) -> Dictionary:
	# Strictly bounds-checked pose application using verified (remote_idx, local_idx) pairs.
	if not is_instance_valid(local_skeleton) or bool(bone_map.get("preview_3d_limited", true)):
		return {"applied": 0, "skipped_oob": 0}
	var local_count := local_skeleton.get_bone_count()
	var pose_len := pose_arr.size()
	var applied := 0
	var skipped_oob := 0
	for pair in bone_map.get("pairs", []):
		if not (pair is Array) or pair.size() < 2:
			skipped_oob += 1
			continue
		var ri: int = int(pair[0])
		var li: int = int(pair[1])
		var j := ri * 7
		if ri < 0 or li < 0 or li >= local_count or j < 0 or j + 6 >= pose_len:
			skipped_oob += 1
			continue
		local_skeleton.set_bone_pose_position(li, Vector3(float(pose_arr[j]), float(pose_arr[j + 1]), float(pose_arr[j + 2])))
		local_skeleton.set_bone_pose_rotation(li, Quaternion(float(pose_arr[j + 3]), float(pose_arr[j + 4]), float(pose_arr[j + 5]), float(pose_arr[j + 6])).normalized())
		applied += 1
	return {"applied": applied, "skipped_oob": skipped_oob}
