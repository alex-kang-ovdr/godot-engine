extends SceneTree

# Run with --headless --fixed-fps 60. Coordinates are in metres.
const DT := 1.0 / 60.0
const START_THRESHOLD := 0.015
const MIN_TRAVEL := 0.15
var errors := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok:
		errors += 1
		push_error(message)

func feet(actor) -> Vector2:
	var points: Dictionary = actor.world_points()
	return Vector2(points.RightFoot.x, points.LeftFoot.x)

func inspect(samples: Array, facing: float, advancing: bool, label: String) -> void:
	var start: Vector2 = samples.front()
	var first := -1
	var separation := INF
	for sample: Vector2 in samples:
		separation = minf(separation, (sample.x - sample.y) * facing)
		if first == -1:
			var delta := (sample - start).abs()
			var right := delta.x > START_THRESHOLD
			var left := delta.y > START_THRESHOLD
			if right or left:
				first = 2 if right and left else (0 if right else 1)
	var travel: Vector2 = (samples.back() - start) * facing * (1.0 if advancing else -1.0)
	var lead := 0 if advancing else 1
	check(first == lead, "%s expected lead=%d actual=%d" % [label, lead, first])
	check(separation > 0, "%s crossed feet, minimum spacing %.3f" % [label, separation])
	check(minf(travel.x, travel.y) > MIN_TRAVEL, "%s incomplete step %s" % [label, travel])
	print(label, " lead=", first, " travel_RL=", travel, " min_spacing=", separation)

func run() -> void:
	var game := preload("exchange.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.looping = false
	game.mode = 1
	await physics_frame
	for pattern in 3:
		for direction in 2:
			for active in [false, true]:
				game.pattern = pattern
				game.direction = direction
				game.active = active
				game.restart()
				var label := "pattern=%d direction=%d NM=%s" % [pattern, direction, active]
				var beat := 0
				var a := [feet(game.attacker)]
				var b := [feet(game.defender)]
				for tick in 180:
					await physics_frame
					game.simulate(DT)
					if beat != game.beat:
						inspect(a, game.axis, beat != 1, label + " Amber beat=%d" % beat)
						inspect(b, -game.axis, beat == 1, label + " Nutty beat=%d" % beat)
						check(game.beat == beat + 1, label + " skipped beat")
						beat = game.beat
						# Use the previous tick as the origin before the role change.
						a = [a.back()]
						b = [b.back()]
					a.append(feet(game.attacker))
					b.append(feet(game.defender))
				inspect(a, game.axis, beat != 1, label + " Amber beat=%d" % beat)
				inspect(b, -game.axis, beat == 1, label + " Nutty beat=%d" % beat)
				check(beat == 2 and game.contacts.size() == 3, label + " incomplete exchange")
	print("Footwork regression errors=", errors)
	quit(1 if errors else 0)
