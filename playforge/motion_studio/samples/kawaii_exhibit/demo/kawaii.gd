extends Node3D

const Subject := preload("subject.gd")
const Profile := preload("res://addons/motion_studio_kawaii/runtime/kawaii_profile.gd")
const SAMPLE_DIR := "res://local/kawaii"
const FIELDS := {
	"damping": ["Damping", "damping", 0.01],
	"stiffness": ["Stiffness", "stiffness", 0.01],
	"limitAngle": ["Angle (°)", "limit_angle", 1.0],
	"radius": ["Radius (cm)", "radius", 0.1],
	"timeScale": ["Time scale", "time_scale", 0.05],
	"alpha": ["Alpha", "alpha", 0.01],
}
var subject: Subject
var camera := Camera3D.new()
var focus := Vector3.UP
var yaw := 0.4
var playing := true
var examples := OptionButton.new()
var chains := OptionButton.new()
var console: Label
var counter: Label
var play: Button
var picker := FileDialog.new()
var sliders := {}
var toggles := {}
var original: Dictionary
var current := 0
var updating := false
var accumulator := 0.0

func _ready() -> void:
	add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	for angle in [35, -130]:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = Vector3(-35, angle, 0)
		light.light_energy = 1.4 if angle == 35 else 0.6
		add_child(light)
	_panel()
	examples.add_item("Built-in  /  Twin tails + skirt")
	examples.set_item_metadata(0, "")
	if DirAccess.dir_exists_absolute(SAMPLE_DIR):
		for folder in DirAccess.get_directories_at(SAMPLE_DIR):
			var directory := SAMPLE_DIR.path_join(folder)
			for file in DirAccess.get_files_at(directory):
				if file.get_extension().to_lower() != "glb": continue
				examples.add_item(folder.replace("_", " ").capitalize())
				examples.set_item_metadata(examples.item_count - 1, directory.path_join(file))
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0].get_extension().to_lower() == "glb":
		if open_character(args[0], args[1] if args.size() > 1 else ""):
			_add_custom(args[0])
			return
		var error := console.text
		open_character("")
		console.text = error
	else:
		_select_example(1 if examples.item_count > 1 else 0)

func _label(parent: Control, text: String, size := 14) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", Color("89ddee") if size > 14 else Color("cad9e9"))
	parent.add_child(label)
	return label

func _button(row: Control, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(action)
	row.add_child(button)
	return button

func _panel() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	layer.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	panel.offset_right = 318
	var style := StyleBoxFlat.new()
	style.bg_color = Color("101c2c")
	style.set_content_margin_all(16)
	panel.add_theme_stylebox_override("panel", style)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 8)
	scroll.add_child(column)
	_label(column, "KAWAII   /   Physics", 22)
	var files := HBoxContainer.new()
	column.add_child(files)
	_button(files, "Open GLB", func(): _choose("glb"))
	_button(files, "Load JSON", func(): _choose("json"))
	column.add_child(examples)
	examples.fit_to_longest_item = false
	examples.item_selected.connect(_select_example)
	_label(column, "CHAIN", 15)
	column.add_child(chains)
	chains.fit_to_longest_item = false
	chains.item_selected.connect(_select_chain)
	for key in FIELDS:
		var row := HBoxContainer.new()
		column.add_child(row)
		var field: Array = FIELDS[key]
		_label(row, field[0]).custom_minimum_size.x = 95
		var slider := HSlider.new()
		row.add_child(slider)
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.max_value = Profile.TUNING[key][1]
		slider.step = field[2]
		var value := _label(row, "")
		value.custom_minimum_size.x = 46
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		sliders[key] = [slider, value]
		slider.value_changed.connect(_tune.bind(key))
	var edits := HBoxContainer.new()
	column.add_child(edits)
	_button(edits, "Reset settings", _reset_settings)
	_button(edits, "Save JSON", func(): _choose("save"))
	_label(column, "VIEW", 15)
	var grid := GridContainer.new()
	grid.columns = 2
	column.add_child(grid)
	for key in ["Physics", "Input pose", "Bones", "Colliders", "Constraints", "Angles", "Forces"]:
		var toggle := CheckBox.new()
		toggle.text = key
		toggle.button_pressed = key in ["Physics", "Bones", "Colliders", "Constraints"]
		toggle.toggled.connect(_visibility.bind(key))
		grid.add_child(toggle)
		toggles[key] = toggle
	var transport := HBoxContainer.new()
	column.add_child(transport)
	play = _button(transport, "Pause", _toggle_play)
	_button(transport, "Step", _step)
	_button(transport, "Restart", func(): subject.restart())
	counter = _label(column, "")
	console = _label(column, "")
	console.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label(column, "Right-drag to orbit  /  Scroll to zoom", 13)
	layer.add_child(picker)
	picker.access = FileDialog.ACCESS_FILESYSTEM
	picker.file_selected.connect(_file_selected)

func _choose(kind: String) -> void:
	picker.file_mode = FileDialog.FILE_MODE_SAVE_FILE if kind == "save" else FileDialog.FILE_MODE_OPEN_FILE
	picker.filters = PackedStringArray(["*.glb ; Skinned GLB" if kind == "glb" else "*.json ; Kawaii profile"])
	picker.current_file = "kawaii_modifiers.json" if kind == "save" else ""
	picker.popup_centered_ratio(0.7)

func _file_selected(path: String) -> void:
	if picker.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
		var result := subject.profile.write_json(path)
		console.text = "Saved " + path.get_file() if result == OK else error_string(result)
	elif path.get_extension().to_lower() == "glb":
		if open_character(path):
			_add_custom(path)
	else:
		var profile := Profile.new()
		if not profile.read(path):
			console.text = profile.error
			return
		var error := subject.check_roots(profile)
		if not error.is_empty():
			console.text = error
			return
		subject.profile = profile
		subject.modifier.profile = profile
		_bind_profile()

func _add_custom(path: String) -> void:
	examples.add_item(path.get_file())
	current = examples.item_count - 1
	examples.select(current)
	examples.set_item_metadata(current, path)

func _select_example(index: int) -> void:
	if open_character(examples.get_item_metadata(index)):
		current = index
	examples.select(current)

func open_character(path: String, settings := "") -> bool:
	var next := Subject.new()
	add_child(next)
	if path.is_empty():
		next.build_example()
	else:
		var error := next.load_character(path, settings)
		if not error.is_empty():
			next.free()
			console.text = error
			return false
	if subject: subject.free()
	subject = next
	_bind_profile()
	# Imported rigs can contain distant IK targets unrelated to the visible body.
	var bounds := AABB()
	for part in subject.find_children("*", "MeshInstance3D", true, false):
		if not part.skin or not part.mesh: continue
		var box: AABB = part.global_transform * part.get_aabb()
		bounds = bounds.merge(box) if bounds.has_surface() else box
	if not bounds.has_surface():
		var rig := subject.skeleton
		bounds = AABB(rig.to_global(rig.get_bone_global_pose(0).origin), Vector3.ZERO)
		for i in rig.get_bone_count():
			bounds = bounds.expand(rig.to_global(rig.get_bone_global_pose(i).origin))
	focus = bounds.get_center()
	camera.size = maxf(1.1, maxf(bounds.size.y, bounds.size.x) * 1.36)
	_orbit()
	return true

func _bind_profile() -> void:
	original = subject.profile.document.duplicate(true)
	accumulator = 0.0
	chains.clear()
	for spec in subject.modifier.modifier_specs:
		chains.add_item(spec.root_bone)
	_select_chain(0)
	_visibility(toggles.Physics.button_pressed, "Physics")
	console.text = "%d chains  /  %d bones  /  %s" % [chains.item_count, subject.modifier.get_total_simulated_bones(),
		subject.clip if not subject.clip.is_empty() else "Sway"]

func _select_chain(index: int) -> void:
	chains.select(index)
	updating = true
	var spec: Dictionary = subject.modifier.modifier_specs[index]
	for key in FIELDS:
		var value := float(spec[FIELDS[key][1]]) * (100.0 if key == "radius" else 1.0)
		sliders[key][0].value = value
		sliders[key][1].text = "%.2f" % value
	updating = false

func _tune(value: float, key: String) -> void:
	if updating: return
	var id: String = subject.modifier.modifier_specs[chains.selected].id
	if subject.profile.tune(id, key, value):
		sliders[key][1].text = "%.2f" % value
		subject.sample(true)

func _reset_settings() -> void:
	subject.profile.decode(original)
	_select_chain(chains.selected)
	subject.restart()

func _visibility(_on: bool, key: String) -> void:
	subject.enabled = toggles.Physics.button_pressed
	subject.show_bones = toggles.Bones.button_pressed
	subject.show_limits = toggles.Colliders.button_pressed
	subject.show_constraints = toggles.Constraints.button_pressed
	subject.reference_pose = toggles["Input pose"].button_pressed
	subject.overlay.show_angles = toggles.Angles.button_pressed and subject.enabled
	subject.overlay.show_forces = toggles.Forces.button_pressed and subject.enabled
	if key == "Physics": subject.sample(true)
	else: subject.redraw()

func _toggle_play() -> void:
	playing = not playing
	play.text = "Pause" if playing else "Play"

func _step() -> void:
	if playing: _toggle_play()
	subject.advance()

func _physics_process(dt: float) -> void:
	if playing and not picker.visible:
		accumulator += dt
		while accumulator >= Subject.STEP:
			subject.advance()
			accumulator -= Subject.STEP
	counter.text = "Frame %04d    /    %.2f s" % [subject.frame, subject.frame * Subject.STEP]

func _orbit() -> void:
	camera.position = focus + Vector3(sin(yaw), 0.12, cos(yaw)) * 5.0
	camera.look_at(focus)
	camera.h_offset = -camera.size * 159.0 / maxf(1.0, get_viewport().get_visible_rect().size.y)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
		var scale := camera.size / get_viewport().get_visible_rect().size.y
		focus += (camera.global_basis.y * event.relative.y - camera.global_basis.x * event.relative.x) * scale
		_orbit()
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		yaw -= event.relative.x * 0.008
		_orbit()
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP: camera.size = maxf(0.1, camera.size * 0.9)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN: camera.size = minf(20.0, camera.size * 1.1)
		_orbit()
