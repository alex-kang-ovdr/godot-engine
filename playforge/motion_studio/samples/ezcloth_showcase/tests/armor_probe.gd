extends SceneTree
func _initialize(): run.call_deferred()
func run():
	var args=OS.get_cmdline_user_args()
	if not ProjectSettings.load_resource_pack(args[0],false): quit(1);return
	var lab=load("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("shogun")
	var actor=lab.actor
	var armor=actor.armor
	var panels=[]
	for p in armor.panels:
		if not p.panel_id.begins_with("loincloth"):continue
		panels.append(p)
	if panels.size() != 2: quit(1);return
	for clip in [0,1,2,3]:
		actor.set_clip(clip%3)
		var history=[[],[]]
		var values=[[],[]]
		for frame in 240:
			if not actor.step_sim(0.0 if clip==3 else 1.0/60.0,Vector3.ZERO,false):quit(1);return
			for j in panels.size():
				var p=panels[j]
				var xf=actor.model.skin_xforms[p.parent].affine_inverse()
				var tip=xf*(armor.skin[p.ids[-1]]*p.tip)
				var h=history[j]
				h.append(tip)
				if frame>=60:
					values[j].append((tip-2*h[-2]+h[-3]).length()*1000)
		for j in panels.size():
			var v=values[j]
			var worst=v.find(v.max())+60
			v.sort()
			print("CHECK ",clip," ",panels[j].panel_id," mean=",snappedf(v.reduce(func(a,b):return a+b,0.0)/v.size(),0.001)," p95=",snappedf(v[170],0.001)," peak=",snappedf(v[-1],0.001)," frame=",worst," tip=",history[j][-1])
			if not is_finite(v[170]) or v[170] > [[2,5],[85,45],[25,55],[0.05,0.5]][clip][j]:
				quit(1);return
	print("PASS armor jitter")
	quit()
