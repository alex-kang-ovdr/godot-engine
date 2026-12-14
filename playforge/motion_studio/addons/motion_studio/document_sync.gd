@tool
class_name DocumentSync
extends RefCounted

# Save-Point SSOT + Per-File Exclusive Collab Lock Manager
# Handles:
# - SHA-256 CAS + client_save_id idempotency + Windows atomic rename retry
# - Per-file writer lease (.lock) with monotonic fencing_token
# - Unlock request/response handshake (.req.json / .resp.json + live relay compatible)
# - Force-steal lease escalation (invalidates previous fencing_token)
# - Configurable idle auto-release (strict separation between heartbeat_ms and last_activity_ms)

const DEFAULT_LOCKS_DIR := "res://Maps/History/.locks"
const WEB_LOCKS_DIR := "user://motion_studio_locks"
const SAFE_HISTORY_DIR := "res://Maps/History/"
const HEARTBEAT_TTL_MS := 60000
const MAX_SAVE_CACHE := 64
const RENAME_BACKOFF_MS := [10, 20, 40, 80, 160]

var locks_dir: String = DEFAULT_LOCKS_DIR
var idle_auto_release: bool = true
var idle_timeout_sec: float = 300.0
var idle_timeout_ms_override: int = -1

var _save_cache: Dictionary = {}
var _save_cache_order: Array = []

func _init() -> void:
	if OS.has_feature("web") and not Engine.is_editor_hint():
		locks_dir = WEB_LOCKS_DIR

static func now_unix_ms() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0)

static func sanitize_file_name(file_name: String) -> String:
	var trimmed := file_name.strip_edges()
	if trimmed == "" or ".." in trimmed:
		return ""
	var base := trimmed.get_file()
	if base == "" or not base.is_valid_filename():
		return ""
	return base

static func compute_sha256_bytes(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		return ""
	if not bytes.is_empty():
		ctx.update(bytes)
	return ctx.finish().hex_encode()

static func compute_file_sha256(path: String) -> String:
	var abs := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(abs):
		return ""
	var bytes := FileAccess.get_file_as_bytes(abs)
	return compute_sha256_bytes(bytes)

static func validate_remote_history_path(rel_or_res: String) -> String:
	var candidate := rel_or_res.strip_edges().replace("\\", "/")
	if candidate == "" or ".." in candidate:
		return ""
	if candidate.begins_with(SAFE_HISTORY_DIR):
		candidate = candidate.trim_prefix(SAFE_HISTORY_DIR)
	elif "/" in candidate or ":" in candidate:
		return ""
	if not candidate.is_valid_filename() or not candidate.ends_with(".json"):
		return ""
	return SAFE_HISTORY_DIR + candidate

func set_idle_unlock_config(enabled: bool, timeout_sec: float, timeout_ms_override: int = -1) -> void:
	idle_auto_release = enabled
	idle_timeout_sec = maxf(0.0, timeout_sec)
	idle_timeout_ms_override = timeout_ms_override

func _effective_idle_ms() -> int:
	if not idle_auto_release:
		return 0
	if idle_timeout_ms_override >= 0:
		return idle_timeout_ms_override
	return maxi(0, int(round(idle_timeout_sec * 1000.0)))

func get_idle_unlock_config() -> Dictionary:
	return {
		"idle_auto_release": idle_auto_release,
		"idle_timeout_sec": idle_timeout_sec,
		"idle_timeout_ms": _effective_idle_ms(),
	}

func _abs_locks_dir() -> String:
	return ProjectSettings.globalize_path(locks_dir)

func _ensure_locks_dir() -> bool:
	if DirAccess.make_dir_recursive_absolute(_abs_locks_dir()) == OK:
		return true
	if locks_dir != WEB_LOCKS_DIR:
		locks_dir = WEB_LOCKS_DIR
		return DirAccess.make_dir_recursive_absolute(_abs_locks_dir()) == OK
	return false

func _lock_path(clean_file: String) -> String:
	return _abs_locks_dir().path_join(clean_file + ".lock")

func _seq_path(clean_file: String) -> String:
	return _abs_locks_dir().path_join(clean_file + ".seq")

func _req_path(clean_file: String) -> String:
	return _abs_locks_dir().path_join(clean_file + ".req.json")

func _resp_path(clean_file: String) -> String:
	return _abs_locks_dir().path_join(clean_file + ".resp.json")

func _read_json_dict(abs_path: String) -> Dictionary:
	if not FileAccess.file_exists(abs_path):
		return {}
	var txt := FileAccess.get_file_as_string(abs_path)
	if txt == "":
		return {}
	var parsed = JSON.parse_string(txt)
	return parsed if parsed is Dictionary else {}

func _atomic_write_text(abs_path: String, text: String) -> int:
	var dir_path := abs_path.get_base_dir()
	if dir_path != "":
		DirAccess.make_dir_recursive_absolute(dir_path)
	var tmp := "%s.tmp.%d.%d" % [abs_path, OS.get_process_id(), Time.get_ticks_usec()]
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(text)
	f.flush()
	var write_err := f.get_error()
	f.close()
	if write_err != OK:
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(tmp)
		return write_err
	var rename_err := DirAccess.rename_absolute(tmp, abs_path)
	if rename_err != OK and not OS.has_feature("web"):
		for delay_ms in RENAME_BACKOFF_MS:
			OS.delay_msec(int(delay_ms))
			rename_err = DirAccess.rename_absolute(tmp, abs_path)
			if rename_err == OK:
				break
	if rename_err != OK and FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(tmp)
	return rename_err

func _remove_file_if_exists(abs_path: String) -> void:
	if FileAccess.file_exists(abs_path):
		DirAccess.remove_absolute(abs_path)

func _read_seq(clean_file: String) -> int:
	var d := _read_json_dict(_seq_path(clean_file))
	return int(d.get("fencing_token", 0))

func _bump_seq(clean_file: String, minimum_current: int = 0) -> int:
	var prev := maxi(minimum_current, _read_seq(clean_file))
	var next_tok := prev + 1
	_atomic_write_text(_seq_path(clean_file), JSON.stringify({"fencing_token": next_tok}))
	return next_tok

func is_lock_expired(lock: Dictionary, now_ms: int = -1) -> Dictionary:
	if lock.is_empty():
		return {"expired": false, "reason": ""}
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	var auto_rel := bool(lock.get("idle_auto_release", false))
	var timeout_ms := int(lock.get("idle_timeout_ms", -1))
	if timeout_ms < 0:
		timeout_ms = int(round(float(lock.get("idle_timeout_sec", 0.0)) * 1000.0))
	var last_act := int(lock.get("last_activity_ms", 0))
	if auto_rel and timeout_ms > 0 and last_act > 0 and (ts - last_act) >= timeout_ms:
		return {"expired": true, "reason": "idle_timeout"}
	var hb := int(lock.get("heartbeat_ms", 0))
	if hb > 0 and (ts - hb) >= HEARTBEAT_TTL_MS:
		return {"expired": true, "reason": "stale_heartbeat"}
	return {"expired": false, "reason": ""}

static func compute_idle_remaining_ms(lock: Dictionary, now_ms: int = -1) -> int:
	if lock.is_empty() or not bool(lock.get("idle_auto_release", false)):
		return -1
	var timeout_ms := int(lock.get("idle_timeout_ms", -1))
	if timeout_ms < 0:
		timeout_ms = int(round(float(lock.get("idle_timeout_sec", 0.0)) * 1000.0))
	if timeout_ms <= 0:
		return -1
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	var last_act := int(lock.get("last_activity_ms", ts))
	return maxi(0, timeout_ms - (ts - last_act))

func get_lock_status(file_name: String, now_ms: int = -1) -> Dictionary:
	var clean := sanitize_file_name(file_name)
	if clean == "":
		return {"locked": false, "file": "", "error_code": "INVALID_FILE"}
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	var lpath := _lock_path(clean)
	var lock := _read_json_dict(lpath)
	if lock.is_empty():
		return {
			"locked": false,
			"file": clean,
			"fencing_token": _read_seq(clean),
			"expired": false,
			"release_reason": "",
			"lock": {},
		}
	var exp := is_lock_expired(lock, ts)
	if bool(exp.expired):
		var prev_owner := str(lock.get("owner_id", ""))
		var tok := int(lock.get("fencing_token", _read_seq(clean)))
		_remove_file_if_exists(lpath)
		_remove_file_if_exists(_req_path(clean))
		return {
			"locked": false,
			"file": clean,
			"fencing_token": tok,
			"expired": true,
			"release_reason": str(exp.reason),
			"previous_owner_id": prev_owner,
			"lock": {},
		}
	var enriched := lock.duplicate(true)
	enriched["idle_remaining_ms"] = compute_idle_remaining_ms(lock, ts)
	return {
		"locked": true,
		"file": clean,
		"fencing_token": int(lock.get("fencing_token", 0)),
		"expired": false,
		"release_reason": "",
		"lock": enriched,
	}

func acquire_lease(file_name: String, owner_id: String, owner_name: String, force_steal: bool = false, now_ms: int = -1) -> Dictionary:
	var clean := sanitize_file_name(file_name)
	if clean == "" or owner_id == "":
		return {"ok": false, "error_code": "INVALID_ARGS"}
	if not _ensure_locks_dir():
		return {"ok": false, "error_code": "IO_ERROR"}
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	var st := get_lock_status(clean, ts)
	var current: Dictionary = st.get("lock", {})
	var stolen := false
	var stolen_from := ""
	var prev_tok := int(st.get("fencing_token", 0))
	if not current.is_empty():
		var cur_owner := str(current.get("owner_id", ""))
		if cur_owner == owner_id:
			current["owner_name"] = owner_name if owner_name != "" else str(current.get("owner_name", owner_id))
			current["last_activity_ms"] = ts
			current["heartbeat_ms"] = ts
			current["idle_auto_release"] = idle_auto_release
			current["idle_timeout_sec"] = idle_timeout_sec
			current["idle_timeout_ms"] = _effective_idle_ms()
			if _atomic_write_text(_lock_path(clean), JSON.stringify(current, "  ")) != OK:
				return {"ok": false, "error_code": "IO_ERROR"}
			var out := current.duplicate(true)
			out["idle_remaining_ms"] = compute_idle_remaining_ms(out, ts)
			return {"ok": true, "lock": out, "fencing_token": int(out.fencing_token), "stolen": false}
		if not force_steal:
			return {"ok": false, "error_code": "LOCKED_BY_OTHER", "lock": current, "fencing_token": int(current.get("fencing_token", 0))}
		stolen = true
		stolen_from = cur_owner
		prev_tok = maxi(prev_tok, int(current.get("fencing_token", 0)))
	var next_tok := _bump_seq(clean, prev_tok)
	var lease := {
		"file": clean,
		"owner_id": owner_id,
		"owner_name": owner_name if owner_name != "" else owner_id,
		"pid": OS.get_process_id(),
		"fencing_token": next_tok,
		"acquired_at_ms": ts,
		"last_activity_ms": ts,
		"heartbeat_ms": ts,
		"idle_auto_release": idle_auto_release,
		"idle_timeout_sec": idle_timeout_sec,
		"idle_timeout_ms": _effective_idle_ms(),
		"stolen_from": stolen_from,
		"release_reason": "",
	}
	if _atomic_write_text(_lock_path(clean), JSON.stringify(lease, "  ")) != OK:
		return {"ok": false, "error_code": "IO_ERROR"}
	_remove_file_if_exists(_req_path(clean))
	var out_lease := lease.duplicate(true)
	out_lease["idle_remaining_ms"] = compute_idle_remaining_ms(out_lease, ts)
	return {
		"ok": true,
		"lock": out_lease,
		"fencing_token": next_tok,
		"stolen": stolen,
		"stolen_from": stolen_from,
		"expired_previous": bool(st.get("expired", false)),
		"expired_reason": str(st.get("release_reason", "")),
	}

func touch_activity(file_name: String, owner_id: String, now_ms: int = -1) -> Dictionary:
	var clean := sanitize_file_name(file_name)
	if clean == "" or owner_id == "":
		return {"ok": false, "error_code": "INVALID_ARGS"}
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	var st := get_lock_status(clean, ts)
	if not bool(st.get("locked", false)):
		return {"ok": false, "error_code": "NOT_LOCKED", "expired": bool(st.get("expired", false)), "reason": str(st.get("release_reason", ""))}
	var lock: Dictionary = st.lock
	if str(lock.get("owner_id", "")) != owner_id:
		return {"ok": false, "error_code": "LEASE_STOLEN", "lock": lock}
	lock["last_activity_ms"] = ts
	lock["heartbeat_ms"] = ts
	lock.erase("idle_remaining_ms")
	if _atomic_write_text(_lock_path(clean), JSON.stringify(lock, "  ")) != OK:
		return {"ok": false, "error_code": "IO_ERROR"}
	lock["idle_remaining_ms"] = compute_idle_remaining_ms(lock, ts)
	return {"ok": true, "lock": lock}

func heartbeat(file_name: String, owner_id: String, now_ms: int = -1) -> Dictionary:
	# IMPORTANT: Only updates heartbeat_ms, NEVER last_activity_ms so idle timeout works accurately.
	var clean := sanitize_file_name(file_name)
	if clean == "" or owner_id == "":
		return {"ok": false, "error_code": "INVALID_ARGS"}
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	var st := get_lock_status(clean, ts)
	if not bool(st.get("locked", false)):
		return {
			"ok": false,
			"error_code": "IDLE_EXPIRED" if str(st.get("release_reason", "")) == "idle_timeout" else "NOT_LOCKED",
			"expired": bool(st.get("expired", false)),
			"reason": str(st.get("release_reason", "")),
			"previous_owner_id": str(st.get("previous_owner_id", "")),
		}
	var lock: Dictionary = st.lock
	if str(lock.get("owner_id", "")) != owner_id:
		return {"ok": false, "error_code": "LEASE_STOLEN", "lock": lock}
	lock["heartbeat_ms"] = ts
	lock.erase("idle_remaining_ms")
	if _atomic_write_text(_lock_path(clean), JSON.stringify(lock, "  ")) != OK:
		return {"ok": false, "error_code": "IO_ERROR"}
	lock["idle_remaining_ms"] = compute_idle_remaining_ms(lock, ts)
	return {"ok": true, "expired": false, "lock": lock}

func update_lock_idle_policy(file_name: String, owner_id: String, enabled: bool, timeout_sec: float, timeout_ms_override: int = -1, now_ms: int = -1) -> Dictionary:
	set_idle_unlock_config(enabled, timeout_sec, timeout_ms_override)
	var clean := sanitize_file_name(file_name)
	if clean == "":
		return {"ok": true, "updated_disk": false}
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	var st := get_lock_status(clean, ts)
	if not bool(st.get("locked", false)):
		return {"ok": true, "updated_disk": false}
	var lock: Dictionary = st.lock
	if str(lock.get("owner_id", "")) != owner_id:
		return {"ok": false, "error_code": "LEASE_STOLEN", "lock": lock}
	lock["idle_auto_release"] = idle_auto_release
	lock["idle_timeout_sec"] = idle_timeout_sec
	lock["idle_timeout_ms"] = _effective_idle_ms()
	lock.erase("idle_remaining_ms")
	if _atomic_write_text(_lock_path(clean), JSON.stringify(lock, "  ")) != OK:
		return {"ok": false, "error_code": "IO_ERROR"}
	lock["idle_remaining_ms"] = compute_idle_remaining_ms(lock, ts)
	return {"ok": true, "updated_disk": true, "lock": lock}

func release_lease(file_name: String, owner_id: String, reason: String = "manual") -> Dictionary:
	var clean := sanitize_file_name(file_name)
	if clean == "":
		return {"ok": false, "error_code": "INVALID_FILE"}
	var lock := _read_json_dict(_lock_path(clean))
	if lock.is_empty():
		return {"ok": true, "already_released": true, "reason": reason}
	if owner_id != "" and str(lock.get("owner_id", "")) != owner_id:
		return {"ok": false, "error_code": "NOT_OWNER", "lock": lock}
	_remove_file_if_exists(_lock_path(clean))
	return {"ok": true, "released": true, "file": clean, "reason": reason, "fencing_token": int(lock.get("fencing_token", 0))}

func request_unlock(file_name: String, requester_id: String, requester_name: String, reason: String = "", now_ms: int = -1) -> Dictionary:
	var clean := sanitize_file_name(file_name)
	if clean == "" or requester_id == "":
		return {"ok": false, "error_code": "INVALID_ARGS"}
	if not _ensure_locks_dir():
		return {"ok": false, "error_code": "IO_ERROR"}
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	var st := get_lock_status(clean, ts)
	if not bool(st.get("locked", false)):
		return {"ok": false, "error_code": "NOT_LOCKED", "expired": bool(st.get("expired", false))}
	var req := {
		"request_id": "req_%d_%d" % [ts, Time.get_ticks_usec() % 100000],
		"file": clean,
		"requester_id": requester_id,
		"requester_name": requester_name if requester_name != "" else requester_id,
		"target_owner_id": str(st.lock.get("owner_id", "")),
		"reason": reason,
		"created_at_ms": ts,
	}
	if _atomic_write_text(_req_path(clean), JSON.stringify(req, "  ")) != OK:
		return {"ok": false, "error_code": "IO_ERROR"}
	_remove_file_if_exists(_resp_path(clean))
	return {"ok": true, "request": req}

func poll_unlock_request(file_name: String, owner_id: String, now_ms: int = -1) -> Dictionary:
	var clean := sanitize_file_name(file_name)
	if clean == "":
		return {}
	var req := _read_json_dict(_req_path(clean))
	if req.is_empty():
		return {}
	if owner_id != "" and str(req.get("target_owner_id", "")) != owner_id:
		return {}
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	if ts - int(req.get("created_at_ms", 0)) > 120000:
		_remove_file_if_exists(_req_path(clean))
		return {}
	return req

func respond_unlock_request(file_name: String, request_id: String, owner_id: String, accepted: bool, reason: String = "", now_ms: int = -1) -> Dictionary:
	var clean := sanitize_file_name(file_name)
	if clean == "":
		return {"ok": false, "error_code": "INVALID_FILE"}
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	var req := _read_json_dict(_req_path(clean))
	var requester_id := str(req.get("requester_id", ""))
	if accepted:
		var rel := release_lease(clean, owner_id, "yielded_to_request")
		if not bool(rel.get("ok", false)):
			return rel
	var resp := {
		"request_id": request_id if request_id != "" else str(req.get("request_id", "")),
		"file": clean,
		"owner_id": owner_id,
		"requester_id": requester_id,
		"accepted": accepted,
		"reason": reason if reason != "" else ("saved_and_yielded" if accepted else "owner_declined"),
		"responded_at_ms": ts,
	}
	_atomic_write_text(_resp_path(clean), JSON.stringify(resp, "  "))
	_remove_file_if_exists(_req_path(clean))
	return {"ok": true, "response": resp}

func poll_unlock_response(file_name: String, requester_id: String) -> Dictionary:
	var clean := sanitize_file_name(file_name)
	if clean == "":
		return {}
	var resp := _read_json_dict(_resp_path(clean))
	if resp.is_empty():
		return {}
	if requester_id != "" and str(resp.get("requester_id", "")) != "" and str(resp.get("requester_id", "")) != requester_id:
		return {}
	_remove_file_if_exists(_resp_path(clean))
	return resp

func check_external_change(file_path: String, known_sha256: String) -> Dictionary:
	var current_sha := compute_file_sha256(file_path)
	if current_sha == "":
		return {"changed": false, "exists": false, "sha256": ""}
	return {
		"changed": known_sha256 != "" and current_sha != known_sha256,
		"exists": true,
		"sha256": current_sha,
	}

func write_conflict_copy(file_path: String, content: String, suffix: String = "conflict") -> String:
	var abs := ProjectSettings.globalize_path(file_path)
	var base := abs.get_basename()
	var ext := abs.get_extension()
	if ext == "":
		ext = "json"
	var conflict_abs := "%s.%s.%d.%s" % [base, suffix, now_unix_ms(), ext]
	if _atomic_write_text(conflict_abs, content) == OK:
		return conflict_abs
	return ""

func atomic_save(file_path: String, content: String, expected_sha256: String = "", client_save_id: String = "", fencing_token: int = -1, owner_id: String = "", now_ms: int = -1) -> Dictionary:
	var ts := now_ms if now_ms >= 0 else now_unix_ms()
	if client_save_id != "" and _save_cache.has(client_save_id):
		var cached: Dictionary = _save_cache[client_save_id]
		return {
			"ok": true,
			"deduplicated": true,
			"sha256": str(cached.get("sha256", "")),
			"saved_at_ms": int(cached.get("saved_at_ms", ts)),
			"file_path": str(cached.get("file_path", file_path)),
		}

	var clean := sanitize_file_name(file_path)
	if clean != "" and (owner_id != "" or fencing_token >= 0):
		var st := get_lock_status(clean, ts)
		if bool(st.get("locked", false)):
			var active: Dictionary = st.lock
			var cur_owner := str(active.get("owner_id", ""))
			var cur_tok := int(active.get("fencing_token", 0))
			if (owner_id != "" and cur_owner != owner_id) or (fencing_token >= 0 and fencing_token < cur_tok):
				return {
					"ok": false,
					"error_code": "LEASE_STOLEN",
					"current_lock": active,
					"sha256": compute_file_sha256(file_path),
				}
		elif fencing_token >= 0 and fencing_token < _read_seq(clean):
			return {
				"ok": false,
				"error_code": "LEASE_STOLEN",
				"current_lock": {},
				"sha256": compute_file_sha256(file_path),
			}

	var abs := ProjectSettings.globalize_path(file_path)
	if FileAccess.file_exists(abs) and expected_sha256 != "":
		var cur_sha := compute_file_sha256(abs)
		if cur_sha != "" and cur_sha != expected_sha256:
			return {
				"ok": false,
				"error_code": "SHA_CONFLICT",
				"expected_sha256": expected_sha256,
				"actual_sha256": cur_sha,
			}

	var err := _atomic_write_text(abs, content)
	if err != OK:
		return {"ok": false, "error_code": "IO_ERROR", "io_error": err}

	var next_sha := compute_sha256_bytes(content.to_utf8_buffer())
	if client_save_id != "":
		_save_cache[client_save_id] = {"sha256": next_sha, "saved_at_ms": ts, "file_path": file_path}
		_save_cache_order.append(client_save_id)
		while _save_cache_order.size() > MAX_SAVE_CACHE:
			var old_key: String = str(_save_cache_order.pop_front())
			_save_cache.erase(old_key)

	if clean != "" and owner_id != "":
		touch_activity(clean, owner_id, ts)

	return {
		"ok": true,
		"deduplicated": false,
		"sha256": next_sha,
		"saved_at_ms": ts,
		"file_path": file_path,
	}

# Atomic multi-file save bundle with backup + full rollback on partial failure
func save_atomic_bundle(file_text_map: Dictionary, owner_id: String = "", fencing_token: int = -1, expected_shas: Dictionary = {}) -> Dictionary:
	var backups := {}
	var shas_out := {}
	for fp_v in file_text_map:
		var fp := str(fp_v)
		var abs := ProjectSettings.globalize_path(fp)
		if expected_shas.has(fp) and FileAccess.file_exists(abs):
			var exp_sha := str(expected_shas[fp])
			var act_sha := compute_file_sha256(abs)
			if exp_sha != "" and act_sha != exp_sha:
				return {"ok": false, "error_code": "SHA_CONFLICT", "file_path": fp, "expected_sha256": exp_sha, "actual_sha256": act_sha}
		if FileAccess.file_exists(abs):
			backups[abs] = {"existed": true, "bytes": FileAccess.get_file_as_bytes(abs)}
		else:
			backups[abs] = {"existed": false}
	for fp_v in file_text_map:
		var fp := str(fp_v)
		var text := str(file_text_map[fp_v])
		var abs := ProjectSettings.globalize_path(fp)
		var werr := _atomic_write_text(abs, text)
		if werr != OK:
			# Rollback all previously written files
			for b_abs in backups:
				var rec: Dictionary = backups[b_abs]
				if bool(rec.get("existed", false)):
					var rf := FileAccess.open(b_abs, FileAccess.WRITE)
					if rf:
						rf.store_buffer(rec.bytes)
						rf.close()
				elif FileAccess.file_exists(b_abs):
					DirAccess.remove_absolute(b_abs)
			return {"ok": false, "error_code": "IO_ERROR", "file_path": fp, "io_error": werr, "rolled_back": true}
		shas_out[fp] = compute_sha256_bytes(text.to_utf8_buffer())
	if owner_id != "":
		for fp_v in file_text_map:
			var clean := sanitize_file_name(str(fp_v))
			if clean != "":
				touch_activity(clean, owner_id, now_unix_ms())
	return {"ok": true, "sha256_map": shas_out, "saved_count": file_text_map.size()}
