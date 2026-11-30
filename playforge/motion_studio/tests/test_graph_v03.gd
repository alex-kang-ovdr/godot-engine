extends SceneTree

const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const Export = preload("res://addons/playforge_motion/io/graph_export.gd")
var passed = 0
var failed = 0

func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)

func near(a: Vector3, b: Vector3, tolerance: float = 0.00001) -> bool:
	return a.distance_to(b) < tolerance

func same_pose(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size(): return false
	for id in a:
		if not b.has(id) or not near(a[id].origin, b[id].origin): return false
		for axis in range(3):
			if not near(a[id].basis[axis], b[id].basis[axis]): return false
	return true

func fixture() -> Dictionary:
	var doc = JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
	var bones = []
	for item in [["RigRoot", null, [0,0,0]], ["A", "RigRoot", [0,0,0]], ["B", "A", [1,0,0]], ["C", "B", [1,0,0]], ["Sibling", "RigRoot", [0,0,1]]]:
		bones.append({"id":item[0],"name":item[0],"parentId":item[1],"translation":item[2],"rotation":[0,0,0],"scale":[1,1,1]})
	var skeleton = {"id":"rig:ik", "name":"IK test rig", "unit":"m", "upAxis":"Y", "rotationOrder":"XYZ", "bones":bones}
	var clip = {"id":"clip:ik", "name":"IK rest", "skeletonId":"rig:ik", "fps":30, "durationFrames":60, "rangeStart":0, "rangeEnd":60, "loop":false, "rootMotion":"preserve", "tracks":{}, "source":{"kind":"generated-test"}}
	doc.animationLibrary = {"schema":Model.LIBRARY_SCHEMA, "clips":{clip.id:clip}, "skeletons":{skeleton.id:skeleton}}
	doc.nodes = [
		{"id":"clip", "type":"clip", "label":"Rest", "x":0,"y":0,"clipAssetId":clip.id},
		{"id":"ik", "type":"ik", "label":"Two-bone IK", "x":220,"y":0,"enabled":true,"weight":1.0,"ikRootBone":"A","ikMidBone":"B","ikTipBone":"C","ikTarget":[1,1,0],"ikPole":[0,0,1]},
		{"id":"output", "type":"output", "label":"Final", "x":440,"y":0}]
	doc.edges = [{"id":"e0","from":"clip","to":"ik","port":"pose"},{"id":"e1","from":"ik","to":"output","port":"pose"}]
	return doc

func lengths_preserved(pose: Dictionary, a: float = 1.0, b: float = 1.0) -> bool:
	return absf(pose.A.origin.distance_to(pose.B.origin) - a) < 0.00001 and absf(pose.B.origin.distance_to(pose.C.origin) - b) < 0.00001

func _initialize() -> void:
	var doc = fixture()
	var original = doc.duplicate(true)
	check(Model.validate_document(doc).is_empty(), "IK node schema accepts explicit chain and skeleton-space targets")
	var pose = Graph.evaluate(doc, 0.0)
	check(pose.ok and near(pose.world.C.origin, Vector3(1,1,0)), "Full-weight IK reaches a reachable target")
	check(lengths_preserved(pose.world), "IK preserves both original segment lengths")
	check(near(pose.world.B.origin, Vector3(0.5,0.5,sqrt(0.5))), "Analytic elbow agrees with independent circle-intersection geometry")
	check(pose.ik.ik.tip_distance < 0.00001 and not pose.ik.ik.clamped, "IK metadata reports actual endpoint error and reachability")
	check(pose.world.Sibling.is_equal_approx(Model.sample_pose(doc,"clip:ik",0).world.Sibling), "Unrelated skeleton branch keeps its world pose")
	check(doc == original, "IK evaluation leaves source clip, rest pose and target data unchanged")
	var mirrored = doc.duplicate(true)
	Model.entity(mirrored.nodes,"ik").ikPole = [0,0,-1]
	var opposite = Graph.evaluate(mirrored,0.0)
	check(opposite.ok and opposite.world.B.origin.z < -0.7 and near(opposite.world.C.origin,Vector3(1,1,0)), "Pole chooses the opposite bend side without moving the endpoint")
	var weighted = doc.duplicate(true)
	Model.entity(weighted.nodes,"ik").weight = 0.0
	var zero = Graph.evaluate(weighted,0.0)
	var source = Model.sample_pose(doc,"clip:ik",0)
	check(zero.ok and same_pose(zero.world,source.world), "Zero influence preserves the sampled input pose")
	Model.entity(weighted.nodes,"ik").weight = 0.5
	var half = Graph.evaluate(weighted,0.0)
	check(half.ok and lengths_preserved(half.world) and half.ik.ik.tip_distance > 0.01 and half.ik.ik.tip_distance < zero.ik.ik.tip_distance, "Half influence blends rotations while preserving lengths")
	var distant = doc.duplicate(true)
	Model.entity(distant.nodes,"ik").ikTarget = [10,0,0]
	var reach = Graph.evaluate(distant,0.0)
	check(reach.ok and reach.ik.ik.clamped and near(reach.world.C.origin,Vector3(2,0,0)), "Unreachable target clamps to total chain length without stretching")
	check(reach.diagnostics.any(func(d): return d.code == "IK_TARGET_CLAMPED"), "Unreachable target produces an explicit diagnostic")
	var folded = doc.duplicate(true)
	Model.entity(folded.nodes,"ik").ikTarget = [0,0,0]
	var fold = Graph.evaluate(folded,0.0)
	check(fold.ok and lengths_preserved(fold.world) and fold.world.C.origin.length() < 0.00001, "Target at root remains finite with a deterministic almost-folded chain")
	check(fold.diagnostics.any(func(d): return d.code == "IK_TARGET_AT_ROOT"), "Root-overlap fallback is reported")
	var collinear = doc.duplicate(true)
	Model.entity(collinear.nodes,"ik").ikPole = [3,3,0]
	var fallback = Graph.evaluate(collinear,0.0)
	check(fallback.ok and near(fallback.world.C.origin,Vector3(1,1,0)) and fallback.diagnostics.any(func(d): return d.code == "IK_POLE_FALLBACK"), "Collinear pole has a finite deterministic fallback with warning")
	var rotated = doc.duplicate(true)
	rotated.animationLibrary.skeletons["rig:ik"].bones[0].rotation = [13,-27,19]
	rotated.animationLibrary.skeletons["rig:ik"].bones[0].translation = [0.2,0.3,-0.1]
	var rotated_pose = Graph.evaluate(rotated,0.0)
	check(rotated_pose.ok and near(rotated_pose.world.C.origin,Vector3(1,1,0)) and lengths_preserved(rotated_pose.world), "Target coordinates remain in skeleton space under rotated and translated ancestors")
	var short_chain = doc.duplicate(true)
	short_chain.animationLibrary.skeletons["rig:ik"].bones[2].translation = [0.25,0,0]
	Model.entity(short_chain.nodes,"ik").ikTarget = [0.1,0,0]
	var short_pose = Graph.evaluate(short_chain,0.0)
	check(short_pose.ok and lengths_preserved(short_pose.world,0.25,1.0) and absf(short_pose.world.C.origin.length()-0.75) < 0.00001, "Too-near target clamps to the unequal chain's minimum reach")
	var scaled = doc.duplicate(true)
	scaled.animationLibrary.skeletons["rig:ik"].bones[0].scale = [1.2,1,1]
	var bad_scale = Graph.evaluate(scaled,0.0)
	check(not bad_scale.ok and bad_scale.error.code == "IK_UNSUPPORTED_SCALE" and bad_scale.world.is_empty(), "Non-unit ancestor scale fails explicitly and returns no stale pose")
	scaled.animationLibrary.skeletons["rig:ik"].bones[0].scale = [1,1,1]
	scaled.animationLibrary.skeletons["rig:ik"].bones[2].scale = [2,2,2]
	check(not Graph.evaluate(scaled,0.0).ok, "Uniform non-unit chain scale is also rejected")
	Model.entity(scaled.nodes,"ik").enabled = false
	check(Graph.evaluate(scaled,0.0).ok, "Disabled IK bypasses unsupported scale without solving")
	var degenerate = doc.duplicate(true)
	degenerate.animationLibrary.skeletons["rig:ik"].bones[2].translation = [0,0,0]
	var zero_length = Graph.evaluate(degenerate,0.0)
	check(not zero_length.ok and zero_length.error.code == "IK_ZERO_LENGTH", "Zero-length segment is rejected before quaternion construction")
	var invalid_chain = doc.duplicate(true)
	Model.entity(invalid_chain.nodes,"ik").ikMidBone = "Sibling"
	check(not Graph.evaluate(invalid_chain,0.0).ok, "Disconnected chain IDs are rejected")
	var invalid_target = doc.duplicate(true)
	Model.entity(invalid_target.nodes,"ik").ikTarget = [NAN,0,0]
	check(not Graph.evaluate(invalid_target,0.0).ok, "Non-finite IK target is rejected at the public validation boundary")
	var changed = Model.preview_commands(doc,[{"op":"set_node","node_id":"ik","values":{"ik_target":[0.5,1,0],"ik_pole":[0,0,-1],"weight":0.8}}])
	check(changed.ok and doc == original, "IK target edits use the same atomic semantic node command")
	check(not Model.preview_commands(doc,[{"op":"set_node","node_id":"clip","values":{"ik_target":[1,1,0]}}]).ok, "IK settings cannot be attached to unrelated node types")
	check(not Model.preview_commands(doc,[{"op":"set_node","node_id":"ik","values":{"weight":2}}]).ok, "Invalid IK influence is rejected")
	var prepared = Graph.prepare(doc)
	check(prepared.ok and prepared.output_id == "output" and prepared.program.get_source_hash().length()==64, "Prepare owns a validated snapshot and reproducible source hash")
	var program = prepared.program
	var compiled = program.evaluate(0.0)
	check(compiled.ok and same_pose(compiled.world,pose.world), "Prepared sampling agrees with fully validated public evaluation")
	check(program._snapshot.is_read_only() and program._snapshot.nodes.is_read_only() and program._snapshot.animationLibrary.clips["clip:ik"].tracks.is_read_only(), "Prepared snapshot is recursively read-only")
	Model.entity(doc.nodes,"ik").ikTarget = [1,-1,0]
	check(near(program.evaluate(0.0).world.C.origin,Vector3(1,1,0)) and near(Graph.evaluate(doc,0.0).world.C.origin,Vector3(1,-1,0)), "Mutating caller's source cannot change the prepared program")
	compiled.locals.A.rotation[0] = 99
	compiled.skeleton.bones[0].translation[0] = 500
	compiled.ik.ik.target[0] = 500
	compiled.parameters.speed = 6
	var parameters = program.get_parameters()
	parameters.speed = 0
	check(same_pose(program.evaluate(0.0).world,pose.world), "Returned locals, rig, IK metadata and parameter copies cannot mutate prepared state")
	check(not program.evaluate(-1).ok and not program.evaluate(0.0,{"speed":INF}).ok, "Prepared sampling still validates time and dynamic parameters")
	check(not Graph.prepare({},"output").ok and not Graph.prepare(original,"missing").ok, "Preparation rejects invalid documents and missing output selection")
	var broken = original.duplicate(true)
	broken.animationLibrary.clips["clip:ik"].durationFrames = -1
	check(not Graph.evaluate(broken,0).ok and program.evaluate(0).ok, "Public evaluate never bypasses document validation")
	var baked = Export.bake(original,{"duration_frames":4,"clip_id":"clip:ik_baked","name":"IK_Baked"})
	check(baked.ok and baked.report.scalar_keys==225, "Solved IK result bakes into editable canonical keys")
	if baked.ok:
		var baked_doc = original.duplicate(true)
		baked_doc.animationLibrary.clips[baked.clip.id] = baked.clip
		check(same_pose(Model.sample_pose(baked_doc,baked.clip.id,0,true).world,pose.world), "Baked IK keys reproduce the solved skeleton pose")
	var saved = Export.save_scene(original,"user://playforge_ik_v03.tscn",{"duration_frames":4,"name":"IK_Baked"})
	check(saved.ok and saved.report.saved_pose_verification.bone_samples==25, "Native graph scene reload verifies actual IK output at every baked sample")
	print("GRAPH V03 RESULT: %d/%d passed" % [passed,passed+failed])
	quit(0 if failed == 0 else 1)
