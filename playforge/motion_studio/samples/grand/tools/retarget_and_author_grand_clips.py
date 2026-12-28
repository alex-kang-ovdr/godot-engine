"""
Blender 4.3 headless script:
  1. Retargets exported ALS UE4_Mannequin FBX clips (GetUp Front/Back, Mantle 1m/2m)
     onto Hero's sk_hero skeleton via exact world-space rest-delta rotation mapping.
  2. Authors Mixamo 5-phase reference full-body OverheadPickup, OverheadCarryIdle,
     OverheadCarryWalk, and OverheadThrow directly on sk_hero with analytic 2-bone leg IK
     for grounded foot placement.
  3. Exports ONLY the 8 new animations on sk_hero to grand_extra_8_anims.glb.
"""
import math
import os
import sys
import bpy
from mathutils import Matrix, Quaternion, Vector

BASE_HERO_GLB = r"D:\Github\GoDotProjects-worktrees\Godot-Refactoring-MotionStudio\playforge\motion_studio\samples\hero\.local-assets\Hero\rig.glb"
ALS_EXPORTS_DIR = r"D:\Github\output\motion-studio-grand-demo-kit\scratch_ue_als\exports"
OUT_EXTRA_GLB = r"D:\Github\output\motion-studio-grand-demo-kit\scratch_ue_als\grand_extra_8_anims.glb"

FPS = 30

# Exact bone map: ALS UE4_Mannequin bone name -> Hero sk_hero bone name
BONE_MAP = {
    "pelvis": "Pelvis",
    "spine_01": "Spine1",
    "spine_02": "Spine2",
    "spine_03": "Ribcage",
    "neck_01": "Neck1",
    "head": "Head",
    "clavicle_l": "LeftArmCollarbone",
    "upperarm_l": "LeftArmUpperarm",
    "lowerarm_l": "LeftArmForearm",
    "hand_l": "LeftArmPalm",
    "clavicle_r": "RightArmCollarbone",
    "upperarm_r": "RightArmUpperarm",
    "lowerarm_r": "RightArmForearm",
    "hand_r": "RightArmPalm",
    "thigh_l": "LeftLegThigh1",
    "calf_l": "LeftLegCalf",
    "foot_l": "LeftLegFoot",
    "ball_l": "LeftLegDigit11",
    "thigh_r": "RightLegThigh1",
    "calf_r": "RightLegCalf",
    "foot_r": "RightLegFoot",
    "ball_r": "RightLegDigit11",
    # Fingers (left)
    "thumb_01_l": "LeftDigit11",
    "thumb_02_l": "LeftDigit12",
    "thumb_03_l": "LeftDigit13",
    "index_01_l": "LeftDigit21",
    "index_02_l": "LeftDigit22",
    "index_03_l": "LeftDigit23",
    "middle_01_l": "LeftDigit31",
    "middle_02_l": "LeftDigit32",
    "middle_03_l": "LeftDigit33",
    "ring_01_l": "LeftDigit41",
    "ring_02_l": "LeftDigit42",
    "ring_03_l": "LeftDigit43",
    "pinky_01_l": "LeftDigit51",
    "pinky_02_l": "LeftDigit52",
    "pinky_03_l": "LeftDigit53",
    # Fingers (right) — Hero sk_hero names them RightArmDigit* (unlike LeftDigit*)
    "thumb_01_r": "RightArmDigit11",
    "thumb_02_r": "RightArmDigit12",
    "thumb_03_r": "RightArmDigit13",
    "index_01_r": "RightArmDigit21",
    "index_02_r": "RightArmDigit22",
    "index_03_r": "RightArmDigit23",
    "middle_01_r": "RightArmDigit31",
    "middle_02_r": "RightArmDigit32",
    "middle_03_r": "RightArmDigit33",
    "ring_01_r": "RightArmDigit41",
    "ring_02_r": "RightArmDigit42",
    "ring_03_r": "RightArmDigit43",
    "pinky_01_r": "RightArmDigit51",
    "pinky_02_r": "RightArmDigit52",
    "pinky_03_r": "RightArmDigit53",
}


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def smooth01(t: float) -> float:
    x = max(0.0, min(1.0, t))
    return x * x * (3.0 - 2.0 * x)


def smoother01(t: float) -> float:
    x = max(0.0, min(1.0, t))
    return x * x * x * (x * (x * 6.0 - 15.0) + 10.0)


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def lerp_vec(a: Vector, b: Vector, t: float) -> Vector:
    return a.lerp(b, t)


def find_armature(objs):
    for o in objs:
        if o.type == "ARMATURE":
            return o
    return None


def reset_pose(arm):
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)


def bone_world_pos(arm, bone_name: str) -> Vector:
    return arm.matrix_world @ arm.data.bones[bone_name].head_local


def pose_bone_world_pos(arm, bone_name: str) -> Vector:
    return arm.matrix_world @ arm.pose.bones[bone_name].matrix.translation


def get_horiz_fwd(arm, foot_l: str, ball_l: str) -> Vector:
    v = bone_world_pos(arm, ball_l) - bone_world_pos(arm, foot_l)
    v.z = 0.0
    if v.length < 1e-5:
        return Vector((0.0, 1.0, 0.0))
    return v.normalized()


def get_topo_bones(arm):
    ordered = []
    visited = set()

    def visit(b):
        if b.name in visited:
            return
        if b.parent is not None:
            visit(b.parent)
        visited.add(b.name)
        ordered.append(b)

    for b in arm.data.bones:
        visit(b)
    return ordered


def compute_local_quat_from_world_rot(arm, bone, desired_world_rot3: Matrix, arm_rots_cache: dict) -> Quaternion:
    arm_world_r3 = arm.matrix_world.to_3x3().normalized()
    desired_arm_r3 = arm_world_r3.transposed() @ desired_world_rot3
    arm_rots_cache[bone.name] = desired_arm_r3
    if bone.parent is not None:
        parent_arm_r3 = arm_rots_cache.get(bone.parent.name, bone.parent.matrix_local.to_3x3().normalized())
        local_rest_r3 = bone.parent.matrix_local.to_3x3().normalized().transposed() @ bone.matrix_local.to_3x3().normalized()
    else:
        parent_arm_r3 = Matrix.Identity(3)
        local_rest_r3 = bone.matrix_local.to_3x3().normalized()
    local_delta_r3 = local_rest_r3.transposed() @ (parent_arm_r3.transposed() @ desired_arm_r3)
    return local_delta_r3.to_quaternion().normalized()


def world_to_pose_location(arm, bone, desired_world_pos: Vector, parent_arm_mat: Matrix = None) -> Vector:
    arm_pos = arm.matrix_world.inverted() @ desired_world_pos
    if bone.parent is None:
        rest_pos = bone.matrix_local.translation
        rest_r3 = bone.matrix_local.to_3x3().normalized()
        return rest_r3.transposed() @ (arm_pos - rest_pos)
    p_rest = bone.parent.matrix_local
    p_pose = parent_arm_mat if parent_arm_mat is not None else p_rest
    rest_local = p_rest.inverted() @ bone.matrix_local
    parent_rel_pos = p_pose.inverted() @ arm_pos
    return rest_local.to_3x3().normalized().transposed() @ (parent_rel_pos - rest_local.translation)


def shortest_arc(q_cur: Quaternion, prev_map: dict, key: str) -> Quaternion:
    q = q_cur.normalized()
    if key in prev_map and prev_map[key].dot(q) < 0.0:
        q = -q
    prev_map[key] = q.copy()
    return q


def print_diag(arm, label: str, frame_indices: list, fwd: Vector):
    up = Vector((0.0, 0.0, 1.0))
    right = fwd.cross(up).normalized()
    scene = bpy.context.scene
    print(f"DIAG [{label}]:")
    for f in frame_indices:
        scene.frame_set(f)
        bpy.context.view_layer.update()
        def rel(bn):
            p = pose_bone_world_pos(arm, bn)
            return f"({p.dot(right):+.2f},{p.dot(fwd):+.2f},{p.z:+.2f})"
        # Chest forward vector in world space vs rest
        rib_b = arm.data.bones["Ribcage"]
        rib_pb = arm.pose.bones["Ribcage"]
        rib_rest_r3 = (arm.matrix_world @ rib_b.matrix_local).to_3x3().normalized()
        rib_cur_r3 = (arm.matrix_world @ rib_pb.matrix).to_3x3().normalized()
        cfwd = (rib_cur_r3 @ rib_rest_r3.transposed()) @ fwd
        print(f"  f={f:02d} Pelvis={rel('Pelvis')} Head={rel('Head')} LHand={rel('LeftArmPalm')} RHand={rel('RightArmPalm')} LFoot={rel('LeftLegFoot')} RFoot={rel('RightLegFoot')} chestFwd=({cfwd.dot(right):+.2f},{cfwd.dot(fwd):+.2f},{cfwd.z:+.2f})")


def retarget_als_clip(hero_arm, hero_topo, fbx_path: str, action_name: str, is_mantle: bool, hero_fwd: Vector, mantle_cfg: dict = None):
    print(f"\n=== Retargeting {action_name} from {os.path.basename(fbx_path)} ===")
    before = set(bpy.data.objects)
    bpy.ops.import_scene.fbx(filepath=fbx_path, automatic_bone_orientation=False, use_anim=True)
    added = [o for o in bpy.data.objects if o not in before]
    src_arm = find_armature(added)
    if src_arm is None:
        raise RuntimeError(f"No armature found in {fbx_path}")

    bpy.context.view_layer.update()

    # Determine animation frame range from imported action
    src_act = src_arm.animation_data.action if src_arm.animation_data else None
    if src_act is None:
        raise RuntimeError(f"No animation action in {fbx_path}")
    f_start = int(round(src_act.frame_range[0]))
    f_end = int(round(src_act.frame_range[1]))
    scene = bpy.context.scene
    scene.render.fps = FPS
    print(f"  Source action={src_act.name} frames=[{f_start}, {f_end}] ({(f_end - f_start) / FPS:.2f}s)")

    # Compute source rest facing alignment -> Hero rest facing
    src_fwd = get_horiz_fwd(src_arm, "foot_l", "ball_l")
    angle = math.atan2(src_fwd.x * hero_fwd.y - src_fwd.y * hero_fwd.x,
                       src_fwd.x * hero_fwd.x + src_fwd.y * hero_fwd.y)
    align_r3 = Matrix.Rotation(angle, 3, "Z")
    src_pelvis_rest = bone_world_pos(src_arm, "pelvis")
    hero_pelvis_rest = bone_world_pos(hero_arm, "Pelvis")
    # UE4 Mannequin true standing pelvis height is 0.968m (FBX Mantle clips bake end height into head_local)
    ref_pelvis_z = 0.968 if is_mantle else max(0.05, src_pelvis_rest.z)
    height_scale = hero_pelvis_rest.z / ref_pelvis_z
    print(f"  Align deg={math.degrees(angle):+.1f} src_fwd=({src_fwd.x:+.2f},{src_fwd.y:+.2f}) hero_fwd=({hero_fwd.x:+.2f},{hero_fwd.y:+.2f}) h_scale={height_scale:.3f}")
    print(f"  src_pelvis_rest_z={src_pelvis_rest.z:.3f} ref_z={ref_pelvis_z:.3f} hero_pelvis_rest_z={hero_pelvis_rest.z:.3f}")

    # Precompute rest rotations & sample end-frame pelvis XY offset (so GetUp/Mantle end cleanly centered)
    src_rest_r3 = {}
    for sname in BONE_MAP:
        if sname in src_arm.data.bones:
            src_rest_r3[sname] = (src_arm.matrix_world @ src_arm.data.bones[sname].matrix_local).to_3x3().normalized()
    hero_rest_r3 = {}
    for b in hero_topo:
        hero_rest_r3[b.name] = (hero_arm.matrix_world @ b.matrix_local).to_3x3().normalized()

    # Check source root motion & end-frame pelvis XY for diagnostics + centering
    scene.frame_set(f_start)
    bpy.context.view_layer.update()
    p_start = pose_bone_world_pos(src_arm, "pelvis").copy()
    r_start = pose_bone_world_pos(src_arm, "root").copy() if "root" in src_arm.pose.bones else Vector()
    src_foot_start_z = min(pose_bone_world_pos(src_arm, "foot_l").z, pose_bone_world_pos(src_arm, "foot_r").z)
    scene.frame_set(f_end)
    bpy.context.view_layer.update()
    p_end = pose_bone_world_pos(src_arm, "pelvis").copy()
    r_end = pose_bone_world_pos(src_arm, "root").copy() if "root" in src_arm.pose.bones else Vector()
    print(f"  src root: {tuple(round(x,3) for x in r_start)} -> {tuple(round(x,3) for x in r_end)}")
    print(f"  src pelvis: {tuple(round(x,3) for x in p_start)} -> {tuple(round(x,3) for x in p_end)}")

    hero_foot_rest_z = min(bone_world_pos(hero_arm, "LeftLegFoot").z, bone_world_pos(hero_arm, "RightLegFoot").z)
    if is_mantle:
        # Leg-matched scale so bent-knee foot-to-pelvis distance matches Hero's exact leg length!
        height_scale = (hero_pelvis_rest.z - hero_foot_rest_z) / max(0.05, p_start.z - src_foot_start_z)
        print(f"  Mantle leg-matched h_scale={height_scale:.4f} (src_foot_z={src_foot_start_z:.3f} hero_foot_z={hero_foot_rest_z:.3f})")
    delta_total = (align_r3 @ (p_end - p_start)) * height_scale
    if is_mantle:
        if mantle_cfg is None:
            mantle_cfg = {"xz_start": 0.24, "xz_end": 0.78, "y_start": 0.18, "y_end": 0.76}
        print(f"  Mantle D_canon={delta_total.dot(hero_fwd):.4f}m H_canon={delta_total.z:.4f}m cfg={mantle_cfg}")

    # Compute source root-to-pelvis offset at f_end (for GetUp centering)
    end_rel_xy = p_end - r_end
    end_rel_xy.z = 0.0

    # Create target action on Hero
    reset_pose(hero_arm)
    hero_arm.animation_data_create()
    dst_act = bpy.data.actions.new(name=action_name)
    hero_arm.animation_data.action = dst_act

    inv_map = {v: k for k, v in BONE_MAP.items() if k in src_rest_r3}
    prev_q = {}
    r_canon_by_frame = {}

    for f in range(f_start, f_end + 1):
        out_f = f - f_start
        scene.frame_set(f)
        bpy.context.view_layer.update()

        arm_rots_cache = {}
        world_deltas = {}
        for sname, dname in BONE_MAP.items():
            if sname not in src_rest_r3 or dname not in hero_arm.pose.bones:
                continue
            spb = src_arm.pose.bones[sname]
            s_cur_r3 = (src_arm.matrix_world @ spb.matrix).to_3x3().normalized()
            delta_s = s_cur_r3 @ src_rest_r3[sname].transposed()
            world_deltas[dname] = align_r3 @ delta_s @ align_r3.transposed()

        # Interpolate intermediate Hero spine bones for silky curvature
        if "Spine2" in world_deltas and "Ribcage" in world_deltas:
            q_s2 = world_deltas["Spine2"].to_quaternion().normalized()
            q_rb = world_deltas["Ribcage"].to_quaternion().normalized()
            if q_s2.dot(q_rb) < 0.0:
                q_rb = -q_rb
            world_deltas["Spine3"] = q_s2.slerp(q_rb, 0.35).to_matrix()
            world_deltas["Spine4"] = q_s2.slerp(q_rb, 0.70).to_matrix()

        # Pelvis world translation (height scaled, root motion stripped for clean Godot docking)
        src_p_w = pose_bone_world_pos(src_arm, "pelvis")
        src_r_w = pose_bone_world_pos(src_arm, "root") if "root" in src_arm.pose.bones else Vector()
        if is_mantle:
            # Exact decoupled XZ/Y root split matching Godot _step_docking_warp() with ZERO XY crush!
            # Verified: at u=0 dst_p_w == hero_pelvis_rest; at u=1 dst_p_w == hero_pelvis_rest.
            u = float(out_f) / max(1.0, float(f_end - f_start))
            p_world_hero = hero_pelvis_rest + (align_r3 @ (src_p_w - p_start)) * height_scale
            s_xz = smooth01((u - mantle_cfg["xz_start"]) / max(0.01, mantle_cfg["xz_end"] - mantle_cfg["xz_start"]))
            s_y = smooth01((u - mantle_cfg["y_start"]) / max(0.01, mantle_cfg["y_end"] - mantle_cfg["y_start"]))
            r_canon = Vector((delta_total.x * s_xz, delta_total.y * s_xz, delta_total.z * s_y))
            r_canon_by_frame[out_f] = r_canon.copy()
            dst_p_w = p_world_hero - r_canon
        else:
            # GetUp: keep exact floor-contact height relative to standing rest so character rises off ground cleanly
            rel = src_p_w - src_r_w
            rel.x -= end_rel_xy.x
            rel.y -= end_rel_xy.y
            rel_rot = align_r3 @ rel
            dst_p_w = Vector((
                hero_pelvis_rest.x + rel_rot.x * height_scale,
                hero_pelvis_rest.y + rel_rot.y * height_scale,
                max(0.08, src_p_w.z * height_scale),
            ))

        # Apply rotations topologically
        for b in hero_topo:
            pb = hero_arm.pose.bones[b.name]
            if b.name == "Root":
                q = Quaternion((1.0, 0.0, 0.0, 0.0))
                arm_rots_cache["Root"] = b.matrix_local.to_3x3().normalized()
                pb.rotation_quaternion = q
                pb.location = (0.0, 0.0, 0.0)
                pb.keyframe_insert(data_path="rotation_quaternion", frame=out_f)
                pb.keyframe_insert(data_path="location", frame=out_f)
                continue
            if b.name in world_deltas:
                desired_w = world_deltas[b.name] @ hero_rest_r3[b.name]
            else:
                # Inherit parent rotation delta smoothly (rest relative to parent)
                if b.parent and b.parent.name in arm_rots_cache:
                    local_rest = b.parent.matrix_local.to_3x3().normalized().transposed() @ b.matrix_local.to_3x3().normalized()
                    arm_rots_cache[b.name] = arm_rots_cache[b.parent.name] @ local_rest
                else:
                    arm_rots_cache[b.name] = b.matrix_local.to_3x3().normalized()
                continue
            q = compute_local_quat_from_world_rot(hero_arm, b, desired_w, arm_rots_cache)
            q = shortest_arc(q, prev_q, b.name)
            pb.rotation_quaternion = q
            pb.keyframe_insert(data_path="rotation_quaternion", frame=out_f)

            if b.name == "Pelvis":
                loc = world_to_pose_location(hero_arm, b, dst_p_w)
                pb.location = loc
                pb.keyframe_insert(data_path="location", frame=out_f)

    # Ground-offset check on final frame so standing feet rest nicely on floor z ≈ 0
    bpy.context.scene.frame_set(f_end - f_start)
    bpy.context.view_layer.update()
    fl_z = pose_bone_world_pos(hero_arm, "LeftLegFoot").z
    fr_z = pose_bone_world_pos(hero_arm, "RightLegFoot").z
    hero_foot_rest_z = min(bone_world_pos(hero_arm, "LeftLegFoot").z, bone_world_pos(hero_arm, "RightLegFoot").z)
    foot_err_z = min(fl_z, fr_z) - hero_foot_rest_z
    print(f"  End-frame foot_z=({fl_z:.3f}, {fr_z:.3f}) rest={hero_foot_rest_z:.3f} err={foot_err_z:+.3f}")

    # Sample key frames diag
    dur_f = f_end - f_start
    print_diag(hero_arm, action_name, [0, dur_f // 4, dur_f // 2, (dur_f * 3) // 4, dur_f], hero_fwd)
    if is_mantle:
        print(f"CANON_WORLD [{action_name}] D_canon={delta_total.dot(hero_fwd):.4f} H_canon={delta_total.z:.4f}:")
        for uf in [0.0, 0.25, 0.35, 0.50, 0.65, 0.80, 1.0]:
            kf = int(round(uf * dur_f))
            scene.frame_set(kf)
            bpy.context.view_layer.update()
            rc = r_canon_by_frame.get(kf, Vector())
            def rw(bn):
                p = pose_bone_world_pos(hero_arm, bn) + rc
                return f"(f={p.dot(hero_fwd):+.2f},z={p.z:+.2f})"
            print(f"  u={uf:.2f} f={kf:02d} lH={rw('LeftArmPalm')} rH={rw('RightArmPalm')} lF={rw('LeftLegFoot')} rF={rw('RightLegFoot')}")

    # Clean up temporary imported ALS objects and action
    for o in added:
        bpy.data.objects.remove(o, do_unlink=True)
    if src_act and src_act.users == 0:
        bpy.data.actions.remove(src_act)

    dst_act.use_fake_user = True
    return dst_act


# ---------------------------------------------------------------------------
# Mixamo-reference full-body procedural animation authoring on sk_hero
# ---------------------------------------------------------------------------
def rot_axis_mat(axis: Vector, deg: float) -> Matrix:
    return Matrix.Rotation(math.radians(deg), 3, axis.normalized())


def solve_2bone_ik(hip: Vector, target: Vector, len1: float, len2: float, knee_hint_dir: Vector) -> Vector:
    to_t = target - hip
    dist = to_t.length
    max_d = max(0.01, len1 + len2 - 0.004)
    min_d = abs(len1 - len2) + 0.004
    dist = max(min_d, min(max_d, dist))
    dir_t = to_t.normalized() if to_t.length > 1e-5 else Vector((0.0, 0.0, -1.0))
    # Law of cosines for hip angle
    cos_a = (len1 * len1 + dist * dist - len2 * len2) / max(1e-6, 2.0 * len1 * dist)
    cos_a = max(-1.0, min(1.0, cos_a))
    sin_a = math.sqrt(max(0.0, 1.0 - cos_a * cos_a))
    # Knee bend direction orthogonal to dir_t
    bend = knee_hint_dir - dir_t * knee_hint_dir.dot(dir_t)
    if bend.length < 1e-5:
        bend = Vector((0.0, 1.0, 0.0))
    bend.normalize()
    return hip + (dir_t * cos_a + bend * sin_a) * len1


def align_vec_rot(src_v: Vector, dst_v: Vector) -> Matrix:
    s = src_v.normalized()
    d = dst_v.normalized()
    q = s.rotation_difference(d)
    return q.to_matrix()


def author_clip(hero_arm, hero_topo, action_name: str, num_frames: int, hero_fwd: Vector, sample_fn):
    print(f"\n=== Authoring {action_name} ({num_frames} frames @ {FPS}fps = {num_frames / FPS:.2f}s) ===")
    up = Vector((0.0, 0.0, 1.0))
    right = hero_fwd.cross(up).normalized()
    left = up.cross(hero_fwd).normalized()

    rest_pos = {b.name: bone_world_pos(hero_arm, b.name) for b in hero_topo}
    rest_r3 = {b.name: (hero_arm.matrix_world @ b.matrix_local).to_3x3().normalized() for b in hero_topo}

    l_len1 = (rest_pos["LeftLegCalf"] - rest_pos["LeftLegThigh1"]).length
    l_len2 = (rest_pos["LeftLegFoot"] - rest_pos["LeftLegCalf"]).length
    r_len1 = (rest_pos["RightLegCalf"] - rest_pos["RightLegThigh1"]).length
    r_len2 = (rest_pos["RightLegFoot"] - rest_pos["RightLegCalf"]).length

    reset_pose(hero_arm)
    hero_arm.animation_data_create()
    act = bpy.data.actions.new(name=action_name)
    hero_arm.animation_data.action = act

    prev_q = {}

    def aim_arm_limb(world_rots, bone_name, child_name, target_dir: Vector, twist_deg: float = 0.0):
        rest_vec = rest_pos[child_name] - rest_pos[bone_name]
        r_mat = align_vec_rot(rest_vec, target_dir)
        if abs(twist_deg) > 1e-4:
            r_mat = rot_axis_mat(target_dir, twist_deg) @ r_mat
        world_rots[bone_name] = r_mat @ rest_r3[bone_name]

    for f in range(num_frames + 1):
        u = f / float(num_frames)
        spec = sample_fn(u, f)

        # Spine / pelvis / head world rotation deltas
        pelvis_pitch = spec.get("pelvis_pitch", 0.0)   # + bends forward
        pelvis_yaw = spec.get("pelvis_yaw", 0.0)       # + turns left
        pelvis_roll = spec.get("pelvis_roll", 0.0)
        pelvis_off = spec.get("pelvis_off", Vector((0.0, 0.0, 0.0)))  # (right, fwd, up)

        spine_pitch = spec.get("spine_pitch", 0.0)     # + leans forward, - arches back
        spine_yaw = spec.get("spine_yaw", 0.0)
        spine_roll = spec.get("spine_roll", 0.0)
        head_pitch = spec.get("head_pitch", 0.0)       # + looks down, - looks up

        p_delta = rot_axis_mat(up, pelvis_yaw) @ rot_axis_mat(left, pelvis_pitch) @ rot_axis_mat(hero_fwd, pelvis_roll)
        desired_pelvis_pos = rest_pos["Pelvis"] + right * pelvis_off.x + hero_fwd * pelvis_off.y + up * pelvis_off.z

        world_rots = {}
        world_rots["Pelvis"] = p_delta @ rest_r3["Pelvis"]

        for sname, frac in [("Spine1", 0.25), ("Spine2", 0.50), ("Spine3", 0.72), ("Spine4", 0.88), ("Ribcage", 1.0)]:
            sd = rot_axis_mat(up, spine_yaw * frac) @ rot_axis_mat(left, spine_pitch * frac) @ rot_axis_mat(hero_fwd, spine_roll * frac)
            world_rots[sname] = sd @ p_delta @ rest_r3[sname]

        # Neck / head keep gaze roughly forward
        tot_pitch = pelvis_pitch + spine_pitch
        neck_delta = rot_axis_mat(left, head_pitch - tot_pitch * 0.45) @ rot_axis_mat(up, (pelvis_yaw + spine_yaw) * 0.2)
        world_rots["Neck1"] = neck_delta @ rest_r3["Neck1"]
        world_rots["Neck2"] = neck_delta @ rest_r3["Neck2"]
        world_rots["Head"] = rot_axis_mat(left, head_pitch - tot_pitch * 0.25) @ rest_r3["Head"]

        # Shoulders / clavicles raise gently during overhead reach
        shrug = spec.get("shrug", 0.0)
        world_rots["LeftArmCollarbone"] = rot_axis_mat(hero_fwd, -shrug) @ world_rots["Ribcage"] @ (rest_r3["Ribcage"].transposed() @ rest_r3["LeftArmCollarbone"])
        world_rots["RightArmCollarbone"] = rot_axis_mat(hero_fwd, shrug) @ world_rots["Ribcage"] @ (rest_r3["Ribcage"].transposed() @ rest_r3["RightArmCollarbone"])

        # Arms defined as explicit character-space vectors (right, fwd, up) so poses are unmistakable!
        def cvec(v):
            return right * v[0] + hero_fwd * v[1] + up * v[2]

        aim_arm_limb(world_rots, "LeftArmUpperarm", "LeftArmForearm", cvec(spec["l_upper"]), spec.get("l_twist", 0.0))
        aim_arm_limb(world_rots, "LeftArmForearm", "LeftArmPalm", cvec(spec["l_fore"]), 0.0)
        aim_arm_limb(world_rots, "LeftArmPalm", "LeftDigit31", cvec(spec["l_hand"]), 0.0)

        aim_arm_limb(world_rots, "RightArmUpperarm", "RightArmForearm", cvec(spec["r_upper"]), spec.get("r_twist", 0.0))
        aim_arm_limb(world_rots, "RightArmForearm", "RightArmPalm", cvec(spec["r_fore"]), 0.0)
        aim_arm_limb(world_rots, "RightArmPalm", "RightArmDigit31", cvec(spec["r_hand"]), 0.0)

        # Analytic 2-bone leg IK in world space from rotated Pelvis hip positions
        l_hip_w = desired_pelvis_pos + p_delta @ (rest_pos["LeftLegThigh1"] - rest_pos["Pelvis"])
        r_hip_w = desired_pelvis_pos + p_delta @ (rest_pos["RightLegThigh1"] - rest_pos["Pelvis"])

        l_foot_off = spec["l_foot_off"]  # (right, fwd, up) relative to rest foot!
        r_foot_off = spec["r_foot_off"]
        l_foot_tgt = rest_pos["LeftLegFoot"] + cvec(l_foot_off)
        r_foot_tgt = rest_pos["RightLegFoot"] + cvec(r_foot_off)

        l_knee_hint = (hero_fwd - right * 0.14).normalized()
        r_knee_hint = (hero_fwd + right * 0.14).normalized()
        l_knee_w = solve_2bone_ik(l_hip_w, l_foot_tgt, l_len1, l_len2, l_knee_hint)
        r_knee_w = solve_2bone_ik(r_hip_w, r_foot_tgt, r_len1, r_len2, r_knee_hint)

        aim_arm_limb(world_rots, "LeftLegThigh1", "LeftLegCalf", l_knee_w - l_hip_w, 0.0)
        aim_arm_limb(world_rots, "LeftLegCalf", "LeftLegFoot", l_foot_tgt - l_knee_w, 0.0)
        l_foot_pitch = spec.get("l_foot_pitch", 0.0)
        world_rots["LeftLegFoot"] = rot_axis_mat(left, l_foot_pitch) @ rest_r3["LeftLegFoot"]

        aim_arm_limb(world_rots, "RightLegThigh1", "RightLegCalf", r_knee_w - r_hip_w, 0.0)
        aim_arm_limb(world_rots, "RightLegCalf", "RightLegFoot", r_foot_tgt - r_knee_w, 0.0)
        r_foot_pitch = spec.get("r_foot_pitch", 0.0)
        world_rots["RightLegFoot"] = rot_axis_mat(left, r_foot_pitch) @ rest_r3["RightLegFoot"]

        # Gentle gripping finger curl when carrying/lifting; open release fingers after throw peak
        grip = spec.get("grip", 0.0)
        for side, prefix in [("l", "LeftDigit"), ("r", "RightArmDigit")]:
            for finger_idx, base_curl in [(1, 25.0), (2, 48.0), (3, 52.0), (4, 54.0), (5, 58.0)]:
                for seg_idx, seg_scale in [(1, 1.0), (2, 0.9), (3, 0.65)]:
                    bn = f"{prefix}{finger_idx}{seg_idx}"
                    if bn in hero_arm.pose.bones and bn in rest_r3:
                        parent_bn = hero_arm.data.bones[bn].parent.name
                        p_rot = world_rots.get(parent_bn, rest_r3[parent_bn])
                        p_delta_loc = p_rot @ rest_r3[parent_bn].transposed()
                        curl_dir = -hero_fwd if side == "l" else hero_fwd
                        # Small curl around palm width axis
                        curl_axis = curl_dir.cross(up)
                        if curl_axis.length < 1e-4:
                            curl_axis = left
                        world_rots[bn] = rot_axis_mat(curl_axis, base_curl * seg_scale * grip) @ p_delta_loc @ rest_r3[bn]

        # Write pose bones topologically
        arm_rots_cache = {}
        for b in hero_topo:
            pb = hero_arm.pose.bones[b.name]
            if b.name == "Root":
                arm_rots_cache["Root"] = b.matrix_local.to_3x3().normalized()
                pb.rotation_quaternion = Quaternion((1.0, 0.0, 0.0, 0.0))
                pb.location = (0.0, 0.0, 0.0)
                pb.keyframe_insert(data_path="rotation_quaternion", frame=f)
                pb.keyframe_insert(data_path="location", frame=f)
                continue
            if b.name not in world_rots:
                if b.parent and b.parent.name in arm_rots_cache:
                    local_rest = b.parent.matrix_local.to_3x3().normalized().transposed() @ b.matrix_local.to_3x3().normalized()
                    arm_rots_cache[b.name] = arm_rots_cache[b.parent.name] @ local_rest
                continue
            q = compute_local_quat_from_world_rot(hero_arm, b, world_rots[b.name], arm_rots_cache)
            q = shortest_arc(q, prev_q, b.name)
            pb.rotation_quaternion = q
            pb.keyframe_insert(data_path="rotation_quaternion", frame=f)
            if b.name == "Pelvis":
                pb.location = world_to_pose_location(hero_arm, b, desired_pelvis_pos)
                pb.keyframe_insert(data_path="location", frame=f)

    # Diagnostics
    print_diag(hero_arm, action_name, [0, num_frames // 4, num_frames // 2, int(num_frames * 0.56), (num_frames * 3) // 4, num_frames], hero_fwd)
    act.use_fake_user = True
    return act


def blend_dict(a: dict, b: dict, t: float) -> dict:
    out = {}
    keys = set(a.keys()) | set(b.keys())
    for k in keys:
        va = a.get(k, 0.0)
        vb = b.get(k, 0.0)
        if isinstance(va, Vector) or isinstance(vb, Vector):
            out[k] = va.lerp(vb, t)
        elif isinstance(va, tuple):
            out[k] = tuple(lerp(va[i], vb[i], t) for i in range(len(va)))
        else:
            out[k] = lerp(float(va), float(vb), t)
    return out


def sample_keyframes(kfs: list, u: float) -> dict:
    if u <= kfs[0][0]:
        return kfs[0][1]
    for i in range(len(kfs) - 1):
        u0, d0 = kfs[i]
        u1, d1 = kfs[i + 1]
        if u <= u1:
            t = smoother01((u - u0) / max(1e-5, u1 - u0))
            return blend_dict(d0, d1, t)
    return kfs[-1][1]


def main():
    clear_scene()
    bpy.context.scene.render.fps = FPS
    bpy.ops.import_scene.gltf(filepath=BASE_HERO_GLB)
    hero_arm = find_armature(bpy.data.objects)
    if hero_arm is None:
        raise RuntimeError("No armature in Hero rig.glb!")

    # Remove all imported original animations & NLA tracks so our export contains ONLY the 8 new clips
    if hero_arm.animation_data:
        hero_arm.animation_data.action = None
        for tr in list(hero_arm.animation_data.nla_tracks):
            hero_arm.animation_data.nla_tracks.remove(tr)
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)
    bpy.context.view_layer.update()

    hero_topo = get_topo_bones(hero_arm)
    hero_fwd = get_horiz_fwd(hero_arm, "LeftLegFoot", "LeftLegDigit11")
    print(f"HERO armature={hero_arm.name} bones={len(hero_topo)} fwd=({hero_fwd.x:+.3f},{hero_fwd.y:+.3f})")

    # 1. Retarget 4 real ALS clips exported from AdvancedLocomotionCpp
    als_clips = [
        ("ALS_CLF_GetUp_Front.fbx", "ALS_GetUp_Front", False, None),
        ("ALS_CLF_GetUp_Back.fbx", "ALS_GetUp_Back", False, None),
        ("ALS_N_Mantle_1m_RH.fbx", "ALS_Mantle_1m", True, {"xz_start": 0.24, "xz_end": 0.78, "y_start": 0.18, "y_end": 0.76}),
        ("ALS_N_Mantle_2m.fbx", "ALS_Mantle_2m", True, {"xz_start": 0.45, "xz_end": 0.86, "y_start": 0.10, "y_end": 0.86}),
    ]
    new_actions = []
    for fname, aname, is_mantle, mcfg in als_clips:
        fp = os.path.join(ALS_EXPORTS_DIR, fname)
        if not os.path.exists(fp):
            raise FileNotFoundError(f"Missing ALS FBX: {fp}")
        act = retarget_als_clip(hero_arm, hero_topo, fp, aname, is_mantle, hero_fwd, mcfg)
        new_actions.append(act)

    # 2. Author Mixamo-reference full-body Overhead Pickup / CarryIdle / CarryWalk / Throw
    IDLE_POSE = {
        "pelvis_off": Vector((0.0, 0.0, 0.0)),
        "pelvis_pitch": 0.0, "pelvis_yaw": 0.0, "pelvis_roll": 0.0,
        "spine_pitch": 3.0, "spine_yaw": 0.0, "spine_roll": 0.0,
        "head_pitch": 0.0, "shrug": 0.0, "grip": 0.0,
        "l_upper": (-0.18, 0.06, -0.98), "l_fore": (-0.08, 0.25, -0.96), "l_hand": (0.0, 0.35, -0.94),
        "r_upper": (0.18, 0.06, -0.98), "r_fore": (0.08, 0.25, -0.96), "r_hand": (0.0, 0.35, -0.94),
        "l_foot_off": (0.0, 0.0, 0.0), "r_foot_off": (0.0, 0.0, 0.0),
        "l_foot_pitch": 0.0, "r_foot_pitch": 0.0,
    }
    CARRY_BASE = {
        "pelvis_off": Vector((0.0, 0.0, -0.05)),
        "pelvis_pitch": 4.0, "pelvis_yaw": 0.0, "pelvis_roll": 0.0,
        "spine_pitch": -7.0, "spine_yaw": 0.0, "spine_roll": 0.0,
        "head_pitch": -8.0, "shrug": 14.0, "grip": 0.85,
        "l_upper": (-0.30, 0.16, 0.94), "l_fore": (0.14, 0.05, 0.99), "l_hand": (0.20, 0.12, 0.97),
        "r_upper": (0.30, 0.16, 0.94), "r_fore": (-0.14, 0.05, 0.99), "r_hand": (-0.20, 0.12, 0.97),
        "l_foot_off": (-0.10, 0.06, 0.0), "r_foot_off": (0.10, -0.06, 0.0),
        "l_foot_pitch": 0.0, "r_foot_pitch": 0.0,
    }

    # 2a. OverheadPickup (30f = 1.00s): squat grab -> chest hoist -> overhead lock
    pickup_kfs = [
        (0.00, IDLE_POSE),
        (0.28, {
            "pelvis_off": Vector((0.0, -0.06, -0.38)),
            "pelvis_pitch": 26.0, "pelvis_yaw": 0.0, "pelvis_roll": 0.0,
            "spine_pitch": 34.0, "spine_yaw": 0.0, "spine_roll": 0.0,
            "head_pitch": 26.0, "shrug": 0.0, "grip": 0.95,
            "l_upper": (-0.20, 0.62, -0.76), "l_fore": (0.08, 0.88, -0.46), "l_hand": (0.10, 0.96, -0.25),
            "r_upper": (0.20, 0.62, -0.76), "r_fore": (-0.08, 0.88, -0.46), "r_hand": (-0.10, 0.96, -0.25),
            "l_foot_off": (-0.14, 0.08, 0.0), "r_foot_off": (0.14, -0.08, 0.0),
            "l_foot_pitch": 0.0, "r_foot_pitch": 0.0,
        }),
        (0.60, {
            "pelvis_off": Vector((0.0, 0.02, -0.14)),
            "pelvis_pitch": 8.0, "pelvis_yaw": 0.0, "pelvis_roll": 0.0,
            "spine_pitch": 8.0, "spine_yaw": 0.0, "spine_roll": 0.0,
            "head_pitch": -4.0, "shrug": 8.0, "grip": 0.95,
            "l_upper": (-0.36, 0.72, 0.59), "l_fore": (0.18, 0.42, 0.89), "l_hand": (0.15, 0.25, 0.96),
            "r_upper": (0.36, 0.72, 0.59), "r_fore": (-0.18, 0.42, 0.89), "r_hand": (-0.15, 0.25, 0.96),
            "l_foot_off": (-0.12, 0.07, 0.0), "r_foot_off": (0.12, -0.07, 0.0),
            "l_foot_pitch": 0.0, "r_foot_pitch": 0.0,
        }),
        (1.00, CARRY_BASE),
    ]
    new_actions.append(author_clip(hero_arm, hero_topo, "OverheadPickup", 30, hero_fwd, lambda u, f: sample_keyframes(pickup_kfs, u)))

    # 2b. OverheadCarryIdle (36f = 1.20s loop): heavy breathing & weight balance
    def carry_idle_fn(u, f):
        w = math.sin(u * math.tau)
        p = dict(CARRY_BASE)
        p["pelvis_off"] = Vector((w * 0.025, 0.0, -0.05 + math.sin(u * math.tau * 2.0) * 0.015))
        p["spine_pitch"] = -7.0 + w * 2.5
        p["spine_roll"] = w * 2.8
        p["l_upper"] = (-0.30, 0.16 + w * 0.03, 0.94)
        p["r_upper"] = (0.30, 0.16 + w * 0.03, 0.94)
        return p
    new_actions.append(author_clip(hero_arm, hero_topo, "OverheadCarryIdle", 36, hero_fwd, carry_idle_fn))

    # 2c. OverheadCarryWalk (27f = 0.90s loop): grounded braced heavy-load walk cycle
    def carry_walk_fn(u, f):
        ph = u * math.tau
        s = math.sin(ph)
        c = math.cos(ph)
        p = dict(CARRY_BASE)
        p["pelvis_off"] = Vector((s * 0.04, 0.0, -0.08 + abs(c) * 0.035))
        p["pelvis_yaw"] = s * 7.0
        p["spine_yaw"] = -s * 8.0
        p["spine_pitch"] = -4.0 + abs(c) * 3.0
        p["spine_roll"] = -s * 4.0
        # Grounded foot cycle with slight lift on swing leg
        l_swing = max(0.0, -c)
        r_swing = max(0.0, c)
        p["l_foot_off"] = (-0.11, s * 0.28, l_swing * 0.10)
        p["r_foot_off"] = (0.11, -s * 0.28, r_swing * 0.10)
        p["l_foot_pitch"] = s * 10.0
        p["r_foot_pitch"] = -s * 10.0
        p["l_upper"] = (-0.30, 0.15 + s * 0.04, 0.94)
        p["r_upper"] = (0.30, 0.15 - s * 0.04, 0.94)
        return p
    new_actions.append(author_clip(hero_arm, hero_topo, "OverheadCarryWalk", 27, hero_fwd, carry_walk_fn))

    # 2d. OverheadThrow (36f = 1.20s): Mixamo 5-Phase Heavy Overhead Throw!
    #   f0-11 (u=0.00..0.31): Anticipation / Wind-Up (lunge back, spine arch -28 deg, arms cock behind head)
    #   f12-19 (u=0.33..0.53): Explosive Power Drive (hips/torso whip forward, arms catapult overhead)
    #   f20    (u=0.56):       RELEASE PEAK (arms full ext 45 deg fwd-up, back heel raised)
    #   f21-28 (u=0.58..0.78): Follow-Through (arms sweep down past waist, torso leans +40 deg)
    #   f29-36 (u=0.81..1.00): Recovery back to balanced Idle
    throw_kfs = [
        (0.00, CARRY_BASE),
        (0.31, {  # f11: full coiled wind-up behind head
            "pelvis_off": Vector((0.0, -0.14, -0.13)),
            "pelvis_pitch": -8.0, "pelvis_yaw": -6.0, "pelvis_roll": 0.0,
            "spine_pitch": -28.0, "spine_yaw": -4.0, "spine_roll": 0.0,
            "head_pitch": -22.0, "shrug": 18.0, "grip": 0.95,
            "l_upper": (-0.28, -0.45, 0.85), "l_fore": (0.10, -0.78, 0.62), "l_hand": (0.08, -0.82, 0.56),
            "r_upper": (0.28, -0.45, 0.85), "r_fore": (-0.10, -0.78, 0.62), "r_hand": (-0.08, -0.82, 0.56),
            "l_foot_off": (-0.14, 0.24, 0.0), "r_foot_off": (0.14, -0.32, 0.0),
            "l_foot_pitch": 0.0, "r_foot_pitch": 8.0,
        }),
        (0.56, {  # f20: RELEASE PEAK — arms fully extended 45 deg forward-upward!
            "pelvis_off": Vector((0.0, 0.14, -0.05)),
            "pelvis_pitch": 12.0, "pelvis_yaw": 4.0, "pelvis_roll": 0.0,
            "spine_pitch": 24.0, "spine_yaw": 2.0, "spine_roll": 0.0,
            "head_pitch": -6.0, "shrug": 12.0, "grip": 0.05,
            "l_upper": (-0.22, 0.72, 0.66), "l_fore": (0.08, 0.76, 0.65), "l_hand": (0.0, 0.82, 0.57),
            "r_upper": (0.22, 0.72, 0.66), "r_fore": (-0.08, 0.76, 0.65), "r_hand": (0.0, 0.82, 0.57),
            "l_foot_off": (-0.13, 0.30, 0.0), "r_foot_off": (0.13, -0.30, 0.08),
            "l_foot_pitch": -4.0, "r_foot_pitch": 26.0,
        }),
        (0.78, {  # f28: Follow-Through recoil — arms swept downward past hips, torso bent forward
            "pelvis_off": Vector((0.0, 0.16, -0.15)),
            "pelvis_pitch": 16.0, "pelvis_yaw": 2.0, "pelvis_roll": 0.0,
            "spine_pitch": 36.0, "spine_yaw": 0.0, "spine_roll": 0.0,
            "head_pitch": 10.0, "shrug": 0.0, "grip": 0.0,
            "l_upper": (-0.24, 0.74, -0.63), "l_fore": (0.06, 0.62, -0.78), "l_hand": (0.0, 0.55, -0.83),
            "r_upper": (0.24, 0.74, -0.63), "r_fore": (-0.06, 0.62, -0.78), "r_hand": (0.0, 0.55, -0.83),
            "l_foot_off": (-0.13, 0.28, 0.0), "r_foot_off": (0.13, -0.22, 0.04),
            "l_foot_pitch": 0.0, "r_foot_pitch": 16.0,
        }),
        (1.00, IDLE_POSE),
    ]
    new_actions.append(author_clip(hero_arm, hero_topo, "OverheadThrow", 36, hero_fwd, lambda u, f: sample_keyframes(throw_kfs, u)))

    # Push all 8 new actions onto NLA tracks so Blender glTF exporter exports every single one cleanly!
    hero_arm.animation_data_create()
    hero_arm.animation_data.action = None
    for act in new_actions:
        tr = hero_arm.animation_data.nla_tracks.new()
        tr.name = act.name
        strip = tr.strips.new(act.name, 0, act)
        strip.name = act.name
        print(f"  NLA READY: {act.name} frames=[{int(act.frame_range[0])},{int(act.frame_range[1])}]")

    # Export minimal GLB containing ONLY armature + animations (no redundant meshes/textures)
    bpy.ops.object.select_all(action="DESELECT")
    hero_arm.select_set(True)
    bpy.context.view_layer.objects.active = hero_arm
    os.makedirs(os.path.dirname(OUT_EXTRA_GLB), exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=OUT_EXTRA_GLB,
        export_format="GLB",
        use_selection=True,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_frame_range=False,
        export_force_sampling=True,
        export_frame_step=1,
        export_optimize_animation_size=False,
        export_yup=True,
        export_skins=False,
        export_materials="NONE",
    )
    print(f"EXPORTED EXTRA GLB: {OUT_EXTRA_GLB} ({os.path.getsize(OUT_EXTRA_GLB):,} bytes)")


if __name__ == "__main__":
    main()
