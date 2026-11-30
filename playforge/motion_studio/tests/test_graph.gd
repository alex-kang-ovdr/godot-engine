extends SceneTree

const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
var passed = 0
var failed = 0

func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)

func pose_close(a: Dictionary, b: Dictionary, tolerance: float = 0.00001) -> bool:
	if a.size() != b.size(): return false
	for id in a:
		if not b.has(id) or a[id].origin.distance_to(b[id].origin) > tolerance: return false
		for axis in range(3):
			if a[id].basis[axis].distance_to(b[id].basis[axis]) > tolerance: return false
	return true

func _initialize() -> void:
	var doc = JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
	var original = doc.duplicate(true)
	var pose = Graph.evaluate(doc, 0.5)
	check(pose.ok and pose.world.size() == 17 and pose.diagnostics.is_empty(), "Default graph evaluates 17 finite bones without warnings")
	check(doc == original, "Graph evaluation does not mutate the document")
	check(doc.animationLibrary.clips.has("clip:run") and doc.animationLibrary.clips.has("clip:aim"), "Default Run and Aim nodes have original generated assets")
	var idle = Graph.evaluate(doc, 0.5, {"speed": 0.0}, "locomotion")
	var walk = Graph.evaluate(doc, 0.5, {"speed": 2.2}, "locomotion")
	var run = Graph.evaluate(doc, 0.5, {"speed": 6.0}, "locomotion")
	check(pose_close(idle.world, Model.sample_pose(doc, "clip:idle", 15).world), "Zero speed produces the Idle endpoint")
	check(pose_close(walk.world, Model.sample_pose(doc, "clip:walk", 15).world), "Middle threshold produces the Walk endpoint")
	check(pose_close(run.world, Model.sample_pose(doc, "clip:run", 15).world), "High speed produces the Run endpoint")
	var half = Graph.evaluate(doc, 0.5, {"speed": 1.1}, "locomotion")
	check(abs(half.weights.locomotion.a - 0.5) < 0.000001 and abs(half.weights.locomotion.b - 0.5) < 0.000001, "Blend interval exposes normalized adjacent weights")
	var root_delta = idle.root_delta.lerp(walk.root_delta, 0.5)
	check(half.root_delta.distance_to(root_delta) < 0.00001, "Root delta blends separately from the in-place pose")
	var base_leg = walk.world.UpperLeg_L
	check(pose.world.UpperLeg_L.is_equal_approx(base_leg) and not pose.world.Hand_L.is_equal_approx(walk.world.Hand_L), "Spine layer mask changes arm descendants and preserves legs")
	var mask = Graph.mask_descendants(pose.skeleton, ["Spine"])
	check(mask.has("Hand_R") and mask.has("Head") and not mask.has("Hips") and not mask.has("Foot_L"), "Mask descendants follow the actual skeleton hierarchy")
	var configured = Model.preview_commands(doc, [{"op":"set_node", "node_id":"walk", "values":{"playback_speed":2.0,"phase_offset":0.25,"loop":true}}])
	var sampled = Graph.evaluate(configured.document, 0.25, {}, "walk")
	check(configured.ok and abs(sampled.samples.walk.frame - 30.0) < 0.00001, "Playback speed and normalized phase offset affect clip sampling")
	check(pose_close(Graph.evaluate(doc, 2.0, {}, "walk").world, Graph.evaluate(doc, 0.0, {}, "walk").world), "Loop wraps exactly at the clip work-range boundary")
	configured = Model.preview_commands(doc, [{"op":"set_node","node_id":"walk","values":{"loop":false}}])
	check(Graph.evaluate(configured.document, 999.0, {}, "walk").samples.walk.frame == 60.0, "Non-looping clip clamps to its last frame")
	configured = Model.preview_commands(doc, [{"op":"set_node","node_id":"walk","values":{"playback_speed":0.0,"phase_offset":0.5}}])
	check(Graph.evaluate(configured.document, 99.0, {}, "walk").samples.walk.frame == 30.0, "Playback speed zero holds the requested phase")
	configured = Model.preview_commands(doc, [{"op":"set_node","node_id":"upper","values":{"enabled":false}}])
	check(pose_close(Graph.evaluate(configured.document, 0.5).world, walk.world), "Disabled layer transparently returns its base pose")
	configured = Model.preview_commands(doc, [{"op":"set_node","node_id":"footik","values":{"enabled":true}}])
	var ik = Graph.evaluate(configured.document, 0.5)
	check(ik.ok and ik.diagnostics.any(func(d): return d.code == "IK_BYPASSED") and pose_close(ik.world, pose.world), "Enabled IK explicitly warns and passes through without solver claims")
	check(not Model.preview_commands(doc, [{"op":"set_node","node_id":"walk","values":{"playback_speed":-1}}]).ok, "Negative playback speed rejected")
	check(not Model.preview_commands(doc, [{"op":"set_node","node_id":"locomotion","values":{"blend_positions":[0,2,2]}}]).ok, "Non-increasing blend thresholds rejected")
	check(not Model.preview_commands(doc, [{"op":"set_node","node_id":"upper","values":{"mask_bones":["Missing"]}}]).ok, "Unknown layer mask bone rejected")
	check(not Model.preview_commands(doc, [{"op":"set_node","node_id":"speed","values":{"parameter_name":"arbitrary"}}]).ok, "Unknown parameter name rejected")
	check(not Model.preview_commands(doc, [{"op":"set_node","node_id":"speed","values":{"weight":0.5}}]).ok, "Node settings are restricted to meaningful node types")
	check(not Model.preview_commands(doc, [{"op":"set_node","node_id":"walk","values":{"enabled":"yes"}}]).ok, "Enabled requires a boolean")
	check(not Model.preview_commands(doc, [{"op":"set_node","node_id":"upper","values":{"made_up":1}}]).ok, "Unknown semantic node property rejected")
	check(not Graph.evaluate(doc, NAN).ok and not Graph.evaluate(doc, 0.0, {"speed":INF}).ok, "Non-finite time and parameters rejected without stale output")
	var broken = doc.duplicate(true)
	broken.edges = broken.edges.filter(func(e): return e.id != "e7")
	var invalid = Graph.evaluate(broken, 0.0)
	check(not invalid.ok and invalid.world.is_empty() and invalid.locals.is_empty(), "Disconnected output fails explicitly and clears pose")
	check(not Graph.validate(broken).ok and Graph.validate(doc).ok, "Graph.validate shares actual evaluator diagnostics")
	var old = JSON.parse_string(FileAccess.get_file_as_string("res://samples/Web_v4_Review_Session.json")).commits[0].snapshot
	var legacy = Graph.evaluate(old, 0.0)
	check(legacy.ok and legacy.diagnostics.any(func(d): return d.code == "LAYER_BYPASSED"), "Original v4 unbound layer loads with an explicit bypass diagnostic")
	# A nontrivial quaternion midpoint must survive conversion to canonical XYZ degrees.
	var first = {"translation":[0,0,0],"rotation":[35,21,-47],"scale":[1,1,1]}
	var second = {"translation":[0,0,0],"rotation":[-62,38,81],"scale":[1,1,1]}
	var qa = Model.local_transform(first).basis.get_rotation_quaternion()
	var qb = Model.local_transform(second).basis.get_rotation_quaternion()
	var middle = Basis(qa.slerp(qb, 0.5).normalized())
	var euler = middle.get_euler(EULER_ORDER_ZYX)
	var reconstructed = Model.local_transform({"translation":[0,0,0],"rotation":[rad_to_deg(euler.x),rad_to_deg(euler.y),rad_to_deg(euler.z)],"scale":[1,1,1]}).basis
	check(middle.is_equal_approx(reconstructed), "Quaternion blend reconstructs the canonical RzRyRx basis")
	var rotation_commands = []
	for axis in range(3):
		rotation_commands.append({"op":"asset_set_key","clip_id":"clip:idle","bone_id":"Chest","property":"rotation","axis":Model.AXES[axis],"frame":15,"value":first.rotation[axis]})
		rotation_commands.append({"op":"asset_set_key","clip_id":"clip:walk","bone_id":"Chest","property":"rotation","axis":Model.AXES[axis],"frame":15,"value":second.rotation[axis]})
	configured = Model.preview_commands(doc, rotation_commands)
	var rotated = Graph.evaluate(configured.document, 0.5, {"speed":1.1}, "locomotion")
	check(rotated.ok and Model.local_transform(rotated.locals.Chest).basis.is_equal_approx(middle), "Actual graph blends multi-axis rotations through quaternion slerp")
	var blend2_commands = [
		{"op":"add_node","node":{"id":"mix","type":"blend2","label":"Mix","x":0,"y":0,"weight":0.25}},
		{"op":"connect_nodes","from":"idle","to":"mix","port":"a"},
		{"op":"connect_nodes","from":"run","to":"mix","port":"b"}
	]
	configured = Model.preview_commands(doc, blend2_commands)
	var mixed = Graph.evaluate(configured.document, 0.5, {}, "mix")
	check(mixed.ok and mixed.weights.mix == {"a":0.75,"b":0.25}, "Blend2 evaluates its authored fallback weight")
	configured = Model.preview_commands(configured.document, [{"op":"set_node","node_id":"speed","values":{"parameter_name":"blend"}}, {"op":"connect_nodes","from":"speed","to":"mix","port":"weight"}])
	mixed = Graph.evaluate(configured.document, 0.5, {"blend":0.8}, "mix")
	check(mixed.ok and abs(mixed.weights.mix.b - 0.8) < 0.000001, "Parameter nodes drive connected Blend2 weight dynamically")
	configured = Model.preview_commands(doc, [{"op":"set_node","node_id":"upper","values":{"mask_bones":[],"weight":1.0}}])
	check(pose_close(Graph.evaluate(configured.document, 0.5).world, Model.sample_pose(doc,"clip:aim",15).world), "Empty layer mask means a full-body override")
	var incompatible = doc.duplicate(true)
	var alternate_rig = incompatible.animationLibrary.skeletons["rig:forge_biped"].duplicate(true)
	alternate_rig.id = "rig:other"; alternate_rig.bones[1].translation[1] += 0.1
	incompatible.animationLibrary.skeletons[alternate_rig.id] = alternate_rig
	incompatible.animationLibrary.clips["clip:idle"].skeletonId = alternate_rig.id
	var mismatch = Graph.evaluate(incompatible, 0.5, {"speed":1.1}, "locomotion")
	check(not mismatch.ok and mismatch.error.code == "INCOMPATIBLE_SKELETON" and mismatch.world.is_empty(), "Blending incompatible rest poses fails without a stale result")
	var atomic = Model.preview_commands(doc, [{"op":"set_node","node_id":"upper","values":{"weight":0.2}}, {"op":"set_node","node_id":"locomotion","values":{"blend_positions":[0,0,1]}}])
	check(not atomic.ok and doc == original, "Invalid later node setting rolls back the complete command batch")
	var unbound = doc.duplicate(true)
	Model.entity(unbound.nodes, "run").erase("clipAssetId")
	var needed = Graph.evaluate(unbound, 0.0, {"speed":6.0})
	check(not needed.ok and needed.error.code == "MISSING_CLIP", "An unbound clip fails when it contributes to the output")
	configured = Model.preview_commands(doc, [{"op":"asset_set_settings","clip_id":"clip:walk","values":{"range_start":10,"range_end":50}}, {"op":"set_node","node_id":"walk","values":{"phase_offset":0.25}}])
	check(Graph.evaluate(configured.document, 0.0, {}, "walk").samples.walk.frame == 20.0, "Clip phase is measured within the selected work range")
	print("GRAPH RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
