@tool
class_name KpsCompare
extends Control

## 1:1 camera-matched comparison of the official KawaiiPhysics sample (UE 5.6 capture) and its Godot
## reconstruction. Works identically in the Godot editor (tool script: pick example/frame/mode in the
## inspector or the side panel) and at runtime (F5/F6). Keys at runtime:
##   Left/Right example   Up/Down frame   1..6 mode   [ ] opacity / wipe   R replay

const KpsWorldScript := preload("res://scripts/kps_world.gd")
const OVERLAY_SHADER := preload("res://scripts/kps_overlay.gdshader")
const MODES := ["Godot", "UE (원본)", "Overlay", "Difference", "Wipe", "Edges"]

@export var example_id: String = "1-2":
	set(v):
		example_id = v
		_queue_refresh()
@export_enum("60", "120") var capture_frame: String = "60":
	set(v):
		capture_frame = v
		_queue_refresh()
@export_range(0, 5) var mode: int = 2:
	set(v):
		mode = clampi(v, 0, MODES.size() - 1)
		_apply_shader_params()
@export_range(0.0, 1.0, 0.01) var opacity: float = 0.5:
	set(v):
		opacity = v
		_apply_shader_params()
@export_range(0.0, 1.0, 0.005) var wipe: float = 0.5:
	set(v):
		wipe = v
		_apply_shader_params()
@export var live_in_editor: bool = true
@export var show_panel: bool = true

var world: KpsWorld
var viewport: SubViewport
var view: TextureRect
var panel: PanelContainer
var last_metrics: Dictionary = {}

var _mat: ShaderMaterial
var _ue_tex: ImageTexture
var _refresh_queued := false
var _ui := {}
var _ready_done := false


func _ready() -> void:
	if Engine.is_editor_hint() and not live_in_editor:
		return
	_build_ui()
	_ready_done = true
	_queue_refresh()


func _build_ui() -> void:
	for c in get_children():
		c.free()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(row)
	viewport = SubViewport.new()
	viewport.size = Vector2i(1600, 900)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_4X
	add_child(viewport)
	world = KpsWorldScript.new()
	world.name = "KpsWorld"
	viewport.add_child(world)
	world.build(true)
	view = TextureRect.new()
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	view.texture = viewport.get_texture()
	_mat = ShaderMaterial.new()
	_mat.shader = OVERLAY_SHADER
	_mat.set_shader_parameter("godot_tex", viewport.get_texture())
	view.material = _mat
	row.add_child(view)
	panel = PanelContainer.new()
	panel.custom_minimum_size = Vector2(340, 0)
	panel.visible = show_panel
	row.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	var title := Label.new()
	title.text = "KawaiiPhysics 공식 데모 1:1 비교\nUE 5.6 (v1.21.0) ↔ Godot 재구성"
	box.add_child(title)
	var ex := OptionButton.new()
	for id in world.example_ids():
		var info := world.example_info(id)
		ex.add_item("%s  %s" % [id, str(info.get("title", "")).substr(0, 34)])
		ex.set_item_metadata(ex.item_count - 1, id)
	ex.item_selected.connect(func(i): example_id = str(ex.get_item_metadata(i)))
	box.add_child(ex)
	_ui.example = ex
	var fr := OptionButton.new()
	for f in world.capture_frames():
		fr.add_item("frame %d  (t=%.3fs, %d steps)" % [int(f.frame), float(f.time), int(f.sim_steps)])
		fr.set_item_metadata(fr.item_count - 1, str(int(f.frame)))
	fr.item_selected.connect(func(i): capture_frame = str(fr.get_item_metadata(i)))
	box.add_child(fr)
	_ui.frame = fr
	var md := OptionButton.new()
	for m in MODES:
		md.add_item(m)
	md.item_selected.connect(func(i): mode = i; _sync_ui())
	box.add_child(md)
	_ui.mode = md
	box.add_child(_label("Overlay opacity (UE)"))
	var op := HSlider.new()
	op.min_value = 0.0
	op.max_value = 1.0
	op.step = 0.01
	op.value_changed.connect(func(v): opacity = v)
	box.add_child(op)
	_ui.opacity = op
	box.add_child(_label("Wipe position"))
	var wp := HSlider.new()
	wp.min_value = 0.0
	wp.max_value = 1.0
	wp.step = 0.005
	wp.value_changed.connect(func(v): wipe = v)
	box.add_child(wp)
	_ui.wipe = wp
	var replay := Button.new()
	replay.text = "Replay simulation (R)"
	replay.pressed.connect(refresh)
	box.add_child(replay)
	var metric := Button.new()
	metric.text = "Compute image metrics"
	metric.pressed.connect(func(): compute_metrics(); _sync_ui())
	box.add_child(metric)
	var stats := Label.new()
	stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stats.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(stats)
	_ui.stats = stats
	box.add_child(_label("←/→ 예제  ↑/↓ 프레임  1-6 모드  [ ] 투명도/와이프  R 재시뮬"))
	_sync_ui()


func _label(t: String) -> Label:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _queue_refresh() -> void:
	if not _ready_done or _refresh_queued:
		return
	_refresh_queued = true
	call_deferred("refresh")


## Rebuild the active example, replay the deterministic simulation to the capture frame, load the UE shot.
func refresh() -> void:
	_refresh_queued = false
	if world == null:
		return
	var cam: Camera3D = world.cameras.get(example_id)
	if cam == null:
		return
	cam.current = true
	world.activate_example(example_id, true)
	world.simulate_to(world.sim_steps_for_frame(int(capture_frame)))
	_load_ue_reference()
	last_metrics = {}
	_apply_shader_params()
	_sync_ui()


func ue_reference_path(id: String = "", frame: int = -1) -> String:
	var f := int(capture_frame) if frame < 0 else frame
	return KpsWorld.EXPORT_DIR + "/ref/%s_f%03d.png" % [example_id if id == "" else id, f]


func _load_ue_reference() -> void:
	var img := Image.load_from_file(ProjectSettings.globalize_path(ue_reference_path()))
	if img == null or img.is_empty():
		img = Image.create(16, 9, false, Image.FORMAT_RGB8)
		img.fill(Color(0.4, 0.0, 0.4))
	_ue_tex = ImageTexture.create_from_image(img)
	if _mat != null:
		_mat.set_shader_parameter("ue_tex", _ue_tex)


func _apply_shader_params() -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter("mode", mode)
	_mat.set_shader_parameter("opacity", opacity)
	_mat.set_shader_parameter("wipe", wipe)


## Mean absolute RGB difference and edge agreement between the Godot render and the UE shot (400x225).
func compute_metrics() -> Dictionary:
	if viewport == null or _ue_tex == null:
		return {}
	var g: Image = viewport.get_texture().get_image()
	var u: Image = _ue_tex.get_image()
	if g == null or u == null:
		return {}
	g = g.duplicate()
	u = u.duplicate()
	g.convert(Image.FORMAT_RGB8)
	u.convert(Image.FORMAT_RGB8)
	g.resize(400, 225, Image.INTERPOLATE_BILINEAR)
	u.resize(400, 225, Image.INTERPOLATE_BILINEAR)
	var total := 0.0
	var big := 0
	for y in 225:
		for x in 400:
			var a: Color = g.get_pixel(x, y)
			var b: Color = u.get_pixel(x, y)
			var d := (absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)) / 3.0
			total += d
			if d > 0.25:
				big += 1
	last_metrics = {"mae": total / 90000.0, "large_diff_ratio": float(big) / 90000.0}
	return last_metrics


func _sync_ui() -> void:
	if _ui.is_empty():
		return
	var ids := world.example_ids()
	var idx := ids.find(example_id)
	if idx >= 0:
		_ui.example.select(idx)
	_ui.frame.select(0 if capture_frame == "60" else 1)
	_ui.mode.select(mode)
	_ui.opacity.set_value_no_signal(opacity)
	_ui.wipe.set_value_no_signal(wipe)
	var info := world.example_info(example_id)
	var lines := PackedStringArray()
	lines.append("%s  %s" % [example_id, str(info.get("title", ""))])
	lines.append("characters %d · KP nodes %d" % [int(info.get("character_count", 0)), int(info.get("modifier_count", 0))])
	var chains := 0
	for rt in world.active_runtimes():
		chains += int(rt.chains)
	lines.append("active (incl. neighbours) %d · chains %d · step %d" % [world.active_runtimes().size(), chains, world.step_index])
	if not last_metrics.is_empty():
		lines.append("MAE %.4f · large-diff %.2f%%" % [float(last_metrics.mae), float(last_metrics.large_diff_ratio) * 100.0])
	var notes: Array = info.get("notes", [])
	if not notes.is_empty():
		lines.append("\n재현 제한 / Not reproduced:")
		for n in notes:
			lines.append(" · " + str(n))
	_ui.stats.text = "\n".join(lines)


func _unhandled_key_input(event: InputEvent) -> void:
	if Engine.is_editor_hint() or not (event is InputEventKey) or not event.pressed:
		return
	var ids := world.example_ids()
	var idx := ids.find(example_id)
	match event.keycode:
		KEY_RIGHT:
			example_id = ids[(idx + 1) % ids.size()]
		KEY_LEFT:
			example_id = ids[(idx - 1 + ids.size()) % ids.size()]
		KEY_UP, KEY_DOWN:
			capture_frame = "120" if capture_frame == "60" else "60"
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6:
			mode = int(event.keycode - KEY_1)
		KEY_BRACKETLEFT:
			if mode == 4:
				wipe = clampf(wipe - 0.05, 0.0, 1.0)
			else:
				opacity = clampf(opacity - 0.1, 0.0, 1.0)
		KEY_BRACKETRIGHT:
			if mode == 4:
				wipe = clampf(wipe + 0.05, 0.0, 1.0)
			else:
				opacity = clampf(opacity + 0.1, 0.0, 1.0)
		KEY_R:
			refresh()
		_:
			return
	_sync_ui()
	get_viewport().set_input_as_handled()
