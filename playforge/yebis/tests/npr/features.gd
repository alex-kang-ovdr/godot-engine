extends SceneTree

var lab
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func shot() -> Image:
	for f in 10:
		await process_frame
	await RenderingServer.frame_post_draw
	var im := root.get_texture().get_image()
	im.convert(Image.FORMAT_RGB8)
	return im

func compare(a: Image,b: Image,feature: String) -> void:
	var metrics := a.compute_image_metrics(b,false)
	print("NPR_FEATURE ",feature," max=",metrics.max," mean=",metrics.mean)
	if metrics.max <= 0.001 or not is_finite(metrics.mean):
		push_error("No visible response: "+feature)
		failures += 1

func run() -> void:
	lab = load("res://demo/npr/lab.tscn").instantiate()
	root.add_child(lab)
	lab.hud.visible = false
	lab.spinning = false
	for test in [[2,"ink"],[1,"thickness"],[3,"compensation"],[3,"use_ibl"],[4,"fx"],[0,"quality"]]:
		var key: String = test[1]
		var target: Object = lab if key in ["ink","fx"] else lab.kit
		var old = target.get(key)
		lab.manual = key == "use_ibl"
		target.set(key,0.0 if key == "thickness" else (0 if key == "quality" else false))
		lab.select_stage(test[0])
		var a := await shot()
		target.set(key,1.0 if key == "thickness" else (2 if key == "quality" else true))
		lab.select_stage(test[0])
		compare(a,await shot(),key)
		target.set(key,old)
	lab.queue_free()
	await process_frame
	await process_frame
	print("NPR_FEATURE_FAILURES=",failures)
	quit(mini(failures,1))

