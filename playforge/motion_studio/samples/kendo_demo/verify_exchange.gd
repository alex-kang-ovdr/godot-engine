extends SceneTree

# Run headless with --fixed-fps 60. Advance both physics rigs once per engine tick.
const DT := 1.0 / 60.0
const TOLERANCE := 0.001
var errors := 0
var max_wrist_error := 0.0
var wrist_checks := 0

func inspect_ten_grip(actor) -> void:
	if not actor.avatar.source.begins_with("ten_"):
		return
	var rig: Skeleton3D = actor.avatar.rig
	for i in 2:
		var key := "LeftHand" if i == 0 else "RightHand"
		var wrist := rig.to_global(rig.get_bone_global_pose(actor.avatar.bones[key]).origin)
		var grip: Vector3 = actor._blade.to_global(Vector3.UP * actor.GRIPS[i])
		var deviation := absf(wrist.distance_to(grip) - 0.032)
		max_wrist_error = maxf(max_wrist_error, deviation)
		wrist_checks += 1

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok:
		errors += 1
		push_error(message)

func inspect_contacts(events: Array, baseline: Array, label: String) -> void:
	check(events.size() == 3, "%s contacts=%d" % [label, events.size()])
	var previous := 0.0
	for i in events.size():
		var event: Dictionary = events[i]
		var name := "%s contact %d" % [label, i + 1]
		check(event.reversed == (i == 1), name + " wrong attacking side")
		check(event.time > previous and event.time <= 3.0, name + " invalid time")
		check(absf(event.gap - 0.03) <= TOLERANCE, name + " blades missed")
		check(event.point.is_finite(), name + " invalid contact point")
		previous = event.time
		if i < baseline.size():
			var ref: Dictionary = baseline[i]
			check(is_equal_approx(event.time, ref.time), name + " timing changed with NM")
			check(absf(event.gap - ref.gap) <= TOLERANCE, name + " separation changed with NM")
			check(event.point.distance_to(ref.point) <= TOLERANCE, name + " contact moved with NM")

func run() -> void:
	var game := preload("exchange.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.looping = false
	await physics_frame
	for pattern in 3:
		for direction in 2:
			for mode in [1, 2]:
				var baseline := []
				for active in [false, true]:
					game.pattern = pattern
					game.direction = direction
					game.mode = mode
					game.active = active
					game.restart()
					var label := "pattern=%d direction=%d mode=%d NM=%s" % [pattern, direction, mode, active]
					check(game.contacts.is_empty(), label + " stale contacts after restart")
					for tick in 180:
						await physics_frame
						game.simulate(DT)
						inspect_ten_grip(game.attacker)
						inspect_ten_grip(game.defender)
					inspect_contacts(game.contacts, baseline, label)
					if not active:
						baseline = game.contacts.duplicate(true)
					check(is_equal_approx(game.slide, 0.925 if mode == 2 else 0.0), label + " unexpected slide")
					print(label, " contacts=", game.contacts.size(), " slide=", game.slide)
	game.direction = 0
	game.mode = 1
	game.restart()
	game.defender.position.x += 4.0
	for tick in 180:
		await physics_frame
		game.simulate(DT)
	check(game.contacts.is_empty(), "A missed opening strike triggered a clash or counter")
	check(is_zero_approx(game.damage) and is_zero_approx(game.slide), "Miss caused damage or displacement")
	if wrist_checks:
		print("TEN wrist checks=", wrist_checks, " max_error_m=", max_wrist_error)
		check(max_wrist_error < TOLERANCE, "Wrist-to-hilt distance drifted")
	print("Exchange regression errors=", errors)
	quit(1 if errors else 0)
