@tool
class_name MotionRagdollData
extends Resource

# Compiled MotionFlow v6 Ragdoll Preset binary resource (*.ragdoll.res).

@export var format_version: int = 1
@export var ragdoll_id: String = ""
@export var ragdoll_name: String = ""
@export var skeleton_id: String = ""
@export var semantic_hash: String = ""
@export var origin_bone: String = ""
@export var anchor_bone: String = ""
@export var offset: float = 0.0
@export var face_axis: Vector3 = Vector3(0.0, 0.0, 1.0)
@export var body_order: PackedStringArray = PackedStringArray()
@export var body_rest_transforms: PackedFloat32Array = PackedFloat32Array() # 7 floats/body (xyz + xyzw)
@export var body_params: PackedFloat32Array = PackedFloat32Array() # 4 floats/body (mass, lin_d, ang_d, friction)
@export var profile_v1: Dictionary = {}

func compile_from_v6(rag_doc: Dictionary) -> void:
	const Codec = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
	ragdoll_id = str(rag_doc.get("id", ""))
	ragdoll_name = str(rag_doc.get("name", ""))
	skeleton_id = str(rag_doc.get("skeleton", ""))
	semantic_hash = Codec.compute_semantic_hash(rag_doc)
	origin_bone = str(rag_doc.get("origin", ""))
	anchor_bone = str(rag_doc.get("anchor", ""))
	offset = float(rag_doc.get("offset", 0.0))
	var fa: Array = rag_doc.get("faceAxis", [0.0, 0.0, 1.0])
	if fa.size() >= 3:
		face_axis = Vector3(float(fa[0]), float(fa[1]), float(fa[2]))

	profile_v1 = Codec.v6_ragdoll_to_physics_v1(rag_doc)
	var b_order := PackedStringArray()
	var rests := PackedFloat32Array()
	var params := PackedFloat32Array()
	var bodies: Dictionary = profile_v1.get("bodies", {})
	for bn_v in rag_doc.get("bodyOrder", bodies.keys()):
		var bn := str(bn_v)
		if not bodies.has(bn):
			continue
		var b: Dictionary = bodies[bn]
		b_order.append(bn)
		var r: Array = b.get("rest", [0, 0, 0, 0, 0, 0, 1])
		for ri in 7:
			rests.append(float(r[ri]) if ri < r.size() else (1.0 if ri == 6 else 0.0))
		params.append(float(b.get("mass", 1.0)))
		params.append(float(b.get("linear_damping", 0.1)))
		params.append(float(b.get("angular_damping", 2.0)))
		params.append(float(b.get("friction", 0.7)))
	body_order = b_order
	body_rest_transforms = rests
	body_params = params
