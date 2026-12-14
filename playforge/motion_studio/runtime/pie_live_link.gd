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
const PORT_MIN := 17650
const PORT_MAX := 17669
const HUB_NODE_NAME := "MotionStudioLiveLink"

static var _active_hub = null

var server := TCPServer.new()
var listen_port: int = 0
var session_id: String = ""
var session_file_path: String = ""
var instances := {}          # instance_id -> {id, name, actor, skeleton, bindings, extra_event_cb, last_tick, last_state, pending_events}
var clients: Array = []      # Array of {peer: StreamPeerTCP, buf: PackedByteArray, subscribed_id: String, include_pose: bool, studio_id: String}
var _discovery_accum: float = 0.0
var _stream_accum: float = 0.0
var stream_interval_sec: float = 0.033 # ~30 Hz live telemetry/pose stream

static func should_auto_start() -> bool:
	if Engine.is_editor_hint():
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
	var hub = load("res://runtime/pie_live_link.gd").new()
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

func _prune_stale_discovery_files():
	var abs_dir := ProjectSettings.globalize_path(DISCOVERY_DIR)
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	var now_sec := Time.get_unix_time_from_system()
	for fname in DirAccess.get_files_at(abs_dir):
		if not fname.ends_with(".json"):
			continue
		var full := abs_dir.path_join(fname)
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(full))
		if not parsed is Dictionary or (now_sec - float(parsed.get("updated_ms", 0.0))) > 12.0:
			DirAccess.remove_absolute(full)

func stop_server():
	if _active_hub == self:
		_active_hub = null
	for c in clients:
		if c.peer:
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

func add_instance(actor: Node, display_name: String, bindings: Dictionary = {}, event_cb: Callable = Callable()) -> String:
	if not is_instance_valid(actor):
		return ""
	var base := display_name.strip_edges()
	if base == "":
		base = str(actor.name)
	# Deduplicate: if this exact actor is already registered (e.g. deferred _ready after player.gd), reuse its slot
	for existing_id in instances.keys():
		if instances[existing_id].actor == actor:
			var rec: Dictionary = instances[existing_id]
			if not bindings.is_empty():
				rec.bindings = bindings.duplicate()
			if event_cb.is_valid():
				rec.event_cb = event_cb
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
	instances[iid] = {
		"id": iid,
		"name": base,
		"actor": actor,
		"skeleton": skel,
		"bindings": bindings.duplicate(),
		"event_cb": event_cb,
		"pending_events": [],
		"tick_seq": 0,
	}
	_write_discovery_file()
	return iid

func unregister_instance(iid: String):
	if instances.erase(iid):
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
		})
	return list

func _write_discovery_file():
	if listen_port <= 0:
		return
	var abs_dir := ProjectSettings.globalize_path(DISCOVERY_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	session_file_path = "%s/%s.json" % [DISCOVERY_DIR, session_id]
	var scene_name := ""
	if is_inside_tree() and get_tree() and get_tree().current_scene:
		scene_name = get_tree().current_scene.scene_file_path.get_file()
	if scene_name == "":
		scene_name = "PIE"
	var payload := {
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
		"instance_id": iid,
		"name": rec.name,
		"state": str(actor.state) if "state" in actor else "",
		"graph": graph_doc,
		"bindings": rec.bindings,
		"bones": bones,
		"bone_parents": bone_parents,
		"variables": actor.variables.duplicate(true) if "variables" in actor else {},
		"flags": actor.flags.duplicate(true) if "flags" in actor else {},
		"events": ev_names,
	}

func _build_frame_packet(iid: String, include_pose: bool) -> Dictionary:
	if not instances.has(iid):
		return {}
	var rec: Dictionary = instances[iid]
	var actor = rec.actor
	if not is_instance_valid(actor):
		return {}
	rec.tick_seq += 1
	var cur_state: String = str(actor.state) if "state" in actor else ""
	var cur_tick: int = int(actor.tick) if ("tick" in actor and int(actor.tick) > 0) else int(rec.tick_seq)
	var st_time: float = float(actor.state_time) if "state_time" in actor else 0.0
	var clip_len := 0.0
	var player := actor.get_node_or_null("AnimationPlayer") as AnimationPlayer
	if is_instance_valid(player) and cur_state != "" and player.has_animation(cur_state):
		clip_len = player.get_animation(cur_state).length
	if "playback" in actor and actor.playback != null and actor.playback.get_current_node() == cur_state:
		if st_time <= 0.0001:
			st_time = actor.playback.get_current_play_position()
	var pos: Vector3 = actor.position if actor is Node3D else Vector3.ZERO
	var yaw: float = actor.rotation.y if actor is Node3D else 0.0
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
	var pkt := {
		"type": "frame",
		"instance_id": iid,
		"name": rec.name,
		"tick": cur_tick,
		"state": cur_state,
		"previous_state": str(actor.previous_state) if "previous_state" in actor else "",
		"state_time": snappedf(st_time, 0.001),
		"clip": str(rec.bindings.get(cur_state, cur_state)),
		"clip_len": snappedf(clip_len, 0.001),
		"blend_mode": str(node_def.get("blend", {}).get("mode", "")),
		"layer_clip": str(node_def.get("layer", {}).get("clip", "")),
		"position": [snappedf(pos.x, 0.001), snappedf(pos.y, 0.001), snappedf(pos.z, 0.001)],
		"yaw": snappedf(yaw, 0.001),
		"velocity": [snappedf(vel.x, 0.01), snappedf(vel.y, 0.01), snappedf(vel.z, 0.01)],
		"variables": actor.variables.duplicate(true) if "variables" in actor else {},
		"flags": actor.flags.duplicate(true) if "flags" in actor else {},
		"weights": actor.weights.duplicate(true) if "weights" in actor else {},
		"winner": winner,
		"event": last_ev,
		"emitted_events": emitted,
		"conditions": conds,
		"revision": int(actor.graph.revision) if "graph" in actor else 0,
	}
	if include_pose:
		var skel: Skeleton3D = rec.skeleton if is_instance_valid(rec.skeleton) else null
		if is_instance_valid(skel):
			var pose_arr: Array = []
			var global_pts: Array = []
			var count := skel.get_bone_count()
			pose_arr.resize(count * 7)
			global_pts.resize(count * 3)
			for i in count:
				var bp := skel.get_bone_pose_position(i)
				var bq := skel.get_bone_pose_rotation(i).normalized()
				var gp := skel.get_bone_global_pose(i).origin
				var j := i * 7
				pose_arr[j] = snappedf(bp.x, 0.0005)
				pose_arr[j + 1] = snappedf(bp.y, 0.0005)
				pose_arr[j + 2] = snappedf(bp.z, 0.0005)
				pose_arr[j + 3] = snappedf(bq.x, 0.0005)
				pose_arr[j + 4] = snappedf(bq.y, 0.0005)
				pose_arr[j + 5] = snappedf(bq.z, 0.0005)
				pose_arr[j + 6] = snappedf(bq.w, 0.0005)
				var g := i * 3
				global_pts[g] = snappedf(gp.x, 0.001)
				global_pts[g + 1] = snappedf(gp.y, 0.001)
				global_pts[g + 2] = snappedf(gp.z, 0.001)
			pkt.pose = pose_arr
			pkt.global_pose = global_pts
	return pkt

func _handle_command(client: Dictionary, msg: Dictionary):
	var cmd: String = str(msg.get("cmd", ""))
	match cmd:
		"hello":
			client.studio_id = str(msg.get("studio_id", "MotionStudio"))
			_send_json(client, {
				"type": "welcome",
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
			client.include_pose = bool(msg.get("include_pose", true))
			_write_discovery_file()
			_send_json(client, _build_instance_detail(iid))
			if instances.has(iid):
				_send_json(client, _build_frame_packet(iid, client.include_pose))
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

func _broadcast_instance_now(iid: String):
	var pkt_pose := {}
	var pkt_nopose := {}
	for c in clients:
		if c.subscribed_id != iid:
			continue
		if c.include_pose:
			if pkt_pose.is_empty():
				pkt_pose = _build_frame_packet(iid, true)
			if not pkt_pose.is_empty():
				_send_json(c, pkt_pose)
		else:
			if pkt_nopose.is_empty():
				pkt_nopose = _build_frame_packet(iid, false)
			if not pkt_nopose.is_empty():
				_send_json(c, pkt_nopose)

func poll_once():
	if not server.is_listening():
		return
	while server.is_connection_available():
		var peer := server.take_connection()
		if peer:
			peer.set_no_delay(true)
			clients.append({"peer": peer, "buf": PackedByteArray(), "subscribed_id": "", "include_pose": true, "studio_id": ""})

	var alive: Array = []
	for c in clients:
		var peer: StreamPeerTCP = c.peer
		peer.poll()
		var st := peer.get_status()
		if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
			continue
		alive.append(c)
		if st != StreamPeerTCP.STATUS_CONNECTED:
			continue
		var avail := peer.get_available_bytes()
		if avail > 0:
			var res := peer.get_data(mini(avail, 65536))
			if res[0] == OK:
				c.buf.append_array(res[1])
				while true:
					var nl: int = c.buf.find(10)
					if nl < 0:
						break
					var line: String = c.buf.slice(0, nl).get_string_from_utf8()
					c.buf = c.buf.slice(nl + 1)
					var parsed = JSON.parse_string(line)
					if parsed is Dictionary:
						_handle_command(c, parsed)
	var prev_count := clients.size()
	clients = alive
	if clients.size() != prev_count:
		_write_discovery_file()

func _process(delta: float):
	if not server.is_listening():
		return
	poll_once()
	_discovery_accum += delta
	if _discovery_accum >= 0.8:
		_discovery_accum = 0.0
		_write_discovery_file()
	_stream_accum += delta
	if _stream_accum >= stream_interval_sec:
		_stream_accum = 0.0
		var active_ids := {}
		for c in clients:
			if c.subscribed_id != "":
				active_ids[c.subscribed_id] = true
		for iid in active_ids:
			_broadcast_instance_now(iid)
