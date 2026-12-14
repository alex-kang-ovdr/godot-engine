extends "../main.gd"

var panel
var handle
var elapsed := 0.0
var auto_hit := false
var trace: MeshInstance3D
var prior_compare := false
var last_path := PackedVector3Array()
var last_phase := ""
var muted := false
var highlight := preload("highlight.gd").new()
var drill := ""
var drill_result := ""
var previous_assist := true
var saved_seed: int
var comparison := ""

func _ready():
	super()
	trace = MeshInstance3D.new()
	trace.visible = false
	trace.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(trace)
	if not OS.has_feature("web"): return
	get_viewport().msaa_3d = Viewport.MSAA_2X
	panel = JavaScriptBridge.get_interface("rallyOn")
	if not panel: return
	if phase=="ERROR":
		panel.fail("선수 데이터를 읽을 수 없습니다.")
		return
	handle = JavaScriptBridge.create_callback(command)
	panel.connectGame(handle)
	publish()

func command(args: Array):
	if args.is_empty(): return
	var id := str(args[0])
	if highlight.index>=0:
		match id:
			"pause": highlight.paused = not highlight.paused
			"step":
				highlight.paused = true
				highlight.index = mini(highlight.index+1,highlight.frames.size()-1)
				highlight.display(self)
			"live","restart": highlight.stop(self)
			"replay": highlight.start(self)
			"baseline","low","top","impact":
				court.view = id
				court.follow(athletes[0].body.position,true)
		if id!="restart":
			publish()
			return
	if not drill.is_empty() and id in ["restart","serve","receive","second","deuce","matchpoint","point","cpu","live"]:
		finish_drill()
	match id:
		"baseline","low","top","impact":
			court.view = id
			court.follow(athletes[0].body.position,true)
		"replay": highlight.start(self)
		"live": pass
		"power","slice","lob","smash": start_drill(id)
		"reference","native","compare":
			if not native_ready: return
			if id=="compare": rules.compare = not rules.compare
			else: rules.use_native = id=="native"
			comparison = "다음 타격 대기" if rules.compare else ""
		"pause": toggle_pause()
		"restart": restart()
		"assist": assist = not assist
		"auto": auto_hit = not auto_hit
		"sound":
			muted = not muted
			AudioServer.set_bus_mute(0,muted)
		"trace": trace.visible = not trace.visible
		"hud": hud.visible = not hud.visible
		"slow","normal","fast":
			# 경기 진행은 60틱 기준이므로 초당 실행할 틱 수도 함께 조정한다.
			Engine.time_scale = {"slow":.5,"normal":1.0,"fast":2.0}[id]
			Engine.physics_ticks_per_second = roundi(60*Engine.time_scale)
		"step":
			if phase=="MATCH": return
			frozen = false
			advance_tick()
			frozen = phase!="MATCH"
		"serve","receive","second","deuce","matchpoint":
			if rules.champion>=0: restart()
			rules.server = int(id=="receive")
			rules.second = id=="second"
			if id=="deuce": rules.points = [3,3]
			if id=="matchpoint":
				rules.games = [1,0]
				rules.points = [3,2]
			frozen = false
			next_serve()
		"point","cpu":
			if rules.champion>=0: return
			award_point(int(id=="cpu"))
			if rules.champion<0: next_serve()
		"test":
			panel.testResult(JSON.stringify(preload("../checks.gd").run(athletes)))
		_: return
	publish()

func _input(event):
	if highlight.index>=0 or not drill.is_empty():
		if event is InputEventKey and event.pressed and not event.echo:
			if event.keycode==KEY_ESCAPE: command(["live"])
			if event.keycode==KEY_P: command(["pause"])
			if event.keycode==KEY_R: command(["restart"])
		return
	super(event)

func restart():
	highlight.frames.clear()
	highlight.cursor = 0
	super()

func start_drill(id: String):
	if rules.champion>=0: return
	if drill.is_empty():
		previous_assist = assist
		saved_seed = cpu.state
	drill = id
	drill_result = "타격 준비"
	assist = true
	frozen = false
	next_serve()
	athletes[0].body.position = Vector3(0,0,10.3)
	athletes[1].body.position = Vector3(0,0,-11)
	athletes[0].play("Ready")
	athletes[1].play("Forehand")
	hitter = 1
	rally = 1
	swing = "Forehand"
	plan.power = .5
	plan.steer = Vector2(.24,.15)
	plan.lob = id=="smash"
	strike(Vector3(.8,1.15,-10.7))
	plan.power = 1.0 if id=="power" else .64
	plan.slice = id=="slice"
	plan.lob = id=="lob"
	plan.steer = Vector2(-.67,.08)
	queued = true

func finish_drill():
	assist = previous_assist
	cpu.state = saved_seed
	drill = ""
	frozen = false
	next_serve()

func strike(pos: Vector3):
	super(pos)
	if rules.compare:
		var land := "%.4f cm"%shot.land_cm if shot.land_cm>=0 else "없음"
		comparison = "착지 %s · 최대 %.4f cm · %s"%[land,shot.max_cm,"일치" if shot.same else "판정 차이"]
	if not drill.is_empty() and hitter==0:
		drill_result = "%s · %d km/h"%[athletes[0].body.state,speed]

func resolve():
	if drill.is_empty():
		super()
		return
	drill_result = (drill_result+" · "+shot.result) if hitter==0 else "타격 실패"
	finish_drill()

func advance_tick():
	if not drill.is_empty() and hitter==0:
		queued = false
	if drill.is_empty() and auto_hit and can_strike() and not queued and not held:
		press(true)
		charge = 32
		drag = Vector2(.9 if rally%4==1 else -.9,0) if rally else Vector2.ZERO
		press(false)
	super()
	if phase in ["TOSS","FLIGHT"]: highlight.record(self)

func _process(dt):
	if highlight.index>=0:
		highlight.advance(self,dt/Engine.time_scale)
	if not panel or phase=="ERROR": return
	elapsed += dt/Engine.time_scale
	if elapsed>=.1 or last_phase!=phase:
		elapsed = 0
		publish()

func publish():
	if not panel: return
	last_phase = phase
	if trace.visible:
		var path: PackedVector3Array = shot.path if phase=="FLIGHT" and highlight.index<0 else PackedVector3Array()
		if path!=last_path or prior_compare!=rules.compare:
			prior_compare = rules.compare
			last_path = path
			trace.mesh = null
			if path.size()>1:
				var lines := ImmediateMesh.new()
				var native: bool = shot.get("native",false)
				draw_path(lines,path,native,shot.contact)
				if rules.compare and shot.has("alternate"):
					draw_path(lines,shot.alternate,not native,shot.contact)
				trace.mesh = lines
	var b := court.ball.position
	panel.update(JSON.stringify({
		"phase":phase,"paused":highlight.paused if highlight.index>=0 else frozen,
		"view":court.view,"replay":highlight.index,"frames":highlight.frames.size(),
		"drill":drill,"feedback":drill_result,"nativeReady":native_ready,
		"native":rules.use_native,"compare":rules.compare,"difference":comparison,
		"movement":athletes[0].velocity.length(),"server":rules.server,"second":rules.second,
		"speed":speed,"rally":rally,"tick":timer,"fps":Engine.get_frames_per_second(),
		"player":athletes[0].body.state,"cpu":athletes[1].body.state,"ball":[b.x,b.y,b.z],
		"assist":assist,"auto":auto_hit,"sound":not muted,"trace":trace.visible,
		"hud":hud.visible,"rate":Engine.time_scale,"games":rules.games,
		"points":[rules.score(0),rules.score(1)],"message":message if phase in ["BREAK","MATCH"] else ""
	}))

func draw_path(lines: ImmediateMesh,path: PackedVector3Array,native: bool,contact: int):
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("57dbff" if native else "ffe966")
	lines.surface_begin(Mesh.PRIMITIVE_LINE_STRIP,mat)
	for i in path.size():
		lines.surface_add_vertex(path[i])
		if i==contact: break
	lines.surface_end()
