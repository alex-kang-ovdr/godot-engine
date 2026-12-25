"""Generate local EzCloth GLBs and metadata from read-only source models in Blender 4.3."""

from __future__ import annotations

import json
import math
import os
import struct
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.kdtree import KDTree

sys.path.insert(0, str(Path(__file__).resolve().parent))
from extra_ezcloth_specs import EXTRA_SPECS, authored_hair_weight, filter_skirt_entries
from ezcloth_wind_profiles import apply_wind_profile
from ezcloth_collider_fit import fit_contact_surfaces, fit_root_rails
from ezcloth_paths import fit_paths, wing_paths, ribbons, garment_grid

ASSETS_ROOT = Path(os.environ.get("MMD_ASSETS_ROOT", r"D:\Github\output\godot-material-mmd"))


CANONICAL_BODY_BONES = [
    "Hips", "Spine", "Chest", "Neck", "Head",
    "L_Shoulder", "L_UpperArm", "L_LowerArm", "L_Hand",
    "R_Shoulder", "R_UpperArm", "R_LowerArm", "R_Hand",
    "L_UpperLeg", "L_LowerLeg", "L_Foot",
    "R_UpperLeg", "R_LowerLeg", "R_Foot",
]

CANONICAL_PARENTS = {
    "Hips": None,
    "Spine": "Hips",
    "Chest": "Spine",
    "Neck": "Chest",
    "Head": "Neck",
    "L_Shoulder": "Chest",
    "L_UpperArm": "L_Shoulder",
    "L_LowerArm": "L_UpperArm",
    "L_Hand": "L_LowerArm",
    "R_Shoulder": "Chest",
    "R_UpperArm": "R_Shoulder",
    "R_LowerArm": "R_UpperArm",
    "R_Hand": "R_LowerArm",
    "L_UpperLeg": "Hips",
    "L_LowerLeg": "L_UpperLeg",
    "L_Foot": "L_LowerLeg",
    "R_UpperLeg": "Hips",
    "R_LowerLeg": "R_UpperLeg",
    "R_Foot": "R_LowerLeg",
}

MMD_TO_CANONICAL = {
    "下半身": "Hips",
    "上半身": "Spine",
    "上半身2": "Chest",
    "首": "Neck",
    "頭": "Head",
    "左肩": "L_Shoulder",
    "左腕": "L_UpperArm",
    "左ひじ": "L_LowerArm",
    "左手首": "L_Hand",
    "右肩": "R_Shoulder",
    "右腕": "R_UpperArm",
    "右ひじ": "R_LowerArm",
    "右手首": "R_Hand",
    "左足": "L_UpperLeg",
    # MMD D bones are the deform chain used by several imported character rigs.
    # Treat them as the same anatomical chain when transferring PMX weights.
    "左足D": "L_UpperLeg",
    "左ひざ": "L_LowerLeg",
    "左ひざD": "L_LowerLeg",
    "左足首": "L_Foot",
    "左足首D": "L_Foot",
    "右足": "R_UpperLeg",
    "右足D": "R_UpperLeg",
    "右ひざ": "R_LowerLeg",
    "右ひざD": "R_LowerLeg",
    "右足首": "R_Foot",
    "右足首D": "R_Foot",
}

KIANA_BODY_BONE_MAP = {
    "Hips": "Hips",
    "Spine": "Spine",
    "Chest": "Chest",
    "Neck": "Neck",
    "Head": "Head",
    "L_Shoulder": "Shoulder.L",
    "L_UpperArm": "UpperArm.L",
    "L_LowerArm": "LowerArm.L",
    "L_Hand": "Hand.L",
    "R_Shoulder": "Shoulder.R",
    "R_UpperArm": "UpperArm.R",
    "R_LowerArm": "LowerArm.R_1",
    "R_Hand": "Hand.R",
    "L_UpperLeg": "UpperLeg.L",
    "L_LowerLeg": "LowerLeg.L",
    "L_Foot": "Foot.L",
    "R_UpperLeg": "UpperLeg.R",
    "R_LowerLeg": "LowerLeg.R",
    "R_Foot": "Foot.R",
}

DEFAULT_BODY_BONE_MAP = {k: k for k in CANONICAL_BODY_BONES}

CHAR_SPECS = {
    "hayakawa": {
        "mode": "rigged",
        "body_bone_map": DEFAULT_BODY_BONE_MAP,
        "has_skirt": True,
        "hair_mats": ["MI_Kawa_Hair"],
        "skirt_mats": ["MI_Kawa_Cloth"],
        "face_mats": ["MI_Kawa_Face"],
        "body_mats": ["MI_Kawa_Face", "MI_Kawa_Body", "MI_Kawa_Cloth"],
        "exclude_body_vg_sub": ["PB_Backpack", "Hair", "Skirt"],
        "hair_style": "hayakawa",
        "skirt_z_cap_offset": 0.08,
        "skirt_grid_cols": 20,
        "skirt_grid_rows": 7,
        "skirt_back_clearance_m": 0.037,
        # The jump reference exposes the thigh beyond the checked skirt. Fit
        # against a broader body-surface percentile and let it use the measured
        # upper-leg envelope instead of the generic toon cap. The rest-clearance
        # pass below still prevents a start-frame push-out.
        "thigh_collider_radius_max": 0.097,
        "thigh_collider_percentile": 0.72,
        "hair_dangling_mode": "pb_hair",
        "skirt_dangling_mode": "vg_skirt",
    },
    "kiana": {
        "mode": "rigged",
        "body_bone_map": KIANA_BODY_BONE_MAP,
        "has_skirt": False,
        "hair_mats": ["Mat_Hair"],
        "skirt_mats": [],
        "face_mats": ["Mat_Face"],
        "body_mats": ["Mat_Body", "Mat_Neck", "Mat_Face", "Mat_Swimsuit"],
        "exclude_body_vg_sub": ["Hair"],
        "hair_style": "pigtails",
        "hair_dangling_mode": "pigtail_ramp",
    },
    "firefly": {
        "mode": "pmx_rig",
        "pmx_path": r"D:\Github\output\mihoyo-official-toon\extracted\firefly\星穹铁道—流萤无武器\流萤3.0.pmx",
        "body_bone_map": DEFAULT_BODY_BONE_MAP,
        "has_skirt": True,
        "hair_mats": ["Mat_20_Mat_20"],
        "skirt_mats": ["Mat_09_Mat_09", "Mat_10_1", "Mat_21_Mat_21", "Mat_16_Mat_16"],
        "wing_mats": ["Mat_15_Mat_15"],
        "face_mats": ["Mat_25_Mat_25"],
        "body_mats": [
            "Mat_00_Mat_00", "Mat_03_Mat_03", "Mat_04_Mat_04", "Mat_05_Mat_05",
            "Mat_06_Mat_06", "Mat_13_Mat_13", "Mat_18_Mat_18", "Mat_19_Mat_19",
            "Mat_23_Mat_23", "Mat_24_Mat_24", "Mat_25_Mat_25",
        ],
        "exclude_mats_collider": [
            "Mat_09_Mat_09", "Mat_10_1", "Mat_11_Mat_11", "Mat_12_Mat_12",
            "Mat_14_Mat_14", "Mat_16_Mat_16", "Mat_20_Mat_20", "Mat_21_Mat_21",
            "Mat_26_Mat_26", "Mat_27_Mat_27", "Mat_28_Mat_28", "Mat_29_Mat_29",
            "Mat_30_Mat_30", "Mat_31_Mat_31", "Mat_32_1", "Mat_33_Mat_33",
        ],
        "hair_style": "standard",
        "skirt_z_cap_offset": 0.06,
        "hair_dangling_mode": "pmx_physics",
        "skirt_dangling_mode": "pmx_physics",
    },
    "kiana_hof": {
        "pmx_skirt_bone_prefixes": ("yq_", "zq_"),
        "tail_prefixes": ("qhds_",),
        "mode": "pmx_rig",
        "pmx_path": r"D:\Github\output\mihoyo-official-toon\extracted\kiana_hof\琪亚娜—终焉律者\琪亚娜1.0.pmx",
        "body_bone_map": DEFAULT_BODY_BONE_MAP,
        "has_skirt": True,
        "hair_mats": ["Mat_24_Mat_24", "Mat_25_Mat_25", "Mat_26_1"],
        "skirt_mats": [
            "Mat_15_Mat_15", "Mat_21_Mat_21", "Mat_05_Mat_05", "Mat_06_Mat_06",
            "Mat_17_Mat_17", "Mat_18_1", "Mat_19_Mat_19", "Mat_20_1",
        ],
        "skirt_mats_below_waist": ["Mat_14_Mat_14"],
        "face_mats": ["Mat_29_Mat_29"],
        "body_mats": [
            "Mat_00_Mat_00", "Mat_01_1", "Mat_03_Mat_03", "Mat_04_Mat_04",
            "Mat_07_Mat_07", "Mat_08_Mat_08", "Mat_09_Mat_09", "Mat_28_Mat_28",
            "Mat_29_Mat_29",
        ],
        "exclude_mats_collider": [
            "Mat_02", "Mat_05_Mat_05", "Mat_06_Mat_06", "Mat_10_Mat_10",
            "Mat_11_Mat_11", "Mat_13_Mat_13", "Mat_14_Mat_14", "Mat_15_Mat_15",
            "Mat_16_1", "Mat_17_Mat_17", "Mat_18_1", "Mat_19_Mat_19",
            "Mat_20_1", "Mat_21_Mat_21", "Mat_24_Mat_24", "Mat_25_Mat_25",
            "Mat_26_1", "Mat_27_Mat_27",
        ],
        "hair_style": "long_tail",
        "skirt_z_cap_offset": 0.05,
        "hair_dangling_mode": "pmx_physics",
        "skirt_dangling_mode": "pmx_physics",
    },
    "furina": {
        "pmx_skirt_bone_prefixes": ("HB1_",),
        "tail_prefixes": ("HB2_", "HB3_", "HB4_"),
        "mode": "pmx_rig",
        "pmx_path": r"D:\Github\output\mihoyo-official-toon\extracted\furina\【芙宁娜】.pmx",
        "body_bone_map": DEFAULT_BODY_BONE_MAP,
        "has_skirt": True,
        "hair_mats": ["Mat_10_Mat_10", "Mat_11_2"],
        "skirt_mats": [
            "Mat_23_Mat_23", "Mat_24_1", "Mat_25_2", "Mat_26_3",
            "Mat_27_Mat_27", "Mat_28_Mat_28", "Mat_29_1", "Mat_30_2",
        ],
        "skirt_mats_below_waist": ["Mat_15_1"],
        "face_mats": ["Mat_00_Mat_00"],
        "body_mats": [
            "Mat_00_Mat_00", "Mat_12_Mat_12", "Mat_14_2", "Mat_17_Mat_17", "Mat_20_Mat_20",
        ],
        "exclude_mats_collider": [
            "Mat_10_Mat_10", "Mat_11_2", "Mat_15_1", "Mat_18_Mat_18", "Mat_19_Mat_19",
            "Mat_21_Mat_21", "Mat_23_Mat_23", "Mat_24_1", "Mat_25_2", "Mat_26_3",
            "Mat_27_Mat_27", "Mat_28_Mat_28", "Mat_29_1", "Mat_30_2",
        ],
        "hair_style": "back_tails",
        "skirt_z_cap_offset": 0.06,
        "hair_dangling_mode": "pmx_physics",
        "skirt_dangling_mode": "pmx_physics",
    },
}


# ---------------------------------------------------------------------------
# Coordinate & math helpers
# ---------------------------------------------------------------------------

def b_to_g(v: Vector) -> list[float]:
    """Blender Z-up right-handed (x, y, z) -> glTF/Godot Y-up (x, z, -y)."""
    return [round(float(v.x), 5), round(float(v.z), 5), round(float(-v.y), 5)]


def b_to_g_dir(v: Vector) -> list[float]:
    d = Vector((v.x, v.z, -v.y))
    if d.length > 1e-8:
        d.normalize()
    return [round(float(d.x), 5), round(float(d.y), 5), round(float(d.z), 5)]


def b_to_g_vec(v: Vector) -> Vector:
    return Vector((float(v.x), float(v.z), float(-v.y)))


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    if abs(edge1 - edge0) < 1e-8:
        return 1.0 if x >= edge1 else 0.0
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def median(vals: list[float], default: float = 0.0) -> float:
    if not vals:
        return default
    s = sorted(vals)
    n = len(s)
    m = n // 2
    return float(s[m]) if (n % 2 == 1) else 0.5 * (float(s[m - 1]) + float(s[m]))


def percentile(vals: list[float], q: float, default: float = 0.0) -> float:
    if not vals:
        return default
    s = sorted(vals)
    idx = max(0, min(len(s) - 1, int(round((len(s) - 1) * q))))
    return float(s[idx])


def dist_point_to_segment(p: Vector, a: Vector, b: Vector) -> float:
    ab = b - a
    l2 = ab.length_squared
    if l2 < 1e-12:
        return (p - a).length
    t = max(0.0, min(1.0, (p - a).dot(ab) / l2))
    return (p - (a + ab * t)).length


def mat_matches(mat_name: str, patterns: list[str]) -> bool:
    for pat in patterns:
        if mat_name == pat or mat_name.startswith(pat + ".") or (pat in mat_name and not pat.startswith("Mat_")):
            return True
    return False


def alpha_to_heat(a: float) -> tuple[float, float, float, float]:
    """Red (pinned=0) -> Yellow (0.5) -> Cyan (free=1)."""
    t = max(0.0, min(1.0, float(a)))
    if t < 0.5:
        u = t * 2.0
        return (1.0, u, 0.12, t)
    u = (t - 0.5) * 2.0
    return (1.0 - u, 1.0, 0.12 + 0.88 * u, t)


def make_simmesh_object(name, verts_local, faces, alphas, parent_arm, anchor_bone_name):
    mesh = bpy.data.meshes.new(name + "_Mesh")
    bm = bmesh.new()
    bm_verts = [bm.verts.new(Vector(p)) for p in verts_local]
    bm.verts.ensure_lookup_table()
    degen = 0
    for f in faces:
        try:
            vs = [bm_verts[i] for i in f]
            face = bm.faces.new(vs)
            face.smooth = True
            if face.calc_area() < 1e-8:
                degen += 1
        except ValueError:
            degen += 1
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()

    # Single BYTE_COLOR (POINT) attribute wired to Principled BSDF Base Color
    # so glTF exports clean COLOR_0 with zero warnings and no duplicate COLOR_1.
    col_attr = mesh.color_attributes.new(name="Color", type="BYTE_COLOR", domain="POINT")
    for i, a in enumerate(alphas):
        r, g, b, al = alpha_to_heat(a)
        col_attr.data[i].color = (r, g, b, al)
    mesh.color_attributes.active_color = col_attr
    mesh.color_attributes.render_color_index = 0

    mat = bpy.data.materials.new(name=name + "_Mat")
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    if bsdf:
        vcol = nt.nodes.new("ShaderNodeVertexColor")
        vcol.layer_name = "Color"
        nt.links.new(vcol.outputs["Color"], bsdf.inputs["Base Color"])
        nt.links.new(vcol.outputs["Alpha"], bsdf.inputs["Alpha"])
        bsdf.inputs["Roughness"].default_value = 0.65
    mesh.materials.append(mat)

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.parent = parent_arm
    obj.matrix_parent_inverse = parent_arm.matrix_world.inverted()
    obj.matrix_world = parent_arm.matrix_world.copy()

    vg = obj.vertex_groups.new(name=anchor_bone_name)
    vg.add(list(range(len(verts_local))), 1.0, "REPLACE")
    mod = obj.modifiers.new(name="Armature", type="ARMATURE")
    mod.object = parent_arm
    return obj, degen


# ---------------------------------------------------------------------------
# Pure-Python PMX binary parser (vertices, bone weights, bones)
# ---------------------------------------------------------------------------

def parse_pmx_rig(path: Path) -> dict:
    b = path.read_bytes()
    if b[:4] != b"PMX ":
        raise RuntimeError(f"Not a PMX file: {path}")
    gcnt = b[8]
    g = list(b[9 : 9 + gcnt])
    pos = 9 + gcnt
    enc = "utf-16-le" if g[0] == 0 else "utf-8"
    add_uv, v_sz, t_sz, m_sz, b_sz = g[1], g[2], g[3], g[4], g[5]

    def rstr() -> str:
        nonlocal pos
        n = struct.unpack_from("<i", b, pos)[0]
        pos += 4
        s = b[pos : pos + n].decode(enc, errors="replace")
        pos += n
        return s

    def ridx(sz: int, signed: bool = True) -> int:
        nonlocal pos
        fmt = {1: ("<b" if signed else "<B"), 2: ("<h" if signed else "<H"), 4: "<i"}[sz]
        v = struct.unpack_from(fmt, b, pos)[0]
        pos += sz
        return v

    rstr(); rstr(); rstr(); rstr()
    vcnt = struct.unpack_from("<i", b, pos)[0]
    pos += 4
    verts_pos = []
    verts_weights = []
    for _ in range(vcnt):
        x, y, z = struct.unpack_from("<3f", b, pos)
        pos += 32 + 16 * add_uv
        wt = b[pos]
        pos += 1
        ws: list[tuple[int, float]] = []
        if wt == 0:  # BDEF1
            bi0 = ridx(b_sz, True)
            ws = [(bi0, 1.0)]
        elif wt == 1:  # BDEF2
            bi0 = ridx(b_sz, True)
            bi1 = ridx(b_sz, True)
            w0 = struct.unpack_from("<f", b, pos)[0]
            pos += 4
            ws = [(bi0, w0), (bi1, 1.0 - w0)]
        elif wt == 2 or wt == 4:  # BDEF4 / QDEF
            bis = [ridx(b_sz, True) for _ in range(4)]
            fws = struct.unpack_from("<4f", b, pos)
            pos += 16
            ws = [(bis[k], fws[k]) for k in range(4) if fws[k] > 1e-5]
        elif wt == 3:  # SDEF
            bi0 = ridx(b_sz, True)
            bi1 = ridx(b_sz, True)
            w0 = struct.unpack_from("<f", b, pos)[0]
            pos += 40
            ws = [(bi0, w0), (bi1, 1.0 - w0)]
        else:
            raise RuntimeError(f"Unsupported PMX weight type {wt} in {path}")
        pos += 4  # edge scale
        verts_pos.append((x, y, z))
        verts_weights.append(ws)

    fcnt = struct.unpack_from("<i", b, pos)[0]
    pos += 4 + fcnt * v_sz
    tcnt = struct.unpack_from("<i", b, pos)[0]
    pos += 4
    for _ in range(tcnt):
        rstr()
    mcnt = struct.unpack_from("<i", b, pos)[0]
    pos += 4
    for _ in range(mcnt):
        rstr(); rstr()
        pos += 16 + 12 + 4 + 12 + 1 + 16 + 4 + t_sz + t_sz + 1
        stf = b[pos]
        pos += 1 + (1 if stf == 1 else t_sz)
        rstr()
        pos += 4

    bcnt = struct.unpack_from("<i", b, pos)[0]
    pos += 4
    bones = []
    for _ in range(bcnt):
        bn = rstr(); rstr()
        px, py, pz = struct.unpack_from("<3f", b, pos)
        pos += 12
        par = ridx(b_sz, True)
        pos += 4  # transform layer
        flags = struct.unpack_from("<H", b, pos)[0]
        pos += 2
        if flags & 0x0001:
            pos += b_sz
        else:
            pos += 12
        if flags & 0x0100 or flags & 0x0200:
            pos += b_sz + 4
        if flags & 0x0400:
            pos += 12
        if flags & 0x0800:
            pos += 24
        if flags & 0x2000:
            pos += 4
        if flags & 0x0020:
            pos += b_sz + 8
            lk = struct.unpack_from("<i", b, pos)[0]
            pos += 4
            for _ in range(lk):
                pos += b_sz
                lim = b[pos]
                pos += 1
                if lim:
                    pos += 24
        bones.append({"name": bn, "pos": (px, py, pz), "parent": par})

    # Map every PMX bone to its nearest canonical MMD ancestor (if any)
    bone_to_canon: list[str] = ["Hips"] * bcnt
    bone_is_non_core_sub: list[bool] = [False] * bcnt
    for bi in range(bcnt):
        cur = bi
        hops = 0
        found = "Hips"
        seen = set()
        while 0 <= cur < bcnt and cur not in seen:
            seen.add(cur)
            nm = bones[cur]["name"]
            if nm in MMD_TO_CANONICAL:
                found = MMD_TO_CANONICAL[nm]
                break
            cur = bones[cur]["parent"]
            hops += 1
        bone_to_canon[bi] = found
        # Non-core bones hanging beneath Head/Hips/Spine/Chest (hair/skirt/ribbon physics bones)
        nm0 = bones[bi]["name"]
        bone_is_non_core_sub[bi] = (nm0 not in MMD_TO_CANONICAL) and (hops > 0)

    return {
        "verts_pos": verts_pos,
        "verts_weights": verts_weights,
        "bones": bones,
        "bone_to_canon": bone_to_canon,
        "bone_is_non_core_sub": bone_is_non_core_sub,
    }


def align_and_rig_from_pmx(slug: str, spec: dict, mesh_objs: list) -> tuple[object, dict, dict, float]:
    """Build 19-bone EzArmature from PMX, align to imported GLB (<2mm), and transfer weights via KDTree."""
    pmx_path = Path(spec["pmx_path"])
    if not pmx_path.exists():
        raise FileNotFoundError(f"Missing PMX for {slug}: {pmx_path}")
    pmx = parse_pmx_rig(pmx_path)

    # Compute GLB combined bbox in world space
    glb_pts = []
    for obj in mesh_objs:
        mw = obj.matrix_world
        for v in obj.data.vertices:
            glb_pts.append(mw @ v.co)
    g_min = Vector((min(p.x for p in glb_pts), min(p.y for p in glb_pts), min(p.z for p in glb_pts)))
    g_max = Vector((max(p.x for p in glb_pts), max(p.y for p in glb_pts), max(p.z for p in glb_pts)))
    g_size = g_max - g_min
    g_cx = 0.5 * (g_min.x + g_max.x)
    g_cy = 0.5 * (g_min.y + g_max.y)

    # Test orientation candidates to find exact PMX->Blender match (<2mm mean error)
    pmx_raw = pmx["verts_pos"]
    candidates = [
        ("x_z_y", lambda p: Vector((p[0], p[2], p[1]))),
        ("-x_z_y", lambda p: Vector((-p[0], p[2], p[1]))),
        ("x_-z_y", lambda p: Vector((p[0], -p[2], p[1]))),
        ("-x_-z_y", lambda p: Vector((-p[0], -p[2], p[1]))),
    ]
    sample_glb = glb_pts[:: max(1, len(glb_pts) // 2500)]
    best = None
    for label, fn in candidates:
        tpts = [fn(p) for p in pmx_raw]
        p_min_x = min(v.x for v in tpts); p_max_x = max(v.x for v in tpts)
        p_min_y = min(v.y for v in tpts); p_max_y = max(v.y for v in tpts)
        p_min_z = min(v.z for v in tpts); p_max_z = max(v.z for v in tpts)
        pz_h = max(1e-5, p_max_z - p_min_z)
        sc_candidates = [g_size.z / pz_h, 0.08]
        for sc in sc_candidates:
            pcx = 0.5 * (p_min_x + p_max_x)
            pcy = 0.5 * (p_min_y + p_max_y)
            norm_off = mesh_objs[0].parent.matrix_world.translation.copy() if mesh_objs[0].parent is not None else Vector((0.0, 0.0, 0.0))
            init_offs = [
                norm_off,
                Vector((0.0, 0.0, 0.0)),
                Vector((0.0, 0.0, g_min.z - p_min_z * sc)),
                Vector((g_cx - pcx * sc, g_cy - pcy * sc, g_min.z - p_min_z * sc)),
            ]
            base_kd = KDTree(len(tpts))
            for i, v in enumerate(tpts):
                base_kd.insert(v * sc, i)
            base_kd.balance()
            for init_off in init_offs:
                off = init_off.copy()
                # 4-step median-delta ICP refinement so skipped parts (e.g. wings, hair+) cannot bias offset
                for _ in range(4):
                    dxs, dys, dzs = [], [], []
                    for gp in sample_glb:
                        co, _, d = base_kd.find(gp - off)
                        if d < 0.15:
                            dp = gp - co
                            dxs.append(dp.x); dys.append(dp.y); dzs.append(dp.z)
                    if len(dxs) < 100:
                        break
                    off = Vector((median(dxs), median(dys), median(dzs)))
                # Measure trimmed mean (p90) error after refinement
                dists = sorted(base_kd.find(gp - off)[2] for gp in sample_glb)
                trim_n = max(1, int(len(dists) * 0.90))
                mean_d = sum(dists[:trim_n]) / trim_n
                if best is None or mean_d < best[0]:
                    best = (mean_d, label, fn, sc, off, base_kd, tpts)

    mean_err, best_label, best_fn, best_sc, best_off, _, best_tpts = best
    kd = KDTree(len(best_tpts))
    for i, v in enumerate(best_tpts):
        kd.insert(v * best_sc + best_off, i)
    kd.balance()
    print(f"  [{slug}] PMX align: candidate={best_label} scale={best_sc:.6f} mean_kdtree_err={mean_err*1000:.3f}mm")
    if mean_err > 0.003:
        raise RuntimeError(f"PMX->GLB alignment error too large for {slug}: {mean_err*1000:.3f}mm (> 3mm)")

    # Build canonical 19-bone positions in Blender world space
    canon_pos: dict[str, Vector] = {}
    canon_pos_priority: dict[str, int] = {}
    for binfo in pmx["bones"]:
        cn = MMD_TO_CANONICAL.get(binfo["name"])
        if cn:
            # Prefer MMD's deform variant when both the ordinary and D bone
            # exist; render weights are commonly authored against the D chain.
            priority = 1 if binfo["name"].endswith("D") and cn in (
                "L_UpperLeg", "L_LowerLeg", "L_Foot",
                "R_UpperLeg", "R_LowerLeg", "R_Foot",
            ) else 0
            if cn in canon_pos and priority < canon_pos_priority[cn]:
                continue
            canon_pos[cn] = best_fn(binfo["pos"]) * best_sc + best_off
            canon_pos_priority[cn] = priority

    missing = [cn for cn in CANONICAL_BODY_BONES if cn not in canon_pos]
    if missing:
        raise RuntimeError(f"[{slug}] Missing canonical MMD bones: {missing}")

    # Create EzArmature
    arm_data = bpy.data.armatures.new("EzArmature_Data")
    arm_obj = bpy.data.objects.new("EzArmature", arm_data)
    bpy.context.scene.collection.objects.link(arm_obj)
    arm_obj.matrix_world = Matrix.Identity(4)

    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    ebones = arm_data.edit_bones
    created = {}
    for cn in CANONICAL_BODY_BONES:
        eb = ebones.new(cn)
        head = canon_pos[cn]
        # Orient tail naturally toward child bone (or sensible default offset)
        child_map = {
            "Hips": "Spine", "Spine": "Chest", "Chest": "Neck", "Neck": "Head",
            "L_Shoulder": "L_UpperArm", "L_UpperArm": "L_LowerArm", "L_LowerArm": "L_Hand",
            "R_Shoulder": "R_UpperArm", "R_UpperArm": "R_LowerArm", "R_LowerArm": "R_Hand",
            "L_UpperLeg": "L_LowerLeg", "L_LowerLeg": "L_Foot",
            "R_UpperLeg": "R_LowerLeg", "R_LowerLeg": "R_Foot",
        }
        if cn in child_map and child_map[cn] in canon_pos:
            tail = canon_pos[child_map[cn]]
            if (tail - head).length < 0.01:
                tail = head + Vector((0.0, 0.0, 0.05))
        elif cn == "Head":
            tail = head + Vector((0.0, 0.0, 0.14))
        elif cn == "L_Hand":
            tail = head + Vector((0.06, 0.0, 0.0))
        elif cn == "R_Hand":
            tail = head + Vector((-0.06, 0.0, 0.0))
        else:
            tail = head + Vector((0.0, -0.08, -0.02))
        eb.head = head
        eb.tail = tail
        eb.use_connect = False
        eb.use_deform = True
        created[cn] = eb
    for cn in CANONICAL_BODY_BONES:
        pn = CANONICAL_PARENTS[cn]
        if pn:
            created[cn].parent = created[pn]
    bpy.ops.object.mode_set(mode="OBJECT")
    bpy.context.view_layer.update()

    # Transfer weights to every GLB mesh vertex via KDTree + record physics-sub flags per (obj, vi)
    # Keep the source garment guides and their actual painted influences.
    guides = {b["name"]: best_fn(b["pos"]) * best_sc + best_off for b in pmx["bones"]}
    source_weights = {}
    tail_weights = {}
    pmx_vw = pmx["verts_weights"]
    b2c = pmx["bone_to_canon"]
    b_sub = pmx["bone_is_non_core_sub"]
    head_sub_map: dict[tuple[str, int], float] = {}
    hips_sub_map: dict[tuple[str, int], float] = {}
    unskinned_fallback = 0
    total_verts = 0

    for obj in mesh_objs:
        mw = obj.matrix_world
        obj.parent = arm_obj
        obj.matrix_parent_inverse = arm_obj.matrix_world.inverted()
        obj.matrix_world = mw
        vg_map = {cn: obj.vertex_groups.new(name=cn) for cn in CANONICAL_BODY_BONES}

        for v in obj.data.vertices:
            total_verts += 1
            wp = mw @ v.co
            _, pi, _ = kd.find(wp)
            acc: dict[str, float] = {}
            head_sub_w = 0.0
            hips_sub_w = 0.0
            for bi, w in pmx_vw[pi]:
                if bi < 0 or bi >= len(b2c) or w <= 1e-5:
                    continue
                name = pmx["bones"][bi]["name"]
                if slug in ("ellen_campus", "furina", "firefly", "kiana_hof"):
                    source_weights.setdefault((obj.name, v.index), []).append((name, w))
                if name.startswith(spec.get("tail_prefixes", ())):
                    tail_weights.setdefault((obj.name, v.index), []).append((name, w))
                cn = b2c[bi]
                acc[cn] = acc.get(cn, 0.0) + w
                prefixes = spec.get("pmx_skirt_bone_prefixes", ())
                if prefixes and pmx["bones"][bi]["name"].startswith(prefixes):
                    hips_sub_w += w
                if b_sub[bi]:
                    if cn == "Head":
                        head_sub_w += w
                    elif not prefixes and cn in ("Hips", "Spine", "Chest", "L_UpperLeg", "R_UpperLeg"):
                        hips_sub_w += w
            s = sum(acc.values())
            if s < 1e-5:
                # Fallback to nearest canonical bone segment
                unskinned_fallback += 1
                best_cn = "Head" if wp.z >= canon_pos["Neck"].z else "Hips"
                acc = {best_cn: 1.0}
                s = 1.0
            # Keep top 4 influences normalized to 1.0
            top = sorted(acc.items(), key=lambda kv: kv[1], reverse=True)[:4]
            ts = sum(w for _, w in top) or 1.0
            for cn, w in top:
                vg_map[cn].add([v.index], w / ts, "REPLACE")
            head_sub_map[(obj.name, v.index)] = min(1.0, head_sub_w / s)
            hips_sub_map[(obj.name, v.index)] = min(1.0, hips_sub_w / s)

        mod = obj.modifiers.new(name="Armature", type="ARMATURE")
        mod.object = arm_obj

    print(f"  [{slug}] Weight transfer complete: verts={total_verts} fallback={unskinned_fallback} ({unskinned_fallback*100.0/max(1,total_verts):.2f}%)")
    if total_verts > 0 and (unskinned_fallback / total_verts) > 0.01:
        raise RuntimeError(f"[{slug}] Too many unskinned fallback verts: {unskinned_fallback}/{total_verts}")
    return arm_obj, head_sub_map, hips_sub_map, mean_err, guides, tail_weights, source_weights


# ---------------------------------------------------------------------------
# Vertex gathering across single-mesh (Hayakawa) or multi-mesh (Kiana/miHoYo)
# ---------------------------------------------------------------------------

def get_mat_name(obj, poly_mat_idx: int) -> str:
    if 0 <= poly_mat_idx < len(obj.material_slots):
        sl = obj.material_slots[poly_mat_idx]
        if sl and sl.material:
            return sl.material.name
    return ""


def collect_verts_by_mats(mesh_objs: list, mat_patterns: list[str], z_max: float | None = None) -> list[tuple[object, int, Vector]]:
    seen = set()
    out = []
    for obj in mesh_objs:
        me = obj.data
        mw = obj.matrix_world
        for poly in me.polygons:
            mn = get_mat_name(obj, poly.material_index)
            if not mat_matches(mn, mat_patterns):
                continue
            for vi in poly.vertices:
                key = (obj.name, vi)
                if key in seen:
                    continue
                wp = mw @ me.vertices[vi].co
                if z_max is not None and wp.z > z_max:
                    continue
                seen.add(key)
                out.append((obj, vi, wp))
    return out


# ---------------------------------------------------------------------------
# Hair SimMesh & 55 bone chains
# ---------------------------------------------------------------------------

def ang_diff_deg(a: float, b: float) -> float:
    return abs((a - b + 180.0) % 360.0 - 180.0)


def pt_az_deg(p: Vector, center: Vector) -> float:
    # 0 deg = front (-Y), +90 = +X (left), 180 = +Y (back), -90 = -X (right)
    return math.degrees(math.atan2(p.x - center.x, -(p.y - center.y)))


def hair_influence(spec, obj, vi, wp, head, head_sub):
    mode = spec["hair_dangling_mode"]
    if mode == "authored":
        return authored_hair_weight(spec, obj, vi, wp, head, smoothstep)
    if mode in ("pb_hair", "pigtail_ramp"):
        groups = [(obj.vertex_groups[g.group].name, g.weight) for g in obj.data.vertices[vi].groups]
        if mode == "pb_hair":
            return min(1.0, sum(w for name,w in groups if name.startswith("PB_") and "Hair" in name))
        dx = abs(wp.x-head.x)
        if dx > 0.095:
            return smoothstep(0.085, 0.145, dx)
        hair = sum(w for name,w in groups if "Hair" in name)
        return min(1.0, max(hair*0.85, smoothstep(0.02, 0.18, head.z+0.06-wp.z)*0.92))
    ramp = smoothstep(0.01, 0.19, head.z+0.04-wp.z)
    return max(head_sub.get((obj.name, vi), 0.0), ramp*(0.95 if wp.y > head.y-0.02 else 0.72))



def build_skirt_simmesh(slug, entries, hips, cols=16, rows=6):
    """Choose a local hem per sector so short front panels do not follow long coat tails."""
    pts = [wp for _, _, wp in entries]
    top, bottom = max(p.z for p in pts), min(p.z for p in pts)
    if len(pts) < 40 or top - bottom < 0.10:
        raise ValueError(f"{slug}: insufficient lower garment geometry")
    seeds, chains, meta = [], [], []
    for col in range(cols):
        # Furina has an open coat with no front fabric. Spread the roots across its back arc.
        angle = (101 + 158*col/max(1, cols-1)) if slug == "furina" else -180 + 360*col/cols
        def deviation(point):
            return ang_diff_deg(pt_az_deg(point, hips), angle)
        ordered = sorted(pts, key=deviation)
        sector_half_angle = 24 if slug == "ellen_campus" else 15
        sector = [p for p in ordered if deviation(p) <= sector_half_angle] or ordered[:12]
        if len(sector) < 8:
            sector = ordered[:12]
        # Keep the reference on the actual garment even on open or asymmetric panels.
        z0 = max(p.z for p in sector)
        z1 = min(p.z for p in sector)
        if z0-z1 < 0.09:
            sector = ordered[:max(24, len(ordered)//10)]
            z0, z1 = max(p.z for p in sector), min(p.z for p in sector)
        chain = []
        ellen_root = None
        if slug == "ellen_campus":
            upper_band = [p for p in sector if p.z >= z0 - 0.070]
            if upper_band:
                ellen_root = max(upper_band, key=lambda p: math.hypot(p.x - hips.x, p.y - hips.y))
        for row in range(rows):
            z = z0+(z1-z0)*row/max(1, rows-1)
            sample = min(sector, key=lambda p: abs(p.z-z) + 0.002*deviation(p))
            if row == 0 and ellen_root is not None:
                sample = ellen_root
            radius = math.hypot(sample.x-hips.x, sample.y-hips.y)
            theta = math.radians(angle)
            chain.append(len(seeds))
            seeds.append(Vector((hips.x + radius*math.sin(theta), hips.y - radius*math.cos(theta), z)))
        chains.append(chain)
        meta.append({"label": f"skirt_{col:02d}", "deg": angle, "indices": chain})
    return seeds, chains, meta, top, bottom


# ---------------------------------------------------------------------------
# Eve-style 14 Tight-Fitted Colliders (3 spheres + 2 OBB boxes + 9 tapered capsules)
# ---------------------------------------------------------------------------

def build_eve_colliders(
    slug: str,
    spec: dict,
    mesh_objs: list,
    arm_obj,
    bone_pos: dict[str, Vector],
    floor_z: float,
    sim_rest_pts_g: list[Vector],
) -> tuple[list[dict], int]:
    """Compute 14 Eve-style colliders in Godot Skeleton-local rest coordinates."""
    exclude_mats = spec.get("exclude_mats_collider", [])
    exclude_vg_subs = spec.get("exclude_body_vg_sub", [])
    face_mats = spec.get("face_mats", [])
    body_mats = spec.get("body_mats", [])

    # Gather pure body + face vertices (strictly excluding hair, skirt, backpack, wings)
    body_pts: list[Vector] = []
    face_pts: list[Vector] = []
    for obj in mesh_objs:
        me = obj.data
        mw = obj.matrix_world
        vgroups = {vg.index: vg.name for vg in obj.vertex_groups}
        # Map vertex -> material names touching it
        v_mats: dict[int, set[str]] = {}
        for poly in me.polygons:
            mn = get_mat_name(obj, poly.material_index)
            for vi in poly.vertices:
                v_mats.setdefault(vi, set()).add(mn)
        for vi, mset in v_mats.items():
            if any(mat_matches(m, face_mats) for m in mset):
                face_pts.append(mw @ me.vertices[vi].co)
            if exclude_mats and all(mat_matches(m, exclude_mats) for m in mset):
                continue
            if body_mats and not any(mat_matches(m, body_mats) for m in mset):
                continue
            v = me.vertices[vi]
            if exclude_vg_subs:
                skip_vg = False
                for g in v.groups:
                    gn = vgroups.get(g.group, "")
                    if g.weight > 0.25 and any(sub in gn for sub in exclude_vg_subs):
                        skip_vg = True
                        break
                if skip_vg:
                    continue
            body_pts.append(mw @ v.co)

    if len(body_pts) < 100:
        raise RuntimeError(f"[{slug}] Too few pure body verts for colliders: {len(body_pts)}")

    head = bone_pos["Head"]
    neck = bone_pos["Neck"]
    chest = bone_pos["Chest"]
    spine = bone_pos["Spine"]
    hips = bone_pos["Hips"]
    lua = bone_pos["L_UpperArm"]; lla = bone_pos["L_LowerArm"]; lha = bone_pos["L_Hand"]
    rua = bone_pos["R_UpperArm"]; rla = bone_pos["R_LowerArm"]; rha = bone_pos["R_Hand"]
    lul = bone_pos["L_UpperLeg"]; lll = bone_pos["L_LowerLeg"]; lft = bone_pos["L_Foot"]
    rul = bone_pos["R_UpperLeg"]; rll = bone_pos["R_LowerLeg"]; rft = bone_pos["R_Foot"]

    def seg_radius(a: Vector, b: Vector, q: float, r_min: float, r_max: float, pool: list[Vector] | None = None, end_trim: float = 0.14):
        src = pool if pool is not None else body_pts
        ab = b - a
        l2 = ab.length_squared
        if l2 < 1e-8:
            return (r_min + r_max) * 0.5, (r_min + r_max) * 0.5
        rs_a, rs_b = [], []
        for p in src:
            u = (p - a).dot(ab) / l2
            if u < end_trim or u > 1.0 - end_trim:
                continue
            d = (p - (a + ab * u)).length
            if d > r_max * 1.9:
                continue
            if u <= 0.55:
                rs_a.append(d)
            if u >= 0.45:
                rs_b.append(d)
        ra = max(r_min, min(r_max, percentile(rs_a, q, (r_min + r_max) * 0.5)))
        rb = max(r_min, min(r_max, percentile(rs_b, q, (r_min + r_max) * 0.5)))
        return ra, rb

    # 1) Head cranium sphere (Eve formula: r = clamp((hi.x-lo.x)*0.51, 0.072, 0.088))
    if len(face_pts) >= 20:
        fxs = [p.x for p in face_pts]
        fys = [p.y for p in face_pts]
        fzs = [p.z for p in face_pts]
        fx_lo, fx_hi = percentile(fxs, 0.05), percentile(fxs, 0.95)
        fy_lo, fy_hi = percentile(fys, 0.05), percentile(fys, 0.95)
        fz_lo, fz_hi = percentile(fzs, 0.05), percentile(fzs, 0.95)
        head_r = max(0.072, min(0.088, (fx_hi - fx_lo) * 0.51))
        head_c = Vector((0.5 * (fx_lo + fx_hi), fy_hi - head_r * 0.28, 0.5 * (fz_lo + fz_hi) + 0.012))
    else:
        head_r = 0.080
        head_c = head + Vector((0.0, 0.015, 0.068))

    # 2) Bust spheres (front chest left/right quadrants, attached to Chest)
    torso_front_z0 = chest.z - 0.04
    torso_front_z1 = neck.z - 0.02
    chest_front_y = percentile([p.y for p in body_pts if torso_front_z0 <= p.z <= torso_front_z1 and abs(p.x - chest.x) < 0.13], 0.12, chest.y - 0.09)
    bust_pts_l = [p for p in body_pts if torso_front_z0 <= p.z <= torso_front_z1 and 0.015 <= (p.x - chest.x) <= 0.115 and p.y < chest.y - 0.02]
    bust_r = 0.046
    bust_y = chest.y - 0.042
    bust_z = chest.z + 0.055
    bust_x = 0.054
    if len(bust_pts_l) >= 12:
        bust_z = median([p.z for p in bust_pts_l], bust_z)
        front_edge = percentile([p.y for p in bust_pts_l], 0.05, chest_front_y)
        bust_r = max(0.036, min(0.060, abs(chest.y - front_edge) * 0.48))
        bust_y = front_edge + bust_r * 0.92
        bust_x = max(0.040, min(0.072, median([abs(p.x - chest.x) for p in bust_pts_l], 0.054)))

    # 3) Two back-curve-tilted Torso OBB boxes (torso_upper on Chest, torso_lower on Spine)
    def fit_torso_obb(z_lo: float, z_hi: float, fallback_center: Vector, half_cap: tuple[float, float, float]):
        band = [p for p in body_pts if z_lo <= p.z <= z_hi and abs(p.x - fallback_center.x) <= 0.16]
        if len(band) >= 20:
            x_hi = percentile([abs(p.x - fallback_center.x) for p in band], 0.88, 0.105)
            y_front = percentile([p.y for p in band], 0.08, fallback_center.y - 0.075)
            y_back = percentile([p.y for p in band], 0.92, fallback_center.y + 0.065)
            # Clamp back extent so trailing accessories can never push the OBB backwards
            y_back = min(y_back, fallback_center.y + 0.088)
            y_front = max(y_front, fallback_center.y - 0.115)
            cx = fallback_center.x
            cy = 0.5 * (y_front + y_back)
            cz = 0.5 * (z_lo + z_hi)
            hx = max(0.065, min(half_cap[0], x_hi * 0.92))
            hy = max(0.052, min(half_cap[1], 0.5 * (y_back - y_front) * 0.90))
            hz = max(0.055, min(half_cap[2], 0.5 * (z_hi - z_lo) * 0.96))
            return Vector((cx, cy, cz)), Vector((hx, hy, hz))
        return fallback_center, Vector(half_cap)

    z_mid_torso = 0.5 * (chest.z + spine.z) + 0.015
    u_c, u_h = fit_torso_obb(z_mid_torso, neck.z - 0.025, chest, (0.118, 0.086, 0.115))
    l_c, l_h = fit_torso_obb(max(floor_z + 0.55, hips.z - 0.065), z_mid_torso + 0.01, hips, (0.122, 0.088, 0.115))

    # 4) 9 Tapered Capsules (neck + 4 arms + 4 legs)
    nk_ra, nk_rb = seg_radius(neck, head, 0.65, 0.036, 0.056, end_trim=0.05)
    l_ua_ra, l_ua_rb = seg_radius(lua, lla, 0.62, 0.030, 0.048)
    l_la_ra, l_la_rb = seg_radius(lla, lha, 0.62, 0.024, 0.040)
    r_ua_ra, r_ua_rb = seg_radius(rua, rla, 0.62, 0.030, 0.048)
    r_la_ra, r_la_rb = seg_radius(rla, rha, 0.62, 0.024, 0.040)
    thigh_r_max = float(spec.get("thigh_collider_radius_max", 0.078))
    thigh_q = float(spec.get("thigh_collider_percentile", 0.62))
    l_th_ra, l_th_rb = seg_radius(lul, lll, thigh_q, 0.044, thigh_r_max)
    l_cf_ra, l_cf_rb = seg_radius(lll, lft, 0.60, 0.030, 0.056)
    r_th_ra, r_th_rb = seg_radius(rul, rll, thigh_q, 0.044, thigh_r_max)
    r_cf_ra, r_cf_rb = seg_radius(rll, rft, 0.60, 0.030, 0.056)

    # Convert Blender box half-extents (x=left, y=back, z=up) -> Godot (x=left, y=up, z=back-negated)
    def box_half_g(hb: Vector) -> list[float]:
        return [round(float(hb.x), 5), round(float(hb.z), 5), round(float(hb.y), 5)]

    colliders: list[dict] = [
        {
            "id": "head_cranium",
            "part": "all",
            "type": "sphere",
            "bone": "Head",
            "center_rest": b_to_g(head_c),
            "radius": round(float(head_r), 5),
            "use_head_rest_clamp": True,
        },
        {
            "id": "bust_l",
            "part": "all",
            "type": "sphere",
            "bone": "Chest",
            "center_rest": b_to_g(Vector((chest.x + bust_x, bust_y, bust_z))),
            "radius": round(float(bust_r), 5),
        },
        {
            "id": "bust_r",
            "part": "all",
            "type": "sphere",
            "bone": "Chest",
            "center_rest": b_to_g(Vector((chest.x - bust_x, bust_y, bust_z))),
            "radius": round(float(bust_r), 5),
        },
        {
            "id": "torso_upper",
            "part": "all",
            "type": "box",
            "bone": "Chest",
            "center_rest": b_to_g(u_c),
            "half_extents": box_half_g(u_h),
            "pitch_deg": -10.0,
            "hair_z_bias": -1,
        },
        {
            "id": "torso_lower",
            "part": "all",
            "type": "box",
            "bone": "Spine",
            "center_rest": b_to_g(l_c),
            "half_extents": box_half_g(l_h),
            "pitch_deg": 12.0,
            "hair_z_bias": -1,
        },
        {
            "id": "neck",
            "part": "all",
            "type": "tapered_capsule",
            "bone_a": "Neck",
            "bone_b": "Head",
            "p0_rest": b_to_g(neck),
            "p1_rest": b_to_g(head),
            "radius_a": round(float(nk_ra), 5),
            "radius_b": round(float(nk_rb), 5),
        },
        {
            "id": "arm_l_upper",
            "part": "all",
            "type": "tapered_capsule",
            "bone_a": "L_UpperArm",
            "bone_b": "L_LowerArm",
            "p0_rest": b_to_g(lua),
            "p1_rest": b_to_g(lla),
            "radius_a": round(float(l_ua_ra), 5),
            "radius_b": round(float(l_ua_rb), 5),
        },
        {
            "id": "arm_l_lower",
            "part": "all",
            "type": "tapered_capsule",
            "bone_a": "L_LowerArm",
            "bone_b": "L_Hand",
            "p0_rest": b_to_g(lla),
            "p1_rest": b_to_g(lha),
            "radius_a": round(float(l_la_ra), 5),
            "radius_b": round(float(l_la_rb), 5),
        },
        {
            "id": "arm_r_upper",
            "part": "all",
            "type": "tapered_capsule",
            "bone_a": "R_UpperArm",
            "bone_b": "R_LowerArm",
            "p0_rest": b_to_g(rua),
            "p1_rest": b_to_g(rla),
            "radius_a": round(float(r_ua_ra), 5),
            "radius_b": round(float(r_ua_rb), 5),
        },
        {
            "id": "arm_r_lower",
            "part": "all",
            "type": "tapered_capsule",
            "bone_a": "R_LowerArm",
            "bone_b": "R_Hand",
            "p0_rest": b_to_g(rla),
            "p1_rest": b_to_g(rha),
            "radius_a": round(float(r_la_ra), 5),
            "radius_b": round(float(r_la_rb), 5),
        },
        {
            "id": "leg_l_thigh",
            "part": "all",
            "type": "tapered_capsule",
            "bone_a": "L_UpperLeg",
            "bone_b": "L_LowerLeg",
            "p0_rest": b_to_g(lul),
            "p1_rest": b_to_g(lll),
            "radius_a": round(float(l_th_ra), 5),
            "radius_b": round(float(l_th_rb), 5),
        },
        {
            "id": "leg_l_calf",
            "part": "all",
            "type": "tapered_capsule",
            "bone_a": "L_LowerLeg",
            "bone_b": "L_Foot",
            "p0_rest": b_to_g(lll),
            "p1_rest": b_to_g(lft),
            "radius_a": round(float(l_cf_ra), 5),
            "radius_b": round(float(l_cf_rb), 5),
        },
        {
            "id": "leg_r_thigh",
            "part": "all",
            "type": "tapered_capsule",
            "bone_a": "R_UpperLeg",
            "bone_b": "R_LowerLeg",
            "p0_rest": b_to_g(rul),
            "p1_rest": b_to_g(rll),
            "radius_a": round(float(r_th_ra), 5),
            "radius_b": round(float(r_th_rb), 5),
        },
        {
            "id": "leg_r_calf",
            "part": "all",
            "type": "tapered_capsule",
            "bone_a": "R_LowerLeg",
            "bone_b": "R_Foot",
            "p0_rest": b_to_g(rll),
            "p1_rest": b_to_g(rft),
            "radius_a": round(float(r_cf_ra), 5),
            "radius_b": round(float(r_cf_rb), 5),
        },
    ]

    # Automatic rest-clearance guard: gently shrink non-head colliders if any SimMesh rest vertex starts inside (<2mm)
    shrunk_cnt = 0
    for c in colliders:
        if c.get("use_head_rest_clamp"):
            continue
        ct = c["type"]
        if ct == "sphere":
            ctr = Vector(c["center_rest"])
            min_d = min(((p - ctr).length for p in sim_rest_pts_g), default=1.0)
            if min_d - c["radius"] < 0.002:
                new_r = max(0.024, min_d - 0.003)
                if new_r < c["radius"]:
                    c["radius"] = round(new_r, 5)
                    shrunk_cnt += 1
        elif ct == "box":
            ctr = Vector(c["center_rest"])
            hx, hy, hz = c["half_extents"]
            pr = math.radians(float(c.get("pitch_deg", 0.0)))
            cp, sp = math.cos(-pr), math.sin(-pr)
            scale_min = 1.0
            for p in sim_rest_pts_g:
                dp = p - ctr
                # Rotate by inverse X-pitch into OBB local frame
                lx = dp.x
                ly = cp * dp.y - sp * dp.z
                lz = sp * dp.y + cp * dp.z
                if abs(lx) < hx and abs(ly) < hy and abs(lz) < hz:
                    ratios = [abs(lx) / max(1e-4, hx), abs(ly) / max(1e-4, hy), abs(lz) / max(1e-4, hz)]
                    scale_min = min(scale_min, max(0.68, max(ratios) - 0.04))
            if scale_min < 0.999:
                c["half_extents"] = [round(max(0.032, hx * scale_min), 5), round(max(0.035, hy * scale_min), 5), round(max(0.028, hz * scale_min), 5)]
                shrunk_cnt += 1
        elif ct == "tapered_capsule":
            p0 = Vector(c["p0_rest"]); p1 = Vector(c["p1_rest"])
            ra = c["radius_a"]; rb = c["radius_b"]
            ab = p1 - p0; l2 = ab.length_squared
            if l2 < 1e-8:
                continue
            scale_min = 1.0
            for p in sim_rest_pts_g:
                u = max(0.0, min(1.0, (p - p0).dot(ab) / l2))
                rad = ra + (rb - ra) * u
                d = (p - (p0 + ab * u)).length
                if d - rad < 0.002:
                    scale_min = min(scale_min, max(0.65, (d - 0.003) / max(1e-4, rad)))
            if scale_min < 0.999:
                c["radius_a"] = round(max(0.022, ra * scale_min), 5)
                c["radius_b"] = round(max(0.018, rb * scale_min), 5)
                shrunk_cnt += 1

    return colliders, shrunk_cnt


# ---------------------------------------------------------------------------
# Post-export GLB JSON assertion
# ---------------------------------------------------------------------------

def verify_exported_glb(glb_path: Path, expected_bones: int, expected_orig_mats: list[str], has_skirt: bool):
    data = glb_path.read_bytes()
    jlen = struct.unpack_from("<I", data, 12)[0]
    g = json.loads(data[20 : 20 + jlen].decode("utf-8"))
    nodes = g.get("nodes", [])
    meshes = g.get("meshes", [])
    skins = g.get("skins", [])
    mats = {m.get("name", "") for m in g.get("materials", [])}

    assert len(skins) >= 1, f"Missing skins in {glb_path}"
    joint_names = [nodes[j].get("name", "") for j in skins[0]["joints"]]
    ez_bones = [n for n in joint_names if n.startswith("Ez") and n[-5:].replace("_", "").isdigit()]
    assert len(ez_bones) == expected_bones, f"Expected {expected_bones} Ez bones, got {len(ez_bones)} in {glb_path}"

    sim_names = {"SimMesh_" + n[2:].rsplit("_", 2)[0] for n in ez_bones}
    for sn in sim_names:
        found = [m for m in meshes if m.get("name", "").startswith(sn)]
        assert len(found) == 1, f"Missing {sn} in {glb_path}"
        attrs = found[0]["primitives"][0]["attributes"]
        assert "COLOR_0" in attrs, f"{sn} missing COLOR_0 in {glb_path}: {list(attrs.keys())}"
        assert g["accessors"][attrs["COLOR_0"]]["type"] == "VEC4", f"{sn} lost pin alpha in {glb_path}"
        assert "COLOR_1" not in attrs, f"{sn} has duplicate COLOR_1 in {glb_path}: {list(attrs.keys())}"

    missing_mats = [m for m in expected_orig_mats if m not in mats]
    assert not missing_mats, f"Missing original materials in {glb_path}: {missing_mats}"


def rebind_himeko_skin(mesh_objs, body_bone_map, bone_pos):
    """Recover body weights for the MMD motion preview from the neutral A-pose."""
    hips = body_bone_map["Hips"]
    rebound = 0
    for obj in mesh_objs:
        if obj.type != "MESH":
            continue
        for vertex in obj.data.vertices:
            wp = obj.matrix_world @ vertex.co
            side = "L" if wp.x >= 0 else "R"
            names = [f"{side}_{name}" for name in ("UpperLeg", "LowerLeg", "Foot")]
            thigh, knee, ankle = (bone_pos[name] for name in names)
            if wp.z > thigh.z + 0.060 or abs(wp.x) > 0.285:
                # This source also assigns wrist and torso vertices to leg
                # helpers. Restore the sleeve and hand along the arm axis.
                elbow = bone_pos[f"{side}_LowerArm"]
                wrist = bone_pos[f"{side}_Hand"]
                x = abs(wp.x)
                arm = smoothstep(0.113, 0.185, x) * (1 - smoothstep(1.365, 1.42, wp.z))
                if arm > 0:
                    fore = smoothstep(abs(elbow.x)-0.04, abs(elbow.x)+0.04, x)
                    palm = smoothstep(abs(wrist.x)-0.03, abs(wrist.x)+0.03, x)
                    weights = {body_bone_map["Chest"]: 1-arm,
                               body_bone_map[f"{side}_UpperArm"]: arm*(1-fore),
                               body_bone_map[f"{side}_LowerArm"]: arm*(fore-palm),
                               body_bone_map[f"{side}_Hand"]: arm*palm}
                else:
                    spine = smoothstep(bone_pos["Hips"].z+0.01, bone_pos["Spine"].z, wp.z)
                    chest = smoothstep(bone_pos["Spine"].z, bone_pos["Chest"].z, wp.z)
                    head = smoothstep(bone_pos["Neck"].z-0.025, bone_pos["Neck"].z+0.025, wp.z)
                    weights = {hips: 1-spine, body_bone_map["Spine"]: spine-chest,
                               body_bone_map["Chest"]: chest-head, body_bone_map["Head"]: head}
            else:

                # Blend into the pelvis above the crotch. Below it, a vertex must
                # never follow the opposite leg, even when the ankles touch.
                pelvis = smoothstep(thigh.z - 0.085, thigh.z + 0.045, wp.z)
                pelvis = max(pelvis, smoothstep(thigh.z - 0.12, thigh.z, wp.z)
                             * (1 - smoothstep(0.0, 0.046, abs(wp.x))))
                upper = smoothstep(knee.z - 0.065, knee.z + 0.065, wp.z)
                foot = 1 - smoothstep(ankle.z - 0.028, ankle.z + 0.044, wp.z)
                weights = {hips: pelvis}
                for name, weight in zip(names, (upper, 1-upper-foot, foot)):
                    weights[body_bone_map[name]] = weight * (1-pelvis)
            for index in [g.group for g in vertex.groups]:
                obj.vertex_groups[index].remove([vertex.index])
            for actual, weight in weights.items():
                if weight > 1e-6:
                    (obj.vertex_groups.get(actual) or obj.vertex_groups.new(name=actual)).add([vertex.index], weight, "REPLACE")
            rebound += 1
    print(f"  [himeko] Geometric body rebind: {rebound} vertices")
    return rebound


# ---------------------------------------------------------------------------
# Character pipeline
# ---------------------------------------------------------------------------

def process_character(slug: str):
    spec = CHAR_SPECS[slug]
    in_glb = ASSETS_ROOT / "assets" / slug / f"{slug}.glb"
    out_glb = ASSETS_ROOT / "assets" / slug / f"{slug}_ezcloth.glb"
    out_json = ASSETS_ROOT / "assets" / slug / f"{slug}_ezcloth.json"
    if not in_glb.exists():
        raise FileNotFoundError(f"Missing input GLB: {in_glb}")

    # Capture original GLB material names before Blender touches anything
    raw_in = in_glb.read_bytes()
    jlen_in = struct.unpack_from("<I", raw_in, 12)[0]
    g_in = json.loads(raw_in[20 : 20 + jlen_in].decode("utf-8"))
    orig_mat_names = [m.get("name", "") for m in g_in.get("materials", [])]

    print(f"\n=== Processing {slug} ===")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(in_glb))
    bpy.context.view_layer.update()

    # Filter out Blender glTF importer's synthetic bone custom-shape Icosphere (Z=[-1,1])
    # and any unexported helper meshes.
    mesh_objs = [
        o for o in bpy.context.scene.objects
        if o.type == "MESH"
        and o.name != "Icosphere"
        and not o.name.startswith("Icosphere.")
        and o.users_collection
        and not any("glTF_not_exported" in c.name for c in o.users_collection)
    ]
    if not mesh_objs:
        raise RuntimeError(f"No mesh objects in {in_glb}")

    all_zs = [(o.matrix_world @ v.co).z for o in mesh_objs for v in o.data.vertices]
    floor_z = min(all_zs)
    max_z = max(all_zs)
    print(f"  [{slug}] imported meshes={len(mesh_objs)} Z=[{floor_z:.4f}, {max_z:.4f}] h={max_z-floor_z:.4f}")

    head_sub_map: dict[tuple[str, int], float] = {}
    hips_sub_map: dict[tuple[str, int], float] = {}
    pmx_err = 0.0

    if spec["mode"] == "pmx_rig":
        arm_obj, head_sub_map, hips_sub_map, pmx_err, guides, tail_weights, source_weights = align_and_rig_from_pmx(slug, spec, mesh_objs)
    else:
        arms = [o for o in bpy.context.scene.objects if o.type == "ARMATURE"]
        if not arms:
            raise RuntimeError(f"No armature in rigged GLB: {in_glb}")
        arm_obj = arms[0]

    bpy.context.view_layer.update()
    mw_arm = arm_obj.matrix_world
    mw_arm_inv = mw_arm.inverted()
    bb_map = spec["body_bone_map"]

    bone_pos: dict[str, Vector] = {}
    for cn in CANONICAL_BODY_BONES:
        actual = bb_map.get(cn, cn)
        bd = arm_obj.data.bones.get(actual)
        if bd is not None:
            bone_pos[cn] = mw_arm @ bd.head_local
        elif cn not in ("L_Shoulder", "R_Shoulder"):
            raise RuntimeError(f"[{slug}] Missing mapped bone {cn} -> {actual}")

    head_bone_actual = bb_map["Head"]
    hips_bone_actual = bb_map["Hips"]
    head_pos_b = bone_pos["Head"]
    hips_pos_b = bone_pos["Hips"]

    if slug == "himeko":
        rebind_himeko_skin(mesh_objs, bb_map, bone_pos)

    details = []
    if slug in ("ellen_campus", "firefly", "furina", "kiana_hof"):
        from importlib import import_module
        module = import_module("ez_" + ("ellen" if slug == "ellen_campus" else slug))
        details = module.build(mesh_objs, bone_pos, guides, source_weights)
    reserved = {(o.name, i) for item in details for o, i, _ in item["entries"]}
    if len(reserved) != sum(len(item["entries"]) for item in details):
        raise ValueError(f"{slug}: overlapping detail weights")
    # Gather hair vertices
    hair_entries = collect_verts_by_mats(mesh_objs, spec["hair_mats"])
    painted = [(o, i, p, hair_influence(spec, o, i, p, head_pos_b, head_sub_map))
               for o, i, p in hair_entries]
    painted = [entry for entry in painted if entry[3] > (0.02 if spec["hair_dangling_mode"] == "pb_hair" else 0.04)]
    from ezcloth_paths import hair_paths
    h_verts_w, h_chains, h_meta, hair_tree = hair_paths(hair_entries, painted, head_pos_b)
    if slug == "furina":
        # Keep the established long-lock clustering. Remove just the isolated
        # high curl after clustering, since it now has its own PMX chain.
        keep = [ch for ch in h_chains if min(h_verts_w[i].z for i in ch) < head_pos_b.z + .18]
        if len(keep) != len(h_chains)-1:
            raise ValueError("Expected a single Furina crown curl")
        h_verts_w = [h_verts_w[i] for ch in keep for i in ch]
        h_chains = [list(range(i,i+6)) for i in range(0,len(h_verts_w),6)]
        h_meta = [{"label": f"hair_{i:02d}", "indices": ch} for i,ch in enumerate(h_chains)]
    painted = [e for e in painted if (e[0].name,e[1]) not in reserved]
    wing_entries = collect_verts_by_mats(mesh_objs, spec.get("wing_mats", []))
    wing_entries = [e for e in wing_entries if (e[0].name, e[1]) not in reserved]
    wing_chains = []
    if wing_entries:
        seeds, wing_chains = wing_paths(wing_entries)
        wing_points, wing_tree = fit_paths(wing_entries, seeds, wing_chains)

    # Gather skirt vertices (if enabled)
    has_skirt = bool(spec["has_skirt"])
    tail_chains, tail_entries, tail_points = [], [], []
    s_entries = []
    s_verts_w, s_chains = [], []
    if has_skirt:
        s_entries = collect_verts_by_mats(mesh_objs, spec["skirt_mats"])
        extra_pats = spec.get("skirt_mats_below_waist", [])
        if extra_pats:
            waist_cap = hips_pos_b.z + float(spec.get("skirt_z_cap_offset", 0.06))
            s_entries.extend(collect_verts_by_mats(mesh_objs, extra_pats, z_max=waist_cap))
        # Deduplicate
        dedup = {}
        for o, vi, wp in s_entries:
            dedup[(o.name, vi)] = (o, vi, wp)
        s_entries = [e for e in dedup.values() if (e[0].name, e[1]) not in reserved]
        if spec["skirt_dangling_mode"] == "vg_skirt":
            # Hayakawa: keep strictly *Skirt* weighted verts
            filtered = []
            for o, vi, wp in s_entries:
                vgs = {vg.index: vg.name for vg in o.vertex_groups}
                sw = sum(g.weight for g in o.data.vertices[vi].groups if "Skirt" in vgs.get(g.group, ""))
                if sw > 0.05:
                    filtered.append((o, vi, wp))
            s_entries = filtered
        if spec.get("tail_prefixes"):
            tail_entries = [e for e in s_entries if (e[0].name, e[1]) in tail_weights]
            from ezcloth_paths import tail_paths
            tail_points, tail_chains, tail_tree = tail_paths(slug, tail_entries, guides, tail_weights)
        # Include the partially pinned triangles crossing the waist for projection.
        coat_surface = s_entries
        s_entries = filter_skirt_entries(spec, s_entries, hips_sub_map)
        s_entries = [e for e in s_entries if e[2].z <= hips_pos_b.z + spec.get("skirt_root_offset", 0.0)]
        s_verts_w, s_chains, s_meta, skirt_z_top, skirt_z_bot = build_skirt_simmesh(
            slug, s_entries, hips_pos_b,
            cols=int(spec.get("skirt_grid_cols", 16)),
            rows=int(spec.get("skirt_grid_rows", 6)),
        )
        if spec.get("tail_prefixes"):
            fabric = {o.name for o, _, _ in s_entries}
            coat_surface = [e for e in coat_surface if e[0].name in fabric]
            from ezcloth_paths import coat_seeds
            coat_seeds(slug, guides, s_verts_w, s_chains, hips_pos_b.z)
        else:
            coat_surface = s_entries
        s_verts_w, skirt_tree = fit_paths(coat_surface, s_verts_w, s_chains, taper=True)
        # Insert a surface-fitted transition across large, asymmetric hem steps.
        # Do not smooth away either of the authored endpoint lengths.
        if slug in ("kiana_hof", "firefly"):
            refined, chains, labels = [], [], []
            closed = not spec.get("tail_prefixes")
            for ci, chain in enumerate(s_chains):
                other = s_chains[(ci + 1) % len(s_chains)]
                drop = abs(s_verts_w[chain[-1]].z - s_verts_w[other[-1]].z)
                divisions = 1
                if closed or ci + 1 < len(s_chains):
                    divisions = min(4, math.ceil(drop / (0.065 if closed else 0.115))) or 1
                for j in range(divisions):
                    path = [s_verts_w[k] for k in chain]
                    if j:
                        seeds = [s_verts_w[k].lerp(s_verts_w[l], j/divisions) for k,l in zip(chain,other)]
                        path, _ = fit_paths(coat_surface, seeds, [list(range(len(seeds)))], taper=True)
                    ids = list(range(len(refined), len(refined)+len(path)))
                    labels.append({"label": f"skirt_{len(chains):02d}", "indices": ids})
                    refined.extend(path)
                    chains.append(ids)
            s_verts_w, s_chains, s_meta = refined, chains, labels

    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    ebones = arm_obj.data.edit_bones

    def plant(prefix, anchor, points, chains):
        defs = []
        for ci, chain in enumerate(chains):
            parent = ebones[anchor]
            for row, (i, j) in enumerate(zip(chain, chain[1:])):
                name = f"Ez{prefix}_{ci:02d}_{row:02d}"
                bone = ebones.new(name)
                bone.head, bone.tail = mw_arm_inv @ points[i], mw_arm_inv @ points[j]
                bone.parent = parent
                bone.use_connect = row > 0
                bone.use_deform = True
                parent = bone
                defs.append((name, points[i], points[j], ci, row))
        return defs

    tail_defs = plant("Tail", hips_bone_actual, tail_points, tail_chains)
    hair_bone_defs = plant("Hair", head_bone_actual, h_verts_w, h_chains)
    skirt_bone_defs = plant("Skirt", hips_bone_actual, s_verts_w, s_chains)
    wing_defs = plant("Wing", bb_map["Chest"], wing_points, wing_chains) if wing_chains else []
    for item in details:
        label = item["id"].capitalize()
        anchor = bb_map.get(item["anchor"], item["anchor"])
        points, chains = [], []
        for path in item["paths"]:
            chains.append(list(range(len(points), len(points)+len(path))))
            points.extend(path)
        defs = plant(label, anchor, points, chains)
        item.update(label=label, anchor=anchor, points=points, chains=chains, defs=defs)
    bpy.ops.object.mode_set(mode="OBJECT")
    bpy.context.view_layer.update()

    # On coarse garments some cells have no interior render vertex. Include each
    # such cell at its closest corner, within the glTF four-influence budget.
    support = {}
    if has_skirt and len(s_entries) < len(skirt_bone_defs)*2:
        for name, a, b, _, _ in skirt_bone_defs:
            midpoint = (a+b)*0.5
            o, vi, _ = min((e for e in s_entries if len(support.get((e[0].name,e[1]), [])) < 2),
                           key=lambda e: (e[2]-midpoint).length_squared)
            support.setdefault((o.name, vi), []).append(name)

    # Helper to bind a vertex to nearest 3 Ez bones smoothly
    def get_vg(obj, name):
        vg = obj.vertex_groups.get(name)
        return vg if vg is not None else obj.vertex_groups.new(name=name)

    def bind_to_ez_bones(obj, vi: int, wp: Vector, bone_defs, anchor_name: str, w_free: float, clear_vgs: list[str], keep_non_clear_weight: bool = False, max_reach=None):
        # Preserve original non-clear anchor weight if requested (Hayakawa skirt)
        non_clear = 0.0
        if keep_non_clear_weight:
            cset = set(clear_vgs)
            vgs_idx = {vg.index: vg.name for vg in obj.vertex_groups}
            for g in obj.data.vertices[vi].groups:
                gn = vgs_idx.get(g.group, "")
                if gn not in cset:
                    non_clear += g.weight
        if keep_non_clear_weight and non_clear > 0.001:
            w_scale = max(0.0, 1.0 - non_clear)
        else:
            w_scale = w_free

        if clear_vgs:
            for gn in clear_vgs:
                vg = obj.vertex_groups.get(gn)
                if vg is not None:
                    vg.remove([vi])

        if not keep_non_clear_weight:
            # Remove all previous canonical/body weights on this vertex before writing Head/Hips + Ez
            for vg in obj.vertex_groups:
                vg.remove([vi])
            if 1.0 - w_scale > 0.001:
                get_vg(obj, anchor_name).add([vi], 1.0 - w_scale, "REPLACE")
        elif non_clear <= 0.001 and (1.0 - w_scale) > 0.001:
            get_vg(obj, anchor_name).add([vi], 1.0 - w_scale, "REPLACE")

        if w_scale <= 0.001:
            return
        dists = [(dist_point_to_segment(wp, a, b), bn) for bn, a, b, _, _ in bone_defs]
        required = support.get((obj.name, vi), ())
        dists.sort(key=lambda x: (x[1] not in required, x[0]))
        if max_reach is not None:
            dists = [(d, name) for d, name in dists if d <= max_reach]
            if not dists:
                raise ValueError(f"No local ribbon segment for {obj.name}/{vi}")
        top = dists[:3]
        raw_ws = [1.0 / ((d + 0.016) ** 2.3) for d, _ in top]
        s_raw = sum(raw_ws) or 1.0
        for (_, bn), rw in zip(top, raw_ws):
            bw = (rw / s_raw) * w_scale
            if bw > 0.001:
                get_vg(obj, bn).add([vi], bw, "REPLACE")

    # Re-skin Hair vertices
    hair_reskinned = len(painted)
    for obj, vi, wp, weight in painted:
        bind_to_ez_bones(obj, vi, wp, hair_bone_defs, head_bone_actual, weight, [])

    # Re-skin Skirt vertices
    skirt_reskinned = 0
    if has_skirt:
        skirt_mode = spec["skirt_dangling_mode"]
        for obj, vi, wp in s_entries:
            if skirt_mode == "vg_skirt":
                vgs_idx = {vg.index: vg.name for vg in obj.vertex_groups}
                sk_names = [vg.name for vg in obj.vertex_groups if "Skirt" in vg.name and not vg.name.startswith("EzSkirt_")]
                sw = sum(g.weight for g in obj.data.vertices[vi].groups if "Skirt" in vgs_idx.get(g.group, ""))
                if sw <= 0.05:
                    continue
                bind_to_ez_bones(obj, vi, wp, skirt_bone_defs, hips_bone_actual, min(1.0, sw), sk_names, keep_non_clear_weight=True)
                skirt_reskinned += 1
            else:
                sub_w = hips_sub_map.get((obj.name, vi), 0.0)
                t_drop = (skirt_z_top - wp.z) / max(0.05, skirt_z_top - skirt_z_bot)
                ramp_w = smoothstep(0.02, 0.28, t_drop)
                w_free = sub_w * ramp_w if spec.get("pmx_skirt_bone_prefixes") else max(sub_w * 0.95, ramp_w)
                if w_free <= 0.04:
                    continue
                bind_to_ez_bones(obj, vi, wp, skirt_bone_defs, hips_bone_actual, min(1.0, w_free), [], keep_non_clear_weight=False)
                skirt_reskinned += 1

    for obj, vi, wp in tail_entries:
        weights = tail_weights[obj.name, vi]
        source = max(weights, key=lambda pair: pair[1])[0]
        # Never mix crossing ribbons, even where their surfaces touch.
        ci = int(source[2])-2 if slug == "furina" else int(source.split("_")[-1])
        local_defs = [d for d in tail_defs if max(0, d[3]-1) == ci] if slug == "furina" else tail_defs
        bind_to_ez_bones(obj, vi, wp, local_defs, hips_bone_actual, min(1.0, sum(w for _, w in weights)), [],
                         max_reach=0.149 if slug == "furina" else None)

    wing_reskinned = 0
    for obj, vi, wp in wing_entries:
        side = int(wp.x >= 0)
        chain = wing_chains[side]
        drop = wing_points[chain[0]].z - wp.z
        bind_to_ez_bones(obj, vi, wp, [b for b in wing_defs if b[3] == side],
                         bb_map["Chest"], smoothstep(0, 0.085, drop), [])
        wing_reskinned += 1

    # Restrict interpolation to neighboring segments of a single strip.
    for item in details:
        groups = [[b for b in item["defs"] if b[3] == ci] for ci in range(len(item["chains"]))]
        for idx, (obj, vi, wp) in enumerate(item["entries"]):
            if "chain_ids" in item:
                group = groups[item["chain_ids"][idx]]
            else:
                group = min(groups, key=lambda g: min(dist_point_to_segment(wp, b[1], b[2]) for b in g))
            nearest = min(group, key=lambda b: dist_point_to_segment(wp, b[1], b[2]))
            _, a, b, ci, row = nearest
            along = (wp-a).dot(b-a) / max((b-a).length_squared, 1e-10)
            blend = smoothstep(0, 0.8, row + along)
            bind_to_ez_bones(obj, vi, wp, [d for d in group if abs(d[4]-row) <= 1],
                             item["anchor"], blend, [])

    parts_meta = {}
    sim_rest_pts_g = []
    def make_part(label, anchor, points, chains, tree, width, bound, labels):
        topology = {}
        if label == "Tail" and slug == "furina":
            # HB2 has two connected columns. HB3 and HB4 keep separate edges.
            verts, faces, pins, errors, grid = garment_grid(points, chains[:2], tree, False)
            for chain in chains[2:]:
                offset = len(verts)
                v, f, pin, err = ribbons(points, [chain], tree, width)
                verts.extend(v)
                faces.extend(tuple(offset+i for i in face) for face in f)
                pins.extend(pin)
                errors.extend(err)
                grid.append([[offset+2*i, offset+2*i+1] for i in range(len(chain))])
            topology = {"gridRows": grid, "panelStarts": [0, 2, 3],
                        "gridVertices": [b_to_g(v) for v in verts]}
        elif label == "Skirt" or (label == "Tail" and slug == "kiana_hof"):
            closed = label == "Skirt" and not spec.get("tail_prefixes")
            verts, faces, pins, errors, grid = garment_grid(points, chains, tree, closed)
            topology = {"closedLoop": closed, "gridRows": grid,
                        "gridVertices": [b_to_g(v) for v in verts]}
        else:
            verts, faces, pins, errors = ribbons(points, chains, tree, width)
        if label == "Skirt" and slug == "ellen_campus":
            # Flare the outer rails across the waistband. Keep the planted
            # centerlines on the render surface and preserve the skin bind offset.
            for column in grid:
                for row, padding in enumerate((.016, .006)):
                    rail = verts[column[row][0]]
                    side = max(-1., min(1., (rail.x - hips_pos_b.x) / .132))
                    rail.x += padding * side
            topology["gridVertices"] = [b_to_g(v) for v in verts]
            topology["skinClearanceM"] = .018
        name = "SimMesh_" + label
        _, bad = make_simmesh_object(name, [mw_arm_inv @ v for v in verts], faces, pins, arm_obj, anchor)
        if bad or not bound:
            raise ValueError(f"{slug}/{label}: {bad} degenerate faces, {bound} bound vertices")
        sim_rest_pts_g.extend(b_to_g_vec(p) for p in points)
        parts_meta[label.lower()] = {
            "simMeshNode": name, "anchorBone": anchor, "bonePrefix": "Ez"+label+"_",
            "cols": len(chains), "rows": len(chains[0]), "verts": len(verts),
            "tris": 2*len(faces), "quads": len(faces), "chains": len(chains),
            "bonesPerChain": len(chains[0])-1, "boneCount": len(faces),
            "reskinnedVerts": bound, "meta": labels, "closedLoop": False, **topology,
            "centerlines": [[b_to_g(points[i]) for i in ch] for ch in chains],
            "maxSurfaceErrorMm": max(errors), "meanSurfaceErrorMm": round(sum(errors)/len(errors),2),
        }

    make_part("Hair", head_bone_actual, h_verts_w, h_chains, hair_tree, 0.024, hair_reskinned, h_meta)
    if has_skirt:
        make_part("Skirt", hips_bone_actual, s_verts_w, s_chains, skirt_tree, 0.045, skirt_reskinned, s_meta)
    if tail_chains:
        make_part("Tail", hips_bone_actual, tail_points, tail_chains, tail_tree, 0.035, len(tail_entries), [])
    if wing_chains:
        make_part("Wing", bb_map["Chest"], wing_points, wing_chains, wing_tree, 0.042, wing_reskinned, [])

    # Body fitting must not shrink a limb to clear a tiny cuff/backstop.
    body_fit_points = sim_rest_pts_g.copy()
    from ezcloth_paths import surface
    for item in details:
        tree = item.get("surface") or surface(item["entries"])[0]
        make_part(item["label"], item["anchor"], item["points"], item["chains"], tree,
                  item["width"], len(item["entries"]), [])
        data = parts_meta[item["id"]]
        if item.get("normal") is not None:
            data["outwardNormal"] = b_to_g_dir(item["normal"])
        if item["id"] == "frontcloth":
            # The sash curves from the chest around the hip to the back.
            data["normalOrigin"] = b_to_g(bone_pos["Hips"])
        data["detail"] = True
        print(f"  DETAIL {slug} {item['id']} bones={data['boneCount']} verts={data['reskinnedVerts']} max_mm={data['maxSurfaceErrorMm']}")

    if "skirt_back_clearance_m" in spec:
        parts_meta["skirt"]["backClearanceM"] = spec["skirt_back_clearance_m"]

    colliders, shrunk_cnt = build_eve_colliders(slug, spec, mesh_objs, arm_obj, bone_pos, floor_z, body_fit_points)
    fit_contact_surfaces(slug, colliders)
    fit_root_rails(slug, parts_meta)
    apply_wind_profile(slug, parts_meta, colliders)

    # Export {slug}_ezcloth.glb (only real character meshes + SimMesh_* + Armature, never Icosphere bone shapes)
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    for o in mesh_objs:
        o.select_set(True)
    for nm in (part["simMeshNode"] for part in parts_meta.values()):
        so = bpy.data.objects.get(nm)
        if so is not None:
            so.select_set(True)
    bpy.ops.export_scene.gltf(
        filepath=str(out_glb),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_texcoords=True,
        export_normals=True,
        export_attributes=True,
        export_materials="EXPORT",
        export_skins=True,
        export_all_influences=False,
        export_def_bones=False,
    )

    total_bones = sum(part["boneCount"] for part in parts_meta.values())
    verify_exported_glb(out_glb, total_bones, orig_mat_names, has_skirt)

    meta = {
        "version": 4,
        "slug": slug,
        "sourceGlb": f"{slug}.glb",
        "outputGlb": f"{slug}_ezcloth.glb",
        "rigMode": spec["mode"],
        "pmxAlignErrMm": round(pmx_err * 1000.0, 3),
        "bodyBoneMap": bb_map,
        "parts": parts_meta,
        "totalPlantedBones": total_bones,
        "referenceBonesGodot": {cn: b_to_g(bone_pos[cn]) for cn in CANONICAL_BODY_BONES if cn in bone_pos},
        "colliders": colliders,
        "colliderCounts": {
            "total": len(colliders),
            "spheres": sum(1 for c in colliders if c["type"] == "sphere"),
            "boxes": sum(1 for c in colliders if c["type"] == "box"),
            "tapered": sum(1 for c in colliders if c["type"] == "tapered_capsule"),
        },
        "collidersAdjustedForRestClearance": shrunk_cnt,
        "groundPlane": {"enabled": True, "y": round(float(floor_z), 5)},
    }
    out_json.write_text(json.dumps(meta, indent=2, ensure_ascii=False), encoding="utf-8")

    print(
        f"  [{slug}] DONE bytes={out_glb.stat().st_size} "
        f"hair={len(hair_bone_defs)}b/{hair_reskinned}v "
        f"skirt={len(skirt_bone_defs)}b/{skirt_reskinned}v "
        f"total={total_bones}b cols={len(colliders)} (shrunk={shrunk_cnt}) ground_y={floor_z:.4f}"
    )


def main():
    argv = sys.argv
    CHAR_SPECS.update(EXTRA_SPECS)
    slugs = list(CHAR_SPECS)
    if "--" in argv:
        extra = argv[argv.index("--") + 1 :]
        for i, tok in enumerate(extra):
            if tok == "--slugs" and i + 1 < len(extra):
                slugs = [s.strip() for s in extra[i + 1].split(",") if s.strip()]
    for slug in slugs:
        process_character(slug)
    print("\nALL_EZCLOTH_DONE:", slugs)


if __name__ == "__main__":
    main()
