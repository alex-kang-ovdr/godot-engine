extends Node3D
## Procedural, asset-free portrait bust for the NPR material demo.
## The face is a standard UV sphere with its front toward +Z. On Godot's
## SphereMesh the UV origin is at the front-facing equator seam conventionally
## on +X; U increases around the head toward +Z and V=0 is the bottom pole.

const SKIN := 3
const FACE := 4
const HAIR := 5
const IRIS := 6
const HYBRID := 7


func build(make: Callable, anime: bool) -> void:
	var skin_color := Color("e9b99e") if not anime else Color("ffe0cf")
	var face_color := Color("f2c5ad") if not anime else Color("fff0e8")
	var hair_color := Color("302742") if not anime else Color("482d75")
	var iris_color := Color("527e9a") if not anime else Color("42b9d0")
	var shadow_skin := Color("bf7e73") if not anime else Color("e99d9d")
	var lip_color := Color("a84e61") if not anime else Color("d64f76")
	var gold := Color("e6b85f")
	var skin: Material = make.call(SKIN, skin_color, 0.48, 0.0)
	var face: Material = make.call(FACE, face_color, 0.38, 0.0)
	var hair: Material = make.call(HAIR, hair_color, 0.28, 0.0)
	var iris: Material = make.call(IRIS, iris_color, 0.24, 0.0)
	var hybrid: Material = make.call(HYBRID, shadow_skin, 0.35, 0.0)
	var lip: Material = make.call(HYBRID, lip_color, 0.34, 0.0)
	var sclera: Material = make.call(FACE, Color("fffaf4"), 0.25, 0.0)
	var pupil: Material = make.call(HAIR, Color("211b32"), 0.2, 0.0)
	var glint: Material = make.call(FACE, Color("ffffff"), 0.12, 0.0)
	var trim: Material = make.call(HYBRID, gold, 0.24, 0.72)
	var cloth: Material = make.call(HYBRID, Color("34475c"), 0.68, 0.0)
	var cloth_light: Material = make.call(HYBRID, Color("54748b"), 0.58, 0.0)
	var ear_inner: Material = make.call(HYBRID, Color("b97675"), 0.55, 0.0)

	# Shoulders and a tailored high collar anchor the bust.
	_sphere(self, "Shoulders", Vector3(0, 0.43, 0), Vector3(1.02, 0.48, 0.43), cloth)
	_sphere(self, "Torso", Vector3(0, 0.1, 0.03), Vector3(0.64, 0.66, 0.36), cloth)
	_sphere(self, "Neck", Vector3(0, 1.35, 0.02), Vector3(0.28, 0.48, 0.27), skin)
	_sphere(self, "CollarBand", Vector3(0, 0.96, 0.02), Vector3(0.42, 0.18, 0.38), cloth_light)
	# Two collar points, slight overlap hides their join and gives a designed silhouette.
	_sphere(self, "LeftCollar", Vector3(-0.25, 0.91, 0.31), Vector3(0.22, 0.3, 0.11), cloth_light, Vector3(0, 0, -0.24))
	_sphere(self, "RightCollar", Vector3(0.25, 0.91, 0.31), Vector3(0.22, 0.3, 0.11), cloth_light, Vector3(0, 0, 0.24))
	_sphere(self, "Clasp", Vector3(0, 0.82, 0.42), Vector3(0.11, 0.13, 0.055), trim)
	_sphere(self, "ClaspInset", Vector3(0, 0.82, 0.47), Vector3(0.045, 0.065, 0.022), iris)

	# Head: the UV sphere's camera-facing hemisphere is +Z.
	_sphere(self, "Face", Vector3(0, 2.08, 0), Vector3(0.62, 0.79, 0.54), face)
	# Ears sit just outside the head silhouette; inner folds are inset toward camera.
	for side in [-1.0, 1.0]:
		_sphere(self, "Ear", Vector3(side * 0.62, 2.0, 0.0), Vector3(0.17, 0.25, 0.14), skin)
		_sphere(self, "EarFold", Vector3(side * 0.685, 1.99, 0.09), Vector3(0.085, 0.15, 0.055), ear_inner)
		_sphere(self, "Earring", Vector3(side * 0.66, 1.73, 0.08), Vector3(0.055, 0.09, 0.055), trim)

	# Eyes: layered eye whites, irises, pupils, catchlights, lids and brows.
	for side in [-1.0, 1.0]:
		var x: float = side * 0.245
		var tilt: float = -side * 0.035
		_sphere(self, "EyeSocket", Vector3(x, 2.16, 0.449), Vector3(0.205, 0.145, 0.09), hybrid, Vector3(0, 0, tilt))
		_sphere(self, "EyeWhite", Vector3(x, 2.16, 0.5), Vector3(0.163, 0.103, 0.075), sclera, Vector3(0, 0, tilt))
		var iris_scale := Vector3(0.081, 0.094, 0.036) if not anime else Vector3(0.092, 0.103, 0.04)
		_sphere(self, "Iris", Vector3(x, 2.145, 0.56), iris_scale, iris)
		_sphere(self, "Pupil", Vector3(x, 2.145, 0.592), Vector3(0.036, 0.057, 0.019), pupil)
		_sphere(self, "EyeGlint", Vector3(x - 0.025, 2.18, 0.611), Vector3(0.022, 0.026, 0.012), glint)
		_sphere(self, "LowerLid", Vector3(x, 2.075, 0.518), Vector3(0.17, 0.035, 0.035), skin, Vector3(0, 0, tilt))
		_sphere(self, "UpperLid", Vector3(x, 2.25, 0.52), Vector3(0.185, 0.046, 0.038), hybrid, Vector3(0, 0, tilt))
		_sphere(self, "Brow", Vector3(x, 2.36, 0.46), Vector3(0.18, 0.045, 0.055), hair, Vector3(0, 0, side * 0.15))
		if anime:
			# A second small iris ring gives the anime eye a bright, legible inner color.
			_sphere(self, "IrisRing", Vector3(x, 2.125, 0.59), Vector3(0.045, 0.035, 0.012), make.call(HYBRID, Color("9be9ee"), 0.24, 0.0))

	# Nose bridge, rounded tip, and tiny nostril shadows are modeled as overlapping forms.
	_sphere(self, "NoseBridge", Vector3(0, 2.0, 0.49), Vector3(0.09, 0.23, 0.1), face)
	_sphere(self, "NoseTip", Vector3(0, 1.88, 0.57), Vector3(0.075, 0.055, 0.06), skin)
	_sphere(self, "LeftNostril", Vector3(-0.04, 1.855, 0.595), Vector3(0.015, 0.008, 0.008), ear_inner)
	_sphere(self, "RightNostril", Vector3(0.04, 1.855, 0.595), Vector3(0.015, 0.008, 0.008), ear_inner)
	# Cupid's bow and lower lip are segmented ellipsoids for a subtle smile.
	_sphere(self, "UpperLipLeft", Vector3(-0.065, 1.69, 0.526), Vector3(0.095, 0.027, 0.035), lip, Vector3(0, 0, -0.12))
	_sphere(self, "UpperLipRight", Vector3(0.065, 1.69, 0.526), Vector3(0.095, 0.027, 0.035), lip, Vector3(0, 0, 0.12))
	_sphere(self, "LowerLip", Vector3(0, 1.655, 0.52), Vector3(0.12, 0.03, 0.035), lip)

	# Hair cap, side curtains, swept fringe, and individually sculpted locks.
	_sphere(self, "HairCap", Vector3(0, 2.61, -0.015), Vector3(0.66, 0.39, 0.56), hair)
	_sphere(self, "BackHair", Vector3(0, 2.14, -0.22), Vector3(0.61, 0.78, 0.39), hair)
	for side in [-1.0, 1.0]:
		_sphere(self, "SideLock", Vector3(side * 0.52, 2.14, 0.15), Vector3(0.16, 0.52, 0.3), hair, Vector3(0, 0, -side * 0.1))
		_sphere(self, "SideLockTip", Vector3(side * 0.47, 1.77, 0.22), Vector3(0.12, 0.25, 0.21), hair, Vector3(0, 0, side * 0.22))
	# Three offset locks form a directional fringe with visible sculpted separation.
	_sphere(self, "FringeLeft", Vector3(-0.34, 2.48, 0.43), Vector3(0.27, 0.28, 0.2), hair, Vector3(0, 0, -0.34))
	_sphere(self, "FringeCenter", Vector3(-0.04, 2.39, 0.5), Vector3(0.24, 0.36, 0.17), hair, Vector3(0, 0, -0.12))
	_sphere(self, "FringeRight", Vector3(0.28, 2.49, 0.43), Vector3(0.26, 0.25, 0.19), hair, Vector3(0, 0, 0.36))
	_sphere(self, "CrownLock", Vector3(0.07, 2.88, 0.05), Vector3(0.13, 0.26, 0.15), hair, Vector3(0, 0, -0.2))
	# Narrow highlights are built from the hybrid model to catch the key light.
	var hair_glint: Material = make.call(HYBRID, Color("9a78bd") if anime else Color("826985"), 0.26, 0.0)
	_sphere(self, "HairHighlight", Vector3(-0.3, 2.71, 0.37), Vector3(0.19, 0.035, 0.025), hair_glint, Vector3(0, 0, -0.38))
	_sphere(self, "HairHighlight2", Vector3(0.12, 2.73, 0.38), Vector3(0.15, 0.025, 0.02), hair_glint, Vector3(0, 0, 0.3))

	# Small decorative hair pin echoes the collar clasp and adds a clear focal accent.
	_sphere(self, "HairPin", Vector3(0.42, 2.67, 0.43), Vector3(0.13, 0.045, 0.035), trim, Vector3(0, 0, -0.42))
	_sphere(self, "HairPinGem", Vector3(0.42, 2.67, 0.47), Vector3(0.035, 0.035, 0.018), iris)


func _sphere(parent: Node3D, node_name: String, position: Vector3, scale: Vector3, material: Material, rotation: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = node_name
	var mesh := SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = 32
	mesh.rings = 20
	instance.mesh = mesh
	instance.position = position
	instance.scale = scale
	instance.rotation = rotation
	instance.material_override = material
	parent.add_child(instance)
	return instance
