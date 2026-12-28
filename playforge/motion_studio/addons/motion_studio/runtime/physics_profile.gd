@tool
extends RefCounted

# MotionStudio 물리 리그 v1. 길이는 m, 관성은 kg·m², 회전은 xyzw 순서다.
static func vector(v: Array) -> Vector3:
	return Vector3(v[0],v[1],v[2])

static func pose(v: Array) -> Transform3D:
	return Transform3D(Basis(Quaternion(v[3],v[4],v[5],v[6]).normalized()),vector(v))

static func numbers(v, count: int) -> bool:
	return v is Array and v.size()==count and v.all(func(x): return (x is float or x is int) and is_finite(x))

static func frame(v) -> bool:
	return numbers(v,7) and Quaternion(v[3],v[4],v[5],v[6]).length_squared()>0.000001

static func shape_valid(s) -> bool:
	if not s is Dictionary: return false
	if s.get("type")=="hull":
		return s.get("points") is Array and s.points.size()>=4 and s.points.all(func(p): return numbers(p,3))
	if not frame(s.get("transform")): return false
	match s.get("type"):
		"cap": return numbers([s.get("radius"),s.get("height")],2) and s.radius>0 and s.height>=2*s.radius
		"sphere": return numbers([s.get("radius")],1) and s.radius>0
		"box": return numbers(s.get("size"),3) and s.size.all(func(side): return side>0)
	return false

static func validate(doc) -> String:
	if not doc is Dictionary or doc.get("version")!=1 or not doc.get("bodies") is Dictionary or not doc.get("joints") is Array or not doc.get("exclusions") is Array:
		return "MotionStudio 물리 리그 v1 형식이 필요합니다."
	if not doc.bodies.has(doc.get("origin")) or not doc.bodies.has(doc.get("anchor")) or not numbers(doc.get("face_axis"),3) or not numbers([doc.get("drive_speed"),doc.get("drive_stiffness"),doc.get("offset"),doc.get("gravity_cutoff")],4) or doc.drive_speed<=0 or doc.drive_stiffness<0:
		return "물리 리그 기준 본과 구동 설정을 확인하세요."
	if vector(doc.face_axis).is_zero_approx() or doc.offset<0: return "기상 방향과 높이를 확인하세요."
	for id in doc.bodies:
		var b = doc.bodies[id]
		if not b is Dictionary or not b.get("simulated") is bool or not b.get("ccd") is bool or not b.get("gravity") is bool or not frame(b.get("rest")) or not frame(b.get("principal")):
			return "잘못된 강체 기준 자세 · "+id
		if not numbers([b.get("mass"),b.get("linear_damping"),b.get("angular_damping"),b.get("friction"),b.get("restitution")],5) or b.mass<=0 or not numbers(b.get("inertia"),3) or b.inertia.min()<=0 or not b.get("shapes") is Array or not b.shapes.all(shape_valid):
			return "강체 질량, 관성 또는 충돌 형상을 확인하세요 · "+id
		if b.friction<0 or b.friction>1 or b.restitution<0 or b.restitution>1 or b.linear_damping<0 or b.angular_damping<0:
			return "재질 또는 감쇠 범위를 확인하세요 · "+id
	if not doc.bodies[doc.anchor].simulated: return "기준 강체는 시뮬레이션 대상이어야 합니다."
	if not doc.get("presets",{}) is Dictionary: return "잘못된 물리 프리셋입니다."
	for preset in doc.get("presets",{}).values():
		if not preset is Dictionary or preset.size()!=4 or not numbers([preset.get("friction"),preset.get("drive"),preset.get("damping")],3) or not preset.get("ccd") is bool or preset.friction<0 or preset.friction>1 or preset.drive<0 or preset.drive>3 or preset.damping<0 or preset.damping>60:
			return "물리 프리셋의 설정 범위를 확인하세요."
	for pair in doc.exclusions:
		if not pair is Array or pair.size()!=2 or not doc.bodies.has(pair[0]) or not doc.bodies.has(pair[1]) or pair[0]==pair[1]: return "충돌 제외 본을 확인하세요."
	for j in doc.joints:
		if not j is Dictionary or not doc.bodies.has(j.get("parent")) or not doc.bodies.has(j.get("child")) or j.child==j.parent or not frame(j.get("parent_frame")) or not frame(j.get("child_frame")):
			return "관절 연결 또는 로컬 좌표를 확인하세요."
		if not j.get("angular") is Array or j.angular.size()!=3 or not j.get("linear") is Array or j.linear.size()!=3 or not j.get("disable_collision") is bool or not numbers([j.get("distance")],1):
			return "관절 축 설정을 확인하세요 · "+j.child
		for axis in 3:
			var a = j.angular[axis]
			if not a is Dictionary or a.get("motion") not in ["locked","free","limited"] or j.linear[axis] not in ["locked","free","limited"] or not numbers([a.get("degrees"),a.get("stiffness"),a.get("damping")],3) or not a.get("position_drive") is bool or not a.get("soft") is bool:
				return "잘못된 관절 제한 · "+j.child
			if a.degrees<0 or a.degrees>180 or j.distance<0 or not a.get("velocity_drive") is bool:
				return "관절의 각도 및 거리를 확인하세요 · "+j.child
			if a.has("lower_degrees") or a.has("upper_degrees"):
				if not numbers([a.get("lower_degrees"),a.get("upper_degrees")],2) or float(a.lower_degrees)<-180.0 or float(a.upper_degrees)>180.0 or float(a.lower_degrees)>float(a.upper_degrees):
					return "비대칭 관절 각도 범위를 확인하세요 · "+j.child
	return ""

static func collider(s: Dictionary) -> CollisionShape3D:
	var node := CollisionShape3D.new()
	if s.type!="hull": node.transform = pose(s.transform)
	match s.type:
		"cap":
			var capsule := CapsuleShape3D.new()
			capsule.radius = s.radius
			capsule.height = s.height
			node.shape = capsule
		"sphere":
			var sphere := SphereShape3D.new()
			sphere.radius = s.radius
			node.shape = sphere
		"box":
			var box := BoxShape3D.new()
			box.size = vector(s.size)
			node.shape = box
		"hull":
			var hull := ConvexPolygonShape3D.new()
			hull.points = PackedVector3Array(s.points.map(vector))
			node.shape = hull
	return node
