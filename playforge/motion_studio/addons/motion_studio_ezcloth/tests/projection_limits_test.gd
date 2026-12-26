extends SceneTree

const Cloth = preload("../runtime/cloth.gd")
const DT := 1.0 / 60.0

func _initialize() -> void:
	if not _run():
		push_error("Sparse projection, pin, history or input validation mismatch")
		quit(1)
		return
	print("PASS sparse projection, pin, history and invalid remap")
	quit()

func _run() -> bool:
	var cloth := Cloth.new()
	var rest := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.DOWN, Vector3(1,-1,0)])
	var cfg := {"sourceMotion":true, "constraintProfile":{"links":PackedFloat32Array()}}
	if not cloth.configure(rest, Cloth.grid_indices(2,2), PackedFloat32Array([0,0,1,1]), cfg): return false
	var solver = cloth.solver
	var empty := PackedVector4Array()
	var ids := PackedInt32Array([3,2,1,0])
	var plane := PackedVector4Array([Vector4(0,0,1,0)])
	var radius := PackedFloat32Array([0.02])
	if not solver.set_projection_limits(PackedInt32Array([2]), radius, plane): return false
	if solver.set_projection_limits(PackedInt32Array([4]), radius, plane): return false
	if solver.advance(rest,empty,Transform3D.IDENTITY,Vector3.ZERO,DT,true).size() != 4: return false
	var contacts := PackedVector3Array([Vector3(1,-1,0.2), Vector3(0.1,-1,-0.1), Vector3.UP, Vector3.UP])
	var out: PackedVector3Array = solver.finish_projection(contacts,ids)
	if out.size()!=4 or out[0]!=rest[0] or out[1]!=rest[1]: return false
	if not out[2].is_equal_approx(Vector3(0.02,-1,0)) or out[3]!=contacts[0]: return false
	if not solver.finish_projection(rest,PackedInt32Array([0,1,2,4])).is_empty(): return false
	var next: PackedVector3Array = solver.advance(rest,empty,Transform3D.IDENTITY,Vector3.ZERO,DT,false)
	return next.size()==4 and next[2].is_equal_approx(out[2]) and next[3].is_equal_approx(out[3])
