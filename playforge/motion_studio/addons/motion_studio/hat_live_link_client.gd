@tool
extends RefCounted

# MotionStudio Client for PIE Multi-Instance Live Link (HAS/HAT 2015.1 Remote VDB Parity)
# Multiple MotionStudio tabs/windows each own an independent HatLiveLinkClient instance,
# allowing simultaneous real-time monitoring, event raising, variable editing, and snapshot/restore
# on different (or shared) running PIE character instances with zero port conflicts.

const DISCOVERY_DIR := "user://motion_studio_live"
static var discovery_dir_override: String = ""

var studio_id: String = ""
var host: String = "127.0.0.1"
var port: int = 0
var peer: StreamPeerTCP
var connected: bool = false
var recv_buf := PackedByteArray()

var remote_instances: Array = []      # Roster from connected PIE session
var subscribed_id: String = ""
var subscribed_name: String = ""
var instance_detail: Dictionary = {}  # {graph, bindings, bones, variables, events}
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

var last_subscribe_opts: Dictionary = {"pose_format": "both", "hz": 30, "encoding": "json"}
var lock_states: Dictionary = {}

func _init():
	studio_id = "MotionStudio_%d" % (Time.get_ticks_usec() % 100000)

static func _active_discovery_dir() -> String:
	return discovery_dir_override if discovery_dir_override != "" else DISCOVERY_DIR

static func discover_pie_sessions() -> Array:
	var sessions: Array = []
	var abs_dir := ProjectSettings.globalize_path(_active_discovery_dir())
	if not DirAccess.dir_exists_absolute(abs_dir):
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
	return sessions

func connect_to(target_host: String, target_port: int, auto_subscribe_id: String = "") -> bool:
	disconnect_link()
	host = target_host if target_host != "" else "127.0.0.1"
	port = target_port
	subscribed_id = auto_subscribe_id
	peer = StreamPeerTCP.new()
	recv_buf.clear()
	if peer.connect_to_host(host, port) != OK:
		peer = null
		subscribed_id = ""
		return false
	return true

func disconnect_link():
	var was := connected
	if peer:
		peer.disconnect_from_host()
	peer = null
	connected = false
	subscribed_id = ""
	subscribed_name = ""
	instance_detail.clear()
	last_frame.clear()
	remote_instances.clear()
	recv_buf.clear()
	frame_count = 0
	if was:
		connected_changed.emit(false)

func _send(msg: Dictionary) -> bool:
	if not peer or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	return peer.put_data((JSON.stringify(msg) + "\n").to_utf8_buffer()) == OK

func request_instances() -> bool:
	return _send({"cmd": "list_instances"})

func subscribe(instance_id: String, include_pose_or_opts = true) -> bool:
	subscribed_id = instance_id
	last_frame.clear()
	frame_count = 0
	var opts := {"cmd": "subscribe", "instance_id": instance_id}
	if include_pose_or_opts is Dictionary:
		var pfmt := str(include_pose_or_opts.get("pose_format", "both"))
		var hz := float(include_pose_or_opts.get("hz", 30.0))
		var enc := str(include_pose_or_opts.get("encoding", "json"))
		last_subscribe_opts = {"pose_format": pfmt, "hz": hz, "encoding": enc}
		opts["pose_format"] = pfmt
		opts["include_pose"] = (pfmt != "none")
		opts["hz"] = hz
		opts["encoding"] = enc
	else:
		var inc := bool(include_pose_or_opts)
		opts["include_pose"] = inc
		opts["pose_format"] = "both" if inc else "none"
		opts["hz"] = 30.0
		opts["encoding"] = "json"
		last_subscribe_opts = {"pose_format": opts["pose_format"], "hz": 30.0, "encoding": "json"}
	return _send(opts)

func send_reload_graph(graph: Dictionary, bindings: Dictionary = {}, instance_id := "") -> bool:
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
	var target := instance_id if instance_id != "" else subscribed_id
	if target == "" or event_name == "":
		return false
	return _send({"cmd": "raise_event", "instance_id": target, "event": event_name})

func set_variable(var_id: String, value, instance_id := "") -> bool:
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
		_send({"cmd": "hello", "studio_id": studio_id})
		connected_changed.emit(true)
	var avail := peer.get_available_bytes()
	while avail > 0:
		var chunk := peer.get_data(mini(avail, 131072))
		if chunk[0] != OK:
			disconnect_link()
			return
		recv_buf.append_array(chunk[1])
		avail = peer.get_available_bytes()
	while true:
		var nl := recv_buf.find(10)
		if nl < 0:
			break
		var line := recv_buf.slice(0, nl).get_string_from_utf8()
		recv_buf = recv_buf.slice(nl + 1)
		var parsed = JSON.parse_string(line)
		if parsed is Dictionary:
			_handle_message(parsed)

func _handle_message(msg: Dictionary):
	var mtype: String = str(msg.get("type", ""))
	match mtype:
		"welcome":
			remote_instances = msg.get("instances", [])
			instances_updated.emit(remote_instances)
			if subscribed_id != "":
				_send({"cmd": "subscribe", "instance_id": subscribed_id, "include_pose": true})
		"instances":
			remote_instances = msg.get("items", [])
			instances_updated.emit(remote_instances)
		"instance_detail":
			instance_detail = msg
			subscribed_id = str(msg.get("instance_id", subscribed_id))
			subscribed_name = str(msg.get("name", subscribed_id))
			detail_received.emit(msg)
		"frame":
			if str(msg.get("instance_id", "")) == subscribed_id or subscribed_id == "":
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
