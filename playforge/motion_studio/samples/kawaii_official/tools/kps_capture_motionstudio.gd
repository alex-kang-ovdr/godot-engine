extends SceneTree

## MotionStudio evidence + UGC-guide screenshots. For every case of the UGC kit (tools/kps_make_ugc_kit.gd) this
## drives the real MotionStudio app (addons/motion_studio/map_studio.tscn) the way a creator does:
##   floor + lighting  ->  import GLB  ->  place character  ->  KawaiiPhysics tab: load kawaii_modifiers.json
## and writes .local-assets/evidence/motionstudio/<case>_{app,settings,settings_xpbd,viewport,colliders,xray,heatmap}.png + shots.json.
## Needs a rendering display driver; kps_pipeline.py runs it off-screen, unfocused, 1920x1080.
## Optional user args:  -- --cases=01_basic_hair,05_full_setup_kano

const MapStudioScene := "res://addons/motion_studio/map_studio.tscn"
const KIT := "res://.local-assets/ugc_kit"
const OUT := "res://.local-assets/evidence/motionstudio"
const HatCam := preload("res://addons/motion_studio/hat_viewport_camera.gd")


func _initialize() -> void:
	call_deferred("_run")


func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.split("=", true, 1)[1]
	return def


func _wait(n: int) -> void:
	for _i in n:
		await process_frame
	await RenderingServer.frame_post_draw


func _shot(path: String, rect: Rect2i = Rect2i()) -> Dictionary:
	var img := root.get_texture().get_image()
	if rect.size.x > 0 and rect.size.y > 0:
		rect = rect.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
		img = img.get_region(rect)
	img.save_png(path)
	return {"file": path.get_file(), "size": [img.get_width(), img.get_height()]}


func _run() -> void:
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	var out_abs := ProjectSettings.globalize_path(OUT)
	DirAccess.make_dir_recursive_absolute(out_abs)
	var kit_abs := ProjectSettings.globalize_path(KIT)
	var kit = JSON.parse_string(FileAccess.get_file_as_string(kit_abs + "/kit.json"))
	if not kit is Dictionary:
		printerr("KPS_MS_FAIL no UGC kit (run kps_pipeline.py ugc-kit)")
		quit(1)
		return
	var only := _arg("cases", "")
	var report := {}
	for c in kit.cases:
		if only != "" and not str(c.case) in only.split(","):
			continue
		var r = await _capture_case(c, kit_abs + "/" + str(c.case), out_abs)
		report[str(c.case)] = r
		print("KPS_MS_CASE %s %s" % [c.case, JSON.stringify(r)])
	var f := FileAccess.open(out_abs + "/shots.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "  "))
	f.close()
	print("KPS_MS_DONE cases=%d" % report.size())
	quit(0)


func _capture_case(c: Dictionary, case_dir: String, out_abs: String) -> Dictionary:
	var ms = load(MapStudioScene).instantiate()
	root.add_child(ms)
	await _wait(5)
	var glb := case_dir + "/" + str(c.glb)
	var json := case_dir + "/" + str(c.modifiers)
	var r := {"steps": []}
	# 1) stage
	ms.perform("floor", {}, "UI")
	ms.perform("lighting", {}, "UI")
	# 2) import GLB (same as the Import button's file dialog callback)
	ms.import_glb(glb)
	var asset: String = glb.get_file().get_basename().validate_filename().left(70) + "-" + FileAccess.get_sha256(glb).left(12)
	r.steps.append({"import": str(ms.status.text)})
	# 3) place the character
	ms.perform("character", {"asset": asset}, "UI")
	r.steps.append({"character": str(ms.failure) if ms.failure else "ok"})
	await _wait(5)
	# 4) KawaiiPhysics tab: load the modifier document
	var res: Dictionary = {}
	if _arg("via-mcp", "") == "1":
		# Exercise the creator path: MotionStudio's local MCP bridge + tools/ms_load_kawaii.py from outside.
		ms.mcp.start()
		print("KPS_MS_MCP_READY ", json)
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < 60000:
			await _wait(2)
			var k = ms.get_active_kawaii_modifier()
			if k != null and k.get_chain_count() > 0:
				res = {"ok": true, "modifiers": k.modifier_specs, "via": "mcp"}
				break
		ms.mcp.stop()
		r["via_mcp"] = not res.is_empty()
	else:
		res = ms.dispatch("load_kawaii_modifiers", {"path": json})  # same entry point the MCP bridge uses
		var k0 = ms.get_active_kawaii_modifier()
		res["modifiers"] = k0.modifier_specs if k0 != null else []
	var km = ms.get_active_kawaii_modifier()
	r["chains"] = int(km.get_chain_count()) if km != null else 0
	r["modifiers"] = res.get("modifiers", []).size()
	r["load_ok"] = bool(res.get("ok", false))
	var kpanel: Control = ms.hat_docks.extension_panels.get("kawaii", null)
	if is_instance_valid(kpanel):
		ms.right_tabs.current_tab = ms.right_tabs.get_tab_idx_from_control(kpanel)
	ms.hat_docks.refresh_extension_panels()
	var actor: Node3D = ms.builder.actor
	var rig: Skeleton3D = actor.get_node_or_null(ms.builder.skeleton_path) if actor else null
	if actor and rig:
		ms.hat_camera.zoom_extents_character(actor, rig)
	# 5) bind the kit clip to every motion state, add the follow camera and start the simulation (Space)
	var bound := 0
	for slot in ms.builder.slots():
		ms.perform("bind", {"slot": str(slot), "clip": str(c.clip)}, "UI")
		if not ms.failure:
			bound += 1
	r.steps.append({"bind": "%d/%d states" % [bound, ms.builder.slots().size()]})
	ms.perform("camera", {}, "UI")
	ms.refresh_buttons()
	await _wait(10)
	if ms.allowed("play"):
		ms.perform("play", {}, "UI")
		r.steps.append({"play": str(ms.failure) if ms.failure else "running"})
	else:
		r.steps.append({"play": "not allowed"})
	# Tighter framing for the guide (follow camera FOV only; the app's camera logic keeps aiming it).
	var follow: Camera3D = ms.world.get_node_or_null("FollowCamera")
	if follow:
		# The follow camera is tuned for a full character: the standalone skirt prop needs a wider view.
		follow.fov = 64.0 if str(c.mesh).find("Skirt") >= 0 else 30.0
		r["follow_fov"] = follow.fov
	# Inspector: show the modifier with the most limits / sync bones / constraints.
	var best := 0
	var best_score := -1
	if km != null:
		for i in km.modifier_specs.size():
			var sp: Dictionary = km.modifier_specs[i]
			var score: int = sp.get("limits", []).size() * 2 + sp.get("sync_bones", []).size() * 3 + sp.get("bone_constraints", []).size()
			if score > best_score:
				best_score = score
				best = i
		if is_instance_valid(kpanel) and "_kp_mod_picker" in kpanel:
			kpanel._kp_mod_picker.select(best)
		ms.hat_docks.refresh_extension_panels()
		r["inspected_modifier"] = str(km.modifier_specs[best].get("name", best))
	await _wait(150)
	var shots := {}
	shots["app"] = _shot(out_abs + "/%s_app.png" % c.case)
	# Freeze the simulation so every viewport shot below shows the same pose and framing.
	if actor and "paused" in actor:
		actor.paused = true
	await _wait(4)
	var panel_rect := Rect2i(ms.right_tabs.get_global_rect())
	shots["settings"] = _shot(out_abs + "/%s_settings.png" % c.case, panel_rect)
	var scroll: ScrollContainer = kpanel.find_children("*", "ScrollContainer", true, false)[0]
	scroll.scroll_vertical = 100000
	await _wait(4)
	shots["settings_xpbd"] = _shot(out_abs + "/%s_settings_xpbd.png" % c.case, panel_rect)
	scroll.scroll_vertical = 0
	var vp_rect := Rect2i(ms.viewport_pane.get_global_rect())
	shots["viewport"] = _shot(out_abs + "/%s_viewport.png" % c.case, vp_rect)
	ms.hat_camera.set_overlay("kawaii_colliders", true)
	await _wait(6)
	shots["colliders"] = _shot(out_abs + "/%s_colliders.png" % c.case, vp_rect)
	ms.set_viewport_view_mode(HatCam.ViewMode.XRAY_BONES)
	await _wait(6)
	shots["xray"] = _shot(out_abs + "/%s_xray.png" % c.case, vp_rect)
	ms.hat_camera.set_overlay("kawaii_colliders", false)
	ms.set_viewport_view_mode(HatCam.ViewMode.SKINNING_HEATMAP)
	await _wait(6)
	shots["heatmap"] = _shot(out_abs + "/%s_heatmap.png" % c.case, vp_rect)
	ms.set_viewport_view_mode(HatCam.ViewMode.TEXTURED)
	ms.hat_camera.set_overlay("kawaii_colliders", false)
	r["shots"] = shots
	r["status"] = str(ms.status.text)
	ms.queue_free()
	await _wait(3)
	return r
