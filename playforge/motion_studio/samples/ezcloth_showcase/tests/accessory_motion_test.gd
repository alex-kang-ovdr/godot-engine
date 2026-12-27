extends SceneTree
const DT := 1.0/60.0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	var failed := false
	for role in ["tachy","eve"]:
		lab.load_actor(role)
		lab.set_wind([0,0,0,0,1])
		var h = lab.actor.hair
		if role == "tachy":
			assert(h.strands.size() == 10)
			for st in h.strands:
				assert(not st.bones.has(h.head_bone))
				assert(h.rig.get_bone_name(st.bones[0]) == st.name + "00")
				assert(h.rig.get_bone_parent(st.bones[0]) == h.head_bone)
				for k in range(1, st.bones.size()):
					assert(h.rig.get_bone_parent(st.bones[k]) == st.bones[k-1])
				var a: Vector3 = h.rig.get_bone_global_rest(st.bones[0]).origin
				var b: Vector3 = h.rig.get_bone_global_rest(st.bones[1]).origin
				assert((a-b).distance_to(Vector3.UP*0.05) < 0.00001)
				var top: Vector3 = (h.p_rest[st.left_ids[0]] + h.p_rest[st.right_ids[0]])*0.5
				assert(top.distance_to(st.rest_locals[0].origin) < 0.00001)
				assert(st.rows == 6 and st.bone_u[0] == 0)
				for rail in [st.left_ids,st.right_ids]:
					assert(h.p_inv_mass[rail[0]] == 0.0 and h.p_inv_mass[rail[1]] > 0.0)
			print("PASS 10 Tachy hair-only roots +50mm")
		var baseline := []
		for mode in ["still","turn","walk"]:
			lab.set_turn(0)
			lab.elapsed = 0.0
			lab.idle.set_clip(lab.idle.WALK)
			lab.pose(0.0)
			h.reset_state()
			lab.tie.reset()
			var peaks := {}
			var tie_mm := 0.0
			var chest_mm := 0.0
			for i in 140:
				if mode=="turn": lab.set_turn(clampf(i-59,0,60))
				if mode != "walk" or i<60: lab.elapsed = -DT
				lab.pose(DT)
				lab.tie.advance(DT)
				var data := PackedVector3Array()
				for r in h.ten.ribbons:
					data.append_array(r.cloth.points)
				for offset in lab.dynamics.offsets: data.append(offset)
				if lab.tie.available: data.append(lab.tie.ten.points[37])
				if mode=="still":
					baseline.append(data)
					continue
				var start := 0
				for r in h.ten.ribbons:
					var zone: int = r.zone
					for j in r.ids.size():
						var p := data[start+j]
						if not p.is_finite(): failed = true
						if i>=60 and h.p_inv_mass[r.ids[j]]>0.0:
							peaks[zone] = maxf(peaks.get(zone,0.0),1000*p.distance_to(baseline[i][start+j]))
					start += r.ids.size()
				if i>=60:
					for j in 2: chest_mm = maxf(chest_mm,1000*data[start+j].distance_to(baseline[i][start+j]))
				if lab.tie.available and i>=60: tie_mm = maxf(tie_mm,1000*data[-1].distance_to(baseline[i][-1]))
			if mode=="still": continue
			print("MOTION ",role," ",mode," hair_zone_mm=",peaks," tie_mm=",tie_mm," chest_mm=",chest_mm)
			if chest_mm < 0.01 or peaks.is_empty() or (lab.tie.available and tie_mm<0.1): failed=true
			for peak in peaks.values():
				if peak < (10.0 if mode == "turn" else 0.1) or peak > 600: failed=true
	quit(int(failed))
