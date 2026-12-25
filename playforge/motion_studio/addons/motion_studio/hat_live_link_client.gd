@tool
extends RefCounted

# MotionStudio Client for PIE Multi-Instance Live Link (HAS/HAT 2015.1 Remote VDB Parity)
# Multiple MotionStudio tabs/windows each own an independent HatLiveLinkClient instance,
# allowing simultaneous real-time monitoring, event raising, variable editing, and snapshot/restore
# on different (or shared) running PIE character instances with zero port conflicts.

const DISCOVERY_DIR := "user://motion_studio_live"
static var discovery_dir_override: String = ""
const LiveLinkTransport = preload("res://addons/motion_studio/runtime/live_link_transport.gd")
const RuntimeLinkMatcher = preload("res://addons/motion_studio/runtime/runtime_link_matcher.gd")
const BIN2_WIRE_MAGIC := 0x02
static var _disc_cache: Array = []
static var _disc_cache_ms: int = 0

var studio_id: String = ""
var host_kind: String = "editor_window" # "standalone_process" vs "editor_window"
var read_only_mode: bool = false
var host: String = "127.0.0.1"
var port: int = 0
var peer: StreamPeerTCP
var connected: bool = false
var recv_buf := PackedByteArray()

var remote_session_id: String = ""
var remote_pid: int = 0
var remote_protocol_major: int = 0
var remote_protocol_minor: int = 0
var protocol_warning: String = ""
var protocol_error: String = ""
var last_seq_by_instance: Dictionary = {}
var dropped_out_of_order_frames: int = 0

var auto_reconnect: bool = false
var _reconnect_target: Dictionary = {} # {host, port, pid, instance_id, read_only}
var _reconnect_wait_sec: float = 0.0
var _reconnect_delay_sec: float = 0.5
var reconnect_attempts: int = 0

var remote_instances: Array = []      # Roster from connected PIE session
var subscribed_id: String = ""
var subscribed_name: String = ""
var instance_detail: Dictionary = {}  # {graph, bindings, bones, variables, events, behavior_path, document_id}
var last_frame: Dictionary = {}       # Latest real-time telemetry + pose from PIE instance
var last_snapshot: Dictionary = {}    # Latest captured HAS internal state snapshot
var frame_count: int = 0

signal connected_changed(is_connected: bool)
signal instances_updated(items: Array)
signal detail_received(detail: Dictionary)
signal frame_received(frame: Dictionary)
signal event_acked(instance_id: String, event_name: String, ok: bool)
signal variable_acked(instance_id: String, var_id: String, value: Variant, ok: bool)
signal snapshot_received(instance_id: String, snapshot: Dictionary)
signal graph_reloaded_acked(instance_id: String, revision: int, ok: bool)
signal lock_event_received(msg: Dictionary)
signal doc_saved_received(msg: Dictionary)
signal protocol_incompatible(info: Dictionary)
signal session_ended(session_id: String, reason: String)
signal read_only_blocked(cmd: String)

var last_subscribe_opts: Dictionary = {"pose_format": "local", "hz": 30, "encoding": "bin2"}
var _last_meta: Dictionary = {}
var lock_states: Dictionary = {}

func _init():
	studio_id = "MotionStudio_%d" % (Time.get_ticks_usec() % 100000)

static func _active_discovery_dir() -> String:
	return discovery_dir_override if discovery_dir_override != "" else DISCOVERY_DIR

static func discover_pie_sessions() -> Array:
	var now_ms := Time.get_ticks_msec()
	if discovery_dir_override == "" and _disc_cache_ms > 0 and (now_ms - _disc_cache_ms) < 1000:
		return _disc_cache
	var sessions: Array = []
	var abs_dir := ProjectSettings.globalize_path(_active_discovery_dir())
	if not DirAccess.dir_exists_absolute(abs_dir):
		if discovery_dir_override == "":
			_disc_cache = sessions
			_disc_cache_ms = now_ms
		return sessions
	var now_sec := Time.get_unix_time_from_system()
	for fname in DirAccess.get_files_at(abs_dir):
		if not fname.ends_with(".json"):
			continue
		var full := abs_dir.path_join(fname)
		var txt := FileAccess.get_file_as_string(full)
		if txt.strip_edges() == "":
			continue
		var parsed = JSON.parse_string(txt)
		if not parsed is Dictionary or not parsed.has("port"):
			continue
		var age := now_sec - float(parsed.get("updated_ms", 0.0))
		if age > 10.0:
			continue
		sessions.append(parsed)
	sessions.sort_custom(func(a, b): return int(a.get("port", 0)) < int(b.get("port", 0)))
	if discovery_dir_override == "":
		_disc_cache = sessions
		_disc_cache_ms = now_ms
	return sessions

func connect_to(target_host: String, target_port: int, auto_subscribe_id: String = "") -> bool:
	disconnect_link(true)
	host = target_host if target_host != "" else "127.0.0.1"
	port = target_port
	subscribed_id = auto_subscribe_id
	protocol_error = ""
	protocol_warning = ""
	_reconnect_target = {
		"host": host,
		"port": port,
		"pid": 0,
		"instance_id": auto_subscribe_id,
		"read_only": read_only_mode,
	}
	_reconnect_delay_sec = 0.5
	_reconnect_wait_sec = 0.0
	peer = StreamPeerTCP.new()
	recv_buf.clear()
	if peer.connect_to_host(host, port) != OK:
		peer = null
		subscribed_id = ""
		return false
	return true

func connect_read_only(target_host: String, target_port: int, auto_subscribe_id: String = "") -> bool:
	read_only_mode = true
	return connect_to(target_host, target_port, auto_subscribe_id)

func connect_to_pid(target_pid: int, auto_subscribe_id: String = "", read_only := true) -> bool:
	if target_pid <= 0:
		return false
	read_only_mode = read_only
	_disc_cache_ms = 0
	var sessions := discover_pie_sessions()
	for s in sessions:
		if int(s.get("pid", 0)) == target_pid:
			var sport := int(s.get("port", 0))
			var insts: Array = s.get("instances", [])
			var iid := auto_subscribe_id
			if iid == "" and not insts.is_empty():
				iid = str(insts[0].get("id", ""))
			var ok := connect_to("127.0.0.1", sport, iid)
			_reconnect_target["pid"] = target_pid
			return ok
	_reconnect_target = {
		"host": "127.0.0.1",
		"port": 0,
		"pid": target_pid,
		"instance_id": auto_subscribe_id,
		"read_only": read_only,
	}
	return false

func disconnect_link(clear_reconnect: bool = false):
	var was := connected
	if peer:
		peer.disconnect_from_host()
	peer = null
	connected = false
	subscribed_id = ""
	subscribed_name = ""
	remote_session_id = ""
	remote_pid = 0
	instance_detail.clear()
	last_frame.clear()
	_last_meta.clear()
	last_seq_by_instance.clear()
	remote_instances.clear()
	recv_buf.clear()
	frame_count = 0
	if clear_reconnect:
		_reconnect_target.clear()
		reconnect_attempts = 0
		_reconnect_wait_sec = 0.0
	if was:
		connected_changed.emit(false)

func poll_reconnect(delta: float) -> bool:
	if not auto_reconnect or connected or peer != null or _reconnect_target.is_empty():
		return false
	if protocol_error != "":
		return false # Do not spam reconnect on incompatible protocol major
	_reconnect_wait_sec += delta
	if _reconnect_wait_sec < _reconnect_delay_sec:
		return false
	_reconnect_wait_sec = 0.0
	reconnect_attempts += 1
	_reconnect_delay_sec = minf(4.0, _reconnect_delay_sec * 1.6)
	var t_pid := int(_reconnect_target.get("pid", 0))
	var t_iid := str(_reconnect_target.get("instance_id", ""))
	if t_pid > 0:
		return connect_to_pid(t_pid, t_iid, bool(_reconnect_target.get("read_only", read_only_mode)))
	var t_host := str(_reconnect_target.get("host", "127.0.0.1"))
	var t_port := int(_reconnect_target.get("port", 0))
	if t_port > 0:
		var saved_target := _reconnect_target.duplicate(true)
		var ok := connect_to(t_host, t_port, t_iid)
		_reconnect_target = saved_target
		return ok
	return false

func _send(msg: Dictionary) -> bool:
	if not peer or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	return peer.put_data((JSON.stringify(msg) + "\n").to_utf8_buffer()) == OK

func request_instances() -> bool:
	return _send({"cmd": "list_instances"})

func subscribe(instance_id: String, include_pose_or_opts = true) -> bool:
	subscribed_id = instance_id
	last_frame.clear()
	_last_meta.clear()
	frame_count = 0
	var opts := {"cmd": "subscribe", "instance_id": instance_id}
	if include_pose_or_opts is Dictionary:
		var pfmt := str(include_pose_or_opts.get("pose_format", "local"))
		var hz := float(include_pose_or_opts.get("hz", 30.0))
		var enc := str(include_pose_or_opts.get("encoding", "bin2"))
		last_subscribe_opts = {"pose_format": pfmt, "hz": hz, "encoding": enc}
		opts["pose_format"] = pfmt
		opts["include_pose"] = (pfmt != "none")
		opts["hz"] = hz
		opts["encoding"] = enc
	else:
		var inc := bool(include_pose_or_opts)
		opts["include_pose"] = inc
		opts["pose_format"] = "local" if inc else "none"
		opts["hz"] = 30.0
		opts["encoding"] = "bin2"
		last_subscribe_opts = {"pose_format": opts["pose_format"], "hz": 30.0, "encoding": "bin2"}
	return _send(opts)

func send_reload_graph(graph: Dictionary, bindings: Dictionary = {}, instance_id := "") -> bool:
	if read_only_mode:
		read_only_blocked.emit("reload_graph")
		return false
	var target := instance_id if instance_id != "" else subscribed_id
	if target == "":
		return false
	return _send({"cmd": "reload_graph", "instance_id": target, "graph": graph, "bindings": bindings})

func send_lock_command(cmd: String, payload: Dictionary = {}) -> bool:
	var msg := payload.duplicate(true)
	msg["cmd"] = cmd
	return _send(msg)

func unsubscribe() -> bool:
	subscribed_id = ""
	subscribed_name = ""
	last_frame.clear()
	return _send({"cmd": "unsubscribe"})

func raise_event(event_name: String, instance_id := "") -> bool:
	if read_only_mode:
		read_only_blocked.emit("raise_event")
		return false
	var target := instance_id if instance_id != "" else subscribed_id
	if target == "" or event_name == "":
		return false
	return _send({"cmd": "raise_event", "instance_id": target, "event": event_name})

func set_variable(var_id: String, value, instance_id := "") -> bool:
	if read_only_mode:
		read_only_blocked.emit("set_variable")
		return false
	var target := instance_id if instance_id != "" else subscribed_id
	if target == "" or var_id == "":
		return false
	return _send({"cmd": "set_variable", "instance_id": target, "id": var_id, "value": value})

func request_snapshot(instance_id := "") -> bool:
	var target := instance_id if instance_id != "" else subscribed_id
	if target == "":
		return false
	return _send({"cmd": "snapshot_state", "instance_id": target})

func restore_snapshot(snapshot: Dictionary, instance_id := "") -> bool:
	if read_only_mode:
		read_only_blocked.emit("restore_state")
		return false
	var target := instance_id if instance_id != "" else subscribed_id
	if target == "" or snapshot.is_empty():
		return false
	return _send({"cmd": "restore_state", "instance_id": target, "snapshot": snapshot})

func poll():
	if not peer:
		return
	peer.poll()
	var st := peer.get_status()
	if st == StreamPeerTCP.STATUS_CONNECTING:
		return
	if st != StreamPeerTCP.STATUS_CONNECTED:
		disconnect_link()
		return
	if not connected:
		connected = true
		peer.set_no_delay(true)
		_reconnect_delay_sec = 0.5
		reconnect_attempts = 0
		_send({
			"cmd": "hello",
			"studio_id": studio_id,
			"protocol": RuntimeLinkMatcher.PROTOCOL_NAME,
			"protocol_major": RuntimeLinkMatcher.PROTOCOL_MAJOR,
			"protocol_minor": RuntimeLinkMatcher.PROTOCOL_MINOR,
			"mode": "read_only" if read_only_mode else "interactive",
			"read_only": read_only_mode,
			"host_kind": host_kind,
			"pid": OS.get_process_id(),
		})
		connected_changed.emit(true)
	var avail := peer.get_available_bytes()
	while avail > 0:
		var chunk := peer.get_data(mini(avail, 131072))
		if chunk[0] != OK:
			disconnect_link()
			return
		recv_buf.append_array(chunk[1])
		avail = peer.get_available_bytes()
	var parsed_msgs: Array = []
	var cursor := 0
	var buf_len := recv_buf.size()
	while cursor < buf_len:
		var b0 := recv_buf[cursor]
		if b0 == BIN2_WIRE_MAGIC:
			if cursor + 5 > buf_len:
				break
			var plen: int = int(recv_buf[cursor + 1]) | (int(recv_buf[cursor + 2]) << 8) | (int(recv_buf[cursor + 3]) << 16) | (int(recv_buf[cursor + 4]) << 24)
			if plen <= 0 or plen > 1048576:
				cursor += 1
				continue
			if cursor + 5 + plen > buf_len:
				break
			var dec: Dictionary = LiveLinkTransport.decode_pose_v2(recv_buf.slice(cursor + 5, cursor + 5 + plen))
			cursor += 5 + plen
			if not dec.is_empty():
				parsed_msgs.append(dec)
		elif b0 == 10 or b0 == 13:
			cursor += 1
		else:
			var nl := recv_buf.find(10, cursor)
			if nl < 0:
				break
			var line := recv_buf.slice(cursor, nl).get_string_from_utf8()
			cursor = nl + 1
			var parsed = JSON.parse_string(line)
			if parsed is Dictionary:
				parsed_msgs.append(parsed)
	if cursor > 0:
		recv_buf = recv_buf.slice(cursor)
	# Coalesce multiple frame messages in one burst so 3D pose writes only run for the latest frame
	var last_frame_msg_idx := -1
	for idx in parsed_msgs.size():
		if str(parsed_msgs[idx].get("type", "")) == "frame":
			last_frame_msg_idx = idx
	for idx in parsed_msgs.size():
		var m: Dictionary = parsed_msgs[idx]
		if idx < last_frame_msg_idx and str(m.get("type", "")) == "frame":
			m["_pose_coalesced"] = true
		_handle_message(m)

func _accept_frame_seq(msg: Dictionary, is_meta: bool = false) -> bool:
	var sess := str(msg.get("session_id", remote_session_id))
	if sess != "" and remote_session_id != "" and sess != remote_session_id:
		# Session changed cleanly (e.g. process restart) -> reset sequence watermark
		remote_session_id = sess
		last_seq_by_instance.clear()
	var iid := str(msg.get("instance_id", subscribed_id))
	var key := ("%s::%s::%s" % [sess, iid, "meta" if is_meta else "frame"])
	if msg.has("seq"):
		var seq := int(msg.get("seq", 0))
		if seq > 0:
			var prev := int(last_seq_by_instance.get(key, 0))
			if seq <= prev:
				dropped_out_of_order_frames += 1
				return false
			last_seq_by_instance[key] = seq
	return true

func _handle_message(msg: Dictionary):
	var mtype: String = str(msg.get("type", ""))
	match mtype:
		"protocol_error":
			protocol_error = str(msg.get("message", "Protocol incompatible"))
			protocol_incompatible.emit(msg)
			disconnect_link(true)
		"welcome":
			if msg.has("protocol_major") or msg.has("protocol"):
				var pcheck := RuntimeLinkMatcher.check_protocol_compatibility(
					str(msg.get("protocol", RuntimeLinkMatcher.PROTOCOL_NAME)),
					int(msg.get("protocol_major", RuntimeLinkMatcher.PROTOCOL_MAJOR)),
					int(msg.get("protocol_minor", RuntimeLinkMatcher.PROTOCOL_MINOR))
				)
				if not bool(pcheck.ok):
					protocol_error = str(pcheck.message)
					protocol_incompatible.emit(pcheck)
					disconnect_link(true)
					return
				protocol_warning = str(pcheck.warning)
				remote_protocol_major = int(msg.get("protocol_major", RuntimeLinkMatcher.PROTOCOL_MAJOR))
				remote_protocol_minor = int(msg.get("protocol_minor", RuntimeLinkMatcher.PROTOCOL_MINOR))
			var new_sess := str(msg.get("session_id", ""))
			if new_sess != "" and new_sess != remote_session_id:
				last_seq_by_instance.clear()
			remote_session_id = new_sess
			remote_pid = int(msg.get("pid", 0))
			if bool(msg.get("read_only", false)):
				read_only_mode = true
			remote_instances = msg.get("instances", [])
			instances_updated.emit(remote_instances)
			if subscribed_id != "":
				subscribe(subscribed_id, last_subscribe_opts)
		"bye":
			var ended_sess := str(msg.get("session_id", remote_session_id))
			var reason := str(msg.get("reason", "server_closed"))
			disconnect_link(false)
			session_ended.emit(ended_sess, reason)
		"instance_removed":
			var rem_id := str(msg.get("instance_id", ""))
			if rem_id != "" and rem_id == subscribed_id:
				subscribed_id = ""
				subscribed_name = ""
				last_frame.clear()
				session_ended.emit(remote_session_id, "instance_removed:" + rem_id)
		"error":
			if str(msg.get("code", "")) == "READ_ONLY_MODE":
				read_only_blocked.emit(str(msg.get("cmd", "")))
		"instances":
			remote_instances = msg.get("items", [])
			instances_updated.emit(remote_instances)
		"instance_detail":
			instance_detail = msg
			if str(msg.get("session_id", "")) != "":
				remote_session_id = str(msg.get("session_id", ""))
			if int(msg.get("pid", 0)) > 0:
				remote_pid = int(msg.get("pid", 0))
			subscribed_id = str(msg.get("instance_id", subscribed_id))
			subscribed_name = str(msg.get("name", subscribed_id))
			_last_meta = {
				"clip": "",
				"state": str(msg.get("state", "")),
				"variables": msg.get("variables", {}),
				"weights": {},
				"winner": "",
				"event": "",
				"revision": int(msg.get("graph", {}).get("revision", 0)),
			}
			detail_received.emit(msg)
		"frame_meta":
			if str(msg.get("instance_id", "")) == subscribed_id or subscribed_id == "":
				if not _accept_frame_seq(msg, true):
					return
				_last_meta = msg
		"frame":
			if str(msg.get("instance_id", "")) == subscribed_id or subscribed_id == "" or not msg.has("instance_id"):
				if not _accept_frame_seq(msg, false):
					return
				if not msg.has("instance_id") or str(msg.get("instance_id", "")) == "":
					msg["instance_id"] = subscribed_id
				if not _last_meta.is_empty():
					var same_state: bool = (str(_last_meta.get("state", "")) == str(msg.get("state", "")))
					for mk in ["clip", "clip_len", "state_time", "previous_state", "blend_mode", "layer_clip", "variables", "flags", "weights", "winner", "winner_guid", "winner_name", "winner_from", "winner_to", "winner_event", "event", "emitted_events", "conditions", "revision"]:
						if _last_meta.has(mk) and not msg.has(mk):
							msg[mk] = _last_meta[mk]
					if same_state:
						for sk in ["state_guid", "state_name"]:
							if _last_meta.has(sk) and not msg.has(sk):
								msg[sk] = _last_meta[sk]
				last_frame = msg
				frame_count += 1
				frame_received.emit(msg)
		"event_ack":
			event_acked.emit(str(msg.get("instance_id", "")), str(msg.get("event", "")), bool(msg.get("ok", false)))
		"var_ack":
			var vid := str(msg.get("id", ""))
			var val = msg.get("value")
			if bool(msg.get("ok", false)):
				if not instance_detail.has("variables"):
					instance_detail.variables = {}
				instance_detail.variables[vid] = val
				if not last_frame.is_empty():
					if not last_frame.has("variables"):
						last_frame.variables = {}
					last_frame.variables[vid] = val
			variable_acked.emit(str(msg.get("instance_id", "")), vid, val, bool(msg.get("ok", false)))
		"state_snapshot":
			last_snapshot = msg.get("snapshot", {})
			snapshot_received.emit(str(msg.get("instance_id", "")), last_snapshot)
		"reloaded_graph":
			graph_reloaded_acked.emit(str(msg.get("instance_id", "")), int(msg.get("revision", 0)), bool(msg.get("ok", false)))
		"lock_status":
			var f := str(msg.get("file", ""))
			if f != "":
				lock_states[f] = msg.get("lock", {}) if bool(msg.get("locked", false)) else {}
			lock_event_received.emit(msg)
		"lock_acquire_result", "lock_request_release", "lock_release_response", "lock_stolen", "lock_auto_released":
			lock_event_received.emit(msg)
		"doc_saved":
			doc_saved_received.emit(msg)
