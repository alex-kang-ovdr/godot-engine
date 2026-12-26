extends SceneTree
## Tie-only CPU benchmark. Run headless with -s res://tests/tie_physics_bench.gd.
## No rendering, character updates, cutting, repair or mesh uploads in the timed region.
const Tie = preload("res://scripts/tie_cut.gd")
const Ten = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const TieTen = preload("res://scripts/tie_ten.gd")
const N := 1200
const WARM := 180
var tie := Tie.new()
var rest := PackedVector3Array()
var indices := PackedInt32Array()

func _initialize() -> void:
	for i in 13:
		var y := Tie.TOP - Tie.PITCH*i
		var p := Vector3(-0.006 if i == 0 else 0.0, y, Tie.DEPTH[i])
		tie._rest.append(p)
		for col in [-1,0,1]:
			rest.append(p + Vector3.RIGHT * 0.024 * col)
	for half_cut in [false,true]:
		rest.resize(39)
		indices = Ten.grid_indices(3,13)
		if half_cut:
			# Duplicate the left edge of row 6 below the slit. Centre and right stay linked.
			rest.append(rest[18])
			for j in range(6*12,indices.size()):
				if indices[j] == 18: indices[j] = 39
		for rate in [60,120]:
			if not measure(rate, half_cut):
				push_error("Invalid tie simulation")
				quit(1)
				return
	quit()

func measure(rate:int, half_cut:bool) -> bool:
	tie.partial_row = 6 if half_cut else -1
	tie.partial_fraction = 0.5 if half_cut else 0.0
	var cloth := TieTen.new()
	if not cloth.setup(rest,indices,rate): return false
	if cloth.settings.particleRadius != 0.0 or cloth.settings.has("collisionRadiiCm"): return false
	if cloth.settings.bendStiffness != TieTen.BEND_STIFFNESS: return false
	for i in range(3, rest.size()):
		var depth := clampf((Tie.TOP-rest[i].y)/(Tie.PITCH*Tie.BANDS),0,1)
		if not is_equal_approx(cloth.settings.travelCm[i], lerpf(TieTen.ROOT_TRAVEL_CM,TieTen.TIP_TRAVEL_CM,depth)): return false
	var planes: PackedFloat32Array = cloth.settings.constraintProfile.minNormalCm
	if planes.size() != rest.size(): return false
	for i in rest.size():
		var row := (Tie.TOP-rest[i].y)/Tie.PITCH
		var expected := lerpf(TieTen.ROOT_SLACK_CM, TieTen.MIN_NORMAL_SLACK_CM, smoothstep(2,5,row))
		if not is_equal_approx(planes[i],-expected): return false
	var counts: Dictionary = cloth.solver.read_spring_counts()
	if counts.distance != rest.size()-3 or counts.bend <= 0 or counts.get("min_normal",0) != rest.size()-3 or cloth.settings.constraintProfile.has("normalCm"):
		push_error("Expected Distance and Min Normal on free tie particles")
		return false
	var times := PackedFloat64Array()
	var peak := 0.0
	var sag := 0.0
	var inward := 0.0
	var slit := 0.0
	var total := 0.0
	for f in range(-WARM,N):
		var wind := Vector3.RIGHT * (4.0*sin(TAU*f/120.0) if f >= 0 else 0.0)
		var t := Time.get_ticks_usec()
		var force := Vector3.DOWN * 9.81 + wind
		for k in rate/60:
			if not cloth.tick(tie,force): return false
		var elapsed := Time.get_ticks_usec()-t
		var pts := cloth.points
		var tip := pts[37]
		if not tip.is_finite() or tip.distance_to(rest[37]) > 0.6: return false
		if f == -1: sag = rest[37].y-tip.y
		if f < 0: continue
		times.append(elapsed)
		total += elapsed
		peak = maxf(peak,absf(tip.x-rest[37].x))
		if half_cut: slit = maxf(slit,pts[18].distance_to(pts[39]))
		for i in range(3,pts.size()):
			var p := pts[i]
			if not p.is_finite(): return false
			# Both constraints apply to the complete connected strip without external contacts.
			if p.distance_to(cloth.reference[i]) > cloth.settings.travelCm[i]*0.01 + 0.00001: return false
			if cloth.reference[i].z-p.z > -planes[i]*0.01 + 0.00001: return false
			inward = maxf(inward,cloth.reference[i].z-p.z)
	times.sort()
	print("TIE half=%s rate=%d distance=%d min_normal=on mean_us=%.2f p50=%d p95=%d sag_mm=%.2f peak_x_mm=%.2f inward_mm=%.2f native_slit_mm=%.2f" % [half_cut, rate, counts.distance,total/N,times[N/2],times[int(N*0.95)],1000*sag,1000*peak,1000*inward,1000*slit])
	return inward > 0.0 and inward <= TieTen.MIN_NORMAL_SLACK_CM * 0.01 + 0.00001
