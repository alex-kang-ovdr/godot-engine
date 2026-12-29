extends RefCounted

## Adds two independently driven chest influences to the Shogun body skin.
## Vertex data stays in the source mesh's bind space; the new bind poses cancel
## each bone's rest transform so an unposed rig renders exactly as before.

var rig: Skeleton3D
var source: MeshInstance3D
var spine := -1
var original_skin: Skin
var working_skin: Skin
var bind_ids := PackedInt32Array([-1, -1])
var bone_ids := PackedInt32Array([-1, -1])


func setup(next_rig: Skeleton3D, next_source: MeshInstance3D, spine_bone: int,
		pivots: PackedVector3Array) -> bool:
	if not is_instance_valid(next_rig) or not is_instance_valid(next_source):
		return false
	if spine_bone < 0 or spine_bone >= next_rig.get_bone_count() or pivots.size() != 2:
		return false
	if next_source.mesh == null or next_source.mesh.get_surface_count() < 1:
		return false
	if next_source.skin == null:
		return false

	# Keep the same Skin instance across rebinds so its appended bind slots are
	# reused. A fresh source Skin is copied before adding the auxiliary binds.
	if next_source != source or next_source.skin != working_skin:
		original_skin = next_source.skin
		working_skin = original_skin.duplicate(true) as Skin
	if working_skin == null:
		return false
	rig = next_rig
	source = next_source
	spine = spine_bone
	bind_ids = PackedInt32Array([-1, -1])
	bone_ids = PackedInt32Array([-1, -1])
	var parent_rest := rig.get_bone_global_rest(spine)
	for side in 2:
		var bone_name := "shogun_chest_%s" % ("left" if side == 0 else "right")
		var id := rig.find_bone(bone_name)
		if id < 0:
			id = rig.get_bone_count()
			rig.add_bone(bone_name)
		rig.set_bone_parent(id, spine)
		var global_rest := Transform3D(Basis.IDENTITY, pivots[side])
		rig.set_bone_rest(id, parent_rest.affine_inverse() * global_rest)
		var inverse_bind := global_rest.affine_inverse()
		var bind_id := -1
		for candidate in working_skin.get_bind_count():
			if working_skin.get_bind_bone(candidate) == id:
				bind_id = candidate
				break
		if bind_id < 0:
			bind_id = working_skin.get_bind_count()
			working_skin.add_bind(id, inverse_bind)
		else:
			working_skin.set_bind_pose(bind_id, inverse_bind)
		bone_ids[side] = id
		bind_ids[side] = bind_id
	source.skin = working_skin
	return true


# The caller supplies fresh, softened weights for each mesh rebuild.
func weight_vertex(body: Array, i: int, side: int, weight: float) -> void:
	if weight <= 0.00001: return
	var first := i*4
	var weakest := first
	var total := 0.0
	for k in range(first,first+4):
		var w: float = body[Mesh.ARRAY_WEIGHTS][k]
		total += w
		if w < body[Mesh.ARRAY_WEIGHTS][weakest]: weakest = k
	var retained: float = total-body[Mesh.ARRAY_WEIGHTS][weakest]
	if retained <= 0.0: return
	for k in range(first,first+4):
		body[Mesh.ARRAY_WEIGHTS][k] *= (1.0-weight)/retained
	body[Mesh.ARRAY_BONES][weakest] = bind_ids[side]
	body[Mesh.ARRAY_WEIGHTS][weakest] = weight


## `frame` is the animated spine frame and `solved` is the desired chest frame,
## both in the same actor-local space. Set the child pose relative to spine.
func pose(side: int, frame: Transform3D, solved: Transform3D) -> void:
	if side < 0 or side > 1 or not is_instance_valid(rig) or bone_ids[side] < 0:
		return
	var local_target := frame.affine_inverse() * solved
	rig.set_bone_pose(bone_ids[side], local_target)


func reset(side: int) -> void:
	if side < 0 or side > 1:
		return
	if is_instance_valid(rig) and bone_ids[side] >= 0 and bone_ids[side] < rig.get_bone_count():
		rig.set_bone_pose(bone_ids[side], rig.get_bone_rest(bone_ids[side]))
