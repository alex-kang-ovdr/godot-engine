@tool
class_name LiveLinkTransport
extends RefCounted

# Live Link Transport Abstraction + Binary v2 Pose Codec (0x4D53)
# Shared wire format across Desktop GDScript, Godot Web WASM (WebBridge / WebSocket),
# Standalone Web Studio, and PlayForge WS Relay (/motion-live).

const BIN2_MAGIC := 0x4D53
const BIN2_VERSION := 2
const FLAG_I16_QUANT := 1
const FLAG_HAS_GLOBAL := 2
const FLAG_HAS_LOCAL := 4

const WS_OUTBOUND_BUFFER_BYTES := 512 * 1024
const WS_DROP_THRESHOLD_BYTES := 32768
const QUAT_NORM_SCALE := 0.7071067811865475 # 1 / sqrt(2)

static func hash_instance_id(iid: String) -> int:
	var h: int = 2166136261
	var bytes := iid.to_utf8_buffer()
	for b in bytes:
		h = int((h ^ int(b)) * 16777619) & 0xFFFFFFFF
	return h

static func _clamp_i16(v: float) -> int:
	return clampi(int(round(v)), -32767, 32767)

static func _pack_smallest3_quat(q: Quaternion) -> Array:
	var nq := q.normalized()
	var comps := [nq.x, nq.y, nq.z, nq.w]
	var max_idx := 0
	var max_abs := absf(comps[0])
	for i in range(1, 4):
		var a := absf(comps[i])
		if a > max_abs:
			max_abs = a
			max_idx = i
	var sign_mul := -1.0 if comps[max_idx] < 0.0 else 1.0
	var out: Array = [max_idx]
	for i in 4:
		if i == max_idx:
			continue
		var scaled: float = (float(comps[i]) * sign_mul) / QUAT_NORM_SCALE
		out.append(_clamp_i16(scaled * 32767.0))
	return out

static func _unpack_smallest3_quat(max_idx: int, a: int, b: int, c: int) -> Quaternion:
	var vals := [
		(float(a) / 32767.0) * QUAT_NORM_SCALE,
		(float(b) / 32767.0) * QUAT_NORM_SCALE,
		(float(c) / 32767.0) * QUAT_NORM_SCALE,
	]
	var sum_sq: float = float(vals[0]) * float(vals[0]) + float(vals[1]) * float(vals[1]) + float(vals[2]) * float(vals[2])
	var dropped := sqrt(maxf(0.0, 1.0 - sum_sq))
	var out := [0.0, 0.0, 0.0, 0.0]
	var cursor := 0
	for i in 4:
		if i == max_idx:
			out[i] = dropped
		else:
			out[i] = vals[cursor]
			cursor += 1
	return Quaternion(out[0], out[1], out[2], out[3]).normalized()

static func encode_pose_v2(frame: Dictionary, quantized_i16: bool = true, pose_format: String = "") -> PackedByteArray:
	var fmt := pose_format if pose_format != "" else str(frame.get("pose_format", ""))
	var raw_local: Array = frame.get("pose", []) if frame.get("pose") is Array else []
	var raw_global: Array = frame.get("global_pose", []) if frame.get("global_pose") is Array else []
	var want_local := not raw_local.is_empty() and (fmt == "" or fmt in ["both", "local"])
	var want_global := not raw_global.is_empty() and (fmt == "" or fmt in ["both", "global"])

	var bone_count := 0
	if want_local:
		bone_count = raw_local.size() / 7
	elif want_global:
		bone_count = raw_global.size() / 3
	if fmt == "none":
		want_local = false
		want_global = false
		bone_count = 0

	var flags := 0
	if quantized_i16:
		flags |= FLAG_I16_QUANT
	if want_global:
		flags |= FLAG_HAS_GLOBAL
	if want_local:
		flags |= FLAG_HAS_LOCAL

	var state_str := str(frame.get("state", ""))
	var state_bytes := state_str.to_utf8_buffer()
	var iid := str(frame.get("instance_id", ""))
	var pos_arr: Array = frame.get("position", [0.0, 0.0, 0.0]) if frame.get("position") is Array else [0.0, 0.0, 0.0]
	var px := float(pos_arr[0]) if pos_arr.size() > 0 else 0.0
	var py := float(pos_arr[1]) if pos_arr.size() > 1 else 0.0
	var pz := float(pos_arr[2]) if pos_arr.size() > 2 else 0.0
	var yaw := float(frame.get("yaw", 0.0))

	# Dynamic bounding scale for i16 coordinates (min 4.0m, supports larger offsets accurately)
	var pos_scale := 8.0
	if want_global:
		for v in raw_global:
			pos_scale = maxf(pos_scale, absf(float(v)) * 1.1)
	if want_local:
		for bi in bone_count:
			var j := bi * 7
			pos_scale = maxf(pos_scale, maxf(absf(float(raw_local[j])), maxf(absf(float(raw_local[j + 1])), absf(float(raw_local[j + 2])))) * 1.1)

	var sp := StreamPeerBuffer.new()
	sp.big_endian = false
	sp.put_u16(BIN2_MAGIC)
	sp.put_u8(BIN2_VERSION)
	sp.put_u8(flags)
	sp.put_u32(hash_instance_id(iid))
	sp.put_u32(int(frame.get("tick", 0)) & 0xFFFFFFFF)
	sp.put_u16(bone_count)
	sp.put_u16(state_bytes.size())
	sp.put_float(pos_scale)
	if state_bytes.size() > 0:
		sp.put_data(state_bytes)
	sp.put_float(px)
	sp.put_float(py)
	sp.put_float(pz)
	sp.put_float(yaw)

	if want_local:
		for bi in bone_count:
			var j := bi * 7
			var lx := float(raw_local[j])
			var ly := float(raw_local[j + 1])
			var lz := float(raw_local[j + 2])
			var q := Quaternion(float(raw_local[j + 3]), float(raw_local[j + 4]), float(raw_local[j + 5]), float(raw_local[j + 6])).normalized()
			if quantized_i16:
				sp.put_16(_clamp_i16((lx / pos_scale) * 32767.0))
				sp.put_16(_clamp_i16((ly / pos_scale) * 32767.0))
				sp.put_16(_clamp_i16((lz / pos_scale) * 32767.0))
				var s3 := _pack_smallest3_quat(q)
				sp.put_u8(int(s3[0]))
				sp.put_16(int(s3[1]))
				sp.put_16(int(s3[2]))
				sp.put_16(int(s3[3]))
			else:
				sp.put_float(lx)
				sp.put_float(ly)
				sp.put_float(lz)
				sp.put_float(q.x)
				sp.put_float(q.y)
				sp.put_float(q.z)
				sp.put_float(q.w)

	if want_global:
		for bi in bone_count:
			var g := bi * 3
			var gx := float(raw_global[g])
			var gy := float(raw_global[g + 1])
			var gz := float(raw_global[g + 2])
			if quantized_i16:
				sp.put_16(_clamp_i16((gx / pos_scale) * 32767.0))
				sp.put_16(_clamp_i16((gy / pos_scale) * 32767.0))
				sp.put_16(_clamp_i16((gz / pos_scale) * 32767.0))
			else:
				sp.put_float(gx)
				sp.put_float(gy)
				sp.put_float(gz)

	return sp.data_array

static func decode_pose_v2(buf: PackedByteArray) -> Dictionary:
	if buf.size() < 36:
		return {}
	var sp := StreamPeerBuffer.new()
	sp.big_endian = false
	sp.data_array = buf
	var magic := sp.get_u16()
	var ver := sp.get_u8()
	if magic != BIN2_MAGIC or ver != BIN2_VERSION:
		return {}
	var flags := sp.get_u8()
	var iid_hash := sp.get_u32()
	var tick := sp.get_u32()
	var bone_count := sp.get_u16()
	var state_len := sp.get_u16()
	var pos_scale := sp.get_float()
	var quantized := (flags & FLAG_I16_QUANT) != 0
	var has_global := (flags & FLAG_HAS_GLOBAL) != 0
	var has_local := (flags & FLAG_HAS_LOCAL) != 0

	var state_str := ""
	if state_len > 0:
		var sres := sp.get_data(state_len)
		if sres[0] == OK:
			state_str = (sres[1] as PackedByteArray).get_string_from_utf8()

	var px := sp.get_float()
	var py := sp.get_float()
	var pz := sp.get_float()
	var yaw := sp.get_float()

	var local_pose: Array = []
	if has_local:
		local_pose.resize(bone_count * 7)
		for bi in bone_count:
			var j := bi * 7
			if quantized:
				local_pose[j] = (float(sp.get_16()) / 32767.0) * pos_scale
				local_pose[j + 1] = (float(sp.get_16()) / 32767.0) * pos_scale
				local_pose[j + 2] = (float(sp.get_16()) / 32767.0) * pos_scale
				var midx := sp.get_u8()
				var q := _unpack_smallest3_quat(midx, sp.get_16(), sp.get_16(), sp.get_16())
				local_pose[j + 3] = q.x
				local_pose[j + 4] = q.y
				local_pose[j + 5] = q.z
				local_pose[j + 6] = q.w
			else:
				for k in 7:
					local_pose[j + k] = sp.get_float()

	var global_pose: Array = []
	if has_global:
		global_pose.resize(bone_count * 3)
		for bi in bone_count:
			var g := bi * 3
			if quantized:
				global_pose[g] = (float(sp.get_16()) / 32767.0) * pos_scale
				global_pose[g + 1] = (float(sp.get_16()) / 32767.0) * pos_scale
				global_pose[g + 2] = (float(sp.get_16()) / 32767.0) * pos_scale
			else:
				global_pose[g] = sp.get_float()
				global_pose[g + 1] = sp.get_float()
				global_pose[g + 2] = sp.get_float()

	var out := {
		"type": "frame",
		"codec": "bin2_i16" if quantized else "bin2_f32",
		"instance_hash": iid_hash,
		"tick": tick,
		"bone_count": bone_count,
		"state": state_str,
		"position": [px, py, pz],
		"yaw": yaw,
	}
	if has_local:
		out.pose = local_pose
	if has_global:
		out.global_pose = global_pose
	return out

class WebSocketTransport extends RefCounted:
	var ws := WebSocketPeer.new()
	var url: String = ""
	var connected: bool = false
	var dropped_pose_frames: int = 0
	var sent_pose_frames: int = 0
	var sent_control_msgs: int = 0
	var drop_threshold_bytes: int = WS_DROP_THRESHOLD_BYTES

	func connect_url(target_url: String) -> int:
		url = target_url
		ws.outbound_buffer_size = WS_OUTBOUND_BUFFER_BYTES
		ws.inbound_buffer_size = WS_OUTBOUND_BUFFER_BYTES
		return ws.connect_to_url(url)

	func poll() -> Array:
		ws.poll()
		var st := ws.get_ready_state()
		connected = (st == WebSocketPeer.STATE_OPEN)
		var out: Array = []
		while ws.get_available_packet_count() > 0:
			var pkt := ws.get_packet()
			if ws.was_string_packet():
				var parsed = JSON.parse_string(pkt.get_string_from_utf8())
				if parsed is Dictionary:
					out.append(parsed)
			else:
				var decoded: Dictionary = load("res://addons/motion_studio/runtime/live_link_transport.gd").decode_pose_v2(pkt)
				if not decoded.is_empty():
					out.append(decoded)
		return out

	func send_control(msg: Dictionary) -> bool:
		# Control messages (commands, locks, save, acks) are NEVER dropped by Drop-Oldest.
		if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
			return false
		var err := ws.send_text(JSON.stringify(msg))
		if err == OK:
			sent_control_msgs += 1
			return true
		return false

	func send_pose_bytes(bytes: PackedByteArray) -> bool:
		if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
			return false
		if ws.get_current_outbound_buffered_bytes() > drop_threshold_bytes:
			dropped_pose_frames += 1
			return false
		var err := ws.send(bytes, WebSocketPeer.WRITE_MODE_BINARY)
		if err == OK:
			sent_pose_frames += 1
			return true
		return false

	func close_link() -> void:
		if ws.get_ready_state() in [WebSocketPeer.STATE_CONNECTING, WebSocketPeer.STATE_OPEN]:
			ws.close(1000, "closed")
		connected = false

class WebBridgeTransport extends RefCounted:
	# Uses JavaScriptBridge when running inside PlayForge Godot Web WASM export.
	var outbound_sent: int = 0

	static func is_available() -> bool:
		return OS.has_feature("web") and ClassDB.class_exists("JavaScriptBridge")

	func push_message(msg: Dictionary) -> bool:
		if not is_available():
			return false
		var payload := JSON.stringify(msg)
		JavaScriptBridge.eval("window.__playforgeMotionBus && window.__playforgeMotionBus.emitFromGodot(" + JSON.stringify(payload) + ");", true)
		outbound_sent += 1
		return true

	func drain_inbound() -> Array:
		if not is_available():
			return []
		var raw = JavaScriptBridge.eval("window.__playforgeMotionBus ? JSON.stringify(window.__playforgeMotionBus.drainToGodot()) : '[]'", true)
		if not raw is String:
			return []
		var parsed = JSON.parse_string(raw)
		return parsed if parsed is Array else []
