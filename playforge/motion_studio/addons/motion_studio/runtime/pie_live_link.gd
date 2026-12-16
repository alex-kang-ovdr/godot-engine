@tool
extends Node

# Havok Animation Studio (HAS) 2015.1 Remote Debugging / Visual Debugger Live Link Hub for Godot PIE
# Enables MULTIPLE running character instances across 1..N PIE / game processes to be monitored
# and controlled concurrently by MULTIPLE simultaneous MotionStudio windows/docks over TCP NDJSON:
# - Live state, active nodes, internal state, skeleton pose, velocity & event stream
# - Real-time remote Event Raising (raise_event -> triggers character transition live in PIE)
# - Real-time remote Typed Variable Modification (bool / int / float via set_variable)
# - Real-time HAS Internal State Snapshot & Restore (get_internal_state / restore_internal_state)

const DISCOVERY_DIR := "user://motion_studio_live"
static var discovery_dir_override: String = ""
const PORT_MIN := 17650
const PORT_MAX := 17669
const HUB_NODE_NAME := "MotionStudioLiveLink"
const LiveLinkTransport = preload("res://addons/motion_studio/runtime/live_link_transport.gd")
const RuntimeLinkMatcher = preload("res://addons/motion_studio/runtime/runtime_link_matcher.gd")
const BIN2_WIRE_MAGIC := 0x02

static var _active_hub = null

var server := TCPServer.new()
var listen_port: int = 0
var session_id: String = ""
var session_file_path: String = ""
var instances := {}          # instance_id -> {id, name, actor, skeleton, bindings, extra_event_cb, last_tick, last_state, pending_events}
var clients: Array = []      # Array of {peer, buf, subscribed_id, include_pose, pose_format, hz, encoding, _last_sent_ms, studio_id}
var _rebuilding_actors: Dictionary = {}
var _file_locks: Dictionary = {}
var _file_lock_seq: Dictionary = {}
var _lock_sweep_accum: float = 0.0
var _discovery_accum: float = 0.0
var _stream_accum: float = 0.0
var stream_interval_sec: float = 0.033 # ~30 Hz live telemetry/pose stream

static var _simulate_release_build_for_test: bool = false

static func is_dev_build() -> bool:
	if _simulate_release_build_for_test:
		return false
	return OS.is_debug_build() or Engine.is_editor_hint() or OS.has_feature("editor") or OS.has_feature("debug")

static func should_auto_start() -> bool:
	if Engine.is_editor_hint():
		return false
	if not is_dev_build():
		return false
	if OS.has_environment("MOTION_STUDIO_LIVE_LINK"):
		return OS.get_environment("MOTION_STUDIO_LIVE_LINK") != "0"
	return DisplayServer.get_name() != "headless"

static func ensure_hub(tree: SceneTree, force_start := false, preferred_port := 0):
	if tree == null or tree.root == null:
		return null
	var existing = tree.root.get_node_or_null(HUB_NODE_NAME)
	if not is_instance_valid(existing) and is_instance_valid(_active_hub):
		existing = _active_hub
	if is_instance_valid(existing):
		if not existing.is_inside_tree():
			if tree.root.is_node_ready():
				tree.root.add_child(existing)
			else:
				tree.root.add_child.call_deferred(existing)
		if force_start and not existing.server.is_listening():
			existing.start_server(preferred_port)
		return existing
	if not force_start and not should_auto_start():
		return null
	var hub = load("res://addons/motion_studio/runtime/pie_live_link.gd").new()
	hub.name = HUB_NODE_NAME
	_active_hub = hub
	hub.start_server(preferred_port)
	if tree.root.is_node_ready():
		tree.root.add_child(hub)
	else:
		tree.root.add_child.call_deferred(hub)
	return hub

static func register_actor(tree: SceneTree, actor: Node, display_name: String, bindings: Dictionary = {}, event_cb: Callable = Callable(), force_start := false) -> String:
	var hub = ensure_hub(tree, force_start)
	if not is_instance_valid(hub):
		return ""
	return hub.add_instance(actor, display_name, bindings, event_cb)

func start_server(preferred_port := 0) -> int:
	if server.is_listening():
		return listen_port
	if preferred_port > 0:
		if server.listen(preferred_port, "127.0.0.1") == OK:
			listen_port = server.get_local_port()
	else:
		for p in range(PORT_MIN, PORT_MAX + 1):
			if server.listen(p, "127.0.0.1") == OK:
				listen_port = p
				break
		if listen_port == 0 and server.listen(0, "127.0.0.1") == OK:
			listen_port = server.get_local_port()
	if listen_port > 0:
		session_id = "pid_%d_%d" % [OS.get_process_id(), listen_port]
		_prune_stale_discovery_files()
		_write_discovery_file()
	return listen_port

static func _active_discovery_dir() -> String:
	return discovery_dir_override if discovery_dir_override != "" else DISCOVERY_DIR

func _prune_stale_discovery_files():
	var abs_dir := ProjectSettings.globalize_path(_active_discovery_dir())
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	var now_sec := Time.get_unix_time_from_system()
	for fname in DirAccess.get_files_at(abs_dir):
		if not fname.ends_with(".json"):
			continue
		var full := abs_dir.path_join(fname)
		var txt := FileAccess.get_file_as_string(full)
		if txt.strip_edges() == "":
			continue
		var parsed = JSON.parse_string(txt)
		if not parsed is Dictionary or (now_sec - float(parsed.get("updated_ms", 0.0))) > 12.0:
			DirAccess.remove_absolute(full)

func stop_server():
	if _active_hub == self:
		_active_hub = null
	for c in clients:
		if c.peer:
			_send_json(c, {
				"type": "bye",
				"session_id": session_id,
				"pid": OS.get_process_id(),
				"reason": "server_shutdown",
			})
			c.peer.disconnect_from_host()
	clients.clear()
	if server.is_listening():
		server.stop()
	listen_port = 0
	if session_file_path != "" and FileAccess.file_exists(session_file_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(session_file_path))
	session_file_path = ""

func _exit_tree():
	stop_server()

func _notification(what):
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		stop_server()

func _resolve_actor_behavior_meta(actor: Node, explicit_meta: Dictionary = {}) -> Dictionary:
	var bpath := str(explicit_meta.get("behavior_path", ""))
	if bpath == "" and actor.has_meta("behavior_path"):
		bpath = str(actor.get_meta("behavior_path"))
	var bfile := str(explicit_meta.get("behavior_file", ""))
	if bfile == "" and actor.has_meta("behavior_file"):
		bfile = str(actor.get_meta("behavior_file"))
	if bfile == "" and bpath != "":
		bfile = bpath.get_file()
	if bpath == "" and bfile != "":
		var cand := "res://Maps/History".path_join(bfile)
		if FileAccess.file_exists(cand):
			bpath = ProjectSettings.globalize_path(cand)
		else:
			bpath = cand
	var doc_id := str(explicit_meta.get("document_id", ""))
	if doc_id == "" and actor.has_meta("document_id"):
		doc_id = str(actor.get_meta("document_id"))
	if doc_id == "" and "graph" in actor and actor.graph is Dictionary:
		doc_id = str(actor.graph.get("id", actor.graph.get("document_id", "")))
	if doc_id == "" and bfile != "":
		doc_id = bfile.get_basename()
	return {
		"behavior_path": bpath,
		"behavior_file": bfile,
		"document_id": doc_id,
	}

func add_instance(actor: Node, display_name: String, bindings: Dictionary = {}, event_cb: Callable = Callable(), behavior_meta: Dictionary = {}) -> String:
	if not is_instance_valid(actor):
		return ""
	var base := display_name.strip_edges()
	if base == "":
		base = str(actor.name)
	var bmeta := _resolve_actor_behavior_meta(actor, behavior_meta)
	# Deduplicate: if this exact actor is already registered (e.g. deferred _ready after player.gd), reuse its slot
	for existing_id in instances.keys():
		if instances[existing_id].actor == actor:
			var rec: Dictionary = instances[existing_id]
			if not bindings.is_empty():
				rec.bindings = bindings.duplicate()
			if event_cb.is_valid():
				rec.event_cb = event_cb
			if bmeta.behavior_path != "":
				rec.behavior_path = bmeta.behavior_path
			if bmeta.behavior_file != "":
				rec.behavior_file = bmeta.behavior_file
			if bmeta.document_id != "":
				rec.document_id = bmeta.document_id
			_write_discovery_file()
			return existing_id
	var iid := base
	var n := 2
	while instances.has(iid):
		iid = "%s_%d" % [base, n]
		n += 1
	var skel: Skeleton3D = null
	var model := actor.get_node_or_null("Model")
	if is_instance_valid(model):
		var rigs := model.find_children("*", "Skeleton3D", true, false)
		if not rigs.is_empty():
			skel = rigs[0] as Skeleton3D
	if "variables" in actor and actor.variables.is_empty() and "graph" in actor:
		if actor.has_method("_init_variables"):
			actor._init_variables()
	var anim_pl := actor.get_node_or_null("AnimationPlayer") as AnimationPlayer
	instances[iid] = {
		"id": iid,
		"name": base,
		"actor": actor,
		"skeleton": skel,
		"anim_player": anim_pl,
		"bindings": bindings.duplicate(),
		"event_cb": event_cb,
		"pending_events": [],
		"tick_seq": 0,
		"frame_seq": 0,
		"behavior_path": bmeta.behavior_path,
		"behavior_file": bmeta.behavior_file,
		"document_id": bmeta.document_id,
	}
	_write_discovery_file()
	return iid

func unregister_instance(iid: String):
	if instances.erase(iid):
		_broadcast_all({
			"type": "instance_removed",
			"session_id": session_id,
			"instance_id": iid,
		})
		_write_discovery_file()

func notify_instance_event(iid: String, event_name: String):
	if instances.has(iid):
		instances[iid].pending_events.append(event_name)

func _prune_dead_instances():
	var dead: Array = []
	for iid in instances:
		if not is_instance_valid(instances[iid].actor):
			dead.append(iid)
	for iid in dead:
		instances.erase(iid)

func _build_instance_roster() -> Array:
	_prune_dead_instances()
	var list: Array = []
	for iid in instances:
		var rec: Dictionary = instances[iid]
		var actor = rec.actor
		var skel: Skeleton3D = rec.skeleton if is_instance_valid(rec.skeleton) else null
		var sub_count := 0
		for c in clients:
			if c.subscribed_id == iid:
				sub_count += 1
		list.append({
			"id": iid,
			"name": rec.name,
			"state": str(actor.state) if "state" in actor else "",
			"tick": int(actor.tick) if "tick" in actor else int(rec.tick_seq),
			"bone_count": skel.get_bone_count() if is_instance_valid(skel) else 0,
			"var_count": actor.variables.size() if "variables" in actor else 0,
			"subscribers": sub_count,
			"behavior_path": str(rec.get("behavior_path", "")),
			"behavior_file": str(rec.get("behavior_file", "")),
			"document_id": str(rec.get("document_id", "")),
		})
	return list

func _write_discovery_file():
	if listen_port <= 0:
		return
	var disc_dir := _active_discovery_dir()
	var abs_dir := ProjectSettings.globalize_path(disc_dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	session_file_path = "%s/%s.json" % [disc_dir, session_id]
	var scene_name := ""
	if is_inside_tree() and get_tree() and get_tree().current_scene:
		scene_name = get_tree().current_scene.scene_file_path.get_file()
	if scene_name == "":
		scene_name = "PIE"
	var payload := {
		"protocol": RuntimeLinkMatcher.PROTOCOL_NAME,
		"protocol_major": RuntimeLinkMatcher.PROTOCOL_MAJOR,
		"protocol_minor": RuntimeLinkMatcher.PROTOCOL_MINOR,
		"host_kind": "game_runtime",
		"session_id": session_id,
		"pid": OS.get_process_id(),
		"port": listen_port,
		"scene": scene_name,
		"title": ProjectSettings.get_setting("application/config/name", "MotionStudio PIE"),
		"test_only": DisplayServer.get_name() == "headless" and OS.get_environment("MOTION_STUDIO_LIVE_LINK") != "1",
		"updated_ms": Time.get_unix_time_from_system(),
		"instances": _build_instance_roster(),
	}
	var abs_path := ProjectSettings.globalize_path(session_file_path)
	var f := FileAccess.open(abs_path + ".tmp", FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(payload))
		f.close()
		DirAccess.rename_absolute(abs_path + ".tmp", abs_path)

func _send_json(client: Dictionary, msg: Dictionary):
	var peer: StreamPeerTCP = client.peer
	if not peer or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return
	peer.put_data((JSON.stringify(msg) + "\n").to_utf8_buffer())

func _send_bin2(client: Dictionary, payload: PackedByteArray):
	var peer: StreamPeerTCP = client.peer
	if not peer or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or payload.is_empty():
		return
	var sz := payload.size()
	var pkt := PackedByteArray([
		BIN2_WIRE_MAGIC,
		sz & 0xFF,
		(sz >> 8) & 0xFF,
		(sz >> 16) & 0xFF,
		(sz >> 24) & 0xFF,
	])
	pkt.append_array(payload)
	peer.put_data(pkt)

func _build_instance_detail(iid: String) -> Dictionary:
	if not instances.has(iid):
		return {"type": "error", "error": "Unknown instance: " + iid}
	var rec: Dictionary = instances[iid]
	var actor = rec.actor
	if not is_instance_valid(actor):
		return {"type": "error", "error": "Instance freed: " + iid}
	var skel: Skeleton3D = rec.skeleton if is_instance_valid(rec.skeleton) else null
	var bones: Array = []
	var bone_parents: Array = []
	if is_instance_valid(skel):
		for i in skel.get_bone_count():
			bones.append(skel.get_bone_name(i))
			bone_parents.append(skel.get_bone_parent(i))
	var graph_doc: Dictionary = actor.graph if "graph" in actor else {}
	var ev_names: Array = []
	for eid in graph_doc.get("edges", {}):
		var e: Dictionary = graph_doc.edges[eid]
		if e.get("when") == "event" or str(e.get("event_name", "")) != "":
			ev_names.append({"id": eid, "from": e.from, "to": e.to, "event_name": str(e.get("event_name", eid))})
	return {
		"type": "instance_detail",
		"session_id": session_id,
		"pid": OS.get_process_id(),
		"protocol": RuntimeLinkMatcher.PROTOCOL_NAME,
		"protocol_major": RuntimeLinkMatcher.PROTOCOL_MAJOR,
		"protocol_minor": RuntimeLinkMatcher.PROTOCOL_MINOR,
		"instance_id": iid,
		"name": rec.name,
		"behavior_path": str(rec.get("behavior_path", "")),
		"behavior_file": str(rec.get("behavior_file", "")),
		"document_id": str(rec.get("document_id", "")),
		"pose_space": "godot_actor_yup",
		"state": str(actor.state) if "state" in actor else "",
		"graph": graph_doc,
		"bindings": rec.bindings,
		"bones": bones,
		"bone_parents": bone_parents,
		"variables": actor.variables.duplicate(true) if "variables" in actor else {},
		"flags": actor.flags.duplicate(true) if "flags" in actor else {},
		"events": ev_names,
	}

func _build_frame_packet(iid: String, include_pose: bool, pose_format: String = "both", compact_bin2: bool = false) -> Dictionary:
	if not instances.has(iid):
		return {}
	var rec: Dictionary = instances[iid]
	var actor = rec.actor
	if not is_instance_valid(actor):
		return {}
	var fmt := pose_format if include_pose else "none"
	if fmt == "":
		fmt = "both"
	rec.tick_seq += 1
	rec.frame_seq = int(rec.get("frame_seq", 0)) + 1
	var cur_state: String = str(actor.state) if "state" in actor else ""
	var cur_tick: int = int(actor.tick) if ("tick" in actor and int(actor.tick) > 0) else int(rec.tick_seq)
	var st_time: float = float(actor.state_time) if "state_time" in actor else 0.0
	var pos: Vector3 = actor.position if actor is Node3D else Vector3.ZERO
	var yaw: float = actor.rotation.y if actor is Node3D else 0.0
	var graph_nodes: Dictionary = actor.graph.nodes if ("graph" in actor and actor.graph is Dictionary and actor.graph.get("nodes") is Dictionary) else {}
	var graph_edges: Dictionary = actor.graph.edges if ("graph" in actor and actor.graph is Dictionary and actor.graph.get("edges") is Dictionary) else {}
	var cur_node_def: Dictionary = graph_nodes.get(cur_state, {}) if graph_nodes.get(cur_state) is Dictionary else {}
	var pkt := {
		"type": "frame",
		"session_id": session_id,
		"seq": int(rec.frame_seq),
		"instance_id": iid,
		"name": rec.name,
		"tick": cur_tick,
		"state": cur_state,
		"state_guid": str(cur_node_def.get("guid", "")),
		"state_name": str(cur_node_def.get("name", cur_state)),
		"position": [snappedf(pos.x, 0.001), snappedf(pos.y, 0.001), snappedf(pos.z, 0.001)],
		"yaw": snappedf(yaw, 0.001),
		"revision": int(actor.graph.revision) if "graph" in actor else 0,
	}
	if not compact_bin2:
		var clip_len := 0.0
		var player := rec.get("anim_player") as AnimationPlayer
		if not is_instance_valid(player):
			player = actor.get_node_or_null("AnimationPlayer") as AnimationPlayer
			rec["anim_player"] = player
		if is_instance_valid(player) and cur_state != "" and player.has_animation(cur_state):
			clip_len = player.get_animation(cur_state).length
		if "playback" in actor and actor.playback != null and actor.playback.get_current_node() == cur_state:
			if st_time <= 0.0001:
				st_time = actor.playback.get_current_play_position()
		var vel: Vector3 = actor.velocity if "velocity" in actor else Vector3.ZERO
		var winner := ""
		var last_ev := ""
		var conds: Array = []
		if "last_result" in actor and actor.last_result is Array and not actor.last_result.is_empty():
			var tr: Dictionary = actor.inspect_frame(actor.last_result)
			winner = str(tr.get("winner", ""))
			last_ev = str(tr.get("event", ""))
			for c in tr.get("conditions", []):
				conds.append({"id": c.id, "condition": c.condition, "passed": c.passed, "priority": c.priority})
		var emitted: Array = []
		if "emitted_events" in actor and actor.emitted_events is Array:
			emitted.append_array(actor.emitted_events)
		if not rec.pending_events.is_empty():
			emitted.append_array(rec.pending_events)
			if last_ev == "":
				last_ev = str(rec.pending_events[0])
			rec.pending_events.clear()
		var node_def: Dictionary = actor.graph.nodes.get(cur_state, {}) if "graph" in actor else {}
		pkt["previous_state"] = str(actor.previous_state) if "previous_state" in actor else ""
		pkt["state_time"] = snappedf(st_time, 0.001)
		pkt["clip"] = str(rec.bindings.get(cur_state, cur_state))
		pkt["clip_len"] = snappedf(clip_len, 0.001)
		pkt["blend_mode"] = str(node_def.get("blend", {}).get("mode", ""))
		pkt["layer_clip"] = str(node_def.get("layer", {}).get("clip", ""))
		pkt["velocity"] = [snappedf(vel.x, 0.01), snappedf(vel.y, 0.01), snappedf(vel.z, 0.01)]
		pkt["variables"] = actor.variables.duplicate(true) if "variables" in actor else {}
		pkt["flags"] = actor.flags.duplicate(true) if "flags" in actor else {}
		pkt["weights"] = actor.weights.duplicate(true) if "weights" in actor else {}
		var winner_edge_def: Dictionary = graph_edges.get(winner, {}) if (winner != "" and graph_edges.get(winner) is Dictionary) else {}
		pkt["winner"] = winner
		pkt["winner_guid"] = str(winner_edge_def.get("guid", ""))
		pkt["winner_name"] = str(winner_edge_def.get("name", winner))
		pkt["winner_from"] = str(winner_edge_def.get("from", ""))
		pkt["winner_to"] = str(winner_edge_def.get("to", ""))
		pkt["winner_event"] = str(winner_edge_def.get("event_name", last_ev))
		pkt["event"] = last_ev
		pkt["emitted_events"] = emitted
		pkt["conditions"] = conds
	if include_pose and fmt != "none":
		var want_local := fmt in ["both", "local"]
		var want_global := fmt in ["both", "global"]
		var skel: Skeleton3D = rec.skeleton if is_instance_valid(rec.skeleton) else null
		if is_instance_valid(skel) and (want_local or want_global):
			var skel_to_actor := Transform3D.IDENTITY
			if want_global and actor is Node3D:
				skel_to_actor = (actor as Node3D).global_transform.affine_inverse() * skel.global_transform
			var count := skel.get_bone_count()
			var pose_arr: Array = []
			var global_pts: Array = []
			if want_local:
				pose_arr.resize(count * 7)
			if want_global:
				global_pts.resize(count * 3)
			for i in count:
				if want_local:
					var bp := skel.get_bone_pose_position(i)
					var bq := skel.get_bone_pose_rotation(i).normalized()
					var j := i * 7
					pose_arr[j] = snappedf(bp.x, 0.0005)
					pose_arr[j + 1] = snappedf(bp.y, 0.0005)
					pose_arr[j + 2] = snappedf(bp.z, 0.0005)
					pose_arr[j + 3] = snappedf(bq.x, 0.0005)
					pose_arr[j + 4] = snappedf(bq.y, 0.0005)
					pose_arr[j + 5] = snappedf(bq.z, 0.0005)
					pose_arr[j + 6] = snappedf(bq.w, 0.0005)
				if want_global:
					var gp: Vector3 = skel_to_actor * skel.get_bone_global_pose(i).origin
					var g := i * 3
					global_pts[g] = snappedf(gp.x, 0.001)
					global_pts[g + 1] = snappedf(gp.y, 0.001)
					global_pts[g + 2] = snappedf(gp.z, 0.001)
			if want_local:
				pkt.pose = pose_arr
			if want_global:
				pkt.global_pose = global_pts
	pkt.pose_space = "godot_actor_yup"
	pkt.pose_format = fmt
	return pkt

func _handle_command(client: Dictionary, msg: Dictionary):
	var cmd: String = str(msg.get("cmd", ""))
	# Server-side enforcement: Read-Only clients are strictly forbidden from mutating the running game.
	if bool(client.get("read_only", false)) and cmd in ["raise_event", "set_variable", "restore_state", "reload_graph"]:
		_send_json(client, {
			"type": "error",
			"ok": false,
			"code": "READ_ONLY_MODE",
			"cmd": cmd,
			"session_id": session_id,
			"message": "Read-only runtime link forbids event injection and live editing",
		})
		return
	match cmd:
		"hello":
			client.studio_id = str(msg.get("studio_id", "MotionStudio"))
			client["host_kind"] = str(msg.get("host_kind", "editor_window"))
			client["read_only"] = (str(msg.get("mode", "")) == "read_only") or bool(msg.get("read_only", false))
			if msg.has("protocol_major") or msg.has("protocol"):
				var pcheck := RuntimeLinkMatcher.check_protocol_compatibility(
					str(msg.get("protocol", RuntimeLinkMatcher.PROTOCOL_NAME)),
					int(msg.get("protocol_major", RuntimeLinkMatcher.PROTOCOL_MAJOR)),
					int(msg.get("protocol_minor", RuntimeLinkMatcher.PROTOCOL_MINOR))
				)
				if not bool(pcheck.ok):
					_send_json(client, {
						"type": "protocol_error",
						"ok": false,
						"code": str(pcheck.code),
						"message": str(pcheck.message),
						"server_protocol": RuntimeLinkMatcher.PROTOCOL_NAME,
						"server_major": RuntimeLinkMatcher.PROTOCOL_MAJOR,
						"server_minor": RuntimeLinkMatcher.PROTOCOL_MINOR,
					})
					if client.peer:
						client.peer.disconnect_from_host()
					return
			_send_json(client, {
				"type": "welcome",
				"protocol": RuntimeLinkMatcher.PROTOCOL_NAME,
				"protocol_major": RuntimeLinkMatcher.PROTOCOL_MAJOR,
				"protocol_minor": RuntimeLinkMatcher.PROTOCOL_MINOR,
				"host_kind": "game_runtime",
				"read_only": bool(client.get("read_only", false)),
				"session_id": session_id,
				"pid": OS.get_process_id(),
				"port": listen_port,
				"instances": _build_instance_roster(),
			})
		"list_instances":
			_send_json(client, {"type": "instances", "items": _build_instance_roster()})
		"subscribe":
			var iid: String = str(msg.get("instance_id", ""))
			client.subscribed_id = iid
			var pfmt: String = str(msg.get("pose_format", ""))
			var inc_pose: bool = bool(msg.get("include_pose", true))
			if pfmt == "":
				pfmt = "both" if inc_pose else "none"
			elif not pfmt in ["both", "local", "global", "none"]:
				pfmt = "both"
			client.pose_format = pfmt
			client.include_pose = (pfmt != "none")
			client.hz = clampf(float(msg.get("hz", 30.0)), 1.0, 60.0)
			client.encoding = str(msg.get("encoding", "json"))
			client._rate_accum = 0.0
			_write_discovery_file()
			_send_json(client, _build_instance_detail(iid))
			if instances.has(iid):
				_send_json(client, _build_frame_packet(iid, client.include_pose, client.pose_format))
		"unsubscribe":
			client.subscribed_id = ""
			_write_discovery_file()
			_send_json(client, {"type": "unsubscribed"})
		"raise_event":
			var iid: String = str(msg.get("instance_id", client.subscribed_id))
			var ev: String = str(msg.get("event", ""))
			var ok := false
			if instances.has(iid) and ev != "":
				var rec: Dictionary = instances[iid]
				var actor = rec.actor
				if is_instance_valid(actor):
					if rec.event_cb is Callable and rec.event_cb.is_valid():
						rec.event_cb.call(ev)
					if actor.has_method("raise_live_event"):
						actor.raise_live_event(ev)
					elif "trigger" in actor:
						actor.trigger = ev
					rec.pending_events.append(ev)
					ok = true
			_send_json(client, {"type": "event_ack", "instance_id": iid, "event": ev, "ok": ok})
			if ok:
				_broadcast_instance_now(iid)
		"set_variable":
			var iid: String = str(msg.get("instance_id", client.subscribed_id))
			var vid: String = str(msg.get("id", ""))
			var val = msg.get("value")
			var ok := false
			var applied_val = val
			if instances.has(iid) and vid != "":
				var actor = instances[iid].actor
				if is_instance_valid(actor):
					if "graph" in actor and actor.graph is Dictionary:
						if not actor.graph.has("variables"):
							actor.graph.variables = {}
						if not actor.graph.variables.has(vid):
							var vt: String = "bool" if val is bool else ("int" if val is int else "float")
							actor.graph.variables[vid] = {"name": vid, "type": vt, "value": val}
					if actor.has_method("set_variable") and actor.set_variable(vid, val):
						ok = true
						applied_val = actor.get_variable(vid, val)
					elif "variables" in actor:
						actor.variables[vid] = val
						if "flags" in actor:
							actor.flags[vid] = bool(val)
						ok = true
			_send_json(client, {"type": "var_ack", "instance_id": iid, "id": vid, "value": applied_val, "ok": ok})
			if ok:
				_broadcast_instance_now(iid)
		"snapshot_state":
			var iid: String = str(msg.get("instance_id", client.subscribed_id))
			if instances.has(iid) and is_instance_valid(instances[iid].actor) and instances[iid].actor.has_method("get_internal_state"):
				var snap: Dictionary = instances[iid].actor.get_internal_state()
				_send_json(client, {"type": "state_snapshot", "instance_id": iid, "snapshot": snap})
			else:
				_send_json(client, {"type": "error", "error": "Snapshot unavailable for " + iid})
		"restore_state":
			var iid: String = str(msg.get("instance_id", client.subscribed_id))
			var snap = msg.get("snapshot", {})
			var ok := false
			if instances.has(iid) and snap is Dictionary and is_instance_valid(instances[iid].actor) and instances[iid].actor.has_method("restore_internal_state"):
				ok = instances[iid].actor.restore_internal_state(snap)
			_send_json(client, {"type": "restore_ack", "instance_id": iid, "ok": ok})
			if ok:
				_broadcast_instance_now(iid)
		"reload_graph":
			var iid: String = str(msg.get("instance_id", client.subscribed_id))
			var next_graph = msg.get("graph", {})
			var next_bindings = msg.get("bindings", {})
			if iid == "" or not (next_graph is Dictionary):
				_send_json(client, {"type": "reloaded_graph", "instance_id": iid, "ok": false, "error": "invalid_args"})
			else:
				_apply_safe_graph_reload.call_deferred(iid, next_graph, next_bindings if next_bindings is Dictionary else {}, client)
		"lock_acquire", "lock_force_steal":
			_handle_lock_acquire(client, msg, cmd == "lock_force_steal")
		"lock_release":
			_handle_lock_release(client, msg)
		"lock_touch":
			_handle_lock_touch(msg)
		"lock_config":
			_handle_lock_config(msg)
		"lock_request_release", "lock_release_response", "doc_saved":
			_handle_lock_or_doc_relay(client, cmd, msg)

func _apply_safe_graph_reload(iid: String, next_graph: Dictionary, next_bindings: Dictionary, requester: Dictionary):
	if _rebuilding_actors.get(iid, false):
		_send_json(requester, {"type": "reloaded_graph", "instance_id": iid, "ok": false, "error": "rebuilding_in_progress"})
		return
	if not instances.has(iid):
		_send_json(requester, {"type": "reloaded_graph", "instance_id": iid, "ok": false, "error": "unknown_instance"})
		return
	var rec: Dictionary = instances[iid]
	var actor = rec.actor
	if not is_instance_valid(actor):
		_send_json(requester, {"type": "reloaded_graph", "instance_id": iid, "ok": false, "error": "freed"})
		return
	_rebuilding_actors[iid] = true
	if "graph" in actor:
		actor.graph = next_graph.duplicate(true)
	if not next_bindings.is_empty():
		rec.bindings = next_bindings.duplicate(true)
	_rebuilding_actors.erase(iid)
	var rev := int(actor.graph.get("revision", 0)) if "graph" in actor else 0
	_broadcast_all({"type": "reloaded_graph", "instance_id": iid, "revision": rev, "ok": true})
	_broadcast_instance_now(iid)

func _broadcast_all(pkt: Dictionary):
	for c in clients:
		_send_json(c, pkt)

func _handle_lock_acquire(client: Dictionary, msg: Dictionary, force_steal: bool):
	var f := str(msg.get("file", "")).get_file()
	var oid := str(msg.get("owner_id", client.studio_id))
	var oname := str(msg.get("owner_name", oid))
	if f == "" or oid == "":
		_send_json(client, {"type": "lock_acquire_result", "ok": false, "error_code": "INVALID_ARGS", "file": f})
		return
	var now_ms := int(Time.get_unix_time_from_system() * 1000.0)
	_sweep_idle_locks(now_ms)
	var prev_tok := int(_file_lock_seq.get(f, 0))
	var cur: Dictionary = _file_locks.get(f, {})
	if not cur.is_empty() and str(cur.get("owner_id", "")) != oid and not force_steal:
		_send_json(client, {"type": "lock_acquire_result", "ok": false, "error_code": "LOCKED_BY_OTHER", "file": f, "lock": cur})
		return
	var stolen_from := str(cur.get("owner_id", "")) if (force_steal and not cur.is_empty() and str(cur.get("owner_id", "")) != oid) else ""
	var next_tok := maxi(prev_tok, int(msg.get("fencing_token", prev_tok))) + (0 if int(msg.get("fencing_token", 0)) > prev_tok else 1)
	_file_lock_seq[f] = next_tok
	var lease := {
		"file": f,
		"owner_id": oid,
		"owner_name": oname,
		"fencing_token": next_tok,
		"acquired_at_ms": now_ms,
		"last_activity_ms": now_ms,
		"heartbeat_ms": now_ms,
		"idle_auto_release": bool(msg.get("idle_auto_release", true)),
		"idle_timeout_sec": float(msg.get("idle_timeout_sec", 300.0)),
		"idle_timeout_ms": int(msg.get("idle_timeout_ms", int(round(float(msg.get("idle_timeout_sec", 300.0)) * 1000.0)))),
		"stolen_from": stolen_from,
	}
	_file_locks[f] = lease
	_send_json(client, {"type": "lock_acquire_result", "ok": true, "file": f, "lock": lease, "stolen": stolen_from != ""})
	if stolen_from != "":
		_broadcast_all({"type": "lock_stolen", "file": f, "stolen_from": stolen_from, "new_owner_id": oid, "new_owner_name": oname, "fencing_token": next_tok})
	_broadcast_all({"type": "lock_status", "file": f, "locked": true, "lock": lease})

func _handle_lock_release(client: Dictionary, msg: Dictionary):
	var f := str(msg.get("file", "")).get_file()
	var oid := str(msg.get("owner_id", client.studio_id))
	if f == "" or not _file_locks.has(f):
		return
	if str(_file_locks[f].get("owner_id", "")) == oid:
		_file_locks.erase(f)
		_broadcast_all({"type": "lock_status", "file": f, "locked": false, "reason": str(msg.get("reason", "manual"))})

func _handle_lock_touch(msg: Dictionary):
	var f := str(msg.get("file", "")).get_file()
	var oid := str(msg.get("owner_id", ""))
	if _file_locks.has(f) and str(_file_locks[f].get("owner_id", "")) == oid:
		var now_ms := int(Time.get_unix_time_from_system() * 1000.0)
		_file_locks[f]["last_activity_ms"] = now_ms
		_file_locks[f]["heartbeat_ms"] = now_ms

func _handle_lock_config(msg: Dictionary):
	var f := str(msg.get("file", "")).get_file()
	var oid := str(msg.get("owner_id", ""))
	if _file_locks.has(f) and str(_file_locks[f].get("owner_id", "")) == oid:
		var en := bool(msg.get("idle_auto_release", true))
		var sec := float(msg.get("idle_timeout_sec", 300.0))
		_file_locks[f]["idle_auto_release"] = en
		_file_locks[f]["idle_timeout_sec"] = sec
		_file_locks[f]["idle_timeout_ms"] = int(msg.get("idle_timeout_ms", int(round(sec * 1000.0)))) if en else 0
		_broadcast_all({"type": "lock_status", "file": f, "locked": true, "lock": _file_locks[f]})

func _handle_lock_or_doc_relay(client: Dictionary, cmd: String, msg: Dictionary):
	var pkt := msg.duplicate(true)
	pkt.erase("cmd")
	pkt["type"] = cmd
	if cmd == "lock_release_response" and bool(pkt.get("accepted", false)):
		var f := str(pkt.get("file", "")).get_file()
		_file_locks.erase(f)
		_broadcast_all({"type": "lock_status", "file": f, "locked": false, "reason": "yielded_to_request"})
	for c in clients:
		if c != client:
			_send_json(c, pkt)

func _sweep_idle_locks(now_ms: int = -1):
	var ts := now_ms if now_ms >= 0 else int(Time.get_unix_time_from_system() * 1000.0)
	for f in _file_locks.keys():
		var lock: Dictionary = _file_locks[f]
		if not bool(lock.get("idle_auto_release", false)):
			continue
		var t_ms := int(lock.get("idle_timeout_ms", 0))
		if t_ms <= 0:
			continue
		if ts - int(lock.get("last_activity_ms", ts)) >= t_ms:
			var prev_oid := str(lock.get("owner_id", ""))
			_file_locks.erase(f)
			_broadcast_all({"type": "lock_auto_released", "file": f, "previous_owner_id": prev_oid, "reason": "idle_timeout"})
			_broadcast_all({"type": "lock_status", "file": f, "locked": false, "reason": "idle_timeout"})

func _broadcast_instance_now(iid: String, delta_sec: float = -1.0):
	var pkt_cache := {}
	var json_cache := {}
	var bin2_cache := {}
	var meta_pkt := {}
	var meta_bytes := PackedByteArray()
	var meta_sig := ""
	var now_ms := Time.get_ticks_msec()
	for c in clients:
		if c.subscribed_id != iid:
			continue
		if delta_sec >= 0.0:
			var interval_sec := 1.0 / maxf(1.0, float(c.get("hz", 30.0)))
			var accum := float(c.get("_rate_accum", 0.0)) + delta_sec
			if accum + 0.001 < interval_sec:
				c._rate_accum = accum
				continue
			c._rate_accum = 0.0
		var peer: StreamPeerTCP = c.peer
		if not peer or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			continue
		var fmt := str(c.get("pose_format", "both" if c.include_pose else "none"))
		var enc := str(c.get("encoding", "json"))
		if enc == "bin2":
			if meta_pkt.is_empty():
				meta_pkt = _build_frame_packet(iid, false, "none", false)
				if meta_pkt.is_empty():
					continue
				meta_pkt["type"] = "frame_meta"
				meta_sig = "%s|%s|%s|%d|%d|%d|%d" % [
					str(meta_pkt.get("state", "")),
					str(meta_pkt.get("winner", "")),
					str(meta_pkt.get("event", "")),
					int(meta_pkt.get("revision", 0)),
					meta_pkt.get("variables", {}).hash(),
					meta_pkt.get("weights", {}).hash(),
					meta_pkt.get("emitted_events", []).size(),
				]
				meta_bytes = (JSON.stringify(meta_pkt) + "\n").to_utf8_buffer()
			var prev_sig := str(c.get("_last_meta_sig", ""))
			var prev_ms := int(c.get("_last_meta_ms", 0))
			if meta_sig != prev_sig or (now_ms - prev_ms) >= 500:
				c["_last_meta_sig"] = meta_sig
				c["_last_meta_ms"] = now_ms
				peer.put_data(meta_bytes)
			if fmt != "none":
				if not bin2_cache.has(fmt):
					var fp := _build_frame_packet(iid, true, fmt, true)
					if not fp.is_empty():
						bin2_cache[fmt] = LiveLinkTransport.encode_pose_v2(fp, true, fmt)
				var raw_b2: PackedByteArray = bin2_cache.get(fmt, PackedByteArray())
				if not raw_b2.is_empty():
					_send_bin2(c, raw_b2)
		else:
			if not pkt_cache.has(fmt):
				pkt_cache[fmt] = _build_frame_packet(iid, fmt != "none", fmt, false)
			var pkt: Dictionary = pkt_cache[fmt]
			if not pkt.is_empty():
				if not json_cache.has(fmt):
					json_cache[fmt] = (JSON.stringify(pkt) + "\n").to_utf8_buffer()
				peer.put_data(json_cache[fmt])

func poll_once():
	if not server.is_listening():
		return
	while server.is_connection_available():
		var peer := server.take_connection()
		if peer:
			peer.set_no_delay(true)
			clients.append({
				"peer": peer, "buf": PackedByteArray(),
				"subscribed_id": "", "include_pose": true,
				"pose_format": "both", "hz": 30.0, "encoding": "json",
				"_rate_accum": 0.0, "studio_id": "",
			})

	var alive: Array = []
	for c in clients:
		var peer: StreamPeerTCP = c.peer
		peer.poll()
		var st := peer.get_status()
		if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
			var dc_sid := str(c.get("studio_id", ""))
			if dc_sid != "":
				for f in _file_locks.keys():
					if str(_file_locks[f].get("owner_id", "")) == dc_sid:
						_file_locks.erase(f)
						_broadcast_all({"type": "lock_status", "file": f, "locked": false, "reason": "disconnect"})
			continue
		alive.append(c)
		if st != StreamPeerTCP.STATUS_CONNECTED:
			continue
		var avail := peer.get_available_bytes()
		if avail > 0:
			var res := peer.get_data(mini(avail, 65536))
			if res[0] == OK:
				c.buf.append_array(res[1])
				var cursor := 0
				var buf_len: int = c.buf.size()
				while cursor < buf_len:
					var nl: int = c.buf.find(10, cursor)
					if nl < 0:
						break
					var line: String = c.buf.slice(cursor, nl).get_string_from_utf8()
					cursor = nl + 1
					var parsed = JSON.parse_string(line)
					if parsed is Dictionary:
						_handle_command(c, parsed)
				if cursor > 0:
					c.buf = c.buf.slice(cursor)
	var prev_count := clients.size()
	clients = alive
	if clients.size() != prev_count:
		_write_discovery_file()

func _process(delta: float):
	if not server.is_listening():
		return
	poll_once()
	_discovery_accum += delta
	if _discovery_accum >= 2.5:
		_discovery_accum = 0.0
		_write_discovery_file()
	_lock_sweep_accum += delta
	if _lock_sweep_accum >= 1.0:
		_lock_sweep_accum = 0.0
		_sweep_idle_locks()
	_stream_accum += delta
	if _stream_accum >= 0.016:
		var dt_chunk := _stream_accum
		_stream_accum = 0.0
		var active_ids := {}
		for c in clients:
			if c.subscribed_id != "":
				active_ids[c.subscribed_id] = true
		for iid in active_ids:
			_broadcast_instance_now(iid, dt_chunk)
