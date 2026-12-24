extends SceneTree

const Registry := preload("res://addons/playforge_material_studio/runtime/addon_registry.gd")
const StudioBridge := preload("res://addons/playforge_material_studio/runtime/studio_bridge.gd")


func _initialize() -> void:
	call_deferred("_run")


func _fail(msg: String) -> void:
	printerr("FAIL: " + msg)
	quit(1)


func _run() -> void:
	var avail := Registry.available_addons()
	var installed := Registry.installed_keys()
	var all_installed: bool = bool(avail.get("yebis", false)) and bool(avail.get("npr", false)) and bool(avail.get("fortlab", false)) and bool(avail.get("unreal", false))

	var root := Node3D.new()
	var bridge := StudioBridge.new()
	bridge.target = NodePath("..")
	root.add_child(bridge)

	# Synthetic shader verifying uniform filtering & next_pass propagation regardless of installed addons.
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
uniform int debug_view_mode = 0;
uniform vec3 pf_sun_direction = vec3(0.0, 1.0, 0.0);
uniform float pf_exposure = 1.0;
uniform float pf_wind = 0.0;
uniform float pf_time = 0.0;
void fragment() { ALBEDO = vec3(0.5); }
"""
	var synth := ShaderMaterial.new()
	synth.shader = sh
	var synth_pass := ShaderMaterial.new()
	synth_pass.shader = sh
	synth.next_pass = synth_pass
	var synth_mesh := MeshInstance3D.new()
	synth_mesh.mesh = BoxMesh.new()
	synth_mesh.material_override = synth
	root.add_child(synth_mesh)

	if not all_installed:
		if not installed.is_empty():
			# Partial installs are allowed, just verify soft-discovery matches registry.
			if bridge.detect_installed() != installed:
				_fail("detect_installed mismatch in partial mode")
				return
		else:
			if bridge.create_yebis_profile("cinematic") != null:
				_fail("Standalone bridge must return null for missing YEBIS")
				return
			if not bridge.setup_unreal_studio(root, Camera3D.new()).is_empty():
				_fail("Standalone bridge must return empty dict for missing Unreal studio")
				return
			if not bridge.setup_unreal_stage(root, Camera3D.new()).is_empty():
				_fail("Standalone bridge must return empty dict for missing Unreal stage")
				return
			if bridge.apply_unreal_stage({}, "arena") != "":
				_fail("Standalone bridge must return empty string for missing Unreal stage apply")
				return
			if bridge.create_unreal_turntable() != null:
				_fail("Standalone bridge must return null for missing Unreal turntable")
				return
		if bridge.scan_and_bind_target() < 2:
			_fail("Bridge must bind synthetic material and its next_pass")
			return
		bridge.view_mode = 2
		bridge.sun_direction = Vector3(1.0, 2.0, 2.0)
		bridge.exposure = 1.35
		bridge.wind = 0.5
		bridge.sync_environment(3.0)
		if int(synth.get_shader_parameter("debug_view_mode")) != 2 or int(synth_pass.get_shader_parameter("debug_view_mode")) != 2:
			_fail("debug_view_mode must propagate to synthetic material and next_pass")
			return
		if not synth.get_shader_parameter("pf_sun_direction").is_equal_approx(Vector3(1.0, 2.0, 2.0).normalized()):
			_fail("pf_sun_direction must be normalized")
			return
		if not is_equal_approx(float(synth.get_shader_parameter("pf_wind")), 0.5):
			_fail("pf_wind mismatch")
			return
		if not is_equal_approx(float(synth.get_shader_parameter("pf_time")), 3.0):
			_fail("pf_time mismatch")
			return
		root.free()
		print("STUDIO_BRIDGE_OK mode=standalone installed=%d" % installed.size())
		quit(0)
		return

	# Full suite mode: all 4 core addons are present.
	var yebis_prof := bridge.create_yebis_profile("cinematic")
	if yebis_prof == null:
		_fail("Full mode must dynamically load YebisProfile")
		return

	var npr_script := Registry.load_script("npr", "materials.gd")
	var lab_script := Registry.load_script("fortlab", "library.gd")
	var unreal_lib_script := Registry.load_script("unreal", "runtime/material_library.gd")
	if npr_script == null or lab_script == null or unreal_lib_script == null:
		_fail("Full mode must dynamically load NPR, FortLab, and Unreal scripts")
		return

	var npr_inst = npr_script.new()
	var npr_mat: ShaderMaterial = npr_inst.make(0, Color.WHITE, 0.45, 0.0, false)
	var npr_mesh := MeshInstance3D.new()
	npr_mesh.mesh = SphereMesh.new()
	npr_mesh.material_override = npr_mat
	root.add_child(npr_mesh)

	var lab_mat: ShaderMaterial = lab_script.call("create", "MF_ClothSimWPO_v2", 0.5)
	var lab_mesh := MeshInstance3D.new()
	lab_mesh.mesh = PlaneMesh.new()
	lab_mesh.material_override = lab_mat
	root.add_child(lab_mesh)

	var cam := Camera3D.new()
	root.add_child(cam)
	var stage_rig := bridge.setup_unreal_stage(root, cam, false, "arena")
	if stage_rig.is_empty() or stage_rig.get("current_bg") != "arena":
		_fail("Full mode must dynamically setup UnrealStageBackground with arena preset")
		return
	if bridge.apply_unreal_stage(stage_rig, "ue4_studio") != "ue4_studio":
		_fail("Full mode must switch UnrealStageBackground to ue4_studio")
		return
	var turntable := bridge.create_unreal_turntable(cam)
	if turntable == null:
		_fail("Full mode must dynamically instantiate UnrealStageTurntable")
		return
	root.add_child(turntable)

	var unreal_lib = unreal_lib_script.new()
	var unreal_mat := ShaderMaterial.new()
	unreal_mat.shader = load("res://addons/playforge_material_unreal/shaders/skin.gdshader") as Shader
	var unreal_mesh := MeshInstance3D.new()
	unreal_mesh.mesh = SphereMesh.new()
	unreal_mesh.material_override = unreal_mat
	root.add_child(unreal_mesh)

	var bound := bridge.scan_and_bind_target()
	if bound < 5:
		_fail("Expected at least 5 bound materials (synth+pass, npr, fortlab, unreal), got %d" % bound)
		return
	var target_sun := Vector3(0.3, 0.9, 0.4)
	bridge.sun_direction = target_sun
	bridge.exposure = 0.8
	bridge.wind = 0.5
	bridge.view_mode = 1
	bridge.sync_environment(2.0)

	if int(unreal_mat.get_shader_parameter("debug_view_mode")) != 1:
		_fail("Unreal skin shader must receive debug_view_mode=1")
		return
	if not npr_mat.get_shader_parameter("sun_direction").is_equal_approx(target_sun.normalized()):
		_fail("NPR shader must receive normalized sun_direction")
		return
	if not is_equal_approx(float(lab_mat.get_shader_parameter("ml_wind_amp")), 0.12):
		_fail("FortLab cloth shader must receive ml_wind_amp=0.12")
		return
	if unreal_lib == null:
		_fail("UnrealMaterialLibrary instantiation failed")
		return

	root.free()
	print("STUDIO_BRIDGE_OK mode=full bound=%d installed=%d" % [bound, installed.size()])
	quit(0)
