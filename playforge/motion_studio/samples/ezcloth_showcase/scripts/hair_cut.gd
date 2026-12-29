extends RefCounted
const Fold = preload("res://scripts/repair_fold.gd")
const Profile = preload("res://scripts/ezcloth_profiles/cut.gd")

var gravity_vector := Vector3.DOWN

const WaistCutPatch = preload("res://scripts/waist_cut_patch.gd")
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
## Cut the live EzCloth cards and partition the corresponding skinned hair triangles.
## Works on instance-local solver arrays. The imported GLBs stay untouched.
const ChestPanels = preload("res://scripts/shogun_chest_panels.gd")
var chest_panels: ChestPanels
var actor
var hair
var cuts := 0
var _cut_age := 0.0
var _preparing := false
var _settled_step := 0
# 일부만 잘려 매달린 채 진자·바람 물리 시뮬레이션 중인 조각 목록.
var partial_cuts := 0
var hanging_flaps: Array[Dictionary] = []
var removed := {}
var debris := []
var detached_triangles := 0
# 절단선을 가로지르는 삼각형을 정확히 분할(클리핑)한 누적 횟수
var split_triangles := 0
var _limits := {}
var _surfaces := []
# Immutable sibling surfaces share their buffers across cuts and model LODs.
var _static_arrays := {}
var _lod_indices := {}
var _original := {}
var _bone_strand := {}

var _is_shogun := false
var _shogun_lanes: Array[Dictionary] = []
var _last_rig_pos := Vector3.ZERO

# Interactive cuts yield between bounded batches. Keep the synchronous API
# for offline captures and callers that need the exact hit result immediately.
var _deadline := 0
var _cancelled := false
var _queue := []
var _poses := {}
var _centers := {}
var _pending_parts := []
var _pending_meshes := {}
var _last_prepare_frame := -1
var _slice_frame := -1
var _fx_until := 0
var _burst_deadline := 0
var _release_frame := -1
var _slices_this_frame := 0
var _running := false
var _gesture := {}
var _slice_usec := Profile.SLICE_USEC
signal stroke_finished(hit: bool)
signal repair_revealed
signal _slice_ready
var _resume_callback: JavaScriptObject
var _slice_channel: JavaScriptObject

func _resume_cut(_args: Array) -> void:
	_slice_ready.emit()

func enqueue_stroke(cam: Camera3D, start: Vector2, end: Vector2, fx_ms := 0, gesture := {}) -> void:
	if start.distance_to(end) < 4: return
	var view := Camera3D.new()
	view.projection = cam.projection
	view.size = cam.size
	view.fov = cam.fov
	view.keep_aspect = cam.keep_aspect
	view.h_offset = cam.h_offset
	view.v_offset = cam.v_offset
	view.current = false
	actor.add_child(view)
	view.top_level = true
	view.global_transform = cam.global_transform
	_queue.append([view,start,end,Time.get_ticks_msec()+fx_ms if fx_ms > 0 else 0,gesture])
	if not _running: _drain()

func _drain() -> void:
	_running = true
	if OS.has_feature("web"):
		_resume_callback = JavaScriptBridge.create_callback(_resume_cut)
		# Yield via browser tasks without nested timer clamping.
		_slice_channel = JavaScriptBridge.create_object("MessageChannel")
		_slice_channel.port1.onmessage = _resume_callback
	while not _queue.is_empty():
		var request: Array = _queue.pop_front()
		_fx_until = request[3]
		_gesture = request[4]
		_slice_usec = Profile.SLICE_USEC if _gesture.is_empty() else 1500
		_cancelled = false
		_deadline = Time.get_ticks_usec() + _slice_usec
		# Never start an extra preparation slice after 7.5 ms, even if a
		# single upload stalls or the browser delays a MessageChannel task.
		_burst_deadline = _deadline + 2 * Profile.SLICE_USEC
		_release_frame = Engine.get_process_frames()
		# All surfaces see the same skeleton even if the animation advances.
		for s in _surfaces:
			var skin: Skin = s.node.skin
			if not _poses.has(skin): _poses[skin] = _skin_poses(skin)
		if _is_shogun:
			for id in _shogun_lanes.size():
				for row in _shogun_lanes[id].rows:
					_centers[Vector2i(id,row)] = center(id,row)
		var hit := await _stroke(request[0],request[1],request[2])
		_deadline = 0
		_poses.clear()
		_centers.clear()
		if is_instance_valid(request[0]): request[0].queue_free()
		if not _cancelled and is_instance_valid(actor):
			for node in _pending_meshes: node.mesh = _pending_meshes[node]
			for part in _pending_parts:
				if is_instance_valid(part): part.show()
		_pending_meshes.clear()
		_pending_parts.clear()
		stroke_finished.emit(hit and not _cancelled)
		_cancelled = false
	if _slice_channel:
		_slice_channel.port1.close()
		_slice_channel.port2.close()
		_slice_channel = null
	_resume_callback = null
	_gesture = {}
	_running = false

func _next_frame() -> bool:
	# A slow WebGL draw must not gate every batch. Returning to the event
	# loop also lets the browser deliver input between slices on one thread.
	var frame := Engine.get_process_frames()
	if frame != _slice_frame:
		_slice_frame = frame
		_slices_this_frame = 0
	# MessageChannel tasks can otherwise run back to back until the browser
	# misses a draw. Leave room for the active pose and mesh submission.
	# Use the spare submission slot during the held tick. Once rendering
	# resumes, keep the normal two-task cap even if a GPU fence is pending.
	var tasks := 2
	if _fx_until > 0 and Time.get_ticks_msec() < _fx_until:
		if frame == _release_frame and not RenderingServer.render_loop_enabled:
			tasks = 3 if Time.get_ticks_usec() < _burst_deadline else 0
		elif _deadline and Time.get_ticks_usec() - _deadline > Profile.SLICE_USEC:
			# If an indivisible pack overran its slice, give the next draw priority.
			tasks = 0
	if _resume_callback and _slices_this_frame < tasks:
		_slices_this_frame += 1
		_slice_channel.port2.postMessage(0)
		await _slice_ready
	else:
		await actor.get_tree().process_frame
	if not is_instance_valid(actor) or not actor.is_inside_tree(): _cancelled = true
	if not _cancelled:
		_deadline = Time.get_ticks_usec() + _slice_usec
	return not _cancelled

func setup(a) -> void:
	actor = a
	chest_panels = null
	hair = a.hair
	_is_shogun = (str(a.source) == "shogun")
	_surfaces.clear()
	_static_arrays.clear()
	_lod_indices.clear()
	_original.clear()
	_bone_strand.clear()
	_shogun_lanes.clear()
	hanging_flaps.clear()
	partial_cuts = 0
	_last_rig_pos = actor.rig.global_position if actor and actor.rig else Vector3.ZERO
	if _is_shogun:
		_setup_shogun(a)
		_warm_materials()
		return
	for key in ["standard_links","bend_links","stretch_links","sim_quads","p_inv_mass"]:
		_original[key] = hair.get(key).duplicate()
	for id in hair.strands.size():
		var st: Dictionary = hair.strands[id]
		for b in st.bones: _bone_strand[b] = id
	for slot in actor.translucent_slots:
		if slot.kind != "hair": continue
		var mesh: MeshInstance3D = slot.mesh
		var tail := "PonyTail" in mesh.name
		if actor.source == "tachy" and slot.surface == 4: continue
		var arr := mesh.mesh.surface_get_arrays(slot.surface)
		var fmt: int = mesh.mesh.surface_get_format(slot.surface)
		var ids: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var owners := PackedInt32Array()
		owners.resize(arr[0].size())
		var joints: PackedInt32Array = arr[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
		for v in owners.size():
			var best := 0.0
			owners[v] = hair._tail_strand_ids[0] if tail and not hair._tail_strand_ids.is_empty() else -1
			for i in 4:
				var j := v*4+i
				if weights[j] <= best: continue
				var bone := mesh.skin.get_bind_bone(joints[j])
				if _bone_strand.has(bone):
					best = weights[j]
					owners[v] = _bone_strand[bone]
		_group_cards(ids,owners)
		_surfaces.append({"node":mesh,"slot":slot.surface,"mat":slot.translucent,"arr":arr,"fmt":fmt,
			"ids":ids,"owners":owners,"orig_owners":owners.duplicate(),"original":mesh.mesh,"group_cards":true})

	_warm_materials()

func _warm_materials() -> void:
	# Reading unchanged geometry from a live WebGL buffer stalls the GPU.
	# Gather only siblings outside the cut slots, once before the first draw.
	var warmed := {}
	var slots := {}
	for s in _surfaces:
		if not slots.has(s.node): slots[s.node] = {}
		slots[s.node][s.slot] = true
	for node: MeshInstance3D in slots:
		var mesh := node.mesh as ArrayMesh
		for idx in mesh.get_surface_count():
			if slots[node].has(idx): continue
			if not _static_arrays.has(node): _static_arrays[node] = {}
			_static_arrays[node][idx] = mesh.surface_get_arrays(idx)
	for s in _surfaces:
		s.grow = s.group_cards or s.node.name == "M16_WaistCloth"
		var source: ShaderMaterial = s.original.surface_get_material(s.slot)
		s.fold_material = _growth_material(source)
		s.bind_arrays = s.arr.duplicate(true)
		s.bind_mesh = s.original
		if OS.has_feature("web"):
			var key := [source.shader, s.fmt]
			if not warmed.has(key):
				warmed[key] = true
				_warm_growth(s)

# The translucent fringe also draws the entire card. Keep its clock private
# to the overlay, without cloning shaders or textures from the intact hair.
func _growth_material(source: ShaderMaterial) -> ShaderMaterial:
	var copy := source.duplicate() as ShaderMaterial
	if source.next_pass is ShaderMaterial:
		copy.next_pass = _growth_material(source.next_pass)
	return copy

# Compile the skinned CUSTOM2 layout with the initial model draw. A degenerate
# triangle exercises the real vertex layout without writing any pixels.
func _warm_growth(s: Dictionary) -> void:
	var data: Array = s.arr.duplicate()
	var count: int = data[Mesh.ARRAY_VERTEX].size()
	if count == 0: return
	for i in Mesh.ARRAY_INDEX:
		if data[i] != null: data[i] = data[i].slice(0,int(data[i].size()/count))
	data[Mesh.ARRAY_INDEX] = PackedInt32Array([0,0,0])
	var warm := Fold.new()
	warm.setup(data, s.fmt, s.fold_material, data[Mesh.ARRAY_INDEX], {}, -1, true)
	warm._grow_batch()
	var node := _repair_instance(s.node, warm.result.mesh)
	RenderingServer.frame_post_draw.connect(node.queue_free, CONNECT_ONE_SHOT)
	# Detached pieces use an unskinned layout. Prime its two material passes
	# too, so their first submission is not on the release frame.
	for slot in [Mesh.ARRAY_BONES, Mesh.ARRAY_WEIGHTS, Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV2,
			Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
		data[slot] = null
	var detached := ArrayMesh.new()
	var format := int(s.fmt) & (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	detached.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data, [], {}, format)
	detached.surface_set_material(0, s.mat)
	var preview := MeshInstance3D.new()
	preview.mesh = detached
	preview.custom_aabb = s.node.get_aabb().grow(0.1)
	s.node.add_child(preview)
	RenderingServer.frame_post_draw.connect(preview.queue_free, CONNECT_ONE_SHOT)

func _drop_fold(s: Dictionary) -> void:
	s.erase("builder")
	if s.has("fold"):
		if is_instance_valid(s.fold.node): s.fold.node.free()
		s.erase("fold")

# 쇼군 전체 19개 EzCloth 스트립(헤어 5 + 허리천 4 + 어깨갑옷 2 + 장식 4 + 힙플랩 2 + 로인클로스 2)을
# suit.setup() 이후 라이브 ArrayMesh(SHOGUN_FABRIC/CUSTOM0 보존)에 직접 바인딩한다.
func _setup_shogun(a) -> void:
	for node in a.tear_meshes:
		if node.name == "M02_Upperbody":
			var panels := ChestPanels.new()
			if panels.bind(node) and panels.setup_cloth(a.rig):
				chest_panels = panels
				a.chest_cloth = panels
			else: push_warning("Shogun chest plate topology mismatch")
	var strip_count: int = a.get_cut_strip_count()
	var bone_by_mesh := {}
	for sid in strip_count:
		var st: Dictionary = a.get_cut_strip(sid)
		_shogun_lanes.append(st)
		var mnames: Array = st.get("mesh_names", [])
		for mname in mnames:
			var mk := str(mname)
			if not bone_by_mesh.has(mk):
				bone_by_mesh[mk] = {}
			if bool(st.get("is_waist", false)):
				for wc in st.get("waist_cols", []):
					bone_by_mesh[mk][int(wc.bl)] = sid
					bone_by_mesh[mk][int(wc.br)] = sid
			else:
				for b in st.ids:
					bone_by_mesh[mk][int(b)] = sid
	for cm in a.cut_meshes:
		var node: MeshInstance3D = cm.node
		var sname := str(cm.name)
		var live_mesh := node.mesh as ArrayMesh
		if live_mesh == null or live_mesh.get_surface_count() == 0:
			continue
		var arr := live_mesh.surface_get_arrays(0)
		var fmt := live_mesh.surface_get_format(0)
		var mat: Material = live_mesh.surface_get_material(0)
		var ids: PackedInt32Array = (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).duplicate()
		var owners := PackedInt32Array()
		owners.resize((arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
		owners.fill(-1)
		var joints: PackedInt32Array = arr[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
		var bmap: Dictionary = bone_by_mesh.get(sname, {})
		var do_group := bool(cm.get("group_cards", false))
		for v in owners.size():
			var best := 0.25 if not do_group else 0.0
			for i in 4:
				var j := v * 4 + i
				if weights[j] <= best:
					continue
				var bone := node.skin.get_bind_bone(joints[j])
				if bmap.has(bone):
					best = weights[j]
					owners[v] = int(bmap[bone])
		if sname == "M01_lowerbody":
			_expand_shogun_lowerbody_owners(a, node, arr, ids, owners)
		if do_group:
			_group_cards(ids, owners)
		_surfaces.append({"node": node, "slot": 0, "mat": mat, "arr": arr, "fmt": fmt,
			"ids": ids, "owners": owners, "orig_owners": owners.duplicate(), "original": live_mesh, "group_cards": do_group})

# M01_lowerbody에서 본 가중치가 pelvis 전용인 상단 마운팅 캡(loincloth_fr) 및 힙플랩 상단 경계 정점을
# 본체(pelvis+thigh_twist 다리 섬)를 건드리지 않고 해당 EzCloth 스트립 소유로 확장한다.
func _expand_shogun_lowerbody_owners(a, node: MeshInstance3D, arr: Array, ids: PackedInt32Array, owners: PackedInt32Array) -> void:
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var joints: PackedInt32Array = arr[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
	var lc_fr_sid := -1
	for sid in _shogun_lanes.size():
		if str(_shogun_lanes[sid].get("name", "")) == "loincloth_fr":
			lc_fr_sid = sid
			break
	var root := PackedInt32Array()
	root.resize(verts.size())
	for i in root.size():
		root[i] = i
	for k in range(0, ids.size(), 3):
		var ra := ids[k]
		while root[ra] != ra:
			ra = root[ra]
		for j in [1, 2]:
			var rb := ids[k + j]
			while root[rb] != rb:
				rb = root[rb]
			if ra != rb:
				root[rb] = ra
	var dom_pelvis := PackedByteArray()
	dom_pelvis.resize(verts.size())
	for v in verts.size():
		var ra := v
		while root[ra] != ra:
			ra = root[ra]
		root[v] = ra
		var tw := -1.0
		var tb := -1
		for i in 4:
			var w := weights[v * 4 + i]
			if w > tw:
				tw = w
				tb = node.skin.get_bind_bone(joints[v * 4 + i])
		if tb >= 0 and a.rig.get_bone_name(tb) == "pelvis":
			dom_pelvis[v] = 1
	var comps := {}
	for v in verts.size():
		var c := root[v]
		var p: Vector3 = verts[v]
		if not comps.has(c):
			comps[c] = {
				"cnt": 0, "owned": {}, "pelvis_only_unowned": true, "all_pelvis": true,
				"xmin": p.x, "xmax": p.x, "ymin": p.y, "ymax": p.y, "zmin": p.z, "zmax": p.z,
			}
		var info: Dictionary = comps[c]
		info.cnt = int(info.cnt) + 1
		info.xmin = minf(float(info.xmin), p.x)
		info.xmax = maxf(float(info.xmax), p.x)
		info.ymin = minf(float(info.ymin), p.y)
		info.ymax = maxf(float(info.ymax), p.y)
		info.zmin = minf(float(info.zmin), p.z)
		info.zmax = maxf(float(info.zmax), p.z)
		if dom_pelvis[v] == 0:
			info.all_pelvis = false
		if owners[v] >= 0:
			var owned: Dictionary = info.owned
			var sid := owners[v]
			owned[sid] = int(owned.get(sid, 0)) + 1
		elif dom_pelvis[v] == 0:
			info.pelvis_only_unowned = false
	var assign_comp := {}
	for c in comps:
		var info: Dictionary = comps[c]
		var cnt := int(info.cnt)
		var owned: Dictionary = info.owned
		if owned.size() == 1 and bool(info.pelvis_only_unowned):
			var sid := int(owned.keys()[0])
			if int(owned[sid]) * 2 >= cnt:
				assign_comp[c] = sid
		elif lc_fr_sid >= 0 and bool(info.all_pelvis) and cnt <= 32:
			var cx: float = 0.5 * (float(info.xmin) + float(info.xmax))
			if absf(cx) < 0.06 and float(info.zmin) >= 0.112 and float(info.ymin) >= 1.12 and float(info.ymax) <= 1.21:
				assign_comp[c] = lc_fr_sid
	if assign_comp.is_empty():
		return
	for v in verts.size():
		var c := root[v]
		if assign_comp.has(c) and owners[v] < 0:
			owners[v] = int(assign_comp[c])

# A long hair card may blend from Head to multiple neighbor bones. Voting once
# per connected card prevents an isolated tuft when the dominant bone changes.
func _group_cards(ids: PackedInt32Array, owners: PackedInt32Array) -> void:
	var root := PackedInt32Array()
	root.resize(owners.size())
	for i in root.size(): root[i] = i
	for k in range(0,ids.size(),3):
		var a := ids[k]
		while root[a] != a:
			root[a] = root[root[a]]
			a = root[a]
		for j in range(1,3):
			var b := ids[k+j]
			while root[b] != b:
				root[b] = root[root[b]]
				b = root[b]
			if a != b: root[b] = a
	var votes := {}
	var winner := {}
	for v in owners.size():
		var a := v
		while root[a] != a:
			root[a] = root[root[a]]
			a = root[a]
		root[v] = a
		if owners[v] == -1: continue
		var id := owners[v]
		if not votes.has(a):
			votes[a] = {}
			winner[a] = id
		votes[a][id] = votes[a].get(id,0)+1
		if votes[a][id] > votes[a][winner[a]]: winner[a] = id
	for v in owners.size(): owners[v] = winner.get(root[v],-1)

func reset() -> void:
	if _running:
		_cancelled = true
		for request in _queue: request[0].queue_free()
		_queue.clear()
		for s in _surfaces:
			if not s.has("repair"): s.repair = {}
	_restore_meshes()
	if not _is_shogun: hair.reset_state()

func _restore_meshes() -> void:
	if chest_panels: chest_panels.restore()
	_preparing = false
	_cut_age = 0.0
	for s in _surfaces:
		_drop_fold(s)
		if not s.erase("repair"): continue
		s.node.mesh = s.original
		if s.bind_mesh != s.original:
			s.bind_mesh = s.original
			s.bind_arrays = s.original.surface_get_arrays(s.slot)
		# Clipping appends to packed arrays in place. A shallow copy would
		# grow the cached bind vertices but leave orig_owners unchanged.
		s.arr = s.bind_arrays.duplicate(true)
		s.ids = s.arr[Mesh.ARRAY_INDEX]
		s.owners = s.orig_owners.duplicate()
	for f in hanging_flaps:
		if is_instance_valid(f.node): f.node.free()
	hanging_flaps.clear()
	partial_cuts = 0
	split_triangles = 0
	if _is_shogun:
		actor.cut_hair_lanes.clear()
		actor.cut_strips.clear()
	else:
		for key in _original: hair.set(key,_original[key].duplicate())
	for d in debris:
		if is_instance_valid(d.node): d.node.free()
	debris.clear()
	removed.clear()
	_limits.clear()
	cuts = 0
	detached_triangles = 0

func _head() -> Transform3D:
	return actor.rig.global_transform * actor.rig.get_bone_global_pose(hair.head_bone)

func center(id: int, row: int) -> Vector3:
	if not _centers.is_empty() and _centers.has(Vector2i(id,row)):
		return _centers[Vector2i(id,row)]
	if _is_shogun:
		var lane: Dictionary = _shogun_lanes[clampi(id, 0, _shogun_lanes.size() - 1)]
		if bool(lane.get("is_waist", false)):
			var wcols: Array = lane.waist_cols
			var rc := clampi(row, 0, wcols.size() - 1)
			var wc: Dictionary = wcols[rc]
			var pl: Vector3 = actor.rig.get_bone_global_pose(int(wc.bl)) * (wc.rl as Vector3)
			var pr: Vector3 = actor.rig.get_bone_global_pose(int(wc.br)) * (wc.rr as Vector3)
			return actor.rig.global_transform * ((pl + pr) * 0.5)
		var ids: PackedInt32Array = lane.ids
		var rests: Array = lane.rests
		var r := clampi(row, 0, ids.size() - 1)
		return actor.rig.global_transform * actor.rig.get_bone_global_pose(ids[r]) * (rests[r] as Vector3)
	var st: Dictionary = hair.strands[id]
	return _head() * ((hair.p_pos[st.left_ids[row]]+hair.p_pos[st.right_ids[row]])*0.5)

func _strip_anchor_bone(id: int, row: int) -> int:
	if _is_shogun:
		var lane: Dictionary = _shogun_lanes[clampi(id, 0, _shogun_lanes.size() - 1)]
		if bool(lane.get("is_waist", false)):
			var wcols: Array = lane.waist_cols
			return int(wcols[clampi(row, 0, wcols.size() - 1)].bl)
		var ids: PackedInt32Array = lane.ids
		return int(ids[clampi(row, 0, ids.size() - 1)])
	return int(hair.head_bone)

func _make_flap_cloth(bone_xf: Transform3D, anchor_local: Vector3, rest_dir_local: Vector3,
		arm_len: float) -> Dictionary:
	var rest_local := PackedVector3Array()
	var weights := PackedFloat32Array()
	var width_axis := rest_dir_local.cross(Vector3.UP)
	if width_axis.length_squared() < 1e-6:
		width_axis = rest_dir_local.cross(Vector3.RIGHT)
	width_axis = width_axis.normalized()
	for row in 4:
		for col in 3:
			var across := float(col - 1) * arm_len * Profile.FLAP_WIDTH
			var along := float(row) / 3.0
			var point := anchor_local + rest_dir_local * arm_len * along + width_axis * across
			rest_local.append(point)
			weights.append(0.0 if row == 0 else 1.0)
	var targets := bone_xf * rest_local
	var cloth := Cloth.new()
	if not cloth.configure(targets, Cloth.grid_indices(3, 4), weights, Profile.FLAP):
		return {}
	return {"cloth": cloth, "rest_local": rest_local, "rest_dir_local": rest_dir_local,
		"arm_len": arm_len}

func _advance_hanging_cloth(flap: Dictionary, dt: float, wind_w: Vector3) -> void:
	var a_bone := int(flap.anchor_bone)
	var bone_xf: Transform3D = actor.rig.global_transform * actor.rig.get_bone_global_pose(a_bone)
	var anchor_w: Vector3 = bone_xf * (flap.anchor_local as Vector3)
	var targets: PackedVector3Array = bone_xf * (flap.rest_local as PackedVector3Array)
	var cloth = flap.cloth
	cloth.acceleration = gravity_vector * (-Profile.FLAP.gravity.z * 0.01)
	if not cloth.solver.set_wind(wind_w): return
	if not cloth.step(targets, Transform3D.IDENTITY, [], minf(dt, Profile.MAX_DT), false):
		return
	var points: PackedVector3Array = cloth.points
	var hinge := points[1]
	var tip := points[10]
	var cur_dir := (tip - hinge).normalized()
	if cur_dir.is_zero_approx():
		cur_dir = (bone_xf.basis * (flap.rest_dir_local as Vector3)).normalized()
	flap.cur_dir = cur_dir
	flap.prev_anchor = anchor_w
	flap.age = float(flap.get("age", 0.0)) + dt
	var rest_dir_w := (bone_xf.basis * (flap.rest_dir_local as Vector3)).normalized()
	flap.node.global_transform = Transform3D(Basis(Quaternion(rest_dir_w, cur_dir)), anchor_w)

# 기존 매달린 조각(hanging_flap)을 다시 베면 완전 분리되어 낙하 파편(debris)으로 전환한다.
func _sever_hanging_flaps(cam: Camera3D, start: Vector2, end: Vector2) -> bool:
	if hanging_flaps.is_empty():
		return false
	var blade := (end - start).normalized()
	var severed_any := false
	var affected := {}
	for i in range(hanging_flaps.size() - 1, -1, -1):
		var flap: Dictionary = hanging_flaps[i]
		if not is_instance_valid(flap.node):
			hanging_flaps.remove_at(i)
			continue
		var category := _category(flap.strip_id)
		if affected.get(category,0) >= Profile.STROKE_LIMITS[category]: continue
		if flap.has("patch"):
			if not flap.patch.recut(actor, cam, start, end): continue
			affected[category] = affected.get(category,0)+1
			if flap.patch.fraction < 0.9999:
				severed_any = true
				continue
		var hinge_w: Vector3 = flap.node.global_position
		var arm := maxf(float(flap.arm_len), 0.08)
		var tip_w: Vector3 = hinge_w + (flap.cur_dir as Vector3) * arm
		var mid_w: Vector3 = hinge_w.lerp(tip_w, 0.55)
		var h_s := cam.unproject_position(hinge_w)
		var t_s := cam.unproject_position(tip_w)
		var m_s := cam.unproject_position(mid_w)
		var side_n := (t_s - h_s).orthogonal().normalized() * 18.0
		var hit_len := Geometry2D.segment_intersects_segment(start - blade * 6, end + blade * 6, h_s, t_s) is Vector2
		var hit_bar := Geometry2D.segment_intersects_segment(start - blade * 6, end + blade * 6, m_s - side_n, m_s + side_n) is Vector2
		if not flap.has("patch") and not hit_len and not hit_bar:
			continue
		if not flap.has("patch"): affected[category] = affected.get(category,0)+1
		var sid := int(flap.strip_id)
		var row := int(flap.row)
		actor.cut_strips[sid] = {"mode": "full", "row": row}
		var kick := cam.global_basis.x * blade.x * 0.24 + cam.global_basis.z * 0.16
		_detach(flap.node, kick)
		hanging_flaps.remove_at(i)
		cuts += 1
		severed_any = true
	return severed_any

func _filter_hair_links() -> void:
	hair.standard_links = hair.standard_links.filter(func(l): return not (l.a in removed or l.b in removed))
	hair.bend_links = hair.bend_links.filter(func(l): return not (l.a in removed or l.b in removed))
	hair.stretch_links = hair.stretch_links.filter(func(l): return not (l.idx in removed or l.anchor in removed))
	hair.sim_quads = hair.sim_quads.filter(func(q): return not (q.a in removed or q.b in removed or q.c in removed or q.d in removed))

# 절단선이 라이브 삼각형으로 남아 있는 스트립 폭 중 일부(15%~86%)만 지나갔는지 판정하고 힌지 좌표를 계산한다.
func _classify_strip_cut(id: int, cam: Camera3D, start: Vector2, end: Vector2, blade: Vector2, cut_mid_w: Vector3, skin_cache: Array) -> Dictionary:
	var seg_len := start.distance_to(end)
	var u_min := INF
	var u_max := -INF
	var band_pts_w: Array[Vector3] = []
	var band_us: Array[float] = []
	var cut_mid_s := cam.unproject_position(cut_mid_w)
	var perp := Vector2(-blade.y, blade.x)
	var band_px := 48.0
	for si in _surfaces.size():
		var s: Dictionary = _surfaces[si]
		var xyz: PackedVector3Array = skin_cache[si] if si < skin_cache.size() else await _skin(s)
		var owner: PackedInt32Array = s.owners
		var live_ids: PackedInt32Array = s.ids
		var live := PackedByteArray()
		live.resize(owner.size())
		for li in live_ids.size():
			if _deadline and li % 2048 == 0 and Time.get_ticks_usec() >= _deadline:
				if not await _next_frame(): return {}
			live[live_ids[li]] = 1
		for v in owner.size():
			if _deadline and v % 512 == 0 and Time.get_ticks_usec() >= _deadline:
				if not await _next_frame(): return {}
			if live[v] == 0 or owner[v] != id:
				continue
			var ps := cam.unproject_position(xyz[v])
			if absf((ps - cut_mid_s).dot(perp)) > band_px:
				continue
			var u := (ps - start).dot(blade)
			u_min = minf(u_min, u)
			u_max = maxf(u_max, u)
			band_pts_w.append(xyz[v])
			band_us.append(u)
	if u_min == INF or u_max - u_min < 6.0:
		return {"partial": false, "hinge_world": cut_mid_w, "hinge_side": 1.0}
	var cut_lo := maxf(0.0, u_min)
	var cut_hi := minf(seg_len, u_max)
	var coverage := clampf((cut_hi - cut_lo) / maxf(u_max - u_min, 1.0), 0.0, 1.0)
	var is_partial := coverage >= 0.15 and coverage <= 0.86
	if not is_partial:
		return {"partial": false, "hinge_world": cut_mid_w, "hinge_side": 1.0}
	var hinge_side := 1.0 if seg_len < u_max - 2.0 else -1.0
	var hinge_sum := Vector3.ZERO
	var hinge_n := 0
	var span := u_max - u_min
	for i in band_pts_w.size():
		if (hinge_side > 0.0 and band_us[i] >= u_max - span * 0.22) or (hinge_side < 0.0 and band_us[i] <= u_min + span * 0.22):
			hinge_sum += band_pts_w[i]
			hinge_n += 1
	var hinge_w := (hinge_sum / float(hinge_n)) if hinge_n > 0 else cut_mid_w
	return {"partial": true, "hinge_world": hinge_w, "hinge_side": hinge_side}

func stroke(cam: Camera3D, start: Vector2, end: Vector2, gesture := {}) -> bool:
	if _running: return false
	_gesture = gesture
	var hit: bool = _stroke.call(cam,start,end)
	_gesture = {}
	return hit

func _stroke(cam: Camera3D, start: Vector2, end: Vector2) -> bool:
	if start.distance_to(end) < 4: return false
	var hit := await _cut(cam, start, end)
	if hit:
		# A cut during preparation discards only the private buffers. During
		# animation the completed bands already belong to the live index list.
		var changed := {}
		for s in _surfaces:
			var had_fold: bool = s.has("fold")
			_drop_fold(s)
			if not had_fold: continue
			if _settled_step > 0:
				for pieces in s.repair.values():
					for i in range(pieces.size()-1,-1,-1):
						var piece: Dictionary = pieces[i]
						if not piece.has("bands"): continue
						var pending := PackedInt32Array()
						for ids in piece.bands.values(): pending.append_array(ids)
						if pending.is_empty(): pieces.remove_at(i)
						else: piece.ids = pending
			if _settled_step > 0: changed[s.node] = s.original
		for node in changed:
			await _rebuild_hair(node,changed[node])
			if _running and _cancelled: return false
		_preparing = true
		_settled_step = 0
		_cut_age = 0.0
	return hit

func _cut(cam: Camera3D, start: Vector2, end: Vector2) -> bool:
	# 기존 절단선의 연결 폭을 먼저 갱신한다.
	if _sever_hanging_flaps(cam, start, end):
		return true
	if not _gesture.is_empty():
		if _gesture.faces >= Profile.FACE_TARGET: return false
		if not _is_shogun and _gesture.counts.get("hair",0) >= Profile.STROKE_LIMITS.hair: return false
	if _is_shogun:
		if chest_panels and cam.global_basis.z.dot(actor.global_basis.z) > 0.25:
			var skin := chest_panels.source.skin
			var poses: Array[Transform3D] = _poses[skin] if _poses.has(skin) else _skin_poses(skin)
			var points := chest_panels.pose(poses)
			var hit := chest_panels.intersect(cam,start,end,points)
			if hit:
				var mask := hit & ~chest_panels.missing
				if not mask: return false
				var blade := (end-start).normalized()
				for i in chest_panels.panels.size():
					if not (mask & (1 << i)): continue
					var piece := chest_panels.fragment(i,points)
					actor.get_parent().add_child(piece)
					piece.global_position = points[chest_panels.panels[i][0]]
					_detach(piece,cam.global_basis.x * blade.x * 0.20 + cam.global_basis.z * 0.12)
					detached_triangles += chest_panels.panels[i].size() / 3
				chest_panels.remove(mask)
				cuts += 1
				return true
		return await _stroke_shogun(cam, start, end)
	var selected := {}
	var blade := (end-start).normalized()
	for id in hair.strands.size():
		if not _gesture.is_empty() and _gesture.lanes.has(id): continue
		var st: Dictionary = hair.strands[id]
		# Protect the occluded fringe from strokes on the back of the head.
		var facing := cam.global_basis.z.dot(actor.global_basis.z)
		if st.zone == hair.Zone.FRONT_BANG and facing < -0.2: continue
		if st.zone == hair.Zone.PONYTAIL and facing > 0.8: continue
		var stop: int = _limits.get(id,st.rows)
		for r in range(1,stop):
			var a := cam.unproject_position(center(id,r-1))
			var b := cam.unproject_position(center(id,r))
			var la := cam.unproject_position(_head() * hair.p_pos[st.left_ids[r-1]])
			var lb := cam.unproject_position(_head() * hair.p_pos[st.left_ids[r]])
			var ra := cam.unproject_position(_head() * hair.p_pos[st.right_ids[r-1]])
			var rb := cam.unproject_position(_head() * hair.p_pos[st.right_ids[r]])
			# EVE's visual tail extends past the last bone by about 30 cm.
			if st.zone == hair.Zone.PONYTAIL and r == st.rows-1:
				var ext: Vector2 = (b-a).normalized()*(0.30*cam.get_viewport().size.y/cam.size)
				b += ext; lb += ext; rb += ext
			var along := INF
			for hit in [Geometry2D.segment_intersects_segment(start-blade*6,end+blade*6,a,b),
					Geometry2D.segment_intersects_segment(start-blade*6,end+blade*6,la,lb),
					Geometry2D.segment_intersects_segment(start-blade*6,end+blade*6,ra,rb)]:
				if hit is Vector2: along = minf(along, (hit-start).dot(blade))
			if along == INF: continue
			var side := signf(blade.cross(b-a))
			if side == 0.0: side = 1.0
			# 한쪽 레일에만 닿아도 헤어는 절단선 아래를 즉시 분리한다.
			selected[id] = {"along": along, "row": r, "side": side, "partial": false}
			break
	if selected.is_empty(): return false
	var broken := {}
	var changed := {}
	var plan := await _plan(selected,cam,start,blade)
	for job in plan:
		var surface: Dictionary = job.surface
		if await _split_surface(job, cam, start, blade, selected, broken):
			changed[surface.node] = surface.original
		if _running and _cancelled: return false
	if broken.is_empty(): return false
	for node in changed:
		await _rebuild_hair(node,changed[node])
		if _running and _cancelled: return false
	for id in broken:
		var info: Dictionary = selected[id]
		var row: int = info.row
		var st: Dictionary = hair.strands[id]
		for r in range(row,st.rows):
			for p in [st.left_ids[r],st.right_ids[r]]:
				removed[p] = true
		_limits[id] = row
	for p in removed: hair.p_inv_mass[p] = 0.0
	_filter_hair_links()
	cuts += 1
	return true

# 쇼군 전체 19개 EzCloth 스트립 절단(전 구역 라이브 삼각형 판정 + 상부까지 반복 절단 + 부분 매달림/완전 낙하).
func _stroke_shogun(cam: Camera3D, start: Vector2, end: Vector2) -> bool:
	var blade := (end - start).normalized()
	var s_ext := start - blade * 6.0
	var e_ext := end + blade * 6.0
	var facing := cam.global_basis.z.dot(actor.global_basis.z)
	var occluded := {}
	for sid in _shogun_lanes.size():
		var st: Dictionary = _shogun_lanes[sid]
		var st_name := str(st.get("name", ""))
		var hl := int(st.get("hair_lane", -1))
		if st_name == "loincloth_fr" and facing < -0.25:
			occluded[sid] = true
		elif st_name == "loincloth_bk" and facing > 0.25:
			occluded[sid] = true
		elif hl >= 0 and hl <= 2 and facing > 0.65:
			occluded[sid] = true

	# 각 표면 스키닝을 한 번만 수행해 히트 판정/부분절단 분류/삼각형 클리핑에서 재사용한다.
	var skin_cache: Array[PackedVector3Array] = []
	var first_hit := {}
	var screens: Array[PackedVector2Array] = []
	var hit_sum := {}
	var hit_cnt := {}
	var waist_spans := {}
	for s in _surfaces:
		var xyz := await _skin(s)
		if _running and _cancelled: return false
		skin_cache.append(xyz)
		var screen_pts := PackedVector2Array()
		screen_pts.resize(xyz.size())
		for v in xyz.size():
			if _deadline and v % 512 == 0 and Time.get_ticks_usec() >= _deadline:
				if not await _next_frame(): return false
			screen_pts[v] = cam.unproject_position(xyz[v])
		screens.append(screen_pts)
		var ids: PackedInt32Array = s.ids
		var owner: PackedInt32Array = s.owners
		var do_group := bool(s.get("group_cards", true))
		for k in range(0, ids.size(), 3):
			if _deadline and k % 384 == 0 and Time.get_ticks_usec() >= _deadline:
				if not await _next_frame(): return false
			var a := ids[k]
			var b := ids[k + 1]
			var c := ids[k + 2]
			var sid := _tri_owner(owner, a, b, c, do_group)
			if sid < 0 or occluded.has(sid):
				continue
			var pa := screen_pts[a]
			var pb := screen_pts[b]
			var pc := screen_pts[c]
			if _shogun_lanes[sid].is_waist:
				# 폭은 칼날 직선과 교차한 실제 메시 단면에서 측정한다.
				var points := [pa, pb, pc]
				for j in 3:
					var u: Vector2 = points[j] - start
					var v: Vector2 = points[(j + 1) % 3] - start
					var du := blade.cross(u)
					var dv := blade.cross(v)
					if du * dv > 0.0 or absf(du - dv) < 1e-6: continue
					var t := u.lerp(v, du / (du - dv)).dot(blade)
					var span: Vector2 = waist_spans.get(sid, Vector2(INF, -INF))
					waist_spans[sid] = Vector2(minf(span.x, t), maxf(span.y, t))
			var da := blade.cross(pa-start)
			var db := blade.cross(pb-start)
			var dc := blade.cross(pc-start)
			if minf(da,minf(db,dc)) > 0.0 or maxf(da,maxf(db,dc)) < 0.0: continue
			var along := INF
			for hit in [Geometry2D.segment_intersects_segment(s_ext,e_ext,pa,pb),
					Geometry2D.segment_intersects_segment(s_ext,e_ext,pb,pc),
					Geometry2D.segment_intersects_segment(s_ext,e_ext,pc,pa)]:
				if hit is Vector2: along = minf(along, (hit-start).dot(blade))
			if along == INF: continue
			first_hit[sid] = minf(first_hit.get(sid,INF),along)
			var mid_w := (xyz[a] + xyz[b] + xyz[c]) / 3.0
			hit_sum[sid] = (hit_sum.get(sid, Vector3.ZERO) as Vector3) + mid_w
			hit_cnt[sid] = int(hit_cnt.get(sid, 0)) + 1

	# 정점 사이를 스친 얇은 카드 보강용 본 세그먼트 판정(상단/하단 여백 확장 포함)
	var px_per_m := float(cam.get_viewport().size.y) / maxf(cam.size, 1e-4)
	for sid in _shogun_lanes.size():
		if hit_cnt.has(sid) or occluded.has(sid):
			continue
		var st: Dictionary = _shogun_lanes[sid]
		var st_name := str(st.get("name", ""))
		var rows := int(st.rows)
		var c_top := center(sid, 0)
		var c_bot := center(sid, maxi(1, rows - 1))
		var seg_up := (c_top - c_bot).normalized() if c_top.distance_to(c_bot) > 1e-4 else Vector3.UP
		var top_a := cam.unproject_position(c_top + seg_up * 0.08)
		var top_b := cam.unproject_position(c_top)
		if Geometry2D.segment_intersects_segment(s_ext, e_ext, top_a, top_b) is Vector2:
			hit_sum[sid] = c_top + seg_up * 0.03
			hit_cnt[sid] = 1
			continue
		for r in range(1, maxi(2, rows)):
			var a_w := center(sid, r - 1)
			var b_w := center(sid, r)
			var a := cam.unproject_position(a_w)
			var b := cam.unproject_position(b_w)
			if r == rows - 1:
				var seg_dir := b - a
				if seg_dir.length() > 0.5:
					var ext_m := 0.09
					if st_name == "loincloth_fr":
						ext_m = 0.17
					elif st_name == "loincloth_bk":
						ext_m = 0.12
					elif str(st.kind) == "hair":
						ext_m = 0.10
					b += seg_dir.normalized() * (ext_m * px_per_m)
			if Geometry2D.segment_intersects_segment(s_ext, e_ext, a, b) is Vector2:
				hit_sum[sid] = a_w.lerp(b_w, 0.5)
				hit_cnt[sid] = 1
				break

	if hit_cnt.is_empty():
		return false

	var selected := {}
	for sid in hit_cnt:
		var st: Dictionary = _shogun_lanes[sid]
		var rows := int(st.rows)
		var c0 := center(sid, 0)
		var c1 := center(sid, maxi(1, rows - 1))
		var axis_down := c1 - c0
		var up_dir := (-axis_down).normalized() if axis_down.length() > 1e-4 else Vector3.UP
		# 상단 루트가 항상 남고 칼날 아래쪽이 분리되도록 루트 반대 방향을 절단면 부호로 고정한다.
		var root_w := c0 + up_dir * 0.14
		var d_root := blade.cross(cam.unproject_position(root_w) - start)
		var side := (-1.0 if d_root > 0.0 else 1.0) if absf(d_root) > 1e-3 else signf(blade.cross(cam.unproject_position(c1) - cam.unproject_position(c0)))
		if side == 0.0:
			side = 1.0
		var hit_mid_w := (hit_sum[sid] as Vector3) / float(hit_cnt[sid])
		var row := 0
		if rows > 1 and axis_down.length_squared() > 1e-6:
			var t_row := (hit_mid_w - c0).dot(axis_down) / axis_down.length_squared()
			row = 0 if t_row <= 0.0 else clampi(int(round(t_row * float(rows - 1))), 0, rows - 1)
		if st.kind == "hair":
			selected[sid] = {"row": row, "side": side, "partial": false}
			continue
		if st.is_waist:
			var span: Vector2 = waist_spans.get(sid, Vector2.ZERO)
			var width := span.y - span.x
			if width < 1.0: continue
			var lo := clampf(-span.x / width, 0.0, 1.0)
			var hi := clampf((start.distance_to(end) - span.x) / width, 0.0, 1.0)
			if hi <= lo: continue
			selected[sid] = {"row": row, "side": side, "partial": hi - lo < 0.9999,
				"span": span, "opening": Vector2(lo, hi), "hinge_world": hit_mid_w,
				"hinge_side": 1.0 if hi < 1.0 else -1.0}
			continue
		var cls := await _classify_strip_cut(sid, cam, start, end, blade, hit_mid_w, skin_cache)
		if _running and _cancelled: return false
		selected[sid] = {"row": row, "side": side, "partial": bool(cls.partial), "hinge_world": cls.hinge_world, "hinge_side": float(cls.hinge_side)}

	var broken := {}
	var changed := {}
	# 이번 스트로크에서 새로 생성된 매달린 조각이 아래 정리 루프에 즉시 낙하 처리되지 않도록 기존 개수를 기록한다.
	var prev_flap_count := hanging_flaps.size()
	for sid in selected:
		selected[sid].along = first_hit.get(sid,(cam.unproject_position(hit_sum[sid]/float(hit_cnt[sid]))-start).dot(blade))
	var plan := await _plan(selected,cam,start,blade,skin_cache,screens)
	for job in plan:
		var surface: Dictionary = job.surface
		if await _split_surface(job, cam, start, blade, selected, broken):
			changed[surface.node] = surface.original
		if _running and _cancelled: return false
	if broken.is_empty():
		return false
	for node in changed:
		await _rebuild_hair(node, changed[node])
		if _running and _cancelled: return false
	# 상부를 다시 잘랐을 때 아래쪽에 매달려 있던 기존 조각이 공중에 남지 않도록 낙하 파편으로 전환한다.
	for fi in range(prev_flap_count - 1, -1, -1):
		if fi >= hanging_flaps.size():
			continue
		var fl: Dictionary = hanging_flaps[fi]
		var fl_sid := int(fl.strip_id)
		if not broken.has(fl_sid) or not is_instance_valid(fl.node):
			continue
		var fl_side := float(selected[fl_sid].side)
		if blade.cross(cam.unproject_position(fl.node.global_position) - start) * fl_side > 0.0:
			var kick_f := cam.global_basis.x * blade.x * 0.20 + cam.global_basis.z * 0.12
			_detach(fl.node, kick_f)
			hanging_flaps.remove_at(fi)
	for sid in broken:
		var info: Dictionary = selected[sid]
		var st: Dictionary = _shogun_lanes[sid]
		if bool(info.partial):
			if not actor.cut_strips.has(sid) or str(actor.cut_strips[sid].get("mode", "")) != "full":
				actor.cut_strips[sid] = {"mode": "partial", "row": int(info.row)}
			partial_cuts += 1
		else:
			var new_row := int(info.row)
			if actor.cut_strips.has(sid) and str(actor.cut_strips[sid].get("mode", "")) == "full":
				new_row = mini(int(actor.cut_strips[sid].get("row", new_row)), new_row)
			actor.cut_strips[sid] = {"mode": "full", "row": new_row}
			var hl := int(st.get("hair_lane", -1))
			if hl >= 0:
				actor.cut_hair_lanes[hl] = true
			_limits[sid] = new_row
	cuts += 1
	return true

func set_sibling_lod(node: MeshInstance3D, baked: Dictionary, level: int) -> void:
	_lod_indices.erase(node)
	if level == 0 or not _static_arrays.has(node): return
	var indices := {}
	for idx in _static_arrays[node]:
		if baked.has(idx): indices[idx] = baked[idx][level]
	_lod_indices[node] = indices

func _rebuild_hair(node: MeshInstance3D, original: ArrayMesh) -> void:
	# 클리핑으로 확장된 s.arr 정점 버퍼와 s.ids 인덱스로 라이브 메시를 재구성한다.
	var mesh := ArrayMesh.new()
	for idx in original.get_surface_count():
		if _deadline and Time.get_ticks_usec() >= _deadline:
			if not await _next_frame(): return
		var mat := original.surface_get_material(idx)
		var data: Array
		var fmt: int = original.surface_get_format(idx)
		for s in _surfaces:
			if s.node != node or s.slot != idx: continue
			data = (s.arr as Array).duplicate()
			fmt = int(s.fmt)
			# Godot treats an empty index stream as non-indexed triangles.
			data[Mesh.ARRAY_INDEX] = s.ids if not s.ids.is_empty() else PackedInt32Array([0,0,0])
		if data.is_empty():
			data = _static_arrays[node][idx]
			if _lod_indices.has(node) and _lod_indices[node].has(idx):
				data = data.duplicate()
				data[Mesh.ARRAY_INDEX] = _lod_indices[node][idx]
		# Packing and uploading a surface cannot be interrupted midway.
		if _deadline and Time.get_ticks_usec() + _slice_usec / 2 >= _deadline:
			if not await _next_frame(): return
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data,[],{},fmt)
		mesh.surface_set_material(idx,mat)
		mesh.surface_set_name(idx,original.surface_get_name(idx))
	if _running:
		_pending_meshes[node] = mesh
		# Leave a presentation boundary between packing and exposing new geometry.
		if _resume_callback and not _cancelled:
			await actor.get_tree().process_frame
			if not is_instance_valid(actor) or not actor.is_inside_tree(): _cancelled = true
			_deadline = Time.get_ticks_usec() + _slice_usec
	else: node.mesh = mesh

func _skin_poses(skin: Skin) -> Array[Transform3D]:
	var poses: Array[Transform3D] = []
	for j in skin.get_bind_count():
		poses.append(actor.rig.global_transform * actor.rig.get_bone_global_pose(skin.get_bind_bone(j)) * skin.get_bind_pose(j))
	return poses

func _skin(s: Dictionary, selected: Dictionary = {}) -> PackedVector3Array:
	var skin: Skin = s.node.skin
	var poses: Array[Transform3D] = _poses[skin] if _poses.has(skin) else _skin_poses(skin)
	var joints: PackedInt32Array = s.arr[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = s.arr[Mesh.ARRAY_WEIGHTS]
	var xyz: PackedVector3Array = s.arr[Mesh.ARRAY_VERTEX].duplicate()
	var owners: PackedInt32Array = s.owners
	var filter_cards := not selected.is_empty() and bool(s.group_cards)
	for i in xyz.size():
		if _deadline and i % 512 == 0 and Time.get_ticks_usec() >= _deadline:
			if not await _next_frame(): return PackedVector3Array()
		if filter_cards and not selected.has(owners[i]): continue
		var pos := xyz[i]
		var j := i*4
		var result := (poses[joints[j]] * pos)*weights[j] if weights[j] > 0 else Vector3.ZERO
		if weights[j+1] > 0: result += (poses[joints[j+1]] * pos)*weights[j+1]
		if weights[j+2] > 0: result += (poses[joints[j+2]] * pos)*weights[j+2]
		if weights[j+3] > 0: result += (poses[joints[j+3]] * pos)*weights[j+3]
		xyz[i] = result
	return xyz

func _tri_owner(owner: PackedInt32Array, a: int, b: int, c: int, do_group: bool) -> int:
	# 비-헤어(허리천/갑옷 장식) 메시에서는 최소 2정점 이상이 같은 EzCloth 스트립에 속한 삼각형만 절단한다.
	if do_group:
		return owner[a] if owner[b] != owner[c] else owner[b]
	if owner[a] >= 0 and (owner[a] == owner[b] or owner[a] == owner[c]):
		return owner[a]
	if owner[b] >= 0 and owner[b] == owner[c]:
		return owner[b]
	return -1

# 두 정점의 스키닝 본·가중치를 선형 병합해 상위 4개만 정규화하여 보관한다.
func _merge_skin_weights(bones: PackedInt32Array, weights: PackedFloat32Array, i0: int, i1: int, t: float, out_bones: PackedInt32Array, out_weights: PackedFloat32Array) -> void:
	var acc := {}
	var w0 := 1.0 - t
	var w1 := t
	for k in 4:
		var b0 := bones[i0 * 4 + k]
		var v0 := weights[i0 * 4 + k] * w0
		if v0 > 0.0:
			acc[b0] = float(acc.get(b0, 0.0)) + v0
		var b1 := bones[i1 * 4 + k]
		var v1 := weights[i1 * 4 + k] * w1
		if v1 > 0.0:
			acc[b1] = float(acc.get(b1, 0.0)) + v1
	var pairs: Array[Dictionary] = []
	for b in acc:
		pairs.append({"b": int(b), "w": float(acc[b])})
	pairs.sort_custom(func(pa, pb): return float(pa.w) > float(pb.w))
	var take := mini(4, pairs.size())
	var total := 0.0
	for k in take:
		total += float(pairs[k].w)
	var fallback_bone := bones[i0 * 4] if i0 * 4 < bones.size() else 0
	for k in 4:
		if k < take and total > 1e-6:
			out_bones.append(int(pairs[k].b))
			out_weights.append(float(pairs[k].w) / total)
		else:
			out_bones.append(fallback_bone if k == 0 and total <= 1e-6 else 0)
			out_weights.append(1.0 if k == 0 and total <= 1e-6 else 0.0)

# 삼각형 클리핑 중 간선(i0, i1)을 t_val 비율로 분할한 정점을 버퍼에 추가하거나 캐시에서 재사용한다.
# Godot 4 클로저의 PackedArray COW 복사를 피하기 위해 Dictionary 참조 컨텍스트에 직접 되쓴다.
func _clip_surface_edge(ctx: Dictionary, cam: Camera3D, strip_id: int, i0: int, i1: int, t_val: float) -> int:
	var edge_cache: Dictionary = ctx.edge_cache
	var key := Vector3i(strip_id, mini(i0, i1), maxi(i0, i1))
	if edge_cache.has(key):
		return int(edge_cache[key])
	var verts: PackedVector3Array = ctx.verts
	var xyz: PackedVector3Array = ctx.xyz
	var screen_pts: PackedVector2Array = ctx.screen_pts
	var normals: PackedVector3Array = ctx.normals
	var bones: PackedInt32Array = ctx.bones
	var weights: PackedFloat32Array = ctx.weights
	var owner: PackedInt32Array = ctx.owner
	var new_idx := verts.size()
	verts.append(verts[i0].lerp(verts[i1], t_val))
	var new_w := xyz[i0].lerp(xyz[i1], t_val)
	xyz.append(new_w)
	screen_pts.append(cam.unproject_position(new_w))
	var n_interp := normals[i0].lerp(normals[i1], t_val)
	normals.append(n_interp.normalized() if n_interp.length_squared() > 1e-8 else normals[i0])
	if bool(ctx.has_uv):
		var uvs: PackedVector2Array = ctx.uvs
		uvs.append(uvs[i0].lerp(uvs[i1], t_val))
		ctx.uvs = uvs
	if bool(ctx.has_uv2):
		var uv2s: PackedVector2Array = ctx.uv2s
		uv2s.append(uv2s[i0].lerp(uv2s[i1], t_val))
		ctx.uv2s = uv2s
	if bool(ctx.has_color):
		var colors: PackedColorArray = ctx.colors
		colors.append(colors[i0].lerp(colors[i1], t_val))
		ctx.colors = colors
	if bool(ctx.has_tangent):
		var t_arr: PackedFloat32Array = ctx.tangents_arr
		var tx := lerpf(t_arr[i0 * 4], t_arr[i1 * 4], t_val)
		var ty := lerpf(t_arr[i0 * 4 + 1], t_arr[i1 * 4 + 1], t_val)
		var tz := lerpf(t_arr[i0 * 4 + 2], t_arr[i1 * 4 + 2], t_val)
		var tv := Vector3(tx, ty, tz)
		tv = tv.normalized() if tv.length_squared() > 1e-8 else Vector3(t_arr[i0 * 4], t_arr[i0 * 4 + 1], t_arr[i0 * 4 + 2])
		t_arr.append(tv.x)
		t_arr.append(tv.y)
		t_arr.append(tv.z)
		t_arr.append(t_arr[i0 * 4 + 3])
		ctx.tangents_arr = t_arr
	var custom_slots: Array = ctx.custom_slots
	for cs in custom_slots:
		var stride := int(cs.stride)
		if cs.arr is PackedFloat32Array:
			var cf: PackedFloat32Array = cs.arr
			for kc in stride:
				cf.append(lerpf(cf[i0 * stride + kc], cf[i1 * stride + kc], t_val))
			cs.arr = cf
		elif cs.arr is PackedByteArray:
			var cb: PackedByteArray = cs.arr
			for kc in stride:
				cb.append(int(round(lerpf(float(cb[i0 * stride + kc]), float(cb[i1 * stride + kc]), t_val))))
			cs.arr = cb
	_merge_skin_weights(bones, weights, i0, i1, t_val, bones, weights)
	owner.append(strip_id)
	ctx.verts = verts
	ctx.xyz = xyz
	ctx.screen_pts = screen_pts
	ctx.normals = normals
	ctx.bones = bones
	ctx.weights = weights
	ctx.owner = owner
	edge_cache[key] = new_idx
	return new_idx

# 날 끝을 지나는 단면 간선을 한 번 더 분할해 정확한 연결 경계를 만든다.
func _waist_seam(ctx: Dictionary, cam: Camera3D, id: int, info: Dictionary, ids: PackedInt32Array, start: Vector2, blade: Vector2) -> PackedInt32Array:
	var span: Vector2 = info.span
	var seam := {}
	for v in ids:
		var p: Vector2 = ctx.screen_pts[v] - start
		if absf(blade.cross(p)) <= 0.15:
			seam[v] = clampf((p.dot(blade) - span.x) / (span.y - span.x), 0.0, 1.0)
	for tip in [info.opening.x, info.opening.y]:
		if tip <= 0.0 or tip >= 1.0: continue
		var size := ids.size()
		for k in range(0, size, 3):
			for j in 3:
				var a := ids[k+j]
				var b := ids[k+(j+1)%3]
				if not seam.has(a) or not seam.has(b): continue
				var u: float = seam[a]
				var v: float = seam[b]
				if tip <= minf(u,v) + 0.0001 or tip >= maxf(u,v) - 0.0001: continue
				var m := _clip_surface_edge(ctx, cam, id, a, b, (tip-u)/(v-u))
				seam[m] = tip
				var c := ids[k+(j+2)%3]
				ids[k+(j+1)%3] = m
				ids.append_array(PackedInt32Array([m, b, c]))
				break
	# Only the parent particles on the retained side of this panel can hold a flap.
	var retained := PackedInt32Array()
	var waist = actor.waist
	var island := int((_shogun_lanes[id].ids[0] - waist._base) / waist.BONES_PER_ISLAND)
	for j in actor.model.sim_points.size():
		if waist._component[j] != island: continue
		var screen := cam.unproject_position(actor.rig.global_transform * actor.model.sim_points[j])
		if blade.cross(screen - start) * float(info.side) <= 0.0:
			retained.append(j)
	info.retained = retained
	info.seam = seam
	return ids

func _category(id: int) -> String:
	if not _is_shogun or _shogun_lanes[id].kind == "hair": return "hair"
	return "waist" if _shogun_lanes[id].is_waist else "armor"

# Keep the earliest complete lanes. Count clipped faces before mutating any
# surface, including cards shared by multiple materials.
func _plan(selected: Dictionary, cam: Camera3D, start: Vector2, blade: Vector2,
		skins: Array = [], screens: Array = []) -> Array:
	# All timed chords share one stroke budget. Existing flap openings
	# are extended by _sever_hanging_flaps before reaching this planner.
	if not _gesture.is_empty():
		for id in selected.keys():
			if _gesture.lanes.has(id): selected.erase(id)
	var order := selected.keys()
	order.sort_custom(func(a,b): return selected[a].along < selected[b].along if selected[a].along != selected[b].along else a < b)
	var counts := {}
	var costs := {}
	for id in order:
		var category := _category(id)
		var n := int(counts.get(category,0))
		if not _is_shogun and n >= Profile.STROKE_LIMITS[category]:
			selected.erase(id)
			continue
		counts[category] = n+1
		costs[id] = 0
	var plan := []
	for si in _surfaces.size():
		var s: Dictionary = _surfaces[si]
		var owner: PackedInt32Array = s.owners
		var relevant := false
		for id in selected:
			if owner.has(id):
				relevant = true
				break
		if not relevant: continue
		var xyz: PackedVector3Array = skins[si] if not skins.is_empty() else await _skin(s,selected)
		if _running and _cancelled: return []
		var points: PackedVector2Array = screens[si] if not screens.is_empty() else PackedVector2Array()
		if screens.is_empty(): points.resize(xyz.size())
		var distances := PackedFloat32Array()
		distances.resize(xyz.size())
		for v in xyz.size():
			if _deadline and v % 512 == 0 and Time.get_ticks_usec() >= _deadline:
				if not await _next_frame(): return []
			if screens.is_empty():
				if s.group_cards and not selected.has(owner[v]): continue
				points[v] = cam.unproject_position(xyz[v])
			distances[v] = blade.cross(points[v] - start)
		var ids: PackedInt32Array = s.ids
		var cards: bool = s.group_cards
		var lanes := {}
		var hits := PackedInt32Array()
		for k in range(0,ids.size(),3):
			if _deadline and k % 768 == 0 and Time.get_ticks_usec() >= _deadline:
				if not await _next_frame(): return []
			var a := ids[k]
			var b := ids[k+1]
			var c := ids[k+2]
			var id := owner[a] if cards else _tri_owner(owner,a,b,c,false)
			if not selected.has(id): continue
			var side: float = selected[id].side
			var n := int(distances[a]*side >= 0.0001) + int(distances[b]*side >= 0.0001) + int(distances[c]*side >= 0.0001)
			if n == 0: continue
			costs[id] += 2 if n == 2 else 1
			lanes[id] = true
			hits.append(k)
		if not lanes.is_empty():
			plan.append({"surface":s,"xyz":xyz,"points":points,"distances":distances,"lanes":lanes,"hits":hits})
	var used: int = _gesture.get("faces",0)
	counts = _gesture.get("counts",{})
	for id in order:
		if not selected.has(id): continue
		var category := _category(id)
		var n := int(counts.get(category,0))
		if n >= Profile.STROKE_LIMITS[category] or costs[id] == 0 or (used > 0 and used + costs[id] > Profile.FACE_TARGET):
			selected.erase(id)
			continue
		counts[category] = n+1
		used += costs[id]
		if not _gesture.is_empty():
			_gesture.lanes[id] = true
			_gesture.faces = used
	return plan

func _split_surface(job: Dictionary, cam: Camera3D, start: Vector2, blade: Vector2, selected: Dictionary, broken: Dictionary) -> bool:
	var relevant := false
	for id in job.lanes:
		if selected.has(id):
			relevant = true
			break
	if not relevant: return false
	var s: Dictionary = job.surface
	var xyz: PackedVector3Array = job.xyz
	var screen_pts: PackedVector2Array = job.points
	var distances: PackedFloat32Array = job.distances
	var ids: PackedInt32Array = s.ids
	var owner: PackedInt32Array = s.owners
	var do_group := bool(s.get("group_cards", true))
	var verts: PackedVector3Array = s.arr[Mesh.ARRAY_VERTEX]
	var vc := verts.size()
	var normals: PackedVector3Array = s.arr[Mesh.ARRAY_NORMAL]
	var has_uv: bool = s.arr[Mesh.ARRAY_TEX_UV] != null and (s.arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array).size() == vc
	var uvs: PackedVector2Array = s.arr[Mesh.ARRAY_TEX_UV] if has_uv else PackedVector2Array()
	var has_uv2: bool = s.arr[Mesh.ARRAY_TEX_UV2] != null and (s.arr[Mesh.ARRAY_TEX_UV2] as PackedVector2Array).size() == vc
	var uv2s: PackedVector2Array = s.arr[Mesh.ARRAY_TEX_UV2] if has_uv2 else PackedVector2Array()
	var has_color: bool = s.arr[Mesh.ARRAY_COLOR] != null and (s.arr[Mesh.ARRAY_COLOR] as PackedColorArray).size() == vc
	var colors: PackedColorArray = s.arr[Mesh.ARRAY_COLOR] if has_color else PackedColorArray()
	var has_tangent: bool = s.arr[Mesh.ARRAY_TANGENT] != null and (s.arr[Mesh.ARRAY_TANGENT] as PackedFloat32Array).size() == vc * 4
	var tangents_arr: PackedFloat32Array = s.arr[Mesh.ARRAY_TANGENT] if has_tangent else PackedFloat32Array()
	var bones: PackedInt32Array = s.arr[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = s.arr[Mesh.ARRAY_WEIGHTS]
	# 이브 헤어 등 ARRAY_CUSTOM0~3 전체 슬롯을 모두 보간해 add_surface_from_arrays 길이 불일치를 방지한다.
	var custom_slots: Array = []
	for slot_idx in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
		var raw_c: Variant = s.arr[slot_idx]
		if raw_c == null:
			continue
		var c_len := 0
		if raw_c is PackedFloat32Array:
			c_len = (raw_c as PackedFloat32Array).size()
		elif raw_c is PackedByteArray:
			c_len = (raw_c as PackedByteArray).size()
		if c_len > 0 and vc > 0 and c_len % vc == 0:
			custom_slots.append({"slot": slot_idx, "arr": raw_c, "stride": c_len / vc})
	var has_custom0 := false
	var custom0 := PackedFloat32Array()
	var custom_stride := 0
	for cs in custom_slots:
		if int(cs.slot) == Mesh.ARRAY_CUSTOM0 and cs.arr is PackedFloat32Array:
			has_custom0 = true
			custom_stride = int(cs.stride)
			break

	var ctx := {
		"edge_cache": {},
		"verts": verts, "xyz": xyz, "screen_pts": screen_pts, "normals": normals,
		"has_uv": has_uv, "uvs": uvs,
		"has_uv2": has_uv2, "uv2s": uv2s,
		"has_color": has_color, "colors": colors,
		"has_tangent": has_tangent, "tangents_arr": tangents_arr,
		"custom_slots": custom_slots,
		"bones": bones, "weights": weights, "owner": owner,
	}
	var added_verts := false
	var kept := PackedInt32Array()
	var pieces := {}

	# Keep untouched runs in their original order without scanning every
	# triangle again. Connected hair cards already share one owner.
	var cursor := 0
	var hits: PackedInt32Array = job.hits
	for h in hits.size():
		if _deadline and h % 64 == 0 and Time.get_ticks_usec() >= _deadline:
			if not await _next_frame(): return false
		var k := hits[h]
		var a := ids[k]
		var b := ids[k + 1]
		var c := ids[k + 2]
		var id := owner[a] if do_group else _tri_owner(owner,a,b,c,false)
		if not selected.has(id): continue
		if k > cursor: kept.append_array(ids.slice(cursor,k))
		cursor = k + 3
		var side_f := float(selected[id].side)
		var da := distances[a] * side_f
		var db := distances[b] * side_f
		var dc := distances[c] * side_f
		if absf(da) < 1e-4: da = 0.0
		if absf(db) < 1e-4: db = 0.0
		if absf(dc) < 1e-4: dc = 0.0
		var cut_a := da > 0.0
		var cut_b := db > 0.0
		var cut_c := dc > 0.0
		if not cut_a and not cut_b and not cut_c:
			kept.append(a)
			kept.append(b)
			kept.append(c)
		elif cut_a and cut_b and cut_c:
			if not pieces.has(id): pieces[id] = PackedInt32Array()
			pieces[id].append(a)
			pieces[id].append(b)
			pieces[id].append(c)
		else:
			# 절단선을 가로지르는 삼각형을 칼날 직선 교점에서 분할해 매끈한 직선 단면을 만든다.
			split_triangles += 1
			added_verts = true
			var v0 := a; var v1 := b; var v2 := c
			var d0 := da; var d1 := db; var d2 := dc
			if cut_a == cut_b:
				v0 = c; v1 = a; v2 = b
				d0 = dc; d1 = da; d2 = db
			elif cut_a == cut_c:
				v0 = b; v1 = c; v2 = a
				d0 = db; d1 = dc; d2 = da
			var t1 := clampf(d0 / (d0 - d1), 0.001, 0.999)
			var t2 := clampf(d0 / (d0 - d2), 0.001, 0.999)
			var m1 := _clip_surface_edge(ctx, cam, id, v0, v1, t1)
			var m2 := _clip_surface_edge(ctx, cam, id, v0, v2, t2)
			if not pieces.has(id): pieces[id] = PackedInt32Array()
			var p_arr: PackedInt32Array = pieces[id]
			if d0 > 0.0:
				p_arr.append(v0); p_arr.append(m1); p_arr.append(m2)
				kept.append(m1); kept.append(v1); kept.append(v2)
				kept.append(m1); kept.append(v2); kept.append(m2)
			else:
				kept.append(v0); kept.append(m1); kept.append(m2)
				p_arr.append(m1); p_arr.append(v1); p_arr.append(v2)
				p_arr.append(m1); p_arr.append(v2); p_arr.append(m2)
			pieces[id] = p_arr
	if cursor < ids.size(): kept.append_array(ids.slice(cursor))

	if pieces.is_empty():
		return false
	for id in pieces:
		var info: Dictionary = selected[id]
		if info.has("opening") and info.partial:
			pieces[id] = _waist_seam(ctx, cam, id, info, pieces[id], start, blade)
	verts = ctx.verts
	xyz = ctx.xyz
	screen_pts = ctx.screen_pts
	for vi in range(distances.size(), screen_pts.size()):
		distances.append(blade.cross(screen_pts[vi] - start))
	normals = ctx.normals
	uvs = ctx.uvs
	uv2s = ctx.uv2s
	colors = ctx.colors
	tangents_arr = ctx.tangents_arr
	bones = ctx.bones
	weights = ctx.weights
	owner = ctx.owner
	for cs in custom_slots:
		if int(cs.slot) == Mesh.ARRAY_CUSTOM0 and cs.arr is PackedFloat32Array:
			custom0 = cs.arr
			break
	s.ids = kept
	# Godot 4 PackedArray는 복사 후 쓰기(COW)이므로 변경된 버퍼를 반드시 s.arr/s.owners에 되돌린다.
	if added_verts:
		s.arr[Mesh.ARRAY_VERTEX] = verts
		s.arr[Mesh.ARRAY_NORMAL] = normals
		if has_uv:
			s.arr[Mesh.ARRAY_TEX_UV] = uvs
		if has_uv2:
			s.arr[Mesh.ARRAY_TEX_UV2] = uv2s
		if has_color:
			s.arr[Mesh.ARRAY_COLOR] = colors
		if has_tangent:
			s.arr[Mesh.ARRAY_TANGENT] = tangents_arr
		for cs in custom_slots:
			s.arr[int(cs.slot)] = cs.arr
		s.arr[Mesh.ARRAY_BONES] = bones
		s.arr[Mesh.ARRAY_WEIGHTS] = weights
		s.owners = owner

	for id in pieces:
		broken[id] = true
		var info: Dictionary = selected[id]
		var row: int = info.row
		var is_partial := bool(info.get("partial", false))
		var pivot: Vector3 = (info.get("hinge_world", center(id, row)) as Vector3) if is_partial else center(id, row)
		var indices: PackedInt32Array = pieces[id].duplicate()
		detached_triangles += indices.size() / 3
		var mesh := ArrayMesh.new()
		var data := []
		data.resize(Mesh.ARRAY_MAX)
		var vertices := PackedVector3Array()
		var p_uvs := PackedVector2Array()
		var p_normals := PackedVector3Array()
		var p_tangents := PackedFloat32Array()
		var p_customs := PackedFloat32Array()
		var remap := {}
		var max_depth := 0.0001
		var com_sum := Vector3.ZERO
		# 부분 절단 조각의 피벗을 클리핑된 직선 단면의 미절단 측 실제 정점으로 잡아 0mm 틈새로 고정한다.
		if is_partial and not info.has("seam"):
			var h_side_p := float(info.get("hinge_side", 1.0))
			var hinge_sum_p := Vector3.ZERO
			var hinge_cnt_p := 0
			var cand_scores: Array[Dictionary] = []
			var seen_v := {}
			for j in indices.size():
				var vv := indices[j]
				if seen_v.has(vv): continue
				seen_v[vv] = true
				var ps := screen_pts[vv]
				var d_cut := absf(blade.cross(ps - start))
				var u_pos := (ps - start).dot(blade)
				var sc := d_cut - h_side_p * u_pos * 0.45
				cand_scores.append({"v": vv, "d": d_cut, "sc": sc})
			cand_scores.sort_custom(func(ca, cb): return float(ca.sc) < float(cb.sc))
			var take := mini(3, cand_scores.size())
			for ti in take:
				hinge_sum_p += xyz[int(cand_scores[ti].v)]
				hinge_cnt_p += 1
			if hinge_cnt_p > 0:
				pivot = hinge_sum_p / float(hinge_cnt_p)
		for j in indices.size():
			if _deadline and j % 512 == 0 and Time.get_ticks_usec() >= _deadline:
				if not await _next_frame(): return false
			var v := indices[j]
			if not remap.has(v):
				remap[v] = vertices.size()
				max_depth = maxf(max_depth, absf(distances[v]))
				var lv := xyz[v] - pivot
				vertices.append(lv)
				com_sum += lv
				if has_uv:
					p_uvs.append(uvs[v])
				p_normals.append(normals[v])
				if has_tangent:
					for k_t in 4:
						p_tangents.append(tangents_arr[v * 4 + k_t])
				if has_custom0 and custom_stride > 0:
					for k_c in custom_stride:
						p_customs.append(custom0[v * custom_stride + k_c])
			indices[j] = remap[v]
		var p_flags := Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_INDEX
		data[Mesh.ARRAY_VERTEX] = vertices
		data[Mesh.ARRAY_NORMAL] = p_normals
		if has_uv:
			data[Mesh.ARRAY_TEX_UV] = p_uvs
			p_flags |= Mesh.ARRAY_FORMAT_TEX_UV
		data[Mesh.ARRAY_INDEX] = indices
		if has_tangent:
			data[Mesh.ARRAY_TANGENT] = p_tangents
			p_flags |= Mesh.ARRAY_FORMAT_TANGENT
		if has_custom0 and (custom_stride == 3 or custom_stride == 4):
			data[Mesh.ARRAY_CUSTOM0] = p_customs
			p_flags |= (Mesh.ARRAY_CUSTOM_RGBA_FLOAT if custom_stride == 4 else Mesh.ARRAY_CUSTOM_RGB_FLOAT) << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		if info.has("seam"):
			p_flags |= Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE
		if _deadline and Time.get_ticks_usec() + _slice_usec / 2 >= _deadline:
			if not await _next_frame(): return false
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data, [], {}, p_flags)
		mesh.surface_set_material(0, s.mat)
		var part := MeshInstance3D.new()
		if _running:
			part.hide()
			_pending_parts.append(part)
		part.mesh = mesh
		actor.get_parent().add_child(part)
		part.global_position = pivot
		if info.has("seam"):
			var patch := WaistCutPatch.new()
			if not patch.setup(actor, s, remap, indices, info):
				# Keep the source triangles attached if no valid constraint graph can be made.
				s.ids.append_array(pieces[id])
				broken.erase(id)
				detached_triangles -= indices.size() / 3
				push_warning("Waist cut kept attached: invalid constraint graph")
				part.queue_free()
				continue
			part.custom_aabb = AABB(Vector3(-2,-2,-2), Vector3(4,4,4))
			hanging_flaps.append({"node":part, "strip_id":id, "row":row, "patch":patch,
				"prev_anchor":pivot, "cur_dir":Vector3.DOWN, "arm_len":0.15})
			patch.advance(actor, hanging_flaps.back(), 0.0)
		elif is_partial:
			# 부분 절단 조각은 힌지 본에 매달린 3D 감쇠 진자로 실시간 시뮬레이션한다.
			var a_bone := _strip_anchor_bone(id, row)
			var bone_xf: Transform3D = actor.rig.global_transform * actor.rig.get_bone_global_pose(a_bone)
			var a_local: Vector3 = bone_xf.affine_inverse() * pivot
			var com_local := (com_sum / float(maxi(1, vertices.size())))
			var arm_len := clampf(com_local.length(), 0.14, 0.45)
			var rest_dir_w := com_local.normalized() if com_local.length() > 1e-4 else Vector3.DOWN
			var rest_dir_local := (bone_xf.basis.orthonormalized().inverse() * rest_dir_w).normalized()
			var flap_cloth := _make_flap_cloth(bone_xf, a_local, rest_dir_local, arm_len)
			if flap_cloth.is_empty():
				var drift := rest_dir_w * 0.18
				_detach(part, drift)
				_queue_repair(s, id, pieces[id], distances, remap, max_depth)
				continue
			hanging_flaps.append({
				"node": part,
				"strip_id": id,
				"row": row,
				"anchor_bone": a_bone,
				"anchor_local": a_local,
				"rest_dir": rest_dir_w,
				"rest_dir_local": rest_dir_local,
				"cloth": flap_cloth.cloth,
				"rest_local": flap_cloth.rest_local,
				"cur_dir": rest_dir_w,
				"arm_len": arm_len,
				"prev_anchor": pivot,
				"hinge_side": float(info.get("hinge_side", 1.0)),
				"age": 0.0,
			})
		else:
			var drift := (pivot - center(id, maxi(0, row - 1))).normalized() * 0.18
			if drift.length_squared() < 1e-5:
				drift = Vector3.DOWN * 0.18
			drift += cam.global_basis.x * blade.x * (0.24 + 0.04 * (id % 4)) + cam.global_basis.z * 0.2
			_detach(part, drift)
		_queue_repair(s, id, pieces[id], distances, remap, max_depth)
	return true

# Detached render pieces follow a free native particle. The remaining two
# vertices supply the minimum triangle topology and have no constraints.
func _detach(node: Node3D, launch: Vector3) -> void:
	var cloth := Cloth.new()
	var p := node.global_position
	var rest := PackedVector3Array([p, p + Vector3.RIGHT * 0.01, p + Vector3.UP * 0.01])
	if not cloth.configure(rest, PackedInt32Array([0,1,2]), PackedFloat32Array([1,0,0]), Profile.DEBRIS):
		node.queue_free()
		push_error("EzCloth detached piece setup failed")
		return
	if not cloth.step(rest, Transform3D.IDENTITY, [], 0.0, true) or not cloth.solver.apply_local_force(0, launch * cloth.solver.get_particle_mass(0) * Profile.DEBRIS.targetFramerate):
		node.queue_free()
		push_error("EzCloth detached piece launch failed")
		return
	debris.append({"node":node, "cloth":cloth, "rest":rest, "age":0.0})

# Depth is measured on the actual blade, including clipped edge vertices.
func _queue_repair(s: Dictionary, strip: int, ids: PackedInt32Array, distances: PackedFloat32Array, vertices: Dictionary, far: float) -> void:
	var depth := PackedFloat32Array()
	depth.resize(distances.size())
	# The detach pass already visited every distinct source vertex.
	var inv := 1.0 / far
	for j in vertices: depth[j] = absf(distances[j])*inv
	if not s.has("repair"): s.repair = {}
	if not s.repair.has(strip): s.repair[strip] = []
	# A higher recut exposes a new seam. Keep the old tip behind this piece.
	s.repair[strip].push_front({"ids":ids,"depth":depth})

func _repair_instance(source: MeshInstance3D, mesh: ArrayMesh) -> MeshInstance3D:
	var overlay := MeshInstance3D.new()
	overlay.name = "RepairFold"
	overlay.mesh = mesh
	overlay.skin = source.skin
	overlay.layers = source.layers
	overlay.cast_shadow = source.cast_shadow
	overlay.custom_aabb = source.get_aabb().grow(0.1)
	overlay.skeleton = source.skeleton if source.skeleton.is_absolute() else NodePath("../"+str(source.skeleton))
	source.add_child(overlay)
	return overlay

func _prepare_fold(dt: float) -> void:
	# Catch-up physics ticks share a single preparation budget on Web.
	if OS.has_feature("web"):
		var frame := Engine.get_process_frames()
		if frame == _last_prepare_frame: return
		_last_prepare_frame = frame
	var deadline := Time.get_ticks_usec()+clampi(int(dt*150000.0),1000,Profile.SLICE_USEC)
	for s in _surfaces:
		if not s.has("repair") or s.has("fold"): continue
		if not s.has("builder"):
			s.builder = Fold.new()
			s.builder.setup(s.arr,s.fmt,s.fold_material,PackedInt32Array(),s.repair,-1,s.grow)
		if not s.builder.advance_until(deadline): return
		s.fold = s.builder.result
		s.erase("builder")
		# Only the missing faces need uploading. The cut body remains untouched.
		s.fold.node = _repair_instance(s.node, s.fold.mesh)
		s.fold.node.hide()
	_preparing = false

func _repair(dt: float) -> void:
	if _preparing: _prepare_fold(dt)
	var before := _cut_age
	_cut_age += dt
	if _preparing:
		_cut_age = minf(_cut_age,Profile.REPAIR_DELAY-0.00001)
		return
	if _cut_age < Profile.REPAIR_DELAY: return
	if before < Profile.REPAIR_DELAY and not _is_shogun:
		# Reactivate the original EzCloth topology before the tip is visible.
		# Rebinding it at the end snapped the newly exposed hair back into motion.
		for key in _original: hair.set(key,_original[key].duplicate())
	var progress := (_cut_age - Profile.REPAIR_DELAY) / Profile.REPAIR_TIME
	if progress >= 0.999999:
		_restore_meshes()
		return
	var step := int(progress*Fold.STEPS)
	for s in _surfaces:
		if not s.has("fold"): continue
		var mat := s.fold.mat as ShaderMaterial
		while mat:
			mat.set_shader_parameter("growth_clock", progress)
			mat = mat.next_pass as ShaderMaterial
		if not s.fold.node.visible: s.fold.node.show()
		if step == _settled_step: continue
		for pieces in s.repair.values():
			for piece in pieces:
				for band in range(_settled_step+1,step+1):
					if piece.bands.has(band):
						s.ids.append_array(piece.bands[band])
						piece.bands.erase(band)
	_settled_step = step
	if before < Profile.REPAIR_DELAY: repair_revealed.emit()

func advance(dt: float, repair_dt := -1.0) -> void:
	if repair_dt < 0: repair_dt = dt
	if cuts > 0 and repair_dt > 0.0 and not _running: _repair(repair_dt)
	if not hanging_flaps.is_empty() and dt > 0.0:
		var wind_w: Vector3 = actor.last_wind_vec if _is_shogun else (hair.last_wind_vec if hair else Vector3.ZERO)
		# The flap already renders relative to its seam. Retract only the
		# visual instance; its native cloth and seam targets are unchanged.
		var retract := smoothstep(Profile.REPAIR_DELAY,Profile.REPAIR_DELAY+Profile.REPAIR_TIME*0.20,_cut_age)
		for flap in hanging_flaps:
			if not is_instance_valid(flap.node): continue
			if _running and not flap.node.visible: continue
			if retract >= 1.0:
				flap.node.free()
				continue
			if flap.has("patch"):
				flap.patch.advance(actor, flap, dt)
			elif flap.has("cloth"):
				_advance_hanging_cloth(flap, dt, wind_w)
			if retract > 0.0: flap.node.scale *= 1.0-retract
		if retract >= 1.0: hanging_flaps.clear()
	for i in range(debris.size()-1,-1,-1):
		var d: Dictionary = debris[i]
		if _running and not d.node.visible: continue
		d.age += dt
		var cloth: RefCounted = d.cloth
		cloth.acceleration = gravity_vector * (-Profile.FLAP.gravity.z * 0.01)
		if dt > 0.0 and not cloth.step(d.rest, Transform3D.IDENTITY, [], dt, false):
			push_error("EzCloth detached piece step failed")
			d.node.queue_free()
			debris.remove_at(i)
			continue
		d.node.global_position = cloth.points[0]
		if d.node.global_position.y < -0.4 or d.age > 8.0:
			d.node.queue_free()
			debris.remove_at(i)
