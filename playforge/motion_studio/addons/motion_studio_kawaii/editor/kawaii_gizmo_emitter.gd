@tool
extends RefCounted

# 3D Viewport gizmo & bone-tag emitter owned by optional `motion_studio_kawaii` addon.
# Draws Sphere/Capsule/TaperedCapsule/Box/Planar colliders, SyncBone lines/attenuation spheres,
# and XPBD BoneConstraints / Sibling Net links using Core HatViewportCamera debug helpers.

const KawaiiModScript := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")

static func find_modifier(rig: Skeleton3D) -> Node:
	if not is_instance_valid(rig):
		return null
	for child in rig.get_children():
		if child.get_script() == KawaiiModScript or child.has_method("get_debug_chain_info"):
			return child
	return null

static func get_bone_tags(rig: Skeleton3D) -> Dictionary:
	var kmod := find_modifier(rig)
	if kmod == null:
		return {}
	return kmod.call("get_debug_chain_info")

static func emit_gizmos(vp_cam, _actor: Node3D, rig: Skeleton3D, overlays: Dictionary, is_xray: bool) -> bool:
	var kmod := find_modifier(rig)
	if kmod == null or not is_instance_valid(rig):
		return false
	if not (bool(overlays.get("kawaii_colliders", false)) or is_xray):
		return false
	var info: Dictionary = kmod.call("get_debug_chain_info")
	var skel_global := rig.global_transform
	for lim in info.get("limits", []):
		if lim is Dictionary:
			_draw_collider(vp_cam, skel_global, lim)
	for sl in info.get("sync_links", []):
		if sl is Dictionary:
			var sp := skel_global * Vector3(sl.get("source_pos", Vector3.ZERO))
			var tp := skel_global * Vector3(sl.get("target_pos", Vector3.ZERO))
			vp_cam.draw_debug_line(sp, tp, Color("06b6d4"))
			vp_cam.draw_debug_diamond(sp, 0.024, Color("67e8f9"))
			if bool(sl.get("enable_attenuation", false)):
				var ir := float(sl.get("inner_radius", 0.0))
				var orad := float(sl.get("outer_radius", 0.0))
				if ir > 0.001:
					vp_cam.draw_debug_circle(sp, Vector3.RIGHT, Vector3.UP, ir, Color("67e8f9"), 16)
					vp_cam.draw_debug_circle(sp, Vector3.RIGHT, Vector3.FORWARD, ir, Color("67e8f9"), 16)
				if orad > 0.001:
					vp_cam.draw_debug_circle(sp, Vector3.RIGHT, Vector3.UP, orad, Color("0891b2"), 16)
					vp_cam.draw_debug_circle(sp, Vector3.RIGHT, Vector3.FORWARD, orad, Color("0891b2"), 16)
	for cl in info.get("constraint_links", []):
		if cl is Dictionary:
			var p1 := skel_global * Vector3(cl.get("pos1", Vector3.ZERO))
			var p2 := skel_global * Vector3(cl.get("pos2", Vector3.ZERO))
			var net_col := Color("a3e635") if bool(cl.get("is_dummy", false)) else Color("4ade80")
			vp_cam.draw_debug_line(p1, p2, net_col)
	return true

static func _draw_collider(vp_cam, skel_global: Transform3D, lim: Dictionary) -> void:
	var ltype: String = str(lim.get("type", "Sphere"))
	var world_xf := skel_global * Transform3D(Basis(lim.get("basis", Basis.IDENTITY)), Vector3(lim.get("origin", Vector3.ZERO)))
	var b := world_xf.basis.orthonormalized()
	var c := world_xf.origin
	if ltype == "Sphere":
		var r := float(lim.get("radius", 0.05))
		var col := Color("fb923c") if str(lim.get("limit_type", "Outer")) == "Outer" else Color("a855f7")
		vp_cam.draw_debug_circle(c, b.x, b.y, r, col, 16)
		vp_cam.draw_debug_circle(c, b.y, b.z, r, col, 16)
		vp_cam.draw_debug_circle(c, b.z, b.x, r, col, 16)
	elif ltype == "Capsule":
		var r := float(lim.get("radius", 0.05))
		var half_l := float(lim.get("length", 0.10)) * 0.5
		var top := c + b.y * half_l
		var bot := c - b.y * half_l
		var col := Color("38bdf8")
		vp_cam.draw_debug_circle(top, b.x, b.z, r, col, 14)
		vp_cam.draw_debug_circle(bot, b.x, b.z, r, col, 14)
		vp_cam.draw_debug_line(top + b.x * r, bot + b.x * r, col)
		vp_cam.draw_debug_line(top - b.x * r, bot - b.x * r, col)
		vp_cam.draw_debug_line(top + b.z * r, bot + b.z * r, col)
		vp_cam.draw_debug_line(top - b.z * r, bot - b.z * r, col)
	elif ltype == "TaperedCapsule":
		var r0 := maxf(0.0, float(lim.get("radius0", 0.05)))
		var r1 := maxf(0.0, float(lim.get("radius1", 0.03)))
		var length := maxf(0.0, float(lim.get("length", 0.10)))
		var half_l := length * 0.5
		var col := Color("22d3ee")
		if length <= absf(r0 - r1) + 1.0e-5:
			var fc := c + (b.y * half_l if r0 >= r1 else -b.y * half_l)
			var fr := maxf(r0, r1)
			vp_cam.draw_debug_circle(fc, b.x, b.y, fr, col, 16)
			vp_cam.draw_debug_circle(fc, b.y, b.z, fr, col, 16)
			vp_cam.draw_debug_circle(fc, b.z, b.x, fr, col, 16)
		else:
			var top := c + b.y * half_l
			var bot := c - b.y * half_l
			vp_cam.draw_debug_circle(top, b.x, b.z, r0, col, 16)
			vp_cam.draw_debug_circle(top, b.x, b.y, r0, col, 14)
			vp_cam.draw_debug_circle(top, b.z, b.y, r0, col, 14)
			vp_cam.draw_debug_circle(bot, b.x, b.z, r1, col, 16)
			vp_cam.draw_debug_circle(bot, b.x, b.y, r1, col, 14)
			vp_cam.draw_debug_circle(bot, b.z, b.y, r1, col, 14)
			vp_cam.draw_debug_line(top + b.x * r0, bot + b.x * r1, col)
			vp_cam.draw_debug_line(top - b.x * r0, bot - b.x * r1, col)
			vp_cam.draw_debug_line(top + b.z * r0, bot + b.z * r1, col)
			vp_cam.draw_debug_line(top - b.z * r0, bot - b.z * r1, col)
	elif ltype == "Box":
		var ext := Vector3(lim.get("extent", Vector3(0.05, 0.05, 0.05)))
		var col := Color("facc15")
		var corners: Array[Vector3] = []
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				for sz in [-1.0, 1.0]:
					corners.append(world_xf * Vector3(sx * ext.x, sy * ext.y, sz * ext.z))
		for pair in [[0,1],[2,3],[4,5],[6,7],[0,2],[1,3],[4,6],[5,7],[0,4],[1,5],[2,6],[3,7]]:
			vp_cam.draw_debug_line(corners[pair[0]], corners[pair[1]], col)
	elif ltype == "Planar":
		var col := Color("34d399")
		var s := 0.22
		var p0 := c + (-b.x - b.z) * s
		var p1 := c + (b.x - b.z) * s
		var p2 := c + (b.x + b.z) * s
		var p3 := c + (-b.x + b.z) * s
		vp_cam.draw_debug_line(p0, p1, col)
		vp_cam.draw_debug_line(p1, p2, col)
		vp_cam.draw_debug_line(p2, p3, col)
		vp_cam.draw_debug_line(p3, p0, col)
		vp_cam.draw_debug_line(c, c + b.y * 0.14, Color("86efac"))
