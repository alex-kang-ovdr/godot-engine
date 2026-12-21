extends SceneTree

const Map := preload("../web/main.tscn")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var map := Map.instantiate()
	root.add_child(map)
	map.set_process(false)
	map.playing = false
	var total := 0
	var ids := {}
	for i in range(1, map.gallery.menu.size()):
		var entry: Dictionary = map.gallery.entries[i-1]
		if entry.sourceId: ids[entry.sourceId] = true
		map._gallery(i)
		assert(map.stage_index == i, entry.title)
		assert(map.subjects.size() == entry.items.size(), entry.title)
		assert(map.gallery.stages[i-1].visible)
		total += map.subjects.size()
		for frame in 125:
			map._advance()
			for subject in map.subjects:
				assert(subject.modifier.get_total_simulated_bones() > 0, entry.title)
				for chain in subject.modifier._chains:
					for bone in chain.bones: assert(bone.location.is_finite(), entry.title)
		map._target(map.subjects.size()-1)
		map._compare(false)
		assert(map.actor.is_visible_in_tree())
		assert(not map.subjects[0].is_visible_in_tree())
		map._compare(true)
		assert(map.subjects[0].is_visible_in_tree())
		print("PASS stage ",i," ",entry.title," subjects=",map.subjects.size())
	map._gallery(0)
	assert(map.subjects.is_empty() and map.actors[0].visible)
	assert(ids.size()==34 and total==162)
	print("PASS gallery topics=",ids.size()," subjects=",total)
	quit()
