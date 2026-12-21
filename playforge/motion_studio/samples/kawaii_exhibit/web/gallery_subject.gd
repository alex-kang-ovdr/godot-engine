extends "res://addons/motion_studio_kawaii/demo/subject.gd"

const Gallery := preload("gallery.gd")
var slot: Dictionary
var exhibit: String
var hanger: Node3D
var baseline := false

func setup(data: Dictionary, model: Node3D, id: String) -> String:
	slot = data
	exhibit = id
	hanger = get_parent().get_parent().get_node_or_null(slot.name + "_Hanger")
	profile = Profile.new()
	baseline = not slot.has("profile") or slot.profile.order.is_empty()
	if baseline:
		enabled = false
	elif not profile.decode(slot.profile):
		return profile.error
	show_bones = false
	show_limits = exhibit.begins_with("KPS_03_")
	show_constraints = false
	var problem := bind_model(model)
	if not problem.is_empty(): return problem
	clip = slot.get("clip","")
	if clip:
		if not player or not player.has_animation(clip): return "Missing animation " + clip
		player.play(clip)
	return ""

func sample(reset := false, draw := true) -> void:
	var t := frame * STEP
	var roll := 0.0
	position = Vector3.ZERO
	if exhibit == "KPS_02_08":
		roll = 45 - 90 * clampf((fposmod(t,3.0)-1.5)/0.4,0,1)
	elif slot.has("move"):
		var move: Dictionary = slot.move
		var period := float(move.Period)
		var phase := sin(t * TAU / period)
		if exhibit == "KPS_02_07":
			phase = 1.0 if fposmod(t,period) < period*0.5 else -1.0
		position = Gallery.world(move.MoveAxis) * float(move.Amplitude) * phase
		roll = float(move.SwingRoll) * phase
	basis = Gallery.orientation(slot) * Basis(Vector3.BACK,deg_to_rad(roll))
	scale = Gallery.world(slot.s).abs() * 100.0
	if hanger:
		hanger.transform = get_parent().transform * transform * Transform3D(Basis.IDENTITY,Vector3.UP*0.07)
	if not baseline:
		for spec in modifier.modifier_specs:
			var raw: Dictionary = profile.document.modifiers[spec.id]
			if raw.has("stiffnessPeak"):
				var u := fposmod(t / float(raw.stiffnessPeriod), 1.0)
				spec.stiffness = lerpf(raw.stiffness,raw.stiffnessPeak,1-absf(2*u-1))
	_sample_pose(t * float(slot.get("rate",1.0)), reset or (frame==0 and exhibit=="KPS_02_09"), draw, false)
