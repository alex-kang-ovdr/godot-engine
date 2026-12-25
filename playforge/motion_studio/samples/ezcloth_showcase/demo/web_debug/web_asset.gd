extends RefCounted

# A fetch can finish independently of the engine's frame rate. Godot converts
# the returned Uint8Array to PackedByteArray without a JSON/base64 round trip.
static func fetch(node: Node, url: String) -> PackedByteArray:
	var result := await fetch_all(node, {"asset":url})
	return result.get("asset", PackedByteArray())

# Motion and mesh inputs are independent. Start the entire batch before
# awaiting a render frame, and drain every token even on a partial failure.
static func fetch_all(node: Node, urls: Dictionary) -> Dictionary:
	var pending := {}
	var result := {}
	for key in urls:
		pending[key] = JavaScriptBridge.eval("window.__assetStart(" + JSON.stringify(urls[key]) + ")")
	while not pending.is_empty() and node.is_inside_tree():
		await node.get_tree().process_frame
		for key in pending.keys():
			var value: Variant = JavaScriptBridge.eval("window.__assetTake(%d)" % pending[key])
			if value == null:
				continue
			pending.erase(key)
			if value is PackedByteArray and not value.is_empty():
				result[key] = value
	return result if result.size() == urls.size() else {}
