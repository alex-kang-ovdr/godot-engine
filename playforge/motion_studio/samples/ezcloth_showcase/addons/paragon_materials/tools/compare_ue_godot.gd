extends SceneTree

# Headless side-by-side comparison & quantitative gap calculator.
# Supports both live UE5 matched captures (--ue <dir>) and official UE4 Paragon catalog renders (--catalog <dir>).
# For --ue mode, also computes pixel-aligned Silhouette IoU, corner bgDiff, fgMAE, allMAE,
# and outputs a 3x |UE - Godot| diff image (diff_<name>.png) alongside cmp_<name>.png.
# Usage:
#   godot --headless --path . --script res://addons/paragon_materials/tools/compare_ue_godot.gd -- (--ue <dir> | --catalog <dir>) --godot <godot_dir> --out <out_dir>

const CATALOG_PAIRS := [
	{"name": "sparrow_rogue_front34", "ue": "sparrow/rogue.webp", "godot": "godot_sparrow_rogue_front34.png"},
	{"name": "sparrow_default_front34", "ue": "sparrow/default.webp", "godot": "godot_sparrow_default_front34.png"},
	{"name": "countess_shogun_front34", "ue": "countess/shogun.jpg", "godot": "godot_countess_shogun_front34.png"},
	{"name": "countess_default_closeup", "ue": "countess/default.jpg", "godot": "godot_countess_default_closeup.png"},
	{"name": "gideon_default_front34", "ue": "gideon/default.webp", "godot": "godot_gideon_default_front34.png"},
]

const UE5_PAIRS := [
	{"name": "sparrow_rogue_front34", "ue": "ue5_sparrow_rogue_front34.png", "godot": "godot_sparrow_rogue_front34.png"},
	{"name": "sparrow_rogue_back34", "ue": "ue5_sparrow_rogue_back34.png", "godot": "godot_sparrow_rogue_back34.png"},
	{"name": "sparrow_rogue_closeup", "ue": "ue5_sparrow_rogue_closeup.png", "godot": "godot_sparrow_rogue_closeup.png"},
	{"name": "sparrow_default_front34", "ue": "ue5_sparrow_default_front34.png", "godot": "godot_sparrow_default_front34.png"},
	{"name": "sparrow_default_closeup", "ue": "ue5_sparrow_default_closeup.png", "godot": "godot_sparrow_default_closeup.png"},
	{"name": "countess_shogun_front34", "ue": "ue5_countess_shogun_front34.png", "godot": "godot_countess_shogun_front34.png"},
	{"name": "countess_shogun_back34", "ue": "ue5_countess_shogun_back34.png", "godot": "godot_countess_shogun_back34.png"},
	{"name": "countess_shogun_closeup", "ue": "ue5_countess_shogun_closeup.png", "godot": "godot_countess_shogun_closeup.png"},
	{"name": "countess_default_front34", "ue": "ue5_countess_default_front34.png", "godot": "godot_countess_default_front34.png"},
	{"name": "countess_default_closeup", "ue": "ue5_countess_default_closeup.png", "godot": "godot_countess_default_closeup.png"},
	{"name": "gideon_default_front34", "ue": "ue5_gideon_default_front34.png", "godot": "godot_gideon_default_front34.png"},
	{"name": "gideon_default_closeup", "ue": "ue5_gideon_default_closeup.png", "godot": "godot_gideon_default_closeup.png"},
]

static func _corner_bg(img: Image) -> Color:
	var w := img.get_width()
	var c1 := img.get_pixel(8, 8)
	var c2 := img.get_pixel(w - 9, 8)
	return Color((c1.r + c2.r) * 0.5, (c1.g + c2.g) * 0.5, (c1.b + c2.b) * 0.5, 1.0)

static func _row_bg(img: Image, y: int) -> Color:
	var w := img.get_width()
	var c1 := img.get_pixel(8, y)
	var c2 := img.get_pixel(w - 9, y)
	return Color((c1.r + c2.r) * 0.5, (c1.g + c2.g) * 0.5, (c1.b + c2.b) * 0.5, 1.0)

static func _rgb_stats_fg(img: Image, crop_ratio := 0.44) -> Dictionary:
	var w := img.get_width()
	var h := img.get_height()
	var x0 := int(float(w) * (1.0 - crop_ratio) * 0.5)
	var x1 := w - x0
	var y0 := int(float(h) * 0.10)
	var y1 := int(float(h) * 0.90)

	var sr := 0.0
	var sg := 0.0
	var sb := 0.0
	var sl := 0.0
	var ss := 0.0
	var count := 0
	var step := maxi(1, int(float(w) / 320.0))

	for y in range(y0, y1, step):
		var bg := _row_bg(img, y)
		for x in range(x0, x1, step):
			var c := img.get_pixel(x, y)
			var dist := absf(c.r - bg.r) + absf(c.g - bg.g) + absf(c.b - bg.b)
			if dist < 0.08:
				continue
			sr += c.r
			sg += c.g
			sb += c.b
			sl += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			var mx := maxf(c.r, maxf(c.g, c.b))
			var mn := minf(c.r, minf(c.g, c.b))
			var sat := (mx - mn) / maxf(mx, 1e-4) if mx > 0.03 else 0.0
			ss += sat
			count += 1

	if count == 0:
		return {"r": 0.0, "g": 0.0, "b": 0.0, "l": 0.0, "s": 0.0, "n": 0}
	var inv := 1.0 / float(count)
	return {"r": sr * inv, "g": sg * inv, "b": sb * inv, "l": sl * inv, "s": ss * inv, "n": count}

static func _aligned_metrics(ue_img: Image, gd_img: Image, diff_out_path: String) -> Dictionary:
	var w := ue_img.get_width()
	var h := ue_img.get_height()
	var diff_img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var inter := 0
	var uni := 0
	var fg_err_sum := 0.0
	var fg_err_n := 0
	var all_err_sum := 0.0
	var total_n := 0
	var ue_bg := _corner_bg(ue_img)
	var gd_bg := _corner_bg(gd_img)
	var bg_diff := Vector3(gd_bg.r - ue_bg.r, gd_bg.g - ue_bg.g, gd_bg.b - ue_bg.b).length()

	for y in h:
		var ubg := _row_bg(ue_img, y)
		var gbg := _row_bg(gd_img, y)
		for x in w:
			var uc := ue_img.get_pixel(x, y)
			var gc := gd_img.get_pixel(x, y)
			var dr := absf(gc.r - uc.r)
			var dg := absf(gc.g - uc.g)
			var db := absf(gc.b - uc.b)
			var mae := (dr + dg + db) / 3.0
			all_err_sum += mae
			total_n += 1
			diff_img.set_pixel(x, y, Color(minf(dr * 3.0, 1.0), minf(dg * 3.0, 1.0), minf(db * 3.0, 1.0), 1.0))

			var u_fg := (absf(uc.r - ubg.r) + absf(uc.g - ubg.g) + absf(uc.b - ubg.b)) >= 0.075
			var g_fg := (absf(gc.r - gbg.r) + absf(gc.g - gbg.g) + absf(gc.b - gbg.b)) >= 0.075
			if u_fg or g_fg:
				uni += 1
			if u_fg and g_fg:
				inter += 1
				fg_err_sum += mae
				fg_err_n += 1

	diff_img.save_png(diff_out_path)
	var iou := float(inter) / float(uni) if uni > 0 else 0.0
	var fg_mae := fg_err_sum / float(fg_err_n) if fg_err_n > 0 else 0.0
	var all_mae := all_err_sum / float(total_n) if total_n > 0 else 0.0
	return {
		"iou": iou,
		"bg_diff": bg_diff,
		"fg_mae": fg_mae,
		"all_mae": all_mae,
		"ue_bg": ue_bg,
		"gd_bg": gd_bg,
	}

static func _color_angle_deg(a: Dictionary, b: Dictionary) -> float:
	var va := Vector3(float(a.r), float(a.g), float(a.b))
	var vb := Vector3(float(b.r), float(b.g), float(b.b))
	if va.length_squared() < 1e-6 or vb.length_squared() < 1e-6:
		return 0.0
	var d := clampf(va.normalized().dot(vb.normalized()), -1.0, 1.0)
	return rad_to_deg(acos(d))

static func _center_crop(img: Image, target_w: int, target_h: int) -> Image:
	var src_w := img.get_width()
	var src_h := img.get_height()
	if src_w == target_w and src_h == target_h:
		return img.duplicate()
	var target_aspect := float(target_w) / float(target_h)
	var src_aspect := float(src_w) / float(src_h)
	var cw := src_w
	var ch := src_h
	var ox := 0
	var oy := 0
	if src_aspect > target_aspect:
		cw = int(roundf(float(src_h) * target_aspect))
		ox = (src_w - cw) / 2
	else:
		ch = int(roundf(float(src_w) / target_aspect))
		oy = (src_h - ch) / 2
	var cropped := img.get_region(Rect2i(ox, oy, cw, ch))
	cropped.resize(target_w, target_h, Image.INTERPOLATE_LANCZOS)
	return cropped

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var ue_dir := ""
	var catalog_dir := ""
	var godot_dir := ""
	var out_dir := ""
	for i in args.size():
		if args[i] == "--ue" and i + 1 < args.size():
			ue_dir = args[i + 1]
		elif args[i] == "--catalog" and i + 1 < args.size():
			catalog_dir = args[i + 1]
		elif args[i] == "--godot" and i + 1 < args.size():
			godot_dir = args[i + 1]
		elif args[i] == "--out" and i + 1 < args.size():
			out_dir = args[i + 1]

	if (ue_dir.is_empty() and catalog_dir.is_empty()) or godot_dir.is_empty() or out_dir.is_empty():
		push_error("Usage: (--ue <dir> | --catalog <dir>) --godot <dir> --out <dir>")
		quit(1)
		return

	DirAccess.make_dir_recursive_absolute(out_dir)
	var use_catalog := not catalog_dir.is_empty()
	var base_ue := catalog_dir if use_catalog else ue_dir
	var pairs := CATALOG_PAIRS if use_catalog else UE5_PAIRS

	var sum_dl := 0.0
	var sum_ds := 0.0
	var sum_drgb := 0.0
	var sum_ang := 0.0
	var sum_bg_sat := 0.0
	var sum_iou := 0.0
	var sum_bg_diff := 0.0
	var sum_fg_mae := 0.0
	var sum_all_mae := 0.0
	var compared := 0

	if use_catalog:
		print("SHOT | UE_RGB (L,S) | GODOT_RGB (L,S) | dRGB | dL | dS | HueAng | GD_BgSat")
	else:
		print("SHOT | IoU | bgDiff | fgMAE | allMAE | dRGB | dL | dS | HueAng | UE_BG -> GD_BG")

	for p in pairs:
		var ue_p: String = base_ue.path_join(str(p.ue))
		var gd_p: String = godot_dir.path_join(str(p.godot))
		if not FileAccess.file_exists(ue_p) or not FileAccess.file_exists(gd_p):
			print("SKIP %s (ue=%s gd=%s)" % [p.name, str(FileAccess.file_exists(ue_p)), str(FileAccess.file_exists(gd_p))])
			continue
		var ue_img := Image.load_from_file(ue_p)
		var gd_img := Image.load_from_file(gd_p)
		if ue_img == null or gd_img == null or ue_img.is_empty() or gd_img.is_empty():
			print("SKIP %s (decode failed)" % p.name)
			continue
		ue_img.convert(Image.FORMAT_RGB8)
		ue_img.convert(Image.FORMAT_RGBA8)
		gd_img.convert(Image.FORMAT_RGB8)
		gd_img.convert(Image.FORMAT_RGBA8)

		var hw := 640
		var hh := 720
		var ue_s := _center_crop(ue_img, hw, hh)
		var gd_s := _center_crop(gd_img, hw, hh)

		var sheet := Image.create_empty(hw * 2 + 4, hh, false, Image.FORMAT_RGBA8)
		sheet.fill(Color(0.28, 0.30, 0.34, 1.0))
		sheet.blit_rect(ue_s, Rect2i(0, 0, hw, hh), Vector2i(0, 0))
		sheet.blit_rect(gd_s, Rect2i(0, 0, hw, hh), Vector2i(hw + 4, 0))
		sheet.save_png(out_dir.path_join("cmp_" + str(p.name) + ".png"))

		var su := _rgb_stats_fg(ue_s, 0.44)
		var sg := _rgb_stats_fg(gd_s, 0.44)
		var drgb := Vector3(float(sg.r) - float(su.r), float(sg.g) - float(su.g), float(sg.b) - float(su.b)).length()
		var dl := absf(float(sg.l) - float(su.l))
		var ds := absf(float(sg.s) - float(su.s))
		var ang := _color_angle_deg(su, sg)
		var bg := _corner_bg(gd_s)
		var bg_mx := maxf(bg.r, maxf(bg.g, bg.b))
		var bg_mn := minf(bg.r, minf(bg.g, bg.b))
		var bg_sat := (bg_mx - bg_mn) / maxf(bg_mx, 1e-4) if bg_mx > 0.02 else 0.0

		if use_catalog:
			print("%s | (%.2f,%.2f,%.2f) L=%.2f S=%.2f | (%.2f,%.2f,%.2f) L=%.2f S=%.2f | dRGB=%.3f | dL=%.3f | dS=%.3f | ang=%.1fdeg | bgS=%.3f" % [
				p.name, su.r, su.g, su.b, su.l, su.s, sg.r, sg.g, sg.b, sg.l, sg.s, drgb, dl, ds, ang, bg_sat
			])
		else:
			var am := _aligned_metrics(ue_s, gd_s, out_dir.path_join("diff_" + str(p.name) + ".png"))
			var ub: Color = am.ue_bg
			var gb: Color = am.gd_bg
			print("%s | IoU=%.3f | bgDiff=%.3f | fgMAE=%.3f | allMAE=%.3f | dRGB=%.3f | dL=%.3f | dS=%.3f | ang=%.1fdeg | (%.2f,%.2f,%.2f)->(%.2f,%.2f,%.2f)" % [
				p.name, am.iou, am.bg_diff, am.fg_mae, am.all_mae, drgb, dl, ds, ang,
				ub.r, ub.g, ub.b, gb.r, gb.g, gb.b
			])
			sum_iou += float(am.iou)
			sum_bg_diff += float(am.bg_diff)
			sum_fg_mae += float(am.fg_mae)
			sum_all_mae += float(am.all_mae)

		sum_drgb += drgb
		sum_dl += dl
		sum_ds += ds
		sum_ang += ang
		sum_bg_sat += bg_sat
		compared += 1

	if compared > 0:
		if use_catalog:
			print("SUMMARY n=%d mean_dRGB=%.3f mean_dL=%.3f mean_dS=%.3f mean_ang=%.1fdeg mean_bgSat=%.3f" % [
				compared, sum_drgb / compared, sum_dl / compared, sum_ds / compared, sum_ang / compared, sum_bg_sat / compared
			])
		else:
			print("SUMMARY n=%d mean_IoU=%.3f mean_bgDiff=%.3f mean_fgMAE=%.3f mean_allMAE=%.3f mean_dRGB=%.3f mean_dL=%.3f mean_dS=%.3f mean_ang=%.1fdeg" % [
				compared, sum_iou / compared, sum_bg_diff / compared, sum_fg_mae / compared, sum_all_mae / compared,
				sum_drgb / compared, sum_dl / compared, sum_ds / compared, sum_ang / compared
			])
	quit(0)
