extends Node3D

const Court = preload("court.gd")
const Player = preload("player.gd")
const Singles = preload("singles.gd")
var court := Court.new()
var rules := Singles.new()
var native_ready := false
var athletes := [Player.new(),Player.new()]
var cpu := RandomNumberGenerator.new()
var phase := ""
var frozen := false
var timer := 0
var shot := {}
var hitter := 0
var rally := 0
var speed := 0
var charge := 0
var plan := preload("shot_plan.gd").new()
var held := false
var queued := false
var drag := Vector2.ZERO
var pointer := Vector2.ZERO
var message := ""
var reason := ""
var destination := Vector3.ZERO
var swing := ""
var winding := false
var reaction := 0
var pace := 0.0
var sounds := {}
var assist := true
var hud
var silent := DisplayServer.get_name()=="headless"

func _ready():
	get_window().title = "랠리온 | Rally On   /   Singles"
	native_ready = Singles.Ball.available()
	rules.use_native = native_ready
	add_child(court)
	for i in 2:
		var p = athletes[i]
		var err: String = p.create(self,1-2*i)
		if err:
			push_error(err)
			set_physics_process(false)
			phase = "ERROR"
			var warning := Label.new()
			warning.text = "랠리온 | Rally On   /   "+err
			add_child(warning)
			return
	var layer := CanvasLayer.new()
	add_child(layer)
	hud = preload("hud.gd").new()
	hud.game = self
	layer.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for id in ["Serve","Return01","PowerShot","SliceShot","Ball_Bounce","Spectator_Applause01","Call_Fault","Call_Out","Call_Let"]:
		var audio := AudioStreamPlayer.new()
		add_child(audio)
		audio.stream = AudioStreamOggVorbis.load_from_file("res://.local-assets/RallyPlayer/audio/"+id+".ogg")
		audio.volume_db = -9 if id.begins_with("Spectator") else -4
		sounds[id] = audio
	next_serve()
	print("Rally On · ",phase," · ", "BallSimulator" if rules.use_native else "A")

func play_sound(audio: AudioStreamPlayer):
	if not silent: audio.play()

func _notification(what):
	if what==NOTIFICATION_WM_CLOSE_REQUEST:
		for audio in sounds.values(): audio.stop()
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT and phase not in ["","MATCH","ERROR"] and not silent:
		held = false
		var live_hub = get_tree().root.get_node_or_null("MotionStudioLiveLink") if get_tree() else null
		var keep_live: bool = is_instance_valid(live_hub) and not live_hub.clients.is_empty()
		if not keep_live:
			frozen = true

func next_serve():
	hitter = rules.server
	phase = "READY"
	timer = 0
	speed = 0
	rally = 0
	shot = {}
	reset_input()
	court.landing.hide()
	for i in 2:
		var p = athletes[i]
		var x := (1.5 if rules.box==1 else -2.0) if i==hitter else 2.3*rules.box
		p.velocity = Vector3.ZERO
		p.body.position = Vector3(x,0,12.5 if i==hitter else 10.0)*p.side
		p.play("Wait" if i==hitter else "Ready")
	update_serve()

func reset_input():
	held = false
	queued = false
	plan.reset()
	drag = Vector2.ZERO
	charge = 0
	winding = false

func can_strike() -> bool:
	return (phase=="READY" and hitter==0) or (phase=="FLIGHT" and hitter==1 and shot.contact>timer)

func press(down: bool):
	if phase=="MATCH" and down:
		restart()
		return
	if frozen or not can_strike() or queued: return
	if down:
		held = true
		charge = 0
	elif held:
		held = false
		queued = true
		read_aim()
		if phase=="READY": toss()

func read_aim():
	var keys := Vector2(int(Input.is_key_pressed(KEY_RIGHT))-int(Input.is_key_pressed(KEY_LEFT)),int(Input.is_key_pressed(KEY_DOWN))-int(Input.is_key_pressed(KEY_UP)))
	plan.aim(keys,drag,charge,phase=="FLIGHT",Input.is_key_pressed(KEY_CTRL),
		Input.is_key_pressed(KEY_SHIFT),swing if winding else "")

func restart():
	var previous := rules
	rules = Singles.new()
	rules.use_native = previous.use_native
	rules.compare = previous.compare
	frozen = false
	next_serve()

func toggle_pause():
	if phase=="MATCH": return
	frozen = not frozen
	if frozen: held = false

func _input(event):
	if phase in ["","ERROR"]: return
	if event is InputEventKey and not event.echo:
		match event.keycode:
			KEY_SPACE: press(event.pressed)
			KEY_P, KEY_ESCAPE:
				if event.pressed: toggle_pause()
			KEY_R:
				if event.pressed: restart()
			KEY_B:
				if event.pressed and native_ready:
					rules.use_native = not rules.use_native
			KEY_M:
				if event.pressed: assist = not assist
	elif event is InputEventScreenTouch or (event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT):
		if event.pressed:
			if event.position.x>hud.size.x-86 and event.position.y<90:
				toggle_pause()
				return
			pointer = event.position
			drag = Vector2.ZERO
		press(event.pressed)
	elif held and (event is InputEventScreenDrag or event is InputEventMouseMotion):
		drag = (event.position-pointer)/(hud.size.y*.17)

func target(player: int) -> Vector3:
	return plan.target(player,rules.box,rally==0,athletes[player].body.position.x)

func toss():
	phase = "TOSS"
	timer = 0
	athletes[hitter].swing_at("Serve",96,96)
	athletes[1-hitter].play("Split")
	if hitter==1:
		plan.cpu_serve(cpu)

var release: Vector3
func update_serve():
	var p = athletes[hitter]
	var pos: Vector3 = p.hand_position()
	if phase=="TOSS":
		if timer<=29: release = pos
		else:
			var t := (timer-29)/67.0
			var impact: Vector3 = p.body.position+Vector3(.34*p.side,2.66,-.61*p.side)
			pos = release.lerp(impact,t)+Vector3.UP*(6.11*t*(1-t))
	court.show_ball(pos,PackedVector3Array(),0)

func strike(pos: Vector3):
	var serve := rally==0
	var goal := target(hitter)
	var overhead := swing=="Smash" and not serve
	shot = plan.launch(rules,pos,goal,serve,overhead)
	speed = shot.speed
	rally += 1
	play_sound(sounds["Serve" if serve else ("SliceShot" if plan.slice else ("PowerShot" if plan.power>.8 else "Return01"))])
	timer = 0
	phase = "FLIGHT"
	reset_input()
	court.show_ball(pos,shot.path,0)
	court.landing.hide()
	athletes[hitter].velocity = Vector3.ZERO
	if shot.contact>=0: prepare_return(serve)

func prepare_return(serve: bool):
	var landing: Vector3 = shot.path[shot.land]
	court.landing.show()
	court.landing.position = Vector3(landing.x,.09,landing.z)
	reaction = (4 if serve else cpu.randi_range(15,22)) if hitter==0 else 0
	pace = (Player.RUSH if serve else cpu.randf_range(4.2,5.25)*maxf(.72,1.0-rally*.023)) if hitter==0 else Player.RUSH
	var receiver = athletes[1-hitter]
	var point: Vector3 = shot.path[shot.contact]
	var right: bool = (point.x-receiver.body.position.x)*receiver.side >= 0
	swing = "Forehand" if right else "Backhand"
	if serve: swing = "ReturnRight" if right else "ReturnLeft"
	if shot.contact<shot.land: swing = "Smash"
	set_contact(point,receiver.side)
	if hitter==0:
		plan.cpu_return(cpu,serve,swing,rally,destination.x,athletes[0].body.position.x)
		queued = true

# 원본 클립에서 프레임별로 측정한 라켓 헤드의 로컬 위치와 타점(60 Hz).
const IMPACT = {
	"Smash":Vector3(.22,59,-.53),
	"ReturnRight":Vector3(1.35,14,.13), "ReturnLeft":Vector3(-1.25,19,-.29),
	"Forehand":Vector3(.95,52,-.54), "Backhand":Vector3(-.77,51,-.70),
	"Slice":Vector3(.77,42,-.69), "BackSlice":Vector3(-.97,55.5,-.51)
}
func set_contact(point: Vector3,side: int):
	var offset: Vector3 = IMPACT[swing]
	destination = Vector3(point.x-offset.x*side,0,point.z-offset.z*side)

func direction_input() -> Vector3:
	return Vector3(int(Input.is_key_pressed(KEY_D))-int(Input.is_key_pressed(KEY_A)),0,int(Input.is_key_pressed(KEY_S))-int(Input.is_key_pressed(KEY_W)))

func chase():
	var p = athletes[1-hitter]
	var remaining: int = shot.contact-timer
	var manual := direction_input()
	if timer>reaction:
		if hitter==1 and (manual!=Vector3.ZERO or not assist):
			p.manual_move(manual,not winding)
		else:
			p.move_to(destination,pace,not winding,remaining)
	if timer>(38 if hitter==1 else 27) and (hitter==1 or assist):
		athletes[hitter].move_to(Vector3(0,0,11.45*athletes[hitter].side),Player.STEP if hitter==1 else 3.5,true)
	if remaining<=mini(36,int(IMPACT[swing].y)) and remaining>1 and not winding and (queued or held):
		winding = true
		if plan.slice and swing!="Smash":
			swing = "Slice" if swing in ["Forehand","ReturnRight"] else "BackSlice"
			set_contact(shot.path[shot.contact],p.side)
		p.swing_at(swing,remaining,IMPACT[swing].y)
	if remaining==0 and winding and p.racket_center().distance_to(shot.path[timer])<(.49 if hitter==0 else .72):
		p.clock = 1.25
		if swing=="Smash":
			plan.lob = false
			plan.slice = false
		hitter = 1-hitter
		strike(shot.path[timer])

func resolve():
	court.landing.hide()
	reset_input()
	timer = 0
	phase = "BREAK"
	reason = shot.result
	message = reason
	if rally==1:
		if reason=="LET":
			play_sound(sounds.Call_Let)
			return
		if reason in ["OUT","NET"]:
			play_sound(sounds.Call_Fault)
			if not rules.second:
				rules.second = true
				message = "FAULT"
				return
			reason = "DOUBLE FAULT"
	var winner := hitter if reason=="WINNER" else 1-hitter
	if reason=="WINNER": play_sound(sounds.Spectator_Applause01)
	elif reason=="OUT": play_sound(sounds.Call_Out)
	award_point(winner)

func award_point(winner: int):
	var result := rules.award(winner)
	message = result+("   /   YOU" if winner==0 else "   /   CPU")
	if result=="DEUCE": message = result
	if result=="MATCH":
		phase = "MATCH"
		court.aim.hide()
		court.landing.hide()
		frozen = false
		message = "YOU WIN" if winner==0 else "CPU WINS"

func _physics_process(_dt):
	if not frozen and phase not in ["MATCH","ERROR"]:
		advance_tick()
	elif frozen and phase not in ["MATCH","ERROR"]:
		var live_hub = get_tree().root.get_node_or_null("MotionStudioLiveLink") if get_tree() else null
		if is_instance_valid(live_hub) and not live_hub.clients.is_empty():
			for p in athletes:
				p.advance()

func advance_tick():
	timer += 1
	if held: charge += 1
	if can_strike() and not queued: read_aim()
	if phase=="FLIGHT" and hitter==0 and not assist:
		athletes[0].manual_move(direction_input(),timer>27)
	court.aim.visible = (can_strike() and (held or queued or phase=="READY")) or (phase=="TOSS" and hitter==0)
	if court.aim.visible:
		court.aim.position = target(0)+Vector3.UP*.055
	for p in athletes: p.advance()
	court.follow(athletes[0].body.position)
	match phase:
		"READY":
			update_serve()
			if hitter==1 and timer>=55: toss()
		"TOSS":
			update_serve()
			if timer>=96: strike(athletes[hitter].racket_center())
		"FLIGHT":
			court.show_ball(shot.path[timer],shot.path,timer)
			if timer==shot.land:
				play_sound(sounds.Ball_Bounce)
				court.landing.hide()
			if timer==shot.path.size()-1: resolve()
			elif shot.contact>=timer: chase()
		"BREAK":
			if timer>=87: next_serve()
