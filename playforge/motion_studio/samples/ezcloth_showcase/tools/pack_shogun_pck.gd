extends SceneTree

# Cloud Run MIME 화이트리스트 호환(.bin 미지원)을 위해 쇼군 바이너리·모션·최적화 텍스처를
# 단일 shogun.pck 파일로 패킹하는 헤드리스 스크립트.
const OPT_TEX_ROOT := "D:/Github/output/MotionStudio/ezcloth-layered-web/dist/paragon_textures"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var sample_root := ProjectSettings.globalize_path("res://").rstrip("/\\")
	var out_path := sample_root.path_join("local/cutting-web/assets/shogun.pck")
	if args.size() >= 1 and not args[0].is_empty():
		out_path = args[0]
	DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())

	var packer := PCKPacker.new()
	var err := packer.pck_start(out_path)
	if err != OK:
		push_error("pck_start failed: %d (%s)" % [err, out_path])
		quit(1)
		return

	var count := 0
	var fixed := [
		["res://local/paragon_characters/countess_shogun.json", sample_root.path_join("local/paragon_characters/countess_shogun.json")],
		["res://local/paragon_characters/countess_shogun.bin", sample_root.path_join("local/paragon_characters/countess_shogun.bin")],
		["res://local/paragon_motions/countess.motion.json", sample_root.path_join("local/paragon_motions/countess.motion.json")],
		["res://local/paragon_motions/countess.motion.bin", sample_root.path_join("local/paragon_motions/countess.motion.bin")],
	]
	for pair in fixed:
		if not FileAccess.file_exists(pair[1]):
			push_error("Missing required Shogun asset: " + pair[1])
			quit(1)
			return
		packer.add_file(pair[0], pair[1])
		count += 1

	# 최적화 폴더의 구형 materials.json 대신 내장 UE 공식 매칭 프리셋을 우선 패킹하고,
	# PNG 텍스처만 OPT_TEX_ROOT(없으면 local/paragon_textures 폴백)에서 가져온다.
	var preset_src := sample_root.path_join("addons/paragon_materials/presets/countess_shogun_ue.json")
	var man_src := preset_src if FileAccess.file_exists(preset_src) else sample_root.path_join("local/paragon_textures/countess_shogun/materials.json")
	var tex_base := OPT_TEX_ROOT if DirAccess.dir_exists_absolute(OPT_TEX_ROOT.path_join("countess_shogun")) else sample_root.path_join("local/paragon_textures")
	if not FileAccess.file_exists(man_src):
		push_error("Missing Shogun materials.json: " + man_src)
		quit(1)
		return
	packer.add_file("res://local/paragon_textures/countess_shogun/materials.json", man_src)
	count += 1

	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(man_src))
	if not parsed is Dictionary or not parsed.has("materials"):
		push_error("Invalid materials.json: " + man_src)
		quit(1)
		return
	var added_png := {}
	for sec_name in parsed.materials:
		var spec: Dictionary = parsed.materials[sec_name]
		var textures: Dictionary = spec.get("textures", {})
		for uniform in textures:
			var fname := str(textures[uniform])
			if added_png.has(fname):
				continue
			var src_png := tex_base.path_join("countess_shogun").path_join(fname)
			if not FileAccess.file_exists(src_png):
				src_png = sample_root.path_join("local/paragon_textures/countess_shogun").path_join(fname)
			if not FileAccess.file_exists(src_png):
				push_error("Missing Shogun texture: " + fname)
				quit(1)
				return
			packer.add_file("res://local/paragon_textures/countess_shogun/" + fname, src_png)
			added_png[fname] = true
			count += 1

	# 공유 디테일 노멀/모공 텍스처 패킹.
	var shared_dir := tex_base.path_join("_shared")
	if not DirAccess.dir_exists_absolute(shared_dir):
		shared_dir = sample_root.path_join("local/paragon_textures/_shared")
	var da := DirAccess.open(shared_dir)
	if da != null:
		da.list_dir_begin()
		var fn := da.get_next()
		while not fn.is_empty():
			if not da.current_is_dir() and fn.to_lower().ends_with(".png"):
				packer.add_file("res://local/paragon_textures/_shared/" + fn, shared_dir.path_join(fn))
				count += 1
			fn = da.get_next()
		da.list_dir_end()

	err = packer.flush(true)
	if err != OK:
		push_error("PCK flush failed: %d" % err)
		quit(1)
		return
	var fsize := FileAccess.get_size(out_path)
	print("PACKED_SHOGUN_PCK files=%d bytes=%d path=%s tex_src=%s" % [count, fsize, out_path, tex_base])
	quit(0)
