extends Node3D
## Standard Godot 3D Viewport Workspace & Runtime Script Example for PlayForge Motion Studio.
## - Preview runs directly in Godot's built-in 3D Viewport via $PlayForgeMotionPreview3D.
## - Open this script in Godot's Script editor (main viewport area) to customize runtime
##   state transitions, layered animations, IK targets, or gameplay parameters!

const MotionRuntime = preload("res://addons/playforge_motion/runtime/motion_runtime.gd")
const HeroDemoBuilder = preload("res://samples/hero/hero_demo_builder.gd")

@export var auto_start_hero_runtime: bool = true
@export_range(0.0, 6.0, 0.1) var target_speed: float = 1.8

var runtime: MotionRuntime = null


func _ready() -> void:
	# In the Godot Editor, PlayForge Motion Studio's EditorPlugin drives $PlayForgeMotionPreview3D
	# directly from the dockable panels. At game runtime (F5/F6), this script drives MotionRuntime!
	if Engine.is_editor_hint() or not auto_start_hero_runtime:
		return
	var stage: Node3D = get_node_or_null("PlayForgeMotionPreview3D")
	var built: Dictionary = HeroDemoBuilder.build_hero_authoring_session()
	if not built.get("ok", false) or stage == null:
		return
	runtime = MotionRuntime.new()
	var compiled: Dictionary = runtime.compile_document(built.document)
	if compiled.get("ok", false):
		var first: Dictionary = compiled.get("first_step", {})
		if first.get("ok", false):
			stage.call("show_pose", first.skeleton, first.world)


func _process(delta: float) -> void:
	if Engine.is_editor_hint() or runtime == null or not runtime.is_compiled():
		return
	var step_res: Dictionary = runtime.step(delta, {"speed": target_speed}, true)
	var stage: Node3D = get_node_or_null("PlayForgeMotionPreview3D")
	if step_res.get("ok", false) and stage != null:
		stage.call("show_pose", step_res.skeleton, step_res.world)
		stage.call("set_ik_markers", step_res.get("ik", {}))


func _exit_tree() -> void:
	if runtime != null:
		runtime.dispose()
		runtime = null
	HeroDemoBuilder.clear_caches()
