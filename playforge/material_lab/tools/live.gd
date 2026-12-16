extends SceneTree

## One local request per socket. Only numeric controls and catalog IDs enter the renderer.
const Studio := preload("res://demo/studio.gd")
var server := TCPServer.new()
var studio := Studio.new()


func _initialize() -> void:
	call_deferred("_serve")


func _serve() -> void:
	if server.listen(18768,"127.0.0.1") != OK:
		push_error("Cannot bind local renderer")
		quit(1)
		return
	root.add_child(studio)
	Engine.max_fps = 60
	print("LIVE_READY ",RenderingServer.get_video_adapter_name())
	while true:
		if not server.is_connection_available():
			# Avoid rendering the entire scene when nobody is watching.
			RenderingServer.render_loop_enabled = false
			OS.delay_msec(10)
			await process_frame
			continue
		RenderingServer.render_loop_enabled = true
		var peer := server.take_connection()
		var until := Time.get_ticks_msec()+1200
		var buffer := PackedByteArray()
		while Time.get_ticks_msec() < until and buffer.size() < 512:
			peer.poll()
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				break
			var available := peer.get_available_bytes()
			if available:
				buffer.append_array(peer.get_data(mini(available,512))[1])
				if buffer.has(10):
					break
			await process_frame
		var req = JSON.parse_string(buffer.get_string_from_utf8())
		if req is Dictionary and req.get("id") in Studio.IDS:
			var spec := studio.specimen
			var hero := bool(req.get("hero",false))
			if spec.current != req.id or spec.show_hero != hero:
				spec.show_hero = hero
				spec.select(req.id)
			spec.adjust(clampf(float(req.get("amount",.45)),0,1))
			spec.rotation.y = deg_to_rad(float(req.get("angle",0)))
			studio.post.set_mode(int(req.get("post",0)))
			spec.step(Time.get_ticks_msec()*.001)
			await process_frame
			await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			var data := image.save_jpg_to_buffer(.85)
			peer.put_u32(data.size())
			peer.put_data(data)
		peer.disconnect_from_host()
