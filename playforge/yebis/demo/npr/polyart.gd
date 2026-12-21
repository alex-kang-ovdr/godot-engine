extends "rigged_set.gd"

func _init() -> void:
	folder = "res://demo/npr/private/polyart/"
	parts = ["cloth","face","glove","shoe","belt","shoulder","helm_a","helm_b","cloth_b","glove_b","shoe_b","shoulder_b"]
	permanent = ["face","belt"]
	textures = {"PolyartMat":"BaseColorTex"}
	drop_angle = deg_to_rad(52.0)

func spawn(lab) -> void:
	begin(lab)
	for key in parts:
		attach(lab,key)
	# Both helmets share one scale, so changing gear keeps the feet and eyes fixed.
	actor.scale = Vector3.ONE * (3.0/1.80)
	advance(0.0)
