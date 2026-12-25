@tool
class_name MotionExtensionRegistry
extends RefCounted

# Core Service Provider Interface (SPI) for optional MotionStudio extension addons
# (`motion_studio_nm`, `motion_studio_kawaii`, `motion_studio_ezcloth`, etc.).
#
# Direction of dependency: extensions -> MotionStudio Core only.
# Core never preloads or hardcodes any extension addon path.
# When an extension is disabled or its native library is unavailable on the current
# platform, Core keeps its modifier records in lossless passthrough and logs once.

static var _extensions := {}                 # id -> {api, id, label, priority, ...}
static var _codec_handlers := {}             # type_name -> {normalize, validate, serialize, extract_glb}
static var _skeleton_modifier_factories := {} # type_name -> Callable (returns Node/SkeletonModifier3D)
static var _inspector_panels := {}           # id -> {id, label, priority, factory, refresh}
static var _gizmo_emitters := {}             # id -> {id, priority, emitter, bone_tags, overlay_items}
static var _rig_import_hooks := {}           # id -> Callable(glb_path: String, result: Dictionary)
static var _bone_claims := {}                # skeleton_instance_id -> {bone_name -> owner_id}
static var _warned_once := {}                # key -> true

static func clear_all() -> void:
	_extensions.clear()
	_codec_handlers.clear()
	_skeleton_modifier_factories.clear()
	_inspector_panels.clear()
	_gizmo_emitters.clear()
	_rig_import_hooks.clear()
	_bone_claims.clear()
	_warned_once.clear()

static func warn_once(key: String, msg: String) -> void:
	if _warned_once.has(key):
		return
	_warned_once[key] = true
	push_warning(msg)

static func register_extension(desc: Dictionary) -> bool:
	if int(desc.get("api", 0)) != 1:
		return false
	var ext_id := str(desc.get("id", "")).strip_edges()
	if ext_id == "":
		return false
	_extensions[ext_id] = desc.duplicate()
	return true

static func unregister_extension(ext_id: String) -> void:
	_extensions.erase(ext_id)

static func has_extension(ext_id: String) -> bool:
	return _extensions.has(ext_id)

static func get_extension(ext_id: String) -> Dictionary:
	return _extensions.get(ext_id, {})

static func get_extensions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k in _extensions.keys():
		out.append(_extensions[k])
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa := int(a.get("priority", 100))
		var pb := int(b.get("priority", 100))
		return pa < pb if pa != pb else str(a.get("id", "")) < str(b.get("id", "")))
	return out

## Collects runtime providers registered in scene group "motion_studio_features" (api == 1),
## deduplicated by `id`, sorted by ascending `priority` (NM 10 < Kawaii 20 < ezCloth 30).
static func discover_scene_providers(tree: SceneTree) -> Array[Dictionary]:
	var seen := {}
	var out: Array[Dictionary] = []
	if tree != null:
		for node in tree.get_nodes_in_group("motion_studio_features"):
			if node == null or not node.has_method("describe"):
				continue
			var desc = node.call("describe")
			if not (desc is Dictionary) or int(desc.get("api", 0)) != 1:
				continue
			var ext_id := str(desc.get("id", "")).strip_edges()
			if ext_id == "" or seen.has(ext_id):
				continue
			seen[ext_id] = true
			out.append(desc)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa := int(a.get("priority", 100))
		var pb := int(b.get("priority", 100))
		return pa < pb if pa != pb else str(a.get("id", "")) < str(b.get("id", "")))
	return out

static func register_codec_handler(type_name: String, handler: Dictionary) -> void:
	if type_name.strip_edges() == "":
		return
	_codec_handlers[type_name] = handler.duplicate()

static func unregister_codec_handler(type_name: String) -> void:
	_codec_handlers.erase(type_name)

static func get_codec_handler(type_name: String) -> Dictionary:
	return _codec_handlers.get(type_name, {})

static func has_codec_handler(type_name: String) -> bool:
	return _codec_handlers.has(type_name)

static func register_skeleton_modifier_factory(type_name: String, factory: Callable) -> void:
	if type_name.strip_edges() == "" or not factory.is_valid():
		return
	_skeleton_modifier_factories[type_name] = factory

static func unregister_skeleton_modifier_factory(type_name: String) -> void:
	_skeleton_modifier_factories.erase(type_name)

static func has_skeleton_modifier_factory(type_name: String) -> bool:
	return _skeleton_modifier_factories.has(type_name)

static func create_skeleton_modifier(type_name: String) -> Node:
	if not _skeleton_modifier_factories.has(type_name):
		return null
	var factory: Callable = _skeleton_modifier_factories[type_name]
	if not factory.is_valid():
		return null
	var node = factory.call()
	return node as Node if node is Node else null

static func register_inspector_panel(panel_id: String, label: String, priority: int, factory: Callable, refresh_cb: Callable = Callable()) -> void:
	if panel_id.strip_edges() == "" or not factory.is_valid():
		return
	_inspector_panels[panel_id] = {
		"id": panel_id,
		"label": label,
		"priority": priority,
		"factory": factory,
		"refresh": refresh_cb,
	}

static func unregister_inspector_panel(panel_id: String) -> void:
	_inspector_panels.erase(panel_id)

static func get_inspector_panels() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k in _inspector_panels.keys():
		out.append(_inspector_panels[k])
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa := int(a.get("priority", 100))
		var pb := int(b.get("priority", 100))
		return pa < pb if pa != pb else str(a.get("id", "")) < str(b.get("id", "")))
	return out

static func register_gizmo_emitter(emitter_id: String, priority: int, emitter: Callable, bone_tags: Callable = Callable(), overlay_items: Array = []) -> void:
	if emitter_id.strip_edges() == "" or not emitter.is_valid():
		return
	_gizmo_emitters[emitter_id] = {
		"id": emitter_id,
		"priority": priority,
		"emitter": emitter,
		"bone_tags": bone_tags,
		"overlay_items": overlay_items.duplicate(),
	}

static func unregister_gizmo_emitter(emitter_id: String) -> void:
	_gizmo_emitters.erase(emitter_id)

static func get_gizmo_emitters() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for k in _gizmo_emitters.keys():
		out.append(_gizmo_emitters[k])
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa := int(a.get("priority", 100))
		var pb := int(b.get("priority", 100))
		return pa < pb if pa != pb else str(a.get("id", "")) < str(b.get("id", "")))
	return out

static func register_rig_import_hook(hook_id: String, hook: Callable) -> void:
	if hook_id.strip_edges() == "" or not hook.is_valid():
		return
	_rig_import_hooks[hook_id] = hook

static func unregister_rig_import_hook(hook_id: String) -> void:
	_rig_import_hooks.erase(hook_id)

static func run_rig_import_hooks(glb_path: String, result: Dictionary) -> void:
	var ids := _rig_import_hooks.keys()
	ids.sort()
	for hook_id in ids:
		var hook: Callable = _rig_import_hooks[hook_id]
		if hook.is_valid():
			hook.call(glb_path, result)

## Prevents two distinct solvers from concurrently mutating the same bone chain on one Skeleton3D.
## Disjoint chains on the same skeleton are allowed. Re-claiming by the same owner is idempotent.
static func claim_bone_chain(owner_id: String, skeleton_id: int, bone_names: Array) -> bool:
	if owner_id == "" or skeleton_id == 0:
		return true
	var claims: Dictionary = _bone_claims.get(skeleton_id, {})
	for raw_name in bone_names:
		var bname := str(raw_name)
		if bname == "":
			continue
		if claims.has(bname) and str(claims[bname]) != owner_id:
			warn_once(
				"claim:%d:%s:%s" % [skeleton_id, bname, owner_id],
				"MotionExtensionRegistry: bone '%s' already claimed by '%s'; '%s' denied write." % [bname, str(claims[bname]), owner_id]
			)
			return false
	for raw_name in bone_names:
		var bname := str(raw_name)
		if bname != "":
			claims[bname] = owner_id
	_bone_claims[skeleton_id] = claims
	return true

static func release_skeleton_claims(owner_id: String, skeleton_id: int) -> void:
	if not _bone_claims.has(skeleton_id):
		return
	var claims: Dictionary = _bone_claims[skeleton_id]
	var to_erase: Array = []
	for bname in claims.keys():
		if str(claims[bname]) == owner_id:
			to_erase.append(bname)
	for bname in to_erase:
		claims.erase(bname)
	if claims.is_empty():
		_bone_claims.erase(skeleton_id)
