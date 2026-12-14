extends RefCounted

const Ball = preload("res://addons/ball_simulator/ball_simulator.gd")
var use_native := false
var compare := false

const LINE = 4.115
const BASE = 11.89
const SERVICE = 6.4
const R = 0.033
const HZ = 60.0
var games := [0,0]
var points := [0,0]
var server := 0
var box := 1
var second := false
var champion := -1

func score(i: int) -> String:
	if points.min() >= 3:
		return "AD" if points[i] > points[1-i] else "40"
	return ["0","15","30","40"][points[i]]

func award(i: int) -> String:
	second = false
	points[i] += 1
	if points[i] >= 4 and (points[i]-points[1-i] >= 2 or points[i] >= 5):
		games[i] += 1
		points = [0,0]
		box = 1
		server = 1-server
		if games[i] == 2:
			champion = i
			return "MATCH"
		return "GAME"
	if games.min() == 1:
		server = 1-server
		if (points[0]+points[1])%2 == 0: box *= -1
	else: box *= -1
	if points.min() >= 3:
		return "DEUCE" if points[0]==points[1] else "ADVANTAGE"
	return "POINT"

func inside(p: Vector3, direction: int, serve: bool) -> bool:
	if p.z*direction <= 0 or absf(p.x)>LINE+2*R: return false
	if serve: return absf(p.z)<=SERVICE+2*R and p.x*direction*box >= -2*R
	return absf(p.z)<=BASE+2*R

# BallSimulator의 cm 단위를 m로 바꿔 매 틱마다 항력, 중력, 회전력을 적용한다.
class Flight:
	var p: Vector3
	var v: Vector3
	var rpm: Vector3
	func _init(pos: Vector3,velocity: Vector3,spin: Vector3):
		p = pos
		v = velocity
		rpm = spin
	func tick():
		var drag := -v*v.length()
		v += (drag*0.045+Vector3.DOWN*9.8)/HZ
		if rpm.length_squared()>10000:
			v += rpm.cross(drag)*(0.00001/HZ)
			rpm *= 0.98
		p += v/HZ
	func bounce():
		# 서버 튜닝값이 없어 GameTuningDB.cpp 주석에 기록된 계수를 사용한다.
		var transfer := v.cross(Vector3.UP)*100*1.2*0.8*0.85
		var slip := Vector3.UP.cross(rpm-transfer)
		v.y = -v.y
		v -= Vector3.UP*v.y*0.015+v*0.15
		v += slip*0.8*0.29*0.01
		rpm = rpm*0.2+transfer

func shoot(start: Vector3,target: Vector3,ticks: int,spin: float,serve: bool) -> Dictionary:
	var direction := 1 if start.z<0 else -1
	var t := ticks/HZ
	var speed := (target-start)/t*1.6 + Vector3.UP*4.9*t
	var axis := Vector3.RIGHT*direction*spin
	for i in 9:
		var test := Flight.new(start,speed,axis)
		for j in ticks: test.tick()
		speed += (target-test.p)*1.55/t
	var result := simulate(start,speed,axis,serve,use_native)
	result.native = use_native
	if compare:
		var other := simulate(start,speed,axis,serve,not use_native)
		var error := 0.0
		for i in mini(result.path.size(),other.path.size()):
			error = maxf(error,result.path[i].distance_to(other.path[i]))
		result.alternate = other.path
		result.max_cm = error*100.0
		result.land_cm = result.path[result.land].distance_to(other.path[other.land])*100.0 if result.land>=0 and other.land>=0 else -1.0
		result.same = result.result==other.result and result.land==other.land and result.contact==other.contact and result.path.size()==other.path.size()
	return result

func reference_path(start: Vector3,speed: Vector3,axis: Vector3) -> PackedVector3Array:
	var direction := 1 if start.z<0 else -1
	var f := Flight.new(start,speed,axis)
	var path := PackedVector3Array([start])
	var bounced := false
	for frame in range(1,260):
		var old := f.p
		f.tick()
		if old.z*direction<0 and f.p.z*direction>=0:
			var at_net := old.lerp(f.p,-old.z/(f.p.z-old.z))
			var height := 0.914+0.156*absf(at_net.x)/6.325
			if at_net.y<height-R:
				path.append(at_net)
				break
			if at_net.y<=height+R:
				f.v *= 0.82
				f.v.y = 1.1
		if f.p.y<=R+0.0002 and f.v.y<0:
			f.p = old.lerp(f.p,clampf((old.y-R)/(old.y-f.p.y),0,1))
			f.p.y = R
			path.append(f.p)
			if bounced: break
			bounced = true
			f.bounce()
			continue
		path.append(f.p)
	return path

# 두 경로에 같은 코트 경계와 타점 판정을 적용한다.
func simulate(start: Vector3,speed: Vector3,axis: Vector3,serve: bool,native: bool) -> Dictionary:
	var direction := 1 if start.z<0 else -1
	var path := Ball.simulate(start,speed,axis) if native else reference_path(start,speed,axis)
	var out := {"path":path,"speed":roundi(speed.length()*3.6),"land":-1,"contact":-1,"result":"WINNER"}
	var tape := false
	for frame in range(1,path.size()):
		var p := path[frame]
		var old := path[frame-1]
		if old.z*direction<0 and p.z*direction>=-.00001 and p.z!=old.z:
			var net := old.lerp(p,-old.z/(p.z-old.z))
			var height := .914+.156*absf(net.x)/6.325
			if net.y<height-R:
				out.result = "NET"
				break
			tape = net.y<=height+R
		if is_equal_approx(p.y,R) and old.y>p.y:
			if out.land>=0: break
			out.land = frame
			if not inside(p,direction,serve): out.result = "OUT"
			elif serve and tape: out.result = "LET"
			if out.result!="WINNER":
				path.resize(frame+1)
				break
		if out.land>0 and out.contact<0 and frame>=out.land+8 and (p.y>=0.76 or p.y<=old.y or absf(p.z)>12.6):
			out.contact = frame
	return out
