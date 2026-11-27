extends SceneTree
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const Export = preload("res://addons/playforge_motion/io/graph_export.gd")
func _initialize() -> void:
 var doc=JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
 var dense=Export.bake(doc,{"clip_id":"clip:dense_benchmark","name":"Dense_Benchmark","duration_frames":60,"parameters":{"speed":3.4}})
 if not dense.ok: print("BENCHMARK ERROR: "+JSON.stringify(dense));quit(1);return
 doc.animationLibrary.clips[dense.clip.id]=dense.clip
 var result={"engine":Engine.get_version_info().string,"source_clips":doc.animationLibrary.clips.size(),"dense_keys":dense.report.scalar_keys,"bones":dense.report.bone_count,"samples":24}
 var check=Graph.evaluate(doc,0.0,{"speed":3.4})
 if not check.ok: print("BENCHMARK ERROR: "+JSON.stringify(check));quit(1);return
 var started=Time.get_ticks_usec()
 for index in range(24): check=Graph.evaluate(doc,float(index)/30.0,{"speed":3.4})
 result.public_evaluate_mean_ms=(Time.get_ticks_usec()-started)/24000.0
 result.final_pose_bones=check.world.size()
 var graph_runtime = Graph.new()
 if graph_runtime.has_method("prepare"):
  started=Time.get_ticks_usec()
  var prepared=graph_runtime.call("prepare",doc)
  result.prepare_ms=(Time.get_ticks_usec()-started)/1000.0
  if not prepared.ok: print("BENCHMARK ERROR: "+JSON.stringify(prepared));quit(1);return
  result.source_document_hash_scheme=prepared.get("source_document_hash_scheme","legacy-godot-variant-json")
  started=Time.get_ticks_usec()
  for index in range(24): check=prepared.program.evaluate(float(index)/30.0,{"speed":3.4})
  result.prepared_evaluate_mean_ms=(Time.get_ticks_usec()-started)/24000.0
 var options={"duration_frames":60,"clip_id":"clip:benchmark_result","name":"Graph_Benchmark","parameters":{"speed":3.4}}
 started=Time.get_ticks_usec()
 var baked=Export.bake(doc,options)
 result.bake_ms=(Time.get_ticks_usec()-started)/1000.0
 result.bake_ok=baked.ok
 started=Time.get_ticks_usec()
 var saved=Export.save_scene(doc,"user://graph_benchmark_v03.tscn",options)
 result.scene_ms=(Time.get_ticks_usec()-started)/1000.0
 result.scene_ok=saved.ok
 result.verified_bone_frames=saved.get("report",{}).get("saved_pose_verification",{}).get("bone_samples",0)
 print("GRAPH BENCHMARK: "+JSON.stringify(result))
 quit(0 if baked.ok and saved.ok else 1)
