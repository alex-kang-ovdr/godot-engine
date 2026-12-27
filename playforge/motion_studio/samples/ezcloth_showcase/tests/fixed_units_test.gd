extends SceneTree

const SimGraphs = preload("res://scripts/sim_graphs.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var pack := OS.get_environment("SHOGUN_PCK")
	if not pack.is_empty() and not ProjectSettings.load_resource_pack(pack, false):
		push_error("Failed loading SHOGUN_PCK")
		quit(1)
		return

	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	var roles := ["eve", "tachy"]
	if not pack.is_empty(): roles.append("shogun")
	for role in roles:
		lab.load_actor(role)
		var graphs = lab.sim_graphs
		var view_mode: int = lab.view_mode
		var part_view: int = graphs.part_view
		var editor: Dictionary = graphs.editor_graphs(lab)
		assert(editor.size() == graphs.labels.size(), role + " editor graph part count")
		for id in graphs.labels:
			assert(editor.has(id), role + " editor graph missing " + id)
			assert(float(editor[id].fixed_span_cm) > 0.0, role + " non-positive span for " + id)

		for id in graphs.labels:
			assert(graphs.change(lab, "ez_fixed_cm_set", {"part":id,"value":3.5}), role + " cm edit " + id)
			assert(is_equal_approx(float(graphs.data[id].fixed_cm), 3.5), role + " cm value " + id)
			assert(not graphs.overrides[id].has("fixed_pct"), role + " cm edit leaves percent active " + id)
			assert(graphs.part_view == part_view and lab.view_mode == view_mode, role + " cm edit changed view " + id)
		assert(graphs.dirty, role + " cm edits mark profile dirty")

		var saved: String = graphs.profile_json()
		var saved_graphs: Dictionary = JSON.parse_string(saved)
		for id in graphs.labels:
			assert(saved_graphs[id].has("fixed_cm") and is_equal_approx(float(saved_graphs[id].fixed_cm), 3.5), role + " cm save " + id)
			assert(not saved_graphs[id].has("fixed_pct"), role + " saved both units " + id)
			assert(not saved_graphs[id].has("fixed_span_cm"), role + " serialized derived span " + id)
		graphs.mark_saved()
		assert(not graphs.dirty, role + " mark saved")

		for id in graphs.labels:
			assert(graphs.change(lab, "ez_fixed_pct_set", {"part":id,"value":25.0}), role + " percent edit " + id)
			assert(is_equal_approx(float(graphs.data[id].fixed_pct), 25.0), role + " percent value " + id)
			assert(graphs.data[id].fixed_cm == null and not graphs.overrides[id].has("fixed_cm"), role + " percent edit leaves cm active " + id)
			assert(graphs.part_view == part_view and lab.view_mode == view_mode, role + " percent edit changed view " + id)
		graphs.restore(lab, saved)
		assert(not graphs.dirty, role + " restored profile clean")
		for id in graphs.labels:
			assert(is_equal_approx(float(graphs.data[id].fixed_cm), 3.5), role + " restored cm " + id)
			assert(graphs.data[id].fixed_pct == 0.0, role + " restore clears percent " + id)

		if role == "eve" and graphs.labels.has("tie"):
			var band_cm: float = lab.tie.PITCH * lab.tie.BANDS * 100.0 / lab.tie.BANDS
			assert(is_equal_approx(float(editor.tie.fixed_span_cm), lab.tie.PITCH * lab.tie.BANDS * 100.0), "tie span is actual full length")
			assert(is_equal_approx(band_cm, 2.0), "tie row pitch in centimetres")
			var tie_curves: Dictionary = graphs.overrides.tie
			assert(SimGraphs.fixed(tie_curves, 1.0 / lab.tie.BANDS, band_cm), "3.5 cm includes the first tie row")
			assert(not SimGraphs.fixed(tie_curves, 2.0 / lab.tie.BANDS, band_cm * 2.0), "3.5 cm excludes the next tie row")

		var old_part: String = graphs.labels.keys()[0]
		assert(graphs.change(lab, "ez_curve_reset", {"part":"all","graph":"all"}), role + " clear before legacy restore")
		var old_profile := {old_part:{"base":{"points":[{"x":0.0,"y":1.0},{"x":0.5,"y":1.0},{"x":1.0,"y":0.0}]}}}
		graphs.restore(lab, JSON.stringify(old_profile))
		assert(is_equal_approx(float(graphs.data[old_part].fixed_pct), 50.0), role + " legacy base pin migration")
		assert(graphs.data[old_part].fixed_cm == null and not graphs.overrides[old_part].has("fixed_cm"), role + " legacy profile remains percent based")
		graphs.restore(lab, saved)
		assert(not graphs.dirty and graphs.part_view == part_view and lab.view_mode == view_mode, role + " restore preserves view and clean state")
		print("PASS fixed units ", role, " parts=", graphs.labels.size())

	lab.free()
	quit(0)
