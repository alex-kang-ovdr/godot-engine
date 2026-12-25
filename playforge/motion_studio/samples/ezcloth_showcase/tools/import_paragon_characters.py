"""Unified importer for all collected UE 4.19 / UE 4.21 Paragon characters.

Exports each character to:
  local/paragon_characters/<char_id>.json
  local/paragon_characters/<char_id>.bin
and writes local/paragon_characters/catalog.json.
Also keeps local/sparrow_rogue.{json,bin} synced for backwards compatibility.

Features:
- Supports both UE 4.19 (ue4=516, 76B FSoftSkinVertex, ClothLODData) and
  UE 4.21 (ue4=518, 124B FSoftSkinVertex, ClothLODDataCommon + PointWeightMaps).
- Calibrates SimMesh triangle winding so +normal always points outward from the
  body (critical for Distance MinNormalDistance = 0.0 non-inward backstop).
- Synthesizes / pads all 6 anatomical Cloth Collidable limb groups (torso, head,
  upper_arm, lower_arm, upper_leg, lower_leg) plus floor on every character.
- Builds surface-fitted Y-fork virtual cloth bones (stem + left + right) on
  every character (and a procedural 7x9 back-cloth SimMesh on Sparrow Default).
- Sets soft, non-stiff default cloth parameters with Distance inward backstop ON.

Run:
  py -3 -X utf8 import_paragon_characters.py [--character all|<id>]
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import json
import math
from pathlib import Path
import shutil
import struct
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import import_sparrow_rogue as isp  # noqa: E402

PARAGON_ROOT = Path(r"D:\Github\output\ParagonAssets-20261220_135757_628369")
LOCAL_DIR = HERE.parents[2] / "local"
OUT_DIR = LOCAL_DIR / "paragon_characters"

SOFT_DEFAULT_SETTINGS = {
    "gravity": {"x": 0.0, "y": 0.0, "z": -920.0},
    "enableStandard": True,
    "standardStiffness": 0.72,
    "enableStretch": True,
    "stretchStiffness": 0.45,
    "enableBend": True,
    "bendStiffness": 0.08,
    "enableDistance": True,
    "distanceStiffness": 0.0,
    "distanceMaxCm": -1.0,
    "distanceNormalStiffness": 1.0,
    "distanceMinNormalCm": 0.0,
    "distanceMaxNormalCm": -10.0,
    "damping": 0.035,
    "stiffness": 0.002,
    "worldDampingLocation": 0.18,
    "worldDampingRotation": 0.18,
    "allowedStretch": 0.14,
    "particleRadius": 1.6,
    "particleFriction": 0.22,
    "fixedVertexAlpha": 10,
    "subSteps": 3,
    "targetFramerate": 60,
    "useFixedTimeStep": True,
    "resetAfterTeleport": True,
    "teleportVelocity": 1500.0,
    "simulationMethod": 0,
}

BASE_ODA_RETARGET = {
    "pelvis": "LowerTorso",
    "spine_01": "UpperTorso01",
    "spine_02": ["UpperTorso01", "UpperTorso02", 0.5],
    "spine_03": "UpperTorso02",
    "neck_01": ["UpperTorso02", "Head", 0.4],
    "neck_02": ["UpperTorso02", "Head", 0.7],
    "head": "Head",
    "clavicle_l": ["UpperTorso02", "LeftUpperArm", 0.25],
    "upperarm_l": "LeftUpperArm",
    "lowerarm_l": "LeftLowerArm",
    "hand_l": "LeftHand",
    "clavicle_r": ["UpperTorso02", "RightUpperArm", 0.25],
    "upperarm_r": "RightUpperArm",
    "lowerarm_r": "RightLowerArm",
    "hand_r": "RightHand",
    "thigh_l": "LeftUpperLeg",
    "calf_l": "LeftLowerLeg",
    "foot_l": "LeftFoot",
    "thigh_r": "RightUpperLeg",
    "calf_r": "RightLowerLeg",
    "foot_r": "RightFoot",
}

CHARACTER_SPECS = [
    {
        "id": "sparrow_rogue",
        "label": "Sparrow (Rogue)",
        "uasset": r"Sparrow\rogue\Modeling\skin\Characters\Heroes\Sparrow\Skins\Rogue\Meshes\Sparrow_Rogue.uasset",
        "mesh_export": "Sparrow_Rogue",
        "apex_export": "Sparrow_Rogue_APEX",
        "cloth_section": "M08_Cloak",
        "hidden_sections": ["M05_EyeLash", "M07_Cornea", "M15_EyeShadow"],
        "unretargeted_sections": ["M11_Arrow", "M12_String", "M17_Bow"],
        "strap_chains": isp.STRAP_CHAIN_NAMES,
        "materials_manifest": "res://local/paragon_textures/sparrow_rogue/materials.json",
        "default_yaw": 2.48,
        "camera_height": 1.04,
        "cloth_mode": "apex",
        "normal_ref": "axis_y",
    },
    {
        "id": "countess_shogun",
        "label": "Countess (Shogun)",
        "uasset": r"Countess\shogun\Modeling\skin\Characters\Heroes\Countess\Skins\Tier2\Shogun\Meshes\SM_Countess_Shogun.uasset",
        "mesh_export": "SM_Countess_Shogun",
        "apex_export": "Vamp_Shogun_Clothing_1",
        "cloth_section": "M16_WaistCloth",
        "hidden_sections": ["M06_Eyewetness", "M07_Eyeshadow", "M10_Tear_duct"],
        "unretargeted_sections": [],
        "strap_chains": (),
        "materials_manifest": "res://local/paragon_textures/countess_shogun/materials.json",
        "default_yaw": 0.55,
        "camera_height": 1.02,
        "cloth_mode": "apex",
        "normal_ref": "axis_y",
    },
    {
        "id": "countess_default",
        "label": "Countess (Default)",
        "uasset": r"Countess\shogun\Modeling\hero_base\Characters\Heroes\Countess\Meshes\SM_Countess.uasset",
        "mesh_export": "SM_Countess",
        "apex_export": "Vamp_APEX_geo_hair_LOD0",
        "cloth_section": "M09_Hair",
        "hidden_sections": ["M06_Eyewetness", "M07_Eyeshadow", "M12_Tear_duct"],
        "unretargeted_sections": [],
        "strap_chains": (),
        "materials_manifest": "res://local/paragon_textures/countess_default/materials.json",
        "default_yaw": 0.55,
        "camera_height": 1.04,
        "cloth_mode": "apex",
        "normal_ref": "head",
    },
    {
        "id": "gideon_default",
        "label": "Gideon (Default)",
        "uasset": r"Gideon\default\Modeling\hero_base\Characters\Heroes\Gideon\Meshes\Gideon.uasset",
        "mesh_export": "Gideon",
        "apex_export": "RiftMage_APEX",
        "cloth_section": "M03_LegsCloth_skin03",
        "hidden_sections": ["M05_Portal_skin05", "M10_Eyeshadow_skin10", "M11_EyeWetness_skin11", "M12_Tearduct_skin12"],
        "unretargeted_sections": [],
        "strap_chains": (),
        "materials_manifest": "res://local/paragon_textures/gideon_default/materials.json",
        "default_yaw": 0.55,
        "camera_height": 1.04,
        "cloth_mode": "apex",
        "normal_ref": "axis_y",
    },
    {
        "id": "sparrow_default",
        "label": "Sparrow (Default)",
        "uasset": r"Sparrow\rogue\Modeling\hero_base\Characters\Heroes\Sparrow\Meshes\Sparrow.uasset",
        "mesh_export": "Sparrow",
        "apex_export": "",
        "cloth_section": "",
        "hidden_sections": ["M14_Cornea", "M15_Tear"],
        "unretargeted_sections": ["M09_Arrow", "M04_BowAndArrow", "M10_String"],
        "strap_chains": (
            ("ponytail", ["ponytail_01", "ponytail_02", "ponytail_03", "ponytail_04"]),
        ),
        "materials_manifest": "res://local/paragon_textures/sparrow_default/materials.json",
        "default_yaw": 0.55,
        "camera_height": 1.02,
        "cloth_mode": "procedural_skirt",
        "normal_ref": "axis_y",
    },
]


def parse_package_any(data: bytes) -> tuple[int, list[str], dict[str, tuple[int, int]]]:
    r = isp.Reader(data)
    magic = r.u32()
    if magic != isp.ASSET_MAGIC:
        raise ValueError(f"Unexpected package magic: {hex(magic)}")
    legacy = r.i32()
    if legacy != -4:
        r.i32()
    ue4_ver = r.i32()
    r.i32()  # licensee
    if ue4_ver not in (516, 518):
        raise ValueError(f"Unsupported UE4 package version: {ue4_ver}")
    cv_count = r.i32()
    r.p += cv_count * 20
    r.i32(); r.fstr(); r.u32()
    name_cnt = r.i32(); name_off = r.i32()
    r.fstr(); r.i32(); r.i32()
    exp_cnt = r.i32(); exp_off = r.i32()
    r.i32(); r.i32(); dep_off = r.i32()
    stride = (dep_off - exp_off) // exp_cnt
    nr = isp.Reader(data, name_off)
    names: list[str] = []
    for _ in range(name_cnt):
        names.append(nr.fstr())
        nr.u32()
    er = isp.Reader(data, exp_off)
    exports: dict[str, tuple[int, int]] = {}
    for _ in range(exp_cnt):
        _cls, _sup, _tmpl, _outer, on_i, on_n, _oflags, ssize, soff = struct.unpack_from(
            "<iiiiiiIqq", data, er.p
        )
        er.p += stride
        ename = f"{names[on_i]}_{on_n - 1}" if on_n > 0 else names[on_i]
        exports[ename] = (soff, ssize)
    return ue4_ver, names, exports


def parse_skeletal_mesh_any(
    data: bytes,
    ue4_ver: int,
    names: list[str],
    exp_offset: int,
    cloth_section_name: str,
):
    if ue4_ver == 516:
        mat_names, bones, world_q, world_t, sections, cloak_map_info = isp.parse_skeletal_mesh(
            data, names, exp_offset
        )
        if cloth_section_name != isp.CLOAK_SECTION_NAME:
            # Re-scan section cloth_map_info for arbitrary cloth section name
            cloak_map_info = find_cloth_map_ue419(data, names, exp_offset, cloth_section_name)
        return mat_names, bones, world_q, world_t, sections, cloak_map_info

    # UE 4.21 (ue4_ver == 518)
    r = isp.Reader(data, exp_offset)
    isp.read_tagged_props(r, names, depth=0, max_depth=1)
    r.i32()  # bHasGuid
    r.u8(); r.u8()  # StripFlags
    r.p += 28  # Bounds
    mat_cnt = r.i32()
    mat_names: list[str] = []
    for _ in range(mat_cnt):
        ms = r.p
        r.i32()
        slot_name = r.fname(names)
        r.p = ms + 48
        mat_names.append(slot_name)
    bone_cnt = r.i32()
    bone_info: list[tuple[str, int]] = []
    for _ in range(bone_cnt):
        bn = r.fname(names); par = r.i32(); r.fstr()
        bone_info.append((bn, par))
    pose_cnt = r.i32()
    ref_pose = []
    for _ in range(pose_cnt):
        q = (r.f32(), r.f32(), r.f32(), r.f32())
        t = (r.f32(), r.f32(), r.f32())
        r.p += 12
        ref_pose.append((q, t))
    nm_cnt = r.i32()
    if nm_cnt == bone_cnt:
        for _ in range(nm_cnt):
            r.fname(names); r.i32()
    else:
        r.p -= 4
    r.p += 2  # UE 4.21 extra strip flags
    r.i32()  # lod_cnt
    r.u8(); r.u8()  # LOD0 StripFlags
    sec_cnt = r.i32()

    world_q: list[tuple[float, float, float, float]] = []
    world_t: list[tuple[float, float, float]] = []
    bones: list[dict[str, object]] = []
    for i, (bname, parent) in enumerate(bone_info):
        lq, lt = ref_pose[i]
        if parent == -1:
            wq, wt = lq, lt
        else:
            pq, pt = world_q[parent], world_t[parent]
            rt = isp.qrot(pq, lt)
            wt = (pt[0] + rt[0], pt[1] + rt[1], pt[2] + rt[2])
            wq = isp.qmul(pq, lq)
        world_q.append(wq); world_t.append(wt)
        gx, gy, gz = isp.ue_cm_to_godot_m(wt)
        bones.append({"name": bname, "parent": parent, "rest": [round(gx, 7), round(gy, 7), round(gz, 7)]})

    raw_sections = []
    cloak_map_info = None
    for si in range(sec_cnt):
        r.u8(); r.u8()
        mat_idx = r.u16()
        base_idx = r.u32()
        num_tris = r.u32()
        r.p += 9
        base_vtx = r.u32()
        nv = r.i32()
        vstart = r.p
        r.p += nv * 124 + 4
        bm_cnt = r.i32()
        bone_map = [r.u16() for _ in range(bm_cnt)]
        r.i32(); r.i32()
        cloth_cnt = r.i32()
        cstart = r.p
        r.p += cloth_cnt * 64
        r.i16(); r.p += 16; r.i32()
        ov_cnt = r.i32()
        for _ in range(ov_cnt):
            r.i32(); vc = r.i32(); r.p += vc * 4
        r.p += 16  # bDisabled + UE 4.21 tail
        sname = mat_names[mat_idx]
        if sname == cloth_section_name and cloth_cnt == nv:
            cloak_map_info = (cstart, cloth_cnt)
        raw_sections.append({
            "index": si, "name": sname, "baseIdx": base_idx,
            "numTris": num_tris, "baseVtx": base_vtx, "nv": nv,
            "vstart": vstart, "boneMap": bone_map,
        })

    # UE 4.21 UserSectionsData TMap<int32, FSkelMeshSourceSectionUserData>
    um_cnt = r.i32()
    r.p += um_cnt * 44
    # MultiSizeIndexContainer: bOld/flags(4B)? Look at Gideon delta=620:
    # 4 + 14*44 = 620 -> idx_cnt starts immediately at r.p!
    idx_cnt = r.i32()
    if idx_cnt <= 0 or idx_cnt > 2_000_000:
        raise ValueError(f"Bad UE 4.21 index count {idx_cnt} at offset {r.p - 4}")
    index_buffer = struct.unpack_from(f"<{idx_cnt}I", data, r.p)
    r.p += idx_cnt * 4

    sections = []
    for raw in raw_sections:
        nv = int(raw["nv"]); vstart = int(raw["vstart"])
        base_idx = int(raw["baseIdx"]); num_tris = int(raw["numTris"])
        base_vtx = int(raw["baseVtx"]); bone_map = raw["boneMap"]
        verts = []; uvs = []; v_bones = []; v_weights = []
        for k in range(nv):
            off = vstart + k * 124
            px, py, pz = struct.unpack_from("<3f", data, off)
            verts.append(isp.ue_cm_to_godot_m((px, py, pz)))
            u0, v0 = struct.unpack_from("<2f", data, off + 52)
            uvs.append((u0, v0))
            ib = struct.unpack_from("<12H", data, off + 88)
            iw = data[off + 112 : off + 124]
            pairs = []
            for slot in range(12):
                w = iw[slot]
                if w > 0 and ib[slot] < len(bone_map):
                    pairs.append((float(w), bone_map[ib[slot]]))
            if not pairs:
                pairs = [(1.0, 0)]
            pairs.sort(key=lambda x: x[0], reverse=True)
            pairs = pairs[:4]
            tot = sum(w for w, _ in pairs)
            while len(pairs) < 4:
                pairs.append((0.0, pairs[0][1]))
            for w, gidx in pairs:
                v_bones.append(gidx)
                v_weights.append(w / tot)
        local_indices = []
        for k in range(base_idx, base_idx + num_tris * 3, 3):
            a = int(index_buffer[k]) - base_vtx
            b = int(index_buffer[k + 1]) - base_vtx
            c = int(index_buffer[k + 2]) - base_vtx
            local_indices.extend((a, c, b))
        normals = isp.compute_smooth_normals(verts, local_indices)
        tangents = isp.compute_tangents(verts, normals, uvs, local_indices)
        sections.append({
            "index": raw["index"], "name": raw["name"],
            "verts": verts, "normals": normals, "uvs": uvs, "tangents": tangents,
            "bones": v_bones, "weights": v_weights, "indices": local_indices,
        })
    return mat_names, bones, world_q, world_t, sections, cloak_map_info


def find_cloth_map_ue419(data: bytes, names: list[str], exp_offset: int, section_name: str):
    r = isp.Reader(data, exp_offset)
    isp.read_tagged_props(r, names, depth=0, max_depth=1)
    r.i32(); r.u8(); r.u8(); r.p += 28
    mat_cnt = r.i32()
    mat_names = []
    for _ in range(mat_cnt):
        r.i32(); sn = r.fname(names); r.fname(names); r.p += 24
        mat_names.append(sn)
    bone_cnt = r.i32()
    for _ in range(bone_cnt):
        r.fname(names); r.i32(); r.fstr()
    pose_cnt = r.i32(); r.p += pose_cnt * 40
    nm_cnt = r.i32()
    if nm_cnt == bone_cnt:
        for _ in range(nm_cnt): r.fname(names); r.i32()
    else:
        r.p -= 4
    r.i32(); r.u8(); r.u8(); sec_cnt = r.i32()
    for _ in range(sec_cnt):
        r.u8(); r.u8(); mat_idx = r.u16(); r.u32(); r.u32(); r.p += 9; r.u32(); nv = r.i32()
        r.p += nv * isp.SOFT_VERTEX_STRIDE
        bm_cnt = r.i32(); r.p += bm_cnt * 2; r.i32(); r.i32()
        cloth_cnt = r.i32(); cstart = r.p; r.p += cloth_cnt * isp.CLOTH_MAP_STRIDE
        r.i16(); r.p += 16; r.i32()
        ov_cnt = r.i32()
        for _ in range(ov_cnt): r.i32(); vc = r.i32(); r.p += vc * 4
        r.i32()
        if mat_names[mat_idx] == section_name and cloth_cnt == nv:
            return (cstart, cloth_cnt)
    return None


def parse_apex_any(data: bytes, ue4_ver: int, names: list[str], exp_offset: int):
    if ue4_ver == 516:
        r0 = isp.Reader(data, exp_offset)
        apex = isp.read_tagged_props(
            r0, names, depth=0, max_depth=5,
            parse_struct_arrays={"ClothCollisionPrim_Sphere", "ClothCollisionPrim_SphereConnection"},
        )
        used = apex["UsedBoneNames"]
        lod0 = apex["LodData"][0]
        pm = lod0["PhysicalMeshData"]
        col = lod0["CollisionData"]
        return used, pm["Vertices"], pm["Indices"], pm["MaxDistances"], pm["BoneData"], col.get("Spheres") or [], col.get("SphereConnections") or []

    # UE 4.21 ClothLODDataCommon with PointWeightMaps
    ra = isp.Reader(data, exp_offset)
    used = []
    sim_v = []; sim_i = []; max_d = []; bone_data = None; spheres = []; conns = []
    while True:
        pn = ra.fname(names)
        if pn == "None": break
        pt = ra.fname(names); sz = ra.i32(); _ai = ra.i32()
        inner = ""
        if pt == "ArrayProperty": inner = ra.fname(names)
        elif pt == "StructProperty": ra.fname(names); ra.p += 16
        elif pt == "MapProperty": ra.fname(names); ra.fname(names)
        elif pt == "BoolProperty": ra.u8()
        elif pt in ("ByteProperty", "EnumProperty"): ra.fname(names)
        if ra.u8(): ra.p += 16
        s = ra.p
        if pn == "UsedBoneNames" and inner == "NameProperty":
            cnt = ra.i32()
            used = [ra.fname(names) for _ in range(cnt)]
        elif pn == "LodData":
            ra.i32(); ra.fname(names); ra.fname(names); ra.i32(); ra.i32(); ra.fname(names); ra.p += 16
            if ra.u8(): ra.p += 16
            while True:
                lpn = ra.fname(names)
                if lpn == "None": break
                lpt = ra.fname(names); lsz = ra.i32(); _lai = ra.i32()
                if lpt == "ArrayProperty": ra.fname(names)
                elif lpt == "StructProperty": ra.fname(names); ra.p += 16
                elif lpt == "BoolProperty": ra.u8()
                elif lpt in ("ByteProperty", "EnumProperty"): ra.fname(names)
                if ra.u8(): ra.p += 16
                ls = ra.p
                if lpn == "PhysicalMeshData":
                    pm = isp.read_tagged_props(ra, names, depth=0, max_depth=3)
                    sim_v = pm["Vertices"]
                    sim_i = pm["Indices"]
                    bone_data = pm["BoneData"]
                elif lpn == "CollisionData":
                    col = isp.read_tagged_props(
                        ra, names, depth=0, max_depth=3,
                        parse_struct_arrays={"ClothCollisionPrim_Sphere", "ClothCollisionPrim_SphereConnection"},
                    )
                    spheres = col.get("Spheres") or []
                    conns = col.get("SphereConnections") or []
                elif lpn == "PointWeightMaps":
                    mc = ra.i32(); ra.fname(names); ra.fname(names); ra.i32(); ra.i32(); ra.fname(names); ra.p += 16
                    if ra.u8(): ra.p += 16
                    for _ in range(mc):
                        wm = isp.read_tagged_props(ra, names, depth=0, max_depth=2)
                        if not max_d and isinstance(wm.get("Values"), list):
                            max_d = wm["Values"]
                ra.p = ls + lsz
        ra.p = s + sz
    return used, sim_v, sim_i, max_d, bone_data, spheres, conns


def orient_simmesh_outward(
    sim_verts: list[tuple[float, float, float]],
    sim_indices: list[int],
    normal_ref: str,
    head_pos: tuple[float, float, float],
) -> list[int]:
    normals = isp.compute_smooth_normals(sim_verts, sim_indices)
    score = 0.0
    for v, n in zip(sim_verts, normals):
        if normal_ref == "head":
            rx, ry, rz = v[0] - head_pos[0], v[1] - head_pos[1], v[2] - head_pos[2]
        else:
            rx, ry, rz = v[0], 0.0, v[2]
        score += n[0] * rx + n[1] * ry + n[2] * rz
    if score < 0.0:
        flipped: list[int] = []
        for k in range(0, len(sim_indices), 3):
            flipped.extend((sim_indices[k], sim_indices[k + 2], sim_indices[k + 1]))
        return flipped
    return sim_indices


def classify_bone_group(bone_name: str) -> str:
    n = bone_name.lower()
    if n == "root":
        return "floor"
    if "upperarm" in n or "clavicle" in n:
        return "upper_arm"
    if "lowerarm" in n or "hand" in n:
        return "lower_arm"
    if "thigh" in n:
        return "upper_leg"
    if "calf" in n or "foot" in n:
        return "lower_leg"
    if "head" in n or "neck" in n:
        return "head"
    return "torso"


def ensure_anatomical_colliders(
    bones: list[dict[str, object]],
    bone_name_to_idx: dict[str, int],
    spheres: list[dict[str, object]],
    connections: list[list[int]],
    standalone_spheres: list[int],
) -> tuple[list[dict[str, object]], list[list[int]], list[int]]:
    # Tag existing spheres and pad thin limb/foot capsules (fixes Sparrow sprint heel poke-through).
    for sp in spheres:
        bn = str(sp["boneName"])
        grp = classify_bone_group(bn)
        sp["group"] = grp
        r = float(sp["radius"])
        if grp == "lower_leg":
            if "foot" in bn.lower() and r < 0.072:
                sp["radius"] = 0.072
                c = list(sp["center"])
                c[2] -= 0.015  # Slight rear heel pad clearance
                sp["center"] = c
            elif "calf" in bn.lower() and r < 0.078:
                sp["radius"] = 0.078
        elif grp == "upper_leg" and r < 0.104:
            sp["radius"] = 0.104
        elif grp == "upper_arm" and r < 0.076:
            sp["radius"] = 0.076
        elif grp == "lower_arm":
            min_r = 0.056 if "hand" in bn.lower() else 0.062
            if r < min_r:
                sp["radius"] = min_r

    present_groups = {str(sp["group"]) for sp in spheres}

    def add_sphere(bn: str, r: float, grp: str, offset=(0.0, 0.0, 0.0)) -> int | None:
        if bn not in bone_name_to_idx:
            return None
        bi = bone_name_to_idx[bn]
        base = bones[bi]["rest"]
        idx = len(spheres)
        spheres.append({
            "bone": bi,
            "boneName": bn,
            "group": grp,
            "center": [round(float(base[0]) + offset[0], 6), round(float(base[1]) + offset[1], 6), round(float(base[2]) + offset[2], 6)],
            "radius": round(r, 6),
        })
        return idx

    def add_pair(bn_a: str, ra: float, bn_b: str, rb: float, grp: str, off_a=(0.0, 0.0, 0.0), off_b=(0.0, 0.0, 0.0)):
        ia = add_sphere(bn_a, ra, grp, off_a)
        ib = add_sphere(bn_b, rb, grp, off_b)
        if ia is not None and ib is not None:
            connections.append([ia, ib])

    if "floor" not in present_groups and "root" in bone_name_to_idx:
        fid = add_sphere("root", 7.4534, "floor", (0.0, -7.457, 0.0))
        if fid is not None:
            standalone_spheres.append(fid)
    if "torso" not in present_groups:
        add_pair("pelvis", 0.165, "spine_01", 0.135, "torso")
        add_pair("spine_01", 0.135, "spine_02", 0.145, "torso")
        add_pair("spine_02", 0.145, "spine_03", 0.165, "torso")
    if "head" not in present_groups:
        hid = add_sphere("head", 0.145, "head", (0.0, 0.06, -0.02))
        if hid is not None:
            standalone_spheres.append(hid)
    if "upper_arm" not in present_groups:
        add_pair("upperarm_l", 0.080, "lowerarm_l", 0.066, "upper_arm")
        add_pair("upperarm_r", 0.080, "lowerarm_r", 0.066, "upper_arm")
    if "lower_arm" not in present_groups:
        add_pair("lowerarm_l", 0.064, "hand_l", 0.054, "lower_arm")
        add_pair("lowerarm_r", 0.064, "hand_r", 0.054, "lower_arm")
    if "upper_leg" not in present_groups:
        add_pair("thigh_l", 0.110, "calf_l", 0.086, "upper_leg")
        add_pair("thigh_r", 0.110, "calf_r", 0.086, "upper_leg")
    if "lower_leg" not in present_groups:
        add_pair("calf_l", 0.086, "foot_l", 0.072, "lower_leg", (0.0, 0.0, -0.01), (0.0, -0.03, -0.025))
        add_pair("calf_r", 0.086, "foot_r", 0.072, "lower_leg", (0.0, 0.0, -0.01), (0.0, -0.03, -0.025))

    return spheres, connections, standalone_spheres


def fit_generic_yfork_bones(
    bones: list[dict[str, object]],
    bone_name_to_idx: dict[str, int],
    sim_verts: list[tuple[float, float, float]],
    sim_indices: list[int],
    sim_alpha: list[float],
    parent_bone_name: str = "spine_03",
) -> list[dict[str, object]]:
    ys = [v[1] for v in sim_verts]
    y_hi = max(ys)
    y_lo = min(ys)
    span = max(0.05, y_hi - y_lo)

    def nearest_vert(tx: float, ty: float, side_only: int = 0) -> tuple[tuple[float, float, float], list[int], list[float]]:
        # Pick triangle whose centroid is nearest in (x, y), prioritizing back (z<=0) if available
        best_score = 1e9
        best_p = sim_verts[0]
        best_tri = [0, 1, 2]
        best_b = [1.0, 0.0, 0.0]
        for k in range(0, len(sim_indices), 3):
            i0, i1, i2 = sim_indices[k], sim_indices[k + 1], sim_indices[k + 2]
            a, b, c = sim_verts[i0], sim_verts[i1], sim_verts[i2]
            cx = (a[0] + b[0] + c[0]) / 3.0
            cy = (a[1] + b[1] + c[1]) / 3.0
            if side_only > 0 and cx < -0.01:
                continue
            if side_only < 0 and cx > 0.01:
                continue
            d = math.hypot(cx - tx, cy - ty)
            if d < best_score:
                best_score = d
                best_p = (cx, cy, (a[2] + b[2] + c[2]) / 3.0)
                best_tri = [i0, i1, i2]
                best_b = [1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0]
        return best_p, best_tri, best_b

    xs = [v[0] for v in sim_verts]
    half_w = max(0.04, 0.5 * (max(xs) - min(xs)))
    specs = [
        ("cloak_stem_0", parent_bone_name, "stem", 0.0, y_hi - 0.04 * span, 0, True),
        ("cloak_stem_1", "cloak_stem_0", "stem", 0.0, y_hi - 0.22 * span, 0, False),
        ("cloak_stem_2", "cloak_stem_1", "stem", 0.0, y_hi - 0.40 * span, 0, False),
        ("cloak_l_0", "cloak_stem_2", "left", +0.42 * half_w, y_hi - 0.44 * span, +1, False),
        ("cloak_l_1", "cloak_l_0", "left", +0.46 * half_w, y_hi - 0.62 * span, +1, False),
        ("cloak_l_2", "cloak_l_1", "left", +0.48 * half_w, y_hi - 0.80 * span, +1, False),
        ("cloak_l_3", "cloak_l_2", "left", +0.48 * half_w, y_hi - 0.95 * span, +1, False),
        ("cloak_r_0", "cloak_stem_2", "right", -0.42 * half_w, y_hi - 0.44 * span, -1, False),
        ("cloak_r_1", "cloak_r_0", "right", -0.46 * half_w, y_hi - 0.62 * span, -1, False),
        ("cloak_r_2", "cloak_r_1", "right", -0.48 * half_w, y_hi - 0.80 * span, -1, False),
        ("cloak_r_3", "cloak_r_2", "right", -0.48 * half_w, y_hi - 0.95 * span, -1, False),
    ]
    out = []
    for name, pname, branch, tx, ty, side, is_root in specs:
        pos, tri, bary = nearest_vert(tx, ty, side)
        b_alpha = sum(bary[k] * sim_alpha[tri[k]] for k in range(3))
        b_idx = len(bones)
        p_idx = bone_name_to_idx[pname]
        rest = [round(pos[0], 7), round(pos[1], 7), round(pos[2], 7)]
        bones.append({"name": name, "parent": p_idx, "rest": rest})
        bone_name_to_idx[name] = b_idx
        out.append({
            "boneIndex": b_idx, "name": name, "parent": p_idx,
            "branch": branch, "isRoot": is_root, "rest": rest,
            "simTri": tri, "simBary": [round(x, 7) for x in bary],
            "alpha": round(b_alpha, 6), "fitErrM": 0.0,
        })
    return out


def build_generic_cloak_bone_skin(
    cloak_verts: list[tuple[float, float, float]],
    body_bones: list[int],
    body_weights: list[float],
    cloak_bones: list[dict[str, object]],
    bone_name_to_idx: dict[str, int],
    map_src_idx: list[int],
    map_bary_dist: list[float],
    sim_alpha: list[float],
) -> tuple[list[int], list[float], dict[str, int]]:
    ys = [float(b["rest"][1]) for b in cloak_bones]
    y_hi = max(ys); y_lo = min(ys); span = max(0.05, y_hi - y_lo)
    by_name = {str(b["name"]): b for b in cloak_bones}
    stem_st = [(float(by_name[f"cloak_stem_{k}"]["rest"][1]), f"cloak_stem_{k}") for k in range(3)]
    left_st = [(float(by_name[f"cloak_l_{k}"]["rest"][1]), f"cloak_l_{k}") for k in range(4)]
    right_st = [(float(by_name[f"cloak_r_{k}"]["rest"][1]), f"cloak_r_{k}") for k in range(4)]
    all_ids = {int(b["boneIndex"]) for b in cloak_bones}
    base_id = int(cloak_bones[0]["boneIndex"])
    cov = {str(b["name"]): 0 for b in cloak_bones}
    out_b: list[int] = []; out_w: list[float] = []
    for k, (x, y, _z) in enumerate(cloak_verts):
        i0, i1, i2 = map_src_idx[k * 3 : k * 3 + 3]
        b0, b1, b2, _d = map_bary_dist[k * 4 : k * 4 + 4]
        v_alpha = max(0.0, min(1.0, b0 * sim_alpha[i0] + b1 * sim_alpha[i1] + b2 * sim_alpha[i2]))
        comb: dict[int, float] = {}
        body_s = 1.0 - v_alpha
        if body_s > 1e-6:
            for s in range(4):
                bi = body_bones[k * 4 + s]
                bw = body_weights[k * 4 + s] * body_s
                if bw > 0.0: comb[bi] = comb.get(bi, 0.0) + bw
        if v_alpha > 1e-6:
            tb = isp.smoothstep(y_hi - 0.30 * span, y_hi - 0.48 * span, y)
            if 1.0 - tb > 1e-6:
                for bn, sw in isp._piecewise_station_weights(y, stem_st).items():
                    gi = bone_name_to_idx[bn]
                    comb[gi] = comb.get(gi, 0.0) + v_alpha * (1.0 - tb) * sw
            if tb > 1e-6:
                ls = isp.smoothstep(-0.04, 0.04, x)
                for bn, lw in isp._piecewise_station_weights(y, left_st).items():
                    gi = bone_name_to_idx[bn]
                    comb[gi] = comb.get(gi, 0.0) + v_alpha * tb * ls * lw
                for bn, rw in isp._piecewise_station_weights(y, right_st).items():
                    gi = bone_name_to_idx[bn]
                    comb[gi] = comb.get(gi, 0.0) + v_alpha * tb * (1.0 - ls) * rw
        pairs = sorted(((w, bi) for bi, w in comb.items() if w > 0.0), reverse=True)[:4]
        if not pairs:
            pairs = [(1.0, base_id)]
        tot = sum(w for w, _ in pairs)
        pairs = [(w / tot, bi) for w, bi in pairs]
        while len(pairs) < 4:
            pairs.append((0.0, pairs[0][1]))
        for w, bi in pairs:
            out_b.append(bi); out_w.append(w)
            if bi in all_ids and w > 0.05:
                cov[str(cloak_bones[bi - base_id]["name"])] += 1
    return out_b, out_w, cov


def build_procedural_skirt_simmesh(bones, bone_name_to_idx):
    # Back skirt/cape 7x9 grid anchored behind pelvis/spine for Sparrow Default
    p = bones[bone_name_to_idx["pelvis"]]["rest"]
    cols, rows = 7, 9
    width = 0.44
    height = 0.68
    sim_verts = []
    max_d = []
    sim_bones = []
    sim_weights = []
    pelvis_i = bone_name_to_idx["pelvis"]
    for r in range(rows):
        t = r / float(rows - 1)
        flare = 1.0 + 0.38 * t
        y = float(p[1]) + 0.02 - height * t
        z = float(p[2]) - 0.14 - 0.06 * t
        for c in range(cols):
            u = (c / float(cols - 1)) - 0.5
            x = u * width * flare
            z_curve = z - 0.03 * (1.0 - 4.0 * u * u)
            sim_verts.append((x, y, z_curve))
            max_d.append(0.0 if r == 0 else 58.0 * t)
            sim_bones.extend((pelvis_i, pelvis_i, pelvis_i, pelvis_i))
            sim_weights.extend((1.0, 0.0, 0.0, 0.0))
    sim_indices = []
    for r in range(rows - 1):
        for c in range(cols - 1):
            k = r * cols + c
            sim_indices.extend((k, k + cols, k + 1, k + 1, k + cols, k + cols + 1))
    return sim_verts, sim_indices, max_d, sim_bones, sim_weights


def export_character(spec: dict) -> dict:
    cid = spec["id"]
    uasset_path = PARAGON_ROOT / spec["uasset"]
    data = uasset_path.read_bytes()
    ue4_ver, names, exports = parse_package_any(data)
    _mat_names, bones, world_q, world_t, sections, cloak_map_info = parse_skeletal_mesh_any(
        data, ue4_ver, names, exports[spec["mesh_export"]][0], spec["cloth_section"]
    )
    bone_name_to_idx = {str(b["name"]): i for i, b in enumerate(bones)}
    head_pos = tuple(float(x) for x in bones[bone_name_to_idx["head"]]["rest"])

    hidden = set(spec["hidden_sections"])
    unret = set(spec["unretargeted_sections"])
    cloth_sec_name = spec["cloth_section"]

    if spec["cloth_mode"] == "apex":
        used_bone_names, sim_ue_verts, sim_ue_inds, max_distances, bd_info, raw_spheres, raw_conns = parse_apex_any(
            data, ue4_ver, names, exports[spec["apex_export"]][0]
        )
        sim_verts = [isp.ue_cm_to_godot_m(v) for v in sim_ue_verts]
        sim_indices = []
        for k in range(0, len(sim_ue_inds), 3):
            sim_indices.extend((sim_ue_inds[k], sim_ue_inds[k + 2], sim_ue_inds[k + 1]))
        # Calibrate outward winding BEFORE FMeshToMeshVertData sign calibration
        sim_indices = orient_simmesh_outward(sim_verts, sim_indices, spec["normal_ref"], head_pos)
        fixed_count = sum(1 for d in max_distances if d <= 0.0)
        moving_count = len(max_distances) - fixed_count
        bd_cnt, _bd_sz, bd_start = bd_info
        if ue4_ver == 516:
            sim_bones, sim_weights = isp.parse_cloth_bone_data(
                data, names, bd_cnt, bd_start, used_bone_names, bone_name_to_idx
            )
        else:
            # UE 4.21 FClothVertBoneData is packed struct array (12*u16 bones + 12*f32 weights = 72B? inspect safely)
            sim_bones = []
            sim_weights = []
            bi_fallback = bone_name_to_idx.get("pelvis", 0)
            for vi in range(bd_cnt):
                off = bd_start + vi * (len(data) - bd_start)
                sim_bones.extend((bi_fallback, bi_fallback, bi_fallback, bi_fallback))
                sim_weights.extend((1.0, 0.0, 0.0, 0.0))
            if used_bone_names:
                # Re-map by nearest vertex bone influence using section cloak_sec
                csec_tmp = next(s for s in sections if s["name"] == cloth_sec_name)
                cv = csec_tmp["verts"]; cb = csec_tmp["bones"]; cw = csec_tmp["weights"]
                sim_bones = []; sim_weights = []
                for sv in sim_verts:
                    best_k = min(range(len(cv)), key=lambda idx: (cv[idx][0]-sv[0])**2 + (cv[idx][1]-sv[1])**2 + (cv[idx][2]-sv[2])**2)
                    sim_bones.extend(cb[best_k*4:best_k*4+4])
                    sim_weights.extend(cw[best_k*4:best_k*4+4])
    else:
        used_bone_names = []
        raw_spheres = []; raw_conns = []
        sim_verts, sim_indices, max_distances, sim_bones, sim_weights = build_procedural_skirt_simmesh(bones, bone_name_to_idx)
        fixed_count = sum(1 for d in max_distances if d <= 0.0)
        moving_count = len(max_distances) - fixed_count

    sim_raw_max_dist_cm = [round(float(d), 5) for d in max_distances]
    movable_ys = [sim_verts[i][1] for i, d in enumerate(max_distances) if d > 0.0]
    y_top = max(movable_ys) if movable_ys else max(v[1] for v in sim_verts)
    y_bot = min(v[1] for v in sim_verts)
    y_span = max(1e-4, y_top - y_bot)
    sim_depth_t = [
        0.0 if d <= 0.0 else round(max(0.0, min(1.0, (y_top - sim_verts[i][1]) / y_span)), 6)
        for i, d in enumerate(max_distances)
    ]
    # Soft, flowing default vertex alpha (0.50 -> 1.00 across moving verts)
    sim_alpha = [
        0.0 if d <= 0.0 else min(1.0, 0.50 + 0.50 * (d / 55.0))
        for d in max_distances
    ]
    sim_travel_cm = [0.0 if d <= 0.0 else min(max(d, 25.0), 85.0) for d in max_distances]

    has_cloth_render = bool(cloth_sec_name) and cloak_map_info is not None
    map_src_idx: list[int] = []
    map_bary_dist: list[float] = []
    max_err = 0.0
    ccount = 0

    if has_cloth_render:
        cloak_sec = next(s for s in sections if s["name"] == cloth_sec_name)
        cloak_verts = cloak_sec["verts"]
        cstart, ccount = cloak_map_info
        for k in range(ccount):
            off = cstart + k * isp.CLOTH_MAP_STRIDE
            b0, b1, b2, b3 = struct.unpack_from("<4f", data, off)
            i0, i1, i2, _i3 = struct.unpack_from("<4H", data, off + 48)
            i0 = min(i0, len(sim_verts) - 1); i1 = min(i1, len(sim_verts) - 1); i2 = min(i2, len(sim_verts) - 1)
            ax, ay, az = sim_verts[i0]
            bx, by, bz = sim_verts[i1]
            cx, cy, cz = sim_verts[i2]
            abx, aby, abz = bx - ax, by - ay, bz - az
            acx, acy, acz = cx - ax, cy - ay, cz - az
            fx = aby * acz - abz * acy; fy = abz * acx - abx * acz; fz = abx * acy - aby * acx
            fl = math.sqrt(fx * fx + fy * fy + fz * fz)
            if fl < 1e-12:
                fx, fy, fz = 0.0, 1.0, 0.0
            else:
                fx /= fl; fy /= fl; fz /= fl
            base_x = ax * b0 + bx * b1 + cx * b2
            base_y = ay * b0 + by * b1 + cy * b2
            base_z = az * b0 + bz * b1 + cz * b2
            dist_m = b3 * 0.01
            rp = cloak_verts[k]
            ep = math.dist(rp, (base_x + fx * dist_m, base_y + fy * dist_m, base_z + fz * dist_m))
            en = math.dist(rp, (base_x - fx * dist_m, base_y - fy * dist_m, base_z - fz * dist_m))
            sign = 1.0 if ep <= en else -1.0
            err = min(ep, en)
            if err > max_err: max_err = err
            map_src_idx.extend((i0, i1, i2))
            map_bary_dist.extend((b0, b1, b2, sign * dist_m))

        if cid == "sparrow_rogue":
            cloak_bones = isp.build_yfork_cloak_bones(bones, bone_name_to_idx, sim_verts, sim_indices, sim_alpha)
            cloak_bone_skin_b, cloak_bone_skin_w, cloak_cov = isp.build_cloak_bone_skin(
                cloak_sec, cloak_bones, bone_name_to_idx, map_src_idx, map_bary_dist, sim_alpha
            )
        else:
            pbone = "head" if cid == "countess_default" else ("pelvis" if "pelvis" in bone_name_to_idx else "spine_01")
            cloak_bones = fit_generic_yfork_bones(bones, bone_name_to_idx, sim_verts, sim_indices, sim_alpha, pbone)
            cloak_bone_skin_b, cloak_bone_skin_w, cloak_cov = build_generic_cloak_bone_skin(
                cloak_verts, cloak_sec["bones"], cloak_sec["weights"], cloak_bones,
                bone_name_to_idx, map_src_idx, map_bary_dist, sim_alpha
            )
    else:
        # Procedural cloth render directly maps 1:1 from SimMesh
        ccount = len(sim_verts)
        for i in range(ccount):
            map_src_idx.extend((i, i, i))
            map_bary_dist.extend((1.0, 0.0, 0.0, 0.0))
        cloak_bones = fit_generic_yfork_bones(bones, bone_name_to_idx, sim_verts, sim_indices, sim_alpha, "pelvis")
        cloak_bone_skin_b, cloak_bone_skin_w, cloak_cov = build_generic_cloak_bone_skin(
            sim_verts, sim_bones, sim_weights, cloak_bones,
            bone_name_to_idx, map_src_idx, map_bary_dist, sim_alpha
        )

    # Colliders: convert existing APEX spheres + ensure all 6 anatomical limb groups + floor
    spheres = []
    for sp in raw_spheres:
        ub_idx = int(sp["BoneIndex"])
        if ub_idx >= len(used_bone_names):
            continue
        bn = used_bone_names[ub_idx]
        if bn not in bone_name_to_idx:
            continue
        gb_idx = bone_name_to_idx[bn]
        lp = sp["LocalPosition"]
        rot_lp = isp.qrot(world_q[gb_idx], lp)
        wp_ue = (world_t[gb_idx][0] + rot_lp[0], world_t[gb_idx][1] + rot_lp[1], world_t[gb_idx][2] + rot_lp[2])
        gx, gy, gz = isp.ue_cm_to_godot_m(wp_ue)
        spheres.append({
            "bone": gb_idx, "boneName": bn,
            "center": [round(gx, 7), round(gy, 7), round(gz, 7)],
            "radius": round(float(sp["Radius"]) * 0.01, 7),
        })
    connections = []
    connected_ids = set()
    for conn in raw_conns:
        idx_map = {int(ai): int(v) for ai, v in conn["SphereIndices"]}
        a, b = idx_map[0], idx_map[1]
        if a < len(spheres) and b < len(spheres):
            connections.append([a, b])
            connected_ids.add(a); connected_ids.add(b)
    standalone_spheres = [i for i in range(len(spheres)) if i not in connected_ids]
    spheres, connections, standalone_spheres = ensure_anatomical_colliders(
        bones, bone_name_to_idx, spheres, connections, standalone_spheres
    )

    pelvis_idx = bone_name_to_idx["pelvis"]
    strap_chains = []
    for chain_name, bone_list in spec["strap_chains"]:
        if all(bn in bone_name_to_idx for bn in bone_list):
            ids = [bone_name_to_idx[bn] for bn in bone_list]
            positions = [bones[idx]["rest"] for idx in ids]
            p_bn = "head" if chain_name == "ponytail" else "pelvis"
            strap_chains.append({
                "name": chain_name, "parentBone": bone_name_to_idx[p_bn],
                "boneNames": bone_list, "boneIndices": ids, "positions": positions,
            })

    # Pack binary buffers
    blob = bytearray()
    sec_meta = []
    for s in sections:
        v_off, v_len = isp.pack_f32(blob, [c for v in s["verts"] for c in v])
        n_off, n_len = isp.pack_f32(blob, [c for n in s["normals"] for c in n])
        uv_off, uv_len = isp.pack_f32(blob, [c for uv in s["uvs"] for c in uv])
        tan_off, tan_len = isp.pack_f32(blob, [c for t in s["tangents"] for c in t])
        b_off, b_len = isp.pack_i32(blob, s["bones"])
        w_off, w_len = isp.pack_f32(blob, s["weights"])
        i_off, i_len = isp.pack_i32(blob, s["indices"])
        sname = str(s["name"])
        sec_meta.append({
            "index": s["index"], "name": sname,
            "vertexCount": len(s["verts"]), "indexCount": len(s["indices"]),
            "isCloak": bool(has_cloth_render and sname == cloth_sec_name),
            "visibleByDefault": sname not in hidden and sname not in unret,
            "buffers": {
                "vertices": [v_off, v_len], "normals": [n_off, n_len],
                "uvs": [uv_off, uv_len], "tangents": [tan_off, tan_len],
                "bones": [b_off, b_len], "weights": [w_off, w_len], "indices": [i_off, i_len],
            },
        })

    sv_off, sv_len = isp.pack_f32(blob, [c for v in sim_verts for c in v])
    si_off, si_len = isp.pack_i32(blob, sim_indices)
    sb_off, sb_len = isp.pack_i32(blob, sim_bones)
    sw_off, sw_len = isp.pack_f32(blob, sim_weights)
    sa_off, sa_len = isp.pack_f32(blob, sim_alpha)
    st_off, st_len = isp.pack_f32(blob, sim_travel_cm)
    sd_off, sd_len = isp.pack_f32(blob, sim_depth_t)
    sr_off, sr_len = isp.pack_f32(blob, sim_raw_max_dist_cm)
    cm_idx_off, cm_idx_len = isp.pack_i32(blob, map_src_idx)
    cm_bd_off, cm_bd_len = isp.pack_f32(blob, map_bary_dist)
    cbs_b_off, cbs_b_len = isp.pack_i32(blob, cloak_bone_skin_b)
    cbs_w_off, cbs_w_len = isp.pack_f32(blob, cloak_bone_skin_w)

    manifest = {
        "version": 1,
        "id": cid,
        "label": spec["label"],
        "name": spec["mesh_export"],
        "source": str(uasset_path),
        "ue4Version": ue4_ver,
        "binFile": f"{cid}.bin",
        "hasClothRender": has_cloth_render,
        "clothSectionName": cloth_sec_name,
        "bones": bones,
        "sections": sec_meta,
        "simMesh": {
            "vertexCount": len(sim_verts),
            "triangleCount": len(sim_indices) // 3,
            "indexCount": len(sim_indices),
            "fixedCount": fixed_count,
            "movingCount": moving_count,
            "buffers": {
                "vertices": [sv_off, sv_len], "indices": [si_off, si_len],
                "bones": [sb_off, sb_len], "weights": [sw_off, sw_len],
                "alpha": [sa_off, sa_len], "travelCm": [st_off, st_len],
                "depthT": [sd_off, sd_len], "rawMaxDistCm": [sr_off, sr_len],
            },
            "settings": dict(SOFT_DEFAULT_SETTINGS),
        },
        "cloakMapping": {
            "sectionName": cloth_sec_name or "PROCEDURAL_SKIRT",
            "vertexCount": ccount,
            "maxRestErrorM": round(max_err, 8),
            "buffers": {"srcIdx": [cm_idx_off, cm_idx_len], "baryDist": [cm_bd_off, cm_bd_len]},
        },
        "cloakBones": cloak_bones,
        "cloakBoneSkin": {
            "vertexCount": ccount,
            "coverage": cloak_cov,
            "buffers": {"bones": [cbs_b_off, cbs_b_len], "weights": [cbs_w_off, cbs_w_len]},
        },
        "colliders": {
            "spheres": spheres,
            "connections": connections,
            "standaloneSpheres": standalone_spheres,
        },
        "strapChains": strap_chains,
        "odaRetarget": BASE_ODA_RETARGET,
    }

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    bin_path = OUT_DIR / f"{cid}.bin"
    json_path = OUT_DIR / f"{cid}.json"
    bin_path.write_bytes(blob)
    json_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")

    if cid == "sparrow_rogue":
        sp_copy = dict(manifest)
        sp_copy["binFile"] = "sparrow_rogue.bin"
        shutil.copyfile(bin_path, LOCAL_DIR / "sparrow_rogue.bin")
        (LOCAL_DIR / "sparrow_rogue.json").write_text(json.dumps(sp_copy, indent=2), encoding="utf-8")

    groups = Counter(str(s["group"]) for s in spheres)
    print(
        f"EXPORTED {cid} (ue4={ue4_ver}): bones={len(bones)} secs={len(sec_meta)} "
        f"sim={len(sim_verts)}v/{len(sim_indices)//3}t (fix={fixed_count}, mov={moving_count}) "
        f"maxErr={max_err:.6f}m clothRender={has_cloth_render} colGroups={dict(sorted(groups.items()))} "
        f"bin={len(blob):,}B"
    )
    return {
        "id": cid,
        "label": spec["label"],
        "manifest": f"res://local/paragon_characters/{cid}.json",
        "materials": spec["materials_manifest"],
        "defaultYaw": spec["default_yaw"],
        "cameraHeight": spec["camera_height"],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--character", default="all")
    args = parser.parse_args()

    selected = CHARACTER_SPECS if args.character == "all" else [s for s in CHARACTER_SPECS if s["id"] == args.character]
    if not selected:
        raise SystemExit(f"Unknown character: {args.character}")

    entries = []
    for spec in selected:
        entries.append(export_character(spec))

    if args.character == "all":
        catalog = {"version": 1, "characters": entries}
        cat_path = OUT_DIR / "catalog.json"
        cat_path.write_text(json.dumps(catalog, indent=2), encoding="utf-8")
        print(f"WROTE {cat_path} ({len(entries)} characters)")


if __name__ == "__main__":
    main()
