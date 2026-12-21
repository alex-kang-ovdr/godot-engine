extends RefCounted

# Browser and desktop share the same GDExtension, topology and input motion.
const Paragon = preload("res://scripts/paragon_ten.gd")
const Ten = preload("res://scripts/ten.gd")
const CapeSkin = preload("cape_skin.gd")
const Waist = preload("shogun_waist.gd")
const Panels = preload("shogun_panels.gd")
const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")
const DT := 1.0/60.0
const JUMP_GRAVITY := 15.5
const JUMP_VELOCITY := 4.31277173
const DEFAULT_ALPHA_CURVE := {
	"fixed_end": 0.10,
	"free_start": 0.56,
	"mid_x": 0.34,
	"mid_y": 0.42,
	"free_floor": 0.20,
}

const ODA_KEYS := ["oda_female_run", "oda_kick", "oda_female_jump"]
var model: RefCounted
var character_id := ""
var wind := Vector3.ZERO
var gravity_scale := 1.0
var _gravity: Array[Vector3] = []
var bone_mode := false
var bone_indices := PackedInt32Array()
var bone_weights := PackedFloat32Array()
var bone_count := 0
var cape: CapeSkin
var waist: Waist
var armor: Panels
var segments := 4
var radius_scale := 1.0
var _tuning: Dictionary = {}
var _tuning_ready := false
var _resume_reset := false
var jump_y := 0.0
var jump_vy := 0.0
var jump_active := false

var selected_part := "all"
var main_enabled := true
var main_enable_standard := true
var main_enable_stretch := true
var main_enable_bend := true
var main_enable_local_range := true
var main_wind_scale := 1.0
var main_use_curve := false
var main_curve := DEFAULT_ALPHA_CURVE.duplicate(true)
var straps_enabled := true
var straps_enable_standard := true
var straps_enable_stretch := true
var straps_enable_bend := true
var straps_enable_local_range := true
var straps_wind_scale := 1.0
var straps_gravity_scale := 1.0
var straps_use_curve := false
var straps_curve := DEFAULT_ALPHA_CURVE.duplicate(true)
var straps_tuning: Dictionary = {}
var strap_defaults: Array[Dictionary] = []

static func eval_alpha_curve(t: float, curve: Dictionary) -> float:
	return Panels.eval_alpha_curve(t, curve)

static func sanitize_curve(curve: Dictionary, base: Dictionary) -> Dictionary:
	return Panels.sanitize_curve(curve, base)

func configure(id: String, folder: String) -> bool:
	var path := folder.path_join(id + ".json")
	character_id = id
	_gravity.clear()
	wind = Vector3.ZERO
	gravity_scale = 1.0
	radius_scale = 1.0
	_tuning.clear()
	_tuning_ready = false
	_resume_reset = false
	jump_y = 0.0
	jump_vy = 0.0
	jump_active = false
	selected_part = "all"
	main_enabled = true
	main_enable_standard = true
	main_enable_stretch = true
	main_enable_bend = true
	main_enable_local_range = true
	main_wind_scale = 1.0
	main_use_curve = false
	main_curve = DEFAULT_ALPHA_CURVE.duplicate(true)
	straps_enabled = true
	straps_enable_standard = true
	straps_enable_stretch = true
	straps_enable_bend = true
	straps_enable_local_range = true
	straps_wind_scale = 1.0
	straps_gravity_scale = 1.0
	straps_use_curve = false
	straps_curve = DEFAULT_ALPHA_CURVE.duplicate(true)
	straps_tuning.clear()
	strap_defaults.clear()
	cape = null
	waist = null
	armor = null
	bone_count = 0
	bone_indices = PackedInt32Array()
	bone_weights = PackedFloat32Array()
	if id.begins_with("ten_"):
		var ten := Ten.new()
		if not ten.load_character(path, false, true, true):
			return false
		for part in ten.parts:
			if not part.has("motion"):
				return false
			var g: Array = part.cloth.settings.tenProfile.gravity
			_gravity.append(Vector3(g[0], g[1], g[2]))
		model = ten
	else:
		var actor := Paragon.new()
		var motion := folder.path_join(id + ".motion.json")
		if not FileAccess.file_exists(motion):
			motion = folder.path_join(id + ".oda.json")
		if not actor.load_character(path, motion):
			return false
		if actor.cloak_section.name == "M08_Cloak":
			cape = CapeSkin.new()
			if not cape.build(actor):
				return false
			bone_count = CapeSkin.COUNT
			bone_indices = cape.indices
			bone_weights = cape.weights
		elif id == "countess_shogun":
			waist = Waist.new()
			armor = Panels.new()
			if not waist.build(actor, actor.bone_names.size() + Panels.HAIR_BONES) or not armor.build(actor, segments):
				return false
			actor.collider_radius_scale = radius_scale
			bone_count = waist.rest.size()
			bone_indices = waist.indices
			bone_weights = waist.weights
		else:
			bone_count = actor.cloak_bone_defs.size()
			bone_indices = actor.cloak_bone_skin_bones
			bone_weights = actor.cloak_bone_skin_weights
		_gravity.append(actor.cloak_cloth.acceleration)
		for ch in actor.strap_chains:
			_gravity.append(ch.cloth.acceleration)
			var sd: Dictionary = ch.cloth.settings.duplicate(true)
			var tr_arr: PackedFloat32Array = sd.travelCm.duplicate()
			var mask_arr := PackedFloat32Array()
			for dist in tr_arr:
				mask_arr.append(1.0 if dist > 0.0 else 0.0)
			strap_defaults.append({"settings": sd, "travelCm": tr_arr, "mask": mask_arr})
		if not actor.strap_chains.is_empty():
			var s0: Dictionary = strap_defaults[0].settings
			straps_tuning = {
				"stiffness": float(s0.get("standardStiffness", 0.85)),
				"stretch_stiffness": float(s0.get("stretchStiffness", 0.65)),
				"bend_stiffness": float(s0.get("bendStiffness", 0.14)),
				"damping": float(s0.get("damping", 0.08)),
				"particle_friction": float(s0.get("particleFriction", 0.22)),
				"local_range_scale": 1.0,
			}
		model = actor
	return true

func _main_part_label() -> String:
	match character_id:
		"sparrow_rogue": return "망토"
		"sparrow_default": return "스커트"
		"countess_shogun": return "허리천"
		"countess_default": return "헤어"
		"gideon_default": return "하의천"
	return "메인"

func _straps_part_label() -> String:
	return "포니테일" if character_id == "sparrow_default" else "스트랩"

func get_parts_meta() -> Array:
	var out: Array = [{"id": "all", "label": "전체"}]
	if not model is Paragon:
		return out
	var actor := model as Paragon
	out.append({"id": "main", "label": _main_part_label()})
	if not actor.strap_chains.is_empty():
		out.append({"id": "straps", "label": _straps_part_label()})
	if armor:
		out.append({"id": "armor", "label": "갑옷"})
		out.append({"id": "tassel", "label": "어깨장식"})
		out.append({"id": "hair", "label": "헤어"})
	return out

func get_parts_telemetry() -> Dictionary:
	var out := {}
	if not model is Paragon:
		return out
	var actor := model as Paragon
	var locked := 0
	var active := 0
	for a in actor.sim_alpha:
		if a <= Paragon.FIXED_ALPHA_THRESHOLD:
			locked += 1
		else:
			active += 1
	var cfg: Dictionary = actor.sim_settings
	out["main"] = {
		"label": _main_part_label(),
		"enabled": bool(_tuning.get("enabled", true)) and main_enabled,
		"enable_standard": main_enable_standard,
		"enable_stretch": main_enable_stretch,
		"enable_bend": main_enable_bend,
		"enable_local_range": main_enable_local_range,
		"stiffness": float(cfg.get("standardStiffness", 0.9)),
		"bend_stiffness": float(cfg.get("bendStiffness", 0.25)),
		"stretch_stiffness": float(cfg.get("stretchStiffness", 1.0)),
		"damping": float(cfg.get("damping", 0.001)),
		"local_range_scale": float(_tuning.get("local_range_scale", _tuning.get("travel_scale", 1.0))),
		"particle_friction": float(cfg.get("particleFriction", 0.5)),
		"gravity_scale": gravity_scale,
		"wind_scale": main_wind_scale,
		"use_alpha_curve": main_use_curve,
		"alpha_curve": main_curve.duplicate(true),
		"particles": actor.sim_rest.size(),
		"bones": bone_count if waist == null else Waist.ISLANDS * Waist.BONES_PER_ISLAND,
		"strands": 1,
		"rows": 8,
		"locked_count": locked,
		"active_count": active,
	}
	if not actor.strap_chains.is_empty():
		var sp_cnt := 0
		var sb_cnt := 0
		var s_rows := 0
		var s_lock := 0
		var s_act := 0
		for ch in actor.strap_chains:
			var r_cnt := int(ch.rest.size() / 3)
			sp_cnt += ch.rest.size()
			sb_cnt += (ch.ids as PackedInt32Array).size()
			s_rows = maxi(s_rows, r_cnt)
			var tr: PackedFloat32Array = ch.cloth.settings.travelCm
			for dist in tr:
				if dist <= 0.0:
					s_lock += 1
				else:
					s_act += 1
		out["straps"] = {
			"label": _straps_part_label(),
			"enabled": bool(_tuning.get("enabled", true)) and straps_enabled,
			"enable_standard": straps_enable_standard,
			"enable_stretch": straps_enable_stretch,
			"enable_bend": straps_enable_bend,
			"enable_local_range": straps_enable_local_range,
			"stiffness": float(straps_tuning.get("stiffness", 0.85)),
			"bend_stiffness": float(straps_tuning.get("bend_stiffness", 0.14)),
			"stretch_stiffness": float(straps_tuning.get("stretch_stiffness", 0.65)),
			"damping": float(straps_tuning.get("damping", 0.08)),
			"local_range_scale": float(straps_tuning.get("local_range_scale", 1.0)),
			"particle_friction": float(straps_tuning.get("particle_friction", 0.22)),
			"gravity_scale": straps_gravity_scale,
			"wind_scale": straps_wind_scale,
			"use_alpha_curve": straps_use_curve,
			"alpha_curve": straps_curve.duplicate(true),
			"particles": sp_cnt,
			"bones": sb_cnt,
			"strands": actor.strap_chains.size(),
			"rows": s_rows,
			"locked_count": s_lock,
			"active_count": s_act,
		}
	if armor:
		var labels := {"armor": "갑옷", "tassel": "어깨장식", "hair": "헤어"}
		for kind in ["armor", "tassel", "hair"]:
			var gt := armor.get_group_telemetry(kind)
			gt["label"] = labels[kind]
			if not bool(_tuning.get("enabled", true)):
				gt["enabled"] = false
			out[kind] = gt
	return out

func _compute_main_alpha_travel(actor: Paragon, travel_scale: float) -> Dictionary:
	var alpha := actor.sim_default_alpha.duplicate()
	var travel := PackedFloat32Array()
	travel.resize(actor.sim_default_travel_cm.size())
	var movable_count := 0
	if not main_use_curve:
		for i in travel.size():
			travel[i] = minf(actor.sim_default_travel_cm[i] * travel_scale, actor.sim_raw_max_dist_cm[i])
			if not main_enable_local_range and alpha[i] > Paragon.FIXED_ALPHA_THRESHOLD and actor.sim_raw_max_dist_cm[i] > 0.0:
				travel[i] = 500.0
			if alpha[i] > Paragon.FIXED_ALPHA_THRESHOLD and travel[i] > 0.0:
				movable_count += 1
	else:
		var fe := clampf(float(main_curve.get("fixed_end", 0.10)), 0.0, 0.92)
		for i in travel.size():
			var raw_d: float = actor.sim_raw_max_dist_cm[i]
			var def_a: float = actor.sim_default_alpha[i]
			var depth: float = actor.sim_depth_t[i]
			if raw_d <= 0.0 or def_a <= Paragon.FIXED_ALPHA_THRESHOLD or depth <= fe + 0.002:
				alpha[i] = 0.0
				travel[i] = 0.0
			else:
				var mob := clampf(1.0 - eval_alpha_curve(depth, main_curve), 0.0, 1.0)
				if mob <= Paragon.FIXED_ALPHA_THRESHOLD:
					alpha[i] = 0.0
					travel[i] = 0.0
				else:
					alpha[i] = mob
					travel[i] = 500.0 if not main_enable_local_range else minf(minf(maxf(raw_d, 25.0), 85.0) * (0.15 + 0.85 * mob) * travel_scale, raw_d)
					if travel[i] > 0.0:
						movable_count += 1
	return {"alpha": alpha, "travel": travel, "movable": movable_count}

func _rebuild_straps() -> bool:
	if not model is Paragon:
		return false
	var actor := model as Paragon
	if actor.strap_chains.is_empty():
		return true
	var range_scale := clampf(float(straps_tuning.get("local_range_scale", 1.0)), 0.2, 3.0)
	var fe := clampf(float(straps_curve.get("fixed_end", 0.10)), 0.0, 0.92)
	var staged: Array = []
	for i in actor.strap_chains.size():
		var ch: Dictionary = actor.strap_chains[i]
		var def: Dictionary = strap_defaults[i]
		var opts: Dictionary = def.settings.duplicate(true)
		opts.standardStiffness = clampf(float(straps_tuning.get("stiffness", opts.standardStiffness)), 0.0, 1.0)
		opts.stretchStiffness = clampf(float(straps_tuning.get("stretch_stiffness", opts.stretchStiffness)), 0.0, 1.0)
		opts.bendStiffness = clampf(float(straps_tuning.get("bend_stiffness", opts.bendStiffness)), 0.0, 1.0)
		opts.damping = clampf(float(straps_tuning.get("damping", opts.damping)), 0.0, 1.0)
		opts.particleFriction = clampf(float(straps_tuning.get("particle_friction", opts.particleFriction)), 0.0, 1.0)
		opts.enableStandard = straps_enable_standard
		opts.enableStretch = straps_enable_stretch
		opts.enableBend = straps_enable_bend
		var base_tr: PackedFloat32Array = def.travelCm
		var tr := PackedFloat32Array()
		tr.resize(base_tr.size())
		var mask := PackedFloat32Array()
		mask.resize(base_tr.size())
		var rows := maxi(1, int(ch.rest.size() / 3))
		for v in base_tr.size():
			var row := int(v / 3)
			var t := float(row) / maxf(1.0, float(rows - 1))
			if not straps_use_curve:
				tr[v] = base_tr[v] * range_scale
				mask[v] = 1.0 if tr[v] > 0.0 else 0.0
			elif row == 0 or t <= fe + 0.002:
				tr[v] = 0.0
				mask[v] = 0.0
			else:
				var mob := clampf(1.0 - eval_alpha_curve(t, straps_curve), 0.0, 1.0)
				if mob <= 0.04:
					tr[v] = 0.0
					mask[v] = 0.0
				else:
					tr[v] = base_tr[v] * range_scale * (0.15 + 0.85 * mob)
					mask[v] = mob
			if not straps_enable_local_range and mask[v] > 0.0:
				tr[v] = 500.0
		opts.travelCm = tr
		opts.subSteps = 1
		var rail := Paragon.TenCloth.new()
		if not rail.configure(ch.rest, ch.cloth.triangles, mask, opts):
			return false
		rail.acceleration = _gravity[i + 1] * straps_gravity_scale
		staged.append(rail)
	for i in staged.size():
		actor.strap_chains[i].cloth = staged[i]
	return true

func apply_tuning(params: Dictionary) -> bool:
	if not model is Paragon:
		return false
	var required_keys := ["stiffness", "stretch_stiffness", "bend_stiffness", "damping",
		"particle_friction", "radius_scale", "enabled", "gravity_scale",
		"wind_strength", "wind_azimuth_deg", "wind_elevation_deg", "wind_freq", "wind_gust"]
	for key in required_keys:
		if not params.has(key):
			return false
		var value: Variant = params[key]
		if key == "enabled":
			if not value is bool:
				return false
		elif not (value is int or value is float) or not is_finite(float(value)):
			return false
	if not params.has("local_range_scale") and not params.has("travel_scale"):
		return false
	var raw_range: Variant = params.get("local_range_scale", params.get("travel_scale", 1.0))
	if not (raw_range is int or raw_range is float) or not is_finite(float(raw_range)):
		return false
	var next := params.duplicate()
	next.stiffness = clampf(float(next.stiffness), 0.0, 1.0)
	next.stretch_stiffness = clampf(float(next.stretch_stiffness), 0.0, 1.0)
	next.bend_stiffness = clampf(float(next.bend_stiffness), 0.0, 1.0)
	next.damping = clampf(float(next.damping), 0.0, 1.0)
	next.particle_friction = clampf(float(next.particle_friction), 0.0, 1.0)
	var range_scale := clampf(float(raw_range), 0.2, 3.0)
	next.travel_scale = range_scale
	next.local_range_scale = range_scale
	next.radius_scale = clampf(float(next.radius_scale), 0.8, 1.2)
	next.wind_strength = clampf(float(next.wind_strength), 0.0, 3.0)
	next.gravity_scale = clampf(float(next.gravity_scale), 0.0, 2.0)
	next.wind_azimuth_deg = clampf(float(next.wind_azimuth_deg), -180.0, 180.0)
	next.wind_elevation_deg = clampf(float(next.wind_elevation_deg), -45.0, 60.0)
	next.wind_freq = clampf(float(next.wind_freq), 0.5, 12.0)
	next.wind_gust = clampf(float(next.wind_gust), 0.0, 1.5)
	if next.has("wind_scale") and (next.wind_scale is int or next.wind_scale is float) and is_finite(float(next.wind_scale)):
		main_wind_scale = clampf(float(next.wind_scale), 0.0, 2.5)
	if next.has("selected_part") and next.selected_part is String:
		selected_part = str(next.selected_part)
	if next.has("use_alpha_curve") and next.use_alpha_curve is bool:
		main_use_curve = bool(next.use_alpha_curve)
	if next.has("alpha_curve") and next.alpha_curve is Dictionary:
		main_curve = sanitize_curve(next.alpha_curve, main_curve)
	if next.has("enable_standard") and next.enable_standard is bool:
		main_enable_standard = bool(next.enable_standard)
	if next.has("enable_stretch") and next.enable_stretch is bool:
		main_enable_stretch = bool(next.enable_stretch)
	if next.has("enable_bend") and next.enable_bend is bool:
		main_enable_bend = bool(next.enable_bend)
	if next.has("enable_local_range") and next.enable_local_range is bool:
		main_enable_local_range = bool(next.enable_local_range)

	var actor := model as Paragon
	var cfg: Dictionary = actor.sim_settings.duplicate(true)
	cfg.standardStiffness = next.stiffness
	cfg.stretchStiffness = next.stretch_stiffness
	cfg.bendStiffness = next.bend_stiffness
	cfg.damping = next.damping
	cfg.particleFriction = next.particle_friction
	cfg.enableStandard = main_enable_standard
	cfg.enableStretch = main_enable_stretch
	cfg.enableBend = main_enable_bend
	var computed := _compute_main_alpha_travel(actor, range_scale)
	var next_alpha: PackedFloat32Array = computed.alpha
	var next_travel: PackedFloat32Array = computed.travel
	var rebuild := cfg != actor.sim_settings or next_travel != actor.sim_travel_cm or next_alpha != actor.sim_alpha
	if rebuild:
		if int(computed.movable) <= 0:
			return false
		var previous_cfg: Dictionary = actor.sim_settings
		var previous_travel: PackedFloat32Array = actor.sim_travel_cm
		var previous_alpha: PackedFloat32Array = actor.sim_alpha
		actor.sim_settings = cfg
		actor.sim_travel_cm = next_travel
		actor.sim_alpha = next_alpha
		if not actor.reconfigure_cloak_alpha():
			actor.sim_settings = previous_cfg
			actor.sim_travel_cm = previous_travel
			actor.sim_alpha = previous_alpha
			return false
		_resume_reset = true
	if _tuning_ready and not bool(_tuning.get("enabled", true)) and bool(next.enabled):
		_resume_reset = true
	gravity_scale = float(next.gravity_scale)
	straps_gravity_scale = gravity_scale
	radius_scale = float(next.radius_scale)
	actor.collider_radius_scale = radius_scale
	if armor:
		for kind in ["armor", "tassel", "hair"]:
			if armor.group_tuning.has(kind):
				armor.group_tuning[kind]["gravity_scale"] = gravity_scale
	if next.has("part_params") and next.part_params is Dictionary:
		var pp_all: Dictionary = next.part_params
		for pid in pp_all:
			if pp_all[pid] is Dictionary:
				apply_part_tuning(str(pid), pp_all[pid])
	_tuning = next
	_tuning_ready = true
	return true

func apply_part_tuning(part_id: String, patch: Dictionary) -> bool:
	if not model is Paragon:
		return false
	var actor := model as Paragon
	if part_id == "all":
		if patch.has("enabled"):
			var en := bool(patch.enabled)
			main_enabled = en
			straps_enabled = en
			if _tuning_ready:
				_tuning["enabled"] = en
			if armor:
				for kind in ["armor", "tassel", "hair"]:
					armor.group_tuning[kind]["enabled"] = en
		if patch.has("gravity_scale"):
			var gs := clampf(float(patch.gravity_scale), 0.0, 2.0)
			gravity_scale = gs
			straps_gravity_scale = gs
			if _tuning_ready:
				_tuning["gravity_scale"] = gs
			if armor:
				for kind in ["armor", "tassel", "hair"]:
					armor.group_tuning[kind]["gravity_scale"] = gs
		if patch.has("radius_scale"):
			radius_scale = clampf(float(patch.radius_scale), 0.8, 1.2)
			actor.collider_radius_scale = radius_scale
			if _tuning_ready:
				_tuning["radius_scale"] = radius_scale
		for flag in ["enable_standard", "enable_stretch", "enable_bend", "enable_local_range"]:
			if patch.has(flag):
				var fv := bool(patch[flag])
				if _tuning_ready:
					_tuning[flag] = fv
				if not actor.strap_chains.is_empty():
					apply_part_tuning("straps", {flag: fv})
				if armor:
					for kind in ["armor", "tassel", "hair"]:
						armor.set_group_tuning(kind, {flag: fv}, bool(armor.group_tuning[kind].get("use_alpha_curve", false)), armor.group_tuning[kind].get("alpha_curve", DEFAULT_ALPHA_CURVE))
		return apply_part_tuning("main", patch)
	if part_id == "main":
		if patch.has("enabled"):
			var was_on := main_enabled
			main_enabled = bool(patch.enabled)
			if main_enabled and not was_on:
				_resume_reset = true
		if patch.has("enable_standard"): main_enable_standard = bool(patch.enable_standard)
		if patch.has("enable_stretch"): main_enable_stretch = bool(patch.enable_stretch)
		if patch.has("enable_bend"): main_enable_bend = bool(patch.enable_bend)
		if patch.has("enable_local_range"): main_enable_local_range = bool(patch.enable_local_range)
		if patch.has("wind_scale"):
			main_wind_scale = clampf(float(patch.wind_scale), 0.0, 2.5)
		if patch.has("gravity_scale"):
			gravity_scale = clampf(float(patch.gravity_scale), 0.0, 2.0)
			if _tuning_ready:
				_tuning["gravity_scale"] = gravity_scale
		if patch.has("use_alpha_curve"):
			main_use_curve = bool(patch.use_alpha_curve)
		if patch.has("alpha_curve") and patch.alpha_curve is Dictionary:
			main_curve = sanitize_curve(patch.alpha_curve, main_curve)
			main_use_curve = bool(patch.get("use_alpha_curve", true))
		var cfg: Dictionary = actor.sim_settings.duplicate(true)
		if patch.has("stiffness"): cfg.standardStiffness = clampf(float(patch.stiffness), 0.0, 1.0)
		if patch.has("stretch_stiffness"): cfg.stretchStiffness = clampf(float(patch.stretch_stiffness), 0.0, 1.0)
		if patch.has("bend_stiffness"): cfg.bendStiffness = clampf(float(patch.bend_stiffness), 0.0, 1.0)
		if patch.has("damping"): cfg.damping = clampf(float(patch.damping), 0.0, 1.0)
		if patch.has("particle_friction"): cfg.particleFriction = clampf(float(patch.particle_friction), 0.0, 1.0)
		cfg.enableStandard = main_enable_standard
		cfg.enableStretch = main_enable_stretch
		cfg.enableBend = main_enable_bend
		var range_scale := float(_tuning.get("local_range_scale", _tuning.get("travel_scale", 1.0)))
		if patch.has("local_range_scale"):
			range_scale = clampf(float(patch.local_range_scale), 0.2, 3.0)
		elif patch.has("travel_scale"):
			range_scale = clampf(float(patch.travel_scale), 0.2, 3.0)
		var computed := _compute_main_alpha_travel(actor, range_scale)
		var next_alpha: PackedFloat32Array = computed.alpha
		var next_travel: PackedFloat32Array = computed.travel
		if cfg != actor.sim_settings or next_travel != actor.sim_travel_cm or next_alpha != actor.sim_alpha:
			if int(computed.movable) <= 0:
				return false
			var prev_cfg: Dictionary = actor.sim_settings
			var prev_tr: PackedFloat32Array = actor.sim_travel_cm
			var prev_al: PackedFloat32Array = actor.sim_alpha
			actor.sim_settings = cfg
			actor.sim_travel_cm = next_travel
			actor.sim_alpha = next_alpha
			if not actor.reconfigure_cloak_alpha():
				actor.sim_settings = prev_cfg
				actor.sim_travel_cm = prev_tr
				actor.sim_alpha = prev_al
				return false
			_resume_reset = true
		if _tuning_ready:
			_tuning["stiffness"] = cfg.standardStiffness
			_tuning["stretch_stiffness"] = cfg.stretchStiffness
			_tuning["bend_stiffness"] = cfg.bendStiffness
			_tuning["damping"] = cfg.damping
			_tuning["particle_friction"] = cfg.particleFriction
			_tuning["local_range_scale"] = range_scale
			_tuning["travel_scale"] = range_scale
			_tuning["enable_standard"] = main_enable_standard
			_tuning["enable_stretch"] = main_enable_stretch
			_tuning["enable_bend"] = main_enable_bend
			_tuning["enable_local_range"] = main_enable_local_range
		return true
	if part_id == "straps":
		if actor.strap_chains.is_empty():
			return false
		if patch.has("enabled"):
			var was_s := straps_enabled
			straps_enabled = bool(patch.enabled)
			if straps_enabled and not was_s:
				_resume_reset = true
		if patch.has("wind_scale"):
			straps_wind_scale = clampf(float(patch.wind_scale), 0.0, 2.5)
		if patch.has("gravity_scale"):
			straps_gravity_scale = clampf(float(patch.gravity_scale), 0.0, 2.0)
		var rebuild_s := false
		if patch.has("enable_standard"): straps_enable_standard = bool(patch.enable_standard); rebuild_s = true
		if patch.has("enable_stretch"): straps_enable_stretch = bool(patch.enable_stretch); rebuild_s = true
		if patch.has("enable_bend"): straps_enable_bend = bool(patch.enable_bend); rebuild_s = true
		if patch.has("enable_local_range"): straps_enable_local_range = bool(patch.enable_local_range); rebuild_s = true
		for key in ["stiffness", "stretch_stiffness", "bend_stiffness", "damping", "particle_friction", "local_range_scale"]:
			if patch.has(key):
				straps_tuning[key] = float(patch[key])
				rebuild_s = true
		if patch.has("use_alpha_curve"):
			straps_use_curve = bool(patch.use_alpha_curve)
			rebuild_s = true
		if patch.has("alpha_curve") and patch.alpha_curve is Dictionary:
			straps_curve = sanitize_curve(patch.alpha_curve, straps_curve)
			straps_use_curve = bool(patch.get("use_alpha_curve", true))
			rebuild_s = true
		if rebuild_s:
			if not _rebuild_straps():
				return false
			_resume_reset = true
		return true
	if part_id in ["armor", "tassel", "hair"] and armor:
		var gt: Dictionary = armor.group_tuning.get(part_id, Panels.default_group_params(part_id))
		var use_cv := bool(patch.get("use_alpha_curve", gt.get("use_alpha_curve", false)))
		var cv: Dictionary = gt.get("alpha_curve", DEFAULT_ALPHA_CURVE)
		if patch.has("alpha_curve") and patch.alpha_curve is Dictionary:
			cv = patch.alpha_curve
			use_cv = bool(patch.get("use_alpha_curve", true))
		var ok := armor.set_group_tuning(part_id, patch, use_cv, cv)
		if ok:
			_resume_reset = true
		return ok
	return false

func set_part_alpha_curve(part_id: String, curve: Dictionary) -> bool:
	var target := "main" if part_id == "all" else part_id
	return apply_part_tuning(target, {"alpha_curve": curve, "use_alpha_curve": true})

func reset_part(part_id: String) -> bool:
	if not model is Paragon:
		return false
	var actor := model as Paragon
	if part_id == "all" or part_id == "main":
		var defs: Dictionary = actor.default_settings
		main_enabled = true
		main_enable_standard = true
		main_enable_stretch = true
		main_enable_bend = true
		main_enable_local_range = true
		main_wind_scale = 1.0
		main_use_curve = false
		main_curve = DEFAULT_ALPHA_CURVE.duplicate(true)
		var ok_m := apply_part_tuning("main", {
			"enabled": true,
			"enable_standard": true,
			"enable_stretch": true,
			"enable_bend": true,
			"enable_local_range": true,
			"stiffness": defs.standardStiffness,
			"stretch_stiffness": defs.stretchStiffness,
			"bend_stiffness": defs.bendStiffness,
			"damping": defs.damping,
			"particle_friction": defs.particleFriction,
			"local_range_scale": 1.0,
			"wind_scale": 1.0,
			"use_alpha_curve": false,
		})
		if part_id == "all":
			gravity_scale = 1.0
			radius_scale = 1.0
			actor.collider_radius_scale = 1.0
			if _tuning_ready:
				_tuning["enabled"] = true
				_tuning["enable_standard"] = true
				_tuning["enable_stretch"] = true
				_tuning["enable_bend"] = true
				_tuning["enable_local_range"] = true
				_tuning["gravity_scale"] = 1.0
				_tuning["radius_scale"] = 1.0
			if not actor.strap_chains.is_empty():
				reset_part("straps")
			if armor:
				for kind in ["armor", "tassel", "hair"]:
					armor.reset_group(kind)
		_resume_reset = true
		return ok_m
	if part_id == "straps" and not actor.strap_chains.is_empty():
		straps_enabled = true
		straps_enable_standard = true
		straps_enable_stretch = true
		straps_enable_bend = true
		straps_enable_local_range = true
		straps_wind_scale = 1.0
		straps_gravity_scale = gravity_scale
		straps_use_curve = false
		straps_curve = DEFAULT_ALPHA_CURVE.duplicate(true)
		var s0: Dictionary = strap_defaults[0].settings
		straps_tuning = {
			"stiffness": float(s0.get("standardStiffness", 0.85)),
			"stretch_stiffness": float(s0.get("stretchStiffness", 0.65)),
			"bend_stiffness": float(s0.get("bendStiffness", 0.14)),
			"damping": float(s0.get("damping", 0.08)),
			"particle_friction": float(s0.get("particleFriction", 0.22)),
			"local_range_scale": 1.0,
		}
		var ok_s := _rebuild_straps()
		_resume_reset = true
		return ok_s
	if part_id in ["armor", "tassel", "hair"] and armor:
		var ok_a := armor.reset_group(part_id)
		_resume_reset = true
		return ok_a
	return false

func _wind_at(time: float) -> Vector3:
	var az := deg_to_rad(float(_tuning.wind_azimuth_deg))
	var el := deg_to_rad(float(_tuning.wind_elevation_deg))
	var phase := time * float(_tuning.wind_freq)
	var gust := float(_tuning.wind_gust)
	var pulse := maxf(0.0, 0.72 + gust * (0.72 * sin(phase) + 0.28 * cos(phase * 2.21)))
	var direction := Vector3(cos(az) * cos(el), sin(el), sin(az) * cos(el))
	return direction * float(_tuning.wind_strength) * 9.2 * pulse

func trigger_jump(velocity := JUMP_VELOCITY) -> void:
	jump_y = 0.0
	jump_vy = clampf(float(velocity), 1.5, 8.0)
	jump_active = true

func advance_jump(dt: float) -> void:
	if not jump_active:
		return
	var tick := clampf(dt, 0.0, 0.1)
	jump_y += jump_vy * tick - 0.5 * JUMP_GRAVITY * tick * tick
	jump_vy -= JUMP_GRAVITY * tick
	if jump_y <= 0.0:
		jump_y = 0.0
		jump_vy = 0.0
		jump_active = false

static func motion_keys(actor: Paragon) -> Array:
	return actor.motion.names if actor.motion is Paragon.HeroMotion else ODA_KEYS

static func lengths(actor: RefCounted) -> Array:
	if actor is Paragon and actor.motion is Paragon.HeroMotion:
		return actor.motion.names.map(func(key): return int(actor.motion.clips[key].frames))
	return [240, 240, 180]

func step(clip: int, frame: int, reset: bool) -> Dictionary:
	if model is Paragon:
		if _tuning_ready:
			wind = _wind_at(frame * DT)
		if not bool(_tuning.get("enabled", true)):
			return _skin_only_frame(clip, frame)
		var step_reset := reset or _resume_reset
		if not main_enabled:
			var sample_off := _skin_only_frame(clip, frame)
			if armor:
				if not armor.step(model, wind, 1.0 if _tuning_ready else gravity_scale, step_reset):
					return {}
				if not step_reset:
					sample_off.us += armor.solve_us
				map_sample(sample_off)
			_resume_reset = false
			return sample_off
		model.cloak_cloth.acceleration = _gravity[0] * gravity_scale + wind * main_wind_scale
		for i in model.strap_chains.size():
			model.strap_chains[i].cloth.acceleration = _gravity[i+1] * straps_gravity_scale + wind * straps_wind_scale
		var key: String = motion_keys(model)[clip]
		if not model.step(key, frame * DT, DT, step_reset, straps_enabled, Paragon.MODE_SIM_ONLY):
			return {}
		var sample := {"sim":model.sim_points, "us":(model.main_ns + model.rails_ns)*0.001 if not step_reset else 0.0}
		if armor:
			if not armor.step(model, wind, 1.0 if _tuning_ready else gravity_scale, step_reset):
				return {}
			if not step_reset:
				sample.us += armor.solve_us
		map_sample(sample)
		_resume_reset = false
		return sample
	if model is Ten:
		# TEN source clips use Z-up. The rendered avatar and controls use Y-up.
		var force := Vector3(wind.x, -wind.z, wind.y)
		for i in model.parts.size():
			var g := _gravity[i] * gravity_scale + force
			model.parts[i].cloth.settings.tenProfile.gravity = [g.x, g.y, g.z]
		return ten_frame(model, Ten.CLIPS[clip]+frame, reset)
	return {}

func _skin_only_frame(clip: int, frame: int) -> Dictionary:
	var actor := model as Paragon
	var key: String = motion_keys(actor)[clip]
	actor._build_skeleton_pose(key, frame * DT)
	actor.active_shapes = actor._build_colliders()
	var sim := Binding.skin(actor.sim_rest, actor.sim_bones, actor.sim_weights, actor.skin_xforms)
	if sim.size() != actor.sim_rest.size():
		return {}
	actor.sim_targets = sim
	actor.sim_points = sim.duplicate()
	actor.cloak_targets = actor._transfer_sim_to_render(sim)
	actor.cloak_points = actor.cloak_targets.duplicate()
	actor.cloak_target_normals = actor.compute_normals(actor.cloak_targets, actor.cloak_section.indices)
	actor.cloak_normals = actor.cloak_target_normals.duplicate()
	actor.main_ns = 0
	actor.rails_ns = 0
	if armor:
		armor.skin = actor.skin_xforms.duplicate()
		for i in Panels.HAIR_BONES:
			armor.skin.append(armor.skin[armor.head])
	var sample := {"sim":actor.sim_points, "us":0.0}
	map_sample(sample)
	return sample

# Mapping changes never advance the solver, reset a clip or modify the input pose.
func map_sample(sample: Dictionary) -> void:
	if not model is Paragon or sample.is_empty():
		return
	var actor := model as Paragon
	var start := Time.get_ticks_usec()
	if not bone_mode or bone_count == 0:
		sample.skin = armor.skin.duplicate() if armor else actor.skin_xforms.duplicate()
		sample.cloth = [actor._transfer_sim_to_render(sample.sim)]
	else:
		sample.cloth = []
		if cape:
			var palette := actor.skin_xforms.duplicate()
			cape.append_pose(palette, sample.sim)
			sample.skin = palette
		elif waist:
			var palette := armor.skin.duplicate()
			waist.append_pose(palette, sample.sim)
			sample.skin = palette
		else:
			actor._solve_cloak_bones()
			sample.skin = actor.skin_xforms.duplicate()
			for k in actor.cloak_bone_defs.size():
				var index: int = actor.cloak_bone_defs[k].boneIndex
				actor.world_pos[index] = actor.cloak_bone_anim_pos[k]
				actor.world_rot[index] = actor.cloak_bone_anim_rot[k]
				actor.skin_xforms[index] = actor._cloak_bone_anim_skin[k]
	sample.map_us = Time.get_ticks_usec() - start

static func paragon_frame(model: Paragon, clip: String, f: int, reset: bool) -> Dictionary:
	if not model.step(clip, f*DT, DT, reset, true, Paragon.MODE_SURFACE):
		return {}
	return {
		"skin": model.skin_xforms.duplicate(), "cloth": [model.cloak_points],
		"sim": model.sim_points, "us": (model.main_ns + model.rails_ns)*0.001 if not reset else 0.0,
	}

static func ten_frame(model: Ten, f: int, reset: bool) -> Dictionary:
	if not model.sample(f, reset, true):
		return {}
	var row: Array = model.poses[f]
	var skin: Array[Transform3D] = []
	for k in range(0, row.size(), 7):
		var q := Quaternion(row[k+3], row[k+4], row[k+5], row[k+6]).normalized()
		skin.append(Transform3D(Basis(q), Vector3(row[k], row[k+1], row[k+2])))
	var sim := PackedVector3Array()
	var cloth := []
	var ns := 0
	for part in model.parts:
		if part.kind == "body":
			continue
		ns += part.cloth.solver.read_ns()
		cloth.append(part.points)
		# The source clips use Z-up. Apply just the displacement, as in
		# transfer_clip(), to the Y-up skinned proxy in display coordinates.
		var p: Dictionary = part.proxy
		var world: PackedVector3Array = part.cloth.solver.skin_proxy(p.vertices, p.joints, p.weights, skin)
		if world.size() != part.cloth.points.size():
			return {}
		var motion = part.motion
		motion.stream.seek(f*motion.stride)
		var goals: PackedVector3Array = motion.stream.get_data(world.size()*12)[1].to_vector3_array()
		for i in world.size():
			var d: Vector3 = part.cloth.points[i] - goals[i]
			world[i] += Vector3(d.x, d.z, -d.y)
		sim.append_array(world)
	return {"skin": skin, "cloth": cloth, "sim": sim, "us": 0.0 if reset else ns*0.001}
