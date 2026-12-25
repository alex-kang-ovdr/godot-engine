extends Node

func _ready() -> void:
	var replay := OS.has_feature("web") and bool(JavaScriptBridge.eval("new URLSearchParams(location.search).has('replay')"))
	if OS.has_feature("web") and bool(JavaScriptBridge.eval("new URLSearchParams(location.search).has('live')")):
		add_child(preload("live.gd").new())
	elif replay:
		add_child(preload("replay.gd").new())
	else:
		add_child(preload("nm/web_viewer.tscn").instantiate())
