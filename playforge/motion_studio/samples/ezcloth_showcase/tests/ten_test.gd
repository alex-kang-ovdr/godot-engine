extends SceneTree

const Ten = preload("res://scripts/ten.gd")

func _initialize() -> void:
	for links in [false, true]:
		for id in ["02", "03"]:
			if not _exercise(id, links):
				quit(1)
				return
	quit(0)

func _exercise(id: String, links: bool) -> bool:
	var ten := Ten.new()
	if not ten.load_character("res://local/ten_" + id + ".json", false, links) or ten.using_links != links:
		return false
	assert(ten.parts.size() == 2)
	if id == "02":
		assert(ten.parts[0].ribbons.size() == 4)
	var peak := {}
	var animated := {}
	var reference := []
	var start := Time.get_ticks_usec()
	for i in 660:
		assert(ten.sample(i))
		if i == 497:
			for part in ten.parts:
				reference.append(part.points)
		for part in ten.parts:
			var max_offset := 0.0
			for j in part.points.size():
				var d: float = part.points[j].distance_to(part.targets[j])
				assert(is_finite(d))
				if part.has("cloth"):
					assert(d <= part.cloth.settings.travelCm[j] * 0.01 + 0.0001)
				if i in Ten.CLIPS or (part.has("cloth") and part.alpha[j] == 0):
					assert(d < 0.0001)
				max_offset = maxf(max_offset, d)
			for ribbon in part.get("ribbons", []):
				assert(ribbon.cloth.points.size() == 15)
				for row in range(1, 5):
					var before := Vector3.ZERO
					var after := Vector3.ZERO
					for k in range(row*3, row*3+3):
						before += ribbon.rest[k] - ribbon.rest[k-3]
						after += ribbon.cloth.points[k] - ribbon.cloth.points[k-3]
					assert(after.length() < before.length() * 1.04 + 0.0001)
			peak[part.name] = maxf(peak.get(part.name, 0.0), max_offset)
			if max_offset > 0.0001:
				animated[part.name] = animated.get(part.name, 0) + 1
	for part in ten.parts:
		assert(animated.get(part.name, 0) > 500)
	assert(ten.seek(497))
	for j in ten.parts.size():
		assert(ten.parts[j].points == reference[j])
	print("PASS TEN_%s links=%s frames=660 peak_m=%s moving=%s test_ms=%d" % [id, links, peak, animated, (Time.get_ticks_usec()-start)/1000])
	return true
