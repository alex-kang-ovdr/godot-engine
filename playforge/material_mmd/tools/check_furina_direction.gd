extends SceneTree
## Godot --headless --path . --script res://tools/check_furina_direction.gd -- tuned.json output_dir [slug]
const Solver := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
const DT := 1.0 / 60.0
const SAMPLES := [48, 180]
var failed := false

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var slug := args[2] if args.size() > 2 else "furina"
	if args.size() < 2:
		quit(2)
		return
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))[slug]["MMD Fit"]
	var folder := OS.get_environment("MMD_ASSETS_ROOT")
	if folder.is_empty():
		folder = "D:/Github/output/godot-material-mmd"
	var path := folder.path_join("assets/%s/%s_ezcloth" % [slug,slug])
	var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path + ".json"))
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path + ".glb", state) != OK:
		quit(1)
		return
	var model := doc.generate_scene(state) as Node3D
	root.add_child(model)
	var sim := Solver.new()
	root.add_child(sim)
	if not sim.setup(model, spec):
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(args[1])
	var file := FileAccess.open(args[1].path_join("alignment.csv"), FileAccess.WRITE)
	file.store_line("yaw,seconds,part,chain,downwind_mm,side_mm,delta_angle_deg,axis_angle_deg,axis_3d_deg,aligned_segments,segments")
	var levels := FileAccess.open(args[1].path_join("skirt_levels.csv"), FileAccess.WRITE)
	levels.store_line("yaw,seconds,chain,level,downwind_mm,angle_deg")
	var controls := {}
	var expected := 0
	for part in sim._parts.values():
		expected += part.chains.size()
	var count := 0
	var aligned_axes := {}
	var contact_samples := 0
	for az in [null, 0, 90, 180, -90]:
		cfg.motionMode = "static"
		cfg.wind = {"strength":0.0, "gust":0.0, "azimuth_deg":0.0, "elevation_deg":0.0}
		sim.apply_config(cfg)
		if OS.get_environment("MMD_NO_BODY") == "1":
			sim._collider_defs.clear()
		sim.reset_sim()
		for i in 120:
			sim.step(DT)
		var angle := deg_to_rad(float(az) if az != null else 0.0)
		var wind := Vector3(sin(angle),0,cos(angle))
		if az != null:
			sim.apply_config({"wind":{"strength":3.0,"azimuth_deg":az}})
		for frame in range(1,181):
			sim.step(DT)
			if az != null and frame % 12 == 0 and spec.parts.get("skirt", {}).get("wrapThighs", false) and OS.get_environment("MMD_NO_BODY") != "1":
				var skirt: Dictionary = sim._parts.skirt
				var tri: PackedInt32Array = skirt.indices
				var ps: PackedVector3Array = skirt.pos
				for c in sim._live_colliders:
					if not str(c.id).ends_with("_thigh"):
						continue
					var axis: Vector3 = c.p1-c.p0
					var peak := 0.0
					var count_in := 0
					for j in range(0,tri.size(),3):
						var a := ps[tri[j]]
						var b := ps[tri[j+1]]
						var d := ps[tri[j+2]]
						for x in 5:
							for y in 5-x:
								var pt := a+(b-a)*x/4.0+(d-a)*y/4.0
								var h := clampf((pt-c.p0).dot(axis)/axis.length_squared(),0,1)
								var depth := lerpf(c.r0,c.r1,h)-pt.distance_to(c.p0+axis*h)
								if depth>0.001:
									count_in+=1
								peak=maxf(peak,depth)
					contact_samples += 1
					if count_in > 0 or tri.is_empty():
						push_error("Skirt panel penetration %.3f mm at yaw %d, frame %d" % [peak * 1000, az, frame])
						failed = true
					print("CELL,%d,%d,%s,%d,%.3f" % [az,frame,c.id,count_in,peak*1000])
			if not SAMPLES.has(frame):
				continue
			for pid in sim._parts:
				for chain in sim._parts[pid].chains:
					var points := PackedVector3Array()
					var sk: Skeleton3D = sim._skeleton
					for bone in chain.bones:
						points.append(sk.to_global(sk.get_bone_global_pose(bone.bi).origin))
					var last: Dictionary = chain.bones[-1]
					var end: Array = spec.parts[pid].centerlines[chain.cid][-1]
					var rest_tip := sk.to_local(model.to_global(Vector3(end[0],end[1],end[2])))
					var tip := sk.to_global(sk.get_bone_global_pose(last.bi) * ((last.rest_g as Transform3D).affine_inverse() * rest_tip))
					points.append(tip)
					var key := "%d/%s" % [frame,chain.name]
					if pid == "skirt":
						for j in points.size():
							var label := "%s/%d" % [key, j]
							if az == null:
								controls[label] = points[j]
								continue
							var offset: Vector3 = points[j] - controls[label]
							if j >= 2 and frame == 180:
								var before: Vector3 = points[j-1] - controls["%s/%d" % [key,j-1]]
								if offset.dot(wind) <= before.dot(wind):
									push_error("Non-increasing skirt displacement %s level %d yaw %s" % [key,j,az])
									failed = true
							var segment := points[j] - points[maxi(0, j - 1)]
							segment.y = 0.0
							var angle_deg := rad_to_deg(segment.angle_to(wind)) if segment.length() > 0.001 else -1.0
							levels.store_line("%d,%.1f,%s,%d,%.3f,%.2f" % [az,frame*DT,chain.name,j,offset.dot(wind)*1000.0,angle_deg])
					if az == null:
						controls[key] = tip
						continue
					var delta: Vector3 = tip - controls[key]
					var axis := tip - points[0]
					var spatial := rad_to_deg(axis.angle_to(wind))
					axis.y = 0.0
					delta.y = 0.0
					var along := delta.dot(wind)*1000.0
					var lateral := delta.cross(wind).length()*1000.0
					var aligned := 0
					for i in chain.bones.size():
						var v := points[i+1] - points[i]
						v.y = 0.0
						if v.length() > 0.001 and v.angle_to(wind) <= PI/4:
							aligned += 1
					if along <= 1.0 or not delta.is_finite() or not axis.is_finite():
						failed = true
					var da := rad_to_deg(delta.angle_to(wind)) if delta.length() > 0.001 else -1.0
					var aa := rad_to_deg(axis.angle_to(wind)) if axis.length() > 0.001 else -1.0
					if frame == 180 and aa >= 0 and aa <= 45:
						aligned_axes[az] = int(aligned_axes.get(az, 0)) + 1
					file.store_line("%d,%.1f,%s,%s,%.3f,%.3f,%.2f,%.2f,%.2f,%d,%d" % [az,frame*DT,pid,chain.name,along,lateral,da,aa,spatial,aligned,chain.bones.size()])
					count += 1
	if spec.parts.get("skirt", {}).get("wrapThighs", false) and OS.get_environment("MMD_NO_BODY") != "1" and contact_samples != 120:
		push_error("Expected 4 wind directions x 15 samples x 2 thighs")
		failed = true
	for yaw in [0,90,180,-90]:
		if int(aligned_axes.get(yaw, 0)) < ceili(expected * 0.93):
			failed = true
	print("Aligned axes at 3s ", aligned_axes)
	levels.close()
	file.close()
	print("DIRECTION_DONE rows=", count, " failed=", failed)
	sim.free()
	model.free()
	quit(1 if failed or expected == 0 or count != expected * 8 else 0)


