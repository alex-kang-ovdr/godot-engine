extends SceneTree

func _initialize(): run.call_deferred()

func run():
	var match_game = preload("res://examples/tennis/web/match.gd").new()
	root.add_child(match_game)
	match_game.set_physics_process(false)
	match_game.rules.points = [2,1]
	match_game.command(["compare"])
	for mode in ["reference","native"]:
		match_game.command([mode])
		for id in ["power","slice","lob","smash"]:
			match_game.command([id])
			var hit := false
			for tick in 400:
				match_game.advance_tick()
				if match_game.drill.is_empty(): break
				if match_game.hitter==0 and not hit:
					hit = true
					var shot: Dictionary = match_game.shot
					if not shot.same or shot.max_cm>.1 or (id=="lob" and shot.land<120) or (id=="smash" and match_game.swing!="Smash" and not match_game.drill_result.begins_with("Smash")) or (id=="slice" and "Slice" not in match_game.drill_result):
						printerr("Wrong shot ",id," ",match_game.drill_result," ",match_game.comparison)
						quit(1)
						return
			print(mode," ",id," ",match_game.drill_result," ",match_game.comparison)
			if not hit or match_game.rules.points!=[2,1] or match_game.phase!="READY":
				printerr("Drill failed ",id)
				quit(1)
				return
	match_game.command(["auto"])
	for i in 140: match_game.advance_tick()
	var old: Vector3 = match_game.court.ball.position
	var time: int = match_game.timer
	match_game.command(["replay"])
	for view in ["low","top","impact","baseline"]:
		match_game.command([view])
		match_game.command(["step"])
		if match_game.court.view!=view or not match_game.frozen or match_game.court.ball.position==old:
			printerr("Replay camera ",view)
			quit(1)
			return
	match_game.command(["live"])
	if match_game.frozen or match_game.timer!=time or match_game.court.ball.position!=old:
		printerr("Replay restore")
		quit(1)
		return
	print("Replay, camera, tick and live restore OK")
	quit()
