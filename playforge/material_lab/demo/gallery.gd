extends "res://demo/studio.gd"

var list := ItemList.new()
var heading := Label.new()
var progress := Label.new()
var slider := HSlider.new()
var filter := LineEdit.new()
var tab := TabBar.new()
var spin := CheckButton.new()
var elapsed := 0.0
var dragging := false


func _ready() -> void:
	super()
	if OS.has_feature("lab_benchmark"):
		set_process(false)
		set_process_unhandled_input(false)
		call_deferred("_device_benchmark")
		return
	camera.position.x = -1.0
	var hud := CanvasLayer.new()
	add_child(hud)
	var panel := ColorRect.new()
	panel.color = Color("101722")
	panel.size = Vector2(324,540)
	hud.add_child(panel)
	var stack := VBoxContainer.new()
	stack.position = Vector2(16,16)
	stack.size = Vector2(292,508)
	stack.add_theme_constant_override("separation",10)
	panel.add_child(stack)
	var title := Label.new()
	title.text = "MATERIAL LAB"
	title.add_theme_color_override("font_color", Color("75ebd0"))
	title.add_theme_font_size_override("font_size",19)
	stack.add_child(title)
	tab.add_tab("Add-ons   27")
	tab.add_tab("Samples   46")
	stack.add_child(tab)
	filter.placeholder_text = "Search materials"
	filter.clear_button_enabled = true
	stack.add_child(filter)
	list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list.add_theme_font_size_override("font_size",13)
	list.add_theme_constant_override("v_separation",8)
	list.allow_reselect = true
	stack.add_child(list)
	var modes := HBoxContainer.new()
	stack.add_child(modes)
	var hero := CheckButton.new()
	hero.text = "Skin"
	modes.add_child(hero)
	hero.toggled.connect(func(on):
		specimen.show_hero = on
		specimen.select(specimen.current))
	var fx := OptionButton.new()
	for option in ["YEBIS Off", "YEBIS Split", "YEBIS On"]:
		fx.add_item(option)
	fx.item_selected.connect(post.set_mode)
	modes.add_child(fx)
	for control in [heading,progress,slider,spin]:
		hud.add_child(control)
	heading.position = Vector2(350,20)
	heading.add_theme_font_size_override("font_size",21)
	progress.position = Vector2(350,478)
	progress.add_theme_color_override("font_color",Color("75ebd0"))
	slider.position = Vector2(350,505)
	slider.size = Vector2(410,22)
	slider.max_value = 1.0
	slider.step = .01
	slider.value = specimen.amount
	spin.text = "Auto rotate"
	spin.position = Vector2(796,488)
	slider.value_changed.connect(_adjust)
	list.item_selected.connect(_choose)
	filter.text_changed.connect(func(_text): _populate())
	tab.tab_changed.connect(_switch_tab)
	var start: String = IDS[0]
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--material=") and arg.trim_prefix("--material=") in IDS:
			start = arg.trim_prefix("--material=")
	tab.current_tab = int(start in Specimen.Samples.IDS)
	_populate(start)


func _device_benchmark() -> void:
	var runner := preload("res://demo/benchmark.gd").new()
	add_child(runner)
	for optimized in [false,true]:
		specimen.instanced = optimized
		var label := "optimized" if optimized else "baseline"
		print("LAB_START ",label)
		await runner.measure(self,"user://"+label+".json")
	print("LAB_BENCHMARK_DONE")
	get_tree().quit()


func _switch_tab(_index: int) -> void:
	filter.text = ""
	_populate()


func _populate(start := "") -> void:
	list.clear()
	var ids := Specimen.Materials.IDS if tab.current_tab == 0 else Specimen.Samples.IDS
	var index := 0
	for id in ids:
		if not filter.text.is_empty() and id.replace("_"," ").findn(filter.text.replace("_"," ")) < 0:
			continue
		var row := list.add_item(id.replace("_"," "))
		list.set_item_metadata(row,id)
		if id == start:
			index = row
	if list.item_count:
		list.select(index)
		list.ensure_current_is_visible()
		_choose(index)
	else:
		heading.text = "No matching material"
		specimen.visible = false


func _choose(index: int) -> void:
	var id: String = list.get_item_metadata(index)
	specimen.visible = true
	specimen.rotation.y = 0
	specimen.amount = .45
	slider.set_value_no_signal(.45)
	specimen.select(id)
	heading.text = id.replace("_"," ")
	_adjust(.45)


func _adjust(value: float) -> void:
	specimen.adjust(value)
	var label := "Effect"
	if Specimen.Materials.PRESETS.has(specimen.current):
		label = Specimen.Materials.PRESETS[specimen.current][2].trim_prefix("ml_").capitalize()
	match specimen.current:
		"Enemy_Elemental_Modifiers": label = ["Fire","Ice","Lightning","Dissolve"][mini(3,int(value*4))]
		"MF_Core_QualitySwitch": label = ["Low","Medium","High"][mini(2,int(value*3))]
		"Common_Mouth_Eyes_Legacy": label = "Mouth" if value > .65 else "Eye"
		"Anime_CurveAtlas_TOD": label = ["Two tones","Four tones","Highlight","Inverse"][mini(3,int(value*4))]
	progress.text = "%s   %02d%%      /      Drag to orbit" % [label,roundi(value * 100)]


func _process(delta: float) -> void:
	elapsed += delta
	specimen.step(elapsed)
	if spin.button_pressed:
		specimen.rotation.y += delta*.6


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		dragging = event.pressed and event.position.x > 324
	if event is InputEventMouseMotion and dragging and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		specimen.rotation.y += event.relative.x*.012
	if event is InputEventKey and event.pressed and list.item_count > 0 and not filter.has_focus() and not list.get_selected_items().is_empty():
		if event.keycode in [KEY_LEFT,KEY_RIGHT]:
			var row := posmod(list.get_selected_items()[0]+(1 if event.keycode == KEY_RIGHT else -1),list.item_count)
			list.select(row)
			list.ensure_current_is_visible()
			_choose(row)
