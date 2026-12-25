extends Node3D

const TearSurface = preload("res://scripts/tear_surface.gd")
var tear := TearSurface.new()

const Character = preload("res://scripts/ten.gd")
const COLORS := {"hair": Color("ff9861"), "skirt": Color("52ddd4"), "body": Color("9aabc7")}
var model := Character.new()
var view := Camera3D.new()
var geometry := ArrayMesh.new()
var materials := {}
var animation := OptionButton.new()
var method := OptionButton.new()
var preset := OptionButton.new()
var simulation := CheckButton.new()
var play := Button.new()
var counter := Label.new()
var scrub := HSlider.new()
var frame := 0
var yaw := 2.79
var running := true
var loaded := false
var seeking := false

func _ready() -> void:
	add_child(view)
	view.projection = Camera3D.PROJECTION_ORTHOGONAL
	view.size = 2.25
	var mesh := MeshInstance3D.new()
	mesh.mesh = geometry
	add_child(mesh)
	for key in COLORS:
		var mat := StandardMaterial3D.new()
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.albedo_color = COLORS[key]
		mat.roughness = 0.74
		materials[key] = mat
	for angle in [-48, 135]:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = Vector3(-35, angle, 0)
		light.light_energy = 1.2 if angle < 0 else 0.8
		add_child(light)
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("b2c5e5")
	env.ambient_light_energy = 0.55
	view.environment = env
	var ui := CanvasLayer.new()
	add_child(ui)
	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 24)
	var stack := VBoxContainer.new()
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(stack)
	var top := HBoxContainer.new()
	stack.add_child(top)
	var title := Label.new()
	title.text = "ezCloth   /   TEN      "
	title.add_theme_color_override("font_color", COLORS.skirt)
	title.add_theme_font_size_override("font_size", 22)
	top.add_child(title)
	preset.add_item("TEN_02")
	preset.add_item("TEN_03")
	preset.item_selected.connect(_load_preset)
	top.add_child(preset)
	method.add_item("Distance links")
	method.add_item("Phase P")
	method.add_item("Proxy links")
	method.item_selected.connect(_change_method)
	top.add_child(method)
	for clip in ["Run", "Kick", "Jump"]:
		animation.add_item(clip)
	animation.item_selected.connect(_select_clip)
	top.add_child(animation)
	top.add_spacer(false)
	simulation.text = "Simulation"
	simulation.button_pressed = true
	simulation.toggled.connect(func(_enabled): _draw_pose())
	top.add_child(simulation)
	stack.add_child(counter)
	stack.add_spacer(false)
	var help := Label.new()
	help.text = "Left-drag skirt to pull / tear    /    R mend    /    Right-drag orbit    /    Wheel zoom    /    Space pause"
	help.modulate = Color("93a8bf")
	stack.add_child(help)
	var controls := HBoxContainer.new()
	stack.add_child(controls)
	play.text = "Pause"
	play.custom_minimum_size.x = 84
	play.pressed.connect(_toggle)
	controls.add_child(play)
	scrub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scrub.value_changed.connect(_seek)
	scrub.drag_ended.connect(func(_changed): _finish_seek())
	controls.add_child(scrub)
	_load_preset(0)

func _change_method(_index: int) -> void:
	var saved := frame
	_load_preset(preset.selected, false)
	if loaded and model.seek(saved):
		frame = saved
		_draw_pose()

func _load_preset(id: int, choose_default := true) -> void:
	tear = TearSurface.new()
	var path := "res://local/ten_0%d.json" % (id + 2)
	var available := FileAccess.file_exists(path.get_basename() + ".proxy.json") and Character.Cloth.available()
	if available:
		available = ClassDB.class_has_method("EzClothSolver", "skin_proxy")
	method.set_item_disabled(2, not available)
	if choose_default and method.selected != 1:
		var original_motion := false
		if available and id == 0:
			var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(path.get_basename() + ".proxy.json"))
			original_motion = info is Dictionary and info.has("animationHash")
		method.select(2 if available and (id == 1 or original_motion) else 0)
	if not available and method.selected == 2:
		method.select(0)
	loaded = model.load_character(path, true, method.selected != 1, method.selected == 2)
	if not loaded:
		geometry.clear_surfaces()
		counter.text = "Build the native extension and run import_ten.py first."
		return
	method.select(2 if model.using_proxy else (0 if model.using_links else 1))
	_select_clip(animation.selected)

func _select_clip(id: int) -> void:
	frame = Character.CLIPS[id]
	scrub.set_value_no_signal(0)
	scrub.max_value = Character.CLIPS[id+1] - frame - 1
	_update_pose(true)

func _toggle() -> void:
	running = not running
	play.text = "Pause" if running else "Play"

func _seek(offset: float) -> void:
	if running: _toggle()
	frame = Character.CLIPS[animation.selected] + int(offset)
	seeking = true
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_finish_seek()

func _finish_seek() -> void:
	if not loaded or not seeking: return
	seeking = false
	if model.seek(frame):
		_draw_pose()
	else:
		counter.text = "Unable to simulate frame %d" % frame

func _physics_process(_dt: float) -> void:
	if seeking and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_finish_seek()
	if not loaded: return
	if not running:
		if tear.moving(): _draw_pose()
		return
	frame += 1
	if frame == Character.CLIPS[animation.selected + 1]:
		frame = Character.CLIPS[animation.selected]
	_update_pose(false)

func _update_pose(reset: bool) -> void:
	if not loaded: return
	if not model.sample(frame, reset):
		loaded = false
		counter.text = "Unable to simulate frame %d" % frame
		return
	scrub.set_value_no_signal(frame - Character.CLIPS[animation.selected])
	_draw_pose()

func _draw_pose() -> void:
	if not loaded: return
	geometry.clear_surfaces()
	var peak := 0.0
	for part in model.parts:
		var points: PackedVector3Array = part.points if simulation.button_pressed else part.targets
		var indices: PackedInt32Array = part.indices
		if part.kind == "skirt" and simulation.button_pressed:
			if tear.points.is_empty(): tear.bind_surface(points,indices,part.alpha)
			tear.step(points)
			points = tear.points
			indices = tear.indices
		elif part.kind == "skirt" and tear.grip >= 0:
			tear.release()
		var normals := PackedVector3Array()
		normals.resize(points.size())
		for k in range(0, indices.size(), 3):
			var a := indices[k]
			var b := indices[k+1]
			var c := indices[k+2]
			var n := (points[b]-points[a]).cross(points[c]-points[a])
			normals[a] += n
			normals[b] += n
			normals[c] += n
		for i in points.size():
			normals[i] = normals[i].normalized()
			if part.kind != "body":
				var original := i if i < part.targets.size() else tear.source[i]
				peak = maxf(peak, points[i].distance_to(part.targets[original]))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_INDEX] = indices
		geometry.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		geometry.surface_set_material(geometry.get_surface_count()-1, materials[part.kind])
	counter.text = "Frame %03d  /  %d      Peak offset %.1f cm" % [int(scrub.value)+1, int(scrub.max_value)+1, peak*100]
	counter.text += "      Tears %d" % tear.tear_count
	_orbit()

func _orbit() -> void:
	var center := model.root.origin + Vector3.UP * 0.03
	view.position = center + Vector3(sin(yaw)*4, 0.46, cos(yaw)*4)
	view.look_at(center, Vector3.UP)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_R:
		tear = TearSurface.new()
		_draw_pose()
		return
	if loaded and simulation.button_pressed and tear.pointer(event,view,Vector3.ZERO): return
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		yaw -= event.relative.x * 0.008
		_orbit()
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP: view.size = maxf(0.5, view.size * 0.9)
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN: view.size = minf(4.0, view.size / 0.9)
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_SPACE:
		_toggle()
