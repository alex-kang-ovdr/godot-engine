extends SceneTree

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := preload("res://demo/studio.gd").new()
	root.add_child(studio)
	var runner := preload("res://demo/benchmark.gd").new()
	root.add_child(runner)
	studio.specimen.instanced = false
	await runner.measure(studio,"res://results/baseline.json")
	studio.specimen.instanced = true
	runner.measure(studio, "res://results/performance.json")
	var report: Dictionary = await runner.finished
	var errors := 0
	for row in report.items.values():
		if row.fps <= 0 or row.draw_calls <= 0:
			errors += 1
	print("BENCHMARK ",report.items.size()," invalid=",errors)
	quit(0 if errors == 0 and report.items.size() == 73 else 1)
