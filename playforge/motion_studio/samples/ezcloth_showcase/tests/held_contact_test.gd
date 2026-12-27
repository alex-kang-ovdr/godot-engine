extends SceneTree
func _initialize(): run.call_deferred()
func run():
	var lab=preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	if lab.role!="tachy": lab.load_actor("tachy")
	lab.set_chest_mode("D")
	var g=lab.sim_graphs
	g.tune_bones(lab,{"enabled":false})
	for key in ["volume_enabled","bend_enabled","min_normal","stretch","standard","ref_enabled"]:
		g.change(lab,"ez_"+key+"_set",{"part":"chest","value":{"stretch":0.78,"standard":1.0,"ref_enabled":true}.get(key,false)})
	for key in ["base","reference_pose"]:
		var v=1.0 if key=="base" else 0.0
		var curve={"points":[{"x":0,"y":v},{"x":0.5,"y":v},{"x":1,"y":v}]}
		g.change(lab,"ez_curve_set",{"part":"chest","graph":key,"activeGraph":key,"curve":curve})
	lab.toggle_arm_fold()
	var peaks := []
	for mode in [0,2]:
		g.change(lab,"ez_virtual_collision_mode_set",{"part":"chest","value":mode})
		lab.gizmo("speed",1.0)
		lab.elapsed=0
		var d=lab.dynamics
		var patch=d.patches[0]
		if patch.settings.virtualCollisionMode != ("centroid" if mode == 0 else "off") or patch.settings.travelCm[45] != 0:
			quit(1)
			return
		var held_peak := 0.0
		# Stop on the first fully folded frame, after the new wrist approach.
		const HOLD := 120
		for f in HOLD + 60:
			if f==HOLD:lab.gizmo("speed",0.0)
			lab._physics_process(1.0/60)
			if f < HOLD: continue
			var targets=d.bone_solver.surface_targets()
			var peak=0.0
			for i in targets.size():
				var dx=targets[i].distance_to(patch.points[i])
				if dx>peak:
					peak=dx
			held_peak=maxf(held_peak,peak)
		peaks.append(held_peak)
	print("Held pose peak mm, centroid and particles ",peaks[0]*1000," ",peaks[1]*1000)
	if peaks[1]<0.01 or peaks[0]>peaks[1]+0.001:
		push_error("Virtual contacts overproject the held pose")
		quit(1)
		return
	quit()
