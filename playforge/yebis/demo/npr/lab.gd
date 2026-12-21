extends Node3D

const TITLES := ["Toon duo","Skin study","Ink outline","Custom PBR","Anime portrait","Material shelf","Crowd test","Portrait lights","Owl  /  local","CiciToon  /  local","Low poly grove","Painted village","Print patterns","Tidal cove","Cel print trio","Fairy kingdom","Cartoon house","Hidden outline","Crosshatch","Polyart hero","Modular outfits"]
var heroes := [preload("polyart.gd").new(),preload("modular.gd").new()]
var swap := CheckButton.new()
var compare := CheckButton.new()
var companion: RefCounted
var selection := preload("selection.gd").new()
var mask_controls := VBoxContainer.new()
var mask_mode := OptionButton.new()
var profile_toggle := CheckButton.new()
var mask_debug := CheckButton.new()
var house := preload("house.gd").new()
var fairy := preload("fairy.gd").new()
var coast := preload("coast.gd").new()
var prints := preload("cel_print.gd").new()
var foam_toggle := CheckButton.new()
var environments := preload("environments.gd").new()
var patterns := preload("patterns.gd").new()
var flat_paint := CheckButton.new()
const Portrait = preload("portrait.gd")
const Factory = preload("res://addons/playforge_npr/materials.gd")
var local := preload("local_samples.gd").new()
var selected_lut := ""
var lut_group := OptionButton.new()
var looks := OptionButton.new()
var lut_groups := {}
var temps: OptionButton
var lighting := 0
var close_up := false
var kit := Factory.new()
var assets := YebisShowcaseStages.new()
var camera := Camera3D.new()
var sun := DirectionalLight3D.new()
var world := WorldEnvironment.new()
var effect: YebisCompositorEffect
var overlay: YebisCompatOverlay
var hud := CanvasLayer.new()
var subject: Node3D
var stage := 0
var baseline := false
var ink := true
var fx := false
var spinning := true
var count := 10
var azimuth := 0.55
var zoom := 1.0
var height := 3.6
var manual := false
var stats := Label.new()
var status := Label.new()
var stage_menu := OptionButton.new()
var measuring := false
var elapsed := 0.0
var model_materials := {}
var anims: Array[AnimationPlayer] = []

func _ready() -> void:
	add_child(camera)
	add_child(sun)
	add_child(world)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.current = true
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 26.0
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("9faec4")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("e1eaff")
	env.ambient_light_energy = 0.35
	world.environment = env
	if RenderingServer.get_current_rendering_method().begins_with("gl_"):
		overlay = YebisCompatOverlay.new()
		add_child(overlay)
	else:
		effect = YebisCompositorEffect.new()
		world.compositor = Compositor.new()
		world.compositor.compositor_effects = [effect]
	_build_ui()
	get_viewport().size_changed.connect(_update_view)
	var initial := 0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--stage="):
			var index := arg.trim_prefix("--stage=").to_int() - 1
			if index >= 0 and index < TITLES.size() and not stage_menu.is_item_disabled(index):
				initial = index
	select_stage(initial)
	if OS.get_cmdline_user_args().size() > 0:
		print("NPR_START ", initial + 1, " ", TITLES[initial])

func _exit_tree() -> void:
	if effect:
		effect.cleanup()

func _apply_fx() -> void:
	var p := YebisProfile.create_preset_vanilla()
	p.enabled = fx or not selected_lut.is_empty()
	p.grading.enabled = p.enabled
	p.grading.cube_lut_path = selected_lut
	p.grading.saturation = 1.18
	p.grading.contrast = 1.08
	p.glare.enabled = fx and kit.quality > 0
	p.glare.threshold = 0.95
	p.glare.bloom_intensity = 0.18
	p.tonemap_mode = YebisProfile.TonemapMode.YEBIS_FILMIC
	if effect:
		effect.profile = p
		effect.notify_camera_cut()
	else:
		overlay.profile = p

func _material(mode: int, color: Color, rough: float, metal: float) -> Material:
	if baseline:
		return assets.make_solid_pbr(color,metal,rough)
	var mat := kit.make(mode,color,rough,metal,manual and stage == 3)
	if ink and stage in [0,2,4,6,8,9,10,11,12,13,14,15,16,17,18,19,20] and mode not in [4,6]:
		mat.next_pass = kit.line
	return mat

func _model(file: String, h: float, pos: Vector3, yaw: float, mode: int) -> void:
	var model := assets.spawn_fitted_glb(subject,"res://demo/assets/models/"+file+".glb",h,pos,yaw)
	for node in model.find_children("*","AnimationPlayer",true,false):
		var ap := node as AnimationPlayer
		for clip in ap.get_animation_list():
			if "idle" in clip.to_lower():
				ap.play(clip)
				ap.seek(0.15,true)
				ap.pause()
				anims.append(ap)
				break
	if baseline:
		return
	var cache := model_materials
	for node in model.find_children("*","MeshInstance3D",true,false):
		var mi := node as MeshInstance3D
		if not mi.mesh:
			continue
		for s in mi.mesh.get_surface_count():
			var old := mi.get_active_material(s) as BaseMaterial3D
			if not cache.has(old):
				var m := _material(mode,old.albedo_color if old else Color.WHITE,0.36 if mode == 2 else 0.65,0.62 if mode == 2 else 0.0) as ShaderMaterial
				if old and old.albedo_texture:
					m.set_shader_parameter("albedo_tex",old.albedo_texture)
				cache[old] = m
			mi.set_surface_override_material(s,cache[old])

func _sphere(pos: Vector3, radius: float, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	mi.mesh = sphere
	mi.material_override = mat
	mi.position = pos
	subject.add_child(mi)

func select_stage(index: int) -> void:
	stage = index
	companion = null
	swap.visible = stage in [19,20]
	compare.visible = swap.visible
	if swap.visible:
		swap.text = "Alternate gear" if stage == 19 else "Alternate outfit"
		swap.set_pressed_no_signal(heroes[stage-19].alternate)
	mask_controls.visible = stage in [17,18] and not baseline
	if stage in [17,18]:
		if stage == 17 and mask_mode.selected == 3:
			mask_mode.select(0)
		mask_mode.set_item_disabled(3,stage == 17)
		selection.enabled = mask_mode.selected != 2
		selection.direct = mask_mode.selected == 3
		selection.divider = 1 if mask_mode.selected == 1 else 2
		mask_debug.disabled = not selection.enabled or selection.direct
		profile_toggle.text = "Solid highlight" if stage == 17 else "Larger hatch"
	foam_toggle.visible = stage == 13 and not baseline
	flat_paint.visible = stage == 11 and not baseline
	if stage == 7 and lighting == 0:
		lighting = 1
		temps.select(1)
	status.text = "%02d   %s   /   %s" % [stage+1,TITLES[stage],"PBR" if baseline else "NPR"]
	stage_menu.select(stage)
	anims.clear()
	model_materials.clear()
	kit.active.clear()
	if subject:
		subject.free()
	subject = Node3D.new()
	add_child(subject)
	height = 3.75
	var center := Vector3(0,1.4,0)
	match stage:
		0,2:
			if stage == 0:
				_model("local/Knight",2.65,Vector3(-1.22,0,0),-15,1)
				_model("local/Mage",2.75,Vector3(1.22,0,0),-18,1)
			else:
				_model("local/Knight",2.85,Vector3.ZERO,22,1)
		1,4,7:
			var bust := Portrait.new()
			subject.add_child(bust)
			bust.build(_material,stage == 4)
			height = 3.65
			center.y = 1.55
		3:
			_model("khronos/DamagedHelmet",2.15,Vector3(0,0.88,0),-20,2)
			for i in 6:
				_sphere(Vector3((i-2.5)*0.69,0.36,0),0.32,_material(2,Color("e6af78"),[0.13,0.48,0.87][i%3],float(i>=3)))
		5:
			for i in 10:
				var colors := ["fa9c75","efcc85","849bb7","c77898","64d3cf","b86a54","527ea2","d6be92","806593","97c5aa"]
				_sphere(Vector3((i%5-2)*1.04,2.05-floori(i/5.0)*1.15,0),0.47,_material([3,2,7,5,6,1,7,2,5,0][i],Color(colors[i]),0.14+0.18*(i%5),0.85 if i in [1,2,7] else 0.0))
		6:
			var columns := ceili(sqrt(count*1.6))
			var rows := ceili(float(count)/columns)
			height = maxf(3.75,rows*1.72+1.0)
			center.y = 0.85
			for i in count:
				_model("local/Knight" if i%2 == 0 else "local/Mage",1.65,Vector3((i%columns-(columns-1)*0.5)*1.45,0,(floori(i/float(columns))-(rows-1)*0.5)*2.05),0,1)
		8,9:
			local.spawn(self,stage)
			center.y = 1.45
		10,11:
			environments.spawn(self,stage)
			height = 4.7
			center.y = 1.48
		12:
			patterns.spawn(self)
		13:
			coast.spawn(self)
			height = 4.8
			center.y = 0.05
		14:
			prints.spawn(self)
			height = 4.05
			center.y = 1.43
		15:
			fairy.spawn(self)
			height = 4.3
			center.y = 1.52
		16:
			house.spawn(self)
			height = 5.16
			center.y = 1.39
		17,18:
			selection.spawn(self,stage == 18)
		19,20:
			var hero = heroes[stage-19]
			hero.spawn(self)
			if compare.button_pressed:
				companion = hero.get_script().new()
				companion.alternate = not hero.alternate
				companion.spawn(self)
				hero.actor.position.x -= 1.46
				companion.actor.position.x += 1.46
			center.y = 1.5
			height = 3.85
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(120,120)
	floor_mesh.mesh = plane
	floor_mesh.position.y = -2.0 if stage == 13 else -0.025
	floor_mesh.material_override = assets.make_solid_pbr(Color("98ac68") if stage in [10,11,15,16] else Color("aab8cc"),0.0,0.91)
	subject.add_child(floor_mesh)
	camera.position = center + (Vector3(0,15,14) if stage == 6 else Vector3(0,3.25 if stage in [10,11,15,16] else 1.1,9))
	if stage == 13:
		camera.position = center + Vector3(0,7.4,9)
	camera.look_at(center)
	_apply_fx()
	_update_view()

func _update_view() -> void:
	if stage == 9:
		var center := Vector3(0,2.54,0) if close_up else Vector3(0,1.45,0)
		camera.position = center + Vector3(0,0.15,9)
		camera.look_at(center)
	world.environment.ambient_light_energy = 0.72 if stage in [8,9,10,11,12,13,14,15,16,17,18,19,20] else 0.35
	camera.size = (0.95 if close_up and stage == 9 else height)/zoom
	camera.h_offset = -camera.size*0.195 if hud.visible else 0.0
	var dir := Vector3(sin(azimuth),0.65,cos(azimuth)).normalized()
	sun.look_at(-dir)
	sun.light_color = [Color.WHITE,Color("ffce9c"),Color("b0d8ff")][lighting]
	world.environment.ambient_light_color = [Color("e1eaff"),Color("b8ceff"),Color("ffd0b0")][lighting]
	kit.set_sun(dir)
	if stage in [17,18]:
		selection.sync(self)
	for ap in anims:
		ap.speed_scale = 1.0 if spinning else 0.0
		if spinning and not ap.is_playing():
			ap.play(ap.assigned_animation)

func _process(delta: float) -> void:
	if spinning:
		if stage == 13:
			coast.advance(delta)
		elif stage in [19,20]:
			heroes[stage-19].advance(delta)
			if companion:
				companion.advance(delta)
		azimuth = wrapf(azimuth+delta*0.32,-PI,PI)
		_update_view()
	elapsed += delta
	if elapsed > 0.25:
		elapsed = 0.0
		stats.text = "%s   /   %d FPS   /   %d draws" % [RenderingServer.get_current_rendering_method(),Engine.get_frames_per_second(),Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)]
		status.text = "%02d   %s     •     %s" % [stage+1,TITLES[stage],"Standard" if baseline else "NPR"]

func _unhandled_input(event: InputEvent) -> void:
	if measuring:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode >= KEY_1 and event.keycode <= KEY_9 and not stage_menu.is_item_disabled(event.keycode-KEY_1):
			select_stage(event.keycode-KEY_1)
		elif event.keycode == KEY_H:
			hud.visible = not hud.visible
			_update_view()
	if (event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT) or event is InputEventScreenDrag:
		subject.rotate_y(event.relative.x*0.009)

func _select_lut_group(index: int) -> void:
	looks.clear()
	looks.visible = index > 0
	selected_lut = ""
	if index > 0:
		looks.add_item("Select look")
		for path in lut_groups[lut_group.get_item_metadata(index)]:
			looks.add_item(path.get_file().get_basename())
			looks.set_item_metadata(looks.item_count - 1, path)
	_apply_fx()

func _build_ui() -> void:
	add_child(hud)
	hud.layer = 70
	var panel := PanelContainer.new()
	hud.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	panel.custom_minimum_size.x = 270
	var style := StyleBoxFlat.new()
	style.bg_color = Color("151d30")
	style.set_content_margin_all(16)
	panel.add_theme_stylebox_override("panel",style)
	var box := VBoxContainer.new()
	panel.add_child(box)
	box.add_theme_constant_override("separation",5)
	var title := Label.new()
	title.text = "NPR   /   STUDIO"
	title.add_theme_font_size_override("font_size",24)
	title.modulate = Color("96edcf")
	box.add_child(title)
	box.add_child(status)
	box.add_child(stage_menu)
	for i in TITLES.size():
		stage_menu.add_item("%02d    %s" % [i+1,TITLES[i]])
	stage_menu.item_selected.connect(select_stage)
	for i in [8,9]:
		stage_menu.set_item_disabled(i,local.model_path(i).is_empty())
	for i in [10,11]:
		stage_menu.set_item_disabled(i,not environments.available(i))
	stage_menu.set_item_disabled(12,not patterns.available())
	stage_menu.set_item_disabled(13,not coast.available())
	stage_menu.set_item_disabled(14,not prints.available())
	stage_menu.set_item_disabled(15,not fairy.available())
	stage_menu.set_item_disabled(16,not house.available())
	for index in [17,18]:
		stage_menu.set_item_disabled(index,not selection.available())
	for i in heroes.size():
		stage_menu.set_item_disabled(19+i,not heroes[i].available())
	var extras := VBoxContainer.new()
	hud.add_child(extras)
	extras.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	extras.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	extras.position += Vector2(-18,18)
	temps = OptionButton.new()
	for title_text in ["Neutral light","Warm key / cool fill","Cool key / warm fill"]:
		temps.add_item(title_text)
	temps.item_selected.connect(func(i): lighting = i; _update_view())
	extras.add_child(temps)
	lut_group.add_item("LUT  /  Off")
	for path in local.lut_paths():
		var folder := path.get_base_dir()
		if not lut_groups.has(folder):
			lut_groups[folder] = []
			var pack := "Amplify" if folder.to_lower().contains("amplify") else "Colorama"
			lut_group.add_item(pack + "  /  " + folder.get_file())
			lut_group.set_item_metadata(lut_group.item_count - 1, folder)
		lut_groups[folder].append(path)
	lut_group.visible = not lut_groups.is_empty()
	looks.visible = false
	lut_group.item_selected.connect(_select_lut_group)
	looks.item_selected.connect(func(i):
		selected_lut = local.lut(looks.get_item_metadata(i)) if i > 0 else ""
		_apply_fx())
	extras.add_child(lut_group)
	extras.add_child(looks)
	flat_paint.text = "Unlit paint"
	flat_paint.toggled.connect(func(v):
		environments.unshaded = v
		select_stage(11))
	extras.add_child(flat_paint)
	foam_toggle.text = "Contact foam"
	foam_toggle.button_pressed = coast.foam
	foam_toggle.toggled.connect(func(v):
		coast.foam = v
		if coast.water:
			coast.water.set_shader_parameter("show_foam",v))
	extras.add_child(foam_toggle)
	extras.add_child(swap)
	swap.toggled.connect(func(v):
		heroes[stage-19].alternate = v
		if companion:
			companion.alternate = not v)
	compare.text = "Compare both"
	compare.toggled.connect(func(_v): select_stage(stage))
	extras.add_child(compare)
	extras.add_child(mask_controls)
	for label in ["Mask  /  Half","Mask  /  Full","Effect off","Material only"]:
		mask_mode.add_item(label)
	mask_mode.item_selected.connect(func(_index): select_stage(stage))
	mask_controls.add_child(mask_mode)
	profile_toggle.toggled.connect(func(v):
		selection.alternate = v
		select_stage(stage))
	mask_controls.add_child(profile_toggle)
	mask_debug.text = "Show mask"
	mask_debug.toggled.connect(func(v):
		selection.debug = v
		if selection.composite:
			selection.composite.set_shader_parameter("show_mask",v))
	mask_controls.add_child(mask_debug)
	if not local.model_path(9).is_empty():
		var portrait := Button.new()
		portrait.text = "CiciToon   /   Face detail"
		portrait.toggle_mode = true
		portrait.toggled.connect(func(v):
			close_up = v
			if stage != 9:
				select_stage(9)
			_update_view())
		extras.add_child(portrait)
	var quality := OptionButton.new()
	box.add_child(quality)
	for q in ["Low","Balanced","High"]:
		quality.add_item("Quality    /    "+q)
	quality.select(kit.quality)
	quality.item_selected.connect(func(i): kit.quality=i; select_stage(stage))
	var crowd := OptionButton.new()
	box.add_child(crowd)
	for c in [1,10,30,50]:
		crowd.add_item("Crowd    /    %d actors" % c)
	crowd.select(1)
	crowd.item_selected.connect(func(i): count=[1,10,30,50][i]; select_stage(6))
	for key in ["baseline","ink","fx","spinning","manual","compensation","use_ibl"]:
		var toggle := CheckButton.new()
		var obj: Object = kit if key in ["compensation","use_ibl"] else self
		toggle.text = {"baseline":"Standard PBR","ink":"Ink outline","fx":"YEBIS grade + glow","spinning":"Animate light + pose","manual":"Manual light  /  PBR","compensation":"Energy correction","use_ibl":"IBL  /  manual PBR"}[key]
		toggle.button_pressed = obj.get(key)
		toggle.toggled.connect(func(v):
			obj.set(key,v)
			if key == "spinning":
				_update_view()
			else:
				select_stage(stage))
		box.add_child(toggle)
	for entry in [["Ink width",0.0,6.0,2.0],["Skin thickness",0.0,1.0,0.65],["Zoom",0.65,1.6,1.0],["Light angle",-PI,PI,azimuth]]:
		var label := Label.new()
		label.text = entry[0]
		box.add_child(label)
		var slider := HSlider.new()
		slider.min_value = entry[1]
		slider.max_value = entry[2]
		slider.step = 0.01
		slider.value = entry[3]
		slider.value_changed.connect(func(v):
			match entry[0]:
				"Ink width":
					kit.set_width(v)
					prints.set_width(v)
				"Skin thickness":
					kit.thickness = v
					for m in kit.active:
						m.set_shader_parameter("thickness",v)
				"Zoom": zoom = v
				"Light angle": azimuth = v
			_update_view())
		box.add_child(slider)
	stats.add_theme_font_size_override("font_size",13)
	box.add_child(stats)
	var bench := Button.new()
	bench.text = "Run quick benchmark"
	bench.pressed.connect(_benchmark)
	box.add_child(bench)

func _benchmark() -> void:
	if measuring:
		return
	measuring = true
	var prev := [stage,baseline,ink,fx,count,spinning,manual,zoom,azimuth,selected_lut,lighting,kit.quality]
	selected_lut = ""
	lighting = 0
	kit.quality = 1
	manual = false
	zoom = 1.0
	azimuth = 0.55
	var runner = preload("res://tests/npr/bench.gd").Runner.new()
	add_child(runner)
	var report: Dictionary = await runner.run_benchmark(self,{"quick":true})
	runner.queue_free()
	baseline = prev[1]
	ink = prev[2]
	fx = prev[3]
	count = prev[4]
	spinning = prev[5]
	manual = prev[6]
	zoom = prev[7]
	azimuth = prev[8]
	selected_lut = prev[9]
	lighting = prev[10]
	kit.quality = prev[11]
	hud.visible = true
	select_stage(prev[0])
	measuring = false
	var dialog := AcceptDialog.new()
	dialog.title = "Benchmark"
	dialog.dialog_text = "Saved 28 cases to user://npr_benchmark.json" if report.ok else str(report.error)
	add_child(dialog)
	dialog.close_requested.connect(dialog.queue_free)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.popup_centered()


