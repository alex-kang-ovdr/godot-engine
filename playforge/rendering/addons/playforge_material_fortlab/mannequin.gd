extends RefCounted

## Articulated display rig. Rigid bone attachments keep joints visible for material comparisons.
static func build(material: Material, broad := false) -> Skeleton3D:
	var rig := Skeleton3D.new()
	var width := 0.38 if broad else 0.31
	_part(rig, "hips", -1, Vector3(0,-.19,0), Vector3(.29,.19,.21), material)
	_part(rig, "spine", 0, Vector3(0,.39,0), Vector3(width,.38,.23), material)
	_part(rig, "head", 1, Vector3(0,.59,0), Vector3(.21,.26,.22), material)
	for s in [-1,1]:
		var suffix := "_l" if s < 0 else "_r"
		var arm := _part(rig, "arm"+suffix, 1, Vector3(s*(width+.1),.04,0), Vector3(.115,.24,.125), material)
		_part(rig, "forearm"+suffix, arm, Vector3(s*.08,-.41,.06), Vector3(.095,.22,.1), material)
		var leg := _part(rig, "thigh"+suffix, 0, Vector3(s*.17,-.28,0), Vector3(.145,.265,.16), material)
		var shin := _part(rig, "shin"+suffix, leg, Vector3(0,-.42,0), Vector3(.11,.24,.125), material)
		_part(rig, "foot"+suffix, shin, Vector3(0,-.22,.075), Vector3(.12,.08,.19), material)
	rig.get_parentless_bones()
	rig.reset_bone_poses()
	rig.ready.connect(rig.reset_bone_poses, CONNECT_ONE_SHOT)
	return rig


static func _part(rig: Skeleton3D, label: String, parent: int, offset: Vector3, size: Vector3, material: Material) -> int:
	var index := rig.add_bone(label)
	rig.set_bone_parent(index, parent)
	rig.set_bone_rest(index, Transform3D(Basis.IDENTITY, offset))
	var socket := BoneAttachment3D.new()
	rig.add_child(socket)
	socket.bone_name = label
	var part := MeshInstance3D.new()
	part.mesh = SphereMesh.new()
	part.scale = size * 2.0
	part.material_override = material
	socket.add_child(part)
	return index
