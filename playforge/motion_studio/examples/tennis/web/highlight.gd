extends RefCounted

# 최근 6초만 보관한다. 경기 상태 머신은 정지시키고 재생기만 샘플링한다.
const CAPACITY = 360
var frames := []
var cursor := 0
var index := -1
var paused := false
var saved := {}
var was_frozen := false
var show_hud := true
var clock := 0.0

func snapshot(game) -> Dictionary:
	var poses := []
	for p in game.athletes:
		poses.append([p.body.position,p.body.playback.get_current_node(),p.body.playback.get_current_play_position()])
	return {"ball":game.court.ball.position,"poses":poses}

func record(game):
	if frames.size()<CAPACITY: frames.append(snapshot(game))
	else: frames[cursor] = snapshot(game)
	cursor = (cursor+1)%CAPACITY

func start(game):
	if frames.is_empty(): return
	if index<0:
		saved = snapshot(game)
		saved.aim = game.court.aim.visible
		saved.landing = game.court.landing.visible
		was_frozen = game.frozen
		show_hud = game.hud.visible
		game.frozen = true
		game.hud.hide()
		game.court.aim.hide()
		game.court.landing.hide()
	index = 0
	clock = 0
	paused = false
	display(game)

func display(game):
	var frame: Dictionary = frames[(cursor+index)%frames.size()]
	for i in 2:
		var p = game.athletes[i]
		var pose: Array = frame.poses[i]
		p.body.position = pose[0]
		var player: AnimationPlayer = p.body.get_node("AnimationPlayer")
		if player.has_animation(pose[1]):
			if player.assigned_animation!=pose[1]: player.play(pose[1])
			player.seek(pose[2],true)
			player.pause()
	game.court.show_ball(frame.ball,PackedVector3Array(),0)
	game.court.follow(frame.poses[0][0],index==0)

func advance(game,delta: float):
	if paused: return
	clock += delta*30.0
	if clock<1.0: return
	var next := index+int(clock)
	clock -= int(clock)
	if next>=frames.size():
		stop(game)
		return
	index = next
	display(game)

func stop(game):
	if index<0: return
	index = -1
	for i in 2:
		var p = game.athletes[i]
		p.body.position = saved.poses[i][0]
		p.body.get_node("AnimationPlayer").stop(true)
		p.body.tree.advance(0)
	game.court.show_ball(saved.ball,game.shot.path if game.phase=="FLIGHT" else PackedVector3Array(),game.timer if game.phase=="FLIGHT" else 0)
	game.court.aim.visible = saved.aim
	game.court.landing.visible = saved.landing
	game.court.follow(saved.poses[0][0],true)
	game.hud.visible = show_hud
	game.frozen = was_frozen
