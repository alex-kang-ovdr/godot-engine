extends Node3D
## Standalone Runtime Demo — proves PlayForge Motion Runtime runs completely
## independently without loading Motion Studio's editor plugin or tooltime UI.

const MotionRuntime = preload("res://addons/playforge_motion/runtime/motion_runtime.gd")
const DEFAULT_DOC := "res://addons/playforge_motion/resources/default_document.json"

var runtime_scene_root: Node3D = null
var _hud: Label = null
var _speed: float = 1.8
var _layer_on: bool = false


func _ready() -> void:
	var doc = JSON.parse_string(FileAccess.get_file_as_string(DEFAULT_DOC))
	var built := MotionRuntime.build_runtime_scene(doc, {"speed": _speed})
	if not built.get("ok", false):
		push_error("Failed to build standalone runtime scene: " + str(built))
		return
	runtime_scene_root = built.scene
	add_child(runtime_scene_root)

	var canvas := CanvasLayer.new()
	add_child(canvas)
	var panel := PanelContainer.new()
	panel.position = Vector2(16, 16)
	canvas.add_child(panel)
	var box := VBoxContainer.new()
	panel.add_child(box)
	var title := Label.new()
	title.text = "PLAYFORGE ANIMATION RUNTIME · STANDALONE (NO TOOLTIME)"
	box.add_child(title)
	_hud = Label.new()
	box.add_child(_hud)
	var btns := HBoxContainer.new()
	box.add_child(btns)
	for pair in [["Idle (0.0)", 0.0], ["Walk (1.8)", 1.8], ["Run (4.5)", 4.5]]:
		var b := Button.new()
		b.text = str(pair[0])
		var spd: float = float(pair[1])
		b.pressed.connect(func():
			_speed = spd
			runtime_scene_root.set("speed", _speed))
		btns.add_child(b)
	var slot_btn := Button.new()
	slot_btn.text = "Toggle Upper Layer"
	slot_btn.pressed.connect(func():
		_layer_on = not _layer_on
		runtime_scene_root.set("upper_layer_active", _layer_on))
	btns.add_child(slot_btn)


func _process(_delta: float) -> void:
	if runtime_scene_root == null or _hud == null:
		return
	var rt = runtime_scene_root.get("runtime")
	if rt == null or not rt.is_compiled():
		return
	var s: Dictionary = rt.get_last_step()
	var ev_ids: Array = s.get("events", {}).get("active_ids", [])
	var pd: Dictionary = s.get("physics_drive", {})
	_hud.text = "State: %s (from: %s) | Inertial: %s (%.0f%%) | Clips: %d | Slot: %s (%.2f)\nEvents[%df]: %s | PD Angle: %.2f° Torque: %.2f N·m | Rewind: %df" % [
		str(s.get("state", "")),
		str(s.get("transition_from", "-")),
		"ACTIVE" if bool(s.get("inertial_active", false)) else "idle",
		float(s.get("inertial_progress", 1.0)) * 100.0,
		int(s.get("total_clips_evaluated", 1)),
		str(s.get("slot_name", "-")),
		float(s.get("slot_weight", 0.0)),
		int(s.get("event_frame", 0)),
		", ".join(ev_ids),
		float(pd.get("angle_deg", 0.0)),
		float(pd.get("torque", 0.0)),
		int(s.get("rewind_frames", 0)),
	]
