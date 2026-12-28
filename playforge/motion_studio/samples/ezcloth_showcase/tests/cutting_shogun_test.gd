extends SceneTree

# 쇼군 Cutting Lab 통합 검수 테스트:
# LayeredSpring 역전 0, 로인클로스 충돌 마스크, 의상 찢기/당기기/누르기/물 분사/헤어 커팅/모션 전환/충돌체 뷰/캐릭터 전환 검증.
const Scene = preload("res://demo/cutting_lab.tscn")
var lab
var errors := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, why: String) -> void:
	if not ok:
		errors += 1
		push_error("SHOGUN_CUT_FAIL: " + why)

# 특정 EzCloth 스트립이 소유한 현재 라이브 삼각형 개수를 집계한다.
func count_strip_tris(strip_id: int) -> int:
	var cnt := 0
	for s in lab.hair_cut._surfaces:
		var s_ids: PackedInt32Array = s.ids
		var s_own: PackedInt32Array = s.owners
		var dg := bool(s.get("group_cards", true))
		for k in range(0, s_ids.size(), 3):
			if lab.hair_cut._tri_owner(s_own, s_ids[k], s_ids[k + 1], s_ids[k + 2], dg) == strip_id:
				cnt += 1
	return cnt

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if "--pack" in args:
		var index := args.find("--pack") + 1
		if index >= args.size() or not ProjectSettings.load_resource_pack(args[index], false):
			push_error("Failed to mount Shogun test pack")
			quit(1)
			return
	var render := DisplayServer.get_name() != "headless"
	var out := ProjectSettings.globalize_path("res://../../test-results/tearing/shogun")
	DirAccess.make_dir_recursive_absolute(out)
	if not render:
		root.size = Vector2i(1440, 900)
	lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.set_process_unhandled_input(false)
	await process_frame
	lab.load_actor("shogun")
	await process_frame
	await process_frame

	check(lab.role == "shogun", "role != shogun")
	check(lab.actor != null and lab.actor.source == "shogun", "actor invalid")
	check(lab.suit.materials.size() == 4, "expected 4 shogun tear materials, got %d" % lab.suit.materials.size())
	var total_links: int = lab.links
	check(total_links >= 20, "expected all 19 shogun EzCloth strips (>=20 links), got %d" % total_links)
	lab.framing(false)
	await process_frame

	# 0) 메뉴/도구 전환 시 카메라 불변 확인
	var base_cam := [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly]
	for tid in [0, 1, 3, 4, 5, 0]:
		lab.choose_tool(tid)
		check(base_cam == [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly], "camera changed on choose_tool(%d)" % tid)

	# 1) 기본 대기 모션 + LayeredSpring 역전 0 확인
	for i in 12:
		lab._physics_process(1.0 / 60.0)
	var st_idle: Dictionary = lab.actor.armor.get_layered_telemetry()
	print("SHOGUN_CUT idle layered=", st_idle)
	check(int(st_idle.get("post_inversions", 0)) == 0, "idle layered post_inversions > 0")
	if render:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out.path_join("shogun_idle.png"))

	# 2) 복부 천 부위 찢기(평면 스킨 팔레트 기준 spine_02 월드 위치 = pose * bone_rest)
	var sp_idx: int = lab.actor.rig.find_bone("spine_02")
	var sp_rest: Vector3 = lab.actor.model.bone_rest[sp_idx]
	var torso_c: Vector3 = lab.actor.rig.global_transform * (lab.actor.rig.get_bone_global_pose(sp_idx) * sp_rest)
	print("SHOGUN_CUT torso_c=", torso_c)
	lab.choose_tool(0)
	# 복부 중심을 지나는 절개로 배꼽과 의상 주름 경계를 함께 검수한다.
	var belly: Vector3 = lab.actor.rig.global_transform * (lab.actor.rig.get_bone_global_pose(sp_idx) * Vector3(0.0, 1.250, 0.135))
	var s_a: Vector2 = lab.camera.unproject_position(belly + Vector3(-0.070, 0.005, 0.0))
	var s_b: Vector2 = lab.camera.unproject_position(belly + Vector3(0.070, -0.005, 0.0))
	lab.begin_press(s_a)
	for i in range(1, 9):
		lab.move_press(s_a.lerp(s_b, float(i) / 8.0))
	lab.dragging = false
	var tore: bool = lab.finish_stroke()
	var navel := Vector2(0.0, 1.258)
	var distance := INF
	for k in 8:
		var a: Vector4 = lab.suit._paths[k]
		var b: Vector4 = lab.suit._paths[k + 1]
		var nearest := Geometry2D.get_closest_point_to_segment(navel, Vector2(a.x, a.y), Vector2(b.x, b.y))
		distance = minf(distance, nearest.distance_to(navel))
	check(distance < 0.006, "tear missed navel by %.4f m" % distance)
	check(tore and lab.suit.count == 1 and not lab.suit.last_hit_armor, "shogun cloth tear failed tore=%s count=%d armor=%s" % [str(tore), lab.suit.count, str(lab.suit.last_hit_armor)])
	# 쇼군 복부/상체 피부 패치가 얼굴 영역이 아닌 균일한 우하단 어깨 피부 아일랜드를 가리키는지 검증한다.
	check(lab.suit.materials[0].get_shader_parameter("skin_patch") == Vector4(0.75, 0.82, 0.08, 0.06), "shogun skin_patch mismatch")
	if render:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out.path_join("shogun_cloth_tear.png"))
		lab.height = 1.24
		lab.span = 0.42
		lab.update_camera()
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out.path_join("shogun_cloth_tear_closeup.png"))
		lab.hud.hide()
		lab.camera.size = 0.135
		lab.camera.h_offset = 0
		lab.camera.global_position = belly + Vector3(-0.53, 0.08, 0.84) * 3.0
		lab.camera.look_at(belly, Vector3.UP)
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out.path_join("shogun_navel.png"))
		lab.hud.show()
		lab.update_camera()
	lab.reset()
	check(lab.suit.count == 0, "suit reset failed")

	# 2b) 갑옷 부위(가슴 흉갑 M02 + 어깨 갑옷 M00) 전용 흠집·찌그러짐 + 당기기 차단 검증(근접 샷)
	var sp3_idx: int = lab.actor.rig.find_bone("spine_03")
	var ch_c: Vector3 = lab.actor.rig.global_transform * (lab.actor.rig.get_bone_global_pose(sp3_idx) * lab.actor.model.bone_rest[sp3_idx])
	lab.height = 1.36
	lab.span = 0.78
	lab.update_camera()
	await process_frame
	var ca_a: Vector2 = lab.camera.unproject_position(ch_c + Vector3(-0.07, 0.03, 0.12))
	var ca_b: Vector2 = lab.camera.unproject_position(ch_c + Vector3(0.08, -0.02, 0.12))
	lab.choose_tool(0)
	lab.begin_press(ca_a)
	for i in range(1, 9):
		lab.move_press(ca_a.lerp(ca_b, float(i) / 8.0))
	lab.dragging = false
	var hit_chest: bool = lab.finish_stroke()
	print("SHOGUN_CUT chest armor hit=", hit_chest, " last_hit_armor=", lab.suit.last_hit_armor)
	check(hit_chest and lab.suit.last_hit_armor, "shogun chest breastplate did not trigger armor damage mode")
	var sh_idx: int = lab.actor.rig.find_bone("shoulderpad_03_SHOGUN_l")
	var sh_c: Vector3 = lab.actor.rig.global_transform * (lab.actor.rig.get_bone_global_pose(sh_idx) * lab.actor.model.bone_rest[sh_idx])
	var ar_a: Vector2 = lab.camera.unproject_position(sh_c + Vector3(-0.05, 0.04, 0.08))
	var ar_b: Vector2 = lab.camera.unproject_position(sh_c + Vector3(0.06, -0.05, 0.08))
	lab.begin_press(ar_a)
	for i in range(1, 9):
		lab.move_press(ar_a.lerp(ar_b, float(i) / 8.0))
	lab.dragging = false
	var hit_ar: bool = lab.finish_stroke()
	print("SHOGUN_CUT shoulder armor hit=", hit_ar, " last_hit_armor=", lab.suit.last_hit_armor)
	check(hit_ar and lab.suit.last_hit_armor, "shogun shoulderpad did not trigger armor damage mode")
	lab.choose_tool(3)
	var arm_pull_ok: bool = lab.pull.press(lab.camera, lab.camera.unproject_position(sh_c + Vector3(0.0, 0.0, 0.08)))
	check(not arm_pull_ok, "shogun armor should block elastic fabric pull")
	if render:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out.path_join("shogun_armor_damage.png"))
	lab.reset()
	lab.framing(false)
	await process_frame

	# 2c) 허리천(M16_WaistCloth) 부분 절단(매달림 + 진자 스윙) -> 2차 절단(완전 낙하) 검증
	var w_sid := -1
	for sid in lab.actor.get_cut_strip_count():
		var st_w: Dictionary = lab.actor.get_cut_strip(sid)
		if str(st_w.kind) == "waist":
			w_sid = sid
			break
	check(w_sid >= 0, "shogun waist cut strip missing")
	if w_sid >= 0:
		lab.yaw = 0.95
		lab.height = 0.85
		lab.span = 1.15
		lab.update_camera()
		await process_frame
		lab.choose_tool(1)
		var wc0: Vector3 = lab.hair_cut.center(w_sid, 1).lerp(lab.hair_cut.center(w_sid, 2), 0.5)
		var wp: Vector2 = lab.camera.unproject_position(wc0)
		var scale_px := float(root.size.y) / 900.0
		var partial_ok: bool = lab.hair_cut.stroke(lab.camera, wp - Vector2(68, 0)*scale_px, wp + Vector2(6, 0)*scale_px)
		print("SHOGUN_CUT waist partial ok=", partial_ok, " flaps=", lab.hair_cut.hanging_flaps.size(), " partial_cuts=", lab.hair_cut.partial_cuts, " split_tris=", lab.hair_cut.split_triangles)
		var growth_sections := 0
		for surf in lab.hair_cut._surfaces:
			var expected: bool = surf.group_cards or surf.node.name == "M16_WaistCloth"
			check(surf.grow == expected, "Shogun recovery mode " + str(surf.node.name))
			if surf.grow: growth_sections += 1
		check(growth_sections == 4, "three hair sections and long red waist fabric grow")
		check(lab.hair_cut.hanging_flaps.size() <= lab.hair_cut.Profile.STROKE_LIMITS.waist, "waist stroke exceeded panel budget")
		check(partial_ok and lab.hair_cut.hanging_flaps.size() >= 1, "shogun waist partial hanging cut failed")
		check(lab.hair_cut.split_triangles > 0, "shogun waist partial cut did not clip straddling triangles")
		var d0: Vector3 = lab.hair_cut.hanging_flaps[0].cur_dir if not lab.hair_cut.hanging_flaps.is_empty() else Vector3.ZERO
		for _f in 24:
			lab._physics_process(1.0 / 60.0)
		var d1: Vector3 = lab.hair_cut.hanging_flaps[0].cur_dir if not lab.hair_cut.hanging_flaps.is_empty() else Vector3.ZERO
		print("SHOGUN_CUT waist flap swing delta=", d0.distance_to(d1))
		check(d0.distance_to(d1) > 0.02, "shogun hanging flap did not simulate/swing")
		if render:
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(out.path_join("shogun_waist_partial_cut.png"))
		# 남은 연결부을 다시 베어 완전 분리(낙하)
		if not lab.hair_cut.hanging_flaps.is_empty():
			var flaps_before: int = lab.hair_cut.hanging_flaps.size()
			var flap0: Dictionary = lab.hair_cut.hanging_flaps[0]
			var patch = flap0.patch
			print("WAIST fraction=", patch.fraction, " pins=", patch.pinned.size(), " error=", _pin_error(patch, lab.actor.model.cloak_cloth))
			check(absf(patch.fraction - 0.5) < 0.12 and patch.pinned.size() >= 2 and patch.pinned.size() <= 4, "waist cut width or representative seam anchors incorrect")
			check(_pin_error(patch, lab.actor.model.cloak_cloth) < 0.001, "waist seam separated")
			var turn_start: float = lab.gizmo_value("turn")
			var seam_error := 0.0
			var surface_distance := 0.0
			for step in 48:
				lab.set_turn(turn_start + sin(PI * (step+1)/48.0)*25.0)
				lab._physics_process(1.0/60.0)
				seam_error = maxf(seam_error,_pin_error(patch, lab.actor.model.cloak_cloth))
				for i in patch.pinned:
					var surface: Vector3 = lab.actor.model.stage_xf * patch.targets[i]
					surface_distance = maxf(surface_distance, surface.distance_to(patch.cloth.points[i]))
			print("WAIST turn parent mm=", seam_error*1000.0, " skinned vertex mm=", surface_distance*1000.0)
			check(seam_error < 0.001,"turn separated waist cut seam")
			check(patch.cloth.settings.damping == lab.actor.model.cloak_cloth.settings.damping and patch.cloth.acceleration == lab.actor.model.cloak_cloth.acceleration, "waist solver settings changed")
			var left := Vector2.ZERO
			var right := Vector2.ZERO
			for i in patch.seam:
				var pt: Vector2 = lab.camera.unproject_position(lab.actor.rig.global_transform * patch.targets[i])
				if patch.seam[i] <= 0.0001: left = pt
				if patch.seam[i] >= 0.9999: right = pt
			var axis := right - left
			var before: float = patch.fraction
			check(patch.recut(lab.actor, lab.camera, left + axis * patch.openings[0].x, left + axis * (patch.openings[0].x + before * 0.5)) and is_equal_approx(before, patch.fraction), "repeated waist cut widened slit")
			var seam_gap: Vector2 = patch.openings[0]
			var extension := 0.75 - before
			var lo := maxf(0, seam_gap.x - extension)
			check(patch.recut(lab.actor, lab.camera, left + axis*lo, left + axis*(lo+0.75)), "waist extension missed")
			check(absf(patch.fraction-0.75) < 0.002 and patch.pinned.size() >= 2 and patch.pinned.size() <= 4, "waist 75% coverage or representative seam anchors")
			lab._physics_process(1.0/60.0)
			check(_pin_error(patch, lab.actor.model.cloak_cloth) < 0.001, "waist extension detached pins")
			var full_ok: bool = lab.hair_cut.stroke(lab.camera, left - axis * 0.1, right + axis * 0.1)
			check(full_ok and lab.hair_cut.hanging_flaps.size() < flaps_before and not lab.hair_cut.debris.is_empty(), "shogun hanging flap second cut failed (%d -> %d)" % [flaps_before, lab.hair_cut.hanging_flaps.size()])
			for _f2 in 10:
				lab._physics_process(1.0 / 60.0)
			if render:
				await RenderingServer.frame_post_draw
				root.get_texture().get_image().save_png(out.path_join("shogun_waist_full_cut.png"))
			for frame in 305: lab.hair_cut.advance(1.0/60)
			var waist_growing := false
			for surf in lab.hair_cut._surfaces:
				if surf.node.name == "M16_WaistCloth" and surf.has("fold"):
					var mat: ShaderMaterial = surf.fold.mat
					waist_growing = mat.shader == surf.original.surface_get_material(surf.slot).shader and is_equal_approx(mat.get_shader_parameter("growth_clock"),0.5)
			check(waist_growing, "red waist fabric grows halfway without rotation at 5.25s")
			if render:
				await RenderingServer.frame_post_draw
				root.get_texture().get_image().save_png(out.path_join("shogun_waist_growing.png"))
			for frame in 136: lab.hair_cut.advance(1.0/60)
			check(lab.hair_cut.cuts == 0, "waist growth completed")
		lab.reset()
		check(lab.hair_cut.hanging_flaps.is_empty() and lab.actor.link_count() == total_links, "shogun waist cut reset failed")
		lab.framing(false)
		await process_frame

	# 2d) 하반신 가운데 갑옷 파트(loincloth_fr) 하단 절단 -> 상단까지 반복 절단 검증
	var sid_lc := -1
	for sid in lab.actor.get_cut_strip_count():
		if str(lab.actor.get_cut_strip(sid).get("name", "")) == "loincloth_fr":
			sid_lc = sid
			break
	check(sid_lc >= 0, "shogun loincloth_fr strip missing")
	if sid_lc >= 0:
		var init_lc_tris := count_strip_tris(sid_lc)
		lab.yaw = 0.0
		lab.pitch = 0.0
		lab.height = 0.98
		lab.span = 0.82
		lab.update_camera()
		await process_frame
		lab.choose_tool(1)
		var lc_low_p: Vector2 = lab.camera.unproject_position(lab.hair_cut.center(sid_lc, 3))
		var lc_ok1: bool = lab.hair_cut.stroke(lab.camera, lc_low_p - Vector2(160, 0), lc_low_p + Vector2(160, 0))
		var links_after1: int = lab.actor.link_count()
		var tris_after1 := count_strip_tris(sid_lc)
		print("SHOGUN_CUT loincloth lower ok=", lc_ok1, " links=", total_links, "->", links_after1, " tris=", init_lc_tris, "->", tris_after1, " split=", lab.hair_cut.split_triangles)
		check(lc_ok1 and lab.hair_cut.split_triangles > 0 and links_after1 < total_links and tris_after1 < init_lc_tris, "shogun loincloth lower cut failed")
		for _f_lc1 in 6:
			lab._physics_process(1.0 / 60.0)
		if render:
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(out.path_join("shogun_loincloth_lower_cut.png"))
		# 상단(붉은 오비 바로 아래 마운팅 캡 포함) 재절단 검증
		var lc_hi_p: Vector2 = lab.camera.unproject_position(lab.hair_cut.center(sid_lc, 0) + Vector3(0.0, 0.018, 0.0))
		# Start inside the side ornaments so they do not consume the two armor slots.
		var lc_ok2: bool = lab.hair_cut.stroke(lab.camera, lc_hi_p - Vector2(82, 0), lc_hi_p + Vector2(82, 0))
		var links_after2: int = lab.actor.link_count()
		var tris_after2 := count_strip_tris(sid_lc)
		print("SHOGUN_CUT loincloth upper ok=", lc_ok2, " links=", links_after1, "->", links_after2, " tris=", tris_after1, "->", tris_after2)
		check(lc_ok2 and links_after2 <= total_links - 4 and tris_after2 < int(init_lc_tris * 0.25), "shogun loincloth upper progressive cut failed (tris %d -> %d, links %d -> %d)" % [init_lc_tris, tris_after2, total_links, links_after2])
		for _f_lc2 in 8:
			lab._physics_process(1.0 / 60.0)
		if render:
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(out.path_join("shogun_loincloth_upper_cut.png"))
		for frame in 160: lab.hair_cut.advance(1.0/60)
		check(count_strip_tris(sid_lc) == tris_after2, "recut should restart delay")
		for frame in 155: lab.hair_cut.advance(1.0/60)
		check(count_strip_tris(sid_lc) > tris_after2 and lab.hair_cut.cuts > 0, "loincloth progressive repair")
		for frame in 141: lab.hair_cut.advance(1.0/60)
		check(lab.actor.cut_strips.is_empty() and count_strip_tris(sid_lc) == init_lc_tris, "loincloth automatic repair")
		lab.reset()
		check(lab.actor.link_count() == total_links and count_strip_tris(sid_lc) == init_lc_tris, "shogun loincloth reset failed")
		lab.framing(false)
		await process_frame

	# 2e) 하반신 클리어코트 라텍스 타이즈(외부 허벅지 + 갑옷 절단 후 안쪽 골반/허벅지) 찢기 -> 속살 피부 노출 및 탄성 당기기 허용 검증
	lab.yaw = 0.0
	lab.pitch = 0.0
	lab.height = 0.86
	lab.span = 0.78
	lab.update_camera()
	await process_frame
	# 미절단 loincloth_fr 갑옷 위에서는 당기기가 차단되어야 한다.
	if sid_lc >= 0:
		lab.choose_tool(3)
		var lc_mid_p: Vector2 = lab.camera.unproject_position(lab.hair_cut.center(sid_lc, 1))
		check(not lab.pull.press(lab.camera, lc_mid_p), "uncut shogun loincloth_fr armor should block pull")
	var th_idx: int = lab.actor.rig.find_bone("thigh_twist_02_l")
	var th_c: Vector3 = lab.actor.rig.global_transform * (lab.actor.rig.get_bone_global_pose(th_idx) * lab.actor.model.bone_rest[th_idx])
	lab.choose_tool(0)
	var th_a: Vector2 = lab.camera.unproject_position(th_c + Vector3(-0.03, 0.05, 0.08))
	var th_b: Vector2 = lab.camera.unproject_position(th_c + Vector3(0.03, -0.05, 0.08))
	lab.begin_press(th_a)
	for i in range(1, 9):
		lab.move_press(th_a.lerp(th_b, float(i) / 8.0))
	lab.dragging = false
	var tore_th: bool = lab.finish_stroke()
	print("SHOGUN_CUT thigh tights tear ok=", tore_th, " count=", lab.suit.count, " armor=", lab.suit.last_hit_armor)
	check(tore_th and lab.suit.count == 1 and not lab.suit.last_hit_armor, "shogun thigh tights failed to tear as skin/fabric")
	# 가운데 갑옷(loincloth_fr) 상부를 잘라 안쪽 골반/허벅지 타이즈를 노출한 뒤 찢어 속살 피부 확인
	if sid_lc >= 0:
		lab.choose_tool(1)
		var lc_top_p: Vector2 = lab.camera.unproject_position(lab.hair_cut.center(sid_lc, 0) + Vector3(0.0, 0.018, 0.0))
		check(lab.hair_cut.stroke(lab.camera, lc_top_p - Vector2(160, 0), lc_top_p + Vector2(160, 0)), "shogun loincloth cut for inner tights failed")
		for _f_in in 24:
			lab._physics_process(1.0 / 60.0)
	var pv_idx: int = lab.actor.rig.find_bone("pelvis")
	var pv_c: Vector3 = lab.actor.rig.global_transform * (lab.actor.rig.get_bone_global_pose(pv_idx) * lab.actor.model.bone_rest[pv_idx])
	lab.choose_tool(0)
	var in_a: Vector2 = lab.camera.unproject_position(pv_c + Vector3(-0.04, -0.03, 0.11))
	var in_b: Vector2 = lab.camera.unproject_position(pv_c + Vector3(0.05, -0.10, 0.11))
	lab.begin_press(in_a)
	for i in range(1, 9):
		lab.move_press(in_a.lerp(in_b, float(i) / 8.0))
	lab.dragging = false
	var tore_in: bool = lab.finish_stroke()
	print("SHOGUN_CUT inner pelvic tights tear ok=", tore_in, " count=", lab.suit.count, " armor=", lab.suit.last_hit_armor)
	check(tore_in and lab.suit.count == 2 and not lab.suit.last_hit_armor, "shogun inner pelvic tights failed to tear as skin/fabric")
	if render:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out.path_join("shogun_tights_tear_closeup.png"))
	lab.choose_tool(3)
	var th_pull_ok: bool = lab.pull.press(lab.camera, lab.camera.unproject_position(th_c + Vector3(0.0, 0.0, 0.08)))
	check(th_pull_ok, "shogun thigh tights should allow elastic fabric pull")
	lab.pull.release()
	var in_pull_ok: bool = lab.pull.press(lab.camera, lab.camera.unproject_position(pv_c + Vector3(0.0, -0.06, 0.11)))
	check(in_pull_ok, "shogun inner pelvic tights after armor cut should allow elastic fabric pull")
	lab.pull.release()
	lab.reset()
	lab.framing(false)
	await process_frame

	# 3) 당기기(리셋 직후 spine_02 기준 피킹 -> 임계 거리 초과 시 원형 구멍 파단)
	torso_c = lab.actor.rig.global_transform * (lab.actor.rig.get_bone_global_pose(sp_idx) * sp_rest)
	lab.choose_tool(3)
	var p_a: Vector2 = lab.camera.unproject_position(torso_c + Vector3(0.0, 0.0, 0.11))
	var p_b := p_a + Vector2(0.0, -240.0)
	lab.begin_press(p_a)
	check(lab.pull.held, "shogun pull did not grab")
	lab.move_press(p_b)
	lab.release_press()
	check(lab.suit.count == 1, "shogun pull rupture failed count=%d" % lab.suit.count)
	lab.reset()

	# 4) 누르기(깊이 증가 및 릴리스 복귀)
	torso_c = lab.actor.rig.global_transform * (lab.actor.rig.get_bone_global_pose(sp_idx) * sp_rest)
	p_a = lab.camera.unproject_position(torso_c + Vector3(0.0, 0.0, 0.11))
	lab.choose_tool(5)
	lab.begin_press(p_a)
	for i in 24:
		lab._physics_process(1.0 / 60.0)
	check(lab.pressure.depth > 0.025, "shogun press depth too low: %.4f" % lab.pressure.depth)
	if render:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out.path_join("shogun_press.png"))
	lab.release_press()
	for i in 120:
		lab._physics_process(1.0 / 60.0)
	check(absf(lab.pressure.depth) < 0.005, "shogun press did not recover: %.4f" % lab.pressure.depth)

	# 5) 물 뿌리기
	torso_c = lab.actor.rig.global_transform * (lab.actor.rig.get_bone_global_pose(sp_idx) * sp_rest)
	p_a = lab.camera.unproject_position(torso_c + Vector3(0.0, 0.0, 0.11))
	lab.choose_tool(4)
	check(lab.water.press(lab.camera, p_a), "shogun water press missed")
	for i in 30:
		lab._physics_process(1.0 / 60.0)
	check(lab.water.wet >= 0.99, "shogun water wet too low: %.3f" % lab.water.wet)
	lab.water.held = false
	check(lab.actor.waist_wetness == 0.0, "torso spray leaked to waist")
	for panel in lab.actor.armor.panels:
		check(panel.get("wetness", 0.0) == 0.0, "torso spray leaked to panel")
	for i in 330: lab.water.advance(1.0 / 60.0, false)
	check(lab.water.wet == 0.0, "non-EzCloth wet duration changed")
	lab.reset()

	# 6) 헤어 커팅(메뉴는 카메라를 변경하지 않으므로 테스트가 직접 후방 시점을 맞춘다)
	lab.choose_tool(1)
	lab.yaw = 2.65
	lab.pitch = 0.0
	lab.height = 1.54
	lab.span = 0.72
	lab.update_camera()
	await process_frame
	var h_sid := -1
	for sid in lab.actor.get_cut_strip_count():
		if str(lab.actor.get_cut_strip(sid).kind) == "hair":
			h_sid = sid
			break
	var h_mid: Vector3 = lab.hair_cut.center(h_sid, 0).lerp(lab.hair_cut.center(h_sid, 1), 0.55)
	var hp: Vector2 = lab.camera.unproject_position(h_mid)
	var h_ok: bool = lab.hair_cut.stroke(lab.camera, hp - Vector2(220, 4), hp + Vector2(220, 4))
	check(h_ok and lab.hair_cut.cuts >= 1 and not lab.hair_cut.debris.is_empty() and lab.hair_cut.hanging_flaps.is_empty(), "shogun hair cut failed ok=%s cuts=%d" % [str(h_ok), lab.hair_cut.cuts])
	check(lab.actor.link_count() < total_links, "shogun link_count did not decrease after hair cut")
	if render:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out.path_join("shogun_hair_cut.png"))
	for frame in 451: lab.hair_cut.advance(1.0 / 60.0)
	check(lab.hair_cut.cuts == 0 and lab.actor.link_count() == total_links and lab.actor.cut_hair_lanes.is_empty(), "shogun hair automatic repair")
	lab.reset()
	check(lab.actor.link_count() == total_links and lab.hair_cut.debris.is_empty() and lab.hair_cut.hanging_flaps.is_empty(), "shogun hair reset failed")

	# 7) 모션 전환(대기 -> 질주 -> 공격) 안정성 및 LayeredSpring 역전 0 검증
	lab.choose_tool(0)
	for expected_clip in [1, 2, 0]:
		lab.gizmo("motion")
		check(lab.actor.clip_index == expected_clip, "clip cycle mismatch %d != %d" % [lab.actor.clip_index, expected_clip])
		for i in 20:
			lab._physics_process(1.0 / 60.0)
		var st_m: Dictionary = lab.actor.armor.get_layered_telemetry()
		check(int(st_m.get("post_inversions", 0)) == 0, "clip %d post_inversions=%d" % [expected_clip, int(st_m.get("post_inversions", 0))])
		if render and expected_clip == 1:
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(out.path_join("shogun_sprint.png"))

	# 8) 솔리드 충돌체 & 3상태 파티클 뷰 토글 확인
	lab.gizmo("collider")
	check(lab.actor.show_colliders, "collider toggle ON failed")
	lab._physics_process(1.0 / 60.0)
	var cs: Dictionary = lab.actor.last_col_stats
	print("SHOGUN_CUT collider stats=", cs)
	check(int(cs.get("disabled", 0)) > 0 and int(cs.get("active", 0)) > 0, "expected disabled & active particles: %s" % str(cs))
	if render:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out.path_join("shogun_collider.png"))
	lab.gizmo("collider")
	check(not lab.actor.show_colliders and int(lab.actor.last_col_stats.get("active", -1)) == 0, "collider toggle OFF failed")

	# 9) 캐릭터 전환 시 카메라 불변 및 안정성 검증(shogun -> eve -> tachy -> shogun)
	var sw_cam := [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly]
	lab.choose_tool(0)
	lab.load_actor("eve")
	await process_frame
	check(lab.role == "eve" and lab.tie.available, "switch to eve failed")
	check(sw_cam == [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly], "camera moved on switch to eve")
	lab.load_actor("tachy")
	await process_frame
	check(lab.role == "tachy", "switch to tachy failed")
	check(sw_cam == [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly], "camera moved on switch to tachy")
	lab.load_actor("shogun")
	await process_frame
	check(lab.role == "shogun" and lab.suit.materials.size() == 4, "switch back to shogun failed")
	check(sw_cam == [lab.yaw, lab.pitch, lab.height, lab.span, lab.fly], "camera moved on switch back to shogun")

	print("CUTTING_SHOGUN_TEST ok=%s errors=%d" % [str(errors == 0), errors])
	quit(0 if errors == 0 else 1)

func _pin_error(patch, parent) -> float:
	var worst := 0.0
	var seen := {}
	for k in patch.pinned.size():
		var src: int = patch.parent_indices[k]
		check(not seen.has(src), "duplicate parent particle")
		seen[src] = true
		var pos: Vector3 = patch.cloth.points[patch.pinned[k]]
		worst = maxf(worst, pos.distance_to(parent.points[src]))
	return worst
