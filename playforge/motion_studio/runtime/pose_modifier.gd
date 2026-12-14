@tool
extends SkeletonModifier3D

# 발목과 두 상위 본을 하나의 다리로 취급한다. 지면 탐색은 물리 틱에서만 수행한다.
var actor: CharacterBody3D
var feet := []
var anchors := {}
var contacts := {}
var clearance := 0.0
var strength := 0.0
var torso := -1
var bend := 0.0
var angular_speed := 0.0
var pose := PackedFloat32Array()
var capture := false
var pelvis := -1
var drop := 0.0
var look_bone := -1
var spine_bone := -1
var aim_x_var := ""
var aim_y_var := ""
var aim_weight := 0.0
var aim_max_yaw := 55.0
var aim_max_pitch := 35.0
var look_yaw := 0.0
var look_pitch := 0.0

func configure(body: CharacterBody3D,settings: Dictionary):
	actor = body
	var rig := get_skeleton()
	feet.clear()
	anchors.clear()
	contacts = {}
	pose = PackedFloat32Array()
	capture = false
	for key in ["left","right"]:
		var index := rig.find_bone(settings.get(key,""))
		if index>=0: feet.append(index)
	pelvis = -1
	drop = 0
	if feet.size()==2:
		var ancestors := []
		var other := rig.get_bone_parent(feet[1])
		while other>=0:
			ancestors.append(other)
			other = rig.get_bone_parent(other)
		var parent := rig.get_bone_parent(feet[0])
		while parent>=0:
			if parent in ancestors:
				pelvis = parent
				break
			parent = rig.get_bone_parent(parent)
	clearance = settings.get("height",0)
	strength = settings.get("weight",0)
	torso = rig.find_bone(settings.get("torso",""))
	bend = 0
	angular_speed = 0
	look_bone = rig.find_bone(str(settings.get("look_bone", ""))) if settings.get("look_bone", "") != "" else -1
	spine_bone = -1
	if look_bone >= 0:
		var lpar := rig.get_bone_parent(look_bone)
		if lpar >= 0 and lpar != torso:
			spine_bone = lpar
	aim_x_var = str(settings.get("aim_x_var", ""))
	aim_y_var = str(settings.get("aim_y_var", ""))
	aim_weight = float(settings.get("aim_weight", 1.0 if look_bone >= 0 else 0.0))
	aim_max_yaw = float(settings.get("aim_max_yaw", 55.0))
	aim_max_pitch = float(settings.get("aim_max_pitch", 35.0))
	look_yaw = 0.0
	look_pitch = 0.0
	active = not feet.is_empty() or torso>=0 or look_bone>=0

func impulse(speed: float):
	if torso>=0 and is_finite(speed): angular_speed = clampf(angular_speed+speed,-10,10)

func _process_modification_with_delta(delta: float):
	if not actor or not actor.running or actor.paused or delta<=0: return
	if actor.get("mode") == "ragdoll" or ("physical" in actor and actor.physical != null and not actor.physical.bodies.is_empty()):
		contacts = {}
		anchors.clear()
		return
	var rig := get_skeleton()
	if not rig: return
	contacts = {}
	var targets := {}
	var lower_by := 0.0
	for index in feet:
		var point := rig.to_global(rig.get_bone_global_pose(index).origin)
		var hit := rig.get_world_3d().direct_space_state.intersect_ray(
			PhysicsRayQueryParameters3D.create(point+Vector3.UP*0.5,point-Vector3.UP*0.65,1,[actor.get_rid()]))
		if not hit or hit.normal.y<0.55:
			anchors.erase(index)
			continue
		var ground: Vector3 = hit.position+Vector3.UP*clearance
		var depth: float = ground.y-point.y
		var planted: bool = actor.is_on_floor() and depth>-(0.065 if anchors.has(index) else 0.035)
		if not planted: anchors.erase(index)
		elif not anchors.has(index): anchors[index] = ground
		if strength>0 and planted:
			var target: Vector3 = anchors[index]
			var knee := rig.get_bone_parent(index)
			var hip := rig.get_bone_parent(knee)
			var top := rig.to_global(rig.get_bone_global_pose(hip).origin)
			var mid := rig.to_global(rig.get_bone_global_pose(knee).origin)
			var length := top.distance_to(mid)+mid.distance_to(point)
			# 골반 보정 여유를 포함한 다리의 수평 도달 범위를 계산한다.
			var allowance := minf(0.12,length*0.15) if pelvis>=0 else 0.0
			var available := maxf(0,top.y-ground.y-minf(allowance,drop+delta*1.5))
			var limit := sqrt(maxf(0.0001,pow(length*0.995,2)-available*available))
			var center := Vector3(top.x,ground.y,top.z)
			target.y = ground.y
			var offset := target-center
			# 최대 길이에 도달하기 전부터 남은 가동 범위를 점진적으로 줄인다.
			var reach_ratio := offset.length()/limit
			if reach_ratio>0.45:
				var eased := 0.45+0.55*tanh((reach_ratio-0.45)/0.55)
				target = center+offset.normalized()*limit*eased
			target = point.lerp(target,strength)
			var surface := rig.get_world_3d().direct_space_state.intersect_ray(
				PhysicsRayQueryParameters3D.create(target+Vector3.UP*0.5,target-Vector3.UP*0.65,1,[actor.get_rid()]))
			if surface and surface.normal.y>=0.55:
				ground = surface.position+Vector3.UP*clearance
				target.y = lerpf(point.y,ground.y,strength)
				targets[index] = target
				var horizontal := Vector2(top.x-target.x,top.z-target.z).length_squared()
				var reach := sqrt(maxf(0,pow(length*0.995,2)-horizontal))
				lower_by = maxf(lower_by,clampf(top.y-target.y-reach,0,allowance*strength))
			else: anchors.erase(index)
		contacts[rig.get_bone_name(index)] = {"touch":planted,"before":point,"after":point,
			"penetration":maxf(0,depth),"raw_depth":maxf(0,depth),"clearance":-depth}
	# 원본 포즈의 발목 위치를 양쪽 모두 측정한 뒤 골반을 한 번만 이동한다.
	if pelvis>=0 and strength>0:
		drop = move_toward(drop,lower_by,delta*(1.5 if lower_by>drop else 0.65))
		for sample in contacts.values():
			if not sample.touch: drop = minf(drop,maxf(0,sample.clearance))
		var root := rig.get_bone_global_pose(pelvis)
		root.origin+=rig.global_basis.inverse()*(Vector3.DOWN*drop)
		rig.set_bone_global_pose(pelvis,root)
	for index in feet:
		var key := rig.get_bone_name(index)
		if not contacts.has(key): continue
		if targets.has(index): solve(rig,index,rig.to_local(targets[index]))
		var result := rig.to_global(rig.get_bone_global_pose(index).origin)
		if not contacts[key].before.is_equal_approx(result):
			var check := rig.get_world_3d().direct_space_state.intersect_ray(
				PhysicsRayQueryParameters3D.create(result+Vector3.UP*0.5,result-Vector3.UP*0.65,1,[actor.get_rid()]))
			if not check:
				contacts.erase(key)
				continue
			contacts[key].penetration = maxf(0,check.position.y+clearance-result.y)
			contacts[key].after = result
	if torso>=0:
		# 임계 감쇠 회전 스프링, 가변 틱에서도 제한 각도로 복귀한다.
		var v := angular_speed+12.0*bend
		var decay := exp(-12.0*delta)
		bend = clampf((bend+v*delta)*decay,-0.55,0.55)
		angular_speed = (angular_speed-12.0*v*delta)*decay
		rig.set_bone_pose_rotation(torso,rig.get_bone_pose_rotation(torso)*Quaternion(Vector3.RIGHT,bend))
	if look_bone >= 0 and aim_weight > 0.0 and "variables" in actor:
		var vx: float = float(actor.variables.get(aim_x_var, 0.0)) if aim_x_var != "" else 0.0
		var vy: float = float(actor.variables.get(aim_y_var, 0.0)) if aim_y_var != "" else 0.0
		var vspec_x: Dictionary = actor.graph.get("variables", {}).get(aim_x_var, {})
		var vspec_y: Dictionary = actor.graph.get("variables", {}).get(aim_y_var, {})
		var max_spec_x: float = float(vspec_x.get("max", 1.0))
		var max_spec_y: float = float(vspec_y.get("max", 1.0))
		var target_yaw: float = clampf(deg_to_rad(vx) if max_spec_x > 2.0 else clampf(vx, -1.0, 1.0) * deg_to_rad(aim_max_yaw), -deg_to_rad(aim_max_yaw), deg_to_rad(aim_max_yaw))
		var target_pitch: float = clampf(deg_to_rad(vy) if max_spec_y > 2.0 else clampf(vy, -1.0, 1.0) * deg_to_rad(aim_max_pitch), -deg_to_rad(aim_max_pitch), deg_to_rad(aim_max_pitch))
		var t_alpha: float = 1.0 - exp(-10.0 * delta)
		look_yaw = lerpf(look_yaw, target_yaw * aim_weight, t_alpha)
		look_pitch = lerpf(look_pitch, target_pitch * aim_weight, t_alpha)
		if spine_bone >= 0:
			var sq := Quaternion(Vector3.UP, look_yaw * 0.4) * Quaternion(Vector3.RIGHT, look_pitch * 0.4)
			rig.set_bone_pose_rotation(spine_bone, rig.get_bone_pose_rotation(spine_bone) * sq)
			var lq := Quaternion(Vector3.UP, look_yaw * 0.6) * Quaternion(Vector3.RIGHT, look_pitch * 0.6)
			rig.set_bone_pose_rotation(look_bone, rig.get_bone_pose_rotation(look_bone) * lq)
		else:
			var lq := Quaternion(Vector3.UP, look_yaw) * Quaternion(Vector3.RIGHT, look_pitch)
			rig.set_bone_pose_rotation(look_bone, rig.get_bone_pose_rotation(look_bone) * lq)
	if capture:
		pose = PackedFloat32Array()
		for i in rig.get_bone_count():
			var p := rig.get_bone_pose_position(i)
			var q := rig.get_bone_pose_rotation(i)
			pose.append_array([p.x,p.y,p.z,q.x,q.y,q.z,q.w])

func solve(rig: Skeleton3D,foot: int,goal: Vector3):
	var knee := rig.get_bone_parent(foot)
	if knee<0: return
	var hip := rig.get_bone_parent(knee)
	if hip<0: return
	var top := rig.get_bone_global_pose(hip)
	var mid := rig.get_bone_global_pose(knee)
	var end := rig.get_bone_global_pose(foot)
	var upper := top.origin.distance_to(mid.origin)
	var lower := mid.origin.distance_to(end.origin)
	var axis := goal-top.origin
	var span := axis.length()
	if minf(upper,lower)<0.001 or span<0.001: return
	axis /= span
	var distance := clampf(span,absf(upper-lower)+0.0001,upper+lower-0.0001)
	var original := end.origin-top.origin
	if original.length_squared()<0.000001: return
	var forward := (mid.origin-top.origin).slide(original.normalized()).slide(axis)
	if forward.length_squared()<0.000001:
		forward = (rig.global_basis.inverse()*(-actor.global_basis.z)).slide(axis)
	if forward.length_squared()<0.000001: return
	var along := (upper*upper+distance*distance-lower*lower)/(2*distance)
	var pivot := top.origin+axis*along+forward.normalized()*sqrt(maxf(0,upper*upper-along*along))
	var weight := clampf(1.0-absf(distance-span)/(0.2*(upper+lower)),0,1)
	top.basis = Basis(Quaternion((mid.origin-top.origin).normalized(),(pivot-top.origin).normalized()).slerp(Quaternion.IDENTITY,1-weight))*top.basis
	rig.set_bone_global_pose(hip,top)
	mid = rig.get_bone_global_pose(knee)
	var tip := rig.get_bone_global_pose(foot).origin
	var desired := top.origin+axis*distance-mid.origin
	if desired.length_squared()<0.000001: return
	mid.basis = Basis(Quaternion((tip-mid.origin).normalized(),desired.normalized()).slerp(Quaternion.IDENTITY,1-weight))*mid.basis
	rig.set_bone_global_pose(knee,mid)
	end.origin = rig.get_bone_global_pose(foot).origin
	rig.set_bone_global_pose(foot,end)
