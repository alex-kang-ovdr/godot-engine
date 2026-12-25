extends RefCounted

const WetLoad = preload("res://scripts/wet_load.gd")
## One native TEN ribbon per strand so that wet mass and wind are local.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const Profile = preload("res://scripts/paragon_ten.gd")
const STEP := 1.0/60.0
var ribbons: Array[Dictionary] = []
var quad_count := -1
var elapsed := 0.0
var ticks := 0
var _empty := PackedVector4Array()

func configure(h) -> bool:
	var rows := PackedInt32Array()
	rows.resize(h.strands.size())
	rows.fill(1)
	for q in h.sim_quads:
		rows[h.p_strand_id[q.a]] += 1
	var next: Array[Dictionary] = []
	for sid in rows.size():
		if rows[sid] < 2: continue
		var strand: Dictionary = h.strands[sid]
		var ids := PackedInt32Array()
		var pose := PackedVector3Array()
		var m := Profile.new()
		m.cloak_section = {"name":"hair"}
		m.default_settings = {"enableStandard":true,"enableStretch":true,"enableBend":true}
		m._ten_defaults()
		for r in rows[sid]:
			for id in [strand.left_ids[r],strand.right_ids[r]]:
				ids.append(id)
				pose.append(h.p_pos[id])
				m.sim_rest.append(h.p_rest[id])
				m.sim_depth_t.append(float(r)/(rows[sid]-1))
				m.sim_alpha.append(1.0 if h.p_inv_mass[id] > 0 else 0.0)
				m.sim_travel_cm.append(h.p_max_dist[id]*100.0)
		m.sim_indices = Cloth.grid_indices(2,rows[sid])
		var cfg := m.sim_settings
		cfg.standardStiffness = h.params.stiffness
		cfg.stretchStiffness = h.params.stretch_stiffness
		cfg.bendStiffness = h.params.bend_stiffness
		cfg.allowedStretch = 0.08
		cfg.damping = 1.0-pow(1.0-clampf(h.params.damping,0.004,0.7),60.0)
		# The shared hair pass handles face clearance, local range and moving limbs.
		cfg.enableLocalRange = false
		cfg.sourceMotion = true
		cfg.travelCm = m.sim_travel_cm
		cfg.constraintProfile = m._profile()
		cfg.constraintProfile.transferMotion = false
		cfg.distanceMask = cfg.constraintProfile.distanceMask
		var cloth := Cloth.new()
		if not cloth.configure(m.sim_rest,m.sim_indices,m.sim_alpha,cfg): return false
		var seed: PackedVector3Array = cloth.solver.advance(pose,_empty,Transform3D.IDENTITY,Vector3.ZERO,STEP,true)
		if seed.size() != ids.size(): return false
		var region: Vector2 = [WetLoad.BANG,WetLoad.SIDE,WetLoad.TAIL,WetLoad.LONG][strand.zone]
		next.append({"region":region,"wet":0.0,"scale":Vector2.ONE,"sid":sid,"ids":ids,"cloth":cloth,"rest":m.sim_rest,"zone":strand.zone})
	ribbons = next
	quad_count = h.sim_quads.size()
	elapsed = 0.0
	return true

func advance(h,dt:float,base:Vector3,gravity:Vector3,wind:Vector3) -> bool:
	if quad_count != h.sim_quads.size() and not configure(h): return false
	elapsed += minf(dt,0.1)
	while elapsed + 1e-8 >= STEP:
		elapsed -= STEP
		ticks += 1
		for ribbon in ribbons:
			var ids: PackedInt32Array = ribbon.ids
			var cloth: RefCounted = ribbon.cloth
			var wet: float = 0.0 if h.strand_wetness.is_empty() else h.strand_wetness[ribbon.sid]
			var long_hair: bool = ribbon.zone == h.Zone.PONYTAIL or ribbon.zone == h.Zone.TACHY_HAIR
			var gain := 1.0 if long_hair else 0.35
			var tip := ids[-1]
			var restore: Vector3 = (h.p_rest[tip]-cloth.points[-1]) * (h.params.local_range_stiffness * 90.0)
			if wet != ribbon.wet:
				var next := WetLoad.scales(ribbon.region,wet)
				if not WetLoad.apply_scales(cloth.solver,next.x,wet*WetLoad.SHRINK): return false
				ribbon.scale = next
				ribbon.wet = wet
			var scale: Vector2 = ribbon.scale
			# Dry hair is partly supported by its styled rest pose. Absorbed water
			# loads the dry springs while the support force stays at its dry value.
			var support := gravity * (1.0-(0.10 if long_hair else 0.03)*float(h.params.gravity_scale))
			var force := base + gravity + (wind*(gain*scale.y)+restore-support)/scale.x
			var pts: PackedVector3Array = cloth.solver.advance(ribbon.rest,_empty,Transform3D.IDENTITY,force,STEP,false)
			if pts.size() != ids.size(): return false
			cloth.points = pts
			for j in ids.size():
				var id := ids[j]
				h.p_pos[id] = pts[j]
	return true
