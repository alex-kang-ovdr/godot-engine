@tool
extends RefCounted

# 표시 이름과 별개로 저장하는 ID를 전이와 애니메이션 라이브러리에서 공유한다.
const CONDITIONS = ["always","idle","walking","running","jumping","landed","grounded","airborne","finished","speed_above","event"]
const DEFAULTS = ["Idle","Walk","Run","Jump"]
const VIEW = {
	"fixed":["카메라 고정",0.0,0,1],
	"yaw":["시작 방위각 (°)",0.0,-180,180],"pitch":["시작 고도각 (°)",10.3132,-85,85],
	"range":["카메라 거리 (m)",4.25,1.7,100],"height":["주시 높이 (m)",1.16,-10,10],
	"angle":["시야각 (°)",45.0,10,120],"near":["근거리 (m)",0.05,0.01,5],"far":["원거리 (m)",4000.0,10,10000]}
const KEYS = ["A","B","C","D","E","F","G","H","I","J","K","L","M","N","O","P","Q","R","S","T","U","V","W","X","Y","Z","0","1","2","3","4","5","6","7","8","9","Space","Shift","Ctrl","Alt","Left","Right","Up","Down","RMB"]
const ACTIONS = {"forward":"앞으로","back":"뒤로","left":"왼쪽","right":"오른쪽","jump":"점프 / 오르기","walk":"걷기","turn_left":"시점 왼쪽","turn_right":"시점 오른쪽","sprint":"질주","crouch":"앉기 / 구르기","ragdoll":"래그돌 / 기상","camera":"카메라 전환","aim":"조준","face_view":"시점 기준 회전","face_move":"이동 기준 회전"}
const BASIC = {"forward":["W"],"back":["S"],"left":["A"],"right":["D"],"walk":["Shift"],"jump":["Space"],"turn_left":["Left"],"turn_right":["Right"]}
const ADVANCED = {"forward":["W","Up"],"back":["S","Down"],"left":["A","Left"],"right":["D","Right"],"jump":["Space"],"sprint":["Shift"],"walk":["Ctrl"],"crouch":["Alt"],"ragdoll":["X"],"camera":["C"],"aim":["RMB"],"face_view":["1"],"face_move":["2"]}
# 화면 이름, 기본값, 하한, 상한
const SETTINGS = {
	"double_tap":["두 번 누르기 (초)",0.3,0.05,1.0],"hold":["시점 길게 누르기 (초)",0.35,0.05,2.0],
	"reach":["장애물 탐지 거리 (m)",0.87,0.1,3.0],"low":["최소 높이 (m)",0.35,0.01,3.0],
	"split":["낮은 / 높은 턱 경계 (m)",1.35,0.1,4.0],"high":["최대 높이 (m)",2.35,0.2,5.0],
	"slope":["바닥 법선 Y 최솟값",0.8,0.1,1.0],"recovery":["기상 탐지 거리 (m)",0.96,0.1,3.0],
	"fov":["3인칭 시야각 (°)",56.0,25.0,120.0],"first_fov":["1인칭 시야각 (°)",68.0,25.0,120.0],
	"shoulder":["어깨 오프셋 (m)",0.42,0.0,1.5],"zoom":["조준 거리 (m)",1.7,0.3,8.0],
	"distance":["카메라 거리 (m)",4.5,1.7,9.0],"accel":["가속도 (m/s²)",30.0,0.1,100.0]}
const PHYSICS_MODES = ["motion","launch","fall","ragdoll","recover","climb","roll","once"]

static func initial() -> Dictionary:
	var doc := {"version":1,"revision":0,"start":"Idle","nodes":{},"edges":{},"variables":{}}
	for i in DEFAULTS.size():
		var key: String = DEFAULTS[i]
		doc.nodes[key] = {"name":key,"x":40+i%2*250,"y":50+floori(i/2.0)*195}
		doc.edges["to"+key] = {"from":"*","to":key,"when":["idle","walking","running","jumping"][i],
			"priority":10 if i==3 else 0,"blend":0.08 if i==3 else 0.15,"value":0.0}
	return doc

static func valid_id(id) -> bool:
	return id is String and id.length()<=60 and id.is_valid_ascii_identifier() and id not in ["Start","End","RESET"]

static func number(v,low,high) -> bool:
	return (v is int or v is float) and is_finite(v) and v>=low and v<=high

static func valid_edit(a: Dictionary) -> bool:
	var op = a.get("op")
	if op=="controls":
		if a.size()!=3 or not a.get("keys") is Dictionary or not a.get("settings") is Dictionary: return false
		var used := {}
		for action in a["keys"]:
			var pair = a["keys"][action]
			if not ACTIONS.has(action) or not pair is Array or pair.size()>2: return false
			for key in pair:
				if key not in KEYS or used.has(key): return false
				used[key] = true
		if a.settings.is_empty(): return true
		var schema: Dictionary = VIEW if a.settings.has("yaw") else SETTINGS
		if a.settings.size()!=schema.size(): return false
		for field in schema:
			if not number(a.settings.get(field),schema[field][2],schema[field][3]): return false
		if schema==VIEW: return a.settings.fixed==0 or a.settings.fixed==1
		return a.settings.low<a.settings.split and a.settings.split<a.settings.high
	if op=="bones":
		return a.size()==2 and a.get("mapping") is Dictionary and a.mapping.size()<=256 and a.mapping.keys().all(func(k): return k is String and a.mapping[k] is String and a.mapping[k].length()<=120)
	if op=="clear": return a.size()==1
	if op=="rig":
		return a.size()==6 and ["left","right","torso"].all(func(k): return a.get(k) is String and a[k].length()<=120) and number(a.get("height"),0,0.5) and number(a.get("weight"),0,1)
	if op=="impulse": return a.size()==2 and number(a.get("value"),-10,10)
	if not valid_id(a.get("id")): return false
	match op:
		"playback":
			return a.size()==5 and a.get("loop") is bool and number(a.get("speed"),-1,100) and (a.speed==-1 or a.speed>=0) and number(a.get("launch"),0,50)
		"physics":
			return a.size()==6+int(a.has("ccd"))+int(a.has("friction"))+int(a.has("drive"))+int(a.has("damping")) and a.get("ccd",false) is bool and a.get("mode") in PHYSICS_MODES and number(a.get("gravity"),0.1,100) and number(a.get("speed"),0,100) and number(a.get("launch"),0,50) and number(a.get("friction",1.0),0,1) and number(a.get("drive",0.0),0,3) and number(a.get("damping",0.1),0,60)
		"variable":
			return a.size()==4 and a.get("name") is String and not a.name.strip_edges().is_empty() and a.name.length()<=60 and a.get("value") is bool
		"set_flag": return a.size()==3 and a.get("value") is bool
		"erase_flag": return a.size()==2
		"duplicate":
			return a.size()==3 and valid_id(a.get("from")) and a.id!=a.from
		"blend":
			if a.size()!=4 or a.get("mode") not in ["off","speed","direction"] or not a.get("clips") is Array: return false
			if a.clips.size()!={"off":0,"speed":2,"direction":4}[a.mode]: return false
			return a.clips.all(func(v): return valid_id(v))
		"layer":
			return a.size()==6 and valid_id(a.get("clip")) and a.get("bone") is String and a.bone.length()<=120 and number(a.get("weight"),0,1) and a.get("additive") is bool
		"state","move":
			if not number(a.get("x"),-20000,20000) or not number(a.get("y"),-20000,20000): return false
			if op=="move": return a.size()==4
			return a.size()==5 and a.get("name") is String and not a.name.strip_edges().is_empty() and a.name.length()<=60 and not "\n" in a.name
		"remove","unlink","start": return a.size()==2
		"link":
			var condition = a.get("when")
			if a.has("key") and (condition!="event" or a.key not in KEYS): return false
			if not condition is String: return false
			if not condition in CONDITIONS and not (condition.begins_with("flag:") and valid_id(condition.trim_prefix("flag:"))) and not (condition.begins_with("sensor:") and valid_id(condition.trim_prefix("sensor:"))) and not (condition.get_slice(":",0) in ["held","pressed","released"] and condition.count(":")==1 and ACTIONS.has(condition.get_slice(":",1))): return false
			return a.size()==8+int(a.has("key")) and (a.get("from")=="*" or valid_id(a.get("from"))) and valid_id(a.get("to")) and a.from!=a.to and number(a.get("priority"),-999,999) and a.priority==floor(a.priority) and number(a.get("blend"),0,5) and number(a.get("value"),0,100)
	return false

static func edit(doc: Dictionary,a: Dictionary) -> String:
	if not valid_edit(a): return "그래프 명령을 확인하세요."
	var id: String = a.get("id","")
	var nodes: Dictionary = doc.nodes
	var edges: Dictionary = doc.edges
	match a.op:
		"controls":
			doc.controls = a["keys"].duplicate(true)
			doc.settings = a.settings.duplicate()
		"bones": doc.bones = a.mapping.duplicate()
		"playback":
			if not nodes.has(id): return "재생 설정을 적용할 상태를 선택하세요."
			nodes[id].playback = {"loop":a.loop,"speed":a.speed,"launch":a.launch}
		"physics":
			if not nodes.has(id): return "물리 설정을 적용할 상태를 선택하세요."
			nodes[id].physics = {"mode":a.mode,"speed":float(a.speed),"launch":float(a.launch),"gravity":float(a.gravity)}
			if a.mode=="ragdoll":
				for field in ["friction","drive","damping","ccd"]:
					if a.has(field): nodes[id].physics[field] = a[field]
		"variable":
			if not doc.has("variables"): doc.variables = {}
			if not doc.variables.has(id) and doc.variables.size()>=128: return "변수는 128개까지 사용할 수 있습니다."
			doc.variables[id] = {"name":a.name.strip_edges(),"value":a.value}
		"erase_flag":
			if edges.values().any(func(e): return e.when=="flag:"+id): return "전이에서 참조 중인 변수입니다."
			if not doc.get("variables",{}).erase(id): return "변수가 없습니다."
		"set_flag": return "플레이 중에만 값을 변경할 수 있습니다."
		"duplicate":
			if not nodes.has(a.from) or nodes.has(id) or nodes.size()>=256: return "복제 대상이나 ID를 확인하세요."
			var copied: Dictionary = nodes[a.from].duplicate(true)
			copied.name = copied.name.left(55)+" 복제"
			copied.x = clampf(copied.x+45,-20000,20000)
			copied.y = clampf(copied.y+100,-20000,20000)
			nodes[id] = copied
		"rig": doc.rig = a.duplicate()
		"impulse": return "충격은 플레이 중에만 전달합니다."
		"blend":
			if not nodes.has(id) or not a.clips.all(func(k): return nodes.has(k)): return "블렌드 상태를 확인하세요."
			if a.mode=="off": nodes[id].erase("blend")
			else: nodes[id].blend = {"mode":a.mode,"clips":a.clips.duplicate()}
		"layer":
			if not nodes.has(id) or not nodes.has(a.clip): return "레이어 상태를 확인하세요."
			if a.weight==0: nodes[id].erase("layer")
			else: nodes[id].layer = {"clip":a.clip,"bone":a.bone,"weight":a.weight,"additive":a.additive}
		"clear":
			nodes.clear()
			edges.clear()
			doc.erase("rig")
			for field in ["controls","settings","bones"]: doc.erase(field)
			doc.variables = {}
			doc.start = ""
		"state":
			if not nodes.has(id) and nodes.size()>=256: return "상태는 최대 256개입니다."
			if not nodes.has(id): nodes[id] = {}
			nodes[id].merge({"name":a.name.strip_edges(),"x":float(a.x),"y":float(a.y)},true)
			if not doc.start: doc.start = id
		"link":
			if a.when.begins_with("flag:") and not doc.get("variables",{}).has(a.when.trim_prefix("flag:")): return "연결할 변수가 없습니다."
			if not nodes.has(a.to) or (a.from!="*" and not nodes.has(a.from)): return "연결 대상이 없습니다."
			if not edges.has(id) and edges.size()>=1024: return "전이는 최대 1,024개입니다."
			edges[id] = {"from":a.from,"to":a.to,"when":a.when,"priority":int(a.priority),"blend":float(a.blend),"value":float(a.value)}
			if a.has("key"): edges[id].key = a.key
		"unlink":
			if not edges.erase(id): return "삭제할 전이가 없습니다."
		_:
			if not nodes.has(id): return "지정한 상태가 없습니다."
			match a.op:
				"move":
					nodes[id].x = float(a.x)
					nodes[id].y = float(a.y)
				"start": doc.start = id
				"remove":
					for key in nodes:
						if key==id: continue
						if id in nodes[key].get("blend",{}).get("clips",[]) or nodes[key].get("layer",{}).get("clip")==id: return "참조 중인 블렌드 또는 레이어를 먼저 해제하세요."
					nodes.erase(id)
					for key in edges.keys():
						if edges[key].from==id or edges[key].to==id: edges.erase(key)
					if doc.start==id: doc.start = "" if nodes.is_empty() else nodes.keys()[0]
	doc.revision += 1
	return ""

static func unreachable(doc: Dictionary) -> Array:
	var seen := {doc.start:true}
	var queue := [doc.start,"*"]
	while queue.size():
		var id = queue.pop_back()
		for e in doc.edges.values():
			if e.from==id and not seen.has(e.to):
				seen[e.to] = true
				queue.append(e.to)
	return doc.nodes.keys().filter(func(id): return not seen.has(id))

static func evaluate(doc: Dictionary,current: String,facts: Dictionary,trace: Variant = null) -> Dictionary:
	var best := {}
	for id in doc.edges:
		var e: Dictionary = doc.edges[id]
		if e.from!="*" and e.from!=current: continue
		var actual = facts.get(e.when)
		var passed: bool = actual is bool and actual
		if e.when=="speed_above": passed = actual!=null and actual>e.value
		if e.when=="event":
			passed = actual==id or (e.has("key") and facts.has("key:"+e.key))
			if passed: actual = id
		if trace != null:
			trace.append({"id":id,"condition":e.when,"actual":actual,"expected":e.value if e.when=="speed_above" else id if e.when=="event" else true,"passed":passed,"priority":e.priority,"target":e.to})
		if passed and (best.is_empty() or e.priority>best.priority):
			best = {"id":id,"to":e.to,"priority":e.priority,"blend":e.blend}
	return best
