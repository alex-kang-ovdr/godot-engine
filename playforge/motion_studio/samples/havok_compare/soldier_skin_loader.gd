@tool
extends RefCounted
## Standalone 114-bone Soldier GLB skin loader & material binder for PlayForge Motion Studio
## (zero dependency on animation_studio; loads res://samples/havok_compare/soldier_skin.glb).

const SOLDIER_SKIN_GLB := "res://samples/havok_compare/soldier_skin.glb"

static var _cached_templates: Array = []
static var _cached_stats: Dictionary = {}


static func clear_caches() -> void:
	_cached_templates.clear()
	_cached_stats.clear()


static func _ensure_templates() -> Dictionary:
	if not _cached_templates.is_empty():
		return {"ok": true, "templates": _cached_templates, "stats": _cached_stats}
	if not FileAccess.file_exists(SOLDIER_SKIN_GLB):
		return {"ok": false, "error": "Missing Soldier GLB: " + SOLDIER_SKIN_GLB}

	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var abs_path: String = ProjectSettings.globalize_path(SOLDIER_SKIN_GLB)
	var err: int = doc.append_from_file(abs_path, state)
	if err != OK:
		return {"ok": false, "error": "GLTF parse failed: " + str(err)}
	var root: Node = doc.generate_scene(state)
	if root == null:
		return {"ok": false, "error": "GLTF generate_scene returned null"}

	var src_skel: Skeleton3D = null
	var stack: Array = [root]
	var mesh_nodes: Array[MeshInstance3D] = []
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Skeleton3D and src_skel == null:
			src_skel = n as Skeleton3D
		elif n is MeshInstance3D:
			mesh_nodes.append(n as MeshInstance3D)
		for ch in n.get_children():
			stack.push_back(ch)

	var total_verts: int = 0
	var templates: Array = []
	for mi in mesh_nodes:
		if mi.mesh == null:
			continue
		var vc: int = 0
		for si in mi.mesh.get_surface_count():
			var arr: Array = mi.mesh.surface_get_arrays(si)
			if arr.size() > Mesh.ARRAY_VERTEX and arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
				vc += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		total_verts += vc
		var bind_names := PackedStringArray()
		if mi.skin != null:
			for bi in mi.skin.get_bind_count():
				var bn: String = str(mi.skin.get_bind_name(bi))
				if bn.is_empty() and src_skel != null:
					var bidx: int = mi.skin.get_bind_bone(bi)
					if bidx >= 0 and bidx < src_skel.get_bone_count():
						bn = str(src_skel.get_bone_name(bidx))
				bind_names.append(bn)
		templates.append({
			"name": str(mi.name),
			"mesh": mi.mesh.duplicate(true),
			"skin": mi.skin.duplicate(true) if mi.skin != null else null,
			"bind_names": bind_names,
			"verts": vc,
		})

	root.free()
	_cached_templates = templates
	_cached_stats = {
		"mesh_count": templates.size(),
		"total_verts": total_verts,
		"source_bones": src_skel.get_bone_count() if is_instance_valid(src_skel) else 114,
	}
	return {"ok": true, "templates": _cached_templates, "stats": _cached_stats}


static func attach_to_skeleton(target_skel: Skeleton3D, tint: Color = Color.WHITE) -> Dictionary:
	if not is_instance_valid(target_skel):
		return {"ok": false, "error": "Invalid target Skeleton3D"}
	var loaded: Dictionary = _ensure_templates()
	if not loaded.get("ok", false):
		return loaded
	var spawned: Array[MeshInstance3D] = []
	var templates: Array = loaded["templates"]
	for tpl_raw in templates:
		var tpl: Dictionary = tpl_raw
		var mi := MeshInstance3D.new()
		mi.name = str(tpl["name"])
		mi.mesh = tpl["mesh"]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if tpl["skin"] != null:
			var new_skin: Skin = (tpl["skin"] as Skin).duplicate(true)
			var bnames: PackedStringArray = tpl["bind_names"]
			for bi in mini(new_skin.get_bind_count(), bnames.size()):
				var bidx: int = target_skel.find_bone(bnames[bi])
				if bidx >= 0:
					new_skin.set_bind_bone(bi, bidx)
					new_skin.set_bind_name(bi, StringName(bnames[bi]))
			mi.skin = new_skin
		if tint != Color.WHITE:
			for si in mi.mesh.get_surface_count():
				var orig_mat: Material = mi.mesh.surface_get_material(si)
				if orig_mat is StandardMaterial3D:
					var dup_mat: StandardMaterial3D = (orig_mat as StandardMaterial3D).duplicate()
					dup_mat.albedo_color = dup_mat.albedo_color * tint
					mi.set_surface_override_material(si, dup_mat)
		target_skel.add_child(mi)
		mi.skeleton = NodePath("..")
		spawned.append(mi)
	var st: Dictionary = loaded["stats"]
	return {
		"ok": true,
		"nodes": spawned,
		"mesh_count": int(st.get("mesh_count", spawned.size())),
		"total_verts": int(st.get("total_verts", 0)),
	}
