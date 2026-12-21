extends SceneTree

const SparrowRuntime = preload("res://addons/motion_studio_ezcloth/runtime/sparrow_rogue.gd")
const ClothHistory = preload("res://addons/motion_studio_ezcloth/runtime/cloth_history.gd")
const ParagonLib = preload("res://addons/paragon_materials/runtime/paragon_material_library.gd")

const CATALOG_PATH := "res://local/paragon_characters/catalog.json"
const DEFAULT_MOTION := "D:/Github/output/FemaleCharacterStudio-2026-12-20/oda_rig_motions.json"
const TMP_PRESET := "res://local/cloth_presets/_test_roundtrip.json"

func _fail(msg: String) -> void:
	push_error("FAIL PARAGON_STUDIO: " + msg)
	quit(1)

func _check_finite(pts: PackedVector3Array, label: String) -> bool:
	for p in pts:
		if not p.is_finite():
			_fail("Non-finite vertex in " + label)
			return false
	return true

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var motion_path := args[0] if args.size() > 0 else DEFAULT_MOTION
	if not FileAccess.file_exists(CATALOG_PATH):
		_fail("Missing catalog: " + CATALOG_PATH)
		return
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
	var chars: Array = catalog.get("characters", [])
	if chars.size() != 5:
		_fail("Expected 5 Paragon characters, got %d" % chars.size())
		return

	# 1. Load & step all 5 characters (60f each) + verify materials + 7 collidable groups
	for entry_v in chars:
		var entry: Dictionary = entry_v
		var cid := str(entry.id)
		var ch := SparrowRuntime.new()
		if not ch.load_character(str(entry.manifest), motion_path):
			_fail("Load failed for %s: %s" % [cid, ch.last_error])
			return
		for grp in SparrowRuntime.COLLIDABLE_GROUP_ORDER:
			var found := false
			for sp in ch.sphere_defs:
				if str(sp.group) == grp:
					found = true
					break
			if not found:
				_fail("Character %s missing collidable group '%s'" % [cid, grp])
				return
		# Soft/non-inward defaults check
		if not bool(ch.sim_settings.get("enableDistance", false)):
			_fail("%s default enableDistance must be true" % cid)
			return
		if float(ch.sim_settings.get("distanceMinNormalCm", -99.0)) < 0.0:
			_fail("%s default distanceMinNormalCm must be >= 0.0" % cid)
			return
		if float(ch.sim_settings.get("bendStiffness", 1.0)) > 0.15:
			_fail("%s default bendStiffness too stiff: %f" % [cid, float(ch.sim_settings.bendStiffness)])
			return
		for f in 60:
			if not ch.step("oda_female_run", float(f) / 60.0, 1.0 / 60.0, f == 0, true, SparrowRuntime.MODE_BOTH):
				_fail("Step failed for %s frame %d: %s" % [cid, f, ch.last_error])
				return
		if not _check_finite(ch.sim_points, cid) or not _check_finite(ch.cloak_points, cid):
			return
		var mat_lib := ParagonLib.new()
		if not mat_lib.load_from_manifest(str(entry.materials)):
			_fail("Material library failed for %s: %s" % [cid, mat_lib.last_error])
			return
		print("CHECK CHAR %s bones=%d sim=%dv peak=%.3fm mats=%d tex=%d" % [
			cid, ch.bone_names.size(), ch.sim_rest.size(), ch.sim_peak_offset_m,
			mat_lib.get_section_names().size(), mat_lib.get_loaded_texture_count()
		])

	# 2. Deep tests on Sparrow Rogue
	var sp_entry: Dictionary = chars[0]
	var rt := SparrowRuntime.new()
	if not rt.load_character(str(sp_entry.manifest), motion_path):
		_fail("Failed reloading Sparrow Rogue")
		return

	# Spring On/Off live update_settings() & Distance non-inward verification
	for f in 40:
		rt.step("oda_female_sprint", float(f) / 60.0, 1.0 / 60.0, f == 0, false, SparrowRuntime.MODE_SURFACE)
	var base_pts := rt.sim_points.duplicate()

	if not rt.apply_live_settings({"enableStandard": false, "enableBend": false, "enableStretch": false, "enableDistance": false}, false):
		_fail("Live disable all springs failed")
		return
	for f in range(40, 55):
		rt.step("oda_female_sprint", float(f) / 60.0, 1.0 / 60.0, false, false, SparrowRuntime.MODE_SURFACE)
	if not _check_finite(rt.sim_points, "all_springs_off"):
		return
	var diff_off := 0.0
	for i in rt.sim_points.size():
		diff_off = maxf(diff_off, rt.sim_points[i].distance_to(base_pts[i]))
	if diff_off < 0.005:
		_fail("Disabling springs produced almost no motion delta: %f" % diff_off)
		return
	print("CHECK SPRINGS_OFF_LIVE delta=%.4fm" % diff_off)

	# Re-enable soft defaults with Distance MinNormal=0.0
	rt.reset_physics_defaults()
	var inward_with_dist := 0
	for f in 60:
		rt.step("oda_female_sprint", float(f) / 60.0, 1.0 / 60.0, f == 0, false, SparrowRuntime.MODE_SURFACE)
	var nrms := SparrowRuntime.compute_normals(rt.sim_targets, rt.sim_indices)
	for i in rt.sim_points.size():
		if rt.sim_alpha[i] <= 0.05:
			continue
		var proj := (rt.sim_points[i] - rt.sim_targets[i]).dot(nrms[i])
		if proj < -0.025:
			inward_with_dist += 1
	print("CHECK DISTANCE_NON_INWARD deep_inward_verts=%d" % inward_with_dist)

	# 3. Only the three native methods can be selected or restored.
	var previous_method := rt.simulation_method
	if rt.set_simulation_method(3) or rt.apply_live_settings({"simulationMethod": 3}) \
			or rt.import_settings_dict({"simulationMethod": 3, "simSettings": {}}) \
			or rt.import_settings_dict({"simSettings": {"simulationMethod": 3}}) \
			or rt.simulation_method != previous_method or SparrowRuntime.SIM_METHOD_LABELS.size() != 3:
		_fail("An unsupported simulation method was accepted")
		return
	for m in SparrowRuntime.SIM_METHOD_LABELS.size():
		rt.reset_physics_defaults()
		if not rt.set_simulation_method(m):
			_fail("set_simulation_method(%d) failed" % m)
			return
		for f in 30:
			if not rt.step("oda_female_run", float(f) / 60.0, 1.0 / 60.0, f == 0, false, SparrowRuntime.MODE_BOTH):
				_fail("Sim method %d failed at frame %d: %s" % [m, f, rt.last_error])
				return
		if not _check_finite(rt.sim_points, "method_%d" % m):
			return
		rt.evaluate_bone_cloak_comparison()
		var disp := rt.sim_peak_offset_m
		print("CHECK SIM_METHOD %d (%s) peak=%.3fm" % [m, SparrowRuntime.SIM_METHOD_LABELS[m], disp])

	# 4. Collidable group toggles update active collider count
	rt.reset_physics_defaults()
	rt.step("oda_female_run", 0.0, 1.0 / 60.0, true, false, SparrowRuntime.MODE_SURFACE)
	var all_count := rt.active_shapes.size()
	rt.collidable_groups["upper_arm"] = false
	rt.collidable_groups["lower_arm"] = false
	rt.collidable_groups["upper_leg"] = false
	rt.collidable_groups["lower_leg"] = false
	rt.step("oda_female_run", 0.0, 1.0 / 60.0, true, false, SparrowRuntime.MODE_SURFACE)
	var reduced_count := rt.active_shapes.size()
	if reduced_count >= all_count:
		_fail("Disabling limb collider groups did not reduce active_shapes (%d -> %d)" % [all_count, reduced_count])
		return
	print("CHECK COLLIDABLE_TOGGLES all=%d no_limbs=%d" % [all_count, reduced_count])

	# 5. Settings Load/Save JSON round-trip (including painted alpha)
	rt.reset_physics_defaults()
	rt.apply_live_settings({"bendStiffness": 0.33, "enableDistance": true, "distanceMinNormalCm": 1.25}, false)
	rt.set_simulation_method(SparrowRuntime.SIM_XPBD_SOFT)
	rt.collidable_groups["upper_arm"] = false
	rt.collider_radius_scale = 1.18
	rt.sim_alpha[120] = 0.22
	if not rt.save_settings_file(TMP_PRESET, {"note": "test"}):
		_fail("save_settings_file failed: " + rt.last_error)
		return
	var rt2 := SparrowRuntime.new()
	rt2.load_character(str(sp_entry.manifest), motion_path)
	var load_res := rt2.load_settings_file(TMP_PRESET)
	if not bool(load_res.ok):
		_fail("load_settings_file failed: " + str(load_res.error))
		return
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_PRESET))
	if absf(float(rt2.sim_settings.bendStiffness) - 0.33) > 1e-4:
		_fail("Round-trip bendStiffness mismatch")
		return
	if absf(float(rt2.sim_settings.distanceMinNormalCm) - 1.25) > 1e-4:
		_fail("Round-trip distanceMinNormalCm mismatch")
		return
	if rt2.simulation_method != SparrowRuntime.SIM_XPBD_SOFT:
		_fail("Round-trip simulationMethod mismatch")
		return
	if bool(rt2.collidable_groups.upper_arm) != false or absf(rt2.collider_radius_scale - 1.18) > 1e-4:
		_fail("Round-trip collider state mismatch")
		return
	if absf(rt2.sim_alpha[120] - 0.22) > 1e-3:
		_fail("Round-trip painted alpha mismatch")
		return
	print("CHECK SAVE_LOAD_ROUNDTRIP OK")

	# 6. Undo/Redo history
	var hist := ClothHistory.new()
	hist.reset({"bend": 0.08})
	hist.push("bend=0.25", {"bend": 0.25})
	hist.push("bend=0.60", {"bend": 0.60})
	var u1 := hist.undo()
	var u2 := hist.undo()
	var r1 := hist.redo()
	if absf(float(u1.bend) - 0.25) > 1e-5 or absf(float(u2.bend) - 0.08) > 1e-5 or absf(float(r1.bend) - 0.25) > 1e-5:
		_fail("ClothHistory undo/redo mismatch: u1=%s u2=%s r1=%s" % [str(u1), str(u2), str(r1)])
		return
	print("CHECK UNDO_REDO OK")

	print("PASS PARAGON_STUDIO chars=%d methods=3 colliders=%d->%d" % [chars.size(), all_count, reduced_count])
	quit(0)
