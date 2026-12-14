extends SceneTree

# Verifies:
#   1) All 11 Havok Hero Tutorial presets (01..12) load with 0 unreachable states & ready to play
#   2) HAT Project Behaviors tree lists Hero Tutorials (01~12) & Full Demos & Maps
#   3) Runtime skeleton Pose Mirroring (Hero_04_Mirroring) flips L<->R with normalized quaternions
#   4) Dynamic LookAtOn / FootIkOn / LookAtIsInLimitCone (Hero_09_LookAt_FootIK)
#   5) GDScript behavior hooks (Hero_02 LeftStick auto-Go & Hero_05 Dock/Cover)
#   6) 1st-Person eye camera (Hero_08) & NestedBehavior behavior_ref Timeline/Flow (#4BD7AF) (Hero_12)
#   7) Zero-margin, unstretched Godot 2x MotionStudio dual 1600x900 layout & project.godot expand

const Graph := preload("res://runtime/motion_graph.gd")
const HatTimelinePanel := preload("res://addons/motion_studio/hat_timeline_panel.gd")

const HERO_TUTORIAL_FILES := [
	"Hero_01_Locomotion.json",
	"Hero_02_Interactive3rdPerson.json",
	"Hero_04_Mirroring.json",
	"Hero_05_TakingCover.json",
	"Hero_06_Vaulting.json",
	"Hero_07_Climbing.json",
	"Hero_08_1stPerson.json",
	"Hero_09_LookAt_FootIK.json",
	"Hero_10_PartialAnimation.json",
	"Hero_11_TransitionTest.json",
	"Hero_12_NestedBehaviors.json",
]

func _initialize():
	run.call_deferred()

func fail(msg: String):
	printerr("FAIL: ", msg)
	quit(1)

func check(cond: bool, msg: String) -> bool:
	if not cond:
		fail(msg)
		return false
	return true

func step_physics(n: int):
	for _i in n:
		await physics_frame

func _max_quat_deviation(skel: Skeleton3D) -> float:
	var m := 0.0
	for i in skel.get_bone_count():
		var q := skel.get_bone_pose_rotation(i)
		if not q.is_finite():
			return 999.0
		m = maxf(m, absf(q.length() - 1.0))
	return m

func run():
	# 0. project.godot non-stretched aspect="expand"
	if not check(str(ProjectSettings.get_setting("display/window/stretch/aspect")) == "expand",
		"project.godot display/window/stretch/aspect must be expand"):
		return
	if not check(str(ProjectSettings.get_setting("display/window/stretch/scale_mode")) == "fractional",
		"project.godot display/window/stretch/scale_mode must be fractional"):
		return
	print("PASS: project.godot uses non-stretched expand + fractional scaling")

	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()

	var cleanup_lock := func():
		if is_instance_valid(studio) and studio.lease_role == "WRITER":
			studio.release_file_lock("test_cleanup")

	# 0b. Clean progressive-disclosure defaults (auxiliary toolbars/accordions collapsed until requested)
	if not check(not studio.quick_action_bar.visible and not studio.control_palette_bar.visible
		and not studio.history_row.visible and not studio.hat_timeline.filter_scroll.visible
		and not studio.scene_setup_box.visible,
		"Auxiliary toolbars/setup accordion/timeline filters should default collapsed for decluttered UI"):
		cleanup_lock.call(); return
	print("PASS: Decluttered progressive-disclosure defaults verified")

	# 1. Preset Tree categories (Hero Tutorials (01~12) & Full Demos & Maps)
	var tree_root: TreeItem = studio.preset_tree.get_root()
	if not check(tree_root != null, "preset_tree must have root"):
		cleanup_lock.call(); return
	var hero_cat: TreeItem = null
	var full_cat: TreeItem = null
	var child := tree_root.get_first_child()
	while child != null:
		if child.get_text(0).contains("Hero Tutorials"):
			hero_cat = child
		elif child.get_text(0).contains("Full Demos"):
			full_cat = child
		child = child.get_next()
	if not check(hero_cat != null and full_cat != null, "preset_tree must list Hero Tutorials and Full Demos categories"):
		cleanup_lock.call(); return
	var hero_count := 0
	var hc := hero_cat.get_first_child()
	while hc != null:
		hero_count += 1
		hc = hc.get_next()
	if not check(hero_count == HERO_TUTORIAL_FILES.size(),
		"Hero Tutorials category count expected %d, got %d" % [HERO_TUTORIAL_FILES.size(), hero_count]):
		cleanup_lock.call(); return
	print("PASS: HAT Behaviors tree lists all %d Hero Tutorial presets + Full Demos" % hero_count)

	# 2. Load & validate all 11 Hero Tutorial presets
	for fn in HERO_TUTORIAL_FILES:
		if not check(studio.open_preset(fn), "Failed to open preset " + fn + ": " + studio.failure):
			cleanup_lock.call(); return
		await process_frame
		var actor = studio.builder.actor
		if not check(is_instance_valid(actor), "Missing actor for " + fn):
			cleanup_lock.call(); return
		var unreach := Graph.unreachable(actor.graph)
		if not check(unreach.is_empty(), fn + " has unreachable states: " + str(unreach)):
			cleanup_lock.call(); return
		if not check(studio.allowed("play"), fn + " must be ready to play"):
			cleanup_lock.call(); return
	print("PASS: All 11 Hero Tutorial presets load with 0 unreachable states")

	# 3. Runtime Pose Mirroring (Hero_04_Mirroring)
	if not check(studio.open_preset("Hero_04_Mirroring.json"), "Open Hero_04_Mirroring failed"):
		cleanup_lock.call(); return
	studio.action("play")
	await step_physics(8)
	var m_actor = studio.builder.actor
	var m_skel: Skeleton3D = m_actor.get_node(studio.builder.skeleton_path)
	if not check(m_actor.modifier.mirror_pairs.size() >= 10,
		"Hero mirror_pairs expected >=10 paired bones, got %d" % m_actor.modifier.mirror_pairs.size()):
		cleanup_lock.call(); return
	studio.raise_event_live("Go") # -> Run (unmirrored)
	await step_physics(16)
	var pair_keys: Array = m_actor.modifier.mirror_pairs.keys()
	var arm_idx := m_skel.find_bone("LeftShoulder")
	var leg_idx := m_skel.find_bone("LeftLegCalf")
	if arm_idx < 0:
		arm_idx = int(pair_keys[0])
	if leg_idx < 0:
		leg_idx = int(pair_keys[mini(4, pair_keys.size() - 1)])
	var sample_bones := []
	for bi in mini(12, m_skel.get_bone_count()):
		sample_bones.append(m_skel.get_bone_name(bi))
	if not check(arm_idx >= 0 and leg_idx >= 0 and arm_idx != leg_idx,
		"Expected paired bones on Hero; sample=%s" % str(sample_bones)):
		cleanup_lock.call(); return
	var q_unmirrored_arm: Quaternion = m_skel.get_bone_pose_rotation(arm_idx)
	var q_unmirrored_leg: Quaternion = m_skel.get_bone_pose_rotation(leg_idx)
	# Activate runtime pose mirroring via Stop -> Mirror (RunMirrored, playback.mirror = true)
	studio.raise_event_live("Stop")
	await step_physics(4)
	studio.raise_event_live("Mirror")
	await step_physics(16)
	if not check(m_actor.state == "RunMirrored" and bool(m_actor.modifier.mirror_active),
		"Hero_04 RunMirrored must activate modifier.mirror_active (state=%s)" % m_actor.state):
		cleanup_lock.call(); return
	var q_mirrored_arm: Quaternion = m_skel.get_bone_pose_rotation(arm_idx)
	var q_mirrored_leg: Quaternion = m_skel.get_bone_pose_rotation(leg_idx)
	var diff_mirror := maxf(q_unmirrored_arm.angle_to(q_mirrored_arm), q_unmirrored_leg.angle_to(q_mirrored_leg))
	var q_err := _max_quat_deviation(m_skel)
	if not check(diff_mirror > 0.15, "Runtime pose mirror angle diff expected > 0.15 rad, got %.3f" % diff_mirror):
		cleanup_lock.call(); return
	if not check(q_err < 0.002, "Mirrored skeleton quaternions must stay normalized (err=%.5f)" % q_err):
		cleanup_lock.call(); return
	studio.hat_docks.update_live_telemetry()
	var active_mod_text := ""
	var stack: Array = []
	if studio.hat_docks._active_tree.get_root() != null:
		stack.append(studio.hat_docks._active_tree.get_root())
	while not stack.is_empty():
		var item: TreeItem = stack.pop_back()
		active_mod_text += item.get_text(0) + " " + item.get_text(1) + "\n"
		var ch := item.get_first_child()
		while ch != null:
			stack.append(ch)
			ch = ch.get_next()
	if not check(active_mod_text.contains("Mirror"), "Active Nodes dock must show Mirror when mirror_active"):
		cleanup_lock.call(); return
	studio.action("stop")
	print("PASS: Hero_04 Pose Mirroring delta=%.3f rad quat_err=%.5f" % [diff_mirror, q_err])

	# 4. LookAt & FootIK dynamic variables + LookAtIsInLimitCone (Hero_09_LookAt_FootIK)
	if not check(studio.open_preset("Hero_09_LookAt_FootIK.json"), "Open Hero_09_LookAt_FootIK failed"):
		cleanup_lock.call(); return
	studio.action("play")
	var l_actor = studio.builder.actor
	l_actor.modifier.capture = true
	await step_physics(22)
	var yaw_when_on: float = float(l_actor.modifier.look_yaw)
	var l_skel: Skeleton3D = l_actor.get_node(studio.builder.skeleton_path)
	var head_idx := l_skel.find_bone("Head")
	if not check(head_idx >= 0, "Hero Head bone missing"):
		cleanup_lock.call(); return
	var q_head_on: Quaternion = l_skel.get_bone_pose_rotation(head_idx)
	if l_actor.modifier.pose.size() >= (head_idx + 1) * 7:
		var hi := head_idx * 7
		q_head_on = Quaternion(l_actor.modifier.pose[hi + 3], l_actor.modifier.pose[hi + 4], l_actor.modifier.pose[hi + 5], l_actor.modifier.pose[hi + 6])
	if not check(bool(l_actor.variables.get("LookAtIsInLimitCone", false)) == true,
		"LookYaw=30 deg must keep LookAtIsInLimitCone=true"):
		cleanup_lock.call(); return
	if not check(not l_actor.modifier.contacts.is_empty(),
		"FootIkOn=true must evaluate foot contacts"):
		cleanup_lock.call(); return
	studio.set_variable_live("LookYaw", 85.0)
	await step_physics(6)
	if not check(bool(l_actor.variables.get("LookAtIsInLimitCone", true)) == false,
		"LookYaw=85 deg (>60 deg cone) must set LookAtIsInLimitCone=false"):
		cleanup_lock.call(); return
	studio.set_variable_live("LookAtOn", false)
	studio.set_variable_live("FootIkOn", false)
	await step_physics(26)
	var yaw_when_off: float = float(l_actor.modifier.look_yaw)
	var q_head_off: Quaternion = l_skel.get_bone_pose_rotation(head_idx)
	if l_actor.modifier.pose.size() >= (head_idx + 1) * 7:
		var hi2 := head_idx * 7
		q_head_off = Quaternion(l_actor.modifier.pose[hi2 + 3], l_actor.modifier.pose[hi2 + 4], l_actor.modifier.pose[hi2 + 5], l_actor.modifier.pose[hi2 + 6])
	var look_delta := q_head_on.angle_to(q_head_off)
	if not check(look_delta > 0.15, "Disabling LookAtOn must return head pose (delta=%.3f, yaw_on=%.3f, yaw_off=%.3f)" % [look_delta, yaw_when_on, yaw_when_off]):
		cleanup_lock.call(); return
	if not check(l_actor.modifier.contacts.is_empty(), "Disabling FootIkOn must clear foot IK contacts"):
		cleanup_lock.call(); return
	studio.action("stop")
	print("PASS: Hero_09 LookAtOn/FootIkOn & LookAtIsInLimitCone verified (head delta=%.3f rad)" % look_delta)

	# 5. GDScript Behavior Hooks (Hero_02 Interactive3rdPerson & Hero_05 TakingCover)
	if not check(studio.open_preset("Hero_02_Interactive3rdPerson.json"), "Open Hero_02 failed"):
		cleanup_lock.call(); return
	studio.action("play")
	await step_physics(6)
	var h2_actor = studio.builder.actor
	if not check(h2_actor.state == "Idle", "Hero_02 starts in Idle"):
		cleanup_lock.call(); return
	studio.set_variable_live("LeftStickX", 0.9)
	studio.set_variable_live("LeftStickY", 0.15)
	await step_physics(10)
	if not check(h2_actor.state != "Idle",
		"Hero_02 GDScript must update DirectionAnimation & auto-fire Go (state=%s)" % h2_actor.state):
		cleanup_lock.call(); return
	studio.action("stop")

	if not check(studio.open_preset("Hero_05_TakingCover.json"), "Open Hero_05 failed"):
		cleanup_lock.call(); return
	studio.action("play")
	await step_physics(6)
	var h5_actor = studio.builder.actor
	studio.raise_event_live("Dock")
	await step_physics(6)
	if not check(h5_actor.state == "Docking" or h5_actor.state == "DockedLeft",
		"Hero_05 Dock event must transition to Docking/DockedLeft, got %s" % h5_actor.state):
		cleanup_lock.call(); return
	studio.action("stop")
	print("PASS: Hero_02 & Hero_05 GDScript hooks verified")

	# 6. 1st-Person Eye Camera (Hero_08) & Nested Behavior Refs (Hero_12)
	if not check(studio.open_preset("Hero_08_1stPerson.json"), "Open Hero_08 failed"):
		cleanup_lock.call(); return
	studio.action("play")
	await step_physics(10)
	var h8_actor = studio.builder.actor
	var cam := studio.world.get_node_or_null("FollowCamera") as Camera3D
	if not check(is_instance_valid(cam), "Hero_08 FollowCamera missing"):
		cleanup_lock.call(); return
	var cam_dist := cam.global_position.distance_to(h8_actor.global_position + Vector3(0, 1.62, 0))
	if not check(cam_dist < 0.8, "Hero_08 1stPerson camera must sit near head height (dist=%.3f)" % cam_dist):
		cleanup_lock.call(); return
	studio.action("stop")

	if not check(studio.open_preset("Hero_12_NestedBehaviors.json"), "Open Hero_12 failed"):
		cleanup_lock.call(); return
	studio.action("play")
	studio.raise_event_live("ToReferenceBehavior")
	await step_physics(12)
	studio.set_variable_live("PlaybackSpeed", 1.75)
	await step_physics(4)
	var has_bref_row := false
	var rows_12: Array = studio.hat_timeline.get_filtered_rows()
	var row_types: Array = []
	for r in rows_12:
		row_types.append(str(r.get("type", "")))
		if str(r.get("type", "")) == "behavior_ref":
			has_bref_row = true
			break
	if not check(has_bref_row, "Hero_12 Timeline must expose behavior_ref row (state=%s frames=%d bref=%s types=%s)" % [
		str(studio.builder.actor.state),
		studio.hat_timeline.live_frames.size(),
		str(studio.builder.actor.graph.nodes.get("ReferenceBehavior", {}).get("behavior_ref", "")),
		str(row_types)
	]):
		cleanup_lock.call(); return
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.FLOW, "")
	await process_frame
	var bref_color_ok: bool = HatTimelinePanel.FILTER_DEFS.any(func(d): return str(d[0]) == "behavior_ref" and str(d[2]) == "#4BD7AF")
	if not check(bref_color_ok and float(studio.builder.actor.variables.get("PlaybackSpeed", 0.0)) > 1.7,
		"Hero_12 behavior_ref color & PlaybackSpeed=1.75 check failed"):
		cleanup_lock.call(); return
	studio.action("stop")
	cleanup_lock.call()
	studio.queue_free()
	await process_frame
	print("PASS: Hero_08 1stPerson & Hero_12 NestedBehaviors behavior_ref verified")

	# 7. Zero-margin 2x MotionStudio dual 1600x900 layout (800px each, non-stretched)
	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_TOP_LEFT)
	host.position = Vector2.ZERO
	host.size = Vector2(1600, 900)
	root.add_child(host)
	var dual_box := HBoxContainer.new()
	dual_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	dual_box.add_theme_constant_override("separation", 2)
	host.add_child(dual_box)

	var st_a = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	var st_b = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	st_a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	st_a.size_flags_vertical = Control.SIZE_EXPAND_FILL
	st_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	st_b.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dual_box.add_child(st_a)
	dual_box.add_child(st_b)
	await process_frame
	st_a.set_auto_attach(false, false)
	st_b.set_auto_attach(false, false)
	if st_a.is_pie_attached(): st_a.detach_pie_instance()
	if st_b.is_pie_attached(): st_b.detach_pie_instance()
	st_a.open_preset("RallyPlayer.json")
	st_b.open_preset("RallyPlayer.json")
	await process_frame
	await process_frame

	var inner_pad := st_a.get_child(1) as Control
	var pad_min: Vector2 = inner_pad.get_combined_minimum_size()
	var child_mins := "left=%.0f vp=%.0f beh=%.0f right=%.0f bot=%.0f top=%.0f outer=%.0f" % [
		st_a.left_tabs.get_combined_minimum_size().x,
		st_a.viewport_pane.get_combined_minimum_size().x,
		st_a.behavior_dock_host.get_combined_minimum_size().x,
		st_a.right_tabs.get_combined_minimum_size().x,
		st_a.bottom_tabs.get_combined_minimum_size().x,
		st_a.top_hsplit.get_combined_minimum_size().x,
		st_a.outer_hsplit.get_combined_minimum_size().x,
	]
	if not check(pad_min.x <= 795.0,
		"2x MotionStudio inner pad minimum width must fit <= 795px (got %.1f; %s)" % [pad_min.x, child_mins]):
		st_a.release_file_lock("test_cleanup"); host.queue_free(); return
	if not check(st_a.size.x >= 795.0 and st_b.size.x >= 795.0 and st_a.size.y >= 895.0 and st_b.size.y >= 895.0,
		"2x MotionStudio must fill 1600x900 edge-to-edge (got A=%s B=%s)" % [str(st_a.size), str(st_b.size)]):
		st_a.release_file_lock("test_cleanup"); host.queue_free(); return
	print("PASS: 2x MotionStudio fills 1600x900 edge-to-edge A=%s B=%s (pad_min=%s %s)" % [str(st_a.size), str(st_b.size), str(pad_min), child_mins])
	if st_a.lease_role == "WRITER": st_a.release_file_lock("test_cleanup")
	if st_b.lease_role == "WRITER": st_b.release_file_lock("test_cleanup")

	host.queue_free()
	await process_frame
	print("ALL_HERO_TUTORIALS_AND_LAYOUT_PASS")
	quit(0)
