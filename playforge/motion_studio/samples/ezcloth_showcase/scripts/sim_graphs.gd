extends RefCounted

# Only edited curves are passed to solvers. Identity curves are UI defaults.
const KEYS := ["base", "reference_pose", "bend"]
const REF_MAX_CM := 10.0
const FREE_LIMIT := 0.01

static func strength(curves: Dictionary, t: float) -> float:
	return sample(curves.base,t) if curves.has("base") else 1.0

static func fixed(curves: Dictionary, t: float) -> bool:
	var end := float(curves.get("fixed_pct", 0.0))
	return end > 0.0 and t * 100.0 <= end + 0.00001

static func distance_strength(curves: Dictionary, t: float) -> float:
	if not curves.get("ref_enabled",true): return 0.0
	var k := strength(curves,t)
	return 0.0 if k <= FREE_LIMIT else k

static func travel_cm(curves: Dictionary, t: float, fallback: float) -> float:
	if not curves.has("reference_pose") or distance_strength(curves,t) <= 0.0: return fallback
	return REF_MAX_CM * sample(curves.reference_pose,t)

static func bind_radial_mask(profile: Dictionary, curves: Dictionary, depths: PackedFloat32Array) -> void:
	if not curves.has("base") and curves.get("ref_enabled",true): return
	var weights := PackedFloat32Array()
	for t in depths: weights.append(distance_strength(curves,t))
	profile.radialMask = weights

## Maps hair ribbons to the selectable graph parts. `hair` retains all legacy
## non-fringe hair (including Tachy hair); Eve's front bang is its own part.
static func hair_part(zone: int, fringe_zone: int, part: String) -> bool:
	if part == "all": return true
	if part == "fringe": return zone == fringe_zone
	if part == "hair": return zone != fringe_zone
	return false

const BONE_LIMITS := {"stiffness":1.0,"damping":1.0,"angle":180.0,"alpha":1.0,"sync":2.0,"soft_mm":33.0}
var bone_overrides := {}

func tune_bones(lab, values: Dictionary) -> bool:
	if not labels.has("chest"): return false
	for key in values:
		if key == "enabled" and typeof(values[key]) == TYPE_BOOL: continue
		if not BONE_LIMITS.has(key) or typeof(values[key]) not in [TYPE_INT,TYPE_FLOAT]: return false
		if not is_finite(values[key]) or values[key] < 0 or values[key] > BONE_LIMITS[key]: return false
	if not lab.dynamics.tune_motion(values): return false
	bone_overrides = values.duplicate()
	_refresh()
	return true

var labels := {}
var overrides := {}
var part := ""
var active := "base"
var revision := 0
var data := {}
var saved := ""
var dirty := false
var overlay := false
var part_view := 1 # 1 graph, 3 particles, 2 mapped bones, 0 hidden
var authored_ranges := {}
const PARAMS := ["wind_scale","fixed_pct","standard","stretch","standard_enabled","stretch_enabled","ref_enabled","bend_enabled","volume_enabled","volume","bend_angle","min_normal","min_cm"]
var extra_defaults := {}

static func bind_options(config: Dictionary, curves: Dictionary) -> void:
	# Omitted selects each asset's authored solver. Explicit OFF also gates
	# the integration pull, final travel projection and per-ribbon constraints.
	if not curves.get("ref_enabled",true): config.enableReferencePose = false
	if curves.has("standard_enabled"): config.enableStandard = curves.standard_enabled
	if curves.has("stretch_enabled"): config.enableStretch = curves.stretch_enabled
	if curves.has("bend_enabled"): config.enableBend = curves.bend_enabled
	if curves.get("volume_enabled", false) and curves.get("volume", 0.8) > 0:
		config.softBody = {"volume":{"boundary":"back","strength":curves.get("volume", 0.8)}}
	if curves.has("bend_angle"): config.bendMaxAngleDeg = curves.bend_angle
	if curves.has("min_normal"): config.enableMinNormal = curves.min_normal
	if curves.has("min_cm"): config.minNormalSlackCm = curves.min_cm

var standard_defaults := {}
var stretch_defaults := {}

static func sample(curve: Dictionary, t: float) -> float:
	var pts: Array = curve.points
	var y := float(pts.back().y)
	for i in range(1, pts.size()):
		if t <= pts[i].x:
			var w := smoothstep(float(pts[i-1].x), float(pts[i].x), t)
			y = lerpf(pts[i-1].y, pts[i].y, w)
			break
	return lerpf(curve.get("y_min", 0.0), curve.get("y_max", 1.0), y)

static func _valid(curve: Variant) -> bool:
	if not curve is Dictionary or not curve.get("points") is Array: return false
	var pts: Array = curve.points
	if pts.size() < 3 or pts.size() > 5: return false
	var prev := -1.0
	for p in pts:
		if not p is Dictionary: return false
		for axis in ["x", "y"]:
			if typeof(p.get(axis)) not in [TYPE_FLOAT, TYPE_INT]: return false
			if not is_finite(p[axis]) or p[axis] < 0 or p[axis] > 1: return false
		if p.x - prev < 0.029: return false
		prev = p.x
	return pts.front().x == 0 and pts.back().x == 1

func start(lab) -> void:
	bone_overrides = {}
	labels = {"hair":"헤어"}
	if lab.role == "eve": labels = {"hair":"포니테일", "fringe":"앞머리"}
	if lab.role == "shogun":
		labels = lab.actor.graph_parts()
	elif lab.tie.available and lab.tie.ten:
		labels.tie = "넥타이"
	if lab.role in ["eve","tachy"] and lab.dynamics.mirrored_grid: labels.chest = "가슴"
	overrides = {}
	authored_ranges = {}
	extra_defaults = {}
	standard_defaults = {}
	stretch_defaults = {}
	for key in labels:
		overrides[key] = {}
		# Null uses the authored per-particle support planes.
		extra_defaults[key] = {"wind_scale":0.0 if key == "chest" else 1.0,"fixed_pct":0.0,"standard_enabled":true,"stretch_enabled":true,"ref_enabled":true,"bend_enabled":true,"volume_enabled":false,"volume":0.8,"bend_angle":180.0,"min_normal":lab.role != "shogun","min_cm":null}
		authored_ranges[key] = _range_preview(lab,key)
		if lab.role == "shogun":
			standard_defaults[key] = lab.actor.armor.group_tuning[key].stiffness
			stretch_defaults[key] = lab.actor.armor.group_tuning[key].stretch_stiffness
		elif key == "chest":
			extra_defaults[key].stretch_enabled = false
			extra_defaults[key].min_normal = false
			extra_defaults[key].volume_enabled = bool(lab.soft_mask & 4)
			standard_defaults[key] = lab.dynamics.patches[0].settings.standardStiffness
			stretch_defaults[key] = 0.78
		elif key == "tie":
			standard_defaults[key] = lab.tie.ten.settings.standardStiffness
			stretch_defaults[key] = lab.tie.ten.settings.stretchStiffness
		else:
			standard_defaults[key] = lab.actor.hair.params.stiffness
			stretch_defaults[key] = lab.actor.hair.params.stretch_stiffness
	part = labels.keys().front() if labels else ""
	active = "base"
	lab.cloth_view.sim_graphs = self
	overlay = false
	_refresh()
	mark_saved()

# The original radii can differ across ribbons in a group. Preview a
# representative strip and retain every original radius until the first edit.
func _range_preview(lab, id: String) -> Dictionary:
	var radii := PackedFloat32Array()
	var stride := 3
	if lab.role == "shogun":
		for panel in lab.actor.armor.panels:
			if panel.kind == id and not panel.is_loincloth and panel.cloth.settings.travelCm.size() > radii.size():
				radii = panel.cloth.settings.travelCm
	elif id == "chest":
		var max_cm: float = lab.dynamics.patches[0].settings.maxTravelCm
		radii = PackedFloat32Array([0.0,max_cm*0.5,max_cm])
		stride = 1
	elif id == "tie":
		radii = lab.tie.ten.settings.travelCm
	else:
		stride = 2
		var hair = lab.actor.hair
		for ribbon in hair.ten.ribbons:
			if not hair_part(ribbon.zone, hair.Zone.FRONT_BANG, id): continue
			if ribbon.ids.size() <= radii.size(): continue
			radii = PackedFloat32Array()
			for idx in ribbon.ids:
				radii.append(hair.p_max_dist[idx] * hair.params.local_range_scale * 100.0)
	var pts := []
	var last := maxi(0, radii.size() / stride - 1)
	for t in [0.0,0.5,1.0]:
		var cm := 0.0 if radii.is_empty() else radii[roundi(t * last) * stride]
		pts.append({"x":t,"y":clampf(cm / REF_MAX_CM,0.0,1.0)})
	return {"y_min":0,"y_max":1,"points":pts}

func profile_json() -> String:
	var profile := overrides.duplicate(true)
	if profile.has("chest") and not bone_overrides.is_empty(): profile.chest.bone = bone_overrides
	for id in profile:
		# An explicit zero distinguishes independent strength from legacy pins.
		if profile[id].has("base"): profile[id].fixed_pct = data[id].fixed_pct
	return JSON.stringify(profile)

func mark_saved() -> void:
	saved = JSON.stringify([data,bone_overrides])
	dirty = false

func restore(lab, json: String) -> void:
	var stored: Variant = JSON.parse_string(json)
	if not stored is Dictionary: return
	# Profiles written before Eve's fringe was selectable stored one `hair`
	# section for every ribbon. Mirror it into the new section when absent.
	if labels.has("fringe") and stored.get("hair") is Dictionary and not stored.has("fringe"):
		stored.fringe = stored.hair.duplicate(true)
	for id in labels:
		if not stored.get(id) is Dictionary: continue
		if id == "chest" and stored[id].get("bone") is Dictionary: tune_bones(lab,stored[id].bone)
		# Legacy curves used a flat strength of 1 at the root to add pins.
		if not stored[id].has("fixed_pct") and _valid(stored[id].get("base")):
			var end := 0.0
			for point in stored[id].base.points:
				if point.y < 1.0: break
				end = float(point.x)
			if end > 0.0: change(lab,"ez_fixed_pct_set",{"part":id,"value":end*100.0})
		for param in PARAMS:
			if stored[id].has(param):
				change(lab,"ez_" + param + "_set",{"part":id,"value":stored[id][param]})
		for key in KEYS:
			if stored[id].has(key):
				change(lab, "ez_curve_set", {"part":id,"graph":key,"curve":stored[id][key]})
	part = labels.keys().front() if labels else ""
	active = "base"
	if lab.role == "shogun":
		lab.actor.armor.graph_active_part = part
		lab.actor.armor.graph_active = active
	mark_saved()

func _refresh() -> void:
	revision += 1
	data = {}
	for id in labels:
		data[id] = {"standard":overrides[id].get("standard",standard_defaults[id]),
			"stretch":overrides[id].get("stretch",stretch_defaults[id])}
		for param in extra_defaults[id]:
			data[id][param] = overrides[id].get(param,extra_defaults[id][param])
		for key in KEYS:
			var y := 1.0
			if key == "reference_pose":
				data[id][key] = overrides[id].get(key,authored_ranges[id])
				continue
			data[id][key] = overrides[id].get(key, {"y_min":0,"y_max":1,
				"points":[{"x":0,"y":y},{"x":0.5,"y":y},{"x":1,"y":y}]})
	dirty = JSON.stringify([data,bone_overrides]) != saved

func heat(id: String, t: float, original: float) -> float:
	if part != "all" and part != id: return original
	if active == "reference_pose" and distance_strength(overrides[id],t) <= 0.0: return original
	if overlay and active == "bend": return sample(data[id].bend, t)
	if not overrides.get(id, {}).has(active): return original
	return sample(overrides[id][active], t)

func change(lab, cmd: String, msg: Dictionary) -> bool:
	var target := str(msg.get("part",""))
	var key := str(msg.get("graph",""))
	var selected := str(msg.get("activeGraph",active))
	if selected not in KEYS or (target != "all" and not labels.has(target)): return false
	match cmd:
		"ez_min_normal_set", "ez_ref_enabled_set","ez_standard_enabled_set","ez_stretch_enabled_set","ez_bend_enabled_set", "ez_volume_enabled_set":
			if typeof(msg.get("value")) != TYPE_BOOL: return false
		"ez_wind_scale_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT]: return false
			if not is_finite(msg.value) or msg.value < 0 or msg.value > 2: return false
		"ez_fixed_pct_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT]: return false
			if not is_finite(msg.value) or msg.value < 0 or msg.value > 100: return false
		"ez_min_cm_set", "ez_bend_angle_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(msg.value): return false
			if cmd == "ez_min_cm_set":
				if msg.value < 0 or msg.value > 10: return false
			elif msg.value < 1 or msg.value > 180: return false
		"ez_standard_set", "ez_stretch_set", "ez_volume_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT]: return false
			if not is_finite(msg.value) or msg.value < 0 or msg.value > 1: return false
		"ez_curve_set":
			if key not in KEYS or not _valid(msg.get("curve")): return false
		"ez_curve_reset":
			if key not in ["all","graphs"] and key not in PARAMS and key not in KEYS: return false
		"ez_curve_select": pass
		_: return false
	for id in labels:
		if id != target and target != "all": continue
		var next: Dictionary = overrides[id].duplicate(true)
		if cmd in ["ez_wind_scale_set","ez_ref_enabled_set","ez_standard_enabled_set","ez_stretch_enabled_set","ez_bend_enabled_set","ez_volume_enabled_set","ez_volume_set","ez_fixed_pct_set","ez_min_cm_set","ez_min_normal_set","ez_bend_angle_set"]:
			var param := cmd.trim_prefix("ez_").trim_suffix("_set")
			if msg.value == extra_defaults[id][param]: next.erase(param)
			else: next[param] = msg.value
		elif cmd in ["ez_standard_set","ez_stretch_set"]:
			var param := "standard" if cmd == "ez_standard_set" else "stretch"
			var defaults := standard_defaults if param == "standard" else stretch_defaults
			if is_equal_approx(msg.value,defaults[id]): next.erase(param)
			else: next[param] = float(msg.value)
		elif cmd == "ez_curve_set":
			next[key] = {"points":msg.curve.points.duplicate(true),"y_min":0,"y_max":1}
		elif cmd == "ez_curve_reset":
			if key == "all": next.clear()
			elif key == "graphs":
				for graph in KEYS: next.erase(graph)
				for param in extra_defaults[id]: next.erase(param)
			else:
				next.erase(key)
				if key == "base": next.erase("ref_enabled")
				if key == "bend":
					next.erase("bend_angle")
					next.erase("bend_enabled")
				if key == "reference_pose":
					next.erase("min_normal")
					next.erase("min_cm")
		if next == overrides[id]: continue
		# Wind is a live native property. Keep particle history and pins intact.
		if cmd == "ez_wind_scale_set" or (cmd == "ez_curve_reset" and key == "wind_scale"):
			var scale: float = next.get("wind_scale",extra_defaults[id].wind_scale)
			if lab.role == "shogun":
				lab.actor.armor.graph_overrides[id] = next
			elif id == "chest":
				lab.dynamics.set_wind_scale(scale)
			elif id == "tie":
				lab.tie.ten.graph_curves = next
			else:
				var hair = lab.actor.hair
				hair.ten.graph_curves_by_part[id] = next
				for ribbon in hair.ten.ribbons:
					if hair_part(ribbon.zone,hair.Zone.FRONT_BANG,id):
						ribbon.wind_enabled = scale > 0
						ribbon.cloth.solver.wind_scale = scale * ribbon.scale.y
			overrides[id] = next
			continue
		if lab.role == "shogun":
			if not lab.actor.apply_graphs(id, next, selected): return false
		elif id == "chest":
			var enabled: bool = next.get("volume_enabled",extra_defaults.chest.volume_enabled)
			var mask: int = (lab.soft_mask | 4) if enabled else (lab.soft_mask & ~4)
			if mask != lab.soft_mask:
				if not lab._replace_chest(lab.chest_mode,mask,-1,next): return false
			elif not lab.dynamics.apply_surface_graphs(next): return false
			lab._apply_cloth_slomo()
		elif id in ["hair", "fringe"]:
			var hair = lab.actor.hair
			hair.ten.graph_curves_by_part[id] = next
			if not hair.ten.configure_part(hair,id):
				hair.ten.graph_curves_by_part[id] = overrides[id]
				return false
		elif id == "tie":
			lab.tie.ten.graph_curves = next
			lab.tie._ten_rows = -1
		overrides[id] = next
	part = target
	active = selected
	if lab.role == "shogun":
		lab.actor.armor.graph_active_part = part
		lab.actor.armor.graph_active = active
	_refresh()
	return true
