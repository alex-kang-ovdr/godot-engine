extends SceneTree

func _initialize():
	run.call_deferred()

var failures := 0
func check(ok: bool, label: String):
	if not ok:
		failures += 1
		push_error(label)

func run():
	var game := preload("exchange.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.looping = false
	await physics_frame
	if not game.ten_picker:
		push_error("TEN picker missing")
		quit(1)
		return
	var count := 0
	for side in 2:
		var menu: OptionButton = game.ten_picker.choices[side]
		var actor = [game.attacker, game.defender][side]
		var other = [game.defender, game.attacker][side]
		for idx in menu.item_count:
			if menu.is_item_separator(idx): continue
			var role = menu.get_item_metadata(idx)
			var previous = other.avatar
			menu.select(idx)
			menu.item_selected.emit(idx)
			check(actor.avatar.source == role and other.avatar == previous, "Wrong role " + str(role))
			var cloth = actor.avatar.cloth
			check(cloth.active and cloth.get_chain_count() > 0, "Cloth not running")
			game.restart()
			var rig: Skeleton3D = actor.avatar.rig
			var bones := []
			for b in rig.get_bone_count():
				if rig.get_bone_name(b).begins_with("KP_"):
					bones.append(b)
			var peak := 0.0
			var outfit_peak := 0.0
			for i in 105:
				await physics_frame
				game.simulate(1.0/60.0)
				if i % 7 != 0: continue
				for b in bones: rig.reset_bone_pose(b)
				cloth.step_simulation(1.0/60.0)
				for b in bones:
					var angle := rig.get_bone_pose_rotation(b).angle_to(rig.get_bone_rest(b).basis.get_rotation_quaternion())
					check(is_finite(angle), "Invalid cloth pose")
					peak = maxf(peak, angle)
					if not "Hair" in rig.get_bone_name(b): outfit_peak = maxf(outfit_peak, angle)
			check(peak > 0.001, "No secondary motion " + role)
			if idx <= 8: check(outfit_peak > 0.001, "No garment motion " + role)
			check(game.contacts.size() == 3, "Incomplete exchange " + role)
			print("SIDE ",side," ",role," chains=",cloth.get_chain_count()," peak=",peak," outfit=",outfit_peak)
			count += 1
	var button: Button = game.ten_picker.get_node("Cloth")
	button.pressed.emit()
	check(not game.attacker.avatar.cloth.active and not game.defender.avatar.cloth.active, "Cloth OFF failed")
	button.pressed.emit()
	check(game.attacker.avatar.cloth.active and game.defender.avatar.cloth.active, "Cloth ON failed")
	check(count == 24, "Expected 12 choices on both sides")
	print("TEN verified=", count, " errors=", failures)
	quit(1 if failures else 0)

