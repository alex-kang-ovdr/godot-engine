@tool
extends RefCounted

const EXTENSION := "res://addons/motion_studio/native/motion_rig.gdextension"
const PROFILE = preload("res://addons/motion_studio/runtime/physics_profile.gd")
const KAWAII_CODEC = preload("res://addons/motion_studio/runtime/kawaii_modifiers_codec.gd")
const DIRECTORY := "res://characters/ImportedRigs/"
const INPUTS := ["PhysicsProfile.json","ProfileRig.csv","ProfileDynamics.csv","ProfilePose.csv"]

static func read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path): return {"error":"파일을 찾을 수 없습니다 · "+path.get_file()}
	var file := FileAccess.open(path,FileAccess.READ)
	if not file or file.get_length()>16777216: return {"error":"16 MiB 이하 파일이 필요합니다 · "+path.get_file()}
	return {"text":file.get_as_text()}

static func convert(path: String) -> Dictionary:
	var input := read(path)
	if input.has("error"): return input
	var parser := JSON.new()
	if parser.parse(input.text)!=OK or not parser.data is Dictionary:
		return {"error":"JSON 형식을 확인하세요."}
	var data: Dictionary = parser.data
	var encoded: String = input.text
	if data.has("constraints") and data.has("bodies"):
		if not ClassDB.class_exists("MotionRigImporter"):
			if OS.get_name()!="Windows" or GDExtensionManager.load_extension(EXTENSION)!=GDExtensionManager.LOAD_STATUS_OK:
				return {"error":"UE 변환에는 MotionStudio Windows x64 확장이 필요합니다."}
		var parts := [input.text]
		for name_ in INPUTS.slice(1):
			var part := read(path.get_base_dir().path_join(name_))
			if part.has("error"): return part
			parts.append(part.text)
		var result: String = ClassDB.class_call_static("MotionRigImporter","convert_ue",parts[0],parts[1],parts[2],parts[3])
		if parser.parse(result)!=OK or not parser.data is Dictionary: return {"error":"리그 변환 실패"}
		data = parser.data
		encoded = result
		if data.has("error"): return data
	var error := PROFILE.validate(data)
	if error: return {"error":error}
	return {"profile":data,"json":encoded}

static func store_rig(encoded: String) -> Dictionary:
	var digest := encoded.sha256_text()
	var path := DIRECTORY+digest+".json"
	if not FileAccess.file_exists(path):
		if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIRECTORY))!=OK:
			return {"error":"리그 저장 폴더를 만들 수 없습니다."}
		var file := FileAccess.open(path,FileAccess.WRITE)
		if not file: return {"error":"리그를 저장할 수 없습니다."}
		file.store_string(encoded)
		file.close()
	if FileAccess.get_sha256(path)!=digest: return {"error":"저장된 리그가 원본과 다릅니다."}
	return {"sha256":digest}

static func load_glb_prop_scene(glb_path: String) -> Node:
	if not FileAccess.file_exists(glb_path):
		return null
	var f := FileAccess.open(glb_path, FileAccess.READ)
	if not f:
		return null
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if doc.append_from_buffer(f.get_buffer(f.get_length()), "", st) != OK:
		return null
	return doc.generate_scene(st)

static func load_skinned_glb(glb_path: String) -> Dictionary:
	if not FileAccess.file_exists(glb_path):
		return {"ok": false, "error": "GLB not found: " + glb_path}
	var f := FileAccess.open(glb_path, FileAccess.READ)
	if not f:
		return {"ok": false, "error": "Cannot open GLB: " + glb_path}
	var buf := f.get_buffer(f.get_length())
	f.close()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_buffer(buf, glb_path.get_base_dir(), state)
	if err != OK:
		return {"ok": false, "error": "GLTFDocument append_from_buffer failed (%d)" % err}
	var scene := doc.generate_scene(state)
	if not is_instance_valid(scene):
		return {"ok": false, "error": "GLTFDocument generate_scene returned null"}
	var skels := scene.find_children("*", "Skeleton3D", true, false)
	var skel: Skeleton3D = skels[0] as Skeleton3D if not skels.is_empty() else null
	var meshes := scene.find_children("*", "MeshInstance3D", true, false)
	var glb_chains: Dictionary = KAWAII_CODEC.extract_glb_kawaii_chains(glb_path)
	return {
		"ok": true,
		"scene": scene,
		"skeleton": skel,
		"meshes": meshes,
		"modifiers": glb_chains.get("modifiers", []),
		"extras": glb_chains.get("extras", {}),
		"error": "",
	}
