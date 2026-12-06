extends Control
## Full-viewport touch & desktop overlay matching PhysicsTests Android TouchOverlayView:
## - Bottom-left virtual FLY thumbstick + Up(▲E) / Down(▼Q) buttons
## - Bottom-right virtual LOOK thumbstick (yaw/pitch with deadzone + quadratic curve)
## - Single-finger drag (or LMB drag): camera look rotation
## - Two-finger pinch (or wheel): camera dolly zoom
## - Long-press 220ms hold -> release (or RMB hold -> release): 10% -> 100% (2.0s MAX) charge blast ring

signal camera_look(dx: float, dy: float)
signal camera_fly(fwd: float, right: float, up: float, dt: float)
signal camera_zoom(delta: float)
signal blast_detonate(screen_pos: Vector2, charge: float)

const CHARGE_MIN := 0.10
const CHARGE_MAX_MS := 2000.0
const LONG_PRESS_START_MS := 220
const LOOK_STICK_YAW_PX_PER_SEC := 500.0
const LOOK_STICK_PITCH_PX_PER_SEC := 365.0
const LOOK_STICK_DEADZONE := 0.06

var ui_scale := 1.0
var bottom_graph_height := 116.0
var show_virtual_controls := true

# Virtual control geometry
var stick_center := Vector2.ZERO
var stick_outer_r := 48.0
var stick_inner_r := 19.0
var btn_up_center := Vector2.ZERO
var btn_dn_center := Vector2.ZERO
var btn_r := 21.0
var look_stick_center := Vector2.ZERO

# Pointer IDs (-1 = none, -2 = mouse LMB)
var stick_pid := -1
var stick_fwd := 0.0
var stick_right := 0.0
var up_pid := -1
var dn_pid := -1

var look_stick_pid := -1
var look_stick_x := 0.0
var look_stick_y := 0.0

var look_pid := -1
var look_last := Vector2.ZERO
var look_moved := 0.0
var look_down_ms := 0

var pinch_pid := -1
var pinch_last_pos := Vector2.ZERO
var last_pinch_dist := 0.0

# Charge blast state (long-press touch OR RMB hold)
var charging := false
var charge_from_rmb := false
var charge_start_ms := 0
var charge_pos := Vector2.ZERO

# Active touch positions for pinch
var touch_positions: Dictionary = {}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS
	resized.connect(_recompute_layout)
	_recompute_layout()


func set_layout_params(p_scale: float, p_graph_h: float, p_show_controls: bool = true) -> void:
	ui_scale = maxf(0.85, p_scale)
	bottom_graph_height = p_graph_h
	show_virtual_controls = p_show_controls
	_recompute_layout()
	queue_redraw()


func _recompute_layout() -> void:
	var w := size.x
	var h := size.y
	if w <= 1.0 or h <= 1.0:
		return
	var s := ui_scale
	stick_outer_r = 46.0 * s
	stick_inner_r = 18.0 * s
	btn_r = 20.0 * s

	var bottom_margin := (bottom_graph_height + 64.0 * s) if bottom_graph_height > 0.0 else (76.0 * s)
	var base_y := maxf(160.0 * s, h - bottom_margin)
	stick_center = Vector2(68.0 * s, base_y)
	look_stick_center = Vector2(maxf(stick_center.x + stick_outer_r * 3.8, w - 68.0 * s), base_y)
	btn_up_center = Vector2(stick_center.x + stick_outer_r + 32.0 * s, base_y - 24.0 * s)
	btn_dn_center = Vector2(btn_up_center.x, base_y + 24.0 * s)


func _shape_look_axis(v: float) -> float:
	var mag := absf(v)
	if mag <= LOOK_STICK_DEADZONE:
		return 0.0
	var norm := (mag - LOOK_STICK_DEADZONE) / (1.0 - LOOK_STICK_DEADZONE)
	var curved := 0.40 * norm + 0.60 * norm * norm
	return curved if v >= 0.0 else -curved


func _compute_charge(hold_ms: int) -> float:
	var raw := clampf(float(hold_ms) / CHARGE_MAX_MS, 0.0, 1.0)
	return CHARGE_MIN + (1.0 - CHARGE_MIN) * raw


func _process(delta: float) -> void:
	var dt := minf(delta, 0.05)
	var now_ms := Time.get_ticks_msec()

	# Long-press auto-start charge blast on touch
	if look_pid >= 0 and pinch_pid == -1 and not charging and look_moved < 18.0 * ui_scale:
		if (now_ms - look_down_ms) >= LONG_PRESS_START_MS:
			charging = true
			charge_from_rmb = false
			charge_start_ms = now_ms
			charge_pos = look_last
			queue_redraw()

	# Virtual FLY stick + ▲E/▼Q + Desktop WASD/QE
	var fwd := stick_fwd
	var right := stick_right
	var up := (1.0 if up_pid != -1 else 0.0) - (1.0 if dn_pid != -1 else 0.0)
	if Input.is_key_pressed(KEY_W): fwd += 1.0
	if Input.is_key_pressed(KEY_S): fwd -= 1.0
	if Input.is_key_pressed(KEY_D): right += 1.0
	if Input.is_key_pressed(KEY_A): right -= 1.0
	if Input.is_key_pressed(KEY_E): up += 1.0
	if Input.is_key_pressed(KEY_Q): up -= 1.0
	if absf(fwd) > 0.02 or absf(right) > 0.02 or absf(up) > 0.02:
		camera_fly.emit(clampf(fwd, -1.0, 1.0), clampf(right, -1.0, 1.0), clampf(up, -1.0, 1.0), dt)

	# Virtual LOOK stick
	var yaw_ax := _shape_look_axis(look_stick_x)
	var pitch_ax := _shape_look_axis(look_stick_y)
	if yaw_ax != 0.0 or pitch_ax != 0.0:
		camera_look.emit(
			yaw_ax * LOOK_STICK_YAW_PX_PER_SEC * dt,
			pitch_ax * LOOK_STICK_PITCH_PX_PER_SEC * dt
		)

	if charging:
		queue_redraw()


func _update_stick(pos: Vector2) -> void:
	var d := pos - stick_center
	var dist := d.length()
	if dist > stick_outer_r and dist > 0.0001:
		d = d * (stick_outer_r / dist)
	stick_right = d.x / stick_outer_r
	stick_fwd = -d.y / stick_outer_r


func _update_look_stick(pos: Vector2) -> void:
	var d := pos - look_stick_center
	var dist := d.length()
	if dist > stick_outer_r and dist > 0.0001:
		d = d * (stick_outer_r / dist)
	look_stick_x = d.x / stick_outer_r
	look_stick_y = d.y / stick_outer_r


func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		_handle_touch(event)
	elif event is InputEventScreenDrag:
		_handle_drag(event)
	elif event is InputEventMouseButton:
		_handle_mouse_button(event)
	elif event is InputEventMouseMotion:
		_handle_mouse_motion(event)


func _handle_touch(ev: InputEventScreenTouch) -> void:
	var pid: int = ev.index
	var p: Vector2 = ev.position
	if ev.pressed:
		touch_positions[pid] = p
		if show_virtual_controls:
			if stick_pid == -1 and p.distance_to(stick_center) <= stick_outer_r * 1.35:
				stick_pid = pid
				_update_stick(p)
				queue_redraw()
				accept_event()
				return
			if look_stick_pid == -1 and p.distance_to(look_stick_center) <= stick_outer_r * 1.35:
				look_stick_pid = pid
				_update_look_stick(p)
				queue_redraw()
				accept_event()
				return
			if up_pid == -1 and p.distance_to(btn_up_center) <= btn_r * 1.35:
				up_pid = pid
				queue_redraw()
				accept_event()
				return
			if dn_pid == -1 and p.distance_to(btn_dn_center) <= btn_r * 1.35:
				dn_pid = pid
				queue_redraw()
				accept_event()
				return
		if look_pid == -1:
			look_pid = pid
			look_last = p
			look_moved = 0.0
			look_down_ms = Time.get_ticks_msec()
			charging = false
		elif pinch_pid == -1:
			pinch_pid = pid
			pinch_last_pos = p
			charging = false
			if touch_positions.has(look_pid):
				last_pinch_dist = (touch_positions[look_pid] as Vector2).distance_to(p)
			queue_redraw()
		accept_event()
	else:
		touch_positions.erase(pid)
		if pid == stick_pid:
			stick_pid = -1; stick_fwd = 0.0; stick_right = 0.0
			queue_redraw()
		elif pid == look_stick_pid:
			look_stick_pid = -1; look_stick_x = 0.0; look_stick_y = 0.0
			queue_redraw()
		elif pid == up_pid:
			up_pid = -1; queue_redraw()
		elif pid == dn_pid:
			dn_pid = -1; queue_redraw()
		elif pid == look_pid:
			if charging and not charge_from_rmb:
				var hold_ms := maxi(0, Time.get_ticks_msec() - charge_start_ms)
				blast_detonate.emit(charge_pos, _compute_charge(hold_ms))
			charging = false
			look_pid = -1
			queue_redraw()
		elif pid == pinch_pid:
			pinch_pid = -1
			last_pinch_dist = 0.0
		accept_event()


func _handle_drag(ev: InputEventScreenDrag) -> void:
	var pid: int = ev.index
	var p: Vector2 = ev.position
	touch_positions[pid] = p
	if pid == stick_pid:
		_update_stick(p)
		queue_redraw()
	elif pid == look_stick_pid:
		_update_look_stick(p)
		queue_redraw()
	elif pid == look_pid and pinch_pid == -1:
		var delta := p - look_last
		look_moved += delta.length()
		look_last = p
		if charging:
			charge_pos = p
			queue_redraw()
		elif look_moved >= 10.0 * ui_scale:
			camera_look.emit(delta.x, delta.y)
	if look_pid != -1 and pinch_pid != -1 and touch_positions.has(look_pid) and touch_positions.has(pinch_pid):
		var cur_dist := (touch_positions[look_pid] as Vector2).distance_to(touch_positions[pinch_pid] as Vector2)
		if last_pinch_dist > 1.0:
			var zdelta := (cur_dist - last_pinch_dist) / (36.0 * ui_scale)
			camera_zoom.emit(zdelta)
		last_pinch_dist = cur_dist
	accept_event()


func _handle_mouse_button(ev: InputEventMouseButton) -> void:
	if ev.device == InputEvent.DEVICE_ID_EMULATION:
		return
	var p: Vector2 = ev.position
	if ev.button_index == MOUSE_BUTTON_LEFT:
		if ev.pressed:
			if show_virtual_controls:
				if stick_pid == -1 and p.distance_to(stick_center) <= stick_outer_r * 1.25:
					stick_pid = -2; _update_stick(p); queue_redraw(); accept_event(); return
				if look_stick_pid == -1 and p.distance_to(look_stick_center) <= stick_outer_r * 1.25:
					look_stick_pid = -2; _update_look_stick(p); queue_redraw(); accept_event(); return
				if up_pid == -1 and p.distance_to(btn_up_center) <= btn_r * 1.25:
					up_pid = -2; queue_redraw(); accept_event(); return
				if dn_pid == -1 and p.distance_to(btn_dn_center) <= btn_r * 1.25:
					dn_pid = -2; queue_redraw(); accept_event(); return
			look_pid = -2
			look_last = p
			look_moved = 0.0
		else:
			if stick_pid == -2:
				stick_pid = -1; stick_fwd = 0.0; stick_right = 0.0; queue_redraw()
			elif look_stick_pid == -2:
				look_stick_pid = -1; look_stick_x = 0.0; look_stick_y = 0.0; queue_redraw()
			elif up_pid == -2:
				up_pid = -1; queue_redraw()
			elif dn_pid == -2:
				dn_pid = -1; queue_redraw()
			elif look_pid == -2:
				look_pid = -1
		accept_event()
	elif ev.button_index == MOUSE_BUTTON_RIGHT:
		if ev.pressed:
			charging = true
			charge_from_rmb = true
			charge_start_ms = Time.get_ticks_msec()
			charge_pos = p
			queue_redraw()
		else:
			if charging and charge_from_rmb:
				var hold_ms := maxi(0, Time.get_ticks_msec() - charge_start_ms)
				blast_detonate.emit(charge_pos, _compute_charge(hold_ms))
			charging = false
			charge_from_rmb = false
			queue_redraw()
		accept_event()
	elif ev.button_index == MOUSE_BUTTON_WHEEL_UP and ev.pressed:
		camera_zoom.emit(1.6)
		accept_event()
	elif ev.button_index == MOUSE_BUTTON_WHEEL_DOWN and ev.pressed:
		camera_zoom.emit(-1.6)
		accept_event()


func _handle_mouse_motion(ev: InputEventMouseMotion) -> void:
	if ev.device == InputEvent.DEVICE_ID_EMULATION:
		return
	var p: Vector2 = ev.position
	if stick_pid == -2:
		_update_stick(p); queue_redraw(); accept_event()
	elif look_stick_pid == -2:
		_update_look_stick(p); queue_redraw(); accept_event()
	elif look_pid == -2:
		var d := p - look_last
		look_last = p
		camera_look.emit(d.x, d.y)
		accept_event()
	if charging and charge_from_rmb:
		charge_pos = p
		queue_redraw()


func _draw() -> void:
	var s := ui_scale
	var font := ThemeDB.fallback_font

	if show_virtual_controls:
		var bg_col := Color(0.039, 0.063, 0.118, 0.45)
		var border_col := Color(0.58, 0.64, 0.72, 0.72)
		var cyan_knob := Color(0.22, 0.74, 0.97, 0.85)
		var amber_col := Color(0.98, 0.75, 0.14, 0.86)
		var amber_tick := Color(0.99, 0.88, 0.28, 0.62)

		# 1. Bottom-left Virtual FLY Thumbstick
		draw_circle(stick_center, stick_outer_r, bg_col)
		draw_arc(stick_center, stick_outer_r, 0.0, TAU, 48, Color(0.22, 0.74, 0.97, 0.92) if stick_pid != -1 else border_col, 1.6 * s, true)
		var knob_pos := stick_center + Vector2(stick_right, -stick_fwd) * (stick_outer_r - stick_inner_r * 0.6)
		draw_circle(knob_pos, stick_inner_r, cyan_knob)
		var lbl_fsize := maxi(9, int(round(9.5 * s)))
		var fly_sz := font.get_string_size("FLY", HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_fsize)
		draw_string(font, Vector2(stick_center.x - fly_sz.x * 0.5, stick_center.y + stick_outer_r + 13.0 * s), "FLY", HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_fsize, Color.WHITE)

		# 2. ▲E / ▼Q Elevation Buttons
		var btn_fsize := maxi(10, int(round(11.5 * s)))
		draw_circle(btn_up_center, btn_r, Color(0.024, 0.714, 0.831, 0.78) if up_pid != -1 else Color(0.039, 0.063, 0.118, 0.52))
		draw_arc(btn_up_center, btn_r, 0.0, TAU, 36, border_col, 1.5 * s, true)
		var up_sz := font.get_string_size("▲E", HORIZONTAL_ALIGNMENT_LEFT, -1, btn_fsize)
		draw_string(font, Vector2(btn_up_center.x - up_sz.x * 0.5, btn_up_center.y + 4.0 * s), "▲E", HORIZONTAL_ALIGNMENT_LEFT, -1, btn_fsize, Color.WHITE)

		draw_circle(btn_dn_center, btn_r, Color(0.024, 0.714, 0.831, 0.78) if dn_pid != -1 else Color(0.039, 0.063, 0.118, 0.52))
		draw_arc(btn_dn_center, btn_r, 0.0, TAU, 36, border_col, 1.5 * s, true)
		var dn_sz := font.get_string_size("▼Q", HORIZONTAL_ALIGNMENT_LEFT, -1, btn_fsize)
		draw_string(font, Vector2(btn_dn_center.x - dn_sz.x * 0.5, btn_dn_center.y + 4.0 * s), "▼Q", HORIZONTAL_ALIGNMENT_LEFT, -1, btn_fsize, Color.WHITE)

		# 3. Bottom-right Virtual LOOK Thumbstick
		draw_circle(look_stick_center, stick_outer_r, bg_col)
		draw_arc(look_stick_center, stick_outer_r, 0.0, TAU, 48, amber_col if look_stick_pid != -1 else border_col, 1.6 * s, true)
		var tin := stick_outer_r - 9.0 * s
		var tout := stick_outer_r - 3.5 * s
		draw_line(look_stick_center + Vector2(0, -tout), look_stick_center + Vector2(0, -tin), amber_tick, 1.4 * s, true)
		draw_line(look_stick_center + Vector2(0, tin), look_stick_center + Vector2(0, tout), amber_tick, 1.4 * s, true)
		draw_line(look_stick_center + Vector2(-tout, 0), look_stick_center + Vector2(-tin, 0), amber_tick, 1.4 * s, true)
		draw_line(look_stick_center + Vector2(tin, 0), look_stick_center + Vector2(tout, 0), amber_tick, 1.4 * s, true)
		var lknob := look_stick_center + Vector2(look_stick_x, look_stick_y) * (stick_outer_r - stick_inner_r * 0.6)
		draw_circle(lknob, stick_inner_r, amber_col)
		var lk_sz := font.get_string_size("LOOK", HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_fsize)
		draw_string(font, Vector2(look_stick_center.x - lk_sz.x * 0.5, look_stick_center.y + stick_outer_r + 13.0 * s), "LOOK", HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_fsize, Color.WHITE)

	# 4. Long-Press / RMB Hold 10% -> 100% Charge Blast Circular Ring
	if charging:
		var hold_ms := maxi(0, Time.get_ticks_msec() - charge_start_ms)
		var charge := _compute_charge(hold_ms)
		var pct := int(round(charge * 100.0))
		var is_full := charge >= 0.999
		var col := Color(0.937, 0.267, 0.267) if is_full else (
			Color(0.976, 0.451, 0.086) if charge > 0.55 else (
			Color(0.961, 0.620, 0.043) if charge > 0.25 else Color(0.220, 0.741, 0.973)))

		var r := (36.0 if is_full else 32.0) * s
		draw_arc(charge_pos, r, 0.0, TAU, 48, Color(0.039, 0.063, 0.118, 0.75), 7.0 * s, true)
		draw_arc(charge_pos, r, -PI * 0.5, -PI * 0.5 + charge * TAU, 48, col, 6.0 * s, true)

		var lbl := ("MAX 100%% (%.1fs)" % (float(hold_ms) * 0.001)) if is_full else ("BLAST %d%% (%.1fs)" % [pct, float(hold_ms) * 0.001])
		var pfsize := maxi(11, int(round(12.0 * s)))
		var tsz := font.get_string_size(lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, pfsize)
		var tw := tsz.x + 18.0 * s
		var th := 22.0 * s
		var px0 := clampf(charge_pos.x - tw * 0.5, 8.0 * s, maxf(8.0 * s, size.x - tw - 8.0 * s))
		var py0 := maxf(8.0 * s, charge_pos.y - r - 30.0 * s)
		var pill := StyleBoxFlat.new()
		pill.bg_color = Color(0.039, 0.063, 0.118, 0.90)
		pill.border_color = col
		pill.set_border_width_all(1)
		pill.set_corner_radius_all(int(round(6.0 * s)))
		draw_style_box(pill, Rect2(px0, py0, tw, th))
		draw_string(font, Vector2(px0 + 9.0 * s, py0 + 15.5 * s), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, pfsize, col)
