extends SceneTree

# Headless Simulation & Assertion Runner (`ms sim <id> --steps ... --expect ...`).
# Executes v6 authoring characters or cooked .character.res binaries without GUI.

const Builder := preload("res://addons/motion_studio/map_builder.gd")

func _initialize() -> void:
	run.call_deferred()

func _lowest_foot_y(skel: Skeleton3D) -> float:
	if not is_instance_valid(skel):
		return 0.0
	var min_y := 999.0
	for bi in skel.get_bone_count():
		var bn := skel.get_bone_name(bi).to_lower()
		if "foot" in bn or "ankle" in bn or "toe" in bn:
			var wy: float = (skel.global_transform * skel.get_bone_global_pose(bi)).origin.y
			min_y = minf(min_y, wy)
	if min_y > 900.0 and skel.get_bone_count() > 0:
		for bi in skel.get_bone_count():
			var wy: float = (skel.global_transform * skel.get_bone_global_pose(bi)).origin.y
			min_y = minf(min_y, wy)
	return min_y if min_y < 900.0 else 0.0

func run() -> void:
	var t0 := Time.get_ticks_msec()
	create_timer(30.0).timeout.connect(func():
		printerr("SIM_TIMEOUT")
		quit(1))
	var char_arg := ""
	var steps_raw := "play,wait:6"
	var expect_raw := ""
	var use_cooked := false
	for a_v in OS.get_cmdline_user_args():
		var a := str(a_v)
		if a.begins_with("--char="):
			char_arg = a.trim_prefix("--char=").strip_edges()
		elif a.begins_with("--steps="):
			steps_raw = a.trim_prefix("--steps=")
		elif a.begins_with("--expect="):
			expect_raw = a.trim_prefix("--expect=")
		elif a == "--cooked":
			use_cooked = true

	if char_arg == "":
		printerr("SIM_ERR missing --char=<stem_or_id>")
		quit(1)
		return

	var stem := char_arg.trim_suffix(".character.json").trim_suffix(".json")
	var world := Node3D.new()
	root.add_child(world)
	var b := Builder.new()
	b.add_floor(world)
	b.add_light(world)
	b.add_camera(world)

	var ok_load := false
	if use_cooked:
		var cid := stem if stem.begins_with("char_") else ("char_" + stem.to_lower())
		var cres_path := "res://.cooked/Characters/%s.character.res" % cid
		ok_load = b.load_cooked_character(world, cres_path)
	else:
		var v6_path := "res://Content/Characters/%s.character.json" % stem
		var lv6: Dictionary = b.load_v6_character(world, v6_path)
		ok_load = bool(lv6.get("ok", false))

	if not ok_load or not is_instance_valid(b.actor):
		var fail_out := {"ok": false, "char": char_arg, "error": "load failed: " + b.error}
		print("SIM_RESULT_JSON ", JSON.stringify(fail_out))
		quit(1)
		return

	await process_frame
	for tok_v in steps_raw.split(",", false):
		var tok := str(tok_v).strip_edges()
		if tok == "play":
			b.actor.start()
		elif tok == "stop":
			b.actor.stop()
		elif tok.begins_with("wait:"):
			var n_frames := maxi(1, int(tok.trim_prefix("wait:")))
			for _i in n_frames:
				await physics_frame
		elif tok.begins_with("event:"):
			var ev_name := tok.trim_prefix("event:")
			b.actor.raise_live_event(ev_name)
		elif tok.begins_with("key_down:"):
			b.actor.set_key(tok.trim_prefix("key_down:"), true)
		elif tok.begins_with("key_up:"):
			b.actor.set_key(tok.trim_prefix("key_up:"), false)
		elif tok.begins_with("set_var:"):
			var kv := tok.trim_prefix("set_var:").split("=", true, 1)
			if kv.size() == 2:
				var raw_v := str(kv[1]).strip_edges()
				var parsed_v: Variant = raw_v
				if raw_v == "true": parsed_v = true
				elif raw_v == "false": parsed_v = false
				elif raw_v.is_valid_float(): parsed_v = float(raw_v)
				b.actor.set_variable(str(kv[0]), parsed_v)

	var skel := b.actor.get_node_or_null(b.skeleton_path) as Skeleton3D
	var cur_state := str(b.actor.state)
	var cur_tick := int(b.actor.tick)
	var foot_y := _lowest_foot_y(skel)
	var pos: Vector3 = b.actor.global_position
	var failed_checks: Array[String] = []

	for exp_v in expect_raw.split(",", false):
		var exp_s := str(exp_v).strip_edges()
		if exp_s == "":
			continue
		if exp_s.begins_with("state=="):
			var target_s := exp_s.trim_prefix("state==")
			if cur_state != target_s:
				failed_checks.append("expected state=='%s', got '%s'" % [target_s, cur_state])
		elif exp_s.begins_with("state!="):
			var bad_s := exp_s.trim_prefix("state!=")
			if cur_state == bad_s:
				failed_checks.append("expected state!='%s'" % bad_s)
		elif exp_s.begins_with("foot_y>="):
			var lo := float(exp_s.trim_prefix("foot_y>="))
			if foot_y < lo:
				failed_checks.append("expected foot_y>=%.4f, got %.4f" % [lo, foot_y])
		elif exp_s.begins_with("foot_y<="):
			var hi := float(exp_s.trim_prefix("foot_y<="))
			if foot_y > hi:
				failed_checks.append("expected foot_y<=%.4f, got %.4f" % [hi, foot_y])
		elif exp_s.begins_with("tick>="):
			var mt := int(exp_s.trim_prefix("tick>="))
			if cur_tick < mt:
				failed_checks.append("expected tick>=%d, got %d" % [mt, cur_tick])
		elif exp_s.begins_with("var:"):
			var vk := exp_s.trim_prefix("var:").split("==", true, 1)
			if vk.size() == 2:
				var actual_v := str(b.actor.flags.get(vk[0], ""))
				if actual_v != vk[1]:
					failed_checks.append("expected var:%s==%s, got %s" % [vk[0], vk[1], actual_v])

	b.actor.stop()
	world.queue_free()
	var elapsed_ms := Time.get_ticks_msec() - t0
	var out := {
		"ok": failed_checks.is_empty(),
		"char": char_arg,
		"cooked": use_cooked,
		"state": cur_state,
		"tick": cur_tick,
		"foot_y": snappedf(foot_y, 0.0001),
		"pos": [snappedf(pos.x, 0.001), snappedf(pos.y, 0.001), snappedf(pos.z, 0.001)],
		"failed_checks": failed_checks,
		"elapsed_ms": elapsed_ms,
	}
	print("SIM_RESULT_JSON ", JSON.stringify(out))
	quit(0 if failed_checks.is_empty() else 1)
