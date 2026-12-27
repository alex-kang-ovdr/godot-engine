extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	for role in ["eve", "tachy"]:
		lab.load_actor(role)
		lab.framing(false)
		lab.idle.set_clip(lab.idle.WALK)
		lab.walk_secondary_enabled = true
		lab.elapsed = 0.0
		var saw_native_response := false
		for _frame in 216:
			lab.pose(1.0 / 60.0)
			var landing = lab.landing
			for value in [landing.forward, landing.lateral, landing.offsets]:
				assert(value.is_finite())
				if value != Vector4.ZERO: saw_native_response = true
			assert(lab.suit._material.get_shader_parameter("landing_forward") == landing.forward)
			assert(lab.suit._material.get_shader_parameter("landing_lateral") == landing.lateral)
			assert(lab.suit._material.get_shader_parameter("landing_offsets") == landing.offsets)
		assert(saw_native_response, "walk contacts did not produce an EzCloth response for " + role)
		var cfg := {"parts": 3,
			"hip": {"values": lab.landing.DEFAULTS.duplicate(), "offset": [2,-3,4], "range": 1.25},
			"thigh": {"values": lab.landing.DEFAULTS.duplicate(), "offset": [-1,0,1], "range": 0.75}}
		assert(lab.landing.apply_profile(cfg))
		assert(lab.landing.parts == 3)
		assert(lab.landing.parameters(0) == lab.landing.DEFAULTS)
		lab.walk_secondary_enabled = false
		assert(lab.landing.forward == Vector4.ZERO)
		assert(lab.landing.lateral == Vector4.ZERO)
		assert(lab.landing.offsets == Vector4.ZERO)
		print("PASS native EzCloth landing response: ", role)
	lab.free()
	quit()
