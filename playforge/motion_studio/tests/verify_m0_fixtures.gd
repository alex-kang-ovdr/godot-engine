extends SceneTree

# Godot 4.8 headless verifier for MotionFlow M0 Golden Fixtures (tests/m0_fixtures/).
# Ensures MotionV6Codec matches Python SDK & Unreal interchange contract byte-for-byte.

const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")

func _initialize() -> void:
	run.call_deferred()

func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("M0_GODOT_FAIL: ", msg)
		quit(1)
		return false
	return true

func run() -> void:
	var fdir := ProjectSettings.globalize_path("res://tests/m0_fixtures")

	# 1. Raw bytes boundary fixtures
	var raw_cases := [
		["01_bom_reject.json", false, false],
		["02_dup_key_reject.json", false, false],
		["03_escaped_dup_key_reject.json", false, false],
		["04_depth_32_allow.json", false, true],
		["05_depth_33_reject.json", false, false],
		["06_crlf_interchange_reject.json", true, false],
		["07_nan_reject.json", false, false],
	]
	for rc in raw_cases:
		var path := fdir.path_join("raw_bytes").path_join(str(rc[0]))
		var bytes := FileAccess.get_file_as_bytes(path)
		var res := Codec.validate_raw_bytes(bytes, bool(rc[1]))
		if not _check(bool(res.ok) == bool(rc[2]), "Raw fixture %s expected ok=%s got=%s (%s)" % [rc[0], str(rc[2]), str(res.ok), str(res.get("error", ""))]):
			return

	# 2. Patch boundary fixtures
	var base_b := FileAccess.get_file_as_bytes(fdir.path_join("patch/01_base_st.json"))
	var base_res := Codec.validate_raw_bytes(base_b, true)
	if not _check(bool(base_res.ok), "01_base_st.json must parse"):
		return
	var base_st: Dictionary = base_res.data
	var base_sha := Codec.compute_semantic_hash(base_st)

	var p_notest: Array = JSON.parse_string(FileAccess.get_file_as_string(fdir.path_join("patch/02_reject_no_test.ops.json")))
	var r_notest := Codec.apply_json_patch(base_st, p_notest, base_sha)
	if not _check(not bool(r_notest.ok), "02_reject_no_test must fail"):
		return

	var p_order: Array = JSON.parse_string(FileAccess.get_file_as_string(fdir.path_join("patch/03_reject_order_index.ops.json")))
	var r_order := Codec.apply_json_patch(base_st, p_order, base_sha)
	if not _check(not bool(r_order.ok), "03_reject_order_index must fail"):
		return

	var p_valid: Array = JSON.parse_string(FileAccess.get_file_as_string(fdir.path_join("patch/04_accept_valid_patch.ops.json")))
	var r_valid := Codec.apply_json_patch(base_st, p_valid, base_sha)
	if not _check(bool(r_valid.ok) and str(r_valid.doc.name) == "LocomotionPatched", "04_accept_valid_patch must succeed"):
		return

	# 3. Unified graph.behavior.json root validation in Godot 4.8
	var broot := Codec.load_behavior_root("res://")
	if not _check(not broot.has("error") and int(broot.get("version", 0)) == 6 and str(broot.get("kind", "")) == "Behavior", "Content/graph.behavior.json must load cleanly"):
		return
	var bad_broot := broot.duplicate(true)
	bad_broot["format"] = "MotionGraph"
	if not _check(not Codec.validate_behavior_root(bad_broot).is_empty(), "Behavior root must reject unexpected key 'format'"):
		return

	print("M0_GODOT_ALL_PASS count=%d" % (raw_cases.size() + 5))
	quit(0)
