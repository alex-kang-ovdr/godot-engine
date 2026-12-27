extends SceneTree

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

func _initialize() -> void:
	var points := PackedVector3Array([Vector3.ZERO, Vector3(0.08,0,0), Vector3(0,0.08,0)])
	var centers := [(points[1]+points[2])/3.0, points[1]/2.0]
	for mode in ["centroid","edge","off","triangle"]:
		for n in 2:
			var cloth := Cloth.new()
			var shape := {"type":"sphere","radius":0.001,"transform":Transform3D(Basis.IDENTITY,centers[n])}
			var settings := {"gravity":{"z":0.0},"particleRadius":0.1,"virtualCollisionMode":mode,"colliders":[shape]}
			if not cloth.configure(points,PackedInt32Array([0,1,2]),PackedFloat32Array([1,1,1]),settings):
				push_error("Could not configure " + mode)
				quit(1)
				return
			for reset in [true,false]:
				cloth.solver.advance(points,PackedVector4Array(),Transform3D.IDENTITY,Vector3.ZERO,1.0/60.0,reset)
			var count: int = cloth.solver.read_spring_counts().virtual_points
			var hit: bool = cloth.solver.get_collision_stats().virtual_contacts > 0
			var expected: bool = mode == "triangle" or mode == ["centroid","edge"][n]
			if count != {"centroid":1,"edge":3,"off":0,"triangle":4}[mode] or hit != expected:
				push_error("%s probe %d count=%d hit=%s" % [mode,n,count,hit])
				quit(1)
				return
	print("PASS isolated centroid, edge, particles and combined contacts")
	quit(0)
