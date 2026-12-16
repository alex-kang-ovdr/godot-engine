@tool
extends RefCounted

const PIE_LIVE_LINK = preload("res://addons/motion_studio/runtime/pie_live_link.gd")
const PORT := 17643
const KEY_FILE := "res://.local-assets/map-mcp.key"
var server := TCPServer.new()
var peer: StreamPeerTCP
var token := ""
var internal := false
var buffer := PackedByteArray()
var deadline := 0

func start(private := false) -> bool:
	if not PIE_LIVE_LINK.is_dev_build():
		return false
	if server.listen(0 if private else PORT,"127.0.0.1")!=OK: return false
	token = Crypto.new().generate_random_bytes(32).hex_encode()
	internal = private
	if private: return true
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://.local-assets"))
	var key := FileAccess.open(KEY_FILE,FileAccess.WRITE)
	if not key:
		server.stop()
		return false
	key.store_string(token)
	key.close()
	return true

func stop():
	if not server.is_listening(): return
	if peer: peer.disconnect_from_host()
	peer = null
	request = null
	if not internal and FileAccess.file_exists(KEY_FILE) and FileAccess.get_file_as_string(KEY_FILE)==token:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(KEY_FILE))
	server.stop()
	token = ""

func poll(dispatch: Callable):
	if not PIE_LIVE_LINK.is_dev_build():
		return
	if not server.is_listening(): return
	if not peer:
		if not server.is_connection_available(): return
		peer = server.take_connection()
		buffer.clear()
		deadline = Time.get_ticks_msec()+3000
	peer.poll()
	if Time.get_ticks_msec()>deadline or peer.get_status()!=StreamPeerTCP.STATUS_CONNECTED:
		peer = null
		return
	var count := peer.get_available_bytes()
	if count==0: return
	if count+buffer.size()>262144:
		peer = null
		return
	var chunk := peer.get_data(count)
	if chunk[0]!=OK:
		peer = null
		return
	buffer.append_array(chunk[1])
	if buffer[-1]!=10: return
	var req = JSON.parse_string(buffer.get_string_from_utf8())
	if req is Dictionary and req.get("token")==token and req.get("jsonrpc")=="2.0" and req.get("method")=="tools/call":
		var params = req.get("params")
		if params is Dictionary and params.get("name") is String and params.get("arguments") is Dictionary:
			var result: Dictionary = dispatch.call(params.name,params.arguments)
			var reply := {"jsonrpc":"2.0","id":req.get("id"),"result":{"isError":result.has("error"),"content":[{"type":"text","text":JSON.stringify(result)}]}}
			peer.put_data((JSON.stringify(reply)+"\n").to_utf8_buffer())
	peer = null

# 리플레이는 외부 클라이언트와 같은 tools/call 요청을 전용 루프백 연결로 보낸다.
var request: StreamPeerTCP
var pending := {}
var response := PackedByteArray()
var timeout := 0

func send_step(entry: Dictionary,index: int) -> bool:
	request = StreamPeerTCP.new()
	response.clear()
	timeout = Time.get_ticks_msec()+12000
	pending = {"token":token,"jsonrpc":"2.0","id":index,"method":"tools/call",
		"params":{"name":entry.tool,"arguments":entry.arguments}}
	return request.connect_to_host("127.0.0.1",server.get_local_port())==OK

func read_step(index: int) -> Dictionary:
	request.poll()
	if Time.get_ticks_msec()>timeout: return {"error":"MCP 응답 시간 초과"}
	if request.get_status()==StreamPeerTCP.STATUS_CONNECTING: return {}
	if request.get_status()!=StreamPeerTCP.STATUS_CONNECTED: return {"error":"MCP 연결 끊김"}
	if not pending.is_empty():
		if request.put_data((JSON.stringify(pending,"",false,true)+"\n").to_utf8_buffer())!=OK: return {"error":"MCP 요청 전송 실패"}
		pending.clear()
	var count := request.get_available_bytes()
	if count==0: return {}
	var chunk := request.get_data(count)
	if chunk[0]!=OK: return {"error":"MCP 응답 수신 실패"}
	response.append_array(chunk[1])
	if response[-1]!=10: return {}
	var reply = JSON.parse_string(response.get_string_from_utf8())
	request = null
	if not reply is Dictionary or reply.get("id")!=index or not reply.has("result"): return {"error":"잘못된 MCP 응답"}
	return JSON.parse_string(reply.result.content[0].text)
