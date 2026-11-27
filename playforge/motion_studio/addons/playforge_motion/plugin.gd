@tool
extends EditorPlugin

const Studio = preload("res://addons/playforge_motion/ui/motion_studio.gd")
const Controller = preload("res://addons/playforge_motion/controller.gd")
var studio
var controller
var quick_dock
var workspace

func _enter_tree() -> void:
	controller = Controller.new()
	controller.name = "PlayForgeController"
	add_child(controller)
	controller.configure(get_undo_redo())
	studio = Studio.new()
	studio.configure(controller)
	studio.name = "MotionStudio"
	workspace = ScrollContainer.new()
	workspace.name = "PlayForgeWorkspace"
	workspace.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	workspace.size_flags_vertical = Control.SIZE_EXPAND_FILL
	EditorInterface.get_editor_main_screen().add_child(workspace)
	workspace.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	studio.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	studio.size_flags_vertical = Control.SIZE_EXPAND_FILL
	workspace.add_child(studio)
	workspace.hide()
	quick_dock = EditorDock.new()
	quick_dock.title = "Motion"
	quick_dock.default_slot = EditorDock.DOCK_SLOT_RIGHT_BL
	var box = VBoxContainer.new()
	quick_dock.add_child(box)
	var title = Label.new()
	title.text = "PLAYFORGE · MOTION STUDIO"
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)
	var open = Button.new()
	open.text = "애니메이션 작업 공간 열기"
	open.clip_text = true
	open.pressed.connect(func(): EditorInterface.set_main_screen_editor("Motion Studio"))
	box.add_child(open)
	var detail = Label.new()
	detail.text = "클립 · FBX · 작업 기록\nNative Godot addon"
	box.add_child(detail)
	add_dock(quick_dock)
	add_tool_menu_item("PlayForge Motion Studio", func(): EditorInterface.set_main_screen_editor("Motion Studio"))

func _exit_tree() -> void:
	remove_tool_menu_item("PlayForge Motion Studio")
	if is_instance_valid(quick_dock):
		remove_dock(quick_dock)
		quick_dock.queue_free()
	if is_instance_valid(workspace):
		workspace.queue_free()
	if is_instance_valid(controller):
		controller.queue_free()

func _has_main_screen() -> bool:
	return true

func _make_visible(visible: bool) -> void:
	if is_instance_valid(workspace):
		workspace.visible = visible

func _get_plugin_name() -> String:
	return "Motion Studio"

func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon("AnimationPlayer", "EditorIcons")

func _save_external_data() -> void:
	if is_instance_valid(controller) and controller.saved_path != "":
		controller.save_session(controller.saved_path)
