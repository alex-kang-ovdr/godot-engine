extends MeshInstance3D
## World-space overlay for rig hierarchy and the cuttable accessory.
const Palette = preload("res://demo/web_debug/shogun_debug.gd")
const STATES := [Palette.COLOR_PT_DISABLED, Palette.COLOR_PT_ACTIVE, Palette.COLOR_PT_COLLIDING]
const BONE := Color(1.0, 0.78, 0.24, 0.90)
const CONSTRAINT_COLORS := [Color.TRANSPARENT, Color("55dfff"), Color("ffae48"), Color("71ffb5"), Color("e592ff")]
var constraint_material := StandardMaterial3D.new()
var sim_graphs: RefCounted
var fill := StandardMaterial3D.new()
var dots := StandardMaterial3D.new()
var lines := ImmediateMesh.new()
var material := StandardMaterial3D.new()

var bone_material := StandardMaterial3D.new()
var bone_count := 0
var range_mesh := MultiMesh.new()
var range_count := 0
var contact_view := false
var range_links := PackedVector3Array()
var range_colors := PackedColorArray()

func _ready() -> void:
	var spheres := MultiMeshInstance3D.new()
	spheres.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sphere := SphereMesh.new()
	sphere.radial_segments = 16
	sphere.rings = 8
	sphere.height = 2.0
	sphere.radius = 1.0
	var tint := StandardMaterial3D.new()
	tint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tint.no_depth_test = true
	tint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	tint.vertex_color_use_as_albedo = true
	tint.albedo_color = Color(1,1,1,0.10)
	tint.render_priority = 7
	sphere.material = tint
	range_mesh.transform_format = MultiMesh.TRANSFORM_3D
	range_mesh.use_colors = true
	range_mesh.mesh = sphere
	spheres.multimesh = range_mesh
	add_child(spheres)
	mesh = lines
	top_level = true
	global_transform = Transform3D.IDENTITY
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = true
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	for mat in [fill, dots, constraint_material, bone_material]:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.vertex_color_use_as_albedo = true
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.no_depth_test = true
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bone_material.render_priority = 9
	bone_material.cull_mode = BaseMaterial3D.CULL_BACK
	fill.render_priority = 2
	material.render_priority = 3
	constraint_material.render_priority = 8
	dots.render_priority = 10
	dots.use_point_size = true
	dots.point_size = 6.0
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hide()

func _line(a: Vector3, b: Vector3, color: Color) -> void:
	lines.surface_set_color(color)
	lines.surface_add_vertex(a)
	lines.surface_add_vertex(b)

func refresh(actor, tie, mode: int, shogun: bool, dynamics, constraint_mode := 0, hair_cut = null) -> void:
	lines.clear_surfaces()
	bone_count = 0
	range_count = 0
	range_links.clear()
	range_colors.clear()
	range_mesh.visible_instance_count = 0
	var focus := ""
	if sim_graphs and sim_graphs.overlay and mode in [1,4]:
		focus = sim_graphs.part
		mode = sim_graphs.part_view
		if mode == 0:
			visible = false
			return
		constraint_mode = 0
	contact_view = mode == 3 and not focus.is_empty()
	if contact_view and sim_graphs.bone_focus:
		hide()
		return
	var graph_view := mode == 1 and not focus.is_empty()
	var ref_only: bool = graph_view and sim_graphs.active == "reference_pose"
	if ref_only: mode = 0
	var bones := mode == 2 or mode == 4
	var solid := not shogun and mode in [1,4]
	var particles := not shogun and mode in [3,4]
	var has_tie: bool = tie != null and tie.available and tie.ten != null
	var show_points: bool = graph_view and sim_graphs.active == "base" or (shogun and mode == 3 and not focus.is_empty())
	var show_ranges: bool = graph_view and sim_graphs.active in ["base", "reference_pose"]
	visible = bones or solid or particles or constraint_mode != 0 or show_points or show_ranges
	if not visible: return
	var segments := PackedVector3Array()
	if shogun and (constraint_mode or show_points or show_ranges):
		var frame: Transform3D = actor.rig.global_transform * actor.model.stage_xf.affine_inverse()
		if focus.is_empty():
			_append_constraints(segments, actor.model.cloak_cloth, frame, constraint_mode)
			for chain in actor.model.strap_chains:
				_append_constraints(segments, chain.cloth, frame, constraint_mode)
			if hair_cut:
				for flap in hair_cut.hanging_flaps:
					if flap.has("patch"): _append_constraints(segments, flap.patch.cloth, frame, constraint_mode)
		if actor.chest_cloth and focus in ["","all","chest"]:
			var chest = actor.chest_cloth
			var heat := PackedFloat32Array()
			for t in chest.depths.slice(0,56): heat.append(sim_graphs.heat("chest",t,t) if sim_graphs else t)
			for side in 2:
				if not chest.awake[side]: continue
				var patch = chest.patches[side]
				if show_points: _surface(patch,frame*patch.points,heat,true)
				if show_ranges: _ranges(patch,frame)
				else: _append_constraints(segments,patch,frame,constraint_mode)
		for panel in actor.armor.panels:
			if focus not in ["","all",panel.kind]: continue
			var tuning: Dictionary = actor.armor.group_tuning.get(panel.kind, {})
			if tuning.get("enabled", true):
				if show_points: _surface(panel.cloth, actor.rig.global_transform * panel.points, PackedFloat32Array(), true)
				if show_ranges: _ranges(panel.cloth, frame)
				else: _append_constraints(segments, panel.cloth, frame, constraint_mode)
	if not shogun and (solid or particles or constraint_mode or show_ranges):
		var h = actor.hair
		var head: Transform3D = actor.rig.global_transform * actor.rig.get_bone_global_pose(h.head_bone)
		var hair_points: bool = particles or (show_points and focus in ["hair","fringe","all"])
		for ribbon in h.ten.ribbons:
			var part_id := "fringe" if ribbon.zone == h.Zone.FRONT_BANG else "hair"
			if focus not in ["",part_id,"all"]: continue
			if show_ranges: _ranges(ribbon.cloth, head)
			if constraint_mode: _append_constraints(segments, ribbon.cloth, head, constraint_mode)
			if not solid and not particles: continue
			var points := PackedVector3Array()
			var graph := PackedFloat32Array()
			for id in ribbon.ids:
				points.append(head * h.p_pos[id])
				if solid:
					var t := float(graph.size() / 2) / maxi(1, ribbon.ids.size() / 2 - 1)
					graph.append(sim_graphs.heat(part_id, t, h.p_vtx_stiff[id]) if sim_graphs else h.p_vtx_stiff[id])
			var ribbon_points := hair_points and focus in ["", part_id, "all"]
			_surface(ribbon.cloth, points, graph, ribbon_points)
		if has_tie and focus in ["","all","tie"]:
			if show_ranges and focus in ["tie","all"]: _ranges(tie.ten, tie._frame())
			if constraint_mode: _append_constraints(segments, tie.ten, tie._frame(), constraint_mode)
			if solid or particles:
				var heat := PackedFloat32Array()
				if solid:
					heat = tie.ten.stiffness_graph.duplicate()
					if sim_graphs:
						for i in heat.size(): heat[i] = sim_graphs.heat("tie", 1.0 - heat[i], heat[i])
				_surface(tie.ten, tie._frame() * tie.ten.points, heat, particles or (show_points and focus in ["tie","all"]))
		for k in dynamics.patches.size():
			if focus not in ["","all","chest"]: break
			var patch = dynamics.patches[k]
			if show_ranges and focus in ["chest","all"] and dynamics.mirrored_grid:
				_ranges(patch, Transform3D.IDENTITY)
			if constraint_mode and focus.is_empty():
				var frame: Transform3D = Transform3D.IDENTITY if dynamics.mode == dynamics.Mode.COMBINED else dynamics.frames[k]
				_append_constraints(segments, patch, frame, constraint_mode)
			if not solid and not particles: continue
			var points: PackedVector3Array = patch.points
			if dynamics.mode != dynamics.Mode.COMBINED:
				points = dynamics.frames[k] * points
			var graph := PackedFloat32Array()
			if solid:
				for i in dynamics.surface_weights.size():
					var value: float = 1.0 - dynamics.surface_weights[i]
					if sim_graphs and dynamics.mirrored_grid and sim_graphs.labels.has("chest"):
						value = sim_graphs.heat("chest", dynamics.graph_depth(i), value)
					graph.append(value)
			_surface(patch, points, graph, particles or (show_points and focus in ["chest","all"]))
	if contact_view: range_mesh.visible_instance_count = range_count
	if not range_links.is_empty(): _draw_ranges(ref_only)
	if not segments.is_empty():
		lines.surface_begin(Mesh.PRIMITIVE_LINES, constraint_material)
		lines.surface_set_color(CONSTRAINT_COLORS[constraint_mode])
		for vertex in segments: lines.surface_add_vertex(vertex)
		lines.surface_end()
	if not bones: return
	var rig: Skeleton3D = actor.rig
	var world := rig.global_transform
	if shogun:
		for i in actor.get_cut_strip_count():
			var strip: Dictionary = actor.get_cut_strip(i)
			var count: int = strip.ids.size()
			var cut: Dictionary = actor.cut_strips.get(i, {})
			if cut.get("mode", "") == "full": count = mini(count, int(cut.row) + 1)
			# Waist patches drive two independent columns, not their midpoint.
			for column in (2 if strip.is_waist else 1):
				var previous := Vector3.ZERO
				for j in count:
					var id: int = strip.ids[j]
					var rest: Vector3 = strip.rests[j]
					if strip.is_waist:
						var pair: Dictionary = strip.waist_cols[j]
						id = pair.bl if column == 0 else pair.br
						rest = pair.rl if column == 0 else pair.rr
					var point: Vector3 = world * (rig.get_bone_global_pose(id) * rest)
					if j > 0: _bone(previous, point)
					previous = point
	else:
		var hair = actor.hair
		if focus.is_empty():
			var mapped := {}
			for strand in hair.strands:
				for id in strand.bones: mapped[id] = true
			if dynamics and not dynamics._inputs.is_empty():
				for id in dynamics.tips: mapped[id] = true
			lines.surface_begin(Mesh.PRIMITIVE_LINES, material)
			for i in rig.get_bone_count():
				var parent := rig.get_bone_parent(i)
				if parent < 0 or mapped.has(i): continue
				_line(world * rig.get_bone_global_pose(parent).origin, world * rig.get_bone_global_pose(i).origin, BONE)
			lines.surface_end()
		var head: Transform3D = world * rig.get_bone_global_pose(hair.head_bone)
		for sid in hair.strands.size():
			var st: Dictionary = hair.strands[sid]
			if not focus.is_empty() and not sim_graphs.hair_part(st.zone,hair.Zone.FRONT_BANG,focus): continue
			var rows: int = st.rows
			if hair_cut: rows = hair_cut._limits.get(sid, rows)
			var end_u := float(rows - 1) / maxi(1, st.rows - 1)
			for k in st.bones.size():
				if st.bone_u[k] >= end_u: break
				var start := world * rig.get_bone_global_pose(st.bones[k]).origin
				var tip: Vector3
				if k + 1 < st.bones.size() and st.bone_u[k+1] < end_u:
					tip = world * rig.get_bone_global_pose(st.bones[k+1]).origin
				else:
					# The last mapped joint ends on the live rail, including after a cut.
					tip = head * ((hair.p_pos[st.left_ids[rows-1]] + hair.p_pos[st.right_ids[rows-1]]) * 0.5)
				_bone(start, tip)
		if focus in ["","all","chest"] and dynamics and not dynamics._inputs.is_empty():
			for i in 2:
				var input: Transform3D = dynamics._inputs[i]
				var pivot: Vector3 = input.origin + dynamics.sync_shift[i]
				_bone(pivot, input * (Vector3.BACK * dynamics.lever_length + dynamics.offsets[i]))
	if has_tie and focus in ["","all","tie"]:
		var cloth: Skeleton3D = tie._cloth
		for piece in tie._pieces:
			for i in piece.pos.size()-1:
				var row: int = piece.first+i
				var a: Vector3 = cloth.get_bone_global_pose(2*row) * tie._rest[row]
				var b: Vector3 = cloth.get_bone_global_pose(2*row+1) * tie._rest[row+1]
				_bone(cloth.global_transform*a, cloth.global_transform*b)
	if bone_count: lines.surface_end()

# One triangle surface for all mapped joints. The broad end marks the head.
func _bone(a: Vector3, b: Vector3) -> void:
	var length := a.distance_to(b)
	if length < 0.0001: return
	if bone_count == 0: lines.surface_begin(Mesh.PRIMITIVE_TRIANGLES, bone_material)
	bone_count += 1
	var axis := (b - a) / length
	var radius := minf(length * 0.16, 0.012)
	var u := axis.cross(Vector3.UP if absf(axis.y) < 0.96 else Vector3.RIGHT).normalized() * radius
	var center := a.lerp(b, 0.22)
	var corner := u
	for i in 4:
		var next := axis.cross(corner)
		_face(a, center + corner, center + next)
		_face(b, center + next, center + corner)
		corner = next

func _face(a: Vector3, b: Vector3, c: Vector3) -> void:
	var normal := (c - a).cross(b - a).normalized()
	var light := 0.75 + 0.25 * normal.dot(Vector3(-0.48, 0.80, 0.36))
	lines.surface_set_color(Color(0.30 * light, 0.94 * light, light))
	lines.surface_add_vertex(a)
	lines.surface_add_vertex(b)
	lines.surface_add_vertex(c)

func _ranges(cloth, frame: Transform3D) -> void:
	# Native Distance geometry contains target, particle, and a tick across the
	# sphere boundary. Free particles never enter this stream.
	var geometry: PackedVector3Array = cloth.solver.read_constraint_lines(1)
	for i in range(0,geometry.size(),4):
		var center := geometry[i]
		var radius := center.distance_to((geometry[i+2] + geometry[i+3]) * 0.5)
		range_links.append(frame * center)
		range_links.append(frame * geometry[i+1])
		range_colors.append(Palette.range_color(radius))
		if radius <= 0.000001: continue
		if range_count == range_mesh.instance_count:
			var previous := range_mesh.buffer
			range_mesh.instance_count = maxi(64,range_count * 2)
			if range_count:
				previous.resize(range_mesh.instance_count * 16) # 3x4 transform + RGBA
				range_mesh.buffer = previous
		var sphere := Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * radius),center)
		range_mesh.set_instance_transform(range_count,frame * sphere)
		range_mesh.set_instance_color(range_count,range_colors[-1])
		range_count += 1

func _draw_ranges(ref_only: bool) -> void:
	range_mesh.visible_instance_count = range_count
	lines.surface_begin(Mesh.PRIMITIVE_LINES,constraint_material)
	for i in range_colors.size():
		_line(range_links[2*i],range_links[2*i+1],range_colors[i])
	lines.surface_end()
	if not ref_only: return
	lines.surface_begin(Mesh.PRIMITIVE_POINTS,dots)
	for i in range_colors.size():
		lines.surface_set_color(Color.WHITE)
		lines.surface_add_vertex(range_links[2*i])
		lines.surface_set_color(range_colors[i])
		lines.surface_add_vertex(range_links[2*i+1])
	lines.surface_end()

func _append_constraints(segments: PackedVector3Array, cloth, frame: Transform3D, mode: int) -> void:
	if not cloth or not cloth.solver: return
	var local: PackedVector3Array = cloth.solver.read_constraint_lines(mode)
	segments.append_array(frame * local)

func _surface(cloth, points: PackedVector3Array, graph: PackedFloat32Array, particles: bool) -> void:
	if points.is_empty(): return
	var triangles: PackedInt32Array = cloth.triangles
	if not graph.is_empty() and not triangles.is_empty():
		lines.surface_begin(Mesh.PRIMITIVE_TRIANGLES, fill)
		for i in triangles:
			lines.surface_set_color(Palette._stiff_color(graph[i % graph.size()]))
			lines.surface_add_vertex(points[i])
		lines.surface_end()
	if not particles: return
	var states: PackedByteArray = cloth.solver.read_particle_states()
	if states.size() != points.size(): return
	var mask: PackedFloat32Array = cloth.settings.get("collisionMask",PackedFloat32Array())
	var radii: PackedFloat32Array = cloth.settings.get("collisionRadiiCm",PackedFloat32Array())
	var base_cm: float = cloth.settings.get("particleRadius",preload("res://scripts/ezcloth_profiles/common.gd").DEFAULT_RADIUS_CM)
	if contact_view and range_mesh.instance_count < range_count + points.size():
		var buf := range_mesh.buffer
		range_mesh.instance_count = maxi(128,2*(range_count+points.size()))
		if range_count:
			buf.resize(range_mesh.instance_count*16)
			range_mesh.buffer = buf
	lines.surface_begin(Mesh.PRIMITIVE_POINTS, dots)
	for i in points.size():
		var state := states[i]
		var enabled := not contact_view or mask.is_empty() or mask[i] > 0.0
		if contact_view and enabled and state != 0:
			var radius := (base_cm if radii.is_empty() else radii[i])*0.01
			if radius > 0.0:
				range_mesh.set_instance_transform(range_count,Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*radius),points[i]))
				range_mesh.set_instance_color(range_count,Color.GOLD if state == 2 else Color.AQUA)
				range_count += 1
		lines.surface_set_color(STATES[state] if enabled or state == 0 else Color.GRAY)
		lines.surface_add_vertex(points[i])
	lines.surface_end()
