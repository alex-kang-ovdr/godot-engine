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
		p.z += tie._lift(y)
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
	var counts: Dictionary = cloth.solver.read_spring_counts()
	if counts.distance != 0 or cloth.settings.constraintProfile.has("normalCm"):
		push_error("Tie Distance or Min Normal active")
		return false
	var times := PackedFloat64Array()
	var peak := 0.0
	var sag := 0.0
	var penetration := 0.0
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
			var u := clampf((Tie.TOP-p.y)/Tie.PITCH,0,12)
			var j := mini(floori(u),11)
			var limit := lerpf(Tie.DEPTH[j],Tie.DEPTH[j+1],u-j)+tie._lift(p.y)
			limit += minf(0.018,absf(p.x)*0.38)*smoothstep(1.16,1.26,p.y)
			penetration = maxf(penetration,limit-p.z)
	times.sort()
	print("TIE half=%s rate=%d distance=%d min_normal=off mean_us=%.2f p50=%d p95=%d sag_mm=%.2f peak_x_mm=%.2f penetration_mm=%.2f native_slit_mm=%.2f" % [half_cut, rate, counts.distance,total/N,times[N/2],times[int(N*0.95)],1000*sag,1000*peak,1000*penetration,1000*slit])
	return true
