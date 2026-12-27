extends RefCounted
const Profile = preload("res://scripts/ezcloth_profiles/common.gd")
## Shared shape order matches the solid overlay: limbs, chest, tail body, face.
## Keep the authored native sets until a part opts into an edited selection.
var sets := {}
var revision := -1
var _world: Array[Transform3D] = []
var _local: Array[Transform3D] = []
var _default_arms: RefCounted

# Original IDs interleaved palm spheres with upper/lower arms. Hand shapes
# now follow the four arm links. Keep saved selections on the same anatomy.
static func migrate(opts: Dictionary) -> void:
	var slots: Dictionary = opts.colliders
	if slots.has("layout"): return
	for slot in ["cloth","bone"]:
		if not slots.has(slot): continue
		var ids := []
		for old in slots[slot]:
			var id := int(old)
			if id == 2 or id == 5:
				var first := 4 if id == 2 else 20
				ids.append_array(range(first,first+16))
			else:
				ids.append(id if id < 2 else id-1 if id < 5 else id+30)
		ids.sort()
		slots[slot] = ids
	slots.layout = 2

static func selection(lab, part: String, bone: bool) -> Array:
	var slot := "bone" if bone else "cloth"
	var custom: Dictionary = lab.sim_graphs.overrides.get(part,{}).get("colliders",{})
	if custom.has(slot): return custom[slot].map(func(id): return int(id))
	var d = lab.dynamics
	var ids := []
	var groups: Array = Profile.CONTACT_GROUPS.get(part, [])
	for shape in d.arm_shapes:
		if ("hands" if shape.get("isHand",false) else "arms") in groups: ids.append(shape.source)
	if "garment" in groups: ids.append_array(range(d.arm_shapes.size(),d.garment_shapes.size()))
	if "body" not in groups and "face" not in groups: return ids
	var face: int = d.garment_shapes.size()+lab.actor.hair.ten.tail_shapes.size()
	if "body" in groups: ids.append_array(range(d.garment_shapes.size(),face))
	if "face" in groups: ids.append(face)
	return ids

static func vcp_selection(lab, part: String) -> Array:
	var active := selection(lab,part,false)
	var slots: Dictionary = lab.sim_graphs.overrides.get(part,{}).get("colliders",{})
	if slots.has("vcp"):
		return active.filter(func(id): return slots.vcp.has(id) or slots.vcp.has(float(id)))
	var shapes: Array = lab.dynamics.garment_shapes
	return active.filter(func(id): return id >= shapes.size() or shapes[id].get("virtualCollisionPointCollisionEnabled",true))

static func toggle(lab, part: String, bone: bool, id: int, vcp := false) -> bool:
	if not lab.sim_graphs.labels.has(part): return false
	var d = lab.dynamics
	# The two outward garment spheres cannot collide with their own drivers.
	if part == "chest" and id >= d.arm_shapes.size() and id < d.garment_shapes.size(): return false
	if vcp and (bone or not selection(lab,part,false).has(id)): return false
	var ids := vcp_selection(lab,part) if vcp else selection(lab,part,bone)
	if ids.has(id): ids.erase(id)
	else: ids.append(id)
	ids.sort()
	var opts: Dictionary = lab.sim_graphs.overrides[part]
	var slots: Dictionary = opts.get("colliders",{}).duplicate()
	slots["vcp" if vcp else ("bone" if bone else "cloth")] = ids
	return _commit_selection(lab,part,slots)

# One edit and one native rebind for both masks. Bone contacts have no VCP.
static func cycle(lab, part: String, bone: bool, id: int) -> bool:
	if bone: return toggle(lab,part,true,id)
	if id < 0 or not lab.sim_graphs.labels.has(part): return false
	var d = lab.dynamics
	if part == "chest" and id >= d.arm_shapes.size() and id < d.garment_shapes.size(): return false
	var active := selection(lab,part,false)
	var virtual := vcp_selection(lab,part)
	if id not in active:
		active.append(id)
	elif id not in virtual and lab.sim_graphs.effective_virtual_collision_mode(lab,part) < 2:
		virtual.append(id)
	else:
		active.erase(id)
		virtual.erase(id)
	active.sort()
	virtual.sort()
	var slots: Dictionary = lab.sim_graphs.overrides[part].get("colliders",{}).duplicate()
	slots.cloth = active
	slots.vcp = virtual
	return _commit_selection(lab,part,slots)

static func _commit_selection(lab, part: String, slots: Dictionary) -> bool:
	var d = lab.dynamics
	var opts: Dictionary = lab.sim_graphs.overrides[part]
	slots.layout = 2
	var old: Dictionary = opts.duplicate()
	opts.colliders = slots
	if not d.contacts.bind(lab):
		lab.sim_graphs.overrides[part] = old
		return false
	lab.sim_graphs._refresh()
	d.contacts.revision = lab.sim_graphs.revision
	return true

func bind(lab) -> bool:
	var d = lab.dynamics
	var h = lab.actor.hair
	var next := {}
	var shapes: Array = []
	for part in lab.sim_graphs.overrides:
		var slots: Dictionary = lab.sim_graphs.overrides[part].get("colliders",{})
		for slot in ["cloth","bone"]:
			if slot == "bone" and part != "chest": continue
			if not slots.has(slot) and not (slot == "cloth" and slots.has("vcp")): continue
			if shapes.is_empty():
				shapes.append_array(d.garment_shapes)
				shapes.append_array(h.ten.tail_shapes)
				shapes.append(h.face_shape)
			var selected: Array[Dictionary] = []
			var vcp := vcp_selection(lab,part) if slot == "cloth" else []
			for id in selection(lab,part,slot=="bone"):
				if id < 0 or id >= shapes.size(): return false
				if part == "chest" and id >= d.arm_shapes.size() and id < d.garment_shapes.size(): return false
				var shape: Dictionary = shapes[id].duplicate()
				shape.source = id
				if slot == "cloth": shape.virtualCollisionPointCollisionEnabled = vcp.has(id)
				selected.append(shape)
			var native = ClassDB.instantiate("EzClothCollisionSet")
			if not native.configure(selected): return false
			next["bone" if slot=="bone" else part] = native
	revision = lab.sim_graphs.revision
	if sets.is_empty() and next.is_empty(): return true
	if not _default_arms: _default_arms = d.bone_solver.get_collision_set()
	sets = next
	_world.resize(shapes.size())
	_local.resize(shapes.size())
	d._drivers.resize(shapes.size() if sets.has("bone") else d.arm_shapes.size())
	d.bone_solver.set_collision_set(sets.get("bone",_default_arms))
	for patch in d.patches:
		patch.solver.set_collision_set(sets.get("chest",_default_arms))
	for ribbon in h.ten.ribbons:
		var key := "fringe" if ribbon.zone == h.Zone.FRONT_BANG else "hair"
		ribbon.cloth.solver.set_collision_set(sets.get(key,h.ten._collision_set(h,ribbon.zone)))
	if lab.tie.ten:
		lab.tie.ten._collision_set = null
		lab.tie.ten.solver.set_collision_set(sets.get("tie"))
	if not sets.is_empty(): update_body(d,h)
	return true

func update_body(d, h) -> void:
	d.update_garment_poses()
	var head: Transform3D = h.rig.global_transform * h.rig.get_bone_global_pose(h.head_bone)
	var i := 0
	for pose in d.garment_poses:
		_world[i] = pose
		i += 1
	for pose in h.ten.tail_poses:
		_world[i] = pose
		i += 1
	_world[i] = head * h.face_pose
	if sets.has("bone"):
		for k in range(d.garment_shapes.size(),_world.size()): d._drivers[k] = _world[k]
	if sets.has("hair") or sets.has("fringe"):
		to_local_frame(head.affine_inverse())
		for part in ["hair","fringe"]:
			if sets.has(part): sets[part].set_driver_poses(_local)

func to_local_frame(inv: Transform3D) -> void:
	for i in _world.size(): _local[i] = inv * _world[i]

func update_tie(inv: Transform3D, solver) -> bool:
	to_local_frame(inv)
	if solver.get_collision_set() != sets.tie: solver.set_collision_set(sets.tie)
	return sets.tie.set_driver_poses(_local)

func update_surface(d) -> bool:
	# A customized Bone set no longer updates the original shared arm set.
	if not sets.has("chest"): return _default_arms.set_driver_poses(d.arm_poses)
	for i in d.arm_poses.size(): _world[i] = d.arm_poses[i]
	return sets.chest.set_driver_poses(_world)
