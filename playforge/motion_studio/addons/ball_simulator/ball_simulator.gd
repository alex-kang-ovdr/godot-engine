extends RefCounted

const EXTENSION = "res://addons/ball_simulator/ball_simulator.gdextension"

static func available() -> bool:
	if OS.has_feature("web"):
		var bridge = JavaScriptBridge.get_interface("rallyOn")
		return bridge!=null and bridge.ballReady
	if ClassDB.class_exists("BallSimulator"): return true
	return OS.get_name()=="Windows" and GDExtensionManager.load_extension(EXTENSION)==GDExtensionManager.LOAD_STATUS_OK

static func simulate(start: Vector3, velocity: Vector3, rpm: Vector3) -> PackedVector3Array:
	if OS.has_feature("web"):
		var bytes = JavaScriptBridge.get_interface("rallyOn").simulate(
			start.x,start.y,start.z,velocity.x,velocity.y,velocity.z,rpm.x,rpm.y,rpm.z)
		return JavaScriptBridge.js_buffer_to_packed_byte_array(bytes).to_vector3_array()
	return ClassDB.class_call_static("BallSimulator","simulate",start,velocity,rpm)
