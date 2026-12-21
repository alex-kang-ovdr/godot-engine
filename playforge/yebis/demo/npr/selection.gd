extends RefCounted

const PROFILES := "res://demo/npr/private/selection/profiles.json"
const TARGET := preload("res://addons/playforge_npr/shaders/selection_target.gdshader")
const BLOCKER := preload("res://addons/playforge_npr/shaders/selection_blocker.gdshader")
const COMPOSITE := preload("res://addons/playforge_npr/shaders/selection.gdshader")
const LOCAL_HATCH := preload("res://addons/playforge_npr/shaders/local_hatch.gdshader")
const MASK_LAYER := 1 << 19
var profiles := {}
var viewport: SubViewport
var camera: Camera3D
var composite: ShaderMaterial
var divider := 2
var alternate := false
var debug := false
var enabled := true
var direct := false
var wall: Node3D

func available() -> bool:
	if not OS.has_feature("editor") or OS.get_environment("NPR_DISABLE_LOCAL") == "1" or not FileAccess.file_exists(PROFILES):
		return false
	var data = JSON.parse_string(FileAccess.get_file_as_string(PROFILES))
	if data is not Dictionary:
		return false
	profiles = data
	return profiles.has_all(["M_CustomDepthHighlighter","M_CustomDepthHighlighterClip","PPM_TS_Crosshatch_CustomDepth","PPM_TS_Crosshatch_Larger"])

func _color(values: Array) -> Color:
	return Color(values[0],values[1],values[2]).linear_to_srgb()

func _settings(mat: ShaderMaterial, hatch: bool) -> void:
	if hatch:
		var params: Dictionary = profiles["PPM_TS_Crosshatch_CustomDepth"].duplicate()
		if alternate:
			params.merge(profiles["PPM_TS_Crosshatch_Larger"],true)
		mat.set_shader_parameter("pitch",params.HatchSize)
		mat.set_shader_parameter("cuts",Vector4(params.Threshold1,params.Threshold2,params.Threshold3,params.Threshold4))
		mat.set_shader_parameter("last_cut",params.Threshold5)
		mat.set_shader_parameter("paper",_color(params.BackgroundColor))
		mat.set_shader_parameter("ink",_color(params.HatchColor))
		mat.set_shader_parameter("paper_alpha",params.BackgroundOpacity)
	else:
		var params: Dictionary = profiles["M_CustomDepthHighlighter" if alternate else "M_CustomDepthHighlighterClip"]
		mat.set_shader_parameter("fill",_color(params.Color))
		mat.set_shader_parameter("edge_color",_color(params.OutlineColor))
		mat.set_shader_parameter("fill_alpha",params.Opacity)
		mat.set_shader_parameter("edge_alpha",params.OutlineOpacity)
		mat.set_shader_parameter("radius",params.Size * 3.0)

func _proxy(source: MeshInstance3D, mat: ShaderMaterial, in_mask: bool) -> void:
	var copy := MeshInstance3D.new()
	copy.mesh = source.mesh
	copy.skin = source.skin
	copy.layers = MASK_LAYER if in_mask else 1
	copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if mat.shader == BLOCKER:
		copy.material_override = mat
	else:
		for surface in source.mesh.get_surface_count():
			var original := source.get_active_material(surface) as ShaderMaterial
			var proxy := mat.duplicate() as ShaderMaterial
			if original:
				proxy.set_shader_parameter("base_map",original.get_shader_parameter("albedo_tex"))
				proxy.set_shader_parameter("base_color",original.get_shader_parameter("tint"))
			copy.set_surface_override_material(surface,proxy)
	source.add_child(copy)
	var rig := source.get_node_or_null(source.skeleton) as Skeleton3D
	if rig:
		copy.skeleton = copy.get_path_to(rig)

func _brick(lab, pos: Vector3, size: Vector3, color: String) -> void:
	var brick := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	brick.mesh = box
	brick.position = pos
	brick.material_override = lab._material(1,Color(color),0.83,0.0)
	wall.add_child(brick)

func spawn(lab, hatch: bool) -> void:
	lab._model("local/Knight",2.82,Vector3(-1.17,0,0),-16,1)
	var knight: Node3D = lab.subject.get_child(0)
	lab._model("local/Mage",2.8,Vector3(1.19,0,0),-17,1)
	wall = Node3D.new()
	lab.subject.add_child(wall)
	wall.position = Vector3(-1.18,0,1.17)
	for row in (1 if hatch else 3):
		for column in 3:
			_brick(lab,Vector3((column-1)*0.9+0.11*(row%2),row*0.48+0.237,0),Vector3(0.89,0.466,0.48),["526283","48577a","637397"][(row+column)%3])
	_brick(lab,Vector3(0,0.48*(1 if hatch else 3)+0.07,0),Vector3(2.99,0.14,0.62),"8595ad")
	viewport = null
	camera = null
	composite = null
	if lab.baseline or not enabled:
		return
	var target := ShaderMaterial.new()
	var local_only := hatch and direct
	target.shader = LOCAL_HATCH if local_only else TARGET
	if local_only:
		_settings(target,true)
	for mesh in knight.find_children("*","MeshInstance3D",true,false):
		if mesh.mesh and mesh.is_visible_in_tree():
			_proxy(mesh,target,not local_only)
	if local_only:
		return
	var blocker := ShaderMaterial.new()
	blocker.shader = BLOCKER
	for mesh in wall.get_children():
		_proxy(mesh,blocker,true)
	lab.camera.cull_mask &= ~MASK_LAYER
	viewport = SubViewport.new()
	viewport.name = "SelectionMask"
	viewport.world_3d = lab.get_world_3d()
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.disable_3d = false
	viewport.gui_disable_input = true
	lab.subject.add_child(viewport)
	camera = Camera3D.new()
	camera.cull_mask = MASK_LAYER
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color.BLACK
	viewport.add_child(camera)
	camera.current = true
	var layer := CanvasLayer.new()
	layer.layer = 1
	lab.subject.add_child(layer)
	var rect := ColorRect.new()
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(rect)
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	composite = ShaderMaterial.new()
	composite.shader = COMPOSITE
	composite.set_shader_parameter("selection",viewport.get_texture())
	composite.set_shader_parameter("hatch",hatch)
	composite.set_shader_parameter("show_mask",debug)
	_settings(composite,hatch)
	rect.material = composite

func sync(lab) -> void:
	if not is_instance_valid(viewport):
		return
	var size := Vector2i(lab.get_viewport().get_visible_rect().size) / divider
	if viewport.size != size:
		viewport.size = size
	camera.global_transform = lab.camera.global_transform
	camera.size = lab.camera.size
	camera.h_offset = lab.camera.h_offset
