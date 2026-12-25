extends SceneTree

const Lab = preload("res://demo/cutting_lab.tscn")
const DT := 1.0 / 60.0
var lab
var errors := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1

func prepare() -> void:
	lab.load_actor("shogun")
	lab.yaw = 0.95
	lab.height = 0.85
	lab.span = 1.15
	lab.update_camera()
	lab.set_wind([4.0, 90.0, 25.0, 0.0, 4.2])
	lab.choose_tool(4)
	for i in 20: lab._physics_process(DT)

func tip_height() -> float:
	var total := 0.0
	var count := 0
	for sid in lab.actor.get_cut_strip_count():
		var strip: Dictionary = lab.actor.get_cut_strip(sid)
		if not strip.is_waist: continue
		total += lab.hair_cut.center(sid, strip.rows - 1).y
		count += 1
	return total / count

func run() -> void:
	root.size = Vector2i(1440,900)
	lab = Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	await process_frame
	prepare()
	for i in 100: lab._physics_process(DT)
	var dry := tip_height()
	prepare()
	var hit := false
	for sid in lab.actor.get_cut_strip_count():
		var strip: Dictionary = lab.actor.get_cut_strip(sid)
		if not strip.is_waist: continue
		var p: Vector2 = lab.camera.unproject_position(lab.hair_cut.center(sid, strip.rows - 2))
		var target: Dictionary = lab.suit.impact(lab.camera, p)
		if target.is_empty() or lab.actor.wet_cloth_target(target.pins) != "waist": continue
		hit = lab.water.press(lab.camera, p)
		if hit: break
	check(hit, "water missed simulated waist")
	lab.water.held = false
	for i in 100:
		lab._physics_process(DT)
		if i == 19: check(lab.actor.waist_wetness == 0.0, "early wetness")
		check(lab.actor.last_layered_inv() == 0, "layer inversion")
	var drop := dry - tip_height()
	print("WAIST dry_y=", dry, " wet_y=", tip_height(), " drop=", drop, " load=", lab.actor.model.cloak_cloth.acceleration)
	check(drop > 0.001, "wet waist did not droop")
	check(lab.actor.waist_wetness == 1.0, "expected wet waist")
	lab.water.advance(2.6, false)
	check(lab.actor.waist_wetness == 1.0, "four-second hold")
	lab.water.advance(3.1, false)
	check(absf(lab.actor.waist_wetness - 0.5) < 0.01, "midpoint at seven seconds")
	lab.water.advance(3.1, false)
	check(lab.actor.waist_wetness == 0.0, "dry after ten seconds")
	lab.reset()
	check(lab.actor.waist_wetness == 0.0, "reset")
	lab.load_actor("eve")
	lab.framing(false)
	lab.choose_tool(4)
	for i in 20: lab._physics_process(DT)
	var tie_solver = lab.tie.ten.solver
	var dry_mass: float = tie_solver.get_particle_mass(4)
	var center: Vector2 = lab.camera.unproject_position(lab.tie.center_world(0.5))
	check(lab.water.press(lab.camera,center) and lab.water._aim.has("tie_row"),"tie spray missed")
	lab.water.held = false
	for i in 40: lab._physics_process(DT)
	check(lab.tie.wetness == 1.0 and lab.water.hair_wet.wet == 0.0,"tie spray isolation")
	check(dry_mass > 0 and is_equal_approx(tie_solver.get_particle_mass(4), dry_mass*1.75), "tie native wet mass")
	check(is_equal_approx(tie_solver.get_standard_rest_scale(),0.97), "tie wet Standard shrink")
	check(lab.tie.ten.solver == tie_solver,"tie solver recreated on wetting")
	lab.water.advance(6.67,false)
	check(absf(lab.tie.wetness-0.5) < 0.01,"tie drying midpoint")
	lab.water.advance(3.1,false)
	check(lab.tie.wetness == 0.0,"tie dry")
	lab.tie.advance(DT)
	check(is_equal_approx(tie_solver.get_particle_mass(4),dry_mass), "tie native dry mass")
	check(is_equal_approx(tie_solver.get_standard_rest_scale(),1.0), "tie dry Standard restore")
	print("WET CLOTH errors=", errors)
	quit(1 if errors else 0)
