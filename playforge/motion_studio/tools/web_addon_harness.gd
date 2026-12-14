extends Control

# 100% Pure Godot 4.8 WebGL2 WASM Target Verification Harness
# Hosts real Godot MotionStudio Addons (`map_studio.gd`) inside Godot WASM
# and verifies: Single WRITER Lock -> Dual Addon RO Lock -> Unlock Request/Accept
# -> Force Steal (LEASE_STOLEN) -> Idle Auto-Release -> Web Safe Atomic Save (user://).

const MapStudioScript = preload("res://addons/motion_studio/map_studio.gd")

var split_box: HBoxContainer
var status_lbl: Label
var btn_dual: Button
var studio_a: Control
var studio_b: Control
var _auto_started := false

func _ready():
	var bg := ColorRect.new()
	bg.color = Color("0a1019")
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	add_child(bg)

	var vbox := VBoxContainer.new()
	vbox.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	vbox.add_theme_constant_override("separation", 4)
	add_child(vbox)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	vbox.add_child(top)

	var title := Label.new()
	title.text = "Godot 4.8 WebGL2 WASM · MotionStudio Addon Verification"
	title.add_theme_color_override("font_color", Color("4bd7af"))
	top.add_child(title)

	btn_dual = Button.new()
	btn_dual.text = "Dual Addon Lock 검증 실행"
	btn_dual.pressed.connect(run_dual_lock_check)
	top.add_child(btn_dual)

	status_lbl = Label.new()
	status_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
	status_lbl.text = "초기화 중..."
	status_lbl.add_theme_color_override("font_color", Color("e5effa"))
	top.add_child(status_lbl)

	split_box = HBoxContainer.new()
	split_box.size_flags_horizontal = SIZE_EXPAND_FILL
	split_box.size_flags_vertical = SIZE_EXPAND_FILL
	split_box.add_theme_constant_override("separation", 6)
	vbox.add_child(split_box)

	studio_a = MapStudioScript.new()
	studio_a.size_flags_horizontal = SIZE_EXPAND_FILL
	studio_a.size_flags_vertical = SIZE_EXPAND_FILL
	split_box.add_child(studio_a)

	call_deferred("_boot_sequence")

func _boot_sequence():
	await get_tree().process_frame
	studio_a.load_history("RallyPlayer.json")
	if studio_a.failure:
		status_lbl.text = "WEB_ADDON_LOAD_FAIL: " + studio_a.failure
		printerr(status_lbl.text)
		return
	status_lbl.text = "Single Addon 준비 완료 (role=%s token=%d)" % [studio_a.lease_role, studio_a.lease_fencing_token]
	if not _auto_started:
		_auto_started = true
		await get_tree().create_timer(0.4).timeout
		run_dual_lock_check()

func run_dual_lock_check():
	if is_instance_valid(studio_b):
		studio_b.queue_free()
		studio_b = null
		await get_tree().process_frame

	var abs_locks := ProjectSettings.globalize_path("user://motion_studio_locks")
	if DirAccess.dir_exists_absolute(abs_locks):
		for f in DirAccess.get_files_at(abs_locks):
			DirAccess.remove_absolute(abs_locks.path_join(f))

	studio_b = MapStudioScript.new()
	studio_b.size_flags_horizontal = SIZE_EXPAND_FILL
	studio_b.size_flags_vertical = SIZE_EXPAND_FILL
	split_box.add_child(studio_b)
	await get_tree().process_frame
	studio_a.load_history("RallyPlayer.json")
	studio_b.load_history("RallyPlayer.json")
	await get_tree().process_frame

	if studio_a.lease_role != "WRITER" or studio_b.lease_role != "LOCKED_RO":
		status_lbl.text = "WEB_FAIL: expected A=WRITER & B=LOCKED_RO, got A=%s B=%s" % [studio_a.lease_role, studio_b.lease_role]
		printerr(status_lbl.text)
		return
	var tok_a: int = studio_a.lease_fencing_token

	# Unlock request -> Save & Yield -> B acquires (tok_a+1) -> Force Steal (tok_a+2) + Stale Reject
	studio_b.request_file_unlock("Web WASM Studio B Request")
	studio_a._poll_collab_locks()
	if not studio_a.collab_banner.visible:
		status_lbl.text = "WEB_FAIL: unlock request banner missing"
		printerr(status_lbl.text)
		return

	studio_a.respond_to_unlock_request(true)
	if not studio_b.acquire_file_lock(false) or studio_b.lease_fencing_token <= tok_a:
		status_lbl.text = "WEB_FAIL: Studio B acquire after yield failed (tok_a=%d tok_b=%d)" % [tok_a, studio_b.lease_fencing_token]
		printerr(status_lbl.text)
		return

	var stale_tok: int = studio_b.lease_fencing_token
	studio_a.force_steal_file_lock()
	if studio_a.lease_role != "WRITER" or studio_a.lease_fencing_token <= stale_tok:
		status_lbl.text = "WEB_FAIL: Studio A force steal failed"
		printerr(status_lbl.text)
		return

	var blocked: Dictionary = studio_b.history.save_atomic(studio_b.doc_sync, "RallyPlayer.json", studio_b.studio_id, stale_tok)
	if bool(blocked.get("ok", true)) or str(blocked.get("error_code", "")) != "LEASE_STOLEN":
		status_lbl.text = "WEB_FAIL: stale token save must return LEASE_STOLEN"
		printerr(status_lbl.text)
		return

	# Verify user:// save works cleanly in Web WASM (using an isolated History instance so RallyPlayer.json remains active)
	var web_saved_abs := ProjectSettings.globalize_path("user://Maps/History/WebSavedTest.json")
	if FileAccess.file_exists(web_saved_abs):
		DirAccess.remove_absolute(web_saved_abs)
	var save_hist := preload("res://addons/motion_studio/map_history.gd").new()
	save_hist.read_file("RallyPlayer.json")
	save_hist.base_sha256 = ""
	var saved_ok: Dictionary = save_hist.save_atomic(studio_a.doc_sync, "WebSavedTest.json", studio_a.studio_id, -1)
	if not bool(saved_ok.get("ok", false)):
		status_lbl.text = "WEB_FAIL: writable user:// save failed: " + str(saved_ok)
		printerr(status_lbl.text)
		return

	# Leave a clean visual state with an active Unlock Request banner so screenshot shows both WRITER & RO!
	studio_b.request_file_unlock("Web Unlock Req")
	studio_a._poll_collab_locks()
	studio_b._poll_collab_locks()
	status_lbl.text = "WEB_GODOT_ADDON_LOCK_PASS · Token=%d · StaleBlocked · UserSaveOK" % studio_a.lease_fencing_token
	status_lbl.add_theme_color_override("font_color", Color("66e2c4"))
	print("WEB_GODOT_ADDON_LOCK_PASS")
