extends Node3D

const Fighter = preload("fighter.gd")
const Balance = preload("balance.gd")
const Arena = preload("arena.gd")
const EzClothTuner = preload("ezcloth_tuner.gd")
const MODES := ["Open hit", "Guard", "Guard break"]
const ANGLES := ["Left / front", "Right / front", "Left / rear", "Right / rear"]
const TEAL := Color("56efda")
const ORANGE := Color("ffa85b")
# KatanaEcho Cut -> Recover and DuelImpact React -> Idle (4888 v14).
const PATTERNS := ["MEN  /  High cover", "KOTE  /  Suriage", "DO  /  Side deflection"]
const TEMPO := [0.39, 0.28, 0.35]
var pattern := 0
var cycle := true
var pattern_button := Button.new()
var contact_time := 0.23
const REACT := 0.24
@export var guard_demo := false
var striker := preload("full_body.gd").new()
var attack_nm := true
var defense_nm := true
var roles := Label.new()
var body := preload("full_body.gd").new()
var arena := Arena.new()
var attacker := Fighter.new()
var defender := Fighter.new()
var balance := Balance.new()
var rest := Balance.new()
var direction := 0
var mode := 0
var active := true
var slow := false
var looping := true
var elapsed := 0.0
var resolved := false
var damage := 0.0
var slide := 0.0
var locked := false
var axis := 1.0
var spacing := 0.74
var dots: Array[MeshInstance3D] = []
var buttons: Array[Button] = []
var readout := Label.new()
var pulse: MeshInstance3D
var sparks: Array[MeshInstance3D] = []
var ez_tuner: EzClothTuner
const TenPicker = preload("ten_picker.gd")
var ten_picker: TenPicker
var clash := Vector3.ZERO
var gap := INF
const BLADE_WIDTH := 0.030
const BIND := 0.0

func _ready() -> void:
	add_child(arena)
	add_child(body)
	add_child(striker)
	if guard_demo: mode = 1
	add_child(attacker)
	add_child(defender)
	attacker.setup(ORANGE, 1)
	defender.setup(TEAL, -1)
	if attacker.avatar.source.begins_with("ten_") and DisplayServer.get_name() != "headless":
		get_viewport().msaa_3d = Viewport.MSAA_4X
	for i in 2:
		dots.append(arena.ring(0.115, TEAL))
	pulse = arena.ring(0.25, ORANGE)
	pulse.rotation.x = PI / 2
	for i in 9:
		sparks.append(arena.box(Vector3(0.009, 0.10, 0.009), Vector3.ZERO, Color("ffdf89") if i % 2 else Color.WHITE, true))
	_hud()
	var hair_map: Dictionary = {}
	var avatar_map: Dictionary = {}
	if attacker.avatar.hair and attacker.avatar.hair.has_method("apply_preset"):
		hair_map["EVE"] = attacker.avatar.hair
	if defender.avatar.hair and defender.avatar.hair.has_method("apply_preset"):
		hair_map["TACHY"] = defender.avatar.hair
	if not attacker.avatar.hair_materials.is_empty():
		avatar_map["EVE"] = attacker.avatar
	if not defender.avatar.hair_materials.is_empty():
		avatar_map["TACHY"] = defender.avatar
	if not hair_map.is_empty():
		ez_tuner = EzClothTuner.new()
		add_child(ez_tuner)
		ez_tuner.setup(hair_map, false, avatar_map)
	restart()
	print("NM_DEMO_READY ", scene_file_path)

func restart() -> void:
	for actor in [attacker, defender]:
		if actor.avatar.hair: actor.avatar.hair.reset_state()
		if actor.avatar.cloth: actor.avatar.cloth.reset_dynamics()
	contact_time = TEMPO[pattern] if guard_demo else 0.23
	attacker.pattern = pattern if guard_demo else -1
	defender.pattern = attacker.pattern
	defender.guarding_role = true
	pattern_button.text = "P    " + PATTERNS[pattern] + ("    /    AUTO" if cycle else "    /    HOLD")
	elapsed = 0
	resolved = false
	gap = INF
	clash = Vector3.ZERO
	damage = 0
	slide = 0
	locked = false
	balance.reset()
	rest.reset()
	axis = 1.0 if direction % 2 == 0 else -1.0
	attacker.set_facing(axis)
	defender.set_facing(-axis if direction < 2 else axis)
	spacing = 1.0 if mode != 0 else 0.74
	attacker.position.x = -spacing * axis
	defender.position.x = spacing * axis
	_update_pose()
	body.setup(defender.world_points())
	striker.setup(attacker.world_points())
	for part in body.parts.values(): part.freeze = not (active and defense_nm)
	for part in striker.parts.values(): part.freeze = not (active and attack_nm and mode != 0)
	roles.text = "A   ATTACKER  %s        B   DEFENDER  %s" % [
		("ON" if active and attack_nm else "OFF") if mode else "FREE HIT",
		"ON" if active and defense_nm else "OFF"]

func _physics_process(dt: float) -> void:
	simulate(dt)

func simulate(dt: float) -> void:
	advance(dt)
	if active and attack_nm and mode != 0:
		striker.drive(attacker.world_points(), dt)
		if elapsed > contact_time + BIND: attacker.apply_simulation(striker.output())
	if active and defense_nm:
		body.drive(defender.world_points(), dt)
		if mode == 0 or elapsed > contact_time + BIND: defender.apply_simulation(body.output())

	for actor in [attacker, defender]:
		var skin = actor.avatar
		if skin.hair:
			skin.hair.tick(skin.rig.global_transform * skin.rig.get_bone_global_pose(skin.bones.Head), dt)

func _clash() -> bool:
	var edges := Geometry3D.get_closest_points_between_segments(
		attacker.edge_point(0.16), attacker.edge_point(1.16),
		defender.edge_point(0.16), defender.edge_point(1.16))
	gap = edges[0].distance_to(edges[1])
	if gap > BLADE_WIDTH + 0.001: return false
	clash = (edges[0] + edges[1]) * 0.5
	return true

func advance(dt: float) -> void:
	elapsed += dt
	var age := elapsed - contact_time
	if age >= 0 and not resolved:
		if mode != 0:
			_update_pose()
			if not _clash():
				if looping and elapsed >= 2.45: restart()
				return
		resolved = true
		damage = 3.0 if mode == 0 else 3.0 * 0.08
		if active and attack_nm and mode != 0:
			var counter := Vector3.LEFT * axis
			var strength := 0.53 if mode == 1 else 0.25
			rest.hit(counter, strength)
			striker.hit(counter, strength)
		if active and defense_nm:
			var reaction := Vector3(axis, 0, 0.12 if direction < 2 else -0.12)
			body.hit(reaction, [1.0, 0.35, 1.4][mode])
			balance.hit(reaction, [1.0, 0.35, 1.4][mode])
	locked = mode == 2 and age >= 0 and age < 1.0
	if resolved:
		var t := clampf((age - BIND) / (0.52 - BIND) if mode == 2 else age / REACT, 0, 1)
		slide = [0.36, 0.0, 0.925][mode] * t * (2 - t)
		defender.position.x = (spacing + slide) * axis
		rest.tick(clampf(age - BIND, 0, dt), get_world_3d().direct_space_state, attacker.position)
		balance.tick(clampf(age - (BIND if mode else 0.0), 0, dt), get_world_3d().direct_space_state, defender.position)
	_update_pose()
	if looping and elapsed >= 2.45:
		if guard_demo and cycle: pattern = (pattern + 1) % PATTERNS.size()
		restart()

func _update_pose() -> void:
	var progress := minf(elapsed / (contact_time + 0.28), 1)
	var contact_age := maxf(0, elapsed - contact_time - BIND) if resolved else 0.0
	var rebound := 0.0
	var release := 0.0
	var depth := 0.0
	if mode != 0:
		progress = minf(elapsed / contact_time, 1.0) * 0.42
		depth = 0.11 * (1.0 - smoothstep(0.09, contact_time, elapsed) + smoothstep(0, 0.10, contact_age))
		if mode == 1:
			release = smoothstep(0.06, 0.43, contact_age)
		else:
			progress = lerpf(progress, 1.0, smoothstep(0, 0.31, contact_age))
		if active and attack_nm:
			rebound = (1.0 - pow(1.0 - minf(contact_age / 0.082, 1.0), 2.0)) * (1.0 - smoothstep(0.105, 0.39, contact_age))
			if mode == 2: rebound *= 0.32
	if guard_demo:
		var phase := minf(elapsed / contact_time, 1.0)
		attacker.approach = phase
		defender.approach = phase
		attacker.after = contact_age
		defender.after = contact_age
		attacker.crush = mode == 2
		defender.crush = mode == 2
	attacker.pose(rest.hips, rest.lean, rest.feet, false, progress, elapsed, rebound, 0.0, depth, release)
	var parry := 0.0
	if mode == 1 and active and defense_nm:
		parry = smoothstep(0.0, 0.044, contact_age) * (1.0 - smoothstep(0.075, 0.34, contact_age))
	var block := 1.0 if mode else 0.0
	if mode == 2:
		block = 1.0 - smoothstep(0.0, 0.15, contact_age) + smoothstep(0.81, 0.955, contact_age)
	var catch_weight := smoothstep(0.15, 0.92, elapsed / contact_time) * (1.0 - smoothstep(0.21, 0.53, contact_age))
	defender.pose(balance.hips, balance.lean, balance.feet, block > 0.5, 0, elapsed, parry, block, -BLADE_WIDTH if mode else 0.0, 0.0, catch_weight)
	_show_contact()

func _show_contact() -> void:
	for i in 2:
		dots[i].position = defender.position + balance.feet[i]
		dots[i].position.y = 0.012
		dots[i].material_override.albedo_color = ORANGE if balance.feet[i].y > 0.025 else TEAL
	var age := elapsed - contact_time
	pulse.visible = resolved and age < (0.075 if mode else 0.13)
	pulse.position = clash if mode else defender.position + Vector3(-0.27 * axis, 1.38, 0.31)
	pulse.scale = Vector3.ONE * maxf(0.1, 0.15 + age * 6)
	for i in sparks.size():
		var ray := sparks[i]
		ray.visible = mode != 0 and resolved and age < 0.14
		if ray.visible:
			var heading := float(i) * TAU / sparks.size()
			ray.rotation.z = heading
			ray.position = clash + ray.basis.y * (0.045 + age * (1.5 + i % 3)) + Vector3.BACK * 0.035
			ray.scale.y = 1.0 - age / 0.14
	readout.text = "%s   /   %s\n%.2f dmg     %04.1f cm push     %04.1f cm step" % [
		"LOCKED" if locked else ("GUARD" if mode else "OPEN"), ("REACT   /   " if resolved and age < REACT else "") + balance.phase.to_upper(),
		damage, slide * 100, balance.distance * 100]

func _hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	if attacker.avatar.cloth and defender.avatar.cloth:
		ten_picker = TenPicker.new()
		layer.add_child(ten_picker)
		ten_picker.setup([attacker, defender])
		ten_picker.changed.connect(restart)
	var title := Label.new()
	title.text = "GUARD LAB" if guard_demo else "OVER SMASH"
	title.position = Vector2(38, 24)
	title.add_theme_font_size_override("font_size", 32)
	layer.add_child(title)
	var sub := Label.new()
	sub.text = "MOTION STUDIO    /    NM   •   01"
	sub.position = Vector2(40, 70)
	sub.modulate = TEAL
	layer.add_child(sub)
	layer.add_child(pattern_button)
	pattern_button.visible = guard_demo
	if guard_demo:
		pattern_button.position = Vector2(720, 573)
		pattern_button.custom_minimum_size = Vector2(388, 42)
		pattern_button.focus_mode = Control.FOCUS_NONE
		pattern_button.pressed.connect(_choose_pattern.bind(-1))
	roles.position = Vector2(40, 584)
	roles.modulate = ORANGE
	layer.add_child(roles)
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	readout.position = Vector2(540, 33)
	readout.size.x = 570
	readout.add_theme_font_size_override("font_size", 18)
	layer.add_child(readout)
	var row := HBoxContainer.new()
	row.position = Vector2(40, 625)
	row.add_theme_constant_override("separation", 8)
	layer.add_child(row)
	for i in 6:
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(172, 52)
		b.pressed.connect(_action.bind(i))
		var style := StyleBoxFlat.new()
		style.bg_color = Color("14283e") if i != 0 else TEAL
		style.set_corner_radius_all(7)
		b.add_theme_stylebox_override("normal", style)
		if i == 0:
			b.add_theme_color_override("font_color", Color("0e1b2c"))
		row.add_child(b)
		buttons.append(b)
	_labels()

func _labels() -> void:
	var names := ["Space   Strike", "M   " + MODES[mode], "D   " + ANGLES[direction],
		"N   NM " + (("ON" if attack_nm and defense_nm else "MIX") if active else "OFF"), "S   0.25x" if slow else "S   1.00x",
		"L   Loop " + ("ON" if looping else "OFF")]
	for i in 6:
		buttons[i].text = names[i]

func _action(i: int) -> void:
	match i:
		1:
			mode = (3 - mode) if guard_demo else (mode + 1) % 3
			if mode != 0: direction %= 2
		2:
			direction = (direction + 1) % (2 if guard_demo else 4)
			if direction >= 2: mode = 0
		3:
			active = not (active and attack_nm and defense_nm)
			attack_nm = true
			defense_nm = true
		6, 7:
			if not active:
				attack_nm = false
				defense_nm = false
				active = true
			if i == 6: attack_nm = not attack_nm
			else: defense_nm = not defense_nm
			active = attack_nm or defense_nm
		4:
			slow = not slow
			Engine.time_scale = 0.25 if slow else 1.0
		5: looping = not looping
	if i < 4 or i >= 6: restart()
	_labels()

func _choose_pattern(choice: int) -> void:
	cycle = choice == -2
	if not cycle:
		pattern = (pattern + 1) % 3 if choice == -1 else choice
	restart()

func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_T and ez_tuner:
			ez_tuner.toggle_panel()
			return
		if event.keycode == KEY_V and ez_tuner:
			ez_tuner.toggle_overlay()
			return
		if guard_demo:
			var choice := [KEY_C, KEY_P, KEY_1, KEY_2, KEY_3].find(event.keycode)
			if choice >= 0:
				_choose_pattern(choice - 2)
				return
		var i := [KEY_SPACE, KEY_M, KEY_D, KEY_N, KEY_S, KEY_L, KEY_A, KEY_B].find(event.keycode)
		if i >= 0: _action(i)

func _exit_tree() -> void:
	if slow: Engine.time_scale = 1.0
