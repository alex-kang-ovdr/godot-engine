extends "duel.gd"

const CUTS := ["MEN", "KOTE", "DO"]
const SERIES := [[0,2,1], [1,0,2], [2,0,0]]
const BEATS := ["OPENING", "COUNTER", "RETURN"]
var contacts: Array[Dictionary] = []
var beat := 0
var start := 0.0
var strike := 0
var failed := false
var travel := 0.0
var response_start := -1.0

# Each bind leaves both fighters at a new point along the same attack line.
# The next counter reverses the leading foot without resetting either root.
func _step(actor: Fighter, advancing: bool, phase: float, age: float) -> void:
	var distance: float = [0.36, 0.285, 0.325][strike]
	var step_dir := axis * (-1.0 if beat == 1 else 1.0)
	var first := smoothstep(.16 if advancing else .28, .91, phase)
	var follow := smoothstep(-.018, .182, age)
	var weight := smoothstep(.23 if advancing else .34, 1.0, phase)
	var offset := step_dir * distance
	var shift := offset * weight
	# Take up the remaining load at contact without moving the planted foot.
	var root_shift := travel + shift
	actor.position.x += root_shift - actor.step_shift
	actor.step_shift = root_shift
	var front := first if advancing else follow
	var rear := follow if advancing else first
	actor.foot_offsets[0] = Vector3(offset * (rear - weight), .012 * sin(PI * rear), 0)
	actor.foot_offsets[1] = Vector3(offset * (front - weight), (.036 if advancing else .012) * sin(PI * front), 0)
	actor.lowering = .042 * sin(PI * weight) + .024 * (first - follow)
	if actor == defender and mode == 2 and beat == 2 and slide > 0.0:
		# Three rapid backward steps catch the sliding body. The game still
		# owns the slide; each support foot stays fixed on its own half-step.
		var count := slide * 3.0 / .925
		var n := minf(floorf(count), 2.0)
		var t := count - n
		for i in 2:
			var swing := smoothstep(.0, .5, t) if i == 0 else smoothstep(.5, 1.0, t)
			actor.foot_offsets[i] = Vector3(axis * (swing - t) * .925 / 3.0, .047 * sin(PI * swing), 0)
		actor.lowering = .048 * sin(PI * t) + .035 * sin(PI * count / 3.0)


func _labels() -> void:
	super()
	buttons[0].text = "Space   Replay"
	buttons[1].text = "M   " + ("Break finish" if mode == 2 else "Guard finish")
	buttons[2].text = "D   Mirror"

func restart() -> void:
	contacts.clear()
	travel = 0.0
	response_start = -1
	for actor in [attacker, defender]:
		actor.step_shift = 0.0
		actor.stepping = true
	failed = false
	beat = 0
	start = 0.0
	strike = SERIES[pattern][0]
	attacker.transition = 1.0
	defender.transition = 1.0
	super()
	pattern_button.text = "P   " + sequence_name() + ("   /   AUTO" if cycle else "   /   HOLD")
	roles.text = "A   %s  %s       B   %s  %s" % [
		_fighter_label(attacker), "ON" if active and attack_nm else "OFF",
		_fighter_label(defender), "ON" if active and defense_nm else "OFF"]

func _fighter_label(actor) -> String:
	if TenPicker.NAMES.has(actor.avatar.source):
		return "TEN " + TenPicker.NAMES[actor.avatar.source].to_upper()
	if actor.avatar.source == "eve": return "EVE"
	if actor.avatar.source == "tachy": return "TACHY"
	if actor.avatar.source == "Nutty001": return "NUTTY"
	return "AMBER"

func sequence_name() -> String:
	var moves := PackedStringArray()
	for index in SERIES[pattern]: moves.append(CUTS[index])
	return "  >  ".join(moves)

func _handoff() -> void:
	# Carry both grips and the end of the parry into the next cut. The
	# bodies, joint velocities and world roots survive the change of roles.
	attacker.begin_transition()
	defender.begin_transition()
	travel = attacker.step_shift
	start = elapsed
	beat += 1
	strike = SERIES[pattern][beat]
	contact_time = start + float(TEMPO[strike]) + 0.045
	resolved = false

func advance(dt: float) -> void:
	elapsed += dt
	if looping and elapsed >= 3.15:
		if cycle: pattern = (pattern + 1) % 3
		restart()
		return
	if failed: return
	if resolved and beat < 2 and elapsed - contact_time >= 0.235:
		_handoff()
	var age := elapsed - contact_time
	if age >= 0.0 and not resolved:
		_update_pose()
		if not _clash():
			failed = true
			readout.text = "MISS   /   Exchange stopped"
			return
		resolved = true
		response_start = elapsed
		contacts.append({"time": elapsed, "gap": gap, "point": clash, "reversed": beat == 1})
		damage += 0.24
		var crush := mode == 2 and beat == 2
		var recoil := 0.25 if crush else 0.53
		var brace := 1.58 if crush else 0.35
		if active and attack_nm:
			rest.hit(Vector3.LEFT * axis, brace if beat == 1 else recoil)
			striker.hit(Vector3.LEFT * axis, brace if beat == 1 else recoil)
		if active and defense_nm:
			balance.hit(Vector3.RIGHT * axis, recoil if beat == 1 else brace)
			body.hit(Vector3.RIGHT * axis, recoil if beat == 1 else brace)
	locked = beat == 2 and mode == 2 and resolved and age < 1.0
	if resolved and beat == 2 and mode == 2:
		var t := clampf((age - BIND) / (0.52 - BIND), 0, 1)
		slide = 0.925 * t * (2 - t)
		defender.position.x = (spacing + slide) * axis + defender.step_shift
	var step := clampf(age - BIND, 0, dt) if resolved else dt
	rest.tick(step, get_world_3d().direct_space_state, attacker.position)
	balance.tick(step, get_world_3d().direct_space_state, defender.position)
	_update_pose()

func _update_pose() -> void:
	var phase := clampf((elapsed - start) / (contact_time - start), 0, 1)
	var after := maxf(0.0, elapsed - response_start) if resolved else 0.0
	var crush := beat == 2 and mode == 2
	for actor in [attacker, defender]:
		var amber: bool = actor == attacker
		var blocking: bool = amber == (beat == 1)
		_step(actor, not blocking, phase, elapsed - contact_time)
		var state: Balance = rest if amber else balance
		var enabled := active and (attack_nm if amber else defense_nm)
		actor.pattern = strike
		actor.guarding_role = blocking
		actor.approach = phase
		actor.after = after
		actor.crush = crush
		actor.transition = smoothstep(0.0, 0.53, phase) if beat else 1.0
		# Retarget the counter only when fighters have different hip/torso heights.
		actor.height_correction = 0.0
		if beat == 1 and not (attacker.avatar.is_bip001 and defender.avatar.is_bip001):
			actor.height_correction = (-0.21 if amber else 0.23) * smoothstep(.25,.97,phase) * (1.0 - smoothstep(.14,.54,after))
		var brace := smoothstep(.15,.92,phase) * (1.0 - smoothstep(.21,.53,after))
		var block := 1.0 if blocking else 0.0
		if crush and blocking: block -= smoothstep(0,.15,after) - smoothstep(.81,.955,after)
		var response := 0.0
		if enabled:
			if not blocking:
				response = (1.0 - pow(1.0 - minf(after / .082, 1.0), 2.0)) * (1.0 - smoothstep(.105,.39,after)) * (0.32 if crush else 1.0)
			elif not crush:
				response = smoothstep(0,.044,after) * (1.0 - smoothstep(.075,.34,after))
		var depth := -BLADE_WIDTH if blocking else 0.11 * (1.0 - smoothstep(.32,1,phase) + smoothstep(0,.1,after))
		# Guide both grips back onto the line before the next bind.
		var carry := 1.0 - smoothstep(.42, .94, phase) if beat and not resolved else 1.0
		var lean := state.lean * carry
		if crush and blocking and enabled:
			# A short extension followed by a forward catch during the last step.
			var kick := (1.0 - exp(-after * 42.0)) * exp(-after * 7.0)
			lean.x += axis * (0.21 * kick - 0.065 * sin(PI * clampf((after - .22) / .40, 0, 1)))
		actor.pose(Vector3.UP.lerp(state.hips, carry), lean, state.feet, block > .5, 0, elapsed, response, block, depth, 0, brace)
	_show_contact()
	for i in 2:
		var ankle: Vector3 = defender.points["LeftFoot" if i == 0 else "RightFoot"]
		dots[i].position = defender.position + Vector3(ankle.x, .012, ankle.z)
		dots[i].material_override.albedo_color = ORANGE if defender.foot_offsets[i].y > .017 else TEAL
	readout.text = "%d / 3    %s    %s\n%s    /    %d binds" % [beat + 1, BEATS[beat], CUTS[strike], _fighter_label(defender if beat == 1 else attacker), contacts.size()]
