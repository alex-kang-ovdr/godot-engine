"""Build self-contained ODA_Nutty/rig.glb with all 15 RallyPlayer tennis clips retargeted.

Run with Blender 4.3+:
  blender --background --python tools/build_oda_tennis_rig.py
"""
import json
import math
import os
import struct
import sys

import bpy
import mathutils
from mathutils import Matrix, Quaternion, Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_DIR = os.path.dirname(SCRIPT_DIR)
RALLY_DIR = os.path.join(PROJECT_DIR, ".local-assets", "RallyPlayer")
OUT_DIR = os.path.join(PROJECT_DIR, ".local-assets", "ODA_Nutty")
OUT_GLB = os.path.join(OUT_DIR, "rig.glb")
FBX_PATH = r"C:\Users\taru0\Downloads\SKM_PC_ODA_Nutty001.fbx"

# Exact semantic mapping from 19-bone ODA skeleton -> 58-bone RallyPlayer (Bip001) skeleton.
BONE_MAP = {
    "LowerTorso": "Bip001 Pelvis",
    "UpperTorso01": "Bip001 Spine",
    "UpperTorso02": "Bip001 Spine2",
    "Neck": "Bip001 Neck",
    "Head": "Bip001 Head",
    "LeftClavicle": "Bip001 L Clavicle",
    "LeftUpperArm": "Bip001 L UpperArm",
    "LeftLowerArm": "Bip001 L Forearm",
    "LeftHand": "Bip001 L Hand",
    "RightClavicle": "Bip001 R Clavicle",
    "RightUpperArm": "Bip001 R UpperArm",
    "RightLowerArm": "Bip001 R Forearm",
    "RightHand": "Bip001 R Hand",
    "LeftUpperLeg": "Bip001 L Thigh",
    "LeftLowerLeg": "Bip001 L Calf",
    "LeftFoot": "Bip001 L Foot",
    "RightUpperLeg": "Bip001 R Thigh",
    "RightLowerLeg": "Bip001 R Calf",
    "RightFoot": "Bip001 R Foot",
}

# Limb child references used to compute rest-pose A-pose alignment between ODA and RallyPlayer.
LIMB_CHILD_MAP = {
    "LeftUpperArm": ("LeftLowerArm", "Bip001 L Forearm"),
    "LeftLowerArm": ("LeftHand", "Bip001 L Hand"),
    "RightUpperArm": ("RightLowerArm", "Bip001 R Forearm"),
    "RightLowerArm": ("RightHand", "Bip001 R Hand"),
    "LeftUpperLeg": ("LeftLowerLeg", "Bip001 L Calf"),
    "LeftLowerLeg": ("LeftFoot", "Bip001 L Foot"),
    "RightUpperLeg": ("RightLowerLeg", "Bip001 R Calf"),
    "RightLowerLeg": ("RightFoot", "Bip001 R Foot"),
}

# RallyPlayer (3dsMax/Havok) faces -Y in Havok Z-up space, and Godot renders it via
# model.basis = Basis(LEFT, BACK, UP).inverse() -> (-x_h, z_h, y_h), which faces -Z in Godot.
# Blender glTF export (+Y up) maps Blender (x_b, y_b, z_b) -> glTF/Godot (x_b, z_b, -y_b).
# Therefore, to face -Z in Godot, both ODA_Nutty and retargeted RallyPlayer data must face +Y
# in Blender Z-up space (Left = -X, Right = +X, Forward = +Y, Up = +Z) -> Rz(180 deg).
HAVOK_TO_BLENDER_Q = Quaternion((0.0, 0.0, 0.0, 1.0))  # 180 deg around Z: (-x_h, -y_h, z_h)


def _q_from_xyzw(q_xyzw):
    x, y, z, w = q_xyzw
    q = Quaternion((w, x, y, z))
    if q.magnitude < 1e-8:
        return Quaternion((1.0, 0.0, 0.0, 0.0))
    return q.normalized()


def _compute_rally_global(bones_meta, local_transforms):
    """Compute global (pos: Vector, rot: Quaternion) in Blender Z-up space (+Y forward, -X left)."""
    globals_list = [None] * len(bones_meta)
    for i, bm in enumerate(bones_meta):
        p = int(bm["parent"])
        lt, lq = local_transforms[i]
        if p < 0:
            # Apply Rz(180) from Havok space to Blender space
            wt = HAVOK_TO_BLENDER_Q @ lt
            wq = (HAVOK_TO_BLENDER_Q @ lq).normalized()
        else:
            pt, pq = globals_list[p]
            wt = pt + (pq @ lt)
            wq = (pq @ lq).normalized()
        globals_list[i] = (wt, wq)
    return globals_list


def _srgb_to_linear(c):
    return tuple((v ** 2.2) for v in c[:3]) + (1.0,)


def _make_pbr_mat(name, srgb, rough=0.55, metal=0.0):
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name=name)
    lin = _srgb_to_linear(srgb)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Base Color"].default_value = lin
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    mat.diffuse_color = lin
    return mat


def _style_oda_materials():
    """Apply crisp Overdare ODA Tennis kit PBR materials (linear-corrected) per body part."""
    m_skin = _make_pbr_mat("ODA_Skin", (0.94, 0.74, 0.58), rough=0.62, metal=0.0)
    m_jersey = _make_pbr_mat("ODA_Tennis_Jersey", (0.12, 0.68, 0.92), rough=0.48, metal=0.04)
    m_shorts = _make_pbr_mat("ODA_Tennis_Shorts", (0.14, 0.20, 0.34), rough=0.58, metal=0.04)
    m_shoe = _make_pbr_mat("ODA_Tennis_Shoe", (0.92, 0.96, 0.35), rough=0.42, metal=0.05)  # Lime tennis shoes
    part_map = {
        "Head_Geo": m_skin,
        "UpperTorso_Geo": m_jersey,
        "LowerTorso_Geo": m_shorts,
        "LeftUpperArm_Geo": m_jersey,
        "RightUpperArm_Geo": m_jersey,
        "LeftLowerArm_Geo": m_skin,
        "RightLowerArm_Geo": m_skin,
        "LeftHand_Geo": m_skin,
        "RightHand_Geo": m_skin,
        "LeftUpperLeg_Geo": m_shorts,
        "RightUpperLeg_Geo": m_shorts,
        "LeftLowerLeg_Geo": m_skin,
        "RightLowerLeg_Geo": m_skin,
        "LeftFoot_Geo": m_shoe,
        "RightFoot_Geo": m_shoe,
    }
    for obj in bpy.data.objects:
        if obj.type == "MESH" and obj.name in part_map:
            obj.data.materials.clear()
            obj.data.materials.append(part_map[obj.name])


def _setup_oda_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=FBX_PATH)

    # Remove dummy FBX actions & unused empties
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)
    arm = None
    meshes = []
    for obj in list(bpy.data.objects):
        if obj.type == "ARMATURE":
            arm = obj
        elif obj.type == "MESH":
            meshes.append(obj)
        else:
            bpy.data.objects.remove(obj, do_unlink=True)
    assert arm is not None, "Armature not found in ODA FBX"
    arm.name = "ODA_Rig"

    # 1) Apply initial FBX scale (0.01) while rotation is 0, keeping hierarchy intact.
    bpy.ops.object.select_all(action="DESELECT")
    for m in meshes:
        m.select_set(True)
    arm.select_set(True)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    # 2) Rotate Armature + children 180 deg around Z so ODA faces +Y in Blender (-Z in Godot),
    #    matching RallyPlayer. Unparent with keep-transform -> apply -> re-parent avoids double-rotation!
    arm.rotation_euler = (0.0, 0.0, math.pi)
    bpy.context.view_layer.update()
    bpy.ops.object.select_all(action="DESELECT")
    for m in meshes:
        m.select_set(True)
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
    bpy.ops.object.select_all(action="DESELECT")
    arm.select_set(True)
    for m in meshes:
        m.select_set(True)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=False)
    for m in meshes:
        m.parent = arm
        m.matrix_parent_inverse = arm.matrix_world.inverted()

    # Ground character so lowest mesh vertex sits exactly at Z = 0
    min_z = 1e9
    for m in meshes:
        for v in m.bound_box:
            wz = (m.matrix_world @ Vector(v)).z
            if wz < min_z:
                min_z = wz
    if abs(min_z) > 1e-4:
        bpy.ops.object.select_all(action="DESELECT")
        for m in meshes:
            m.select_set(True)
        bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
        arm.location.z -= min_z
        for m in meshes:
            m.location.z -= min_z
        bpy.ops.object.select_all(action="DESELECT")
        arm.select_set(True)
        for m in meshes:
            m.select_set(True)
        bpy.context.view_layer.objects.active = arm
        bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
        for m in meshes:
            m.parent = arm
            m.matrix_parent_inverse = arm.matrix_world.inverted()

    # Sanity-assert facing +Y (Left = -X, Right = +X) in Blender -> -Z in Godot!
    assert arm.data.bones["LeftUpperLeg"].head_local.x < -0.05, "Expected LeftUpperLeg at -X!"
    assert arm.data.bones["RightUpperLeg"].head_local.x > 0.05, "Expected RightUpperLeg at +X!"
    lhand_mesh = bpy.data.objects["LeftHand_Geo"]
    lhand_cx = sum((lhand_mesh.matrix_world @ Vector(v)).x for v in lhand_mesh.bound_box) / 8.0
    assert lhand_cx < -0.3, f"Expected LeftHand_Geo at -X, got {lhand_cx:.3f}"

    # Add Racquet_Bone under RightHand for compatibility with tennis racket attachment
    bpy.ops.object.select_all(action="DESELECT")
    arm.select_set(True)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.mode_set(mode="EDIT")
    rhand = arm.data.edit_bones["RightHand"]
    rb = arm.data.edit_bones.new("Racquet_Bone")
    rb.parent = rhand
    rb.head = rhand.head + Vector((0.0, 0.06, -0.04))
    rb.tail = rb.head + Vector((0.0, 0.25, 0.0))
    bpy.ops.object.mode_set(mode="OBJECT")

    _style_oda_materials()
    return arm, meshes


def _build_retarget_data(arm, rally_meta):
    bones_meta = rally_meta["bones"]
    src_name_to_idx = {b["name"]: i for i, b in enumerate(bones_meta)}

    # Source rest pose in Blender space
    src_rest_local = [
        (Vector(b["translation"]), _q_from_xyzw(b["rotation"])) for b in bones_meta
    ]
    src_rest_global = _compute_rally_global(bones_meta, src_rest_local)

    # Target rest pose in Blender space (armature space == world space after apply)
    dst_rest_rot = {}
    dst_rest_head = {}
    for b in arm.data.bones:
        dst_rest_rot[b.name] = b.matrix_local.to_quaternion().normalized()
        dst_rest_head[b.name] = b.head_local.copy()

    # Compute rest-pose alignment rotation A_b for limb bones so ODA's steeper A-pose
    # matches RallyPlayer's rest limb directions before applying global delta rotations.
    align_rot = {}
    for dst_name, src_name in BONE_MAP.items():
        if dst_name in LIMB_CHILD_MAP:
            dst_child, src_child = LIMB_CHILD_MAP[dst_name]
            v_dst = (dst_rest_head[dst_child] - dst_rest_head[dst_name]).normalized()
            p_src = src_rest_global[src_name_to_idx[src_name]][0]
            p_src_c = src_rest_global[src_name_to_idx[src_child]][0]
            v_src = (p_src_c - p_src).normalized()
            q_align = v_dst.rotation_difference(v_src)
            align_rot[dst_name] = q_align.normalized()
        else:
            align_rot[dst_name] = Quaternion((1.0, 0.0, 0.0, 0.0))

    # Pelvis height scaling ratio between ODA and RallyPlayer
    src_pelvis_rest = src_rest_global[src_name_to_idx["Bip001 Pelvis"]][0]
    dst_pelvis_rest = dst_rest_head["LowerTorso"]
    leg_scale = dst_pelvis_rest.z / max(src_pelvis_rest.z, 0.1)

    return src_name_to_idx, src_rest_local, src_rest_global, dst_rest_rot, dst_rest_head, align_rot, leg_scale


def _retarget_clip(arm, rally_meta, clip_name, rdata):
    (
        src_name_to_idx,
        src_rest_local,
        src_rest_global,
        dst_rest_rot,
        dst_rest_head,
        align_rot,
        leg_scale,
    ) = rdata
    bones_meta = rally_meta["bones"]
    clip_info = rally_meta["clips"][clip_name]
    frames = int(clip_info["frames"])
    duration = float(clip_info["duration"])
    indices = [int(x) for x in clip_info["indices"]]
    stride = 1 + len(indices) * 10

    tracks_path = os.path.join(RALLY_DIR, clip_name + ".tracks")
    raw = open(tracks_path, "rb").read()
    vals = struct.unpack("<%df" % (len(raw) // 4), raw)
    assert len(vals) == frames * stride, f"Unexpected tracks size for {clip_name}"

    action = bpy.data.actions.new(name=clip_name)
    arm.animation_data_create()
    arm.animation_data.action = action

    # Ordered top-down bone list matching hierarchy
    ordered_dst = [b.name for b in arm.data.bones if b.name in BONE_MAP]
    dst_parent = {
        b.name: (b.parent.name if b.parent else None) for b in arm.data.bones
    }
    src_pelvis_idx = src_name_to_idx["Bip001 Pelvis"]
    src_pelvis_rest_p = src_rest_global[src_pelvis_idx][0]
    dst_pelvis_rest_p = dst_rest_head["LowerTorso"]

    # Pre-allocate pose bone rotation mode
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)

    fps = 30.0
    prev_q = {}

    for f in range(frames):
        # Place frame 0 at Blender frame 0.0 so glTF timestamps start at exact t = 0.0s (no 1-frame lag!)
        frame_time = (duration * f / max(1, frames - 1)) * fps
        cur_local = list(src_rest_local)
        base_off = f * stride + 1
        for k, b_idx in enumerate(indices):
            j = base_off + k * 10
            t = Vector((vals[j], vals[j + 1], vals[j + 2]))
            q = _q_from_xyzw((vals[j + 3], vals[j + 4], vals[j + 5], vals[j + 6]))
            cur_local[b_idx] = (t, q)

        src_glob = _compute_rally_global(bones_meta, cur_local)
        dst_glob_rot = {}
        dst_glob_pos = {}

        # 1) Solve target global rotations & positions for all mapped bones
        for dname in ordered_dst:
            sname = BONE_MAP[dname]
            sidx = src_name_to_idx[sname]
            _, sq_rest = src_rest_global[sidx]
            sp_cur, sq_cur = src_glob[sidx]
            # Global delta rotation in Blender world space
            delta_g = (sq_cur @ sq_rest.inverted()).normalized()
            # Apply delta to rest-aligned target global orientation
            target_g = (delta_g @ align_rot[dname] @ dst_rest_rot[dname]).normalized()
            dst_glob_rot[dname] = target_g

            pname = dst_parent[dname]
            if pname is None:
                # Root (LowerTorso): scale displacement from rest by leg_scale
                disp = (sp_cur - src_pelvis_rest_p) * leg_scale
                dst_glob_pos[dname] = dst_pelvis_rest_p + disp
            else:
                p_rot = dst_glob_rot[pname]
                p_rest_rot = dst_rest_rot[pname]
                rest_rel = p_rest_rot.inverted() @ (dst_rest_head[dname] - dst_rest_head[pname])
                dst_glob_pos[dname] = dst_glob_pos[pname] + (p_rot @ rest_rel)

        # 2) Foot grounding clamp: ensure ankles never sink below rest ankle clearance
        #    while preserving jump height cleanly (Serve / Smash jumps stay airborne!).
        min_foot_z = min(dst_glob_pos["LeftFoot"].z, dst_glob_pos["RightFoot"].z)
        rest_foot_z = min(dst_rest_head["LeftFoot"].z, dst_rest_head["RightFoot"].z)
        if min_foot_z < rest_foot_z - 0.015:
            z_lift = (rest_foot_z - 0.015) - min_foot_z
            dst_glob_pos["LowerTorso"].z += z_lift

        # 3) Convert to Blender pose-bone local transforms (relative to bone rest matrix_local)
        for dname in ordered_dst:
            pb = arm.pose.bones[dname]
            pname = dst_parent[dname]
            if pname is None:
                # Root pose bone: pose_mat = rest_mat @ basis_mat
                # => basis_rot = rest_rot^-1 @ target_g
                q_basis = (dst_rest_rot[dname].inverted() @ dst_glob_rot[dname]).normalized()
                # basis_loc in bone's rest local space
                world_delta_p = dst_glob_pos[dname] - dst_rest_head[dname]
                loc_basis = dst_rest_rot[dname].inverted() @ world_delta_p
                pb.location = loc_basis
                pb.keyframe_insert(data_path="location", frame=frame_time)
            else:
                # Relative to parent's animated pose and own rest offset
                # M_pose = M_parent_pose @ M_parent_rest^-1 @ M_rest @ M_basis
                # => R_basis = (R_rest^-1 @ R_parent_rest) @ R_parent_pose^-1 @ R_target
                q_basis = (
                    dst_rest_rot[dname].inverted()
                    @ dst_rest_rot[pname]
                    @ dst_glob_rot[pname].inverted()
                    @ dst_glob_rot[dname]
                ).normalized()

            # Hemisphere continuity to avoid quaternion sign-flip interpolation glitches
            if dname in prev_q and prev_q[dname].dot(q_basis) < 0.0:
                q_basis = -q_basis
            prev_q[dname] = q_basis.copy()

            pb.rotation_quaternion = q_basis
            pb.keyframe_insert(data_path="rotation_quaternion", frame=frame_time)

    # Set linear interpolation for exact frame sampling fidelity
    for fc in action.fcurves:
        for kp in fc.keyframe_points:
            kp.interpolation = "LINEAR"

    # Push action to NLA track starting at frame 0 so glTF exporter preserves exact t=0..duration
    track = arm.animation_data.nla_tracks.new()
    track.name = clip_name
    strip = track.strips.new(clip_name, 0, action)
    strip.name = clip_name
    arm.animation_data.action = None
    return action


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    rally_meta = json.load(open(os.path.join(RALLY_DIR, "visual_assets.json"), "r", encoding="utf-8"))
    arm, meshes = _setup_oda_scene()

    bpy.context.scene.render.fps = 30
    bpy.context.scene.render.fps_base = 1.0
    bpy.context.scene.frame_start = 0

    rdata = _build_retarget_data(arm, rally_meta)
    clip_names = sorted(rally_meta["clips"].keys())
    print(f"[ODA] Retargeting {len(clip_names)} RallyPlayer clips onto ODA_Nutty (leg_scale={rdata[6]:.4f})...")
    for cname in clip_names:
        _retarget_clip(arm, rally_meta, cname, rdata)
        print(f"  + {cname} ({int(rally_meta['clips'][cname]['frames'])} frames, {rally_meta['clips'][cname]['duration']:.3f}s)")

    # Reset pose to rest before export
    for pb in arm.pose.bones:
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)

    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_nla_strips=True,
        export_nla_strips_merged_animation_name="",
        export_bake_animation=True,
        export_optimize_animation_size=False,
        export_skins=True,
        export_all_influences=False,
        export_materials="EXPORT",
    )
    size_kb = os.path.getsize(OUT_GLB) / 1024.0
    print(f"[ODA] Exported {OUT_GLB} ({size_kb:.1f} KB, {len(clip_names)} clips)")


if __name__ == "__main__":
    main()
