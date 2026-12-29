@tool
extends RefCounted

const ROOT := "res://.local-assets/"
const Controller = preload("res://addons/motion_studio/runtime/locomotion.gd")
var error := ""
var manifest: Dictionary
var actor
var folder := ""
var bindings := {}
var imported_clips := {}
var asset_hashes := {}
var skeleton_path: NodePath = ^"Model/Skeleton3D"
var assets := preload("res://addons/motion_studio/runtime/native_scene_assets.gd").new()
const Graph = preload("res://addons/motion_studio/runtime/motion_graph.gd")

func slots() -> Array:
	return actor.graph.nodes.keys() if actor else Graph.DEFAULTS

func rig_slots() -> Array:
	return actor.physical.slots

func bone_error(mapping: Dictionary) -> String:
	var rig: Skeleton3D = actor.get_node(skeleton_path)
	var slots_ := rig_slots()
	if not slots_: return "물리 리그의 루트와 골반을 확인하세요."
	var used := {}
	for slot in slots_:
		var name_: String = mapping.get(slot,slot)
		var idx := rig.find_bone(name_)
		if idx<0 or used.has(idx): return "누락 또는 중복된 본 · "+slot
		used[idx] = true
	if not mapping.keys().all(func(k): return k in slots_): return "등록되지 않은 물리 본입니다."
	return ""

func change_layout(next: Dictionary, advanced: bool, has_rig: bool) -> bool:
	var layout: Dictionary = Graph.ADVANCED.duplicate(true) if advanced else Graph.BASIC.duplicate(true)
	if not has_rig: layout.erase("ragdoll")
	for edge in next.edges.values():
		var type: String = edge.when.get_slice(":",0)
		if (type in ["pressed","held","released"] and not layout.has(edge.when.get_slice(":",1))) or (type=="sensor" and not advanced):
			error = "전이에서 참조하는 조건을 먼저 변경하세요 · "+edge.when
			return false
	if not advanced or not actor.uses_physics(): next.erase("settings")
	if next.has("controls"):
		var reserved := []
		for edge in next.edges.values():
			if edge.has("key"): reserved.append(edge.key)
		for id in next.controls:
			if layout.has(id):
				layout[id] = next.controls[id]
				reserved.append_array(layout[id])
		for id in layout:
			if not next.controls.has(id): layout[id] = layout[id].filter(func(k): return k not in reserved)
		next.controls = layout
	return true

func attach_rig(ref: String) -> bool:
	var path := ""
	var digest := ""
	if ref.length() == 64 and ref.is_valid_hex_number(false):
		path = preload("rig_import.gd").DIRECTORY+ref+".json"
		if not FileAccess.file_exists(path) or FileAccess.get_sha256(path)!=ref:
			error = "해당 물리 리그가 없거나 파일이 변경되었습니다."
			return false
		digest = ref
	elif ref.is_valid_filename() and ref.length() <= 100:
		path = "res://Content/Ragdolls/" + ref + ".ragdoll.json"
		if not FileAccess.file_exists(path):
			error = "해당 물리 리그 파일이 없습니다 · " + path
			return false
		digest = FileAccess.get_sha256(path)
	else:
		error = "물리 리그 참조 형식이 올바르지 않습니다."
		return false
	var rig := preload("res://addons/motion_studio/runtime/physics_rig.gd").new()
	error = rig.load_profile(path)
	if error: return false
	var next: Dictionary = actor.graph.duplicate(true)
	if not change_layout(next,true,true): return false
	# 같은 슬롯만 재사용하고 새 슬롯은 본 매핑 창에서 연결한다.
	for slot in next.get("bones",{}).keys():
		if slot not in rig.slots: next.bones.erase(slot)
	if actor.physics_asset: asset_hashes.erase(actor.physics_asset)
	asset_hashes[path] = digest
	actor.physics_asset = path
	actor.physical = rig
	next.revision += 1
	actor.graph = next
	return true

func edit_graph(args: Dictionary) -> bool:
	if args.op in ["controls","bones"]:
		if actor.running:
			error = "테스트를 중지한 뒤 매핑을 적용하세요."
			return false
		if args.op=="bones":
			error = bone_error(args.mapping)
			if error: return false
		else:
			var ids: Array = actor.default_keys().keys()
			var legacy: bool = not actor.uses_physics() and args.settings.is_empty()
			if args["keys"].size()!=ids.size() or not ids.all(func(k): return args["keys"].has(k)) or (not legacy and args.settings.size()!=actor.parameters().size()):
				error = "현재 캐릭터의 동작과 설정 항목을 확인하세요."
				return false
	if args.op=="physics" and args.mode in ["ragdoll","recover"] and not actor.physics_asset:
		error = "이 동작은 물리 리그가 필요합니다."
		return false
	if args.op=="link" and args.when.get_slice(":",0) in ["pressed","held","released"] and not actor.default_keys().has(args.when.get_slice(":",1)):
		error = "현재 캐릭터가 지원하지 않는 입력입니다."
		return false
	if args.op=="physics" and not actor.has_method("motion_sensors"):
		error = "이 컨트롤러는 상태 물리를 지원하지 않습니다."
		return false
	if args.op=="link" and args.when.begins_with("sensor:") and (not actor.has_method("motion_sensors") or args.when.trim_prefix("sensor:") not in actor.motion_sensors()):
		error = "이 컨트롤러에 없는 전이 조건입니다."
		return false
	if args.op in ["set_flag", "set_var"]:
		if actor.set_variable(args.id, args.value): return true
		error = "플레이 중인 그래프의 변수를 선택하세요."
		return false
	if actor.running and args.op in ["variable","erase_flag"]:
		error = "플레이 중에는 변수의 현재 값만 바꿀 수 있습니다."
		return false
	if args.op=="impulse":
		if not actor.running or not actor.modifier or actor.modifier.torso<0:
			error = "상체 본을 설정한 뒤 플레이하세요."
			return false
		actor.modifier.impulse(args.value)
		return true
	if args.op=="rig":
		var rig: Skeleton3D = actor.get_node(skeleton_path)
		if actor.running:
			error = "플레이를 종료한 뒤 본을 변경하세요."
			return false
		var used := []
		for key in ["left","right","torso"]:
			if not args[key]: continue
			var idx := rig.find_bone(args[key])
			if idx<0 or idx in used or (key!="torso" and (rig.get_bone_parent(idx)<0 or rig.get_bone_parent(rig.get_bone_parent(idx))<0)):
				error = "서로 다른 본을 지정하세요. 발목 위에는 무릎과 허벅지 본이 필요합니다."
				return false
			used.append(idx)
		if args.get("look_bone", "") != "" and rig.find_bone(args.look_bone) < 0:
			error = "LookAt 대상 본을 찾을 수 없습니다."
			return false
	var next: Dictionary = actor.graph.duplicate(true)
	error = Graph.edit(next,args)
	if error: return false
	if args.op in ["controls","link"]:
		var layout: Dictionary = next.get("controls",actor.default_keys())
		for edge in next.edges.values():
			if edge.has("key") and layout.values().any(func(pair): return edge.key in pair):
				error = "입력에 이미 연결된 키입니다 · "+edge.key
				return false
	if args.op=="playback" and actor.running:
		error = "편집 모드에서 재생 설정을 변경하세요."
		return false
	if args.op=="playback" and actor.uses_physics() and not (args.has("clip_speed") or args.has("speed_var") or args.has("mirror")):
		if args.speed != -1 or args.launch != 0:
			error = "기본 컨트롤러의 편집 모드에서 재생 설정을 변경하세요."
			return false
	if args.op in ["remove","physics"] and actor.uses_physics()!=actor.uses_physics(next):
		if actor.running:
			error = "테스트를 중지한 뒤 상태 물리를 변경하세요."
			return false
		if not change_layout(next,actor.uses_physics(next),false): return false
	if args.op=="layer" and (args.weight>0 or str(args.get("weight_var",""))!="") and actor.get_node(skeleton_path).find_bone(args.bone)<0:
		error = "마스크를 시작할 본을 선택하세요."
		return false
	if actor.running and (next.nodes.is_empty() or next.nodes.keys().any(func(id): return not bindings.has(id))):
		error = "새 상태를 만들고 클립을 연결하려면 플레이를 중지하세요."
		return false
	var player: AnimationPlayer = actor.get_node("AnimationPlayer")
	if args.op=="playback" and player.has_animation(args.id):
		player.get_animation(args.id).loop_mode = Animation.LOOP_LINEAR if args.loop else Animation.LOOP_NONE
	if args.op=="duplicate" and bindings.has(args.from):
		set_animation(args.id,bindings[args.from],player.get_animation(args.from).duplicate())
	for key in bindings.keys():
		if not next.nodes.has(key):
			bindings.erase(key)
			if not actor.running: player.get_animation_library("").remove_animation(key)
	actor.graph = next
	return true

static func catalog() -> Array:
	var items := []
	if not DirAccess.dir_exists_absolute(ROOT): return items
	for name in DirAccess.get_directories_at(ROOT):
		var path := ROOT.path_join(name)
		if FileAccess.file_exists(path+"/rig.glb"):
			items.append(name)
			continue
		if FileAccess.file_exists(path+"/visual_assets.json"):
			for file in DirAccess.get_files_at(path):
				if file.ends_with(".tracks"):
					items.append(name)
					break
	items.sort()
	return items



static func sections() -> Array:
	var items := []
	# 프로젝트에 설치된 장면만 허용하고 이력에서 경로를 직접 받지 않는다.
	if DirAccess.dir_exists_absolute("res://stages"):
		for pack in DirAccess.get_directories_at("res://stages"):
			for file in DirAccess.get_files_at("res://stages/"+pack):
				if file.ends_with(".scn"): items.append(pack+"/"+file.get_basename())
	items.sort()
	return items

func add_section(world: Node3D, id: String) -> bool:
	if id not in sections():
		error = "설치되지 않은 장면입니다."
		return false
	var path := "res://stages/"+id+".scn"
	var scene := load(path) as PackedScene
	if not scene or not scene.can_instantiate():
		error = "장면 파일을 확인하세요."
		return false
	var part := scene.instantiate()
	if not part is Node3D or world.has_node(NodePath(part.name)):
		error = "3D 장면이 아니거나 이미 같은 이름의 노드가 있습니다."
		part.free()
		return false
	part.scene_file_path = ""
	world.add_child(part)
	asset_hashes[path] = FileAccess.get_sha256(path)
	return true

func add_floor(world: Node3D):
	var floor_body := StaticBody3D.new()
	floor_body.name = "Ground"
	world.add_child(floor_body)
	var block := BoxShape3D.new()
	block.size = Vector3(160,0.2,160)
	var collider := CollisionShape3D.new()
	collider.shape = block
	collider.position.y = -0.1
	floor_body.add_child(collider)
	var mesh := MeshInstance3D.new()
	mesh.mesh = PlaneMesh.new()
	mesh.mesh.size = Vector2(160,160)
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = """shader_type spatial;
	varying vec3 pos;
	void vertex(){ pos=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz; }
	void fragment(){
		vec2 g=abs(fract(pos.xz-0.5)-0.5)/max(fwidth(pos.xz),vec2(0.001));
		float line=1.0-min(min(g.x,g.y),1.0);
		ALBEDO=mix(vec3(.068,.105,.157),vec3(.18,.26,.34),line*0.62);
		ROUGHNESS=0.94;
	}"""
	mesh.material_override = mat
	floor_body.add_child(mesh)

func add_light(world: Node3D):
	var light := DirectionalLight3D.new()
	light.name = "KeyLight"
	light.rotation_degrees = Vector3(-52,32,0)
	light.shadow_enabled = true
	light.light_energy = 1.4
	world.add_child(light)
	var env := WorldEnvironment.new()
	env.name = "Environment"
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color("273d55")
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color("d7eaff")
	env.environment.ambient_light_energy = 0.72
	world.add_child(env)
	var fill := DirectionalLight3D.new()
	fill.name = "FillLight"
	fill.rotation_degrees = Vector3(-25,-135,0)
	fill.light_color = Color("c7dcff")
	fill.light_energy = 0.65
	world.add_child(fill)

func add_actor(world: Node3D, asset: String) -> bool:
	folder = ROOT.path_join(asset)
	if FileAccess.file_exists(folder+"/rig.glb"):
		asset_hashes["rig.glb"] = FileAccess.get_sha256(folder+"/rig.glb")
		return load_glb(world,folder+"/rig.glb")
	var path := folder.path_join("visual_assets.json")
	if not FileAccess.file_exists(path):
		error = "변환 파일이 없습니다."
		return false
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or not data.has("bones") or not data.has("clips"):
		error = "캐릭터 리그 데이터를 읽을 수 없습니다."
		return false
	asset_hashes["visual_assets.json"] = FileAccess.get_sha256(path)
	imported_clips.clear()
	skeleton_path = ^"Model/Skeleton3D"
	manifest = data
	var character := Controller.new()
	character.controlled = true
	character.name = "Character"
	world.add_child(character)
	var capsule := CollisionShape3D.new()
	capsule.shape = CapsuleShape3D.new()
	capsule.shape.height = 1.92
	capsule.shape.radius = 0.32
	capsule.position.y = 0.96
	character.add_child(capsule)
	var model := Node3D.new()
	model.name = "Model"
	model.basis = Basis(Vector3.LEFT,Vector3.BACK,Vector3.UP).inverse()
	character.add_child(model)
	var skeleton := Skeleton3D.new()
	skeleton.name = "Skeleton3D"
	model.add_child(skeleton)
	var names := []
	for bone in data.bones:
		names.append(bone.name)
		var index := skeleton.add_bone(bone.name.validate_node_name())
		skeleton.set_bone_parent(index,int(bone.parent))
		var t: Array = bone.translation
		var q: Array = bone.rotation
		var s: Array = bone.scale
		var basis := Basis(Quaternion(q[0],q[1],q[2],q[3]).normalized())*Basis.from_scale(Vector3(s[0],s[1],s[2]))
		skeleton.set_bone_rest(index,Transform3D(basis,Vector3(t[0],t[1],t[2])))
	skeleton.reset_bone_poses()
	if not assets.load_manifest(path,skeleton,model,character,Basis.IDENTITY,names) or not assets.missing_textures.is_empty():
		error = assets.error if assets.error else "텍스처 누락 · "+str(assets.missing_textures)
		character.free()
		return false
	assets.environment_root.free()
	actor = character
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	actor.add_child(player)
	player.add_animation_library("",AnimationLibrary.new())
	return true

func bind_motion(slot: String,title: String) -> bool:
	if not actor.graph.nodes.has(slot):
		error = "동작 상태가 없습니다."
		return false
	var skeleton: Skeleton3D = actor.get_node(skeleton_path)
	if imported_clips.has(title):
		var imported: Animation = imported_clips[title].duplicate()
		set_animation(slot,title,imported)
		return true
	var clip: Dictionary = manifest.clips[title]
	var frames := int(clip.frames)
	var stride: int = 1+clip.indices.size()*10
	var values := FileAccess.get_file_as_bytes(folder.path_join(title+".tracks")).to_float32_array()
	asset_hashes[title+".tracks"] = FileAccess.get_sha256(folder.path_join(title+".tracks"))
	if values.size()!=frames*stride or frames<2:
		error = title+" 트랙 파일을 다시 변환하세요."
		return false
	var animation := Animation.new()
	animation.length = clip.duration
	for i in clip.indices.size():
		if clip.indices[i]<0 or clip.indices[i]>=skeleton.get_bone_count():
			error = "본 인덱스가 범위를 벗어났습니다."
			return false
		var dest := NodePath("Model/Skeleton3D:"+skeleton.get_bone_name(int(clip.indices[i])))
		var pos := animation.add_track(Animation.TYPE_POSITION_3D)
		var rot := animation.add_track(Animation.TYPE_ROTATION_3D)
		var scale := animation.add_track(Animation.TYPE_SCALE_3D)
		for track in [pos,rot,scale]: animation.track_set_path(track,dest)
		for frame in frames:
			var j: int = frame*stride+1+i*10
			var time := animation.length*frame/(frames-1)
			animation.position_track_insert_key(pos,time,Vector3(values[j],values[j+1],values[j+2]))
			animation.rotation_track_insert_key(rot,time,Quaternion(values[j+3],values[j+4],values[j+5],values[j+6]).normalized())
			animation.scale_track_insert_key(scale,time,Vector3(values[j+7],values[j+8],values[j+9]))
	if slot=="Walk" and clip.speed>0: actor.walk_speed = clip.speed
	if slot=="Run" and clip.speed>0: actor.run_speed = clip.speed
	set_animation(slot,title,animation)
	return true

static func _shift_animation_phase(anim: Animation, phase_offset: float) -> Animation:
	var length := anim.length
	if length <= 0.001:
		return anim
	var shift := fposmod(phase_offset, 1.0) * length
	var out := Animation.new()
	out.length = length
	out.loop_mode = anim.loop_mode
	out.step = anim.step
	for ti in anim.get_track_count():
		var tt := anim.track_get_type(ti)
		var nt := out.add_track(tt)
		out.track_set_path(nt, anim.track_get_path(ti))
		out.track_set_interpolation_type(nt, anim.track_get_interpolation_type(ti))
		out.track_set_enabled(nt, anim.track_is_enabled(ti))
		var kc := anim.track_get_key_count(ti)
		if kc == 0:
			continue
		if tt == Animation.TYPE_POSITION_3D or tt == Animation.TYPE_ROTATION_3D or tt == Animation.TYPE_SCALE_3D:
			var n_samples := maxi(2, kc)
			var first_val = null
			for k in n_samples:
				var t_new := length * float(k) / float(n_samples - 1)
				var t_src := fposmod(t_new + shift, length)
				if k == n_samples - 1 and first_val != null:
					if tt == Animation.TYPE_POSITION_3D:
						out.position_track_insert_key(nt, t_new, first_val)
					elif tt == Animation.TYPE_ROTATION_3D:
						out.rotation_track_insert_key(nt, t_new, first_val)
					else:
						out.scale_track_insert_key(nt, t_new, first_val)
					continue
				if tt == Animation.TYPE_POSITION_3D:
					var vp := anim.position_track_interpolate(ti, t_src)
					if k == 0: first_val = vp
					out.position_track_insert_key(nt, t_new, vp)
				elif tt == Animation.TYPE_ROTATION_3D:
					var vq := anim.rotation_track_interpolate(ti, t_src).normalized()
					if k == 0: first_val = vq
					out.rotation_track_insert_key(nt, t_new, vq)
				else:
					var vs := anim.scale_track_interpolate(ti, t_src)
					if k == 0: first_val = vs
					out.scale_track_insert_key(nt, t_new, vs)
		else:
			for k in kc:
				out.track_insert_key(nt, anim.track_get_key_time(ti, k), anim.track_get_key_value(ti, k), anim.track_get_key_transition(ti, k))
	return out

func set_animation(slot: String,title: String,animation: Animation):
	var cloned: Animation = animation.duplicate(true)
	var pb: Dictionary = actor.graph.nodes[slot].get("playback",{})
	var loop: bool = pb.get("loop",slot!="Jump")
	cloned.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	var phase_off := float(pb.get("phase_offset", 0.0))
	if phase_off > 0.0001 and phase_off < 0.9999 and cloned.length > 0.001:
		cloned = _shift_animation_phase(cloned, phase_off)
	var player: AnimationPlayer = actor.get_node("AnimationPlayer")
	var library := player.get_animation_library("")
	player.stop()
	if library.has_animation(slot): library.remove_animation(slot)
	library.add_animation(slot,cloned)
	bindings[slot] = title
	player.play(slot)
	player.seek(0,true)
	player.pause()

# GLB 파일 내부 데이터만 읽는다. 외부 파일 경로와 스크립트는 가져오지 않는다.
func load_glb(world: Node3D,path: String) -> bool:
	var file := FileAccess.open(path,FileAccess.READ)
	if not file or file.get_length()>268435456 or file.get_32()!=0x46546c67 or file.get_32()!=2 or file.get_32()!=file.get_length():
		error = "256 MiB 이하의 GLB 2.0 파일이 필요합니다."
		return false
	var length := file.get_32()
	if file.get_32()!=0x4e4f534a or length>file.get_length()-20: return false
	var json = JSON.parse_string(file.get_buffer(length).get_string_from_utf8())
	if not json is Dictionary: return false
	for group in ["buffers","images"]:
		if not json.get(group,[]) is Array: return false
		for entry in json.get(group,[]):
			if not entry is Dictionary or entry.has("uri"):
				error = "외부 리소스를 포함하지 않는 GLB로 내보내세요."
				return false
	var doc := GLTFDocument.new()
	var data := GLTFState.new()
	file.seek(0)
	if doc.append_from_buffer(file.get_buffer(file.get_length()),"",data)!=OK:
		error = "GLB 구조를 확인하세요."
		return false
	var model := doc.generate_scene(data)
	if not model: return false
	var rigs := model.find_children("*","Skeleton3D",true,false)
	var players := model.find_children("*","AnimationPlayer",true,false)
	if rigs.size()!=1 or players.size()!=1 or not rigs[0].get_bone_count() or players[0].get_animation_list().is_empty():
		error = "스켈레톤 1개와 애니메이션 플레이어 1개가 필요합니다."
		model.free()
		return false
	var character := Controller.new()
	var profile := "res://characters/"+folder.get_file()+"/physics.json"
	if folder and FileAccess.file_exists(profile):
		error = character.physical.load_profile(profile)
		if error:
			character.free()
			model.free()
			return false
		character.physics_asset = profile
		asset_hashes[profile] = FileAccess.get_sha256(profile)
	character.name = "Character"
	character.controlled = true
	character.pelvis_compensation = 0
	world.add_child(character)
	model.name = "Model"
	character.add_child(model)
	skeleton_path = character.get_path_to(rigs[0])
	var src: AnimationPlayer = players[0]
	var root := src.get_node(src.root_node)
	var clips := {}
	for key in src.get_animation_list():
		if key=="RESET": continue
		var animation: Animation = src.get_animation(key).duplicate()
		var seen := {}
		for i in animation.get_track_count():
			var track := animation.track_get_path(i)
			var node := root.get_node_or_null(NodePath(track.get_concatenated_names()))
			var ident := str(track)+"/"+str(animation.track_get_type(i))
			if not node or seen.has(ident) or animation.track_get_type(i)==Animation.TYPE_METHOD:
				error = "누락 또는 중복 트랙 · "+ident
				character.free()
				return false
			seen[ident] = true
			var suffix := ":"+str(track.get_concatenated_subnames()) if track.get_subname_count() else ""
			animation.track_set_path(i,NodePath(str(character.get_path_to(node))+suffix))
		clips[str(key)] = animation
	src.free()
	if clips.is_empty():
		error = "사용 가능한 클립이 없습니다."
		character.free()
		return false
	var capsule := CollisionShape3D.new()
	capsule.shape = CapsuleShape3D.new()
	capsule.shape.height = 1.92
	capsule.shape.radius = 0.32
	capsule.position.y = 0.96
	character.add_child(capsule)
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	character.add_child(player)
	player.add_animation_library("",AnimationLibrary.new())
	actor = character
	imported_clips = clips
	if "clip_pool" in actor:
		actor.clip_pool = clips
	manifest = {"clips":{}}
	for key in clips: manifest.clips[key] = {}
	return true

func swap_character_rig(world: Node3D, asset_name: String) -> bool:
	if not is_instance_valid(world) or not is_instance_valid(actor):
		return add_actor(world, asset_name)
	var saved_graph: Dictionary = actor.graph.duplicate(true)
	var saved_bindings: Dictionary = bindings.duplicate(true)
	var saved_xf: Transform3D = actor.transform
	var was_running: bool = actor.running
	if was_running:
		actor.stop()
	var old_actor: Node = actor
	world.remove_child(old_actor)
	old_actor.free()
	actor = null
	bindings.clear()
	imported_clips.clear()
	skeleton_path = ^"Model/Skeleton3D"
	if not add_actor(world, asset_name):
		return false
	actor.graph = saved_graph
	actor.transform = saved_xf
	var available: Array = imported_clips.keys() if not imported_clips.is_empty() else manifest.get("clips", {}).keys()
	var active_set_name: String = str(saved_graph.get("active_anim_set", ""))
	var set_map: Dictionary = saved_graph.get("animation_sets", {}).get(active_set_name, {})
	if set_map.is_empty() and saved_graph.get("animation_sets", {}).has(asset_name):
		set_map = saved_graph.animation_sets[asset_name]
		saved_graph.active_anim_set = asset_name
	for slot in saved_graph.get("nodes", {}):
		var chosen := ""
		if set_map.has(slot) and str(set_map[slot]) in available:
			chosen = str(set_map[slot])
		elif saved_bindings.has(slot) and str(saved_bindings[slot]) in available:
			chosen = str(saved_bindings[slot])
		elif str(slot) in available:
			chosen = str(slot)
		else:
			var sl_low := str(slot).to_lower()
			for av in available:
				if sl_low in str(av).to_lower() or str(av).to_lower() in sl_low:
					chosen = str(av)
					break
		if chosen == "" and not available.is_empty():
			chosen = str(available[0])
		if chosen != "":
			bind_motion(str(slot), chosen)
	if was_running:
		actor.start()
	else:
		var start_slot: String = str(saved_graph.get("start", ""))
		var player: AnimationPlayer = actor.get_node_or_null("AnimationPlayer")
		if player and start_slot != "" and player.has_animation(start_slot):
			player.play(start_slot)
			player.seek(0.0, true)
			player.pause()
	return true

func add_camera(world: Node3D):
	var camera := Camera3D.new()
	camera.name = "FollowCamera"
	camera.fov = 45
	camera.near = 0.05
	world.add_child(camera)
	camera.look_at_from_position(Vector3(0,1.9,4.25), Vector3(0,1.16,0))
	camera.current = true

func pack(world: Node3D) -> PackedScene:
	for node in world.find_children("*","",true,false):
		if not node is AnimationTree and not node is SkeletonModifier3D: node.owner = world
	var scene := PackedScene.new()
	if scene.pack(world)!=OK:
		error = "맵을 장면으로 변환할 수 없습니다."
		return null
	return scene

# Loads Cooked Godot binary resources (.character.res / .st.res / .ragdoll.res / model.scn / *.anim.res)
# Zero GLTFDocument parsing and zero JSON parsing at runtime.
func load_cooked_character(world: Node3D, char_res_path: String) -> bool:
	var ch_res = ResourceLoader.load(char_res_path)
	if ch_res == null or not ("character_id" in ch_res):
		error = "Cooked character resource load failed: " + char_res_path
		return false
	var st_res = ResourceLoader.load(str(ch_res.st_data_path))
	if st_res == null or not ("graph_payload" in st_res):
		error = "Cooked ST resource load failed: " + str(ch_res.st_data_path)
		return false
	var model_ps := ResourceLoader.load(str(ch_res.model_scene_path)) as PackedScene
	if model_ps == null:
		error = "Cooked model scene load failed: " + str(ch_res.model_scene_path)
		return false
	var model := model_ps.instantiate()
	var skels := model.find_children("*", "Skeleton3D", true, false)
	if skels.is_empty():
		model.free()
		error = "Cooked model scene missing Skeleton3D"
		return false

	var character := Controller.new()
	if str(ch_res.ragdoll_data_path) != "":
		var rag_res = ResourceLoader.load(str(ch_res.ragdoll_data_path))
		if rag_res == null or not ("profile_v1" in rag_res):
			character.free()
			model.free()
			error = "Cooked ragdoll resource load failed"
			return false
		error = character.physical.load_profile_dict(rag_res.profile_v1)
		if error != "":
			character.free()
			model.free()
			return false
		character.physics_asset = str(ch_res.ragdoll_data_path)
	character.name = "Character"
	character.controlled = true
	character.pelvis_compensation = 0.0
	world.add_child(character)
	model.name = "Model"
	character.add_child(model)
	skeleton_path = character.get_path_to(skels[0])

	var capsule := CollisionShape3D.new()
	capsule.shape = CapsuleShape3D.new()
	capsule.shape.height = 1.92
	capsule.shape.radius = 0.32
	capsule.position.y = 0.96
	character.add_child(capsule)
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	character.add_child(player)
	player.add_animation_library("", AnimationLibrary.new())

	actor = character
	folder = ROOT.path_join(str(ch_res.asset_name))
	bindings.clear()
	imported_clips.clear()
	manifest = {"clips": {}}
	for bname in ch_res.clip_bundle_paths:
		var lib_res := ResourceLoader.load(str(ch_res.clip_bundle_paths[bname])) as AnimationLibrary
		if lib_res == null:
			continue
		for cname in lib_res.get_animation_list():
			var cstr := str(cname)
			imported_clips[cstr] = lib_res.get_animation(cname)
			manifest.clips[cstr] = {}
	if "clip_pool" in actor:
		actor.clip_pool = imported_clips
	actor.graph = st_res.graph_payload.duplicate(true)
	for slot in ch_res.clip_bindings:
		var clip_name := str(ch_res.clip_bindings[slot])
		if actor.graph.nodes.has(str(slot)) and imported_clips.has(clip_name):
			bind_motion(str(slot), clip_name)
	if float(ch_res.run_speed_override) > 0.0:
		actor.run_speed = float(ch_res.run_speed_override)
	return true

# Loads Authoring MotionFlow v6 text SSOT (*.character.json + *.st.json + *.layout.json + *.ragdoll.json).
func load_v6_character(world: Node3D, char_json_path: String) -> Dictionary:
	const Codec = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
	var cb := FileAccess.get_file_as_bytes(ProjectSettings.globalize_path(char_json_path))
	var cr := Codec.validate_raw_bytes(cb)
	if not cr.ok:
		error = str(cr.error)
		return {"ok": false, "error": error}
	var char_doc: Dictionary = cr.data
	var base_content := char_json_path.get_base_dir().get_base_dir()
	var st_file := base_content.path_join("StateMachines/%s.st.json" % char_json_path.get_file().trim_suffix(".character.json"))
	var lay_file := base_content.path_join("Layouts/%s.layout.json" % char_json_path.get_file().trim_suffix(".character.json"))
	var sr := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path(st_file)))
	if not sr.ok:
		error = str(sr.error)
		return {"ok": false, "error": error}
	var st_doc: Dictionary = sr.data
	var lay_doc := {}
	if FileAccess.file_exists(ProjectSettings.globalize_path(lay_file)):
		var lr := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path(lay_file)))
		if lr.ok:
			lay_doc = lr.data
	var asset_name := str(char_doc.get("asset", ""))
	if not add_actor(world, asset_name):
		return {"ok": false, "error": error}
	if char_doc.get("ragdoll", null) != null and str(char_doc.ragdoll) != "":
		var rfile := base_content.path_join("Ragdolls/%s.ragdoll.json" % asset_name)
		if FileAccess.file_exists(ProjectSettings.globalize_path(rfile)):
			var rr := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path(rfile)))
			if rr.ok:
				var perr: String = actor.physical.load_profile_dict(rr.data)
				if perr == "":
					actor.physics_asset = rfile
	actor.graph = Codec.v6_st_and_layout_to_graph(st_doc, lay_doc, char_doc)
	var cbinds: Dictionary = char_doc.get("bindings", {})
	for slot in cbinds:
		if actor.graph.nodes.has(str(slot)):
			bind_motion(str(slot), str(cbinds[slot]))
	if float(char_doc.get("runSpeed", -1.0)) > 0.0:
		actor.run_speed = float(char_doc.runSpeed)
	# Optional typed modifier stack (UE graph.modifiers.json v6): Content/Modifiers/<stem>.modifiers.json
	var mod_file := base_content.path_join("Modifiers/%s.modifiers.json" % char_json_path.get_file().trim_suffix(".character.json"))
	var mod_result := {}
	if FileAccess.file_exists(ProjectSettings.globalize_path(mod_file)) and actor.has_method("load_modifier_document"):
		var mr := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path(mod_file)))
		mod_result = actor.load_modifier_document(mr.data) if mr.ok else {"ok": false, "error": str(mr.error)}
		if not bool(mod_result.get("ok", false)):
			push_warning("%s: %s" % [mod_file, str(mod_result.get("error", ""))])
	return {
		"modifiers_path": mod_file if not mod_result.is_empty() else "",
		"modifiers_error": "" if bool(mod_result.get("ok", true)) else str(mod_result.get("error", "")),
		"ok": true,
		"char_path": char_json_path,
		"st_path": st_file,
		"layout_path": lay_file,
		"char_doc": char_doc,
		"st_doc": st_doc,
		"layout_doc": lay_doc,
		"st_sha256": Codec.compute_sha256_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path(st_file))),
	}
