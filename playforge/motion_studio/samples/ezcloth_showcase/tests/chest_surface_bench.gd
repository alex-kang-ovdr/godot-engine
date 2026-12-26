extends SceneTree
## Fixed 60 Hz workload. Each sample includes two solver steps and the final
## surface upload when enabled. GPU draw time and animation sampling are excluded.
const Scene = preload("res://demo/cutting_lab.tscn")
const Idle = preload("res://scripts/cutting_idle.gd")
const CASES := ["C3","D3","C7","D7"]
const DT := 1.0 / 60
const FRAMES := 300

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.hud.hide()
	print("CPU ",OS.get_processor_name())
	for role in ["eve","tachy"]:
		lab.load_actor(role)
		var samples := {}
		var peak := {}
		if lab.suit.mapped_vertices <= 0:
			push_error("No surface bindings")
			quit(1)
			return
		print("BIND ",role," vertices=",lab.suit.mapped_vertices," us=",lab.suit.mapping_bind_us)
		for key in CASES:
			samples[key] = []
			peak[key] = 0.0
		var probes := {}
		lab.idle.set_clip(Idle.ARM_FOLD)
		lab.elapsed = 0.0
		for key in CASES:
			var mask := int(key[1])
			if not lab._replace_chest(key[0],mask,0) or lab.dynamics.soft_stats().mask != mask:
				push_error("Mode setup failed " + key)
				quit(1)
				return
			probes[key] = lab.dynamics
			lab.dynamics.restore()
		# Sample each pose once. Rotate first position and restore both joints
		# after each probe, so none inherits the previous probe's deformation.
		for frame in 4*FRAMES+60:
			var cost := [0,0,0,0]
			for step in 2:
				lab.idle.sample((2*frame+step+1)*DT*0.5)
				for order in 4:
					var slot := (frame+step+order)%4
					var key: String = CASES[slot]
					var d = probes[key]
					if not d.step(false):
						push_error("Solver failed " + key)
						quit(1)
						return
					cost[slot] += d.last_step_us
					if d.direct_surface and step == 1:
						var begin := Time.get_ticks_usec()
						d.update_render_surface(lab.suit)
						cost[slot] += Time.get_ticks_usec()-begin
					d.restore()
			if frame < 60: continue
			for slot in 4:
				var key: String = CASES[slot]
				samples[key].append(cost[slot])
				if key[0] == "D" and frame%10 == 0:
					for delta in probes[key].render_deltas:
						if not delta.is_finite():
							push_error("Nonfinite displacement")
							quit(1)
							return
						peak[key] = maxf(peak[key],delta.length()*1000.0)
		for key in CASES:
			var times: Array = samples[key]
			times.sort()
			print("RESULT %s %s n=%d mean_us=%.2f p95_us=%d peak_local_mm=%.2f" % [role,key,times.size(),float(times.reduce(func(x,y):return x+y))/times.size(),times[ceili(times.size()*0.95)-1],peak[key]])
			if key[0]=="D" and peak[key]<0.001:
				push_error("Missing local motion")
				quit(1)
				return
		for lod in [1,2,0]:
			if not lab._replace_chest("D",7,lod) or lab.suit._material.get_shader_parameter("surface_lod") != lod:
				quit(1)
				return
			lab._step_chest(DT,true)
			if not check_links(lab,lod):
				push_error("Invalid render triangle or displacement at LOD " + str(lod))
				quit(1)
				return
			if lab.dynamics.render_deltas.size() != 112 or lab.dynamics.surface_delta[0] != Vector3.ZERO:
				quit(1)
				return
		print("PASS ",role," direct surface LOD")
	lab.free()
	quit()

# Decode the actual exported custom attribute exactly like the vertex shader.
func check_links(lab, lod: int) -> bool:
	var mesh: ArrayMesh = lab.suit._body.mesh
	var mapped := 0
	var moved := false
	var d = lab.dynamics
	var stride: int = d.columns
	var half_count: int = d.rest.size()
	for surface in mesh.get_surface_count():
		var mat = mesh.surface_get_material(surface)
		if mat != lab.suit._material and mat != lab.suit.lace: continue
		var arrays := mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var links: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM1]
		var motion: PackedVector3Array = mat.get_shader_parameter("surface_motion")
		if motion.size() != 112 or links.size() != vertices.size()*4: return false
		for i in vertices.size():
			var gain := links[i*4+3]
			if gain == 0: continue
			mapped += 1
			var code := int(links[i*4+lod])
			var k := code >> 17
			var first := half_count if vertices[i].x < 0 else 0
			if k < first or k+stride+1 >= first+half_count or (k-first)%stride==stride-1: return false
			var step := 1
			if code & 65536:
				k += stride+1
				step = -1
			var u := float((code>>8)&255)/255.0
			var v := float(code&255)/255.0
			var diff := gain*(motion[k]*(1.0-u-v)+motion[k+step]*u+motion[k+step*stride]*v)
			if not diff.is_finite() or u+v > 1.00001: return false
			if diff.length() > 0.00001: moved = true
	return moved and mapped == lab.suit.mapped_vertices
