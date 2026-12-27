extends SceneTree
const Profile = preload("res://addons/motion_studio_ezcloth/runtime/profile.gd")
const Common = preload("res://scripts/ezcloth_profiles/common.gd")
const Shogun = preload("res://scripts/ezcloth_profiles/shogun.gd")

func _initialize() -> void:
	var authored := {"curve":[0.0,1.0], "wind_scale":0.7}
	var edited := {"wind_scale":0.0, "colliders":{"cloth":[1,2]}}
	var resolved := Profile.resolve(Common.GRAPH, authored, edited)
	assert(resolved.wind_scale == 0.0 and resolved.standard_enabled)
	resolved.curve[0] = 1.0
	resolved.colliders.cloth.clear()
	assert(authored.curve[0] == 0.0 and edited.colliders.cloth.size() == 2)
	var armor := Shogun.panel_group_defaults("armor")
	var tassel := Shogun.panel_group_defaults("tassel")
	assert(armor.stiffness == 0.99 and tassel.stiffness == 0.90)
	armor.alpha_curve.clear()
	assert(not tassel.alpha_curve.is_empty() and not Shogun.DEFAULT_GROUP_CURVE.is_empty())
	var rest := PackedVector3Array([Vector3.ZERO, Vector3(0.03,0.04,0), Vector3(0.03,0.06,0)])
	var distances := Profile.anchor_distances_cm(rest, PackedFloat32Array([0,1,0]))
	assert(is_equal_approx(distances[1],2.0))
	assert(is_inf(Profile.anchor_distances_cm(rest,PackedFloat32Array([1,1,1]))[1]))
	print("PASS EzCloth profile precedence, isolation, anchor distance")
	quit()
