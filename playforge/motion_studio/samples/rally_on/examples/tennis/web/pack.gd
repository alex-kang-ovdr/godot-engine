extends SceneTree

func _initialize():
	var out := "res://test-results/RallyOn-Web/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
	var pack := PCKPacker.new()
	var project := ConfigFile.new()
	project.set_value("application","config/name","랠리온 | Rally On")
	project.set_value("application","run/main_scene","res://examples/tennis/web/web.tscn")
	project.set_value("display","window/size/viewport_width",1440)
	project.set_value("display","window/size/viewport_height",900)
	project.set_value("display","window/stretch/mode","canvas_items")
	project.set_value("rendering","renderer/rendering_method","gl_compatibility")
	project.set_value("input_devices","pointing/emulate_mouse_from_touch",false)
	var config_path := "res://test-results/rally-web.godot"
	var config := FileAccess.open(config_path,FileAccess.WRITE)
	config.store_string("config_version=5\n"+project.encode_to_text())
	config.close()
	var cache := ConfigFile.new()
	cache.set_value("","list",ProjectSettings.get_global_class_list().filter(func(entry): return entry["class"]=="NativeSceneAssets"))
	var script_path := "res://test-results/rally-web-cache.cfg"
	cache.save(script_path)
	var required := ["addons/ball_simulator/ball_simulator.gd","Maps/History/RallyPlayer.json","addons/motion_studio/map_builder.gd",
		"addons/motion_studio/map_history.gd","addons/motion_studio/rig_import.gd",
		"examples/tennis/web/web.tscn","examples/tennis/web/match.gd","examples/tennis/web/highlight.gd"]
	for script in ["character_controller","locomotion","motion_graph","native_scene_assets","physics_profile","physics_rig","pose_modifier"]:
		required.append("runtime/"+script+".gd")
	for dir in ["examples/tennis",".local-assets/RallyPlayer",".local-assets/RallyPlayer/audio"]:
		for file in DirAccess.get_files_at("res://"+dir):
			if file.get_extension() in ["gd","tscn","scn","png","tracks","json","ogg"]:
				required.append(dir+"/"+file)
	if pack.pck_start(out+"godot.pck")!=OK or pack.add_file("res://project.godot",config_path)!=OK or pack.add_file("res://.godot/global_script_class_cache.cfg",script_path)!=OK:
		quit(1)
		return
	for file in required:
		if pack.add_file("res://"+file,"res://"+file)!=OK:
			printerr(file)
			quit(1)
			return
	var status := pack.flush()
	if status==OK:
		status = DirAccess.copy_absolute("res://addons/ball_simulator/ball_simulator.wasm",out+"ball_simulator.wasm")
	if status==OK:
		for file in ["index.html","style.css","page.js","serve.py","Start.cmd"]:
			status = DirAccess.copy_absolute("res://examples/tennis/web/"+file,out+file)
			if status!=OK: break
	print("RallyOn PCK ",required.size()+2," files · ",error_string(status))
	quit(status)
