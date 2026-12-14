extends RefCounted

const Singles = preload("singles.gd")

var steer := Vector2.ZERO
var power := 0.0
var slice := false
var lob := false

func reset():
	steer = Vector2.ZERO
	power = 0.0
	slice = false
	lob = false

func aim(keys: Vector2, drag: Vector2, charge: int, returning: bool, want_lob: bool, want_slice: bool, locked_swing: String):
	steer = (keys+drag).clamp(Vector2(-1,-1),Vector2.ONE)
	power = clampf(charge/45.0,.12,1.0)
	lob = returning and want_lob
	slice = returning and not lob and (want_slice or drag.y>.48)
	if not locked_swing.is_empty():
		slice = locked_swing in ["Slice","BackSlice"]
		if slice or locked_swing=="Smash": lob = false

func cpu_serve(cpu: RandomNumberGenerator):
	steer = Vector2(cpu.randf_range(-.9,.9),cpu.randf_range(-.45,.5))
	power = cpu.randf_range(.32,.85)

func cpu_return(cpu: RandomNumberGenerator, serve: bool, swing: String, rally: int, destination_x: float, opponent_x: float):
	var bias := -signf(opponent_x)
	steer = Vector2(clampf(cpu.randf_range(-.82,.82)+bias*.31,-.91,.91),cpu.randf_range(-.75,.9))
	power = cpu.randf_range(.25,.94)
	lob = not serve and swing!="Smash" and cpu.randf()<.16
	# 긴 랠리와 코너 수비에서는 CPU의 방향 오차가 커진다.
	var spread := .06+minf(.35,rally*.023)+.04*absf(destination_x)
	steer += Vector2(cpu.randf_range(-spread,spread),cpu.randf_range(-spread,spread))

func target(player: int, box: int, serve: bool, player_x: float) -> Vector3:
	var side := 1-2*player
	if serve:
		return Vector3(-box*side*(2.16-steer.x*box*1.96),Singles.R,-side*(5.45-steer.y*1.1))
	var x := steer.x*3.79
	if absf(steer.x)<.05: x = -player_x*.32
	return Vector3(x,Singles.R,-side*(9.15-steer.y*2.45))

func launch(rules: Singles, pos: Vector3, goal: Vector3, serve: bool, overhead: bool) -> Dictionary:
	var ticks := roundi((60-15*power) if serve else (81-19*power+int(slice)*11))
	if not serve:
		ticks += roundi((absf(pos.z-goal.z)-20)*1.45)
		ticks = maxi(56,ticks)
		if lob: ticks = 126
		elif overhead: ticks = maxi(41,ticks-14)
	var shot: Dictionary = rules.shoot(pos,goal,ticks,(-650 if slice else 820) if not serve else 180,serve)
	if lob and shot.land>0 and shot.contact>0:
		for t in range(shot.land-1,0,-1):
			if shot.path[t].y>=2.55 and absf(shot.path[t].z)>2 and shot.path[t].z*goal.z>0:
				shot.contact = t
				break
	return shot
