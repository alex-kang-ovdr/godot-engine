extends Node2D
const Rig = preload("res://demo/chest38_rig.gd")
const Solver = preload("res://demo/chest38_solver.gd")
const ViewerProfile = preload("res://scripts/ezcloth_profiles/viewers.gd")
const LABELS := ["Center bones", "Standard", "Standard  +  Reference Pose", "Standard  +  Reference Pose  +  Volume", "Standard  +  Reference Pose  +  Volume  +  Stretch"]
const MODES := [0,3,1,2,Solver.STRETCH_MODE]
const DT := 1.0/ViewerProfile.CHEST38.step_hz
var rig := Rig.new()
var solver := Solver.new()
var camera := Camera3D.new()
var mode := MODES.size()-1
var embedded := false
var stiffness := ViewerProfile.CHEST38.stiffness
var slack := Solver.SLACK
var map_us := 0.0
var layer := 1
var yaw := 0.0
var pitch := 0.0
var playing := true
var time := 0.0
var remain := 0.0
var points := PackedVector3Array()
var mapped := PackedVector3Array()
var frame := Transform3D.IDENTITY
var ready_to_run := false
var cost := 0.0
var actions: Array[Button] = []

func _ready() -> void:
	var world := Node3D.new()
	add_child(world)
	world.add_child(rig)
	if not rig.build() or rig.quads.size()!=152:
		push_error("Run tools/build_chest38.py before starting the lab")
		return
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.315
	camera.near = 0.01
	world.add_child(camera)
	camera.current = true
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("0b1421")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("bedaff")
	env.ambient_light_energy = 0.56
	camera.environment = env
	for position3 in [Vector3(-0.4,0.7,0.6), Vector3(0.6,0.12,-0.3)]:
		var light := DirectionalLight3D.new()
		world.add_child(light)
		light.look_at_from_position(position3,Vector3.ZERO)
		light.light_energy = 1.05
	var bar := HBoxContainer.new()
	bar.visible = not embedded
	bar.add_theme_constant_override("separation",8)
	add_child(bar)
	for i in 5:
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(_action.bind(i))
		b.custom_minimum_size = Vector2(125,38)
		bar.add_child(b)
		actions.append(b)
	get_viewport().size_changed.connect(_layout.bind(bar))
	_layout(bar)
	_restart()

func _layout(bar: HBoxContainer) -> void:
	var size := get_viewport_rect().size
	bar.position = Vector2(24,size.y-58)
	camera.size = maxf(0.315,0.31*size.y/maxf(size.x,1))

func _restart() -> void:
	ready_to_run = solver.setup(rig.roots,rig.tips,rig.triangles,MODES[mode],stiffness,slack)
	if not ready_to_run:
		push_error("Solver setup failed")
		return
	cost = 0
	map_us = 0
	time = 0
	remain = 0
	_step(true)
	_labels()

func _labels() -> void:
	var labels := ["Mode  %d / %d"%[mode+1,MODES.size()],["Direct tip","Quad center","GPU surface"][rig.mapping],
		["Surface","Links","Bone rays","Quad cells"][layer],"Pulse L","Pause" if playing else "Play"]
	for i in 5: actions[i].text = labels[i]

func _action(i: int) -> void:
	match i:
		0:
			mode = (mode+1)%MODES.size()
			_restart()
		1:
			cost = 0
			map_us = 0
			rig.set_mapping((rig.mapping+1)%3)
			mapped = rig.apply_output(points)
		2: layer = (layer+1)%4
		3:
			playing = true
			solver.push(0,frame.basis*Vector3(0,-45,-30))
		4: playing = not playing
	_labels()
	queue_redraw()

func settings() -> Dictionary:
	return {"active":true,"mode":MODES[mode],"mapping":rig.mapping,"debug":layer,
		"paused":not playing,"stiffness":stiffness,"slack":slack,
		"step_us":snappedf(maxf(0,cost-map_us),0.1),"map_us":snappedf(map_us,0.1)}

func configure(patch: Dictionary) -> void:
	var next := MODES.find(int(patch.get("mode",MODES[mode])))
	if next < 0: return
	var k := clampf(float(patch.get("stiffness",stiffness)),0,1)
	var gap := clampf(float(patch.get("slack",slack)),0,0.2)
	var changed := next!=mode or k!=stiffness or gap!=slack
	mode = next
	stiffness = k
	slack = gap
	layer = clampi(int(patch.get("debug",layer)),0,3)
	playing = not bool(patch.get("paused",not playing))
	var route := clampi(int(patch.get("mapping",rig.mapping)),0,2)
	if route != rig.mapping:
		cost = 0
		map_us = 0
		rig.set_mapping(route)
	if changed:
		_restart()
	else:
		mapped = rig.apply_output(points)
	if patch.get("pulse",false): _action(3)
	_labels()
	queue_redraw()

func _unhandled_input(event: InputEvent) -> void:
	if not ready_to_run: return
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		yaw -= event.relative.x*0.01
		pitch = clampf(pitch+event.relative.y*0.01,-1.4,1.4)
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1,KEY_2,KEY_3,KEY_4,KEY_5:
				mode = event.keycode-KEY_1
				_restart()
			KEY_M: _action(1)
			KEY_D: _action(2)
			KEY_P: _action(3)
			KEY_SPACE: _action(4)
			KEY_R:
				yaw = 0
				pitch = 0
				_restart()

func _step(reset: bool) -> void:
	frame = rig.motion(time)
	var start := Time.get_ticks_usec()
	var raw := solver.step(frame,DT,reset)
	if raw.size()!=Rig.PARTICLES:
		ready_to_run = false
		push_error("Missing solver output")
		return
	points = frame.affine_inverse()*raw
	var map_start := Time.get_ticks_usec()
	mapped = rig.apply_output(points)
	map_us = lerpf(map_us,Time.get_ticks_usec()-map_start,0.06)
	rig.transform = frame
	cost = lerpf(cost,Time.get_ticks_usec()-start,0.06)

func _process(dt: float) -> void:
	if not ready_to_run: return
	if playing:
		remain += minf(dt,0.066)
		while remain>=DT:
			remain -= DT
			time += DT
			_step(false)
	var eye := Basis(Vector3.UP,yaw)*Basis(Vector3.RIGHT,pitch)*Vector3.BACK*0.6
	camera.look_at_from_position(eye,Vector3.ZERO)
	queue_redraw()

func screen(p: Vector3) -> Vector2:
	return camera.unproject_position(frame*p)

func _draw() -> void:
	if not ready_to_run: return
	var font := ThemeDB.fallback_font
	var size := get_viewport_rect().size
	var subtle := Color("92b3c8")
	var mint := Color("74efcf")
	var gold := Color("ffd174")
	if layer==1:
		for e in rig.edges:
			draw_line(screen(points[e.x]),screen(points[e.y]),Color(0.63,0.87,1,0.55),1.2,true)
	if layer==2:
		for j in Rig.COUNT:
			draw_line(screen(rig.roots[j]),screen(mapped[j]),Color(1,0.8,0.4,0.7),1.4,true)
	if layer==3:
		var centers := rig.quad_centers(points)
		for j in Rig.COUNT:
			for k in 4:
				draw_line(screen(points[rig.quads[4*j+k]]),screen(points[rig.quads[4*j+(k+1)%4]]),Color(0.4,0.9,0.84,0.42),1.1,true)
			draw_line(screen(centers[j]),screen(mapped[j]),gold,1.0,true)
			draw_circle(screen(centers[j]),2.5,gold)
	if layer:
		for j in Rig.COUNT:
			var pt := screen(mapped[j])
			var zone := j%19
			draw_circle(pt,6 if zone==0 else 4,Color("0b1421"))
			draw_circle(pt,5 if zone==0 else 3,gold if zone==0 else (mint if zone<=6 else Color.WHITE))
		for j in range(38,78):
			draw_rect(Rect2(screen(points[j])-Vector2(3,3),Vector2(6,6)),Color("ff8d76"))
	if embedded: return
	draw_string(font,Vector2(24,31),"EZCLOTH    /    EVE    /    2 DRIVERS    +    36 AUX",0,-1,16,mint)
	draw_string(font,Vector2(24,62),LABELS[mode],0,-1,22)
	draw_string(font,Vector2(24,88),"120 Hz    /    %.1f us per step    /    drag to orbit"%cost,0,-1,14,subtle)
	var legend := ["D0    2  centers","D1  12  inner","D2  24  outer","Pin  40  fixed"]
	for i in 4:
		draw_string(font,Vector2(size.x-152,30+i*22),legend[i],0,-1,14,[gold,mint,Color.WHITE,Color("ff8d76")][i])
