extends SceneTree

const Singles = preload("res://examples/tennis/singles.gd")

func _initialize():
	if not Singles.Ball.available():
		printerr("BallSimulator unavailable")
		quit(1)
		return
	var rules := Singles.new()
	rules.compare = true
	var peak := 0.0
	var landing := 0.0
	var mismatches := 0
	var count := 0
	var results := {}
	for side in [-1,1]:
		for x in [-3.7,-1.0,0.0,2.5]:
			for spin in [-650,0,180,820]:
				for ticks in [45,55,66,80,126]:
					for length in [5.5,9.2,12.5]:
						var serve: bool = length==5.5
						var start := Vector3(1.4,2.65 if serve else .95,11.6)*Vector3(side,1,side)
						var target := Vector3(x,Singles.R,-side*length)
						var shot := rules.shoot(start,target,ticks,spin,serve)
						count += 1
						peak = maxf(peak,shot.max_cm)
						landing = maxf(landing,shot.land_cm)
						results[shot.result] = results.get(shot.result,0)+1
						if not shot.same:
							mismatches += 1
							if mismatches<5: print("Mismatch ",start," ",target," ",ticks," ",spin," ",shot.land," ",shot.path.size()," ",shot.alternate.size()," ",shot.max_cm)
	print("A/B shots ",count," results ",results," max cm ",peak," landing cm ",landing," mismatches ",mismatches)
	quit(0 if mismatches==0 and peak<.2 and landing<.05 else 1)
