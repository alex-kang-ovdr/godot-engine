extends SceneTree

var game
var max_rally := 0
var returns := 0
var served := false
var hit := false
var seen := {}
func _initialize(): run.call_deferred()

func key(code,pressed):
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func check(ok: bool, msg: String):
	if not ok:
		printerr("FAILED ",msg)
		quit(1)
		return false
	return true

func capture(title: String):
	await RenderingServer.frame_post_draw
	var dest := ProjectSettings.globalize_path("res://test-results/rally-"+title+".png")
	print("Capture ",title," ",root.get_texture().get_image().save_png(dest))

func check_movement(p) -> bool:
	var start: Vector3 = p.body.position
	var peak := []
	for test in [[2.0,90,2.4],[5.0,72,5.0],[8.0,60,6.0]]:
		p.body.position = start
		p.velocity = Vector3.ZERO
		var goal: Vector3 = start+Vector3.LEFT*test[0]
		var maximum := 0.0
		for tick in 30:
			var before: Vector3 = p.body.position
			p.move_to(goal,p.RUSH,false,test[1]-tick)
			var speed := before.distance_to(p.body.position)*60.0
			if tick==0 and not check(speed>0.0 and speed<1.0,"gradual start"): return false
			maximum = maxf(maximum,speed)
		if not check(absf(maximum-test[2])<.001,"movement tier"): return false
		peak.append(snappedf(maximum,.01))
	p.manual_move(Vector3.RIGHT,false)
	if not check(p.velocity.x<0.0 and p.velocity.x>-6.0,"brake before reversal"): return false
	for tick in 25: p.manual_move(Vector3.RIGHT,false)
	if not check(is_equal_approx(p.velocity.x,5.0),"manual run"): return false
	for tick in 15: p.manual_move(Vector3.ZERO,false)
	if not check(p.velocity.is_zero_approx(),"manual stop"): return false
	p.body.position = start
	print("MOVE peak m/s ",peak," reversal and stop OK")
	return true

func run():
	var rules = load("res://examples/tennis/singles.gd").new()
	for i in 3:
		rules.award(0)
		rules.award(1)
	if not check(rules.score(0)=="40" and rules.award(1)=="ADVANTAGE" and rules.award(0)=="DEUCE" and rules.award(0)=="GAME","deuce"): return
	if not check(rules.server==1 and rules.games==[1,0],"server"): return
	for j in 4: rules.award(1)
	rules.award(0)
	if not check(rules.server==1 and rules.box==1,"decider server"): return
	rules.award(1)
	if not check(rules.server==0 and rules.box==-1,"decider box"): return
	game = load("res://examples/tennis/main.gd").new()
	root.add_child(game)
	game.cpu.seed = 533
	if not check(game.phase=="READY","start"): return
	for result in preload("res://examples/tennis/checks.gd").run(game.athletes):
		if not check(result[1],result[0]): return
	if not check_movement(game.athletes[0]): return
	var render := "--shots" in OS.get_cmdline_user_args()
	for i in 4: await physics_frame
	if render:
		if game.frozen: game.toggle_pause()
		await process_frame
		await capture("serve")
	key(KEY_P,true)
	var old = game.timer
	for i in 3: await physics_frame
	if not check(game.frozen and game.timer==old,"pause"): return
	key(KEY_P,false)
	key(KEY_P,true)
	key(KEY_P,false)
	if not render:
		for attempt in 2:
			key(KEY_UP,true)
			key(KEY_SPACE,true)
			for t in 24: await physics_frame
			key(KEY_SPACE,false)
			key(KEY_UP,false)
			for t in 260:
				await physics_frame
				if game.phase=="BREAK": break
			if not check(game.phase=="BREAK" and game.rules.second==(attempt==0),"serve fault"): return
			if attempt==0:
				for t in 90: await physics_frame
		if not check(game.reason=="DOUBLE FAULT" and game.rules.points==[0,1],"double fault point"): return
		print("FAULT, SECOND SERVE, DOUBLE FAULT ",game.rules.points)
		key(KEY_R,true)
		key(KEY_R,false)
		game.cpu.seed = 533
	for i in 19000:
		await physics_frame
		if render and game.frozen: game.toggle_pause()
		max_rally = maxi(max_rally,game.rally)
		if game.phase=="TOSS" and game.timer==90 and render and not served:
			served = true
			await capture("toss")
		if game.phase=="FLIGHT" and game.timer==26 and game.rally>=2 and render and not hit:
			hit = true
			await capture("rally")
			await finish_render()
			return
		if game.phase=="BREAK" and game.timer==1:
			print(game.message," ",game.reason," ",game.rules.games," ",game.rules.points," rally ",game.rally)
		if game.can_strike() and not game.queued:
			if not game.held:
				key(KEY_LEFT,returns%2==0)
				key(KEY_RIGHT,returns%2!=0)
				key(KEY_SHIFT,returns%4==2 or (game.swing=="Backhand" and not seen.has("BackSlice")))
				key(KEY_CTRL,returns%5==1)
				key(KEY_SPACE,true)
				if game.hitter==1: returns += 1
			elif game.charge>=32:
				key(KEY_SPACE,false)
				for k in [KEY_LEFT,KEY_RIGHT,KEY_SHIFT,KEY_CTRL]: key(k,false)
		for p in game.athletes:
			seen[p.body.state] = true
		if game.phase=="MATCH":
			print("RESULT ",game.rules.games," max rally ",max_rally," states ",seen," ticks ",i)
			if not check(game.rules.games.max()==2 and max_rally>=3 and seen.has_all(game.Player.REQUIRED_STATES) and game.rules.champion==0,"playable match"): return
			key(KEY_SPACE,true)
			if not check(game.phase=="READY" and game.rules.games==[0,0],"restart"): return
			# 플레이어가 서브만 넣고 리턴하지 않으면 CPU가 승리해야 한다.
			for t in 8000:
				await physics_frame
				if game.phase=="READY" and game.hitter==0:
					key(KEY_SPACE,true)
					key(KEY_SPACE,false)
				if game.phase=="MATCH": break
			if not check(game.rules.champion==1,"CPU win"): return
			print("NO RETURNS ",game.rules.games," CPU WINS")
			quit()
			return
	printerr("Timeout ",game.phase," ",game.rally," ",game.rules.points)
	quit(1)

func finish_render():
	game.set_physics_process(false)
	for audio in game.sounds.values(): audio.stop()
	await create_timer(.2).timeout
	quit()
