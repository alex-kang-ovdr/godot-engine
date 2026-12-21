extends "res://addons/motion_studio_kawaii/demo/subject.gd"

var slot: Dictionary
var mount := 0.0
var shared_source: Node3D

func setup(data: Dictionary, model: Node3D, height: float) -> String:
	slot = data
	mount = height
	profile = Profile.new()
	if not profile.decode(slot.profile): return profile.error
	show_bones = slot.get("bones", false)
	show_limits = slot.get("debug", false)
	show_constraints = slot.get("links", false)
	var problem := bind_model(model)
	if not problem.is_empty(): return problem
	overlay.show_angles = slot.get("angles", false)
	overlay.show_forces = slot.get("forces", false)
	if player and player.has_animation("Run"):
		clip = "Run"
		player.play(clip)
	return ""

func sample(reset := false, draw := true) -> void:
	var t := frame * STEP
	var phase := TAU * t / 2.0
	var pattern: String = slot.get("drive", "Sway" if slot.model == "Chain" else "Still")
	position = Vector3(0, mount, 0)
	rotation = Vector3.ZERO
	match pattern:
		"Sway": position.x = 0.29 * sin(phase * 2)
		"Circle": position += Vector3(0.28*cos(phase),0.17*sin(phase),0)
		"Lift": position.y += 0.16 * sin(phase*2)
		"Spin": rotation.z = 0.63 * sin(phase*2)
		"Turn": rotation.y = 1.3 * sin(phase)
		"Teleport": position.x = -0.6 if frame % 180 < 90 else 0.6
		"Rotate":
			var f := frame % 180
			var degrees := -45.0 + 90.0 * (clampf((f-90)/24.0,0,1) - clampf(f/24.0,0,1) + 1)
			rotation.z = deg_to_rad(-45 if frame < 90 else degrees)
	var effect: String = slot.get("effect", "")
	var clock := t * float(slot.get("rate",1.0))
	var cycle := fposmod(t,0.6)
	var force := Vector3.ZERO
	match effect:
		"Timeline": clock = floorf(t) * 0.65 + minf(fposmod(t,1.0),0.65)
		"Basic","Falloff","World","Filter": force.x = 0.19
		"Wind": force.x = 0.14
		"Noise": force.x = 0.14 + 0.23 * sin(7*phase)*cos(phase)
		"Curve": force.x = 0.35 * sin(phase*2)
		"Component": force = basis.x * 0.19
		"Bone":
			var head := skeleton.find_bone("Head")
			if head >= 0: force = skeleton.global_basis * skeleton.get_bone_global_pose(head).basis.x * 0.19
		"Interval": force.x = 0.44 if frame % 45 < 12 else 0.0
		"Notify": force.x = 1.3 if frame % 36 == 9 else 0.0
		"State","Left only": force.x = 0.36 if cycle >= 0.15 and cycle < 0.37 else 0.0
		"Volume": force.x = -0.5 if position.x > 0.1 else 0.0
		"Sequence": force.x = 0.34 if frame % 120 >= 60 else 0.0
		"Vortex": force = Vector3(cos(phase*3),0,sin(phase*3))*0.33
		"Gravity","Double","Reverse","Zero":
			modifier.global_gravity_override_enabled = true
			modifier.global_gravity_override = Vector3.DOWN * {"Gravity":9.8,"Double":19.6,"Reverse":-9.8,"Zero":0.0}[effect]
		"Dynamic": modifier.global_stiffness_scale = 0.1 + 6.0 * (0.5 + 0.5 * sin(phase))
		"Reset": reset = reset or frame % 50 == 0
	for spec in modifier.modifier_specs:
		if effect in ["Filter", "Left only"]:
			spec.simple_external_force = force if spec.root_bone.ends_with("_L") else Vector3.ZERO
		elif effect in ["Blend","Constant"]:
			spec.alpha = 0.5 + 0.5 * sin(phase) if effect == "Blend" else (0.0 if frame % 120 < 60 else 1.0)
		elif effect == "Shared" and shared_source:
			var tip: Vector3 = shared_source.modifier._chains[0].bones[-1].location
			spec.limits[0].offset_location = tip * 0.65
		elif slot.get("floor",false):
			spec.limits[0].offset_location.y = 0.69 - position.y
	var wind := modifier.global_wind_velocity
	if effect not in ["Filter", "Left only"]: modifier.global_wind_velocity = wind + force
	_sample_pose(clock, reset, draw, false)
	modifier.global_wind_velocity = wind
