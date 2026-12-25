extends RefCounted

const Singles = preload("singles.gd")
const Player = preload("player.gd")

static func run(athletes: Array) -> Array:
	var r := Singles.new()
	var checks := []
	var net := r.shoot(Vector3(0,.43,11),Vector3(0,.033,-11),30,200,false)
	checks.append(["네트 충돌",net.result=="NET"])
	var fault := r.shoot(Vector3(1.5,2.6,12.5),Vector3(2,.033,-5.6),58,120,true)
	checks.append(["서브 구역",fault.result=="OUT"])
	checks.append(["단식 경계",r.inside(Vector3(4.115,0,-11.89),-1,false) and not r.inside(Vector3(4.3,0,-10),-1,false)])
	r.points = [3,3]
	checks.append(["듀스",r.award(0)=="ADVANTAGE" and r.award(1)=="DEUCE" and r.award(0)=="GAME"])
	checks.append(["서버 교대",r.server==1])
	checks.append(["선수 모션",athletes.all(func(a): return a.body.ready_to_play() and a.body.graph.nodes.has_all(Player.REQUIRED_STATES))])
	return checks
