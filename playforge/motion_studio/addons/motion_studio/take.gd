@tool
extends RefCounted

const DIR = "res://Maps/Takes/"
var frames := []
var header := {}
var actor
var rig: Skeleton3D
var recording := false
var steps := []
var input_log := []
var replaying := false
var cancel := false

func begin(builder):
	steps = []
	input_log = []
	actor = builder.actor
	rig = actor.get_node(builder.skeleton_path)
	frames.clear()
	header = {"version":1,"engine":Engine.get_version_info().string,"rate":Engine.physics_ticks_per_second,
		"asset":builder.folder.get_file(),"bindings":builder.bindings.duplicate(),"graph":actor.graph.duplicate(true),
		"origin":vec(actor.position),"bones":[],"run_speed":actor.run_speed,"walk_speed":actor.walk_speed}
	header.skeleton = builder.skeleton_path
	if builder is Object and "asset_hashes" in builder:
		header.hashes = builder.asset_hashes.duplicate()
	if actor.modifier: actor.modifier.capture = true
	for i in rig.get_bone_count(): header.bones.append(rig.get_bone_name(i))
	recording = true

func attach_inputs(studio):
	input_log = studio.input_log
	header.initial = studio.simulation.actor
	header.camera = studio.simulation.camera
	header.commands = []

static func vec(p: Vector3) -> Array:
	return [p.x,p.y,p.z]

func sample():
	if not recording or not is_instance_valid(actor) or not actor.running or actor.paused or actor.tick==0: return
	if frames and frames[-1].tick==actor.tick: return
	var pose := PackedFloat32Array()
	var in_ragdoll: bool = ("physical" in actor and actor.physical != null and not actor.physical.bodies.is_empty())
	if not in_ragdoll and actor.modifier and actor.modifier.active and actor.modifier.pose.size()==rig.get_bone_count()*7:
		pose = actor.modifier.pose
	for i in (0 if pose.size() else rig.get_bone_count()):
		var q := rig.get_bone_pose_rotation(i).normalized()
		var p := rig.get_bone_pose_position(i)
		pose.append_array([p.x,p.y,p.z,q.x,q.y,q.z,q.w])
	var frame := {"tick":actor.tick,"position":vec(actor.position),"yaw":actor.rotation.y,"state":actor.state,
		"keys":actor.inputs.keys(),"revision":actor.applied_revision,"pose":pose,"failed":[]}
	var node_def: Dictionary = actor.graph.nodes.get(actor.state, {})
	frame.clip = str(header.get("bindings", {}).get(actor.state, actor.state))
	frame.state_time = actor.state_time
	frame.ragdoll = in_ragdoll
	if node_def.has("script") and not node_def.script.is_empty():
		frame.script_hook = ", ".join(node_def.script.values())
	if node_def.has("blend"):
		frame.blend_mode = str(node_def.blend.get("mode", ""))
	if node_def.has("layer"):
		frame.layer_clip = str(node_def.layer.get("clip", ""))
	if actor.last_result and actor.last_result[0] == actor.tick:
		var trace: Dictionary = actor.inspect_frame(actor.last_result)
		frame.winner = trace.winner
		if trace.event:
			frame.event = trace.event
		if not trace.weights.is_empty():
			frame.weights = trace.weights.duplicate()
		frame.travel = trace.travel
		for test in trace.conditions:
			if not test.passed: frame.failed.append(test.id)
	frames.append(frame)
	if frames.size()>=1800: recording = false

func save_take() -> String:
	recording = false
	if is_instance_valid(actor) and actor.modifier: actor.modifier.capture = false
	if frames.is_empty(): return "기록된 틱이 없습니다."
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))!=OK: return "기록 폴더 생성 실패"
	var name := "Take_%s_%s.mst"%[Time.get_datetime_string_from_system().replace(":","-"),Time.get_ticks_usec()]
	var path := DIR+name
	if FileAccess.file_exists(path): return "기록 이름 중복"
	var out := FileAccess.open(path+".tmp",FileAccess.WRITE)
	if not out: return "기록 저장 실패"
	header.steps = steps
	if header.has("commands"):
		header.commands = input_log.filter(func(event): return event.tick<=frames.back().tick)
	out.store_var([header,frames],false)
	out.flush()
	var code := out.get_error()
	out.close()
	if code!=OK or DirAccess.rename_absolute(ProjectSettings.globalize_path(path+".tmp"),ProjectSettings.globalize_path(path))!=OK: return "기록 저장 실패"
	return name

func open_take(path: String) -> String:
	if recording or not path.ends_with(".mst"): return "기록을 종료하고 mst 파일을 선택하세요."
	var file := FileAccess.open(path,FileAccess.READ)
	if not file or file.get_length()>128*1024*1024: return "파일을 읽을 수 없거나 128 MiB를 초과합니다."
	var invalid := "손상되었거나 지원하지 않는 기록입니다."
	if file.get_length()<4 or file.get_32()!=file.get_length()-4: return invalid
	file.seek(0)
	var data = file.get_var(false)
	if not data is Array or data.size()!=2 or not data[0] is Dictionary or not data[1] is Array: return invalid
	var meta: Dictionary = data[0]
	if meta.get("version")!=1 or not meta.get("rate") is int or meta.rate<=0 or not meta.get("skeleton") is NodePath: return invalid
	if not meta.get("bones") is Array or not meta.bones or not data[1] or data[1].size()>1800: return invalid
	if meta.skeleton.is_absolute() or ".." in str(meta.skeleton) or meta.skeleton.get_subname_count(): return invalid
	for bone in meta.bones:
		if not (bone is String or bone is StringName) or not bone or ":" in bone: return invalid
	var previous := -1
	for f in data[1]:
		if not f is Dictionary or not f.get("tick") is int or f.tick<=previous or not f.get("state") is String: return invalid
		if not f.get("position") is Array or f.position.size()!=3 or not f.get("yaw") is float or not is_finite(f.yaw): return invalid
		for x in f.position:
			if not x is float or not is_finite(x): return invalid
		if not f.get("pose") is PackedFloat32Array or f.pose.size()!=7*meta.bones.size(): return invalid
		for x in f.pose:
			if not is_finite(x): return invalid
		for j in range(3,f.pose.size(),7):
			if not Quaternion(f.pose[j],f.pose[j+1],f.pose[j+2],f.pose[j+3]).is_normalized(): return invalid
		if not f.get("failed",[]) is Array or not f.get("winner","") is String or (f.has("winner") and not f.has("failed")): return invalid
		for id in f.get("failed",[]):
			if not id is String: return invalid
		previous = f.tick
	if not meta.get("steps",[]) is Array or meta.get("steps",[]).size()>512: return invalid
	for line in meta.get("steps",[]):
		if not line is String or line.length()>512: return invalid
	if meta.has("guide"):
		var guide = meta.guide
		if not guide is Dictionary or not guide.get("color") is String or guide.color.length()!=6 or not Color.html_is_valid(guide.color): return invalid
		if not (guide.get("seconds") is int or guide.get("seconds") is float) or not is_finite(guide.seconds) or guide.seconds<=0 or guide.seconds>60: return invalid
	steps = meta.get("steps",[])
	header = meta
	frames = data[1]
	return ""

func replay_error(studio) -> String:
	if recording or replaying or studio.running or studio.replaying: return "녹화와 플레이를 먼저 종료하세요."
	if not studio.allowed("play"): return "기록과 일치하는 실행 가능한 맵을 여세요."
	if not header.get("commands") is Array or not header.get("initial") is Transform3D or not header.get("camera") is Transform3D:
		return "입력 이력이 없는 기록입니다. 포즈 검토만 가능합니다."
	if header.get("engine")!=Engine.get_version_info().string or header.rate!=Engine.physics_ticks_per_second:
		return "엔진 버전 또는 물리 틱 주기가 다릅니다."
	var builder = studio.builder
	if header.get("asset")!=builder.folder.get_file() or header.get("hashes")!=builder.asset_hashes or header.get("bindings")!=builder.bindings:
		return "리그·클립 버전이 다릅니다."
	if header.get("graph")!=builder.actor.graph or header.get("run_speed")!=builder.actor.run_speed or header.get("walk_speed")!=builder.actor.walk_speed:
		return "그래프 또는 이동 설정이 다릅니다."
	if frames.is_empty() or frames.back().tick>36000 or header.commands.size()>512: return "10분 이내의 입력 기록을 선택하세요."
	if not header.initial.is_finite() or not header.camera.is_finite() or header.initial!=builder.actor.transform:
		return "캐릭터의 시작 위치와 회전을 확인하세요."
	if builder.actor.custom_conditions.is_valid(): return "외부 조건이 있는 기록은 포즈 검토만 지원합니다."
	var prev := 0
	for event in header.commands:
		if not event is Dictionary or not event.get("tick") is int or event.tick<1 or event.tick<prev or event.tick>frames.back().tick:
			return "입력 틱을 확인하세요."
		if event.get("op") not in ["input","event","orbit","zoom","graph"] or not event.get("args") is Dictionary or not preload("map_history.gd").valid(event.op,event.args):
			return "입력 명령을 확인하세요."
		if event.op=="graph" and event.args.op not in ["impulse","set_flag"]: return "플레이 중 그래프를 편집한 기록은 포즈 검토만 지원합니다."
		prev = event.tick
	return ""

func rerun(studio) -> Dictionary:
	var error := replay_error(studio)
	if error: return {"error":error}
	var builder = studio.builder
	var scene: PackedScene = builder.pack(studio.world)
	if not scene: return {"error":"기록 비교용 월드를 만들 수 없습니다."}
	replaying = true
	cancel = false
	var isolated := SubViewport.new()
	isolated.own_world_3d = true
	isolated.render_target_update_mode = SubViewport.UPDATE_DISABLED
	studio.add_child(isolated)
	var world := scene.instantiate()
	var body = world.get_node("Character")
	body.controlled = true
	world.get_node("FollowCamera").transform = header.camera
	isolated.add_child(world)
	var tree: SceneTree = studio.get_tree()
	await tree.physics_frame
	body.start()
	var replay = get_script().new()
	replay.begin({"actor":body,"skeleton_path":builder.skeleton_path,"folder":builder.folder,"bindings":builder.bindings})
	var cursor := 0
	var sample_index := 0
	while sample_index<frames.size() and not cancel:
		while cursor<header.commands.size() and header.commands[cursor].tick==body.tick+1:
			var event: Dictionary = header.commands[cursor]
			var args: Dictionary = event.args
			match event.op:
				"input": body.set_key(args.key,args.down)
				"event": body.trigger = args.id
				"graph":
					if args.op=="set_flag": body.set_flag(args.id,args.value)
					elif body.modifier: body.modifier.impulse(args.value)
				"orbit":
					body.orbit -= args.x*0.006
					body.elevation = clampf(body.elevation+args.y*0.005,-0.1,1.15)
				"zoom": body.distance = clampf(body.distance+args.direction*0.35,1.7,9)
			cursor+=1
		var previous: int = body.tick
		await tree.physics_frame
		if not is_instance_valid(isolated) or not is_instance_valid(body) or body.tick!=previous+1:
			cancel = true
			break
		if body.tick==frames[sample_index].tick:
			replay.sample()
			sample_index+=1
	if is_instance_valid(isolated): isolated.queue_free()
	replaying = false
	if cancel: return {"error":"입력 재실행이 중단되었습니다."}
	var result := compare(replay.frames)
	if result.first_tick!=-1:
		for i in frames.size():
			if frames[i].tick!=result.first_tick: continue
			var delta := 0.0
			var key := ""
			for bone in header.bones.size():
				var j: int = bone*7+3
				var a: PackedFloat32Array = frames[i].pose
				var b: PackedFloat32Array = replay.frames[i].pose
				var angle := Quaternion(a[j],a[j+1],a[j+2],a[j+3]).normalized().angle_to(Quaternion(b[j],b[j+1],b[j+2],b[j+3]).normalized())
				if angle>delta:
					key = header.bones[bone]
					delta = angle
			result.first_bone = key
			result.first_angle = rad_to_deg(delta)
			break
	return result

func export_review(index: int,comment: String) -> String:
	if index<0 or index>=frames.size(): return "기록할 틱을 선택하세요."
	var page := FileAccess.get_file_as_string("res://addons/motion_studio/review.html")
	var data := {"frames":[],"steps":steps,"tick":frames[index].tick,"comment":comment,"rate":header.rate}
	if header.has("guide"):
		data.guide = {"color":header.guide.color,"seconds":header.guide.seconds}
	for f in frames:
		var item := {"tick":f.tick,"state":f.state}
		if f.has("winner"):
			item.winner = f.winner
			item.failed = f.get("failed",[])
		data.frames.append(item)
	var payload := JSON.stringify(data).replace("<","\\u003c")
	if not page.contains("__REVIEW__") or DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))!=OK: return "템플릿을 확인하세요."
	var path := DIR+"Review_%s_%d.html"%[Time.get_datetime_string_from_system().replace(":","-"),Time.get_ticks_usec()]
	if FileAccess.file_exists(path): return "같은 이름의 파일이 있습니다."
	var out := FileAccess.open(path,FileAccess.WRITE)
	if not out: return "검토 파일을 쓸 수 없습니다."
	out.store_string(page.replace("__REVIEW__",payload))
	out.flush()
	var result := out.get_error()
	out.close()
	return ProjectSettings.globalize_path(path) if result==OK else "검토 파일 저장 실패"

func compare(other: Array,pos_tol:=0.01,angle_tol:=1.0) -> Dictionary:
	var result := {"first_tick":-1,"first_part":"","position_m":0.0,"angle_deg":0.0,"state_errors":0,"compared":0}
	for i in mini(frames.size(),other.size()):
		var a: Dictionary = frames[i]
		var b: Dictionary = other[i]
		var different: bool = a.tick-frames[0].tick!=b.tick-other[0].tick or a.state!=b.state
		if different: result.state_errors += 1
		if a.pose.size()!=b.pose.size() or a.pose.size()%7: return {"error":"본 수가 다릅니다."}
		var pos := Vector3(a.position[0],a.position[1],a.position[2]).distance_to(Vector3(b.position[0],b.position[1],b.position[2]))
		var angle := absf(rad_to_deg(angle_difference(a.yaw,b.yaw)))
		var part := "상태·틱" if different else "루트" if pos>pos_tol or angle>angle_tol else ""
		for j in range(0,a.pose.size(),7):
			var qa := Quaternion(a.pose[j+3],a.pose[j+4],a.pose[j+5],a.pose[j+6])
			var qb := Quaternion(b.pose[j+3],b.pose[j+4],b.pose[j+5],b.pose[j+6])
			if qa!=qb: angle = maxf(angle,rad_to_deg(qa.normalized().angle_to(qb.normalized())))
			pos = maxf(pos,Vector3(a.pose[j],a.pose[j+1],a.pose[j+2]).distance_to(Vector3(b.pose[j],b.pose[j+1],b.pose[j+2])))
			if part.is_empty() and (pos>pos_tol or angle>angle_tol):
				part = header.bones[j/7]
		if not part.is_empty() and result.first_tick==-1:
			result.first_tick = a.tick
			result.first_part = part
		result.position_m = maxf(result.position_m,pos)
		result.angle_deg = maxf(result.angle_deg,angle)
		result.compared += 1
	if other.size()!=frames.size() and result.first_tick==-1:
		result.first_tick = (other if other.size()>frames.size() else frames)[result.compared].tick
		result.first_part = "기록 길이"
	return result

func bake(first: int,last: int) -> Animation:
	if first<0 or last>=frames.size() or first>=last: return null
	var animation := Animation.new()
	var rate := float(header.rate)
	animation.length = (frames[last].tick-frames[first].tick)/rate
	for i in header.bones.size():
		var p := animation.add_track(Animation.TYPE_POSITION_3D)
		var r := animation.add_track(Animation.TYPE_ROTATION_3D)
		var path := NodePath(str(header.skeleton)+":"+header.bones[i])
		animation.track_set_path(p,path)
		animation.track_set_path(r,path)
		for tick in range(first,last+1):
			var t: float = (frames[tick].tick-frames[first].tick)/rate
			var a: PackedFloat32Array = frames[tick].pose
			var j: int = i*7
			animation.position_track_insert_key(p,t,Vector3(a[j],a[j+1],a[j+2]))
			animation.rotation_track_insert_key(r,t,Quaternion(a[j+3],a[j+4],a[j+5],a[j+6]).normalized())
	return animation
