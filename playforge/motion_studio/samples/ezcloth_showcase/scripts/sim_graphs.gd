extends RefCounted
const EzProfile = preload("res://addons/motion_studio_ezcloth/runtime/profile.gd")
const ChestProfile = preload("res://scripts/ezcloth_profiles/chest.gd")
const Profile = preload("res://scripts/ezcloth_profiles/common.gd")

# Only edited curves are passed to solvers. Identity curves are UI defaults.
const KEYS := ["base", "reference_pose", "bend"]
const REF_MAX_CM = Profile.REF_MAX_CM
const FREE_LIMIT = Profile.FREE_LIMIT

static func strength(curves: Dictionary, t: float) -> float:
	return sample(curves.base,t) if curves.has("base") else 1.0

static func fixed(curves: Dictionary, t: float, distance_cm := INF) -> bool:
	if curves.get("fixed_cm") != null:
		var cm := float(curves.fixed_cm)
		return cm > 0.0 and distance_cm <= cm + 0.00001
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

## Use each distinct depth in the active SimMesh. Legacy four-point saves
## retain their original interpolation until the first edit. The native
## solver receives per-particle radii in centimetres and a binary active mask.
static func _contact_default_radius(lab, part: String) -> float:
	if part == "tie": return preload("res://scripts/ezcloth_profiles/tie.gd").TEN.particle_radius
	if lab != null and lab.role == "shogun" and part == "chest": return ChestProfile.SOLVER.particleRadiusCm
	if lab != null and lab.role == "shogun":
		return float(lab.actor.armor.group_tuning.get(part, {}).get("particle_radius", Profile.DEFAULT_RADIUS_CM))
	if lab != null and part == "chest" and not lab.dynamics.patches.is_empty():
		return float(lab.dynamics.patches[0].settings.get("particleRadius", Profile.DEFAULT_RADIUS_CM))
	return Profile.DEFAULT_RADIUS_CM

var _contact_cache := {}
var _contact_key := ""

func contact_graph(lab, id: String) -> Dictionary:
	var key := "%s/%s/%s" % [id,revision,lab.lod_level]
	if key == _contact_key: return _contact_cache
	var unique := {}
	for part in labels:
		if part != id and id != "all": continue
		if lab.role == "shogun" and part == "chest":
			_add_rows(unique,3)
		elif lab.role == "shogun":
			for panel in lab.actor.armor.panels:
				if panel.kind == part: _add_rows(unique,panel.divisions)
		elif part == "chest":
			for i in lab.dynamics.rest.size():
				unique[snappedf(lab.dynamics.graph_depth(i),0.000001)] = true
		elif part == "tie":
			_add_rows(unique,lab.tie.BANDS)
		else:
			var h = lab.actor.hair
			for ribbon in h.ten.ribbons:
				if hair_part(ribbon.zone,h.Zone.FRONT_BANG,part):
					_add_rows(unique,ribbon.ids.size()/2-1)
	var depth := unique.keys()
	depth.sort()
	if depth.size() < 2: depth = [0.0,1.0]
	var source: String = labels.keys().front() if id == "all" and labels else id
	var stored: Dictionary = overrides.get(source,{}).get("contact",{})
	var base := _contact_default_radius(lab,source)
	var radius := []
	var use := []
	for t in depth:
		radius.append(base if stored.is_empty() else _contact_value(stored,t,false))
	var use_depth: Array = stored.get("useDepth",[0.0,1.0/3.0,2.0/3.0,1.0])
	for t in use_depth:
		use.append(1 if stored.is_empty() else int(_contact_value(stored,t,true)))
	_contact_key = key
	_contact_cache = {"depth":depth,"radius":radius,"use":use,"useDepth":use_depth.duplicate()}
	return _contact_cache

static func _add_rows(unique: Dictionary, divisions: int) -> void:
	if divisions < 1: return
	for i in divisions+1: unique[snappedf(float(i)/divisions,0.000001)] = true

static func bind_contact(config: Dictionary, contact: Dictionary, depths: PackedFloat32Array) -> void:
	if contact.is_empty() or depths.is_empty(): return
	var radii := PackedFloat32Array()
	var mask := PackedFloat32Array()
	for t in depths:
		radii.append(_contact_value(contact,t,false))
		mask.append(_contact_value(contact,t,true))
	config.collisionRadiiCm = radii
	config.collisionMask = mask

static func _contact_value(contact: Dictionary, t: float, binary: bool) -> float:
	var depth: Array = contact.get("depth",[0.0,1.0/3.0,2.0/3.0,1.0])
	if binary and contact.has("useDepth"): depth = contact.useDepth
	var right := clampi(depth.bsearch(t),1,depth.size()-1)
	var left := right-1
	var f := clampf(inverse_lerp(depth[left],depth[right],t),0,1)
	if binary: return float(contact.use[right if f >= 0.5 else left])
	return lerpf(contact.radius[left],contact.radius[right],smoothstep(0,1,f))

static func _valid_contact(value: Variant) -> bool:
	if not value is Dictionary: return false
	var count := 4
	if value.has("depth"):
		if value.has("useDepth"):
			if value.size() != 4 or not value.useDepth is Array or value.useDepth.size() != 4: return false
			if value.useDepth.front() != 0 or value.useDepth.back() != 1: return false
			for i in 4:
				var x = value.useDepth[i]
				if typeof(x) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(x) or (i > 0 and x <= value.useDepth[i-1]): return false
		elif value.size() != 3: return false
		if not value.depth is Array: return false
		count = value.depth.size()
		if count < 2 or count > 512: return false
		var prev := -1.0
		for t in value.depth:
			if typeof(t) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(t) or t < 0 or t > 1 or t <= prev: return false
			prev = t
	elif value.size() != 2: return false
	for key in ["radius", "use"]:
		if not value.get(key) is Array or value[key].size() != (4 if key == "use" and value.has("useDepth") else count): return false
		for item in value[key]:
			if typeof(item) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(item): return false
			if key == "radius" and (item < 0 or item > 5): return false
			if key == "use" and item != 0 and item != 1: return false
	return true

const BONE_LIMITS = ChestProfile.BONE_LIMITS
var bone_overrides := {}

func tune_bones(lab, values: Dictionary) -> bool:
	if not labels.has("chest"): return false
	var target = lab.actor.chest_cloth if lab.role == "shogun" else lab.dynamics
	if not target: return false
	for key in values:
		if key == "enabled" and typeof(values[key]) == TYPE_BOOL: continue
		if not BONE_LIMITS.has(key) or typeof(values[key]) not in [TYPE_INT,TYPE_FLOAT]: return false
		if not is_finite(values[key]) or values[key] < 0 or values[key] > BONE_LIMITS[key]: return false
	if not target.tune_motion(values): return false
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
var bone_focus := false
var part_view := 1 # 1 graph, 3 particles, 2 mapped bones, 0 hidden
var authored_ranges := {}
const PARAMS := ["standard_iterations","volume_iterations","stretch_iterations","ref_iterations","bend_iterations","wind_scale","fixed_pct","fixed_cm","standard","stretch","standard_enabled","stretch_enabled","ref_enabled","use_rest_pos","bend_enabled","volume_enabled","volume","bend_angle","min_normal","min_cm","virtual_collision_mode"]
var extra_defaults := {}

static func vcp_mode(level: int) -> String:
	return Profile.VCP_MODES[level] if level >= 0 and level < Profile.VCP_MODES.size() else Profile.VCP_MODES[0]

static func bind_options(config: Dictionary, curves: Dictionary) -> void:
	# Omitted selects each asset's authored solver. Explicit OFF also gates
	# the integration pull, final travel projection and per-ribbon constraints.
	if not curves.get("ref_enabled",true): config.enableDistanceSpring = false
	config.standardIterations = int(curves.get("standard_iterations",Profile.GRAPH.standard_iterations))
	config.stretchIterations = int(curves.get("stretch_iterations",Profile.GRAPH.stretch_iterations))
	config.bendIterations = int(curves.get("bend_iterations",Profile.GRAPH.bend_iterations))
	config.distanceIterations = int(curves.get("ref_iterations",Profile.GRAPH.ref_iterations))
	config.volumeIterations = int(curves.get("volume_iterations",config.get("volumeIterations",Profile.GRAPH.volume_iterations)))
	if curves.has("standard_enabled"): config.enableStandard = curves.standard_enabled
	if curves.has("stretch_enabled"): config.enableStretch = curves.stretch_enabled
	if curves.has("bend_enabled"): config.enableBend = curves.bend_enabled
	if curves.get("volume_enabled", false) and curves.get("volume", Profile.GRAPH.volume) > 0:
		config.softBody = {"volume":{"boundary":"back","strength":curves.get("volume", Profile.GRAPH.volume)}}
	if curves.has("bend_angle"): config.bendMaxAngleDeg = curves.bend_angle
	if curves.has("min_normal"): config.enableMinNormal = curves.min_normal
	if curves.has("min_cm"): config.minNormalSlackCm = curves.min_cm
	# Deprecated: the former edge-midpoint preset remains available only via the native API.
	# Saved detail 1 follows the same triangle-centroid rule as detail 0.
	config.virtualCollisionMode = vcp_mode(int(curves.get("virtual_collision_mode", 1)))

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
		extra_defaults[key] = EzProfile.resolve(Profile.GRAPH, Profile.GRAPH_BY_ROLE.get(lab.role, {}),
				Profile.CHEST_GRAPH if key == "chest" else {})
		authored_ranges[key] = _range_preview(lab,key)
		if lab.role == "shogun" and key == "chest":
			standard_defaults[key] = ChestProfile.SURFACE_SETTINGS.standardStiffness
			stretch_defaults[key] = ChestProfile.STRETCH_STIFFNESS
			extra_defaults[key].volume_iterations = ChestProfile.SOLVER.volumeIterations
			extra_defaults[key].wind_scale = ChestProfile.SOLVER.windScale
		elif lab.role == "shogun":
			standard_defaults[key] = lab.actor.armor.group_tuning[key].stiffness
			stretch_defaults[key] = lab.actor.armor.group_tuning[key].stretch_stiffness
		elif key == "chest":
			extra_defaults[key].volume_enabled = bool(lab.soft_mask & 4)
			extra_defaults[key].volume_iterations = ChestProfile.SOLVER.volumeIterations
			extra_defaults[key].wind_scale = ChestProfile.SOLVER.windScale
			standard_defaults[key] = lab.dynamics.patches[0].settings.standardStiffness
			stretch_defaults[key] = ChestProfile.STRETCH_STIFFNESS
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
	_sync_virtual_collision(lab)

func effective_virtual_collision_mode(lab, id: String) -> int:
	var requested := int(overrides.get(id, {}).get("virtual_collision_mode", -1))
	if requested >= 0: return clampi(requested, 0, 2)
	return int(Profile.VCP_LOD.get(lab.role, clampi(int(lab.lod_level), 0, 2)))

func virtual_collision_label(mode: int) -> String:
	return ["삼각형 중심", "삼각형 중심", "파티클"][clampi(mode, 0, 2)]

func runtime_curves(lab, id: String, source: Variant = null, lod_override := -1) -> Dictionary:
	var curves: Dictionary = (overrides.get(id, {}) if source == null else source).duplicate(true)
	if int(curves.get("virtual_collision_mode", -1)) < 0:
		curves.virtual_collision_mode = int(Profile.VCP_LOD.get(lab.role, clampi(int(lab.lod_level if lod_override < 0 else lod_override), 0, 2)))
	return curves

func set_virtual_lod(lab, level: int, skip_chest := false) -> bool:
	if level < 0 or level > 2: return false
	return _sync_virtual_collision(lab, skip_chest)

func _sync_virtual_collision(lab, skip_chest := false) -> bool:
	for id in labels:
		if int(overrides[id].get("virtual_collision_mode", -1)) >= 0: continue
		if skip_chest and id == "chest": continue
		var curves := runtime_curves(lab, id)
		if lab.role == "shogun":
			if not lab.actor.apply_graphs(id, curves, active): return false
		elif id == "chest":
			if lab.dynamics.mirrored_grid and not lab.dynamics.apply_surface_graphs(curves): return false
		elif id in ["hair", "fringe"]:
			var hair = lab.actor.hair
			hair.ten.graph_curves_by_part[id] = curves
			if not hair.ten.configure_part(hair, id): return false
		elif id == "tie":
			lab.tie.ten.graph_curves = curves
			lab.tie._ten_rows = -1
	return true

# The original radii can differ across ribbons in a group. Preview a
# representative strip and retain every original radius until the first edit.
func _range_preview(lab, id: String) -> Dictionary:
	var radii := PackedFloat32Array()
	var stride := 3
	if lab.role == "shogun" and id == "chest":
		var radius: float = ChestProfile.SOLVER.maxTravelCm
		radii = PackedFloat32Array([0,radius*0.5,radius])
		stride = 1
	elif lab.role == "shogun":
		for panel in lab.actor.armor.panels:
			if panel.kind == id and panel.cloth.settings.travelCm.size() > radii.size():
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

# Editor-only lengths. Do not serialize them into a tuning profile or use
# animated world-space distances to determine fixed particles.
var _editor_key := ""
var _editor_graphs := {}

func editor_graphs(lab) -> Dictionary:
	var key := "%d/%d" % [revision, lab.lod_level]
	if key == _editor_key: return _editor_graphs
	_editor_key = key
	_editor_graphs = {}
	for id in data:
		var span := 0.0
		if lab.role == "shogun" and id == "chest":
			span = 6.0
		elif lab.role == "shogun":
			for panel in lab.actor.armor.panels:
				if panel.kind != id: continue
				var rest: PackedVector3Array = panel.rest
				if rest.size() >= 6: span = maxf(span, rest[1].distance_to(rest[-2]) * 100.0)
		elif id == "chest":
			for cm in lab.dynamics.pin_distances_cm:
				if is_finite(cm): span = maxf(span,cm)
		elif id == "tie":
			span = lab.tie.PITCH * lab.tie.BANDS * 100.0
		else:
			var h = lab.actor.hair
			for ribbon in h.ten.ribbons:
				if hair_part(ribbon.zone,h.Zone.FRONT_BANG,id): span = maxf(span,ribbon.span_cm)
		_editor_graphs[id] = data[id].duplicate()
		_editor_graphs[id].fixed_span_cm = ceilf(span * 10.0) / 10.0
	return _editor_graphs

func profile_json() -> String:
	var profile := overrides.duplicate(true)
	if profile.has("chest") and not bone_overrides.is_empty(): profile.chest.bone = bone_overrides
	for id in profile:
		# An explicit zero distinguishes independent strength from legacy pins.
		if profile[id].has("base") and not profile[id].has("fixed_cm"): profile[id].fixed_pct = data[id].fixed_pct
	return JSON.stringify(profile)

func mark_saved() -> void:
	saved = JSON.stringify([data,bone_overrides,overrides])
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
		if not stored[id].has("fixed_pct") and not stored[id].has("fixed_cm") and _valid(stored[id].get("base")):
			var end := 0.0
			for point in stored[id].base.points:
				if point.y < 1.0: break
				end = float(point.x)
			if end > 0.0: change(lab,"ez_fixed_pct_set",{"part":id,"value":end*100.0})
		for param in PARAMS:
			if stored[id].has(param):
				var value = stored[id][param]
				# Older Standard and Volume selectors allowed up to eight passes.
				if param in ["standard_iterations","volume_iterations"] and typeof(value) in [TYPE_INT,TYPE_FLOAT] and value > 3 and value <= 8 and value == floor(value):
					value = 3
				change(lab,"ez_" + param + "_set",{"part":id,"value":value},true)
		for key in KEYS:
			if stored[id].has(key):
				change(lab, "ez_curve_set", {"part":id,"graph":key,"curve":stored[id][key]})
		if stored[id].has("contact"):
			change(lab,"contact_graph",{"part":id,"contact":stored[id].contact})
		if stored[id].has("colliders") and stored[id].colliders is Dictionary:
			overrides[id].colliders = stored[id].colliders.duplicate(true)
			if lab.role != "shogun": lab.dynamics.contacts.migrate(overrides[id])
			if lab.role == "shogun" and overrides[id].colliders.has("cloth"):
				lab.actor.set_contact_ids(id,overrides[id].colliders.cloth)
	_refresh()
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
	dirty = JSON.stringify([data,bone_overrides,overrides]) != saved

func heat(id: String, t: float, original: float) -> float:
	if part != "all" and part != id: return original
	if active == "reference_pose" and distance_strength(overrides[id],t) <= 0.0: return original
	if overlay and active == "bend": return sample(data[id].bend, t)
	if not overrides.get(id, {}).has(active): return original
	return sample(overrides[id][active], t)

func change(lab, cmd: String, msg: Dictionary, restoring := false) -> bool:
	var target := str(msg.get("part",""))
	var key := str(msg.get("graph",""))
	var selected := str(msg.get("activeGraph",active))
	if selected not in KEYS or (target != "all" and not labels.has(target)): return false
	match cmd:
		"ez_min_normal_set", "ez_ref_enabled_set","ez_standard_enabled_set","ez_stretch_enabled_set","ez_bend_enabled_set", "ez_volume_enabled_set":
			if typeof(msg.get("value")) != TYPE_BOOL: return false
		"ez_use_rest_pos_set":
			if target != "chest" or typeof(msg.get("value")) != TYPE_BOOL: return false
		"ez_wind_scale_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT]: return false
			if not is_finite(msg.value) or msg.value < 0 or msg.value > 2: return false
		"ez_fixed_pct_set", "ez_fixed_cm_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT]: return false
			if not is_finite(msg.value) or msg.value < 0 or msg.value > (100 if cmd == "ez_fixed_pct_set" else 1000): return false
		"ez_min_cm_set", "ez_bend_angle_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(msg.value): return false
			if cmd == "ez_min_cm_set":
				if msg.value < 0 or msg.value > 10: return false
			elif msg.value < 1 or msg.value > 180: return false
		"ez_virtual_collision_mode_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(float(msg.value)) or msg.value != floor(msg.value) or msg.value < -1 or msg.value > 2: return false
		"ez_standard_iterations_set", "ez_volume_iterations_set", "ez_ref_iterations_set", "ez_bend_iterations_set", "ez_stretch_iterations_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(msg.value): return false
			if msg.value != floor(msg.value) or msg.value < 0 or msg.value > 3: return false
		"ez_standard_set", "ez_stretch_set", "ez_volume_set":
			if typeof(msg.get("value")) not in [TYPE_FLOAT,TYPE_INT]: return false
			if not is_finite(msg.value) or msg.value < 0 or msg.value > 1: return false
		"ez_curve_set":
			if key not in KEYS or not _valid(msg.get("curve")): return false
		"contact_graph":
			if not _valid_contact(msg.get("contact")): return false
		"ez_curve_reset":
			if key not in ["all","graphs","contact"] and key not in PARAMS and key not in KEYS: return false
		"ez_curve_select": pass
		_: return false
	for id in labels:
		if id != target and target != "all": continue
		var next: Dictionary = overrides[id].duplicate(true)
		if cmd.ends_with("_iterations_set"):
			var param := cmd.trim_prefix("ez_").trim_suffix("_set")
			var flag := param.trim_suffix("_iterations") + "_enabled"
			var passes := int(msg.value)
			# Saved profiles carry the state separately. Loading a legacy count
			# must not implicitly turn on an authored disabled constraint.
			if not restoring or passes == 0:
				if (passes > 0) == extra_defaults[id][flag]: next.erase(flag)
				else: next[flag] = passes > 0
			if passes == 0 or passes == extra_defaults[id][param]: next.erase(param)
			else: next[param] = passes
		elif cmd in ["ez_use_rest_pos_set","ez_wind_scale_set","ez_ref_enabled_set","ez_standard_enabled_set","ez_stretch_enabled_set","ez_bend_enabled_set","ez_volume_enabled_set","ez_volume_set","ez_fixed_pct_set","ez_fixed_cm_set","ez_min_cm_set","ez_min_normal_set","ez_bend_angle_set","ez_virtual_collision_mode_set"]:
			var param := cmd.trim_prefix("ez_").trim_suffix("_set")
			if param == "fixed_pct": next.erase("fixed_cm")
			if param == "fixed_cm": next.erase("fixed_pct")
			if msg.value == extra_defaults[id][param]: next.erase(param)
			else: next[param] = msg.value
		elif cmd in ["ez_standard_set","ez_stretch_set"]:
			var param := "standard" if cmd == "ez_standard_set" else "stretch"
			var defaults := standard_defaults if param == "standard" else stretch_defaults
			if is_equal_approx(msg.value,defaults[id]): next.erase(param)
			else: next[param] = float(msg.value)
		elif cmd == "ez_curve_set":
			next[key] = {"points":msg.curve.points.duplicate(true),"y_min":0,"y_max":1}
		elif cmd == "contact_graph":
			var contact: Dictionary = msg.contact
			var normalized := contact.duplicate(true)
			var default_radius := _contact_default_radius(lab,id)
			if normalized.radius.all(func(r): return is_equal_approx(r,default_radius)) and normalized.use.all(func(v): return v == 1): next.erase("contact")
			else: next.contact = normalized
		elif cmd == "ez_curve_reset":
			if key == "contact":
				next.erase("contact")
				next.erase("virtual_collision_mode")
				if next.has("colliders"):
					next.colliders.erase("cloth")
					next.colliders.erase("vcp")
					if not next.colliders.has("bone"): next.erase("colliders")
				if lab.role == "shogun": lab.actor.set_contact_ids(id,range(lab.actor.model.active_shapes.size()))
			elif key == "all":
				next.clear()
				if lab.role == "shogun": lab.actor.set_contact_ids(id,range(lab.actor.model.active_shapes.size()))
			elif key == "graphs":
				for graph in KEYS: next.erase(graph)
				for param in extra_defaults[id]: next.erase(param)
			else:
				next.erase(key)
				if key == "base":
					next.erase("ref_enabled")
					next.erase("use_rest_pos")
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
			if lab.role == "shogun" and id == "chest":
				lab.actor.chest_cloth.curves = next.duplicate(true)
				for patch in lab.actor.chest_cloth.patches: patch.solver.wind_scale = scale
			elif lab.role == "shogun":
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
			if not lab.actor.apply_graphs(id, runtime_curves(lab,id,next), selected): return false
		elif id == "chest":
			var enabled: bool = next.get("volume_enabled",extra_defaults.chest.volume_enabled)
			var mask: int = (lab.soft_mask | 4) if enabled else (lab.soft_mask & ~4)
			if mask != lab.soft_mask:
				if not lab._replace_chest(lab.chest_mode,mask,-1,runtime_curves(lab,id,next)): return false
			elif not lab.dynamics.apply_surface_graphs(runtime_curves(lab,id,next)): return false
			lab._apply_cloth_slomo()
		elif id in ["hair", "fringe"]:
			var hair = lab.actor.hair
			hair.ten.graph_curves_by_part[id] = runtime_curves(lab,id,next)
			if not hair.ten.configure_part(hair,id):
				hair.ten.graph_curves_by_part[id] = overrides[id]
				return false
		elif id == "tie":
			lab.tie.ten.graph_curves = runtime_curves(lab,id,next)
			lab.tie._ten_rows = -1
		overrides[id] = next
	part = target
	active = selected
	if lab.role == "shogun":
		lab.actor.armor.graph_active_part = part
		lab.actor.armor.graph_active = active
	_refresh()
	return true
