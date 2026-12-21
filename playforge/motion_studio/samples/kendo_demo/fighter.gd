extends Node3D

# A metre-scale training duelist. All endpoints are in the actor's space.
var avatar := preload("avatar.gd").new()
var points := {}
var pattern := -1
var stepping := false
var foot_offsets: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var step_shift := 0.0
var lowering := 0.0
var approach := 0.0
var after := 0.0
var crush := false
var guarding_role := false
var transition_from := {}
var previous_blade := Transform3D.IDENTITY
var transition := 1.0
var height_correction := 0.0

func begin_transition() -> void:
	transition_from = points.duplicate()
	previous_blade = _blade.transform
	transition = 0.0

# Forward reach, height above hips and edge pitch at the bind.
const CUT := [Vector3(.505, .36, .27), Vector3(.52, .135, -.16), Vector3(.49, .245, -.39)]
const COVER := [Vector3(.46, .45, .97), Vector3(.39, .26, .42), Vector3(.43, .52, -.78)]
const COVER_EQUAL := [Vector3(.46, .45, .97), Vector3(.39, -.01, .28), Vector3(.43, .52, -.78)]
const RAISE := [Vector3(.15,.765,2.14), Vector3(.33,.415,.98), Vector3(.22,.61,1.43)]
const DEFLECT := [Vector3(.37,.47,1.19), Vector3(.46,.56,1.21), Vector3(.37,.28,-.98)]

func _weapon(defending: bool) -> Vector3:
	var middle := Vector3(.318,.163,.49 if defending else .35)
	var cover_table := COVER_EQUAL if avatar.is_bip001 else COVER
	var target: Vector3 = cover_table[pattern] if defending else CUT[pattern]
	var ready: Vector3 = RAISE[pattern]
	var pose := middle
	if defending:
		pose = middle.lerp(target, smoothstep(.42, .98, approach))
	else:
		pose = middle.lerp(ready, smoothstep(.04,.53,approach))
		pose = pose.lerp(target, smoothstep(.53,1.0,approach))
	if after <= 0.0: return pose
	var end: Vector3 = DEFLECT[pattern] if defending else target
	if crush: end = Vector3(.245, .09, -.49) if defending else Vector3(.45,.06,-.54)
	pose = pose.lerp(end, smoothstep(0,.16,after))
	return pose.lerp(middle, smoothstep(.16,.57,after))

const GRIPS: Array[float] = [-0.138, 0.063]
var gloves: Array[Node3D] = []
var cuffs: Array[Node3D] = []

func _pad(parent: Node3D, tint: String, at: Vector3, dimensions: Vector3) -> MeshInstance3D:
	var pad := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	sphere.radial_segments = 16
	sphere.rings = 8
	pad.mesh = sphere
	pad.material_override = _inks[tint]
	parent.add_child(pad)
	pad.position = at
	pad.scale = dimensions
	return pad

func _make_kote() -> void:
	_paint("kote", Color("151e35"))
	_paint("seam", Color("475b7d"))
	for i in 2:
		var glove := Node3D.new()
		_blade.add_child(glove)
		glove.position.y = GRIPS[i]
		gloves.append(glove)
		_pad(glove, "kote", Vector3.ZERO, Vector3(.128,.134,.123))
		for row in 4:
			_pad(glove, "seam", Vector3(.028, -.038 + row * .025, .004), Vector3(.081,.031,.109))
		_pad(glove, "kote", Vector3(-.012,.028,.049), Vector3(.104,.057,.045)).rotation.z = .52
		var cuff := Node3D.new()
		add_child(cuff)
		cuffs.append(cuff)
		_pad(cuff, "kote", Vector3.ZERO, Vector3(.115,.175,.115))
		for row in 5:
			_pad(cuff, "seam", Vector3(0, -.057 + .024 * row, 0), Vector3(.116,.014,.116))

func _fit_kote(pose_data: Dictionary) -> void:
	var palm_inset := 0.032 if avatar.is_bip001 else 0.051
	for i in 2:
		var prefix := "Left" if i == 0 else "Right"
		var elbow: Vector3 = pose_data[prefix + "LowerArm"]
		var palm := _blade.position + _blade.basis.y * GRIPS[i]
		var axis := elbow.direction_to(palm)
		var wrist := palm - axis * palm_inset
		pose_data[prefix + "Hand"] = wrist
		pose_data[prefix + "Fingers"] = palm
		if not avatar.is_bip001:
			cuffs[i].position = wrist - axis * .052
			cuffs[i].quaternion = Quaternion(Vector3.UP, axis)
			gloves[i].rotation.y = PI if (i == 0) == (_face > 0) else 0.0

var _face: float
var _torso := Node3D.new()
var _blade := Node3D.new()
var _parts: Dictionary = {}
var _inks: Dictionary = {}

func _paint(key: String, tint: Color, metal := 0.0, glow := 0.0) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.metallic = metal
	mat.roughness = 0.37 if metal > 0.0 else 0.76
	if glow > 0.0:
		mat.emission_enabled = true
		mat.emission = tint
		mat.emission_energy_multiplier = glow
	_inks[key] = mat

func _part(parent: Node3D, key: String, ink: String, size: Vector3, at := Vector3.ZERO, taper := -1.0) -> MeshInstance3D:
	var obj := MeshInstance3D.new()
	if taper < 0.0:
		var box := BoxMesh.new()
		box.size = size
		obj.mesh = box
	else:
		var mesh := CylinderMesh.new()
		mesh.radial_segments = 8
		mesh.height = size.y
		mesh.bottom_radius = size.x * 0.5
		mesh.top_radius = mesh.bottom_radius * taper
		obj.mesh = mesh
		obj.scale.z = size.z / size.x
	obj.material_override = _inks[ink]
	obj.position = at
	parent.add_child(obj)
	_parts[key] = obj
	return obj

func setup(color: Color, facing: float) -> void:
	_face = facing
	_paint("cloth", Color("151d30"))
	_paint("armor", Color("37435a"), 0.52)
	_paint("team", color, 0.22, 0.16)
	_paint("trim", Color("ffcc81"), 0.56)
	_paint("light", color.lightened(0.4), 0.1, 1.65)
	_paint("steel", Color("d6f5ff"), 0.62, 0.44)
	add_child(_torso)
	add_child(_blade)
	_part(_torso, "waist", "cloth", Vector3(.245,.42,.32), Vector3(0,.16,0), 1.08)
	_part(_torso, "chest", "armor", Vector3(.28,.27,.36), Vector3(0,.355,0), 1.2)
	_part(_torso, "placket", "team", Vector3(.305,.075,.405), Vector3(0,.29,0), 1.06)
	_part(_torso, "belt", "trim", Vector3(.28,.045,.37), Vector3(0,.085,0), 1.0)
	_part(_torso, "skirt", "armor", Vector3(.39,.2,.46), Vector3(0,-.035,0), .72)
	_part(_torso, "hem", "team", Vector3(.4,.032,.48), Vector3(0,-.13,0), .95)
	_part(_torso, "collar", "team", Vector3(.35,.115,.36), Vector3(0,.515,0), .88)
	_part(_torso, "mask", "cloth", Vector3(.265,.25,.245), Vector3(.03,.67,0), .96)
	_part(_torso, "visor", "light", Vector3(.175,.033,.242), Vector3(.085,.687,0), .97)
	_part(_torso, "helm", "armor", Vector3(.37,.143,.342), Vector3(0,.775,0), .55)
	_part(_torso, "brow", "trim", Vector3(.4,.025,.36), Vector3(.013,.714,0), .94)
	_part(_torso, "crest", "team", Vector3(.17,.065,.078), Vector3(-.04,.853,0), .62)
	_part(_torso, "scarf", "team", Vector3(.47,.076,.055), Vector3(-.315,.5,0))
	_part(_torso, "tail", "team", Vector3(.29,.044,.043), Vector3(-.22,.43,0))
	_part(_blade, "hilt", "cloth", Vector3(.044,.34,.044), Vector3(0,-.032,0), 1.0)
	_part(_blade, "pommel", "trim", Vector3(.056,.04,.056), Vector3(0,-.197,0), 1.0)
	_part(_blade, "guard", "trim", Vector3(.17,.033,.17), Vector3(0,.132,0), .85)
	_part(_blade, "edge", "steel", Vector3(.054,.92,.03), Vector3(0,.605,0), .66)
	_part(_blade, "tip", "steel", Vector3(.036,.118,.022), Vector3(0,1.122,0), 0.0)
	for i in 2:
		var k := str(i)
		_part(self, "thigh"+k, "cloth", Vector3(.205,1,.205), Vector3.ZERO, .8)
		_part(self, "shin"+k, "armor", Vector3(.153,1,.153), Vector3.ZERO, .72)
		_part(self, "knee"+k, "team", Vector3(.168,.14,.168), Vector3.ZERO, .9)
		_part(self, "boot"+k, "cloth", Vector3(.262,.114,.142))
		_part(self, "sole"+k, "team", Vector3(.267,.026,.145))
		_part(self, "upper"+k, "cloth", Vector3(.148,1,.148), Vector3.ZERO, .75)
		_part(self, "sleeve"+k, "armor", Vector3(.147,1,.147), Vector3.ZERO, .7)
		_part(self, "pad"+k, "team", Vector3(.228,.164,.229), Vector3.ZERO, .7)
		_part(self, "hand"+k, "cloth", Vector3(.123,.125,.126), Vector3.ZERO, 1.0)

	for wrap in 6:
		_part(_blade, "wrap"+str(wrap), "trim", Vector3(.047,.006,.047), Vector3(0,-.073 + wrap * .014,0), 1.0)
	_make_kote()
	add_child(avatar)
	var preferred := "ten_white" if facing > 0 else "ten_pro"
	if "--oda" in OS.get_cmdline_user_args():
		preferred = "amber" if facing > 0 else "jade"
	elif "--eve" in OS.get_cmdline_user_args() or not FileAccess.file_exists("res://local/nm/" + preferred + ".glb"):
		preferred = "eve" if facing > 0 else "tachy"
	var fallback := "amber" if facing > 0 else "jade"
	if avatar.load_skin(preferred) or avatar.load_skin(fallback):
		for item in _parts.values():
			if item.get_parent() != _blade: item.hide()
		if avatar.is_bip001:
			for g in gloves: g.hide()
			for c in cuffs: c.hide()
			# Different blade finishes keep the two sides identifiable.
			_paint("steel", Color("c8f4f8") if facing > 0 else Color("2a3240"), 0.85, 0.25 if facing > 0 else 0.08)
			_paint("trim", Color("72e0a8") if facing > 0 else Color("f2a93b"), 0.78, 0.12)
			_paint("cloth", Color("18262e") if facing > 0 else Color("1d191c"), 0.05)
			for child in _blade.get_children():
				if child is MeshInstance3D:
					if child.name in ["edge", "tip"] or child.position.y > 0.3:
						child.material_override = _inks["steel"]
					elif child.position.y > 0.11 or child.position.y < -0.17 or absf(child.scale.x - 1.0) > 0.0:
						child.material_override = _inks["trim"]
			if _parts.has("edge"): _parts["edge"].material_override = _inks["steel"]
			if _parts.has("tip"): _parts["tip"].material_override = _inks["steel"]
			if _parts.has("guard"): _parts["guard"].material_override = _inks["trim"]
			if _parts.has("pommel"): _parts["pommel"].material_override = _inks["trim"]
			if _parts.has("hilt"): _parts["hilt"].material_override = _inks["cloth"]
			for wrap in 6:
				if _parts.has("wrap" + str(wrap)): _parts["wrap" + str(wrap)].material_override = _inks["trim"]

func _link(key: String, start: Vector3, end: Vector3) -> void:
	var axis := end - start
	var obj: Node3D = _parts[key]
	obj.position = (start + end) * .5
	obj.quaternion = Quaternion(Vector3.UP, axis.normalized())
	obj.scale = Vector3(1, axis.length() + .025, 1)

func _bend(start: Vector3, end: Vector3, pole: Vector3, length: float) -> Vector3:
	var axis := end - start
	var height := sqrt(maxf(0.0, length * length - axis.length_squared() * .25))
	return (start + end) * .5 + pole.slide(axis.normalized()).normalized() * height

func _leg_joint(hip: Vector3, ankle: Vector3, pole: Vector3, prefix: String) -> Vector3:
	var thigh: Vector3 = avatar.bind[prefix + "UpperLeg"].origin
	var shin: Vector3 = avatar.bind[prefix + "LowerLeg"].origin
	var foot: Vector3 = avatar.bind[prefix + "Foot"].origin
	var a := thigh.distance_to(shin) * avatar.unit
	var b := shin.distance_to(foot) * avatar.unit
	var d := maxf(hip.distance_to(ankle), 0.001)
	var along := clampf((d * d + a * a - b * b) / (2 * d), 0, d)
	var axis := hip.direction_to(ankle)
	return hip + axis * along + pole.slide(axis).normalized() * sqrt(maxf(0, a * a - along * along))

func _arm_joint(shoulder: Vector3, hand: Vector3, pole: Vector3, prefix: String) -> Vector3:
	var a: float = avatar.bone_dist(prefix + "UpperArm", prefix + "LowerArm")
	var b: float = avatar.bone_dist(prefix + "LowerArm", prefix + "Hand")
	var d := maxf(shoulder.distance_to(hand), 0.001)
	var along := clampf((d * d + a * a - b * b) / (2.0 * d), 0.0, d)
	var axis := shoulder.direction_to(hand)
	return shoulder + axis * along + pole.slide(axis).normalized() * sqrt(maxf(0.0, a * a - along * along))

func pose(hips: Vector3, lean: Vector3, feet: Array[Vector3], guard: bool, attack: float, time: float, rebound := 0.0, block := 0.0, depth := 0.0, release := 0.0, catch_weight := 0.0) -> void:
	var nutty := avatar.source == "Nutty001"
	var bip := avatar.is_bip001
	var ankle_h := avatar.ankle_height()
	var palm_inset := 0.032 if bip else 0.051
	if nutty: hips.y -= 0.345
	var forward := Vector3.RIGHT * _face
	if stepping: hips.y -= lowering
	hips -= (Vector3.UP * (0.022 + 0.04 * catch_weight) + forward * 0.015) * block
	lean += forward * (0.012 + 0.045 * catch_weight) * block
	var defending := guarding_role
	var lunge := 0.0
	var lateral := 0.0
	if pattern >= 0:
		var press := smoothstep(.46,1.0,approach) * (1.0 - smoothstep(.17,.69,after))
		if not defending:
			lunge = [0.095,0.065,0.105][pattern] * press
			hips += forward * lunge
		if pattern == 2:
			lateral = (-.115 if defending else .105) * press
			hips.z += lateral
	var breath := sin(time * 3.7)
	var swing := smoothstep(.18,.58,attack)
	var active := smoothstep(0,.18,attack) * (1.0 - smoothstep(.65,1.0,attack)) * (1.0 - release)
	var drive := active * sin(swing * PI)
	var chest := hips + Vector3.UP * ((.593 if nutty else (.402 if bip else .465)) + breath * .009) + lean + forward * (.035 + drive * .079)
	var tilt := Quaternion(Vector3.UP, (chest - hips).normalized())
	_torso.position = hips
	_torso.quaternion = tilt * Quaternion(Vector3.UP, PI if _face < 0 else 0.0)
	_parts["scarf"].rotation.z = .1 + .12 * breath - .35 * drive
	_parts["tail"].rotation.z = .43 + .1 * sin(time * 4.8)
	var up := (chest - hips).normalized()
	points = {"LowerTorso": hips, "UpperTorso01": hips + up * (0.134 if nutty else (0.103 if bip else 0.095)),
		"UpperTorso02": hips + up * (0.28 if nutty else (0.285 if bip else 0.255)), "Head": hips + up * (0.731 if nutty else (0.518 if bip else 0.579)),
		"Crown": hips + up * 0.700 if bip else chest + up * 0.37}
	var angle := lerpf(lerpf(.49, .97, catch_weight) if guard else .35, lerpf(1.95,-.64,swing), active)
	# Chudan: left fist in front of the navel, tip on the opponent?s centreline.
	var grip := hips + forward * .318 + Vector3.UP * .163
	if guard: grip = grip.lerp(chest + forward * .395 - Vector3.UP * .14, catch_weight)
	grip = grip.lerp(chest + forward * (.16 + .34 * drive) + Vector3.UP * lerpf(.34,-.345,swing), active)
	if pattern >= 0:
		var path := _weapon(defending)
		angle = path.z
		grip = hips + forward * path.x + Vector3.UP * path.y + lean * .45
		grip.z = 0
		grip.y += height_correction
	angle += rebound * (0.32 if guard else 0.73)
	grip += (Vector3.UP * (-0.075 if guard else 0.13) - forward * (0.09 if guard else 0.16)) * rebound
	grip.z += depth
	_blade.position = grip
	_blade.rotation.z = _face * (angle - PI * .5)
	if pattern >= 0:
		var sweep := sin(PI * approach) * (.48 if pattern == 2 else .06)
		var clear := sin(PI * smoothstep(0, .52, after))
		var yaw := (sweep + clear * (.38 if pattern == 2 else .17)) * (1 if defending else -1)
		_blade.basis = Basis(Vector3.UP, yaw) * Basis(Vector3.BACK, _face * (angle - PI * .5))
	for i in 2:
		var k := str(i)
		var side := float(i * 2 - 1) * _face * (-1 if nutty else 1)
		var hip := hips + Vector3.BACK * side * .091
		var lead := 1 if _face > 0 else 0
		var sole := feet[lead if i == 1 else 1 - lead]
		sole.z = side * absf(sole.z)
		sole.x += signf(sole.x) * 0.035 * block
		if stepping:
			# Keep right foot forward; the posture solver owns weight transfer.
			sole = Vector3(_face * (.157 if i == 1 else -.157), 0, side * .092) + foot_offsets[i]
		elif pattern >= 0:
			var stride := smoothstep(.48, .98, approach) if i == 1 else smoothstep(0,.17,after)
			stride *= 1.0 - smoothstep(.24,.70,after)
			if not defending:
				sole += forward * stride * (.16 if i == 1 else .095)
				sole.y += sin(PI * stride) * (.047 if i == 1 else .016)
			sole.z += lateral * (1.35 if i == 1 else .65)
		var ankle := sole + Vector3.UP * ankle_h
		var pole := forward + Vector3.BACK * side * .45
		var knee := _leg_joint(hip, ankle, pole, "Left" if i == 0 else "Right") if (nutty or bip) else _bend(hip, ankle, pole, .487)
		_link("thigh"+k, hip, knee)
		_link("shin"+k, knee, ankle)
		_parts["knee"+k].position = knee
		_parts["boot"+k].position = sole + forward * .046 + Vector3.UP * .072
		_parts["sole"+k].position = sole + forward * .046 + Vector3.UP * .014
		var shoulder := chest + Vector3.BACK * side * (.205 if nutty else (.115 if bip else .135))
		var hand := grip + _blade.basis.y * GRIPS[i]
		hand += hand.direction_to(shoulder) * palm_inset
		var prefix := "Left" if i == 0 else "Right"
		var elbow := _arm_joint(shoulder, hand, Vector3.DOWN + Vector3.BACK * side * .8, prefix) if bip else _bend(shoulder, hand, Vector3.DOWN + Vector3.BACK * side * .8, .387 if nutty else .28)
		_link("upper"+k, shoulder, elbow)
		_link("sleeve"+k, elbow, hand)
		_parts["pad"+k].position = shoulder.lerp(elbow, .14)
		_parts["hand"+k].position = hand
		points[prefix+"UpperArm"] = shoulder
		points[prefix+"LowerArm"] = elbow
		points[prefix+"Hand"] = hand
		points[prefix+"Fingers"] = hand + elbow.direction_to(hand) * 0.12
		points[prefix+"UpperLeg"] = hip
		points[prefix+"LowerLeg"] = knee
		points[prefix+"Foot"] = ankle
		var heel := .0
		if stepping and i == 0:
			heel = .105 + foot_offsets[i].y * 2.0
			points[prefix+"Foot"].y += sin(heel) * .13
		points[prefix+"Toe"] = points[prefix+"Foot"] + forward * .17 - Vector3.UP * sin(heel) * .04
	# Skin receives world-space solver output converted to actor coordinates.
	if transition < 1.0:
		for joint in points:
			if stepping and (joint.ends_with("Foot") or joint.ends_with("Toe") or joint.ends_with("Leg")): continue
			points[joint] = transition_from[joint].lerp(points[joint], transition)
		_blade.transform = previous_blade.interpolate_with(_blade.transform, transition)
	_fit_kote(points)
	if avatar.rig: avatar.apply_points(points, _face)

func world_points() -> Dictionary:
	var result := {}
	for key in points: result[key] = to_global(points[key])
	return result

func apply_simulation(world: Dictionary) -> void:
	if not avatar.rig: return
	var local := {}
	for key in world: local[key] = to_local(world[key])
	# The floor is a unilateral constraint. Keep the stance foot on its support
	# while preserving the simulated swing and the pelvis response.
	if stepping or avatar.source == "Nutty001" or avatar.is_bip001:
		var floor_ankle := avatar.ankle_height()
		for side in ["Left", "Right"]:
			var foot: String = side + "Foot"
			var hip: Vector3 = local[side + "UpperLeg"]
			var knee: String = side + "LowerLeg"
			var goal: Vector3 = points[foot]
			var ankle: Vector3 = local[foot]
			var plant := 1.0 if stepping else 1.0 - smoothstep(floor_ankle, floor_ankle + 0.055, goal.y)
			var corrected := ankle.lerp(goal, plant)
			corrected.y = maxf(corrected.y, floor_ankle)
			local[side + "Toe"] += corrected - ankle
			local[foot] = corrected
			local[knee] = _leg_joint(hip, corrected, local[knee] - hip, side)
	_blade.position += ((local.LeftHand - points.LeftHand) + (local.RightHand - points.RightHand)) * 0.5
	_fit_kote(local)
	avatar.apply_points(local, _face)

func set_facing(value: float) -> void:
	_face = value

# The edge and tip use local +Y. Exclude the handle and crossguard.
func edge_point(offset: float) -> Vector3:
	return _blade.to_global(Vector3.UP * offset)
