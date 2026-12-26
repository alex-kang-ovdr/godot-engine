extends MeshInstance3D
## World-space overlay of active solver constraints.
const CONSTRAINT_COLORS := [Color.TRANSPARENT, Color("55dfff"), Color("ffae48"), Color("71ffb5"), Color("e592ff")]
var constraint_material := StandardMaterial3D.new()
var lines := ImmediateMesh.new()

func _ready() -> void:
	mesh = lines
	top_level = true
	global_transform = Transform3D.IDENTITY
	constraint_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	constraint_material.vertex_color_use_as_albedo = true
	constraint_material.no_depth_test = true
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hide()

func refresh(actor, tie, _mode: int, shogun: bool, dynamics, constraint_mode := 0, hair_cut = null) -> void:
	lines.clear_surfaces()
	visible = constraint_mode != 0
	if not visible: return
	var has_tie: bool = tie != null and tie.available and tie.ten != null
	var segments := PackedVector3Array()
	if shogun:
		var frame: Transform3D = actor.rig.global_transform * actor.model.stage_xf.affine_inverse()
		_append_constraints(segments, actor.model.cloak_cloth, frame, constraint_mode)
		for chain in actor.model.strap_chains:
			_append_constraints(segments, chain.cloth, frame, constraint_mode)
		if hair_cut:
			for flap in hair_cut.hanging_flaps:
				if flap.has("patch"): _append_constraints(segments, flap.patch.cloth, frame, constraint_mode)
		for panel in actor.armor.panels:
			var tuning: Dictionary = actor.armor.group_tuning.get(panel.kind, {})
			if tuning.get("enabled", true):
				_append_constraints(segments, panel.cloth, frame, constraint_mode)
	else:
		var h = actor.hair
		var head: Transform3D = actor.rig.global_transform * actor.rig.get_bone_global_pose(h.head_bone)
		for ribbon in h.ten.ribbons:
			_append_constraints(segments, ribbon.cloth, head, constraint_mode)
		if has_tie:
			_append_constraints(segments, tie.ten, tie._frame(), constraint_mode)
		for k in dynamics.patches.size():
			var patch = dynamics.patches[k]
			var frame: Transform3D = Transform3D.IDENTITY if dynamics.mode == dynamics.Mode.COMBINED else dynamics.frames[k]
			_append_constraints(segments, patch, frame, constraint_mode)
	if not segments.is_empty():
		lines.surface_begin(Mesh.PRIMITIVE_LINES, constraint_material)
		lines.surface_set_color(CONSTRAINT_COLORS[constraint_mode])
		for vertex in segments: lines.surface_add_vertex(vertex)
		lines.surface_end()

func _append_constraints(segments: PackedVector3Array, cloth, frame: Transform3D, mode: int) -> void:
	if not cloth or not cloth.solver: return
	var local: PackedVector3Array = cloth.solver.read_constraint_lines(mode)
	segments.append_array(frame * local)
