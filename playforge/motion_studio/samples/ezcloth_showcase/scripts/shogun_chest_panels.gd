extends RefCounted

# Authored M02_Upperbody face ranges (first, last inclusive), six plates per side.
# The front cuirass shares vertices with the belt and back. Never split by bone.
const PANELS := [
	[10758, 10759, 10761, 10776, 10779, 10779, 10781, 10782, 10793, 10793, 10803, 10828, 10830, 10837, 10878, 10878, 10880, 10880, 10885, 10885, 10948, 10953],
	[10740, 10757, 10760, 10760, 10777, 10778, 10780, 10780, 10783, 10792, 10794, 10802, 10886, 10900, 10902, 10911, 10913, 10916, 10918, 10918, 10932, 10933, 10939, 10939, 10941, 10947, 10954, 10960, 10962, 10962, 10966, 10966],
	[10349, 10363, 10365, 10368, 10370, 10370, 10377, 10377, 10696, 10739, 10901, 10901, 10912, 10912, 10917, 10917, 10919, 10931, 10934, 10938, 10940, 10940, 10961, 10961, 10963, 10965, 10967, 10969, 10971, 10971],
	[10652, 10653, 10655, 10655, 10685, 10686, 10829, 10829, 10838, 10874, 10877, 10877, 10879, 10879],
	[10640, 10640, 10645, 10645, 10647, 10649, 10674, 10676, 10678, 10682, 10695, 10695, 10875, 10876, 10881, 10884],
	[10492, 10492, 10494, 10494, 10496, 10496, 10498, 10499, 10618, 10635, 10639, 10639, 10641, 10644, 10646, 10646, 10650, 10651, 10654, 10654, 10656, 10673, 10677, 10677, 10683, 10684, 10687, 10694],
	[11373, 11374, 11376, 11391, 11394, 11394, 11396, 11397, 11407, 11407, 11553, 11553, 11555, 11556, 11558, 11597],
	[11348, 11348, 11356, 11372, 11375, 11375, 11392, 11393, 11395, 11395, 11398, 11406, 11408, 11423, 11425, 11426, 11428, 11428, 11433, 11433, 11437, 11438, 11468, 11493, 11498, 11498, 11557, 11557, 11598, 11604, 11606, 11606, 11610, 11610],
	[11067, 11081, 11083, 11084, 11086, 11086, 11093, 11093, 11319, 11347, 11349, 11355, 11424, 11424, 11427, 11427, 11429, 11432, 11434, 11436, 11439, 11457, 11462, 11462, 11464, 11464, 11466, 11467, 11605, 11605, 11607, 11609, 11611, 11613, 11615, 11615],
	[11508, 11509, 11511, 11552, 11554, 11554],
	[11273, 11274, 11277, 11277, 11283, 11284, 11290, 11290, 11494, 11497, 11499, 11507, 11510, 11510],
	[11133, 11134, 11136, 11136, 11150, 11152, 11154, 11161, 11164, 11164, 11275, 11276, 11278, 11282, 11285, 11289, 11291, 11318, 11458, 11461, 11463, 11463, 11465, 11465],
]
var source: MeshInstance3D
var original: ArrayMesh
var arrays: Array
var panels: Array[PackedInt32Array] = []
var missing := 0
var preview := false
var preview_mask := 0

func bind(node: MeshInstance3D) -> bool:
	source = node
	original = node.mesh
	arrays = original.surface_get_arrays(0)
	var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	if ids.size() != 72402 or v.size() != 14713: return false
	for ranges in PANELS:
		var panel := PackedInt32Array()
		for i in range(0,ranges.size(),2):
			panel.append_array(ids.slice(3*ranges[i],3*(ranges[i+1]+1)))
		# Reject a re-export with reordered faces instead of cutting another part.
		for id in panel:
			var p := v[id]
			if p.y < 1.30 or p.y > 1.47 or p.z < -0.003 or absf(p.x) > 0.145: return false
		panels.append(panel)
	shape_shell()
	return true

# One bind-space surface for rendering, picking and detached triangles.
static func shell_vertex(p: Vector3) -> Vector3:
	# One broad crown across the sternum. Retain shallow relief for the gold trim.
	var dy := p.y-1.380
	var crown := 0.1641 - 2.45*p.x*p.x - 8.0*dy*dy + 0.23*(p.z-0.139)
	var blend := smoothstep(0.060,0.118,p.z) * smoothstep(1.290,1.351,p.y)
	blend *= 1.0-smoothstep(1.412,1.456,p.y)
	return Vector3(p.x,p.y,lerpf(p.z,crown,blend))

func shape_shell() -> void:
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	# Include the two adjoining M02 rim strips so the lower edge stays continuous.
	for span in [[6392,6746],[6784,7121],[8358,8373]]:
		for id in range(span[0],span[1]+1):
			var p := vertices[id]
			var target := shell_vertex(p)
			if p.is_equal_approx(target): continue
			vertices[id] = target
			var d := 0.0001
			var basis := Basis((shell_vertex(p+Vector3.RIGHT*d)-target)/d,
				(shell_vertex(p+Vector3.UP*d)-target)/d,
				(shell_vertex(p+Vector3.BACK*d)-target)/d)
			transform_frame(id,basis,normals,tangents)


func restore() -> void:
	var reattach := missing == 4095 and not preview
	if dressing:
		dressing = false
		source.mesh = original
		deltas.fill(Vector3.ZERO)
	if missing and not preview and is_instance_valid(source): source.mesh = original
	missing = 0
	if not lost_vertices.is_empty():
		lost_vertices.clear()
		bound_mask = -1
	if not preview: rebuild()
	elif preview_mask != 4095: rebuild()
	if reattach: start_dressing()

func pose(poses: Array[Transform3D]) -> Dictionary:
	var points := {}
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	for panel in panels:
		for id in panel:
			if points.has(id): continue
			var p := Vector3.ZERO
			for j in range(id*4,id*4+4):
				if weights[j] > 0: p += (poses[bones[j]] * v[id]) * weights[j]
			points[id] = p
	return points

# Sample the nearest plate along the blade. Keep already cut faces in the
# depth test so repeating a stroke cannot cut through to the far side.
func intersect(cam: Camera3D, start: Vector2, end: Vector2, points: Dictionary) -> int:
	var steps := clampi(ceili(start.distance_to(end)/3.0),1,256)
	var depths := PackedFloat32Array()
	depths.resize(steps+1)
	depths.fill(INF)
	var hits := PackedInt32Array()
	hits.resize(steps+1)
	var rays := PackedVector3Array()
	for step in steps+1: rays.append(cam.project_ray_normal(start.lerp(end,float(step)/steps)))
	var origin := cam.project_ray_origin(start)
	var last := cam.project_ray_origin(end)
	var screen := {}
	var bounds := Rect2(cam.unproject_position(points[panels[0][0]]),Vector2.ZERO)
	for id in points:
		screen[id] = cam.unproject_position(points[id])
		bounds = bounds.expand(screen[id])
	var stroke_bounds := Rect2(start,end-start).abs().grow(0.01)
	if not bounds.intersects(stroke_bounds): return 0
	for i in panels.size():
		var ids := panels[i]
		for j in range(0,ids.size(),3):
			var a: int = ids[j]
			var b: int = ids[j+1]
			var c: int = ids[j+2]
			var rect := Rect2(screen[a],Vector2.ZERO).expand(screen[b]).expand(screen[c]).grow(0.01)
			if not rect.intersects(stroke_bounds): continue
			for step in steps+1:
				var t := float(step)/steps
				if not rect.has_point(start.lerp(end,t)): continue
				var from := origin.lerp(last,t)
				var hit = Geometry3D.ray_intersects_triangle(from,rays[step],points[a],points[b],points[c])
				if hit == null: continue
				var distance := from.distance_squared_to(hit)
				if distance < depths[step]:
					depths[step] = distance
					hits[step] = 1 << i
	var mask := 0
	for hit in hits: mask |= hit
	return mask

# Freeze only referenced vertices at their current animated positions.
func subset(ids: PackedInt32Array, points: Dictionary) -> Array:
	var remap := {}
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	var indices := PackedInt32Array()
	for id in ids:
		if not remap.has(id): remap[id] = remap.size()
		indices.append(remap[id])
	out[Mesh.ARRAY_INDEX] = indices
	var slots := [Mesh.ARRAY_VERTEX,Mesh.ARRAY_NORMAL]
	slots.append_array([Mesh.ARRAY_TEX_UV,Mesh.ARRAY_TANGENT,Mesh.ARRAY_CUSTOM0])
	for slot in slots:
		if arrays[slot] == null: continue
		var src = arrays[slot]
		var dst = src.slice(0,0)
		var stride: int = src.size() / arrays[Mesh.ARRAY_VERTEX].size()
		for id in remap:
			if slot == Mesh.ARRAY_VERTEX:
				dst.append(points[id]-points[ids[0]])
			else:
				for j in stride: dst.append(src[id*stride+j])
		out[slot] = dst
	return out

func fragment(index: int, points: Dictionary) -> MeshInstance3D:
	var data := subset(panels[index],points)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data,[],{},Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	mesh.surface_set_material(0,original.surface_get_material(0))
	var piece := MeshInstance3D.new()
	piece.mesh = mesh
	return piece

func set_preview(value: bool, mask := 4095) -> void:
	var next := mask & 4095 if value else 0
	if preview_mask == next: return
	preview_mask = next
	preview = next != 0
	rebuild()
	if not value: start_dressing()

func remove(mask: int) -> void:
	missing |= mask
	if preview_mask != 4095: rebuild()

var mobile_count := [0,0]

# The armor triangles are the hold map. Build once in bind space, then
# retain the same particle -> panel association while the solver is asleep.
var layer_owner := PackedInt32Array()
var layer_links := PackedFloat32Array()
var layer_ref := PackedVector3Array()
var ref_vertex_ids := PackedInt32Array()
var lost_vertices := {}
var live_counts := PackedInt32Array()
var ref_panels := PackedInt32Array()

# M02 source vertex IDs, before the per-triangle reference buffer is expanded.
# A panel cut uses its compact mask. A finer cut can invalidate individual
# triangles without pretending that the entire panel has been removed.
func remove_layer_vertices(ids: PackedInt32Array) -> void:
	var changed := false
	for id in ids:
		if lost_vertices.has(id): continue
		# A future rebuild may select a different triangle on the same panel.
		for panel in panels:
			if panel.has(id):
				lost_vertices[id] = true
				changed = changed or ref_vertex_ids.has(id)
				break
	if changed:
		bound_mask = -1
		rebuild()

var layer_fit: RefCounted
var layer_goals := PackedVector3Array()
var dressing := false
var dressing_mesh: ArrayMesh
var bound_mask := -1
var held_count := 0
const ARMOR_PRIORITY := 0
const CHEST_PRIORITY := 1
var layer_sleep := true
var patch_links := [PackedFloat32Array(),PackedFloat32Array()]
var patch_sleep := [PackedByteArray(),PackedByteArray()]

func set_layer_sleep(value: bool) -> bool:
	if dressing: return false
	if value == layer_sleep: return true
	layer_sleep = value
	bound_mask = -1
	rebuild()
	return bound_mask == (missing | preview_mask)

func pressure_options(sleep: bool) -> Dictionary:
	return {"priority":CHEST_PRIORITY,"reference_priority":ARMOR_PRIORITY,
		"direction":Cloth.LayeredDirection.MIN_NORMAL,
		"mode":Cloth.LayeredMode.PRESS_AND_SLEEP if sleep else Cloth.LayeredMode.PRESS}

# Convert the asset's panel and M02 vertex IDs to the shared reference buffer.
# Removing more panels only sends the newly deleted reference indices.
func sync_layer_links() -> bool:
	var mask := preview_mask | missing
	if mask == bound_mask: return true
	var replace := bound_mask<0 or (bound_mask & ~mask)!=0
	var deleted := PackedInt32Array()
	var changed := mask if replace else mask & ~bound_mask
	for j in ref_vertex_ids.size():
		if (changed & (1<<ref_panels[j])) or (replace and lost_vertices.has(ref_vertex_ids[j])):
			deleted.append(j)
	if replace:
		patch_links = [PackedFloat32Array(),PackedFloat32Array()]
		for k in range(0,layer_links.size(),12):
			var link := layer_links.slice(k,k+12)
			var side := int(link[0])/56
			link[0] -= side*56
			patch_links[side].append_array(link)
		if not layer_fit.set_layered_pressure(layer_links,pressure_options(false)): return false
	if not deleted.is_empty() and not layer_fit.remove_layered_vertices(deleted): return false
	live_counts = layer_fit.read_layered_state().link_counts
	held_count = layer_fit.read_spring_counts().layered
	for side in patches.size():
		var patch = patches[side]
		if replace:
			if not patch.update_layered_reference(layer_ref): return false
			if not patch.set_layered_pressure(patch_links[side],pressure_options(layer_sleep)): return false
		if not deleted.is_empty() and not patch.remove_layered_vertices(deleted): return false
		var state: Dictionary = patch.read_layered_state()
		patch_sleep[side] = state.sleeping
		mobile_count[side] = state.active_count
		var free: bool = state.active_count>0 and removed_bits(side)==63
		if free and not drivers[side]:
			drivers[side] = build_driver(side)
			if not drivers[side]: return false
			awake[side] = false
		elif not free and drivers[side]:
			drivers[side] = null
			chest_skin.reset(side)
			awake[side] = false
		if state.active_count==0: awake[side] = false
		for i in 56:
			if not awake[side] or state.sleeping[i]:
				deltas[side*56+i] = Vector3.ZERO
				residual[side*56+i] = Vector3.ZERO
	bound_mask = mask
	return true

var layer_revision := 0
var layer_max_mm := 100.0
var layer_fallback := true
var layer_gap := 3.0
var layer_strength := 0.18
var layer_fallback_count := 0
var layer_error := ""
var layer_counts := PackedInt32Array()

func layer_status() -> Dictionary:
	return {"sleep":layer_sleep,"armor_priority":ARMOR_PRIORITY,"chest_priority":CHEST_PRIORITY,
		"revision":layer_revision, "distance":layer_max_mm, "fallback":layer_fallback,
		"gap":layer_gap, "strength":layer_strength, "nearest":layer_fallback_count,
		"counts":Array(layer_counts), "missing":missing, "preview":preview_mask, "error":layer_error}

func tune_layered(gap_mm: float, strength: float) -> bool:
	if not is_finite(gap_mm) or not is_finite(strength) or gap_mm<0 or gap_mm>8 or strength<0 or strength>1: return false
	var before := layer_links
	var updated := before.duplicate()
	for k in range(0,updated.size(),12):
		updated[k+8] = gap_mm*0.1
		updated[k+10] = strength
	layer_links = updated
	var previous := bound_mask
	bound_mask = -1
	sync_layer_links()
	if bound_mask<0:
		layer_links = before
		bound_mask = previous
		return false
	layer_gap = gap_mm
	layer_strength = strength
	return true

func rebuild_layered(max_mm: float, fallback: bool) -> bool:
	# Prepare a complete candidate before replacing any live links.
	if not is_finite(max_mm) or max_mm<1 or max_mm>150 or dressing: return false
	var candidate := get_script().new() as RefCounted
	candidate.lost_vertices = lost_vertices
	candidate.layer_sleep = layer_sleep
	candidate.bound_mask = -1
	candidate.arrays = arrays
	candidate.panels = panels
	candidate.grid = grid
	candidate.depths = depths
	candidate.layer_gap = layer_gap
	candidate.layer_strength = layer_strength
	candidate.layer_max_mm = max_mm
	candidate.layer_fallback = fallback
	if not candidate.bind_shell():
		layer_error = "연결 누락 · 기존 빌드 유지"
		return false
	candidate.missing = missing
	candidate.preview_mask = preview_mask
	candidate.sync_layer_links()
	if candidate.bound_mask != (missing | preview_mask): return false
	ref_vertex_ids = candidate.ref_vertex_ids
	ref_panels = candidate.ref_panels
	layer_fit = candidate.layer_fit
	layer_owner = candidate.layer_owner
	layer_links = candidate.layer_links
	layer_ref = candidate.layer_ref
	layer_goals = candidate.layer_goals
	layer_counts = candidate.layer_counts
	layer_fallback_count = candidate.layer_fallback_count
	held_count = candidate.held_count
	bound_mask = -1
	layer_max_mm = max_mm
	layer_fallback = fallback
	layer_error = ""
	layer_revision += 1
	rebuild()
	return bound_mask == (missing | preview_mask)

func bind_shell() -> bool:
	layer_counts.resize(12)
	var owner := PackedInt32Array()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var source_ids := PackedInt32Array()
	var mm := PackedVector3Array()
	for panel in panels.size():
		for id in panels[panel]:
			source_ids.append(id)
			mm.append(verts[id]*1000.0)
			owner.append(panel)
	var shell := TriangleMesh.new()
	var compact := {}
	shell.create_from_faces(mm)
	var mobility := PackedFloat32Array()
	var tris := Cloth.grid_indices(7,8)
	for id in Cloth.grid_indices(7,8): tris.append(id+56)
	for i in grid.size():
		var p := grid[i]
		layer_owner.append(-1)
		layer_goals.append(p)
		mobility.append(0.0)
		if depths[i]<=0: continue
		var hit := shell.intersect_ray(Vector3(p.x,p.y,0.35)*1000.0,Vector3.FORWARD)
		var k := -1
		var bary := Vector3.ONE/3.0
		if not hit.is_empty() and hit.position.distance_to(p*1000.0)<=layer_max_mm:
			k = 3*int(hit.face_index)
			bary = Geometry3D.get_triangle_barycentric_coords(hit.position,mm[k],mm[k+1],mm[k+2])
		else:
			# A folded edge can lie outside the front projection.
			if not layer_fallback: return false
			layer_fallback_count += 1
			var best := layer_max_mm*layer_max_mm*0.000001
			for j in range(0,mm.size(),3):
				if owner[j]/6 != i/56: continue
				var dist := p.distance_squared_to((verts[source_ids[j]]+verts[source_ids[j+1]]+verts[source_ids[j+2]])/3.0)
				if dist<best:
					best = dist
					k = j
		if k<0 or owner[k]/6 != i/56 or not bary.is_finite(): return false
		var n := (mm[k+1]-mm[k]).cross(mm[k+2]-mm[k])
		# Min Normal faces into the garment regardless of triangle winding.
		var sign_to_chest := 1.0 if n.dot(Vector3.FORWARD)>=0.0 else -1.0
		layer_owner[i] = owner[k]
		layer_counts[owner[k]] += 1
		# Only transform vertices used by a live triangle. A shared source
		# vertex must have independent lifetimes across detachable panels.
		layer_links.append(i)
		for j in range(k,k+3):
			var key := Vector2i(owner[k],source_ids[j])
			if not compact.has(key):
				compact[key] = layer_ref.size()
				layer_ref.append(verts[source_ids[j]])
				ref_vertex_ids.append(source_ids[j])
				ref_panels.append(owner[k])
			layer_links.append(compact[key])
		layer_links.append_array(PackedFloat32Array([bary.x,bary.y,bary.z,
			sign_to_chest,layer_gap*0.1,-1,layer_strength,0]))
		layer_goals[i] = p+Vector3.FORWARD*PROJECTION_M
		mobility[i] = 1.0
	if layer_counts.has(0): return false
	layer_revision += 1
	held_count = layer_links.size()/12
	layer_fit = Cloth.new()
	var cfg := {"enableStandard":false,"enableStretch":false,"enableBend":false,
		"simulationMethod":1,"enableDistanceSpring":true,"distanceSpringMaxCm":0.025,
		"distanceSpringStiffness":0.055,"distanceSpringNormalStiffness":0.0,
		"stiffness":0.0,"damping":0.7,"gravity":{"z":0.0},"maxTravelCm":6.0,"subSteps":1}
	return layer_fit.configure(grid,tris,mobility,cfg) and layer_fit.update_layered_reference(layer_ref)

func held(side: int, i: int) -> bool:
	return live_counts[side*56+i]>0

func start_dressing() -> void:
	if not layer_fit or missing or preview or not lost_vertices.is_empty(): return
	if not dressing_mesh:
		var body := arrays.duplicate(true)
		apply_undersuit(body,true)
		dressing_mesh = build_mesh(body)
	if not layer_fit.step(grid,Transform3D.IDENTITY,[],0,true): return
	source.mesh = dressing_mesh
	dressing = true
	# Let the native layer take up the largest overlap before the first draw.
	for tick in 5:
		if not step_dressing(1.0/60): break

func step_dressing(dt: float) -> bool:
	if dt<=0.0: return true
	if not layer_fit.step(layer_goals,Transform3D.IDENTITY,[],dt,false): return false
	var remaining := 0.0
	for i in grid.size():
		deltas[i] = layer_fit.points[i]-grid[i]
		remaining = maxf(remaining,layer_fit.points[i].distance_squared_to(layer_goals[i]))
	if remaining < 0.00000225:
		dressing = false
		rebuild()
		deltas.fill(Vector3.ZERO)
	original.surface_get_material(0).set_shader_parameter("chest_motion",deltas)
	return true

func removed_bits(side: int) -> int:
	return ((missing | preview_mask) >> (side*6)) & 63

func active_count() -> int:
	return mobile_count[0]+mobile_count[1]

func sync_release() -> void:
	if not sync_layer_links():
		push_error("Cannot update Shogun Layered links")
		return
	original.surface_get_material(0).set_shader_parameter("chest_motion",residual)

func rebuild() -> void:
	if dressing:
		dressing = false
		deltas.fill(Vector3.ZERO)
	sync_release()
	if missing == 0 and not preview and layer_sleep and lost_vertices.is_empty():
		source.mesh = original
		return
	var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var discard: Array[Vector2i] = []
	for i in panels.size():
		if not ((missing | preview_mask) & (1 << i)): continue
		var ranges: Array = PANELS[i]
		for k in range(0,ranges.size(),2):
			discard.append(Vector2i(3*ranges[k],3*(ranges[k+1]+1)))
	discard.sort()
	var front := PackedInt32Array()
	var cursor := 0
	for span in discard:
		front.append_array(ids.slice(cursor,span.x))
		cursor = span.y
	front.append_array(ids.slice(cursor))
	var body := arrays.duplicate(true)
	body[Mesh.ARRAY_INDEX] = front
	apply_undersuit(body)
	source.mesh = build_mesh(body)

# Bind-space shape of the red undersuit once all six plates on a side are gone.
# These are the two UV-split M02 fabric islands, never the collar, pendant or belt.
const INNER_RANGES := [[[3272,3630],[8060,8256]],[[4091,4627],[8257,8275]]]
# Eve centre-to-flank depth 138.2 - 50 mm, fitted onto Shogun at 79.4 mm.
const PROJECTION_M := 0.0377

# Column two follows the crown of Eve's fitted surface. Bake once in metres.
static var crown := make_crown()

static func make_crown() -> Curve:
	var curve := Curve.new()
	var rows: Array = Profile.SURFACE_ROWS.eve
	for i in range(rows.size()-1,-1,-1):
		var a: Array = rows[maxi(0,i-1)]
		var b: Array = rows[mini(rows.size()-1,i+1)]
		var slope: float = float(a[6]-b[6])/(a[0]-b[0])
		if rows[i][6] >= maxf(a[6],b[6]): slope = 0.0
		curve.add_point(Vector2(0.096+rows[i][0]*0.001,0.0294+rows[i][6]*0.001),slope,slope)
	curve.bake_resolution = 1000
	return curve

# Match the smooth panel envelope, not the individual embossed triangles.
# Both halves use the same rest coordinates and meet tangentially at x=0.
static func inner_profile(p: Vector3) -> Vector3:
	var x := absf(p.x)
	var shape := smoothstep(0.058,0.113,p.z)*(1.0-smoothstep(0.068,0.121,x))
	shape *= smoothstep(1.311,1.357,p.y)*(1.0-smoothstep(1.389,1.432,p.y))
	var shell := shell_vertex(Vector3(p.x,p.y,0.139))
	var inset := shell.z-0.012
	return p+Vector3.BACK*shape*0.92*maxf(0.0,inset-p.z)

static func released_vertex(p: Vector3, joined := false) -> Vector3:
	var x := absf(p.x)
	var flank := maxf(0.0,x-0.039)
	# A single convex arc across the crown avoids a change of slope where
	# the Eve display rows meet. Roll off into the collar and waist only.
	var dy := p.y-1.375
	var radius := 0.045
	var drop := dy*dy/(radius+sqrt(radius*radius+0.22*dy*dy))
	var front := crown.sample_baked(0.076)-drop-14.0*flank*flank
	front -= 0.005*(1.0-smoothstep(0.0,0.055,x))
	var w := smoothstep(0.040,0.095,p.z)*(1.0-smoothstep(0.075,0.145,x))
	w *= smoothstep(1.298,1.351,p.y)*(1.0-smoothstep(1.401,1.479,p.y))
	# Keep the centre clasp and the leather armhole binding above the cloth.
	var clasp := (1.0-smoothstep(0.008,0.041,x))*smoothstep(1.389,1.439,p.y)
	var armhole := smoothstep(0.061,0.121,x)*smoothstep(1.310,1.406,p.y)
	w *= (1.0-0.48*clasp)*(1.0-armhole)
	# Keep a positive thickness derivative across the original folded trim.
	var depth := lerpf(maxf(0.0,front-p.z),PROJECTION_M,0.18)
	var relaxed := p+Vector3(p.x*0.056,0.002,depth)*w
	return relaxed if joined else inner_profile(p).lerp(relaxed,smoothstep(0.0,0.042,x))

func free_weight(side: int, i: int) -> float:
	return 1.0 if depths[i] > 0 and not held(side,i) else 0.0

# Interpolate the authored fitted and free garment shapes at the cloth UVs.
func garment_vertex(p: Vector3, side: int, joined: bool, free := false) -> Vector3:
	var target := released_vertex(p,joined)
	if free or removed_bits(side) == 63: return target
	var col := clampf(absf(p.x)/0.022,0.0,5.999)
	var row := clampf((1.454-p.y)/0.01857,0.0,6.999)
	var i := int(row)*7+int(col)
	var u := smoothstep(0.0,1.0,col-floorf(col))
	var v := smoothstep(0.0,1.0,row-floorf(row))
	var top := lerpf(free_weight(side,i),free_weight(side,i+1),u)
	var bottom := lerpf(free_weight(side,i+7),free_weight(side,i+8),u)
	return inner_profile(p).lerp(target,lerpf(top,bottom,v))

# Diffuse only within each fabric island, retaining the original four bone
# slots. Read one immutable pass at a time so triangle order cannot bias it.
var soft_weights := PackedFloat32Array()

func soften_weights() -> void:
	var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var neighbors := {}
	var spans := INNER_FACES.duplicate()
	spans.append([original.surface_get_array_index_len(0)/3,ids.size()/3-1])
	for span in spans:
		for k in range(span[0]*3,(span[1]+1)*3,3):
			for j in 3:
				var a := ids[k+j]
				if not neighbors.has(a): neighbors[a] = {}
				neighbors[a][ids[k+(j+1)%3]] = true
				neighbors[a][ids[k+(j+2)%3]] = true
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	soft_weights = arrays[Mesh.ARRAY_WEIGHTS]
	for pass_id in 2:
		var result := soft_weights.duplicate()
		for id in neighbors:
			var mean := {}
			for adj in neighbors[id]:
				for h in range(adj*4,adj*4+4):
					mean[bones[h]] = mean.get(bones[h],0.0)+soft_weights[h]
			var total := 0.0
			for h in range(id*4,id*4+4):
				if soft_weights[h] <= 0.0: continue
				var influence: float = mean.get(bones[h],0.0)/neighbors[id].size()
				result[h] = lerpf(soft_weights[h],influence,0.65)
				total += result[h]
			for h in range(id*4,id*4+4): result[h] /= total
		soft_weights = result

# Cache the fitted tangent frame once. Partial cuts reuse it on the covered side.
var fitted_normals := PackedVector3Array()
var fitted_tangents := PackedFloat32Array()

func fit_frames() -> void:
	fitted_normals = arrays[Mesh.ARRAY_NORMAL].duplicate()
	fitted_tangents = arrays[Mesh.ARRAY_TANGENT].duplicate()
	var d := 0.0001
	for side in render_ranges:
		for span in side:
			for id in range(span[0],span[1]+1):
				var p: Vector3 = arrays[Mesh.ARRAY_VERTEX][id]
				var center := inner_profile(p)
				if center.is_equal_approx(p): continue
				var basis := Basis((inner_profile(p+Vector3.RIGHT*d)-center)/d,
					(inner_profile(p+Vector3.UP*d)-center)/d,(inner_profile(p+Vector3.BACK*d)-center)/d)
				transform_frame(id,basis,fitted_normals,fitted_tangents)

func apply_undersuit(body: Array, free := false) -> void:
	var joined := free or (removed_bits(0) == 63 and removed_bits(1) == 63)
	var vertices := fitted.duplicate()
	var links := PackedFloat32Array()
	links.resize(vertices.size()*4)
	var normals := fitted_normals.duplicate()
	var tangents := fitted_tangents.duplicate()
	for side in 2:
		if layer_sleep and not free and not removed_bits(side) and lost_vertices.is_empty(): continue
		for span in render_ranges[side]:
			for id in range(span[0],span[1]+1):
				var p: Vector3 = arrays[Mesh.ARRAY_VERTEX][id]
				var target := garment_vertex(p,side,joined,free)
				# Mark the whole UV island, including still vertices between moving
				# triangles. A zero weight keeps this material tag out of the solve.
				links[id*4] = -1.0
				if p.is_equal_approx(target): continue
				vertices[id] = target
				var col := clampf(absf(p.x)/0.022,0.0,5.999)
				var row := clampf((1.454-p.y)/0.01857,0.0,6.999)
				if free:
					# While fitting, sample the moving interior even at the hem.
					col = clampf(col,1.0,4.999)
					row = clampf(row,1.0,5.999)
				links[id*4] = 1+side*56+int(row)*7+int(col)
				links[id*4+1] = col-floorf(col)
				links[id*4+2] = row-floorf(row)
				var freedom := clampf((target.z-p.z)/PROJECTION_M,0.0,1.0)
				var blend := freedom*smoothstep(0.0,0.016,absf(p.x))
				for h in range(id*4,id*4+4):
					body[Mesh.ARRAY_WEIGHTS][h] = lerpf(body[Mesh.ARRAY_WEIGHTS][h],soft_weights[h],blend)
				links[id*4+3] = freedom if free else smoothstep(0.0,1.0,clampf((released_vertex(p,joined).z-p.z)/PROJECTION_M,0.0,1.0))
				if not free and removed_bits(side) == 63:
					# Taper the bone to zero at the centre seam, armhole and hems.
					var edge := minf(minf(col,6.0-col),minf(row,7.0-row))
					chest_skin.weight_vertex(body,id,side,links[id*4+3]*smoothstep(0.0,1.6,edge))
				# Transform the tangent frame with the same local shape gradient.
				var d := 0.0001
				var basis := Basis((garment_vertex(p+Vector3.RIGHT*d,side,joined,free)-target)/d,
					(garment_vertex(p+Vector3.UP*d,side,joined,free)-target)/d,
					(garment_vertex(p+Vector3.BACK*d,side,joined,free)-target)/d)
				normals[id] = arrays[Mesh.ARRAY_NORMAL][id]
				for axis in 3:
					tangents[4*id+axis] = arrays[Mesh.ARRAY_TANGENT][4*id+axis]
				transform_frame(id,basis,normals,tangents)
	# Mirrored clasp frame, bevels and stone. All layers share the same
	# attachment slope, with the top under the collar fixed.
	if joined:
		for span in [[700,767],[898,965],[10909,11010],[11149,11250],[12071,12182],[13921,13943]]:
			for id in range(span[0],span[1]+1):
				var v := vertices[id]
				var t := clampf((v.y-1.424)/0.041,0.0,1.0)
				vertices[id].z += 0.019*(1.0-smoothstep(0.0,1.0,t))
				var slope := -0.019*6.0*t*(1.0-t)/0.041
				transform_frame(id,Basis(Vector3.RIGHT,Vector3(0,1,slope),Vector3.BACK),normals,tangents)
	body[Mesh.ARRAY_CUSTOM1] = links
	body[Mesh.ARRAY_VERTEX] = vertices
	body[Mesh.ARRAY_NORMAL] = normals
	body[Mesh.ARRAY_TANGENT] = tangents
	for half in 2:
		if free or removed_bits(half): append_gusset(body,half)

static func transform_frame(id: int, basis: Basis, normals: PackedVector3Array, tangents: PackedFloat32Array) -> void:
	normals[id] = (basis.inverse().transposed()*normals[id]).normalized()
	if not tangents.is_empty():
		var k := 4*id
		var t := basis*Vector3(tangents[k],tangents[k+1],tangents[k+2])
		t = t.slide(normals[id]).normalized()
		tangents[k] = t.x
		tangents[k+1] = t.y
		tangents[k+2] = t.z

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const Profile = preload("res://scripts/ezcloth_profiles/chest.gd")
const Graphs = preload("res://scripts/sim_graphs.gd")
const INNER_FACES := [[4878,5497],[13150,13516],[6329,7283],[13517,13548]]
var patches: Array[RefCounted] = []
var drivers: Array[RefCounted] = [null,null]
var chest_skin := preload("res://scripts/shogun_chest_skin.gd").new()
var residual := PackedVector3Array()
var pivots := PackedVector3Array()

var awake := [false,false]
var deltas := PackedVector3Array()
var pin_distances_cm := PackedFloat32Array()
var depths := PackedFloat32Array()
var grid := PackedVector3Array()
var fitted := PackedVector3Array()
var spine := -1
var curves := {}
var frame := Transform3D.IDENTITY
func advance_ns() -> int:
	var ns := 0
	for side in 2:
		if awake[side]: ns += patches[side].read_last_advance_ns()
	return ns

# Fit the unloaded fabric against the authored inner silhouette once. Both
# garment and shell follow the same skin palette until a side is released.
func fit_armor() -> bool:
	var natural := PackedVector3Array()
	var targets := PackedVector3Array()
	var mobility := PackedFloat32Array()
	var ids := PackedInt32Array()
	var remap := {}
	var rest: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for span in INNER_FACES:
		for i in range(3*span[0],3*(span[1]+1)):
			var id: int = arrays[Mesh.ARRAY_INDEX][i]
			if not remap.has(id):
				remap[id] = natural.size()
				var p := rest[id]
				natural.append(released_vertex(p,true))
				targets.append(inner_profile(p))
				mobility.append(0.0 if natural[-1].is_equal_approx(targets[-1]) else 1.0)
			ids.append(remap[id])
	var fit := Cloth.new()
	var options := {"enableStandard":false,"enableStretch":false,"enableBend":false,
		"simulationMethod":1,"enableDistanceSpring":true,"distanceSpringMaxCm":0.025,
		"distanceSpringStiffness":1.0,"distanceSpringNormalStiffness":0.0,
		"stiffness":0.0,"gravity":{"z":0.0},"maxTravelCm":6.0,"subSteps":1}
	if not fit.configure(natural,ids,mobility,options): return false
	if not fit.step(natural,Transform3D.IDENTITY,[],0,true): return false
	if not fit.step(targets,Transform3D.IDENTITY,[],1.0/60,false): return false
	fitted = rest.duplicate()
	for id in remap:
		var p := fit.points[remap[id]]
		if not p.is_finite() or p.distance_to(targets[remap[id]]) > 0.0003: return false
		fitted[id] = p
	return true

func setup_cloth(rig: Skeleton3D) -> bool:
	spine = rig.find_bone("spine_02")
	if spine < 0 or not fit_armor(): return false
	const Surface = preload("res://scripts/chest_dynamics.gd")
	const RuntimeProfile = preload("res://addons/motion_studio_ezcloth/runtime/profile.gd")
	for side in 2:
		for row in Profile.LOD_ROWS[0]:
			var line := Surface.grid_row("eve",row,0)
			for col in line.size():
				var point := line[col]
				if side == 1: point.x = -point.x
				grid.append(point+Vector3(0,1.396,0.0294))
				depths.append(Surface.surface_mobility("eve",row,col,0))
	pin_distances_cm = RuntimeProfile.anchor_distances_cm(grid.slice(0,56),depths.slice(0,56))
	for side in 2:
		pivots.append(grid[side*56+30]-Vector3.BACK*Profile.DYNAMIC.leverLength)
	if not chest_skin.setup(rig,source,spine,pivots): return false
	if not tune_motion({}) or not bind_shell() or not configure({}): return false
	var body := arrays.duplicate(true)
	body[Mesh.ARRAY_VERTEX] = fitted.duplicate()
	refine_undersuit()
	fit_frames()
	var count: int = body[Mesh.ARRAY_VERTEX].size()
	body[Mesh.ARRAY_NORMAL] = fitted_normals.slice(0,count)
	body[Mesh.ARRAY_TANGENT] = fitted_tangents.slice(0,count*4)
	original = build_mesh(body)
	source.mesh = original
	soften_weights()
	return true

# Only the released render mesh needs extra samples. Keep the original face
# offsets intact for picking/repair and append the extra fabric triangles.
var render_ranges: Array = INNER_RANGES.duplicate(true)

func midpoint(a: int, b: int, cache: Dictionary, limit: float) -> int:
	var key := Vector2i(mini(a,b),maxi(a,b))
	if cache.has(key): return cache[key]
	var va: Vector3 = arrays[Mesh.ARRAY_VERTEX][a]
	var vb: Vector3 = arrays[Mesh.ARRAY_VERTEX][b]
	var m := (va+vb)*0.5
	if m.y<1.30 or m.y>1.478 or m.z<0.043 or va.distance_squared_to(vb)<=limit*limit:
		return -1
	var id: int = arrays[Mesh.ARRAY_VERTEX].size()
	cache[key] = id
	var na: Vector3 = arrays[Mesh.ARRAY_NORMAL][a]
	var nb: Vector3 = arrays[Mesh.ARRAY_NORMAL][b]
	# Project the edge midpoint towards its two tangent planes on smooth edges.
	if na.dot(nb)>0.65:
		m -= (na*na.dot(m-va)+nb*nb.dot(m-vb))*0.25
	arrays[Mesh.ARRAY_VERTEX].append(m)
	fitted.append(inner_profile(m))
	arrays[Mesh.ARRAY_NORMAL].append((na+nb).normalized())
	arrays[Mesh.ARRAY_TEX_UV].append((arrays[Mesh.ARRAY_TEX_UV][a]+arrays[Mesh.ARRAY_TEX_UV][b])*0.5)
	for slot in [Mesh.ARRAY_TANGENT,Mesh.ARRAY_CUSTOM0]:
		if arrays[slot] == null: continue
		for k in 4:
			var value: float = arrays[slot][4*a+k]
			if k < 3: value = (value+arrays[slot][4*b+k])*0.5
			arrays[slot].append(value)
	var blend := {}
	for end in [a,b]:
		for k in range(end*4,end*4+4):
			var bone: int = arrays[Mesh.ARRAY_BONES][k]
			blend[bone] = blend.get(bone,0.0)+arrays[Mesh.ARRAY_WEIGHTS][k]
	var bones := blend.keys()
	bones.sort_custom(func(i,j): return blend[i]>blend[j])
	var total := 0.0
	for k in mini(4,bones.size()): total += blend[bones[k]]
	for k in 4:
		arrays[Mesh.ARRAY_BONES].append(bones[k] if k<bones.size() else 0)
		arrays[Mesh.ARRAY_WEIGHTS].append(blend[bones[k]]/total if k<bones.size() else 0.0)
	return id

func split_faces(ids: PackedInt32Array, limit: float, cache: Dictionary) -> PackedInt32Array:
	var output := PackedInt32Array()
	for j in range(0,ids.size(),3):
		var a := ids[j]
		var b := ids[j+1]
		var c := ids[j+2]
		var ab := midpoint(a,b,cache,limit)
		var bc := midpoint(b,c,cache,limit)
		var ca := midpoint(c,a,cache,limit)
		if ab<0 and bc<0 and ca<0:
			output.append_array(PackedInt32Array([a,b,c]))
		elif ab>=0 and bc>=0 and ca>=0:
			output.append_array(PackedInt32Array([a,ab,ca,ab,b,bc,ca,bc,c,ab,bc,ca]))
		else:
			# Rotate until the split edge precedes the unsplit edge.
			for turn in 3:
				if ab>=0 and bc<0: break
				var t := a
				a=b; b=c; c=t
				t=ab; ab=bc; bc=ca; ca=t
			output.append_array(PackedInt32Array([ab,b,c]))
			if ca<0: output.append_array(PackedInt32Array([a,ab,c]))
			else: output.append_array(PackedInt32Array([a,ab,ca,ca,ab,c]))
	return output

# Sew the exposed M02 armhole hem to the waist lining. Use the actual
# subdivided boundary, including its midpoint skin weights and cloth links.
const HEM := [[8225,8224,8221,8214,8213,8210,8203,3568,3564],
	[4505,4508,4509,4512,4515,4516,4518,4522,4527]]
const LINING := [[6567,6569,6588,6577,6579,6578,6510],
	[6952,6954,6956,6957,6894,6891,6887]]
var gussets := [PackedInt32Array(),PackedInt32Array()]

func hem_edge(a: int, b: int, splits: Dictionary, edge: Array) -> void:
	var mid: int = splits.get(Vector2i(mini(a,b),maxi(a,b)),-1)
	if mid < 0:
		edge.append(a)
		return
	hem_edge(a,mid,splits,edge)
	hem_edge(mid,b,splits,edge)

func build_gusset(side: int, splits: Dictionary) -> void:
	var rim: Array = []
	var seam: Array = LINING[side]
	for k in range(HEM[side].size()-1):
		hem_edge(HEM[side][k],HEM[side][k+1],splits,rim)
	rim.append(HEM[side][-1])
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var a := 0
	var b := 0
	while a+1<rim.size() or b+1<seam.size():
		var u: int = rim[a]
		var l: int = seam[b]
		var top := b+1==seam.size() or (a+1<rim.size() and v[rim[a+1]].distance_squared_to(v[l]) < v[u].distance_squared_to(v[seam[b+1]]))
		if top: a += 1
		else: b += 1
		var next: int = rim[a] if top else seam[b]
		gussets[side].append_array(PackedInt32Array([u,next,l] if side==0 else [l,next,u]))

func append_gusset(body: Array, side: int) -> void:
	# Both boundaries use different atlas islands. Duplicate the seam for a
	# continuous red fabric UV patch without changing the original trim.
	var copies := {}
	for id in gussets[side]:
		if not copies.has(id):
			var v: Vector3 = body[Mesh.ARRAY_VERTEX][id]
			copies[id] = body[Mesh.ARRAY_VERTEX].size()
			body[Mesh.ARRAY_VERTEX].append(v)
			body[Mesh.ARRAY_NORMAL].append(body[Mesh.ARRAY_NORMAL][id])
			body[Mesh.ARRAY_TEX_UV].append(Vector2(0.396+(v.z-0.07)*0.3,0.272+(1.33-v.y)*0.4))
			for slot in [Mesh.ARRAY_TANGENT,Mesh.ARRAY_CUSTOM0,Mesh.ARRAY_CUSTOM1,Mesh.ARRAY_BONES,Mesh.ARRAY_WEIGHTS]:
				if body[slot] != null: body[slot].append_array(body[slot].slice(id*4,id*4+4))
			if body[Mesh.ARRAY_CUSTOM1][-4] == 0: body[Mesh.ARRAY_CUSTOM1][-4] = -1.0
		body[Mesh.ARRAY_INDEX].append(copies[id])

func refine_undersuit() -> void:
	var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for side in 2:
		var start: int = arrays[Mesh.ARRAY_VERTEX].size()
		var fabric := PackedInt32Array()
		for span in INNER_FACES.slice(side*2,side*2+2):
			fabric.append_array(ids.slice(3*span[0],3*(span[1]+1)))
		var splits := {}
		var fine := split_faces(split_faces(fabric,0.0,splits),0.009,splits)
		build_gusset(side,splits)
		var cursor := 0
		for span in INNER_FACES.slice(side*2,side*2+2):
			for k in range(3*span[0],3*(span[1]+1)):
				ids[k] = fine[cursor]
				cursor += 1
		ids.append_array(fine.slice(cursor))
		render_ranges[side].append([start,arrays[Mesh.ARRAY_VERTEX].size()-1])
	arrays[Mesh.ARRAY_INDEX] = ids

func build_mesh(body: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var flags := original.surface_get_format(0)
	if body[Mesh.ARRAY_CUSTOM1] != null: flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,body,[],{},flags)
	mesh.surface_set_material(0,original.surface_get_material(0))
	return mesh

func released(side: int) -> bool:
	return mobile_count[side] > 0

func configure(next: Dictionary) -> bool:
	patches.resize(2)
	deltas.resize(112)
	residual.resize(112)
	for side in 2:
		if not configure_side(side,next): return false
	curves = next.duplicate(true)
	bound_mask = -1
	if not sync_layer_links(): return false
	original.surface_get_material(0).set_shader_parameter("chest_motion",residual)
	return true

# Shogun has no authored chest bones. Bind each grid to an EzCloth virtual
# joint behind its apex, keeping seams and armor-covered samples spine driven.
var bone_options := {}

func tune_motion(values: Dictionary) -> bool:
	var eve: Dictionary = Profile.PROFILES.eve
	var next := {"enabled":true,"alpha":Profile.BONE_DEFAULTS.alpha,
		"angle":rad_to_deg(2.0*asin(eve.travel/(2.0*Profile.DYNAMIC.leverLength))),
		"stiffness":pow(TAU*eve.hz*Profile.SOLVER.dt*Profile.BONE_DEFAULTS.stiffnessFrequencyScale,2),
		"damping":Profile.BONE_DEFAULTS.dampingScale*eve.damping}
	for key in values:
		if not next.has(key): return false
	next.merge(values,true)
	for side in 2:
		if drivers[side] and not drivers[side].set_motion_options(driver_settings(next)): return false
		if next.enabled != bone_options.get("enabled",true): awake[side] = false
	bone_options = next
	return true

func driver_settings(options: Dictionary) -> Dictionary:
	return {"alpha":options.alpha if options.enabled else 0.0,"angularLimit":options.angle,
		"stiffness":options.stiffness,"damping":options.damping}

func build_driver(side: int) -> RefCounted:
	var driver: RefCounted = ClassDB.instantiate("EzClothBoneSolver")
	var lever: float = Profile.DYNAMIC.leverLength
	var settings := driver_settings(bone_options)
	settings.merge({"targetFramerate":Profile.BONE_SOLVER.targetFramerate,
		"teleportDistance":Profile.BONE_SOLVER.teleportDistance,"maxTipTravelM":Profile.PROFILES.eve.travel})
	if not driver.configure(PackedInt32Array([-1]),PackedVector3Array([Vector3.BACK*lever]),settings): return null
	var ids := PackedInt32Array()
	var offsets := PackedVector3Array()
	var pins := PackedInt32Array()
	var fixed := PackedVector3Array()
	ids.resize(56)
	for i in 56:
		var p := grid[side*56+i]
		offsets.append(p-pivots[side])
		if i%7 == 0:
			pins.append(i)
			fixed.append(p)
	if not driver.bind_surface(ids,offsets) or not driver.bind_surface_pins(pins,fixed): return null
	return driver

func configure_side(side: int, next: Dictionary) -> bool:
	var cfg := Profile.SURFACE_SETTINGS.duplicate(true)
	cfg.merge(Profile.SOLVER,true)
	cfg.erase("dampingScale")
	cfg.erase("dt")
	cfg.standardStiffness = next.get("standard",Profile.SURFACE_SETTINGS.standardStiffness)
	cfg.stretchStiffness = next.get("stretch",Profile.STRETCH_STIFFNESS)
	cfg.windScale = next.get("wind_scale",0.0)
	cfg.particleRadius = Profile.SOLVER.particleRadiusCm
	cfg.subSteps = 2
	cfg.enableDistanceSpring = true
	cfg.distanceSpringStiffness = 1.0
	cfg.distanceSpringMaxCm = 10.0
	cfg.distanceSpringNormalStiffness = 0.0
	Graphs.bind_options(cfg,next)
	var weights := PackedFloat32Array()
	var travel := PackedFloat32Array()
	var mask := PackedFloat32Array()
	for i in 56:
		var t := depths[i]
		var fixed := t == 0 or Graphs.fixed(next,t,pin_distances_cm[i])
		weights.append(0.0 if fixed else t)
		travel.append(Graphs.travel_cm(next,t,Profile.SOLVER.maxTravelCm*t))
		mask.append(Graphs.distance_strength(next,t))
	cfg.travelCm = travel
	cfg.distanceMask = mask
	cfg.independentPins = true
	cfg.weightedTravel = true
	cfg.springDepth = depths.slice(0,56)
	if next.has("bend"):
		var samples := PackedFloat32Array()
		for i in 65: samples.append(Graphs.sample(next.bend,i/64.0))
		cfg.bendScaleSamples = samples
	Graphs.bind_contact(cfg,next.get("contact",{}),cfg.springDepth)
	var triangles := Cloth.grid_indices(7,8)
	var candidate := Cloth.new()
	if not candidate.configure(grid.slice(side*56,side*56+56),triangles,weights,cfg): return false
	patches[side] = candidate
	awake[side] = false
	chest_skin.reset(side)
	for i in 56:
		deltas[side*56+i] = Vector3.ZERO
		residual[side*56+i] = Vector3.ZERO
	return true

func advance(xf: Transform3D, to_actor: Basis, gravity: Vector3, wind: Vector3, shapes: Array, dt: float, reset: bool) -> bool:
	frame = xf
	var reference := PackedVector3Array()
	if (released(0) and removed_bits(0)!=63) or (released(1) and removed_bits(1)!=63):
		reference = frame*layer_ref
	for side in 2:
		if not released(side): continue
		var cloth = patches[side]
		if removed_bits(side)!=63 and held_count and not cloth.update_layered_reference(reference): return false
		var offset := side*56
		var target := frame * grid.slice(offset,offset+56)
		var driver := drivers[side]
		var restart: bool = reset or not awake[side] or dt == 0
		var goals := target
		cloth.acceleration = gravity
		if driver:
			var joint := frame * Transform3D(Basis.IDENTITY,pivots[side])
			if not driver.set_surface_pin_frame(frame): return false
			var solved: Array = driver.advance([joint],gravity-Vector3.DOWN*9.81,dt,restart)
			if solved.is_empty(): return false
			chest_skin.pose(side,frame,solved[0])
			goals = driver.surface_targets()
			cloth.acceleration = Vector3.ZERO
		if not cloth.solver.set_wind(wind): return false
		if not cloth.step(goals,frame,shapes,dt,restart): return false
		awake[side] = true
		# The skin already carries the joint. The shader receives only cloth travel.
		for i in 56:
			if patch_sleep[side][i]: continue
			deltas[offset+i] = to_actor * (cloth.points[i]-target[i])
			residual[offset+i] = to_actor * (cloth.points[i]-goals[i])
	original.surface_get_material(0).set_shader_parameter("chest_motion",residual)
	return true
