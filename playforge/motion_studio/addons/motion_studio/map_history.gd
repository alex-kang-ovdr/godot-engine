@tool
extends RefCounted

const DIR := "res://Maps/History/"
const WEB_DIR := "user://Maps/History/"
const KEYS = preload("res://addons/motion_studio/runtime/motion_graph.gd").KEYS
const TITLES := {
	"rig":"물리 리그 가져오기",
	"section":"장면 추가",
	"graph":"그래프 편집","event":"전이 이벤트",
	"floor":"바닥 추가","lighting":"조명 추가","character":"캐릭터 배치","bind":"모션 연결",
	"camera":"카메라 추가","speed":"속도 적용","save":"맵 저장","play":"플레이",
	"input":"키 입력","orbit":"시점 회전","zoom":"거리 조절","stop":"편집 복귀"}
const LIMIT := 1024
const MAX_HISTORY_BYTES := 1048576
const RUNTIME_ONLY_OPS := ["play", "input", "orbit", "zoom", "stop", "event"]
const RUNTIME_GRAPH_OPS := ["set_flag", "set_var", "impulse"]

var steps: Array = []
var position := 0
var dirty := false
var doc_revision := 0
var saved_doc_revision := 0
var saved_cursor := 0
var base_sha256 := ""
var last_saved_at_ms := 0
var file_name := ""
var style := {
	"label":"MotionStudio","color":"65ffcf","seconds":1.6,
	"tips":{
		"rig":"가져온 물리 리그를 현재 캐릭터에 연결합니다.",
		"section":"프로젝트에 등록한 3D 장면을 배치합니다.",
		"graph":"상태와 전이를 편집합니다.","event":"이벤트 전이를 요청합니다.",
		"floor":"충돌 가능한 평면을 추가합니다.","lighting":"장면 조명을 추가합니다.",
		"character":"선택한 리그와 스킨을 배치합니다.","bind":"선택한 클립을 동작에 연결합니다.",
		"camera":"추적 카메라를 추가합니다.","speed":"달리기 속도를 변경합니다.",
		"save":"맵 저장 단계입니다. 재생 중에는 파일을 쓰지 않습니다.",
		"play":"시뮬레이션을 시작합니다.","input":"캐릭터를 조작합니다.",
		"orbit":"카메라를 회전합니다.","zoom":"카메라 거리를 바꿉니다.","stop":"편집 위치로 돌아갑니다."}}

static func valid(id: String,args: Dictionary) -> bool:
	if not TITLES.has(id): return false
	match id:
		"rig":
			if args.size() != 1: return false
			if args.has("ragdoll"):
				return args.get("ragdoll") is String and args.ragdoll.is_valid_filename() and args.ragdoll.length() <= 100
			return args.get("sha256") is String and args.sha256.length()==64 and args.sha256.is_valid_hex_number(false)
		"section": return args.size()==1 and args.get("id") is String and args.id.length()<=200 and args.id.count("/")==1 and args.id.split("/")[0].is_valid_filename() and args.id.split("/")[1].is_valid_filename()
		"character": return args.size()==1 and args.get("asset") is String and args.asset.is_valid_filename() and args.asset.length()<=100
		"graph": return preload("res://addons/motion_studio/runtime/motion_graph.gd").valid_edit(args)
		"event": return args.size()==1 and preload("res://addons/motion_studio/runtime/motion_graph.gd").valid_id(args.get("id"))
		"bind": return args.size()==2 and preload("res://addons/motion_studio/runtime/motion_graph.gd").valid_id(args.get("slot")) and args.get("clip") is String and args.clip.is_valid_filename() and args.clip.length()<=100
		"speed": return args.size()==1 and number(args.get("value"),0.1,30)
		"input": return args.size()==2 and args.get("key") in KEYS and args.get("down") is bool
		"orbit": return args.size()==2 and number(args.get("x"),-10000,10000) and number(args.get("y"),-10000,10000)
		"zoom": return args.size()==1 and number(args.get("direction"),-1,1) and absf(args.direction)==1.0
	return args.is_empty()

static func number(value,low,high) -> bool:
	return (value is float or value is int) and is_finite(value) and value>=low and value<=high

static func is_doc_edit_op(id: String, args: Dictionary = {}) -> bool:
	if id in RUNTIME_ONLY_OPS:
		return false
	if id == "graph" and str(args.get("op", "")) in RUNTIME_GRAPH_OPS:
		return false
	return true

func append(id: String, args: Dictionary, source: String, delay: float):
	steps.resize(position)
	for key in style.get("comments",{}).keys():
		if int(key)>position: style.comments.erase(key)
	steps.append({"tool":"map_"+id,"arguments":args.duplicate(),"source":source,"delay":clampf(delay,0,60)})
	position += 1
	if id=="graph" and args.op in ["controls","bones"]:
		if not style.has("comments"): style.comments = {}
		style.comments[str(position)] = "물리 리그의 각 본을 캐릭터의 본에 연결합니다." if args.op=="bones" else "캐릭터에 사용할 입력과 동작 설정을 적용합니다."
	if is_doc_edit_op(id, args):
		doc_revision += 1
		dirty = true

func configure(values: Dictionary) -> String:
	var next := style.duplicate(true)
	for key in values:
		var value = values[key]
		match key:
			"comments":
				if not value is Dictionary or value.size()>LIMIT: return "단계별 의견 형식을 확인하세요."
				for step in value:
					if not step is String or not step.is_valid_int() or str(int(step))!=step or int(step)<1 or int(step)>LIMIT or not value[step] is String or value[step].length()>200:
						return "단계 번호와 200자 이내의 설명을 입력하세요."
				next.comments = value.duplicate()
			"label":
				if not value is String or value.strip_edges().is_empty() or value.length()>32 or "\n" in value: return "표시 이름은 1~32자로 입력하세요."
				next.label = value
			"color":
				if not value is String or value.trim_prefix("#").length()!=6 or not Color.html_is_valid(value): return "커서 색상은 RRGGBB로 입력하세요."
				next.color = value.trim_prefix("#")
			"seconds":
				if not (value is float or value is int) or not is_finite(value) or value<0.5 or value>15: return "단계 간격은 0.5~15초입니다."
				next.seconds = value
			"tips":
				if not value is Dictionary: return "설명은 작업별 문자열입니다."
				for id in value:
					if id not in TITLES or not value[id] is String or value[id].length()>200: return "설명 또는 작업 이름이 잘못되었습니다."
					next.tips[id] = value[id]
			_: return "지원하지 않는 테마 속성입니다."
	style = next
	dirty = true
	return ""

func document() -> Dictionary:
	return {"version":3,"steps":steps,"cursor":position,"theme":style}

static func writable_dir() -> String:
	return WEB_DIR if (OS.has_feature("web") and not Engine.is_editor_hint()) else DIR

static func resolve_read_path(name: String) -> String:
	if FileAccess.file_exists(WEB_DIR + name):
		return WEB_DIR + name
	return DIR + name

func save() -> String:
	var target_dir := writable_dir()
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target_dir))!=OK: return "이력 폴더를 만들 수 없습니다."
	var name := "Map_%s" % Time.get_datetime_string_from_system().replace(":","-")
	var path := target_dir+name+".json"
	var n := 1
	while FileAccess.file_exists(path):
		path = target_dir+name+"_%d.json"%n
		n+=1
	var encoded := JSON.stringify(document(),"  ",false,true)
	if encoded.to_utf8_buffer().size()>MAX_HISTORY_BYTES:
		return "이력이 1 MiB를 넘습니다. 설명 길이를 줄이세요."
	var out := FileAccess.open(path+".tmp",FileAccess.WRITE)
	if out==null: return "작업 이력을 쓸 수 없습니다."
	out.store_string(encoded)
	out.flush()
	var result := out.get_error()
	out.close()
	if result!=OK or DirAccess.rename_absolute(ProjectSettings.globalize_path(path+".tmp"),ProjectSettings.globalize_path(path))!=OK:
		return "작업 이력을 저장하지 못했습니다."
	file_name = path.get_file()
	dirty = false
	return ""

func save_atomic(doc_sync, target_file: String = "", owner_id: String = "", fencing_token: int = -1, client_save_id: String = "") -> Dictionary:
	var target_dir := writable_dir()
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target_dir)) != OK:
		return {"ok": false, "error_code": "IO_ERROR", "message": "이력 폴더를 만들 수 없습니다."}
	var name := target_file.get_file() if target_file != "" else file_name
	if name == "":
		name = "Map_%s.json" % Time.get_datetime_string_from_system().replace(":", "-")
		var n := 1
		while FileAccess.file_exists(target_dir + name):
			name = "Map_%s_%d.json" % [Time.get_datetime_string_from_system().replace(":", "-"), n]
			n += 1
	var path := target_dir + name
	var encoded := JSON.stringify(document(), "  ", false, true)
	if encoded.to_utf8_buffer().size() > MAX_HISTORY_BYTES:
		return {"ok": false, "error_code": "SIZE_LIMIT", "message": "이력이 1 MiB를 넘습니다. 설명 길이를 줄이세요."}
	var res: Dictionary = doc_sync.atomic_save(path, encoded, base_sha256, client_save_id, fencing_token, owner_id)
	if not bool(res.get("ok", false)):
		return res
	file_name = name
	base_sha256 = str(res.get("sha256", ""))
	saved_cursor = position
	saved_doc_revision = doc_revision
	last_saved_at_ms = int(res.get("saved_at_ms", 0))
	dirty = false
	return res

func read_file(name: String) -> String:
	if not name.is_valid_filename() or name.get_file()!=name or not name.ends_with(".json"): return "이력 파일명을 확인하세요."
	var rpath := resolve_read_path(name)
	var file := FileAccess.open(rpath,FileAccess.READ)
	if file==null or file.get_length()>MAX_HISTORY_BYTES: return "이력 파일을 읽을 수 없습니다."
	var parser := JSON.new()
	if parser.parse(file.get_as_text())!=OK: return "손상된 이력입니다. 이전 저장본을 선택하세요."
	var data = parser.data
	if not data is Dictionary or (data.get("version")!=2 and data.get("version")!=3) or not data.get("steps") is Array or not data.get("theme") is Dictionary:
		return "지원하지 않는 작업 이력 형식입니다."
	var pos = data.get("cursor")
	if not (pos is float or pos is int) or pos<0 or pos>data.steps.size() or pos!=floor(pos) or data.steps.size()>LIMIT: return "이력 위치가 잘못되었습니다."
	for entry in data.steps:
		if entry is Dictionary and entry.has("tick") and (not number(entry.tick,0,10000000) or entry.tick!=floor(entry.tick)): return "입력 틱을 확인하세요."
		if not entry is Dictionary or not entry.get("tool") is String or not entry.tool.begins_with("map_") or not entry.get("arguments") is Dictionary or entry.get("source") not in ["UI","MCP"] or not number(entry.get("delay"),0,60):
			return "알 수 없는 도구 호출입니다."
		if not valid(entry.tool.trim_prefix("map_"),entry.arguments): return "명령 또는 인수를 확인하세요 · "+entry.tool
	var error := configure(data.theme)
	if error: return error
	steps = data.steps
	position = int(pos)
	file_name = name
	saved_cursor = position
	base_sha256 = preload("document_sync.gd").compute_file_sha256(resolve_read_path(name))
	saved_doc_revision = doc_revision
	dirty = false
	return ""
