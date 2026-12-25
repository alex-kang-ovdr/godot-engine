@tool
extends SceneTree

# Runs MotionCooker.cook_all() and packages Web WASM / PC split .pck bundles (D5=B):
#   - boot_core.pck (runtime scripts + deploy_manifest.res)
#   - char_<Asset>.pck (model.scn + character/st/ragdoll .res + base/default .anim.res)
#   - anim_<Asset>_<bundle>.pck (split optional AnimationBundle packs defined by Content/Clips/<Asset>.bundles.json)

const Cooker = preload("res://addons/motion_studio/cook/motion_cooker.gd")
const DeployManifestRes = preload("res://addons/motion_studio/runtime/motion_deploy_manifest.gd")

func _initialize() -> void:
	run.call_deferred()

func _pack_files(out_pck: String, res_paths: Array) -> int:
	var packer := PCKPacker.new()
	DirAccess.make_dir_recursive_absolute(out_pck.get_base_dir())
	if packer.pck_start(out_pck) != OK:
		return -1
	var seen := {}
	for rp_v in res_paths:
		var rp := str(rp_v)
		if rp == "" or seen.has(rp):
			continue
		var ap := ProjectSettings.globalize_path(rp)
		if not FileAccess.file_exists(ap):
			continue
		seen[rp] = true
		packer.add_file(rp, ap)
	if packer.flush(true) != OK:
		return -1
	return FileAccess.get_file_as_bytes(out_pck).size()

func run() -> void:
	var uargs := Array(OS.get_cmdline_user_args())
	var use_changed := ("--changed" in uargs)
	var is_force := ("--force" in uargs) or (not use_changed)
	var no_pack := ("--no-pack" in uargs)
	var filter_ids := []
	for a_v in uargs:
		var a := str(a_v)
		if a.begins_with("--id="):
			filter_ids.append(a.trim_prefix("--id="))
			use_changed = true
			is_force = false

	var res := Cooker.cook_changed(is_force, filter_ids)
	if not bool(res.get("ok", false)):
		for e in res.get("errors", []):
			printerr("COOK_ERR: ", e)
		quit(1)
		return

	print("COOK_CACHE_JSON ", JSON.stringify({
		"ok": true,
		"incremental": not is_force,
		"asset_count": int(res.get("asset_count", 0)),
		"ragdoll_count": int(res.get("ragdoll_count", 0)),
		"character_count": int(res.get("character_count", 0)),
		"reused_assets": int(res.get("reused_assets", 0)),
		"cooked_assets": int(res.get("cooked_assets", 0)),
		"reused_ragdolls": int(res.get("reused_ragdolls", 0)),
		"reused_characters": int(res.get("reused_characters", 0)),
		"cooked_characters": int(res.get("cooked_characters", 0)),
		"elapsed_ms": int(res.get("elapsed_ms", 0)),
	}))

	var stats: Dictionary = res.stats
	var raw_mb := float(stats.raw_glb_bytes) / 1048576.0
	var cooked_m_mb := float(stats.cooked_models_bytes) / 1048576.0
	var cooked_a_mb := float(stats.cooked_anims_bytes) / 1048576.0
	var cooked_meta_mb := float(stats.cooked_meta_bytes) / 1048576.0
	var cooked_tot_mb := cooked_m_mb + cooked_a_mb + cooked_meta_mb
	print("COOK_DONE assets=%d ragdolls=%d characters=%d raw_glb=%.2fMB cooked_models=%.2fMB cooked_anims=%.2fMB cooked_meta=%.2fMB cooked_total=%.2fMB ratio=%.1f%%" % [
		int(res.asset_count), int(res.ragdoll_count), int(res.character_count),
		raw_mb, cooked_m_mb, cooked_a_mb, cooked_meta_mb, cooked_tot_mb,
		(cooked_tot_mb / maxf(0.01, raw_mb)) * 100.0,
	])
	if no_pack:
		quit(0)
		return

	var pck_dir := ProjectSettings.globalize_path("res://test-results/MotionStudio-Web/cooked_pck")
	DirAccess.make_dir_recursive_absolute(pck_dir)

	# 1. boot_core.pck (runtime/*.gd + deploy_manifest.res only — D5=B thin boot)
	var boot_files := ["res://.cooked/deploy_manifest.res"]
	var rt_abs := ProjectSettings.globalize_path("res://addons/motion_studio/runtime")
	for fn in DirAccess.get_files_at(rt_abs):
		if str(fn).ends_with(".gd"):
			boot_files.append("res://addons/motion_studio/runtime/" + str(fn))
	var boot_bytes := _pack_files(pck_dir.path_join("boot_core.pck"), boot_files)
	if boot_bytes < 0:
		printerr("Failed to pack boot_core.pck")
		quit(1)
		return

	# 2. Group cooked resources per character asset & bundle
	var man := ResourceLoader.load("res://.cooked/deploy_manifest.res") as DeployManifestRes
	var by_asset := {}
	for cid in man.entries:
		var ent: Dictionary = man.entries[cid]
		var aname := str(ent.get("asset", ""))
		if not by_asset.has(aname):
			by_asset[aname] = {"core": [], "bundles": {}}
		by_asset[aname].core.append(str(ent.character_res))
		by_asset[aname].core.append(str(ent.st_res))
		if str(ent.ragdoll_res) != "":
			by_asset[aname].core.append(str(ent.ragdoll_res))
		by_asset[aname].core.append(str(ent.model_scn))
		var bres: Dictionary = ent.get("bundle_res", {})
		for bname in bres:
			var bp := str(bres[bname])
			if bname in ["default", "base"]:
				by_asset[aname].core.append(bp)
			else:
				if not by_asset[aname].bundles.has(bname):
					by_asset[aname].bundles[bname] = []
				by_asset[aname].bundles[bname].append(bp)

	var char_pck_total := 0
	var bundle_pck_count := 0
	var pack_report := {"boot_core.pck": boot_bytes, "characters": {}, "bundles": {}}
	var anames := by_asset.keys()
	anames.sort()
	for aname in anames:
		var grp: Dictionary = by_asset[aname]
		var cbytes := _pack_files(pck_dir.path_join("char_%s.pck" % aname), grp.core)
		if cbytes < 0:
			printerr("Failed to pack char_%s.pck" % aname)
			quit(1)
			return
		char_pck_total += cbytes
		pack_report.characters["char_%s.pck" % aname] = cbytes
		for bname in grp.bundles:
			var bfn := "anim_%s_%s.pck" % [aname, bname]
			var bbytes := _pack_files(pck_dir.path_join(bfn), grp.bundles[bname])
			if bbytes > 0:
				bundle_pck_count += 1
				pack_report.bundles[bfn] = bbytes

	var rep_f := FileAccess.open(pck_dir.path_join("pack_report.json"), FileAccess.WRITE)
	if rep_f:
		rep_f.store_string(JSON.stringify(pack_report, "  "))
		rep_f.close()
	print("SPLIT_PCK_JSON ", JSON.stringify(pack_report))
	print("SPLIT_PCK_DONE boot_core=%.1fKB char_packs=%d bundle_packs=%d total_char_pck=%.2fMB" % [
		float(boot_bytes) / 1024.0, anames.size(), bundle_pck_count, float(char_pck_total) / 1048576.0,
	])
	quit(0)
