extends RefCounted

## Original, deterministic palettes. These are generated values, not imported assets.
const COUNTS := {"skin": 150, "team": 55, "hair": 5, "special": 37}
const HAIR := ["241913", "844332", "d8a95a", "363350", "cfceda"]


static func swatch(group: String, index: int) -> Color:
	var i := posmod(index, COUNTS[group])
	var t := float(i) / float(COUNTS[group] - 1)
	match group:
		"skin":
			return Color.from_hsv(0.034 + 0.05 * float(i % 10) / 9.0, 0.7 - t * 0.49, 0.22 + t * 0.76)
		"team":
			return Color.from_hsv(fmod(i * 0.618034, 1.0), 0.77, 0.94)
		"hair":
			return Color(HAIR[i])
	return Color.from_hsv(t * 0.95, 0.46, 1.0)


static func make(kind: String, seed_value := 208) -> ImageTexture:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var img := Image.create(256, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 256:
			var t := x / 255.0
			var c := Color.BLACK
			match kind:
				"atlas":
					match y / 16:
						0: c = Color.WHITE * (0.3 if t < 0.52 else 1.0)
						1: c = Color.WHITE * (floor(t * 3.99) + 1.0) * 0.25
						2: c = Color.WHITE * exp(-pow((t - 0.69) * 11.0, 2))
						3: c = Color.WHITE * (1.0 - t)
				"palette":
					var group: String = COUNTS.keys()[y / 16]
					c = swatch(group, int(t * (COUNTS[group] - 1)))
				"rainbow": c = Color.from_hsv(t, 0.85, 1.0)
				"noise": c = Color.WHITE * rng.randf()
				"grey": c = Color.GRAY
				"black": pass
				"specular": c = Color.WHITE * pow(t, lerpf(2.0, 64.0, y / 63.0))
				"sky": c = Color("1b2338").lerp(Color("b7e7ff"), y / 63.0)
				_:
					push_error("Unknown texture: " + kind)
					return null
			c.a = 1.0
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)
