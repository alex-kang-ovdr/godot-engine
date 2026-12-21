extends Node3D

const Profile := preload("res://addons/motion_studio_kawaii/runtime/kawaii_profile.gd")
const Codec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const Solver := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")
const Preview := preload("res://addons/motion_studio_kawaii/runtime/bone_chain.gd")
const Overlay := preload("overlay.gd")
const STEP := 1.0 / 60.0

var skeleton: Skeleton3D
var player: AnimationPlayer
var modifier: Solver
var profile: Profile
var overlay: Overlay
var clip := ""
var frame := 0
var show_bones := true
var show_limits := true
var show_constraints := true
var enabled := true
var generated: Preview
var source_path := ""

func build_example() -> void:
	generated = Preview.new()
	generated.build(self)
	skeleton = generated.skeleton
	modifier = generated.modifier
	profile = generated.profile
	_prepare()

func load_character(path: String, settings := "") -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 256 * 1024 * 1024:
		return "Cannot open GLB (256 MiB maximum)"
	var header := Codec.extract_glb_json(path)
	if header.is_empty():
		return "Invalid GLB or JSON chunk exceeds 4 MiB"
	for group in ["buffers", "images"]:
		if not header.get(group, []) is Array:
			return "Invalid GLB " + group
		for entry in header.get(group, []):
			if not entry is Dictionary:
				return "Invalid GLB entry in " + group
			if entry.has("uri") and not str(entry.uri).begins_with("data:"):
				return "Use a self-contained GLB"
	if settings.is_empty():
		for name in ["graph.modifiers.json", "kawaii_modifiers.json"]:
			var sidecar := path.get_base_dir().path_join(name)
			if FileAccess.file_exists(sidecar):
				settings = sidecar
				break
	profile = Profile.new()
	if not profile.read(path if settings.is_empty() else settings):
		return profile.error
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if doc.append_from_buffer(file.get_buffer(file.get_length()), "", state) != OK:
		return "Cannot decode GLB"
	var model := doc.generate_scene(state)
	source_path = path
	return bind_model(model)

func bind_model(model: Node) -> String:
	if not model:
		return "Cannot build GLB scene"
	add_child(model)
	var rigs := model.find_children("*", "Skeleton3D", true, false)
	if rigs.size() != 1:
		return "Expected one Skeleton3D, found %d" % rigs.size()
	skeleton = rigs[0]
	var error := check_roots(profile)
	if not error.is_empty():
		return error
	var players := model.find_children("*", "AnimationPlayer", true, false)
	if not players.is_empty():
		player = players[0]
		player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		for name in player.get_animation_list():
			if name != "RESET":
				clip = name
				break
	skeleton.reset_bone_poses()
	modifier = Solver.new()
	modifier.active = false
	skeleton.add_child(modifier)
	modifier.profile = profile
	if modifier.get_chain_count() != profile.chains().size():
		return "Failed to bind all Kawaii chains"
	_prepare()
	return ""

func check_roots(candidate: Profile) -> String:
	for spec in candidate.chains():
		for bone in [spec.root_bone] + spec.additional_root_bones:
			if skeleton.find_bone(bone) < 0 or bone in spec.exclude_bones:
				return "Missing or excluded root bone: " + bone
	return ""

func _prepare() -> void:
	overlay = Overlay.new()
	skeleton.add_child(overlay)
	restart()

func restart() -> void:
	frame = 0
	if not clip.is_empty():
		player.play(clip)
	sample(true)

func sample(reset := false, draw := true) -> void:
	_sample_pose(frame * STEP, reset, draw, true)

func _sample_pose(t: float, reset: bool, draw: bool, sway: bool) -> void:
	# Always restore the input pose. Even an unkeyed bone must not accumulate last frame's output.
	skeleton.reset_bone_poses()
	if not clip.is_empty():
		var duration := player.get_animation(clip).length
		player.seek(fposmod(t, maxf(duration, STEP)), true)
	elif sway:
		position.x = 0.20 * sin(t * 3.0)
		if generated:
			skeleton.set_bone_pose_position(0, Vector3(0.05 * sin(t * 3.0), 1.5 + 0.03 * sin(t * 6.0), 0))
	if reset:
		modifier.reset_dynamics()
	if enabled:
		modifier.step_simulation(STEP)
	else:
		modifier.reset_dynamics()
	if draw: redraw()

func redraw() -> void:
	overlay.show_input = not enabled or reference_pose
	overlay.draw_debug(modifier, enabled and show_bones, enabled and show_limits, enabled and show_constraints)

var reference_pose := false

func advance() -> void:
	frame += 1
	sample()
