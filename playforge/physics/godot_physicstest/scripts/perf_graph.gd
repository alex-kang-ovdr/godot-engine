extends Control
## Real-time rolling performance graph matching PhysicsTests Android PerfGraphView.

const MAX_SAMPLES := 240

var engine_name := "Godot-Forge"
var engine_color := Color(0.024, 0.808, 0.961, 1.0) # Cyan default
var step_hist := PackedFloat32Array()
var phys_hist := PackedFloat32Array()
var sync_hist := PackedFloat32Array()
var last_step_ms := 0.0
var last_phys_ms := 0.0
var last_sync_ms := 0.0
var ui_scale := 1.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func configure(p_name: String, p_color: Color, p_scale: float = 1.0) -> void:
	engine_name = p_name
	engine_color = p_color
	ui_scale = maxf(0.85, p_scale)
	queue_redraw()


func clear_history() -> void:
	step_hist.clear()
	phys_hist.clear()
	sync_hist.clear()
	last_step_ms = 0.0
	last_phys_ms = 0.0
	last_sync_ms = 0.0
	queue_redraw()


func push_sample(step_ms: float, phys_ms: float, sync_ms: float) -> void:
	last_step_ms = step_ms
	last_phys_ms = phys_ms
	last_sync_ms = sync_ms
	step_hist.append(step_ms)
	phys_hist.append(phys_ms)
	sync_hist.append(sync_ms)
	if step_hist.size() > MAX_SAMPLES:
		step_hist.remove_at(0)
		phys_hist.remove_at(0)
		sync_hist.remove_at(0)
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w < 80.0 or h < 44.0:
		return

	var s := ui_scale
	var panel := Rect2(2.0 * s, 2.0 * s, w - 4.0 * s, h - 4.0 * s)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.031, 0.051, 0.094, 0.86)
	sb.border_color = Color(0.39, 0.45, 0.55, 0.7)
	sb.set_border_width_all(maxi(1, int(round(1.2 * s))))
	sb.set_corner_radius_all(int(round(8.0 * s)))
	draw_style_box(sb, panel)

	var max_val := 0.25
	var n := step_hist.size()
	for i in range(n):
		if step_hist[i] > max_val:
			max_val = step_hist[i]
		if phys_hist[i] > max_val:
			max_val = phys_hist[i]
	max_val *= 1.15

	var pad_l := 10.0 * s
	var pad_r := 56.0 * s
	var pad_t := 22.0 * s
	var pad_b := 10.0 * s
	var plot_w := maxf(10.0, w - pad_l - pad_r)
	var plot_h := maxf(10.0, h - pad_t - pad_b)

	var font := ThemeDB.fallback_font
	var fsize := maxi(10, int(round(10.5 * s)))
	var tick_fsize := maxi(9, int(round(9.5 * s)))

	# Horizontal gridlines & right-side ticks
	var grid_col := Color(0.58, 0.64, 0.72, 0.26)
	var tick_col := Color(0.63, 0.71, 0.80, 0.92)
	for frac in [0.0, 0.25, 0.5, 0.75, 1.0]:
		var y := pad_t + plot_h * (1.0 - float(frac))
		draw_line(Vector2(pad_l, y), Vector2(w - pad_r, y), grid_col, 1.0 * s)
		var val := max_val * float(frac)
		var lbl := ("%.2fms" % val) if val < 1.0 else ("%.1fms" % val)
		draw_string(font, Vector2(w - pad_r + 5.0 * s, y + 3.5 * s), lbl, HORIZONTAL_ALIGNMENT_LEFT, pad_r - 6.0 * s, tick_fsize, tick_col)

	# 16.67ms 60Hz budget line if within visible range
	if max_val >= 12.0 and 16.67 <= max_val:
		var y60 := pad_t + plot_h * (1.0 - 16.67 / max_val)
		draw_dashed_line(Vector2(pad_l, y60), Vector2(w - pad_r, y60), Color(0.95, 0.35, 0.35, 0.55), 1.2 * s, 5.0 * s)

	# Curves
	if n >= 2:
		var denom := float(maxi(1, n - 1))
		# Sync curve (subtle purple)
		var pts_sync := PackedVector2Array()
		pts_sync.resize(n)
		for i in range(n):
			var x := pad_l + (float(i) / denom) * plot_w
			var y := clampf(pad_t + plot_h - (sync_hist[i] / max_val) * plot_h, pad_t, pad_t + plot_h)
			pts_sync[i] = Vector2(x, y)
		draw_polyline(pts_sync, Color(0.75, 0.45, 1.0, 0.48), 1.3 * s, true)

		# Total Phys curve (amber, subtle if equal to step)
		var pts_phys := PackedVector2Array()
		pts_phys.resize(n)
		for i in range(n):
			var x := pad_l + (float(i) / denom) * plot_w
			var y := clampf(pad_t + plot_h - (phys_hist[i] / max_val) * plot_h, pad_t, pad_t + plot_h)
			pts_phys[i] = Vector2(x, y)
		draw_polyline(pts_phys, Color(0.98, 0.72, 0.18, 0.55), 1.5 * s, true)

		# Main Engine Step curve (bright accent)
		var pts_step := PackedVector2Array()
		pts_step.resize(n)
		for i in range(n):
			var x := pad_l + (float(i) / denom) * plot_w
			var y := clampf(pad_t + plot_h - (step_hist[i] / max_val) * plot_h, pad_t, pad_t + plot_h)
			pts_step[i] = Vector2(x, y)
		draw_polyline(pts_step, engine_color, 2.2 * s, true)

	# Top header & inline legend
	var hdr := "Step Graph (max %.2fms · %df)" % [max_val, n]
	draw_string(font, Vector2(pad_l, 15.5 * s), hdr, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.82, 0.88, 0.94))
	var lx := pad_l + font.get_string_size(hdr, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x + 12.0 * s

	var seg1 := "[%s %.2fms]" % [engine_name, last_step_ms]
	draw_string(font, Vector2(lx, 15.5 * s), seg1, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, engine_color)
	lx += font.get_string_size(seg1, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x + 10.0 * s

	if lx < w - pad_r - 90.0 * s:
		var seg2 := "[Total %.2fms]" % last_phys_ms
		draw_string(font, Vector2(lx, 15.5 * s), seg2, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.98, 0.75, 0.25))
		lx += font.get_string_size(seg2, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x + 10.0 * s

	if lx < w - pad_r - 80.0 * s:
		var seg3 := "[Sync %.2fms]" % last_sync_ms
		draw_string(font, Vector2(lx, 15.5 * s), seg3, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Color(0.78, 0.52, 1.0))
