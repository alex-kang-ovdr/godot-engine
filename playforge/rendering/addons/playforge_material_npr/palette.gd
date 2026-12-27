extends RefCounted
## Linear response textures. Each lab owns a single cached set.
var maps := {}
var sky := Cubemap.new()

func _init() -> void:
	for key in ["skin_tex", "face_tex", "ramp_tex", "matcap_tex"]:
		var im := Image.create(128, 64, false, Image.FORMAT_RGBA8)
		for y in 64:
			for x in 128:
				var uv := Vector2((x + 0.5) / 128.0, (y + 0.5) / 64.0)
				im.set_pixel(x, y, sample(key, uv))
		maps[key] = ImageTexture.create_from_image(im)
	var faces: Array[Image] = []
	for side in 6:
		var im := Image.create(32, 32, false, Image.FORMAT_RGBA8)
		for y in 32:
			for x in 32:
				var h := 1.0 - y / 31.0
				if side == 2 or side == 3:
					h = 1.0 if side == 2 else 0.0
				var c := Color(0.07,0.08,0.13).lerp(Color(0.54,0.72,0.94),h)
				if side == 4 and x > 8 and x < 20 and y < 12:
					c = Color.WHITE
				im.set_pixel(x,y,c)
		im.generate_mipmaps()
		faces.append(im)
	sky.create_from_images(faces)

static func sample(key: String, uv: Vector2) -> Color:
	var n := uv.x * 2.0 - 1.0
	match key:
		"skin_tex":
			# Integrate clamped diffuse response over three different scattering widths.
			var response := Vector3.ZERO
			var angle := acos(clampf(n,-1,1))
			for i in 15:
				var a := (i - 7) / 7.0 * (0.12 + uv.y * 1.6)
				response += Vector3(maxf(0,cos(angle+a)),maxf(0,cos(angle+a*0.48)),maxf(0,cos(angle+a*0.29)))
			response /= 15.0
			return Color(response.x,response.y,response.z)
		"face_tex":
			# Signed distance to a stylized curved cheek terminator.
			var f := clampf(uv.x + 0.09 * sin(uv.y * TAU) - 0.08 * exp(-pow((uv.y-0.54)*13.0,2)),0,1)
			return Color(f,f,f)
		"ramp_tex":
			return Color(0.25,0.20,0.37).lerp(Color(0.70,0.51,0.49),smoothstep(0.35,0.40,uv.x)).lerp(Color(1,0.95,0.86),smoothstep(0.60,0.64,uv.x))
	var d := (uv - Vector2(0.32,0.28)).length()
	var v := exp(-d*d*24.0)
	return Color(0.13 + 0.87*v,0.18 + 0.79*v,0.30 + 0.62*v)

