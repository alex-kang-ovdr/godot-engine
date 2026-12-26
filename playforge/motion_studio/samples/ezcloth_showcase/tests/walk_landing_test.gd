extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func response(lab, params: Array) -> Vector4:
	lab.landing.reset(lab.suit)
	lab.landing.configure(params)
	lab.elapsed = 0.0
	for i in 36:
		lab.pose(1.0/60)
		if lab.landing.offsets.y != 0:
			for j in 6: lab.pose(1.0/60)
			assert(lab.suit._material.get_shader_parameter("landing_forward") == lab.landing.forward)
			assert(lab.suit._material.get_shader_parameter("landing_lateral") == lab.landing.lateral)
			return lab.landing.offsets
	assert(false, "missing left landing")
	return Vector4.ZERO

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	for role in ["eve", "tachy"]:
		lab.load_actor(role)
		assert(not lab.walk_secondary_enabled)
		lab.framing(false)
		lab.idle.set_clip(lab.idle.WALK)
		lab.pose(1.0/60)
		assert(lab.landing.offsets == Vector4.ZERO)
		lab.elapsed = 0.0
		lab.walk_secondary_enabled = true
		assert(is_equal_approx(lab.height, 0.96))
		var hits: Array[int] = []
		var previous := Vector4.ZERO
		var low := Vector4.ZERO
		var high := Vector4.ZERO
		for frame in 216:
			lab.pose(1.0/60)
			var v: Vector4 = lab.landing.offsets
			if v != Vector4.ZERO: assert(v == lab.suit._material.get_shader_parameter("landing_offsets"))
			assert((v.x == 0 and v.y == 0) or (v.z == 0 and v.w == 0))
			for i in 2:
				var k := 2*i+1
				if v[k] != 0 and previous[k] == 0:
					hits.append(i)
					var bone: int = lab.actor.bones.LeftFoot if i == 0 else lab.actor.bones.RightFoot
					var h: float = lab.actor.rig.get_bone_global_pose(bone).origin.y
					assert(h <= lab.actor.ankle_height() + 0.014)
			low = low.min(v)
			high = high.max(v)
			previous = v
		print("RESULT ",role," contacts=",hits," low=",low," high=",high)
		assert(hits == [0,1,0,1,0,1])
		for i in 4:
			assert(low[i] < -0.009 and low[i] > -0.030 and high[i] > 0.0004)
		assert(previous != Vector4.ZERO)
		var base := response(lab, [1,1,1, 1,1,1, 1,1,1])
		assert(lab.landing.forward == base and lab.landing.lateral == base)
		var tuned := response(lab, [2,1,1, 1,2,1, 1,1,2])
		assert(lab.landing.forward.is_equal_approx(base * 2.0))
		assert(lab.landing.lateral.length() < base.length())
		assert(tuned.y * base.y < 0.0)
		assert(response(lab, [0,1,1, 1,1,1, 1,1,1]) == base)
		assert(lab.landing.forward == Vector4.ZERO and lab.landing.lateral == base)
		lab.landing.parts = 2
		var thigh := response(lab, lab.landing.DEFAULTS)
		assert(thigh.x == 0.0 and thigh.y != 0.0)
		assert(lab.landing.forward.x == 0.0 and lab.landing.lateral.x == 0.0)
		lab.landing.parts = 1
		lab.landing.reset(lab.suit)
		lab.elapsed = 0.0
		for frame in 34:
			lab.pose(1.0/60)
			assert(lab.landing.offsets.y == 0.0 and lab.landing.forward.y == 0.0 and lab.landing.lateral.y == 0.0)
		assert(lab.landing.offsets.x != 0.0)
		lab.landing.parts = 3
		lab.landing.configure(lab.landing.DEFAULTS)
		var cfg := {"parts":3,"hip":{"values":lab.landing.DEFAULTS.duplicate(),"offset":[2,-3,4],"range":1.25},
			"thigh":{"values":lab.landing.DEFAULTS.duplicate(),"offset":[-1,0,1],"range":0.75}}
		cfg.hip["values"][6] = 0.0
		for mask in [0,1,2,3]:
			cfg.parts = mask
			assert(lab.landing.apply_profile(JSON.parse_string(JSON.stringify(cfg))))
			assert(lab.landing.parts == mask)
		lab.landing.reset(lab.suit)
		lab.elapsed = 0.0
		var moved := false
		for frame in 36:
			lab.pose(1.0/60)
			assert(lab.landing.offsets.x == 0.0 and lab.landing.offsets.z == 0.0)
			moved = moved or lab.landing.offsets.y != 0.0
		assert(moved)
		check_regions(lab)
		assert(lab.landing.apply_profile({"enabled":true,"parts":3,"values":lab.landing.DEFAULTS}))
		print("RESULT ", role, " tuning passed")
		lab.walk_secondary_enabled = false
		assert(lab.suit._material.get_shader_parameter("landing_offsets") == Vector4.ZERO)
		lab.walk_secondary_enabled = true
		assert(is_equal_approx(lab.height, 0.96))
		lab.idle.set_clip(0)
		lab.pose()
		assert(is_equal_approx(lab.height, 1.355))
		lab.height = 1.08
		lab.idle.set_clip(lab.idle.WALK)
		lab.pose()
		assert(is_equal_approx(lab.height, 1.08))
		lab.idle.set_clip(0)
		lab.pose()
		for frame in 75: lab.pose(1.0/60)
		assert(lab.landing.offsets == Vector4.ZERO)
		lab.walk_secondary_enabled = false
	# Swap after the dirty flag has been consumed by the previous material.
	var shared := {"parts":3,"hip":{"values":lab.landing.DEFAULTS,"offset":[2,-3,4],"range":1.25},
		"thigh":{"values":lab.landing.DEFAULTS,"offset":[-1,0,1],"range":0.75}}
	assert(lab.landing.apply_profile(shared))
	lab.landing.bind_regions(lab.suit)
	for role in ["eve","tachy","eve"]:
		lab.load_actor(role)
		check_regions(lab)
	print("PASS shared hip and thigh regions across character changes")
	lab.free()
	quit()

func check_regions(lab) -> void:
	var hip: Vector4 = lab.suit._material.get_shader_parameter("landing_hip_region")
	var thigh: Vector4 = lab.suit._material.get_shader_parameter("landing_thigh_region")
	print("RESULT spheres ",hip," ",thigh)
	assert(Vector2(hip.x,hip.y).distance_to(Vector2(0.114,0.955)) < 0.005)
	assert(Vector2(thigh.x,thigh.y).distance_to(Vector2(0.094,0.812)) < 0.005)
	assert(hip.z < 0.0 and thigh.z < 0.0)
	assert(is_equal_approx(hip.w,0.1875) and is_equal_approx(thigh.w,0.15))
