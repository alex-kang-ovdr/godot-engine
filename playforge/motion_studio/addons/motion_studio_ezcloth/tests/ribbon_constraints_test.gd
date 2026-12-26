extends SceneTree

const Cloth = preload("../runtime/cloth.gd")

func _initialize() -> void:
	if not Cloth.available() or not _check():
		push_error("Ribbon cone, contact, pair separation or validation failure")
		quit(1)
		return
	print("PASS ribbon constraints")
	quit()

func _check() -> bool:
	var pass_solver = ClassDB.instantiate("EzClothRibbonConstraints")
	var rest := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.RIGHT*2, Vector3.UP])
	var mass := PackedFloat32Array([0,1,1,1])
	var radii := PackedFloat32Array([0,0,0,1.5])
	var mask := PackedByteArray([0,0,1,0])
	if not pass_solver.configure(rest,mass,Vector3.ZERO,radii,mask): return false
	var ids := PackedInt32Array([0,1,2])
	if not pass_solver.add_rail(ids,PackedFloat32Array([0,0]),1): return false
	if pass_solver.add_rail(PackedInt32Array([0,4]),PackedFloat32Array([1]),0): return false
	var p := PackedVector3Array([Vector3.UP,Vector3.UP,Vector3.UP*2,Vector3.UP])
	var contacts := PackedVector4Array([Vector4(1.9,-1,0,0.3),Vector4(1.9,1,0,0)])
	var out: PackedVector3Array = pass_solver.project(p,contacts)
	if out.size()!=4 or out[0]!=rest[0] or not out[1].is_equal_approx(rest[1]): return false
	if not out[2].is_equal_approx(Vector3(2.2,0,0)) or not out[3].is_equal_approx(Vector3.UP*1.5): return false
	if not pass_solver.project(p,PackedVector4Array([contacts[0]])).is_empty(): return false
	if not pass_solver.configure(rest,mass,Vector3.ZERO,radii,mask): return false
	if not pass_solver.set_pairs(PackedInt32Array([0,1,2,3]),PackedVector4Array([Vector4(1,0,0,0.2)])): return false
	p.fill(Vector3.ZERO)
	out = pass_solver.project(p,PackedVector4Array())
	return out.size()==4 and out[0]==Vector3.ZERO and out[1].x<0 and out[2].x>0
