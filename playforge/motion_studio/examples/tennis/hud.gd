extends Control

var game
const DARK = Color("09192ff5")
const TEXT = Color("f2f8ff")
const LIME = Color("d5fc4d")
const SOFT = Color("acc7d9")
var font := ThemeDB.fallback_font

func panel(x,y,w,h,col := DARK):
	var style := StyleBoxFlat.new()
	style.bg_color = col
	style.set_corner_radius_all(9)
	draw_style_box(style,Rect2(x,y,w,h))

func label(x,y,s,sz := 15,c := TEXT,center := false):
	var width := font.get_string_size(str(s),HORIZONTAL_ALIGNMENT_LEFT,-1,sz).x if center else 0.0
	draw_string(font,Vector2(round(x-width*.5),y),str(s),HORIZONTAL_ALIGNMENT_LEFT,-1,sz,c)

func _process(_delta): queue_redraw()

func _draw():
	var w := size.x
	var h := size.y
	var cx := w*.5
	var r = game.rules
	panel(24,24,239,119)
	label(42,48,"R A L L Y  O N",14,LIME)
	if game.native_ready: label(151,48,"B" if r.use_native else "A",12,SOFT,true)
	label(183,48,"G",12,SOFT,true)
	label(228,48,"PTS",12,SOFT,true)
	for i in 2:
		var y := 77+i*37
		draw_line(Vector2(40,y-18),Vector2(247,y-18),Color("304259"),1)
		if r.server==i: draw_circle(Vector2(48,y),4,LIME)
		label(65,y+6,"YOU" if i==0 else "CPU",17)
		label(183,y+6,r.games[i],17,SOFT,true)
		label(228,y+7,r.score(i),20,LIME,true)
	panel(w-262,24,180,50)
	label(w-247,55,"RALLY  %02d"%game.rally,14)
	label(w-163,55,"%d km/h"%game.speed if game.speed else "SINGLES",14,LIME)
	panel(w-74,24,50,50)
	if game.frozen: label(w-49,56,"▶",18,LIME,true)
	else:
		for i in [-1,1]: draw_rect(Rect2(w-51+i*4,41,4,16),TEXT)
	if game.phase in ["MATCH","BREAK"] or game.frozen:
		panel(cx-159,h*.36-54,318,103)
		label(cx,h*.36-4,"PAUSED" if game.frozen else game.message,30,LIME,true)
		var sub: String = game.reason
		if game.phase=="MATCH": sub = "%d  –  %d     /     SPACE TO PLAY AGAIN"%r.games
		elif game.message=="FAULT": sub += "   /   SECOND SERVE"
		if game.frozen: sub = "P   RESUME      /      R   RESTART"
		label(cx,h*.36+26,sub,14,TEXT,true)
	var prompt := "GET READY"
	if game.phase=="READY":
		prompt = ("SECOND SERVE" if r.second else "YOUR SERVE") if game.hitter==0 else "CPU SERVES"
	elif game.phase=="TOSS": prompt = "SERVE"
	elif game.can_strike(): prompt = "RETURN" if not game.queued else "SHOT SET"
	elif game.phase=="FLIGHT": prompt = "IN PLAY"
	if game.phase not in ["MATCH","BREAK"] and not game.frozen:
		var action := "HOLD SPACE OR DRAG" if game.can_strike() else "ARROWS TO AIM"
		if game.held: action = "RELEASE TO HIT"
		if game.queued and game.hitter==1: action = "LOB" if game.plan.lob else ("SLICE" if game.plan.slice else "DRIVE")
		if game.can_strike() and game.hitter==1 and game.swing=="Smash": prompt = "SMASH"
		panel(cx-181,h-83,362,54)
		label(cx-109,h-51,prompt,14,LIME,true)
		label(cx+65,h-51,action,14,TEXT,true)
		if game.held or game.queued:
			draw_rect(Rect2(cx-168,h-40,336,4),Color("3a5164"))
			draw_rect(Rect2(cx-168,h-40,336*game.plan.power,4),LIME)
	if w>=1000:
		panel(24,h-71,208,42)
		label(39,h-44,"M   AUTO MOVE   "+("ON" if game.assist else "OFF"),14,LIME)
		panel(w-315,h-71,291,42)
		label(w-300,h-44,"WASD  MOVE    SHIFT  SLICE    CTRL  LOB",13)
