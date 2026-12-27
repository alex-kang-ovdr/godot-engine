extends SceneTree
const Rig = preload("res://demo/chest38_rig.gd")
const Solver = preload("res://demo/chest38_solver.gd")
const DT := 1.0/120
const N := 720
var rig := Rig.new()
var walls: Array[Vector2i] = []
var results := []
var failure := false

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failure = true

func run() -> void:
	root.add_child(rig)
	if not rig.build():
		push_error("Invalid chest38 mesh or rig")
		quit(1)
		return
	check(rig.mapping==2 and rig.direct.visible and not rig.panel.visible,"default GPU surface")
	if rig.quads.size()!=152:
		push_error("Quad map missing")
		quit(1)
		return
	for i in Rig.COUNT:
		for j in 4:
			check(Rig.left(i)==Rig.left(rig.quads[4*i+j]),"side mismatch")
		check(rig.sample(rig.tips,true)[i].distance_to(rig.tips[i])<0.000001,"quad bind mismatch")
	var rim := {}
	for t in range(0,rig.triangles.size(),3):
		for j in 3:
			var edge := Vector2i(rig.triangles[t+j],rig.triangles[t+(j+1)%3])
			if not rim.erase(Vector2i(edge.y,edge.x)): rim[edge] = true
	walls.assign(rim.keys())
	print("RIG bones=",rig.get_bone_count()," particles=",rig.tips.size()," triangles=",rig.triangles.size()/3," edges=",rig.edges.size())
	var scan := PackedScene.new()
	check(scan.pack(rig)==OK and ResourceSaver.save(scan,"res://local/eve_chest38.scn")==OK,"model save")
	var loaded := (load("res://local/eve_chest38.scn") as PackedScene).instantiate() as Skeleton3D
	check(loaded.get_bone_count()==38 and loaded.get_child(0).skin.get_bind_count()==38,"standalone asset")
	loaded.free()
	var zero := Solver.new()
	check(zero.setup(rig.roots,rig.tips,rig.triangles,4,0.0,0.04) and zero.counts.stretch==0 and zero.counts.volume==2,"zero stretch stiffness")
	for mode in [0,3,1,2,Solver.STRETCH_MODE]:
		for mapping in 3: bench(mode,mapping)
	var path := OS.get_cmdline_user_args()
	if not path.is_empty():
		var file := FileAccess.open(path[0],FileAccess.WRITE)
		file.store_string(JSON.stringify(results,"  "))
	print("CHEST38 ", "FAIL" if failure else "PASS")
	quit(1 if failure else 0)

# Close each disk against a 40 mm back layer derived from that frame's
# bone targets, exactly as SoftVolume does. Measure AFTER solving, for all modes.
func volume(p: PackedVector3Array, drive: PackedVector3Array) -> Vector2:
	var back := PackedVector3Array()
	back.resize(Rig.PARTICLES)
	var ids := rig.triangles
	for j in range(0,ids.size(),3):
		var a := ids[j]
		var b := ids[j+1]
		var c := ids[j+2]
		var n := (drive[b]-drive[a]).cross(drive[c]-drive[a])
		back[a] += n
		back[b] += n
		back[c] += n
	for i in back.size(): back[i] = drive[i]-back[i].normalized()*0.04
	var v := Vector2.ZERO
	for j in range(0,ids.size(),3):
		var a := ids[j]
		var b := ids[j+1]
		var c := ids[j+2]
		v[0 if Rig.left(a) else 1] += p[a].dot(p[b].cross(p[c]))+back[a].dot(back[c].cross(back[b]))
	for e in walls:
		var a := e.x
		var b := e.y
		v[0 if Rig.left(a) else 1] += p[b].dot(p[a].cross(back[a]))+p[b].dot(back[a].cross(back[b]))
	return v / 6.0

func bench(mode: int, mapping_id: int) -> void:
	var quad := mapping_id==1
	rig.set_mapping(mapping_id)
	check(rig.direct.skin==null and rig.direct.visible==(mapping_id==2) and rig.panel.visible!=(mapping_id==2),"output route")
	var solver := Solver.new()
	if not solver.setup(rig.roots,rig.tips,rig.triangles,mode):
		check(false,"configure mode %d" % mode)
		return
	check(solver.counts.bones==2 and solver.counts.moving_particles==38 and solver.counts.pins==40,"driver topology")
	check(not solver.push(1,Vector3.UP) and solver.push(19,Vector3.ZERO),"center-only forces")
	check((solver.counts.stretch>0)==(mode==Solver.STRETCH_MODE),"stretch toggle")
	print("MODE ",mode," ",solver.counts)
	var baseline := volume(rig.tips,rig.tips)
	check(baseline.x>0 and baseline.y>0,"invalid volumes")
	var times := PackedInt32Array()
	var bone := 0
	var cloth := 0
	var mapping := 0
	var max_pin := 0.0
	var peak := 0.0
	var strain := 0.0
	var expansion := 0.0
	var compression := 0.0

	var axial := 0.0
	var error := 0.0
	var map_error := 0.0
	var max_ref := 0.0
	var center_error := 0.0
	var rim_error := 0.0
	var prev := PackedVector3Array()
	var prev2 := PackedVector3Array()
	var roughness := 0.0
	var samples := 0
	for i in range(-120,N):
		var frame := Rig.motion((i+120)*DT)
		var start := Time.get_ticks_usec()
		var p := solver.step(frame,DT,i==-120)
		var mapped := Time.get_ticks_usec()
		if p.size()!=78:
			check(false,"particle count")
			return
		var inv := frame.affine_inverse()
		var local := inv*p
		var mapped_tips := rig.apply_output(local)
		var end := Time.get_ticks_usec()
		if i<0: continue
		times.append(end-start)
		mapping += end-mapped
		bone += solver.bone_us
		cloth += solver.cloth_us
		for j in 78:
			if not local[j].is_finite():
				check(false,"non-finite")
				return
			var d := local[j].distance_to(rig.tips[j])

			if j>=38:
				max_pin = maxf(max_pin,d)
				continue
			var delta := mapped_tips[j].distance_to(local[j])
			if j%19==0: center_error = maxf(center_error,delta)
			if j%19>=7: rim_error = maxf(rim_error,delta)
			peak = maxf(peak,mapped_tips[j].distance_to(rig.tips[j]))
			if not prev2.is_empty():
				roughness += (mapped_tips[j]-2.0*prev[j]+prev2[j]).length_squared()
				samples += 1
			max_ref = maxf(max_ref,p[j].distance_to(solver.drivers[j]))
			if mapping_id==2:
				check(rig.deltas[j].is_equal_approx(local[j]-rig.tips[j]),"GPU delta")
				continue
			axial = maxf(axial,absf(rig.get_bone_pose_scale(j).y-1))
			var tip := rig.get_bone_pose(j) * (Vector3.UP * rig.lengths[j])
			map_error = maxf(map_error,tip.distance_to(mapped_tips[j]))
		prev2 = prev
		prev = mapped_tips
		for e in rig.edges:
			var length := rig.tips[e.x].distance_to(rig.tips[e.y])
			var change := local[e.x].distance_to(local[e.y])/length-1.0
			expansion = maxf(expansion,change)
			compression = maxf(compression,-change)
			strain = maxf(strain,absf(change))
		var delta := (volume(local,inv*solver.drivers)/baseline-Vector2.ONE).abs()
		error = maxf(error,maxf(delta.x,delta.y))
	times.sort()
	var neighbor := 0.0
	var far_side := 0.0
	var center := 0.0
	var drift := 0.0
	var settled := 0.0
	var turn := Transform3D(Basis(Vector3.UP,PI/2),Vector3(0.4,0.3,0.1))
	for i in 360:
		if i==60: check(solver.push(0,turn.basis*Vector3(0,-45,-30)),"force")
		var local := rig.sample(turn.affine_inverse()*solver.step(turn,DT,i==0),quad)
		for j in 38:
			var d := local[j].distance_to(rig.tips[j])
			if i<60: drift = maxf(drift,d)
			if i==359: settled = maxf(settled,d)
			if j==0: center = maxf(center,d)
			elif j<7: neighbor = maxf(neighbor,d)
			elif j>=19: far_side = maxf(far_side,d)

	if mode in [1,2,Solver.STRETCH_MODE]: check(max_ref<=0.00351,"reference pose travel")
	if mode in [2,Solver.STRETCH_MODE]: check(error<0.025,"post-solve volume drift above 2.5%")
	var report := {"mode":mode,"mapping":mapping_id,"output_bones":0 if mapping_id==2 else 38,"quad":quad,"center_error_mm":center_error*1000,"rim_error_mm":rim_error*1000,
		"rms_accel":sqrt(roughness/samples)/(DT*DT),"bone_us":bone/float(N),"cloth_us":cloth/float(N),"map_us":mapping/float(N),
		"median_us":times[N/2],"p95_us":times[int(N*0.95)],"motion_mm":peak*1000,"pin_mm":max_pin*1000,
		"extension_pct":expansion*100,"compression_pct":compression*100,"strain_pct":strain*100,"volume_pct":error*100,"axial_pct":axial*100,"reference_mm":max_ref*1000,
		"drift_mm":drift*1000,"center_mm":center*1000,"neighbor_mm":neighbor*1000,"opposite_mm":far_side*1000,
		"settled_mm":settled*1000,"map_error_mm":map_error*1000,"counts":solver.counts}
	results.append(report)
	print("RESULT ",JSON.stringify(report))
	check(max_pin<0.00001 and map_error<0.00001,"pin or bind drift")
	check(drift<0.00005 and far_side<0.00005 and settled<0.0001,"reset, coupling or settling")
	check(peak>0.0001,"no motion response")
	if mode==3:
		# Standard alone has no link to free bone targets, only to the torso rim.
		check(center<0.00005,"unexpected coupling without reference pose")
	elif not quad:
		check(center>0.0001 and (mode==0 or neighbor>0.00005),"no response")
