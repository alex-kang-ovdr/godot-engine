"""
Blender 4.3 headless script to author and retarget 7 dedicated combat & 4-dir get-up clips on sk_hero:
  1. Hero_GetUp_Front  (retargeted from ALS_CLF_GetUp_Front.fbx + 10f standing finish to Hero Idle)
  2. Hero_GetUp_Back   (retargeted from ALS_CLF_GetUp_Back.fbx + 10f standing finish to Hero Idle)
  3. Hero_GetUp_Left   (45f dedicated left-side-lying roll-up to standing Hero Idle)
  4. Hero_GetUp_Right  (45f dedicated right-side-lying roll-up to standing Hero Idle)
  5. Hero_AirLauncher  (28f rising broadsword uppercut cleave)
  6. Hero_AirAttack    (22f mid-air tucked juggle slash)
  7. Hero_AirSlam      (26f mid-air overhead downward helm-breaker slam)

Exports ONLY the 7 new animations to OUT_EXTRA_GLB for surgical merge via merge_glb_animations.py.
"""
import math
import os
import bpy
from mathutils import Matrix, Quaternion, Vector

BASE_HERO_GLB = os.environ.get(
    "HERO_BASE_GLB",
    r"C:\Users\taru0\.t3\userdata\providers\antigravity\ac0a3dfd6dddb20962cecff6ee5fe65e19d3923be20e52c5ab52ff877f7e4c32\antigravity-acp\brain\2873dc17-5f5b-4cf6-9b45-72fb6ff645d5\scratch\hero_rig_100_backup.glb",
)
ALS_EXPORTS_DIR = r"D:\Github\output\motion-studio-grand-demo-kit\scratch_ue_als\exports"
OVDR_CLIPS_JSON = os.environ.get(
    "OVDR_CLIPS_JSON",
    r"D:\Github\GoDotProjects-worktrees\Godot-Refactoring-MotionStudio\playforge\motion_studio\samples\hero\.local-assets\ovdr_guard_and_hit_clips.json",
)
OUT_EXTRA_GLB = os.environ.get(
    "HERO_OUT_EXTRA_GLB",
    r"C:\Users\taru0\.t3\userdata\providers\antigravity\ac0a3dfd6dddb20962cecff6ee5fe65e19d3923be20e52c5ab52ff877f7e4c32\antigravity-acp\brain\2873dc17-5f5b-4cf6-9b45-72fb6ff645d5\scratch\hero_extra_10_anims.glb",
)

FPS = 30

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


def smoother01(t: float) -> float:
    x = max(0.0, min(1.0, t))
    return x * x * x * (x * (x * 6.0 - 15.0) + 10.0)


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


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


def rot_axis_mat(axis: Vector, deg: float) -> Matrix:
    if axis.length < 1e-6:
        return Matrix.Identity(3)
    return Matrix.Rotation(math.radians(deg), 3, axis.normalized())


def align_vec_rot(src_v: Vector, dst_v: Vector) -> Matrix:
    if src_v.length < 1e-6 or dst_v.length < 1e-6:
        return Matrix.Identity(3)
    return src_v.normalized().rotation_difference(dst_v.normalized()).to_matrix()


def solve_2bone_ik(hip: Vector, target: Vector, len1: float, len2: float, knee_hint_dir: Vector) -> Vector:
    to_t = target - hip
    dist = to_t.length
    max_d = max(0.01, len1 + len2 - 0.004)
    min_d = abs(len1 - len2) + 0.004
    dist = max(min_d, min(max_d, dist))
    dir_t = to_t.normalized() if to_t.length > 1e-5 else Vector((0.0, 0.0, -1.0))
    cos_a = (len1 * len1 + dist * dist - len2 * len2) / max(1e-6, 2.0 * len1 * dist)
    cos_a = max(-1.0, min(1.0, cos_a))
    sin_a = math.sqrt(max(0.0, 1.0 - cos_a * cos_a))
    bend = knee_hint_dir - dir_t * knee_hint_dir.dot(dir_t)
    if bend.length < 1e-5:
        bend = Vector((0.0, 1.0, 0.0))
    bend.normalize()
    return hip + (dir_t * cos_a + bend * sin_a) * len1


def sample_bone_axes(arm, hero_fwd: Vector, frame_idx: int):
    up = Vector((0.0, 0.0, 1.0))
    right = hero_fwd.cross(up).normalized()
    bpy.context.scene.frame_set(frame_idx)
    bpy.context.view_layer.update()
    rib_b = arm.data.bones["Ribcage"]
    rib_pb = arm.pose.bones["Ribcage"]
    rib_rest_r3 = (arm.matrix_world @ rib_b.matrix_local).to_3x3().normalized()
    rib_cur_r3 = (arm.matrix_world @ rib_pb.matrix).to_3x3().normalized()
    delta = rib_cur_r3 @ rib_rest_r3.transposed()
    chest_fwd = (delta @ hero_fwd).normalized()
    char_right = (delta @ right).normalized()
    pel_pos = pose_bone_world_pos(arm, "Pelvis")
    head_pos = pose_bone_world_pos(arm, "Head")
    return chest_fwd, char_right, pel_pos, head_pos


def print_diag(arm, label: str, frame_indices: list, hero_fwd: Vector):
    up = Vector((0.0, 0.0, 1.0))
    right = hero_fwd.cross(up).normalized()
    scene = bpy.context.scene
    print(f"DIAG [{label}]:")
    for f in frame_indices:
        cfwd, cright, _, _ = sample_bone_axes(arm, hero_fwd, f)
        def rel(bn):
            p = pose_bone_world_pos(arm, bn)
            return f"({p.dot(right):+.2f},{p.dot(hero_fwd):+.2f},{p.z:+.2f})"
        print(
            f"  f={f:02d} Pel={rel('Pelvis')} Hd={rel('Head')} "
            f"LH={rel('LeftArmPalm')} RH={rel('RightArmPalm')} "
            f"LF={rel('LeftLegFoot')} RF={rel('RightLegFoot')} "
            f"chestFwd.z={cfwd.z:+.2f} charRight.z={cright.z:+.2f}"
        )


def build_standing_finish_rots(hero_arm, hero_topo, hero_fwd: Vector):
    """Natural relaxed Hero standing pose matching Hero Idle height & feet."""
    up = Vector((0.0, 0.0, 1.0))
    right = hero_fwd.cross(up).normalized()
    rest_pos = {b.name: bone_world_pos(hero_arm, b.name) for b in hero_topo}
    rest_r3 = {b.name: (hero_arm.matrix_world @ b.matrix_local).to_3x3().normalized() for b in hero_topo}
    def cvec(v):
        return right * v[0] + hero_fwd * v[1] + up * v[2]
    world_rots = {}
    for b in hero_topo:
        world_rots[b.name] = rest_r3[b.name].copy()
    def aim(bn, cn, vec):
        world_rots[bn] = align_vec_rot(rest_pos[cn] - rest_pos[bn], cvec(vec)) @ rest_r3[bn]
    aim("LeftArmUpperarm", "LeftArmForearm", (-0.18, 0.06, -0.98))
    aim("LeftArmForearm", "LeftArmPalm", (-0.08, 0.22, -0.97))
    aim("RightArmUpperarm", "RightArmForearm", (0.18, 0.06, -0.98))
    aim("RightArmForearm", "RightArmPalm", (0.08, 0.22, -0.97))
    pel_pos = Vector((rest_pos["Pelvis"].x, rest_pos["Pelvis"].y, rest_pos["Pelvis"].z - 0.013))
    return world_rots, pel_pos


def retarget_als_getup_with_stand(hero_arm, hero_topo, fbx_path: str, action_name: str, hero_fwd: Vector, stand_frames: int = 10):
    print(f"\n=== Retargeting {action_name} from {os.path.basename(fbx_path)} (+{stand_frames}f stand finish) ===")
    before = set(bpy.data.objects)
    bpy.ops.import_scene.fbx(filepath=fbx_path, automatic_bone_orientation=False, use_anim=True)
    added = [o for o in bpy.data.objects if o not in before]
    src_arm = find_armature(added)
    if src_arm is None:
        raise RuntimeError(f"No armature found in {fbx_path}")

    bpy.context.view_layer.update()
    src_act = src_arm.animation_data.action if src_arm.animation_data else None
    if src_act is None:
        raise RuntimeError(f"No animation action in {fbx_path}")
    f_start = int(round(src_act.frame_range[0]))
    f_end = int(round(src_act.frame_range[1]))
    scene = bpy.context.scene
    scene.render.fps = FPS

    src_fwd = get_horiz_fwd(src_arm, "foot_l", "ball_l")
    angle = math.atan2(
        src_fwd.x * hero_fwd.y - src_fwd.y * hero_fwd.x,
        src_fwd.x * hero_fwd.x + src_fwd.y * hero_fwd.y,
    )
    align_r3 = Matrix.Rotation(angle, 3, "Z")
    src_pelvis_rest = bone_world_pos(src_arm, "pelvis")
    hero_pelvis_rest = bone_world_pos(hero_arm, "Pelvis")
    height_scale = hero_pelvis_rest.z / max(0.05, src_pelvis_rest.z)

    src_rest_r3 = {
        sn: (src_arm.matrix_world @ src_arm.data.bones[sn].matrix_local).to_3x3().normalized()
        for sn in BONE_MAP if sn in src_arm.data.bones
    }
    hero_rest_r3 = {
        b.name: (hero_arm.matrix_world @ b.matrix_local).to_3x3().normalized()
        for b in hero_topo
    }

    scene.frame_set(f_end)
    bpy.context.view_layer.update()
    p_end = pose_bone_world_pos(src_arm, "pelvis").copy()
    r_end = pose_bone_world_pos(src_arm, "root").copy() if "root" in src_arm.pose.bones else Vector()
    end_rel_xy = p_end - r_end
    end_rel_xy.z = 0.0

    reset_pose(hero_arm)
    hero_arm.animation_data_create()
    dst_act = bpy.data.actions.new(name=action_name)
    hero_arm.animation_data.action = dst_act

    prev_q = {}
    last_local_quats = {}
    last_pel_world = hero_pelvis_rest.copy()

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
        if "Spine2" in world_deltas and "Ribcage" in world_deltas:
            q_s2 = world_deltas["Spine2"].to_quaternion().normalized()
            q_rb = world_deltas["Ribcage"].to_quaternion().normalized()
            if q_s2.dot(q_rb) < 0.0:
                q_rb = -q_rb
            world_deltas["Spine3"] = q_s2.slerp(q_rb, 0.35).to_matrix()
            world_deltas["Spine4"] = q_s2.slerp(q_rb, 0.70).to_matrix()

        src_p_w = pose_bone_world_pos(src_arm, "pelvis")
        src_r_w = pose_bone_world_pos(src_arm, "root") if "root" in src_arm.pose.bones else Vector()
        rel = src_p_w - src_r_w
        rel.x -= end_rel_xy.x
        rel.y -= end_rel_xy.y
        rel_rot = align_r3 @ rel
        dst_p_w = Vector((
            hero_pelvis_rest.x + rel_rot.x * height_scale,
            hero_pelvis_rest.y + rel_rot.y * height_scale,
            max(0.10, src_p_w.z * height_scale),
        ))
        last_pel_world = dst_p_w.copy()

        for b in hero_topo:
            pb = hero_arm.pose.bones[b.name]
            if b.name == "Root":
                arm_rots_cache["Root"] = b.matrix_local.to_3x3().normalized()
                pb.rotation_quaternion = Quaternion((1.0, 0.0, 0.0, 0.0))
                pb.location = (0.0, 0.0, 0.0)
                pb.keyframe_insert(data_path="rotation_quaternion", frame=out_f)
                pb.keyframe_insert(data_path="location", frame=out_f)
                continue
            if b.name in world_deltas:
                desired_w = world_deltas[b.name] @ hero_rest_r3[b.name]
            else:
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
            last_local_quats[b.name] = q.copy()
            if b.name == "Pelvis":
                pb.location = world_to_pose_location(hero_arm, b, dst_p_w)
                pb.keyframe_insert(data_path="location", frame=out_f)

    # Smooth standing finish from ALS crouched end pose -> Hero standing Idle
    stand_world_rots, stand_pel_w = build_standing_finish_rots(hero_arm, hero_topo, hero_fwd)
    stand_quats = {}
    stand_cache = {}
    for b in hero_topo:
        if b.name == "Root":
            stand_cache["Root"] = b.matrix_local.to_3x3().normalized()
            continue
        stand_quats[b.name] = compute_local_quat_from_world_rot(hero_arm, b, stand_world_rots[b.name], stand_cache)

    base_end_f = f_end - f_start
    for sf in range(1, stand_frames + 1):
        out_f = base_end_f + sf
        t = smoother01(sf / float(stand_frames))
        pel_now = last_pel_world.lerp(stand_pel_w, t)
        for b in hero_topo:
            pb = hero_arm.pose.bones[b.name]
            if b.name == "Root":
                pb.rotation_quaternion = Quaternion((1.0, 0.0, 0.0, 0.0))
                pb.location = (0.0, 0.0, 0.0)
                pb.keyframe_insert(data_path="rotation_quaternion", frame=out_f)
                pb.keyframe_insert(data_path="location", frame=out_f)
                continue
            if b.name in last_local_quats and b.name in stand_quats:
                qa = last_local_quats[b.name]
                qb = stand_quats[b.name]
                if qa.dot(qb) < 0.0:
                    qb = -qb
                q = shortest_arc(qa.slerp(qb, t), prev_q, b.name)
                pb.rotation_quaternion = q
                pb.keyframe_insert(data_path="rotation_quaternion", frame=out_f)
            if b.name == "Pelvis":
                pb.location = world_to_pose_location(hero_arm, b, pel_now)
                pb.keyframe_insert(data_path="location", frame=out_f)

    tot_f = base_end_f + stand_frames
    print_diag(hero_arm, action_name, [0, tot_f // 4, tot_f // 2, (tot_f * 3) // 4, tot_f], hero_fwd)
    cf0, _, _, _ = sample_bone_axes(hero_arm, hero_fwd, 0)
    if action_name == "Hero_GetUp_Front" and cf0.z > -0.60:
        print(f"WARNING: {action_name} frame-0 chestFwd.z={cf0.z:+.2f} expected < -0.60!")
    if action_name == "Hero_GetUp_Back" and cf0.z < 0.60:
        print(f"WARNING: {action_name} frame-0 chestFwd.z={cf0.z:+.2f} expected > +0.60!")

    for o in added:
        bpy.data.objects.remove(o, do_unlink=True)
    if src_act and src_act.users == 0:
        bpy.data.actions.remove(src_act)

    dst_act.use_fake_user = True
    return dst_act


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

    def cvec(v):
        return right * v[0] + hero_fwd * v[1] + up * v[2]

    def aim_world(world_rots, bone_name, child_name, target_dir: Vector, twist_deg: float = 0.0):
        rest_vec = rest_pos[child_name] - rest_pos[bone_name]
        r_mat = align_vec_rot(rest_vec, target_dir)
        if abs(twist_deg) > 1e-4:
            r_mat = rot_axis_mat(target_dir, twist_deg) @ r_mat
        world_rots[bone_name] = r_mat @ rest_r3[bone_name]

    for f in range(num_frames + 1):
        u = f / float(num_frames)
        spec = sample_fn(u, f)

        pelvis_pitch = spec.get("pelvis_pitch", 0.0)
        pelvis_yaw = spec.get("pelvis_yaw", 0.0)
        pelvis_roll = spec.get("pelvis_roll", 0.0)
        pelvis_off = spec.get("pelvis_off", Vector((0.0, 0.0, 0.0)))

        spine_pitch = spec.get("spine_pitch", 0.0)
        spine_yaw = spec.get("spine_yaw", 0.0)
        spine_roll = spec.get("spine_roll", 0.0)
        head_pitch = spec.get("head_pitch", 0.0)
        head_yaw = spec.get("head_yaw", 0.0)

        p_delta = rot_axis_mat(up, pelvis_yaw) @ rot_axis_mat(left, pelvis_pitch) @ rot_axis_mat(hero_fwd, pelvis_roll)
        desired_pelvis_pos = rest_pos["Pelvis"] + right * pelvis_off.x + hero_fwd * pelvis_off.y + up * pelvis_off.z

        world_rots = {}
        world_rots["Pelvis"] = p_delta @ rest_r3["Pelvis"]

        for sname, frac in [("Spine1", 0.25), ("Spine2", 0.50), ("Spine3", 0.72), ("Spine4", 0.88), ("Ribcage", 1.0)]:
            sd = rot_axis_mat(up, spine_yaw * frac) @ rot_axis_mat(left, spine_pitch * frac) @ rot_axis_mat(hero_fwd, spine_roll * frac)
            world_rots[sname] = sd @ p_delta @ rest_r3[sname]

        # Head follows torso roll naturally on side-lying frames, keeps gaze upright when standing
        head_follow = float(spec.get("head_follow", 0.0))
        if head_follow > 0.01:
            rib_delta = world_rots["Ribcage"] @ rest_r3["Ribcage"].transposed()
            h_loc = rot_axis_mat(up, head_yaw) @ rot_axis_mat(left, head_pitch)
            q_rib = rib_delta.to_quaternion().normalized()
            q_h = (h_loc @ rib_delta).to_quaternion().normalized()
            if q_rib.dot(q_h) < 0.0:
                q_h = -q_h
            world_rots["Neck1"] = (q_rib.slerp(q_h, 0.45).to_matrix()) @ rest_r3["Neck1"]
            world_rots["Neck2"] = (q_rib.slerp(q_h, 0.75).to_matrix()) @ rest_r3["Neck2"]
            world_rots["Head"] = (q_rib.slerp(q_h, 1.0).to_matrix()) @ rest_r3["Head"]
        else:
            tot_pitch = pelvis_pitch + spine_pitch
            neck_delta = rot_axis_mat(left, head_pitch - tot_pitch * 0.45) @ rot_axis_mat(up, (pelvis_yaw + spine_yaw) * 0.2 + head_yaw)
            world_rots["Neck1"] = neck_delta @ rest_r3["Neck1"]
            world_rots["Neck2"] = neck_delta @ rest_r3["Neck2"]
            world_rots["Head"] = rot_axis_mat(left, head_pitch - tot_pitch * 0.25) @ rot_axis_mat(up, head_yaw) @ rest_r3["Head"]

        shrug = spec.get("shrug", 0.0)
        world_rots["LeftArmCollarbone"] = rot_axis_mat(hero_fwd, -shrug) @ world_rots["Ribcage"] @ (rest_r3["Ribcage"].transposed() @ rest_r3["LeftArmCollarbone"])
        world_rots["RightArmCollarbone"] = rot_axis_mat(hero_fwd, shrug) @ world_rots["Ribcage"] @ (rest_r3["Ribcage"].transposed() @ rest_r3["RightArmCollarbone"])

        # Arms in character world space
        aim_world(world_rots, "LeftArmUpperarm", "LeftArmForearm", cvec(spec["l_upper"]), spec.get("l_twist", 0.0))
        aim_world(world_rots, "LeftArmForearm", "LeftArmPalm", cvec(spec["l_fore"]), 0.0)
        aim_world(world_rots, "LeftArmPalm", "LeftDigit31", cvec(spec["l_hand"]), 0.0)

        aim_world(world_rots, "RightArmUpperarm", "RightArmForearm", cvec(spec["r_upper"]), spec.get("r_twist", 0.0))
        aim_world(world_rots, "RightArmForearm", "RightArmPalm", cvec(spec["r_fore"]), 0.0)
        aim_world(world_rots, "RightArmPalm", "RightArmDigit31", cvec(spec["r_hand"]), 0.0)

        # Legs: blend cleanly between direct body-relative vectors (for lying/airborne) and 2-bone floor IK (for standing)
        leg_ik_w = float(spec.get("leg_ik_w", 1.0))
        l_dir_th = None; l_dir_cf = None; r_dir_th = None; r_dir_cf = None
        if leg_ik_w > 0.001:
            l_hip_w = desired_pelvis_pos + p_delta @ (rest_pos["LeftLegThigh1"] - rest_pos["Pelvis"])
            r_hip_w = desired_pelvis_pos + p_delta @ (rest_pos["RightLegThigh1"] - rest_pos["Pelvis"])
            l_foot_tgt = rest_pos["LeftLegFoot"] + cvec(spec.get("l_foot_off", (0.0, 0.0, 0.0)))
            r_foot_tgt = rest_pos["RightLegFoot"] + cvec(spec.get("r_foot_off", (0.0, 0.0, 0.0)))
            l_knee_hint = (hero_fwd - right * 0.14).normalized()
            r_knee_hint = (hero_fwd + right * 0.14).normalized()
            l_knee_w = solve_2bone_ik(l_hip_w, l_foot_tgt, l_len1, l_len2, l_knee_hint)
            r_knee_w = solve_2bone_ik(r_hip_w, r_foot_tgt, r_len1, r_len2, r_knee_hint)
            l_dir_th = (l_knee_w - l_hip_w).normalized()
            l_dir_cf = (l_foot_tgt - l_knee_w).normalized()
            r_dir_th = (r_knee_w - r_hip_w).normalized()
            r_dir_cf = (r_foot_tgt - r_knee_w).normalized()

        if leg_ik_w < 0.999:
            l_d_th_w = cvec(spec["l_thigh_dir"]).normalized()
            l_d_cf_w = cvec(spec["l_calf_dir"]).normalized()
            r_d_th_w = cvec(spec["r_thigh_dir"]).normalized()
            r_d_cf_w = cvec(spec["r_calf_dir"]).normalized()
            if leg_ik_w <= 0.001:
                l_dir_th, l_dir_cf, r_dir_th, r_dir_cf = l_d_th_w, l_d_cf_w, r_d_th_w, r_d_cf_w
            else:
                l_dir_th = l_d_th_w.lerp(l_dir_th, leg_ik_w).normalized()
                l_dir_cf = l_d_cf_w.lerp(l_dir_cf, leg_ik_w).normalized()
                r_dir_th = r_d_th_w.lerp(r_dir_th, leg_ik_w).normalized()
                r_dir_cf = r_d_cf_w.lerp(r_dir_cf, leg_ik_w).normalized()

        aim_world(world_rots, "LeftLegThigh1", "LeftLegCalf", l_dir_th, 0.0)
        aim_world(world_rots, "LeftLegCalf", "LeftLegFoot", l_dir_cf, 0.0)
        aim_world(world_rots, "RightLegThigh1", "RightLegCalf", r_dir_th, 0.0)
        aim_world(world_rots, "RightLegCalf", "RightLegFoot", r_dir_cf, 0.0)

        l_foot_pitch = spec.get("l_foot_pitch", 0.0)
        r_foot_pitch = spec.get("r_foot_pitch", 0.0)
        l_foot_base = (p_delta if leg_ik_w < 0.35 else Matrix.Identity(3))
        r_foot_base = (p_delta if leg_ik_w < 0.35 else Matrix.Identity(3))
        world_rots["LeftLegFoot"] = rot_axis_mat(left, l_foot_pitch) @ l_foot_base @ rest_r3["LeftLegFoot"]
        world_rots["RightLegFoot"] = rot_axis_mat(left, r_foot_pitch) @ r_foot_base @ rest_r3["RightLegFoot"]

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
                        curl_axis = curl_dir.cross(up)
                        if curl_axis.length < 1e-4:
                            curl_axis = left
                        world_rots[bn] = rot_axis_mat(curl_axis, base_curl * seg_scale * grip) @ p_delta_loc @ rest_r3[bn]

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

    print_diag(hero_arm, action_name, [0, num_frames // 4, num_frames // 2, (num_frames * 3) // 4, num_frames], hero_fwd)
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


def mirror_side_pose(pose: dict) -> dict:
    """Exact left<->right mirror in (right, fwd, up) character space."""
    m = dict(pose)
    m["pelvis_roll"] = -pose.get("pelvis_roll", 0.0)
    m["pelvis_yaw"] = -pose.get("pelvis_yaw", 0.0)
    m["spine_roll"] = -pose.get("spine_roll", 0.0)
    m["spine_yaw"] = -pose.get("spine_yaw", 0.0)
    m["head_yaw"] = -pose.get("head_yaw", 0.0)
    po = pose.get("pelvis_off", Vector((0.0, 0.0, 0.0)))
    m["pelvis_off"] = Vector((-po.x, po.y, po.z))
    def fv(v):
        return (-v[0], v[1], v[2])
    m["l_upper"] = fv(pose["r_upper"])
    m["l_fore"] = fv(pose["r_fore"])
    m["l_hand"] = fv(pose["r_hand"])
    m["r_upper"] = fv(pose["l_upper"])
    m["r_fore"] = fv(pose["l_fore"])
    m["r_hand"] = fv(pose["l_hand"])
    m["l_thigh_dir"] = fv(pose["r_thigh_dir"])
    m["l_calf_dir"] = fv(pose["r_calf_dir"])
    m["r_thigh_dir"] = fv(pose["l_thigh_dir"])
    m["r_calf_dir"] = fv(pose["l_calf_dir"])
    m["l_foot_off"] = fv(pose["r_foot_off"])
    m["r_foot_off"] = fv(pose["l_foot_off"])
    m["l_foot_pitch"] = pose.get("r_foot_pitch", 0.0)
    m["r_foot_pitch"] = pose.get("l_foot_pitch", 0.0)
    m["l_twist"] = -pose.get("r_twist", 0.0)
    m["r_twist"] = -pose.get("l_twist", 0.0)
    return m


import json


def ue_to_mat_and_pos(arr):
    px, py, pz, qx, qy, qz, qw = [float(x) for x in arr]
    # UE cm -> m, Blender Quaternion takes (w, x, y, z)
    q = Quaternion((qw, qx, qy, qz)).normalized()
    return Vector((px * 0.01, py * 0.01, pz * 0.01)), q.to_matrix()


def retarget_oda_json_clip(
    hero_arm,
    hero_topo,
    oda_data: dict,
    clip_key: str,
    action_name: str,
    hero_fwd: Vector,
    loop_close: bool = False,
    ground_feet: bool = True,
    fist_grip: float = 0.0,
    unrotate_stance_yaw: bool = False,
):
    clip = oda_data["clips"][clip_key]
    frames = clip["frames"]
    print(f"\n=== Retargeting ODA {clip_key} -> {action_name} ({len(frames)} keys @ {clip.get('fps', 30)}fps) ===")

    up = Vector((0.0, 0.0, 1.0))
    right = hero_fwd.cross(up).normalized()
    # UE left-handed Z-up: (+1,0,0)=Left, (0,+1,0)=Fwd, (0,0,+1)=Up.
    # Reflection matrix M maps UE vectors into Blender hero frame (-right, hero_fwd, up).
    # Conjugation M @ dR_ue @ M.T stays a proper SO(3) rotation (det = +1).
    M = Matrix((
        (-right.x, hero_fwd.x, up.x),
        (-right.y, hero_fwd.y, up.y),
        (-right.z, hero_fwd.z, up.z),
    ))
    assert abs(abs(M.determinant()) - 1.0) < 1e-4, f"Unexpected M det={M.determinant()}"
    MT = M.transposed()

    oda_rest = {}
    for bn, arr in oda_data["rest_world"].items():
        oda_rest[bn] = ue_to_mat_and_pos(arr)

    oda_to_hero = {
        "LowerTorso": "Pelvis",
        "UpperTorso01": "Spine2",
        "UpperTorso02": "Ribcage",
        "Head": "Head",
        "LeftUpperArm": "LeftArmUpperarm",
        "LeftLowerArm": "LeftArmForearm",
        "LeftHand": "LeftArmPalm",
        "RightUpperArm": "RightArmUpperarm",
        "RightLowerArm": "RightArmForearm",
        "RightHand": "RightArmPalm",
        "LeftUpperLeg": "LeftLegThigh1",
        "LeftLowerLeg": "LeftLegCalf",
        "LeftFoot": "LeftLegFoot",
        "RightUpperLeg": "RightLegThigh1",
        "RightLowerLeg": "RightLegCalf",
        "RightFoot": "RightLegFoot",
    }
    limb_children = {
        "LeftUpperArm": ("LeftLowerArm", "LeftArmForearm"),
        "LeftLowerArm": ("LeftHand", "LeftArmPalm"),
        "RightUpperArm": ("RightLowerArm", "RightArmForearm"),
        "RightLowerArm": ("RightHand", "RightArmPalm"),
        "LeftUpperLeg": ("LeftLowerLeg", "LeftLegCalf"),
        "LeftLowerLeg": ("LeftFoot", "LeftLegFoot"),
        "RightUpperLeg": ("RightLowerLeg", "RightLegCalf"),
        "RightLowerLeg": ("RightFoot", "RightLegFoot"),
    }

    hero_rest_pos = {b.name: bone_world_pos(hero_arm, b.name) for b in hero_topo}
    hero_rest_r3 = {b.name: (hero_arm.matrix_world @ b.matrix_local).to_3x3().normalized() for b in hero_topo}
    rest_min_foot_z = min(hero_rest_pos["LeftLegFoot"].z, hero_rest_pos["RightLegFoot"].z)

    r_corr = {}
    for oda_b, (oda_ch, hero_ch) in limb_children.items():
        hero_b = oda_to_hero[oda_b]
        if hero_b in hero_rest_pos and hero_ch in hero_rest_pos:
            v_oda = M @ (oda_rest[oda_ch][0] - oda_rest[oda_b][0])
            v_hero = hero_rest_pos[hero_ch] - hero_rest_pos[hero_b]
            r_corr[hero_b] = align_vec_rot(v_hero, v_oda)

    # Optional stance yaw alignment (e.g. align side-bladed guard toward opponent straight ahead)
    yaw_fix = Matrix.Identity(3)
    if unrotate_stance_yaw and frames:
        f0 = frames[0]
        lu_p, _ = ue_to_mat_and_pos(f0["LeftUpperArm"])
        ru_p, _ = ue_to_mat_and_pos(f0["RightUpperArm"])
        cur_right_b = M @ (ru_p - lu_p)
        cur_right_b.z = 0.0
        if cur_right_b.length > 1e-4:
            cur_right_b.normalize()
            # Keep a subtle ~20 deg bladed martial arts stance instead of unnatural 0 deg square-on
            ang = math.atan2(
                cur_right_b.x * right.y - cur_right_b.y * right.x,
                cur_right_b.x * right.x + cur_right_b.y * right.y,
            )
            yaw_fix = Matrix.Rotation(ang * 0.65, 3, "Z")

    oda_pel_rest = oda_rest["LowerTorso"][0]
    hero_pel_rest = hero_rest_pos["Pelvis"]
    height_scale = hero_pel_rest.z / max(0.05, oda_pel_rest.z)

    reset_pose(hero_arm)
    hero_arm.animation_data_create()
    dst_act = bpy.data.actions.new(name=action_name)
    hero_arm.animation_data.action = dst_act
    prev_q = {}

    f0_quats = {}
    f0_pel_loc = None

    for fi, fdata in enumerate(frames):
        world_deltas = {}
        for oda_b, hero_b in oda_to_hero.items():
            if oda_b not in fdata:
                continue
            _, r_anim = ue_to_mat_and_pos(fdata[oda_b])
            _, r_ref = oda_rest[oda_b]
            d_ue = r_anim @ r_ref.transposed()
            d_b = yaw_fix @ M @ d_ue @ MT @ yaw_fix.transposed()
            world_deltas[hero_b] = d_b

        if "Pelvis" in world_deltas and "Spine2" in world_deltas:
            qp = world_deltas["Pelvis"].to_quaternion().normalized()
            qs2 = world_deltas["Spine2"].to_quaternion().normalized()
            if qp.dot(qs2) < 0.0:
                qs2 = -qs2
            world_deltas["Spine1"] = qp.slerp(qs2, 0.50).to_matrix()
        if "Spine2" in world_deltas and "Ribcage" in world_deltas:
            qs2 = world_deltas["Spine2"].to_quaternion().normalized()
            qrb = world_deltas["Ribcage"].to_quaternion().normalized()
            if qs2.dot(qrb) < 0.0:
                qrb = -qrb
            world_deltas["Spine3"] = qs2.slerp(qrb, 0.35).to_matrix()
            world_deltas["Spine4"] = qs2.slerp(qrb, 0.70).to_matrix()
        if "Ribcage" in world_deltas and "Head" in world_deltas:
            qrb = world_deltas["Ribcage"].to_quaternion().normalized()
            qhd = world_deltas["Head"].to_quaternion().normalized()
            if qrb.dot(qhd) < 0.0:
                qhd = -qhd
            world_deltas["Neck1"] = qrb.slerp(qhd, 0.35).to_matrix()

        oda_pel_p, _ = ue_to_mat_and_pos(fdata["LowerTorso"])
        pel_delta_b = yaw_fix @ M @ (oda_pel_p - oda_pel_rest)
        dst_p_w = Vector((
            hero_pel_rest.x + pel_delta_b.x * height_scale,
            hero_pel_rest.y + pel_delta_b.y * height_scale,
            max(0.15, hero_pel_rest.z + pel_delta_b.z * height_scale),
        ))

        arm_rots_cache = {}
        cur_quats = {}
        for b in hero_topo:
            pb = hero_arm.pose.bones[b.name]
            if b.name == "Root":
                arm_rots_cache["Root"] = b.matrix_local.to_3x3().normalized()
                pb.rotation_quaternion = Quaternion((1.0, 0.0, 0.0, 0.0))
                pb.location = (0.0, 0.0, 0.0)
                continue
            if b.name in world_deltas:
                corr = r_corr.get(b.name, Matrix.Identity(3))
                desired_w = world_deltas[b.name] @ corr @ hero_rest_r3[b.name]
                q = compute_local_quat_from_world_rot(hero_arm, b, desired_w, arm_rots_cache)
                cur_quats[b.name] = q
                pb.rotation_quaternion = q
            else:
                if b.parent and b.parent.name in arm_rots_cache:
                    local_rest = b.parent.matrix_local.to_3x3().normalized().transposed() @ b.matrix_local.to_3x3().normalized()
                    arm_rots_cache[b.name] = arm_rots_cache[b.parent.name] @ local_rest
                else:
                    arm_rots_cache[b.name] = b.matrix_local.to_3x3().normalized()
                # Optional relaxed fist curl for Guard stance
                if fist_grip > 0.0 and ("Digit" in b.name) and ("Leg" not in b.name):
                    curl_deg = 48.0 * fist_grip if b.name.endswith("1") else 58.0 * fist_grip
                    if "Digit1" in b.name:
                        curl_deg *= 0.45
                    pb.rotation_quaternion = Quaternion(Vector((0.0, 0.0, 1.0)), math.radians(curl_deg))
                else:
                    pb.rotation_quaternion = Quaternion((1.0, 0.0, 0.0, 0.0))
            if b.name == "Pelvis":
                pb.location = world_to_pose_location(hero_arm, b, dst_p_w)

        if ground_feet:
            bpy.context.view_layer.update()
            lf_z = pose_bone_world_pos(hero_arm, "LeftLegFoot").z
            rf_z = pose_bone_world_pos(hero_arm, "RightLegFoot").z
            dz = rest_min_foot_z - min(lf_z, rf_z)
            dst_p_w.z = max(0.15, dst_p_w.z + dz)
            hero_arm.pose.bones["Pelvis"].location = world_to_pose_location(hero_arm, hero_arm.data.bones["Pelvis"], dst_p_w)

        if loop_close and fi == len(frames) - 1 and f0_quats:
            for bn, q0 in f0_quats.items():
                hero_arm.pose.bones[bn].rotation_quaternion = q0.copy()
            hero_arm.pose.bones["Pelvis"].location = f0_pel_loc.copy()

        for b in hero_topo:
            pb = hero_arm.pose.bones[b.name]
            if b.name in cur_quats:
                q_s = shortest_arc(pb.rotation_quaternion, prev_q, b.name)
                pb.rotation_quaternion = q_s
                if fi == 0:
                    f0_quats[b.name] = q_s.copy()
            pb.keyframe_insert(data_path="rotation_quaternion", frame=fi)
            if b.name == "Root" or b.name == "Pelvis":
                if b.name == "Pelvis" and fi == 0:
                    f0_pel_loc = pb.location.copy()
                pb.keyframe_insert(data_path="location", frame=fi)

    tot = len(frames) - 1
    print_diag(hero_arm, action_name, [0, tot // 3, (tot * 2) // 3, tot], hero_fwd)
    dst_act.use_fake_user = True
    return dst_act


def main():
    clear_scene()
    bpy.context.scene.render.fps = FPS
    bpy.ops.import_scene.gltf(filepath=BASE_HERO_GLB)
    hero_arm = find_armature(bpy.data.objects)
    if hero_arm is None:
        raise RuntimeError("No armature in Hero rig.glb!")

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
    hero_pel_z = bone_world_pos(hero_arm, "Pelvis").z

    new_actions = []

    # 1-2. ALS Retargeted Front / Back Get-Ups (+10f standing finish to Hero Idle)
    for fname, aname in [
        ("ALS_CLF_GetUp_Front.fbx", "Hero_GetUp_Front"),
        ("ALS_CLF_GetUp_Back.fbx", "Hero_GetUp_Back"),
    ]:
        fp = os.path.join(ALS_EXPORTS_DIR, fname)
        if not os.path.exists(fp):
            raise FileNotFoundError(f"Missing ALS FBX: {fp}")
        new_actions.append(retarget_als_getup_with_stand(hero_arm, hero_topo, fp, aname, hero_fwd, 10))

    # Shared standing Idle pose for clean end frames
    STAND_IDLE = {
        "pelvis_off": Vector((0.0, 0.0, -0.013)),
        "pelvis_pitch": 0.0, "pelvis_yaw": 0.0, "pelvis_roll": 0.0,
        "spine_pitch": 3.0, "spine_yaw": 0.0, "spine_roll": 0.0,
        "head_pitch": 0.0, "head_yaw": 0.0, "head_follow": 0.0, "shrug": 0.0, "grip": 0.0,
        "l_upper": (-0.18, 0.06, -0.98), "l_fore": (-0.08, 0.25, -0.96), "l_hand": (0.0, 0.35, -0.94),
        "r_upper": (0.18, 0.06, -0.98), "r_fore": (0.08, 0.25, -0.96), "r_hand": (0.0, 0.35, -0.94),
        "leg_ik_w": 1.0,
        "l_thigh_dir": (0.0, 0.02, -1.0), "l_calf_dir": (0.0, -0.04, -1.0),
        "r_thigh_dir": (0.0, 0.02, -1.0), "r_calf_dir": (0.0, -0.04, -1.0),
        "l_foot_off": (0.0, 0.0, 0.0), "r_foot_off": (0.0, 0.0, 0.0),
        "l_foot_pitch": 0.0, "r_foot_pitch": 0.0,
    }

    SWORD_GUARD = {
        "pelvis_off": Vector((0.0, 0.0, -0.08)),
        "pelvis_pitch": 8.0, "pelvis_yaw": -10.0, "pelvis_roll": 0.0,
        "spine_pitch": 12.0, "spine_yaw": 10.0, "spine_roll": 0.0,
        "head_pitch": -8.0, "head_yaw": 0.0, "head_follow": 0.0, "shrug": 6.0, "grip": 0.9,
        "l_upper": (-0.42, 0.55, -0.72), "l_fore": (-0.10, 0.85, 0.51), "l_hand": (0.10, 0.90, 0.42),
        "r_upper": (0.42, 0.48, -0.77), "r_fore": (0.15, 0.88, -0.45), "r_hand": (0.10, 0.95, 0.28),
        "leg_ik_w": 1.0,
        "l_thigh_dir": (-0.10, 0.25, -0.96), "l_calf_dir": (-0.05, -0.25, -0.97),
        "r_thigh_dir": (0.10, -0.20, -0.97), "r_calf_dir": (0.05, -0.25, -0.97),
        "l_foot_off": (-0.14, 0.24, 0.0), "r_foot_off": (0.14, -0.22, 0.0),
        "l_foot_pitch": 0.0, "r_foot_pitch": 8.0,
    }

    # 3. Hero_GetUp_Left (45f = 1.50s): Lying on LEFT side (pelvis_roll = -90 deg -> Head at -right, Feet at +right, charRight.z = +1.0!)
    left_getup_kfs = [
        (0.00, {
            "pelvis_off": Vector((0.0, 0.0, 0.18 - hero_pel_z)),
            "pelvis_pitch": 0.0, "pelvis_yaw": 0.0, "pelvis_roll": -90.0,
            "spine_pitch": 2.0, "spine_yaw": 0.0, "spine_roll": 0.0,
            "head_pitch": 0.0, "head_yaw": 0.0, "head_follow": 1.0, "shrug": 0.0, "grip": 0.0,
            "l_upper": (0.35, 0.93, 0.04), "l_fore": (0.15, 0.98, 0.12), "l_hand": (0.10, 0.99, 0.06),
            "r_upper": (0.55, 0.72, -0.42), "r_fore": (0.65, 0.48, -0.58), "r_hand": (0.35, 0.93, 0.05),
            "leg_ik_w": 0.0,
            "l_thigh_dir": (0.96, 0.24, 0.06), "l_calf_dir": (0.96, -0.22, 0.05),
            "r_thigh_dir": (0.86, 0.48, -0.05), "r_calf_dir": (0.92, -0.20, -0.18),
            "l_foot_off": (-0.12, 0.0, 0.0), "r_foot_off": (0.12, 0.0, 0.0),
            "l_foot_pitch": 0.0, "r_foot_pitch": 0.0,
        }),
        (0.26, {
            "pelvis_off": Vector((-0.04, -0.02, 0.42 - hero_pel_z)),
            "pelvis_pitch": 16.0, "pelvis_yaw": 10.0, "pelvis_roll": -46.0,
            "spine_pitch": 18.0, "spine_yaw": 8.0, "spine_roll": 6.0,
            "head_pitch": 6.0, "head_yaw": 0.0, "head_follow": 0.65, "shrug": 6.0, "grip": 0.1,
            "l_upper": (-0.28, 0.72, -0.64), "l_fore": (-0.26, 0.34, -0.90), "l_hand": (0.0, 0.94, -0.34),
            "r_upper": (0.20, 0.82, -0.54), "r_fore": (-0.12, 0.38, -0.92), "r_hand": (-0.08, 0.95, -0.28),
            "leg_ik_w": 0.68,
            "l_thigh_dir": (0.45, 0.70, -0.55), "l_calf_dir": (0.25, -0.70, -0.66),
            "r_thigh_dir": (0.18, 0.92, -0.34), "r_calf_dir": (0.10, -0.28, -0.95),
            "l_foot_off": (-0.18, -0.16, 0.0), "r_foot_off": (0.20, 0.24, 0.0),
            "l_foot_pitch": 12.0, "r_foot_pitch": 0.0,
        }),
        (0.54, {
            "pelvis_off": Vector((0.0, 0.02, 0.66 - hero_pel_z)),
            "pelvis_pitch": 24.0, "pelvis_yaw": 0.0, "pelvis_roll": -10.0,
            "spine_pitch": 26.0, "spine_yaw": 0.0, "spine_roll": 4.0,
            "head_pitch": 8.0, "head_yaw": 0.0, "head_follow": 0.15, "shrug": 4.0, "grip": 0.0,
            "l_upper": (-0.28, 0.45, -0.85), "l_fore": (-0.12, 0.72, -0.68), "l_hand": (0.0, 0.85, -0.52),
            "r_upper": (0.30, 0.56, -0.77), "r_fore": (0.08, 0.66, -0.75), "r_hand": (0.0, 0.78, -0.62),
            "leg_ik_w": 0.85,
            "l_thigh_dir": (-0.10, 0.28, -0.95), "l_calf_dir": (-0.05, -0.62, -0.78),
            "r_thigh_dir": (0.12, 0.80, -0.58), "r_calf_dir": (0.05, -0.18, -0.98),
            "l_foot_off": (-0.14, -0.26, 0.0), "r_foot_off": (0.16, 0.26, 0.0),
            "l_foot_pitch": 18.0, "r_foot_pitch": 0.0,
        }),
        (0.80, {
            "pelvis_off": Vector((0.0, 0.01, 0.96 - hero_pel_z)),
            "pelvis_pitch": 8.0, "pelvis_yaw": 0.0, "pelvis_roll": 0.0,
            "spine_pitch": 10.0, "spine_yaw": 0.0, "spine_roll": 0.0,
            "head_pitch": 2.0, "head_yaw": 0.0, "head_follow": 0.0, "shrug": 0.0, "grip": 0.0,
            "l_upper": (-0.20, 0.22, -0.95), "l_fore": (-0.08, 0.36, -0.93), "l_hand": (0.0, 0.42, -0.91),
            "r_upper": (0.20, 0.22, -0.95), "r_fore": (0.08, 0.36, -0.93), "r_hand": (0.0, 0.42, -0.91),
            "leg_ik_w": 1.0,
            "l_thigh_dir": (-0.05, 0.12, -0.99), "l_calf_dir": (0.0, -0.14, -0.99),
            "r_thigh_dir": (0.05, 0.12, -0.99), "r_calf_dir": (0.0, -0.14, -0.99),
            "l_foot_off": (-0.06, -0.06, 0.0), "r_foot_off": (0.06, 0.06, 0.0),
            "l_foot_pitch": 0.0, "r_foot_pitch": 0.0,
        }),
        (1.00, STAND_IDLE),
    ]

    # 4. Hero_GetUp_Right (45f = 1.50s): exact right-side mirror (pelvis_roll = +90 deg -> charRight.z = -1.0!)
    right_getup_kfs = [(u, mirror_side_pose(d)) for u, d in left_getup_kfs]

    act_left = author_clip(hero_arm, hero_topo, "Hero_GetUp_Left", 45, hero_fwd, lambda u, f: sample_keyframes(left_getup_kfs, u))
    act_right = author_clip(hero_arm, hero_topo, "Hero_GetUp_Right", 45, hero_fwd, lambda u, f: sample_keyframes(right_getup_kfs, u))

    _, cr_l, _, _ = sample_bone_axes(hero_arm, hero_fwd, 0)
    # Check active frames for both
    hero_arm.animation_data.action = act_left
    cf_l, cr_l, _, _ = sample_bone_axes(hero_arm, hero_fwd, 0)
    hero_arm.animation_data.action = act_right
    cf_r, cr_r, _, _ = sample_bone_axes(hero_arm, hero_fwd, 0)
    print(f"AXIS CHECK Left:  chestFwd.z={cf_l.z:+.3f} charRight.z={cr_l.z:+.3f} (expect charRight.z > +0.75)")
    print(f"AXIS CHECK Right: chestFwd.z={cf_r.z:+.3f} charRight.z={cr_r.z:+.3f} (expect charRight.z < -0.75)")
    right_v = hero_fwd.cross(Vector((0.0, 0.0, 1.0))).normalized()
    hero_arm.animation_data.action = act_left
    bpy.context.scene.frame_set(0); bpy.context.view_layer.update()
    lf_l_r = pose_bone_world_pos(hero_arm, "LeftLegFoot").dot(right_v)
    hd_l_r = pose_bone_world_pos(hero_arm, "Head").dot(right_v)
    hero_arm.animation_data.action = act_right
    bpy.context.scene.frame_set(0); bpy.context.view_layer.update()
    lf_r_r = pose_bone_world_pos(hero_arm, "LeftLegFoot").dot(right_v)
    hd_r_r = pose_bone_world_pos(hero_arm, "Head").dot(right_v)
    print(f"ANAT CHECK Left:  head.r={hd_l_r:+.2f} lfoot.r={lf_l_r:+.2f} (expect head<-0.4, lfoot>+0.6)")
    print(f"ANAT CHECK Right: head.r={hd_r_r:+.2f} lfoot.r={lf_r_r:+.2f} (expect head>+0.4, lfoot<-0.6)")
    if cr_l.z < 0.75 or cr_r.z > -0.75 or lf_l_r < 0.6 or lf_r_r > -0.6:
        raise RuntimeError(f"Side getup axis/anatomy mismatch! Left cr.z={cr_l.z:+.3f} lf={lf_l_r:+.2f}, Right cr.z={cr_r.z:+.3f} lf={lf_r_r:+.2f}")

    new_actions.append(act_left)
    new_actions.append(act_right)

    # 5. Hero_AirLauncher (28f = 0.93s): low coiled dip -> explosive rising diagonal uppercut cleave
    launcher_kfs = [
        (0.00, SWORD_GUARD),
        (0.22, {  # Coiled deep crouch, sword arm swept low-left
            "pelvis_off": Vector((0.0, -0.08, -0.26)),
            "pelvis_pitch": 20.0, "pelvis_yaw": -28.0, "pelvis_roll": 0.0,
            "spine_pitch": 26.0, "spine_yaw": -26.0, "spine_roll": -8.0,
            "head_pitch": -22.0, "head_yaw": 26.0, "head_follow": 0.0, "shrug": 4.0, "grip": 1.0,
            "l_upper": (-0.62, 0.36, -0.70), "l_fore": (-0.30, 0.65, -0.69), "l_hand": (0.0, 0.72, -0.69),
            "r_upper": (-0.32, 0.68, -0.66), "r_fore": (-0.58, 0.56, -0.59), "r_hand": (-0.45, 0.65, -0.61),
            "leg_ik_w": 1.0,
            "l_thigh_dir": (-0.12, 0.38, -0.92), "l_calf_dir": (-0.05, -0.45, -0.89),
            "r_thigh_dir": (0.12, -0.30, -0.95), "r_calf_dir": (0.05, -0.45, -0.89),
            "l_foot_off": (-0.16, 0.28, 0.0), "r_foot_off": (0.16, -0.26, 0.0),
            "l_foot_pitch": 0.0, "r_foot_pitch": 12.0,
        }),
        (0.46, {  # Explosive uppercut cleave high-right-overhead!
            "pelvis_off": Vector((0.04, 0.14, 0.08)),
            "pelvis_pitch": -8.0, "pelvis_yaw": 24.0, "pelvis_roll": 6.0,
            "spine_pitch": -20.0, "spine_yaw": 30.0, "spine_roll": 10.0,
            "head_pitch": -26.0, "head_yaw": -18.0, "head_follow": 0.0, "shrug": 18.0, "grip": 1.0,
            "l_upper": (-0.68, -0.18, -0.71), "l_fore": (-0.55, 0.38, -0.74), "l_hand": (-0.35, 0.50, -0.79),
            "r_upper": (0.36, 0.48, 0.80), "r_fore": (0.28, 0.30, 0.91), "r_hand": (0.22, 0.22, 0.95),
            "leg_ik_w": 1.0,
            "l_thigh_dir": (-0.08, 0.24, -0.97), "l_calf_dir": (0.0, -0.10, -0.99),
            "r_thigh_dir": (0.08, -0.18, -0.98), "r_calf_dir": (0.0, -0.12, -0.99),
            "l_foot_off": (-0.14, 0.30, 0.02), "r_foot_off": (0.14, -0.22, 0.06),
            "l_foot_pitch": -6.0, "r_foot_pitch": 22.0,
        }),
        (0.72, {  # High follow-through holding skyward arc
            "pelvis_off": Vector((0.02, 0.12, 0.02)),
            "pelvis_pitch": -4.0, "pelvis_yaw": 18.0, "pelvis_roll": 4.0,
            "spine_pitch": -10.0, "spine_yaw": 20.0, "spine_roll": 6.0,
            "head_pitch": -18.0, "head_yaw": -12.0, "head_follow": 0.0, "shrug": 12.0, "grip": 0.95,
            "l_upper": (-0.52, 0.22, -0.82), "l_fore": (-0.28, 0.72, 0.63), "l_hand": (0.0, 0.76, 0.65),
            "r_upper": (0.45, 0.42, 0.79), "r_fore": (0.28, 0.45, 0.85), "r_hand": (0.18, 0.50, 0.85),
            "leg_ik_w": 1.0,
            "l_thigh_dir": (-0.10, 0.25, -0.96), "l_calf_dir": (0.0, -0.18, -0.98),
            "r_thigh_dir": (0.10, -0.20, -0.97), "r_calf_dir": (0.0, -0.18, -0.98),
            "l_foot_off": (-0.14, 0.26, 0.0), "r_foot_off": (0.14, -0.22, 0.0),
            "l_foot_pitch": 0.0, "r_foot_pitch": 10.0,
        }),
        (1.00, SWORD_GUARD),
    ]
    new_actions.append(author_clip(hero_arm, hero_topo, "Hero_AirLauncher", 28, hero_fwd, lambda u, f: sample_keyframes(launcher_kfs, u)))

    # 6. Hero_AirAttack (22f = 0.73s): mid-air tucked juggle horizontal/diagonal slash
    air_atk_kfs = [
        (0.00, {  # Airborne coiled twist right
            "pelvis_off": Vector((0.0, -0.04, 0.04)),
            "pelvis_pitch": 10.0, "pelvis_yaw": -22.0, "pelvis_roll": -6.0,
            "spine_pitch": 8.0, "spine_yaw": -28.0, "spine_roll": -6.0,
            "head_pitch": -4.0, "head_yaw": 26.0, "head_follow": 0.0, "shrug": 8.0, "grip": 1.0,
            "l_upper": (-0.52, 0.48, 0.71), "l_fore": (0.08, 0.88, 0.47), "l_hand": (0.20, 0.90, 0.39),
            "r_upper": (0.82, -0.35, 0.45), "r_fore": (0.72, -0.50, 0.48), "r_hand": (0.65, -0.55, 0.52),
            "leg_ik_w": 0.0,
            "l_thigh_dir": (-0.14, 0.58, -0.80), "l_calf_dir": (-0.08, -0.68, -0.73),
            "r_thigh_dir": (0.14, 0.12, -0.98), "r_calf_dir": (0.08, -0.78, -0.62),
            "l_foot_off": (0.0, 0.0, 0.0), "r_foot_off": (0.0, 0.0, 0.0),
            "l_foot_pitch": 28.0, "r_foot_pitch": 34.0,
        }),
        (0.36, {  # Wide mid-air right-to-left sword slash across chest
            "pelvis_off": Vector((0.0, 0.06, 0.06)),
            "pelvis_pitch": 14.0, "pelvis_yaw": 26.0, "pelvis_roll": 8.0,
            "spine_pitch": 12.0, "spine_yaw": 34.0, "spine_roll": 8.0,
            "head_pitch": -6.0, "head_yaw": -28.0, "head_follow": 0.0, "shrug": 12.0, "grip": 1.0,
            "l_upper": (-0.75, -0.32, -0.58), "l_fore": (-0.68, 0.30, -0.67), "l_hand": (-0.50, 0.55, -0.67),
            "r_upper": (-0.28, 0.92, 0.27), "r_fore": (-0.58, 0.78, 0.23), "r_hand": (-0.65, 0.72, 0.24),
            "leg_ik_w": 0.0,
            "l_thigh_dir": (-0.16, 0.42, -0.89), "l_calf_dir": (-0.08, -0.76, -0.64),
            "r_thigh_dir": (0.16, 0.62, -0.77), "r_calf_dir": (0.08, -0.65, -0.76),
            "l_foot_off": (0.0, 0.0, 0.0), "r_foot_off": (0.0, 0.0, 0.0),
            "l_foot_pitch": 32.0, "r_foot_pitch": 26.0,
        }),
        (0.70, {  # Follow-through holding tucked airborne poise
            "pelvis_off": Vector((0.0, 0.02, 0.02)),
            "pelvis_pitch": 8.0, "pelvis_yaw": 18.0, "pelvis_roll": 4.0,
            "spine_pitch": 10.0, "spine_yaw": 22.0, "spine_roll": 4.0,
            "head_pitch": 0.0, "head_yaw": -16.0, "head_follow": 0.0, "shrug": 6.0, "grip": 0.95,
            "l_upper": (-0.65, 0.15, -0.74), "l_fore": (-0.42, 0.72, -0.55), "l_hand": (-0.20, 0.85, -0.49),
            "r_upper": (-0.45, 0.75, -0.48), "r_fore": (-0.65, 0.58, -0.49), "r_hand": (-0.68, 0.52, -0.52),
            "leg_ik_w": 0.0,
            "l_thigh_dir": (-0.14, 0.48, -0.87), "l_calf_dir": (-0.06, -0.70, -0.71),
            "r_thigh_dir": (0.14, 0.25, -0.96), "r_calf_dir": (0.06, -0.74, -0.67),
            "l_foot_off": (0.0, 0.0, 0.0), "r_foot_off": (0.0, 0.0, 0.0),
            "l_foot_pitch": 26.0, "r_foot_pitch": 28.0,
        }),
        (1.00, {
            "pelvis_off": Vector((0.0, 0.0, 0.0)),
            "pelvis_pitch": 6.0, "pelvis_yaw": 0.0, "pelvis_roll": 0.0,
            "spine_pitch": 8.0, "spine_yaw": 0.0, "spine_roll": 0.0,
            "head_pitch": -4.0, "head_yaw": 0.0, "head_follow": 0.0, "shrug": 4.0, "grip": 0.9,
            "l_upper": (-0.45, 0.42, -0.79), "l_fore": (-0.20, 0.78, 0.59), "l_hand": (0.0, 0.85, 0.53),
            "r_upper": (0.45, 0.42, -0.79), "r_fore": (0.20, 0.82, -0.54), "r_hand": (0.12, 0.90, -0.42),
            "leg_ik_w": 0.0,
            "l_thigh_dir": (-0.12, 0.35, -0.93), "l_calf_dir": (-0.04, -0.55, -0.83),
            "r_thigh_dir": (0.12, 0.15, -0.98), "r_calf_dir": (0.04, -0.55, -0.83),
            "l_foot_off": (0.0, 0.0, 0.0), "r_foot_off": (0.0, 0.0, 0.0),
            "l_foot_pitch": 18.0, "r_foot_pitch": 22.0,
        }),
    ]
    new_actions.append(author_clip(hero_arm, hero_topo, "Hero_AirAttack", 22, hero_fwd, lambda u, f: sample_keyframes(air_atk_kfs, u)))

    # 7. Hero_AirSlam (26f = 0.87s): overhead wind-up -> violent downward helm-breaker cleave
    air_slam_kfs = [
        (0.00, {  # High overhead coil
            "pelvis_off": Vector((0.0, -0.05, 0.08)),
            "pelvis_pitch": -14.0, "pelvis_yaw": 0.0, "pelvis_roll": 0.0,
            "spine_pitch": -28.0, "spine_yaw": 0.0, "spine_roll": 0.0,
            "head_pitch": -18.0, "head_yaw": 0.0, "head_follow": 0.0, "shrug": 18.0, "grip": 1.0,
            "l_upper": (-0.28, -0.22, 0.93), "l_fore": (0.12, -0.55, 0.83), "l_hand": (0.16, -0.60, 0.78),
            "r_upper": (0.28, -0.22, 0.93), "r_fore": (-0.12, -0.55, 0.83), "r_hand": (-0.16, -0.60, 0.78),
            "leg_ik_w": 0.0,
            "l_thigh_dir": (-0.12, 0.25, -0.96), "l_calf_dir": (-0.06, -0.82, -0.57),
            "r_thigh_dir": (0.12, 0.15, -0.98), "r_calf_dir": (0.06, -0.82, -0.57),
            "l_foot_off": (0.0, 0.0, 0.0), "r_foot_off": (0.0, 0.0, 0.0),
            "l_foot_pitch": 34.0, "r_foot_pitch": 36.0,
        }),
        (0.42, {  # Violent vertical downward cleave driving forward!
            "pelvis_off": Vector((0.0, 0.12, -0.10)),
            "pelvis_pitch": 22.0, "pelvis_yaw": 6.0, "pelvis_roll": 0.0,
            "spine_pitch": 34.0, "spine_yaw": 6.0, "spine_roll": 0.0,
            "head_pitch": 16.0, "head_yaw": 0.0, "head_follow": 0.0, "shrug": 8.0, "grip": 1.0,
            "l_upper": (-0.30, 0.72, -0.63), "l_fore": (0.08, 0.62, -0.78), "l_hand": (0.12, 0.56, -0.82),
            "r_upper": (0.30, 0.72, -0.63), "r_fore": (-0.08, 0.62, -0.78), "r_hand": (-0.12, 0.56, -0.82),
            "leg_ik_w": 0.0,
            "l_thigh_dir": (-0.12, 0.45, -0.89), "l_calf_dir": (-0.04, -0.35, -0.94),
            "r_thigh_dir": (0.12, -0.18, -0.98), "r_calf_dir": (0.04, -0.45, -0.89),
            "l_foot_off": (0.0, 0.0, 0.0), "r_foot_off": (0.0, 0.0, 0.0),
            "l_foot_pitch": 8.0, "r_foot_pitch": 18.0,
        }),
        (0.76, {  # Low slam follow-through preparing impact
            "pelvis_off": Vector((0.0, 0.14, -0.24)),
            "pelvis_pitch": 26.0, "pelvis_yaw": 0.0, "pelvis_roll": 0.0,
            "spine_pitch": 38.0, "spine_yaw": 0.0, "spine_roll": 0.0,
            "head_pitch": 18.0, "head_yaw": 0.0, "head_follow": 0.0, "shrug": 0.0, "grip": 1.0,
            "l_upper": (-0.28, 0.58, -0.76), "l_fore": (-0.10, 0.65, -0.75), "l_hand": (0.0, 0.58, -0.81),
            "r_upper": (0.28, 0.62, -0.73), "r_fore": (0.06, 0.60, -0.80), "r_hand": (0.0, 0.48, -0.88),
            "leg_ik_w": 1.0,
            "l_thigh_dir": (-0.12, 0.35, -0.93), "l_calf_dir": (-0.04, -0.38, -0.92),
            "r_thigh_dir": (0.12, -0.22, -0.97), "r_calf_dir": (0.04, -0.38, -0.92),
            "l_foot_off": (-0.14, 0.24, 0.0), "r_foot_off": (0.14, -0.24, 0.0),
            "l_foot_pitch": 0.0, "r_foot_pitch": 10.0,
        }),
        (1.00, SWORD_GUARD),
    ]
    new_actions.append(author_clip(hero_arm, hero_topo, "Hero_AirSlam", 26, hero_fwd, lambda u, f: sample_keyframes(air_slam_kfs, u)))

    # 8-10. Retarget real OVDR Combat v2 clips (AS_UGC_ODA_Defence, AS_UGC_ODA_Hit, ODAPlus_AirRecoil)
    if os.path.exists(OVDR_CLIPS_JSON):
        with open(OVDR_CLIPS_JSON, "r", encoding="utf-8") as fp:
            oda_data = json.load(fp)
        act_guard = retarget_oda_json_clip(
            hero_arm, hero_topo, oda_data, "AS_UGC_ODA_Defence", "Hero_Guard", hero_fwd,
            loop_close=True, ground_feet=True, fist_grip=0.85, unrotate_stance_yaw=True,
        )
        act_hit = retarget_oda_json_clip(
            hero_arm, hero_topo, oda_data, "AS_UGC_ODA_Hit", "Hero_HitReact", hero_fwd,
            loop_close=False, ground_feet=True, fist_grip=0.45, unrotate_stance_yaw=False,
        )
        act_air_rec = retarget_oda_json_clip(
            hero_arm, hero_topo, oda_data, "ODAPlus_AirRecoil", "Hero_AirRecoil", hero_fwd,
            loop_close=False, ground_feet=False, fist_grip=0.30, unrotate_stance_yaw=False,
        )
        new_actions.extend([act_guard, act_hit, act_air_rec])
    else:
        raise RuntimeError(f"Missing OVDR_CLIPS_JSON: {OVDR_CLIPS_JSON}")

    # Push all 10 new actions onto NLA tracks for clean glTF export
    hero_arm.animation_data_create()
    hero_arm.animation_data.action = None
    for act in new_actions:
        tr = hero_arm.animation_data.nla_tracks.new()
        tr.name = act.name
        strip = tr.strips.new(act.name, 0, act)
        strip.name = act.name
        print(f"  NLA READY: {act.name} frames=[{int(act.frame_range[0])},{int(act.frame_range[1])}]")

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
