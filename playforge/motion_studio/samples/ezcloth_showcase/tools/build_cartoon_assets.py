"""Build MotionStudio EzClothSolver + Toon render assets for 3 cartoon characters:
  - toon_hayakawa (CiciToon Hayakawa GLB + external Color/ShadowColor PNGs)
  - toon_ellen    (Official miHoYo Ellen Campus PMX)
  - toon_firefly  (Official miHoYo Firefly PMX)

Writes samples/ezcloth_showcase/local/toon_{hayakawa,ellen,firefly}.json and .render.json.
Does NOT modify source archives under D:\\Github\\output\\{cicitoon-blender,mihoyo-official-toon}.
"""
from __future__ import annotations

import base64
import io
import json
import math
import re
import struct
import sys
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np
from PIL import Image

TOOLS_DIR = Path(__file__).resolve().parent
LOCAL_DIR = TOOLS_DIR.parent / "local"
sys.path.insert(0, str(TOOLS_DIR))
import build_ten_hkt_assets as hkt  # noqa: E402

FCS_DIR = Path(r"D:\Github\output\MotionStudio\ten-havok-20261220\FemaleCharacterStudio")
HAYAKAWA_GLB = Path(r"D:\Github\output\cicitoon-blender\export\hayakawa.glb")
HAYAKAWA_TEX_DIR = Path(r"D:\Github\output\cicitoon-blender\export\textures")
PMX_MAP_PATH = Path(r"D:\Github\output\mihoyo-official-toon\pmx_map.json")

TARGET_HEIGHT_M = 1.60
MAX_TEX_DIM = 512

ODA_BONE_NAMES = [
    "Root", "LowerTorso", "UpperTorso01", "UpperTorso02", "Head",
    "LeftUpperArm", "LeftLowerArm", "LeftHand",
    "RightUpperArm", "RightLowerArm", "RightHand",
    "LeftUpperLeg", "LeftLowerLeg", "LeftFoot",
    "RightUpperLeg", "RightLowerLeg", "RightFoot",
]

HAYAKAWA_SKIP_RE = re.compile(
    r"(outline|^mi_mask$|hairshadow|eyeshadow|morth1|morth2|depthtest|vectermask|shadowoverlay|eyeglass|eff_)",
    re.IGNORECASE,
)

HAYAKAWA_TEX_FALLBACK = {
    "mi_kawa_face": ("T_Head_Tex_Color", "T_Head_Tex_ShadowColor"),
    "mi_kawa_brow": ("T_Head_Tex_Color", "T_Head_Tex_ShadowColor"),
    "mi_kawa_eyebrow": ("T_Head_Tex_Color", "T_Head_Tex_ShadowColor"),
    "mi_kawa_morth": ("T_Head_Tex_Color", "T_Head_Tex_ShadowColor"),
    "mi_kawa_body": ("T_Body_Tex_Color", "T_Body_Tex_ShadowColor"),
    "mi_kawa_cloth": ("T_Cloth_Tex_Color", "T_Cloth_Tex_ShadowColor"),
    "mi_kawa_hair": ("T_Cloth_Add_01_Tex_Color", "T_Cloth_Add_01_Tex_ShadowColor"),
}


# ---------------------------------------------------------------------------
# Image & encoding helpers
# ---------------------------------------------------------------------------

def encode_png_b64(path: Path, cache: dict[tuple[str, bool], tuple[str, str]], force_rgb: bool = False) -> tuple[str, str]:
    """Resize PNG <= MAX_TEX_DIM and return (b64, alpha_mode)."""
    key = (str(path).lower(), force_rgb)
    if key in cache:
        return cache[key]
    img = Image.open(path)
    has_alpha = False
    if not force_rgb and img.mode in ("RGBA", "LA", "PA"):
        rgba = img.convert("RGBA")
        a = np.asarray(rgba.getchannel("A"))
        if int(a.min()) < 240:
            has_alpha = True
        img = rgba if has_alpha else rgba.convert("RGB")
    elif not force_rgb and img.mode == "P":
        rgba = img.convert("RGBA")
        a = np.asarray(rgba.getchannel("A"))
        if int(a.min()) < 240:
            has_alpha = True
        img = rgba if has_alpha else rgba.convert("RGB")
    else:
        img = img.convert("RGB")
    w, h = img.size
    if max(w, h) > MAX_TEX_DIM:
        scale = MAX_TEX_DIM / float(max(w, h))
        img = img.resize((max(1, int(round(w * scale))), max(1, int(round(h * scale)))), Image.Resampling.LANCZOS)
    buf = io.BytesIO()
    img.save(buf, format="PNG", optimize=True)
    b64 = base64.b64encode(buf.getvalue()).decode("ascii")
    alpha_mode = "scissor" if has_alpha else "opaque"
    cache[key] = (b64, alpha_mode)
    return b64, alpha_mode


def solid_png_b64(rgb: tuple[float, float, float]) -> str:
    r = int(max(0, min(255, round(rgb[0] * 255))))
    g = int(max(0, min(255, round(rgb[1] * 255))))
    b = int(max(0, min(255, round(rgb[2] * 255))))
    img = Image.new("RGB", (4, 4), (r, g, b))
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return base64.b64encode(buf.getvalue()).decode("ascii")


def resolve_texture_path(base_dir: Path, raw_rel: str) -> Path | None:
    if not raw_rel or not raw_rel.strip():
        return None
    norm = raw_rel.strip().replace("\\", "/")
    cand = base_dir / norm
    if cand.is_file():
        return cand
    norm_low = norm.lower()
    for p in base_dir.rglob("*"):
        if p.is_file() and p.relative_to(base_dir).as_posix().lower() == norm_low:
            return p
    fname_low = Path(norm).name.lower()
    for p in base_dir.rglob("*"):
        if p.is_file() and p.name.lower() == fname_low:
            return p
    return None


# ---------------------------------------------------------------------------
# Math / Rig / Collider / Proxy SimMesh helpers
# ---------------------------------------------------------------------------

def _mat4_mul(a: np.ndarray, b: np.ndarray) -> np.ndarray:
    return a @ b


def _trs_to_mat4(node: dict) -> np.ndarray:
    if "matrix" in node:
        return np.array(node["matrix"], dtype=np.float64).reshape(4, 4).T
    t = np.array(node.get("translation", [0.0, 0.0, 0.0]), dtype=np.float64)
    q = np.array(node.get("rotation", [0.0, 0.0, 0.0, 1.0]), dtype=np.float64)
    s = np.array(node.get("scale", [1.0, 1.0, 1.0]), dtype=np.float64)
    x, y, z, w = q
    n = math.sqrt(x * x + y * y + z * z + w * w) or 1.0
    x, y, z, w = x / n, y / n, z / n, w / n
    R = np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ], dtype=np.float64)
    M = np.eye(4, dtype=np.float64)
    M[:3, :3] = R * s[None, :]
    M[:3, 3] = t
    return M


def _make_capsule_limit(bone_name: str, p0: tuple[float, float, float], p1: tuple[float, float, float], r0: float, r1: float, bone_world: tuple[float, float, float]) -> dict:
    s = (p0[0] - bone_world[0], p0[1] - bone_world[1], p0[2] - bone_world[2])
    e = (p1[0] - bone_world[0], p1[1] - bone_world[1], p1[2] - bone_world[2])
    return hkt._col_to_ue_limit({
        "boneName": bone_name,
        "shapeType": "Capsule" if abs(r0 - r1) < 1e-4 else "TaperedCapsule",
        "startLocal": s,
        "endLocal": e,
        "radius0": r0,
        "radius1": r1,
    })


def _make_sphere_limit(bone_name: str, center: tuple[float, float, float], radius: float, bone_world: tuple[float, float, float]) -> dict:
    c = (center[0] - bone_world[0], center[1] - bone_world[1], center[2] - bone_world[2])
    return hkt._col_to_ue_limit({
        "boneName": bone_name,
        "shapeType": "Sphere",
        "startLocal": c,
        "endLocal": c,
        "radius0": radius,
        "radius1": radius,
    })


def measure_body_leg_metrics(
    body_items: list[tuple[np.ndarray, np.ndarray, np.ndarray]],
    rest_pts: list[tuple[float, float, float]],
) -> dict[str, float]:
    """Measure body mesh 95th-percentile radii around thighs (upper/lower halves) and knees."""
    hi_vals: list[np.ndarray] = []
    lo_vals: list[np.ndarray] = []
    knee_vals: list[np.ndarray] = []
    leg_specs = [
        (11, 12, 13),  # LeftUpperLeg -> LeftLowerLeg -> LeftFoot
        (14, 15, 16),  # RightUpperLeg -> RightLowerLeg -> RightFoot
    ]
    for bv, bj, bw in body_items:
        if len(bv) == 0:
            continue
        for up_i, lo_i, ft_i in leg_specs:
            p0 = np.asarray(rest_pts[up_i], dtype=np.float64)
            p1 = np.asarray(rest_pts[lo_i], dtype=np.float64)
            p2 = np.asarray(rest_pts[ft_i], dtype=np.float64)
            w_up = np.sum((bj == up_i) * bw, axis=1)
            w_lo = np.sum((bj == lo_i) * bw, axis=1)
            # Thigh measurements
            axis_t = p1 - p0
            lt = float(np.linalg.norm(axis_t))
            if lt > 1e-4:
                ut = axis_t / lt
                m_t = w_up > 0.45
                if np.any(m_t):
                    pts_t = bv[m_t]
                    rel_t = pts_t - p0
                    frac_t = (rel_t @ ut) / lt
                    proj_t = p0 + (np.clip(frac_t, 0.0, 1.0) * lt)[:, None] * ut[None, :]
                    rad_t = np.linalg.norm(pts_t - proj_t, axis=1)
                    m_hi = (frac_t >= 0.12) & (frac_t <= 0.45)
                    m_lo = (frac_t >= 0.55) & (frac_t <= 0.95)
                    if np.any(m_hi):
                        hi_vals.append(rad_t[m_hi])
                    if np.any(m_lo):
                        lo_vals.append(rad_t[m_lo])
            # Knee / upper-calf measurements
            axis_c = p2 - p1
            lc = float(np.linalg.norm(axis_c))
            if lc > 1e-4:
                uc = axis_c / lc
                m_c = w_lo > 0.45
                if np.any(m_c):
                    pts_c = bv[m_c]
                    rel_c = pts_c - p1
                    frac_c = (rel_c @ uc) / lc
                    m_kn = (frac_c >= 0.0) & (frac_c <= 0.35)
                    if np.any(m_kn):
                        proj_c = p1 + (frac_c[m_kn] * lc)[:, None] * uc[None, :]
                        rad_c = np.linalg.norm(pts_c[m_kn] - proj_c, axis=1)
                        knee_vals.append(rad_c)
    hi_max = float(np.percentile(np.concatenate(hi_vals), 95)) if hi_vals else 0.0
    lo_max = float(np.percentile(np.concatenate(lo_vals), 95)) if lo_vals else 0.0
    knee_max = float(np.percentile(np.concatenate(knee_vals), 95)) if knee_vals else 0.0
    return {
        "thigh_hi_max": hi_max if hi_max > 0.0 else 0.080,
        "thigh_lo_max": lo_max if lo_max > 0.0 else 0.068,
        "knee_max": knee_max if knee_max > 0.0 else 0.058,
    }


def build_oda_colliders(
    rest_pts: list[tuple[float, float, float]],
    kind: str,
    body_leg_metrics: dict[str, float] | None = None,
) -> list[dict]:
    """Generate clean anatomical colliders directly in each character's ODA bone frame."""
    lt = rest_pts[1]
    u1 = rest_pts[2]
    u2 = rest_pts[3]
    hd = rest_pts[4]
    lua, lla = rest_pts[5], rest_pts[6]
    rua, rla = rest_pts[8], rest_pts[9]
    lul, lll, lft = rest_pts[11], rest_pts[12], rest_pts[13]
    rul, rll, rft = rest_pts[14], rest_pts[15], rest_pts[16]

    if kind == "hair":
        head_center = (hd[0], hd[1] + 0.085, hd[2] - 0.005)
        neck_top = (hd[0], hd[1] + 0.015, hd[2] - 0.01)
        neck_bot = (u2[0], u2[1] + 0.03, u2[2] - 0.01)
        torso_top = (u2[0], u2[1] + 0.02, u2[2] - 0.01)
        torso_bot = (u1[0], u1[1] - 0.01, u1[2] - 0.01)
        return [
            _make_sphere_limit("Head", head_center, 0.105, hd),
            _make_capsule_limit("UpperTorso02", neck_bot, neck_top, 0.055, 0.055, u2),
            _make_capsule_limit("UpperTorso02", torso_bot, torso_top, 0.095, 0.110, u2),
            _make_capsule_limit("LeftUpperArm", lua, lla, 0.048, 0.040, lua),
            _make_capsule_limit("RightUpperArm", rua, rla, 0.048, 0.040, rua),
        ]
    # Skirt colliders: pelvis + auto-fitted thighs + lower-leg knee/calf capsules
    m = body_leg_metrics or {}
    hi_max = float(m.get("thigh_hi_max", 0.080))
    lo_max = float(m.get("thigh_lo_max", 0.068))
    knee_r = float(m.get("knee_max", 0.058))
    r0 = max(0.072, min(0.085, hi_max + 0.003))
    r1 = max(0.060, min(0.074, lo_max + 0.007))
    k0 = min(r1 * 0.92, max(0.052, knee_r + 0.005))
    k1 = 0.045
    pelvis_lo = (lt[0], lt[1] - 0.06, lt[2])
    pelvis_hi = (u1[0], u1[1] + 0.03, u1[2])
    lul_s = (lul[0], lul[1] - 0.015, lul[2] + 0.004)
    rul_s = (rul[0], rul[1] - 0.015, rul[2] + 0.004)
    return [
        _make_capsule_limit("LowerTorso", pelvis_lo, pelvis_hi, 0.118, 0.100, lt),
        _make_capsule_limit("LeftUpperLeg", lul_s, lll, r0, r1, lul),
        _make_capsule_limit("RightUpperLeg", rul_s, rll, r0, r1, rul),
        _make_capsule_limit("LeftLowerLeg", lll, lft, k0, k1, lll),
        _make_capsule_limit("RightLowerLeg", rll, rft, k0, k1, rll),
    ]


def default_cloth_settings(
    kind: str,
    rest_pts: list[tuple[float, float, float]],
    body_leg_metrics: dict[str, float] | None = None,
) -> dict:
    is_hair = kind == "hair"
    return {
        "allowedStretch": 0.03 if is_hair else 0.16,
        "bendStiffness": 0.22 if is_hair else 0.14,
        "damping": 0.055 if is_hair else 0.045,
        "doubleSided": True,
        "enableBend": True,
        "enableStretch": True,
        "enableStandard": True,
        "fixedVertexAlpha": 10,
        "gravity": {"x": 0.0, "y": 0.0, "z": -981.0},
        "limits": build_oda_colliders(rest_pts, kind, body_leg_metrics),
        "particleFriction": 0.35 if is_hair else 0.25,
        "particleMass": 0.03,
        "particleRadius": 0.8 if is_hair else 1.2,
        "resetAfterTeleport": True,
        "simpleExternalForce": {"x": 0.0, "y": 0.0, "z": 0.0},
        "standardStiffness": 0.94 if is_hair else 0.90,
        "stiffness": 0.02 if is_hair else 0.0,
        "stretchStiffness": 0.92 if is_hair else 0.88,
        "subSteps": 2 if is_hair else 3,
        "targetFramerate": 60,
        "teleportVelocity": 1500.0,
        "useFixedTimeStep": True,
        "wind": {"x": 0.0, "y": 0.0, "z": 0.0},
        "windScale": 1.0,
        "worldDampingLocation": 0.05,
        "worldDampingRotation": 0.05,
    }


def _build_voxel_proxy(
    pts: np.ndarray,
    tris: np.ndarray,
    joints: np.ndarray,
    weights: np.ndarray,
    alpha: list[float],
    travel: list[float],
    target_min: int = 160,
    target_max: int = 440,
) -> tuple[list[tuple[float, float, float]], list[int], list[int], list[float], list[float], list[float], dict[int, set[int]]]:
    """Cluster a high-poly cloth display mesh into a clean manifold SimMesh proxy."""
    # Compute vertex normals for optional sheet separation only if needed
    p0 = pts[tris[:, 0]]
    p1 = pts[tris[:, 1]]
    p2 = pts[tris[:, 2]]
    fn = np.cross(p1 - p0, p2 - p0)
    bmin = pts.min(axis=0)
    bmax = pts.max(axis=0)
    span = float(np.linalg.norm(bmax - bmin))

    def try_cell(cell: float):
        keys = np.floor((pts - bmin) / cell).astype(np.int64)
        uniq, inv = np.unique(keys, axis=0, return_inverse=True)
        n_c = len(uniq)
        c_pts = np.zeros((n_c, 3), dtype=np.float64)
        cnt = np.zeros(n_c, dtype=np.float64)
        np.add.at(c_pts, inv, pts)
        np.add.at(cnt, inv, 1.0)
        c_pts /= np.maximum(cnt[:, None], 1.0)

        # Average alpha / travel (pin cluster if any member is pinned)
        c_pin = np.zeros(n_c, dtype=bool)
        c_al_sum = np.zeros(n_c, dtype=np.float64)
        c_tr_sum = np.zeros(n_c, dtype=np.float64)
        al_np = np.asarray(alpha, dtype=np.float64)
        tr_np = np.asarray(travel, dtype=np.float64)
        np.logical_or.at(c_pin, inv, al_np <= 0.04)
        np.add.at(c_al_sum, inv, al_np)
        np.add.at(c_tr_sum, inv, tr_np)
        c_al = np.where(c_pin, 0.0, c_al_sum / np.maximum(cnt, 1.0))
        c_tr = np.where(c_pin, 0.0, c_tr_sum / np.maximum(cnt, 1.0))

        # Accumulate bone weights per cluster
        c_bw = [defaultdict(float) for _ in range(n_c)]
        for vi in range(len(pts)):
            ci = int(inv[vi])
            for k in range(4):
                w = float(weights[vi, k])
                if w > 1e-4:
                    c_bw[ci][int(joints[vi, k])] += w

        # Map triangles, filter degenerate & build manifold proxy via _weld_manifold
        ctris = inv[tris]
        good = (ctris[:, 0] != ctris[:, 1]) & (ctris[:, 1] != ctris[:, 2]) & (ctris[:, 0] != ctris[:, 2])
        ctris = ctris[good]
        # Deduplicate unordered triangles
        raw_ix = ctris.reshape(-1).tolist()
        pt_list = [(float(p[0]), float(p[1]), float(p[2])) for p in c_pts]
        if not raw_ix:
            return None
        try:
            s_tris, s_used, _s_map, s_adj, s_groups = hkt._weld_manifold(pt_list, raw_ix, check_hinge=True)
        except RuntimeError:
            return None
        sv_w = [pt_list[g[0]] for g in s_groups]
        s_alpha = [0.0 if any(c_al[ci] <= 0.04 for ci in g) else float(max(c_al[ci] for ci in g)) for g in s_groups]
        s_travel = [0.0 if s_alpha[i] <= 0.04 else float(max(c_tr[ci] for ci in s_groups[i])) for i in range(len(s_groups))]
        hkt._pin_floating_islands(s_alpha, s_travel, s_adj, sv_w, pin_band_m=0.025)
        s_mov = sum(1 for a, t in zip(s_alpha, s_travel) if a > 0.04 and t > 0.0)
        s_pin = len(sv_w) - s_mov
        # Ensure bone weights normalized
        s_joints: list[int] = []
        s_weights: list[float] = []
        for g in s_groups:
            merged: dict[int, float] = defaultdict(float)
            for ci in g:
                for bi, bw in c_bw[ci].items():
                    merged[bi] += bw
            top = sorted(merged.items(), key=lambda kv: -kv[1])[:4]
            jj, ww = hkt._norm_weights([b for b, _ in top], [w for _, w in top])
            s_joints.extend(jj)
            s_weights.extend(ww)
        return (sv_w, s_tris, s_joints, s_weights, s_alpha, s_travel, s_adj, s_mov, s_pin)

    # Search voxel cell size in [0.015, 0.14] to hit target_min..target_max verts
    best = None
    best_score = float("inf")
    cells = [max(0.012, span * f) for f in (0.022, 0.028, 0.035, 0.044, 0.055, 0.068, 0.082, 0.10, 0.12, 0.145, 0.175)]
    for cell in cells:
        res = try_cell(cell)
        if res is None:
            continue
        nv = len(res[0])
        ntri = len(res[1]) // 3
        mov, pin = res[7], res[8]
        if mov <= 0 or pin <= 0 or ntri < 40:
            continue
        if target_min <= nv <= target_max:
            return res[:7]
        # Prefer closest to [target_min, target_max] with strong preference for >=120 verts
        dist = (target_min - nv) * 1.5 if nv < target_min else (nv - target_max)
        if dist < best_score:
            best_score = dist
            best = res[:7]
    if best is None:
        raise RuntimeError(f"Failed to build valid voxel SimMesh proxy (span={span:.3f}, raw_v={len(pts)}, raw_t={len(tris)})")
    return best


def _bind_display_to_proxy(w_pts: list[tuple[float, float, float]], w_travel: list[float], sv_w: list[tuple[float, float, float]], s_tris: list[int]) -> tuple[list[int], list[float], float]:
    """Attach welded display vertices to nearest SimMesh proxy triangle (vectorized pre-filter + exact bary)."""
    sv_np = np.asarray(sv_w, dtype=np.float64)
    st_np = np.asarray(s_tris, dtype=np.int32).reshape(-1, 3)
    tri_cent = (sv_np[st_np[:, 0]] + sv_np[st_np[:, 1]] + sv_np[st_np[:, 2]]) / 3.0
    s_tri_pts = [
        (sv_w[int(t[0])], sv_w[int(t[1])], sv_w[int(t[2])], int(t[0]), int(t[1]), int(t[2]))
        for t in st_np
    ]

    att_ids: list[int] = []
    att_inf: list[float] = []
    max_d = 0.0
    k_cand = min(16, len(s_tri_pts))
    for wi, r_trav in enumerate(w_travel):
        if r_trav <= 0.0:
            att_ids.extend([0, 0, 0])
            att_inf.extend([1.0, 0.0, 0.0])
            continue
        q = w_pts[wi]
        q_np = np.array(q, dtype=np.float64)
        d2_c = np.sum((tri_cent - q_np[None, :]) ** 2, axis=1)
        if len(d2_c) > k_cand:
            cand_idx = np.argpartition(d2_c, k_cand)[:k_cand]
        else:
            cand_idx = np.arange(len(d2_c))
        best_d2 = float("inf")
        best_t = (0, 0, 0)
        best_w = (1.0, 0.0, 0.0)
        for ti in cand_idx:
            a, b, c, ia, ib, ic = s_tri_pts[int(ti)]
            d2, u, v, w = hkt._closest_point_bary(q, a, b, c)
            if d2 < best_d2:
                best_d2 = d2
                best_t = (ia, ib, ic)
                best_w = (u, v, w)
        max_d = max(max_d, math.sqrt(best_d2))
        sw = best_w[0] + best_w[1] + best_w[2]
        bw = [max(0.0, x) / sw for x in best_w]
        inf = [round(x, 7) for x in bw]
        chk = sum(inf)
        if abs(chk - 1.0) > 1e-6:
            inf[0] = round(inf[0] + (1.0 - chk), 7)
        att_ids.extend(best_t)
        att_inf.extend(inf)
    return att_ids, att_inf, max_d


def _ang_diff(a: float, b: float) -> float:
    return abs((a - b + math.pi) % (2.0 * math.pi) - math.pi)


def build_part_bone_rig(
    part_prefix: str,
    kind: str,
    sv_w: list[tuple[float, float, float]],
    s_alpha: list[float],
    s_tris: list[int],
    raw_pts: np.ndarray,
    oda_j: np.ndarray,
    oda_w: np.ndarray,
    raw_alpha: list[float],
    rest_pts: list[tuple[float, float, float]],
    bone_base_idx: int,
) -> tuple[dict, list[int], list[float]]:
    """Plant hierarchical radial cloth bone chains on proxy SimMesh and reskin raw display vertices."""
    is_hair = kind == "hair"
    anchor_bone = 4 if is_hair else 1
    anchor = np.asarray(rest_pts[anchor_bone], dtype=np.float64)
    sv_np = np.asarray(sv_w, dtype=np.float64)
    sa_np = np.asarray(s_alpha, dtype=np.float64)
    mov_mask = sa_np > 0.04
    mov_idx = np.nonzero(mov_mask)[0]
    assert len(mov_idx) >= 4, f"{part_prefix}: insufficient movable proxy verts ({len(mov_idx)})"

    mov_y = sv_np[mov_idx, 1]
    mov_y_span = float(mov_y.max() - mov_y.min())
    proxy_ang = np.arctan2(sv_np[:, 0] - anchor[0], sv_np[:, 2] - anchor[2])
    mov_ang = proxy_ang[mov_idx]

    n_sectors = 12 if is_hair else 16
    sector_w = (2.0 * math.pi) / n_sectors
    n_rows = (3 if mov_y_span < 0.14 else 4) if is_hair else 4

    # Build vertex -> triangle adjacency over s_tris for compact local patch triangles
    vert_tris: list[list[tuple[int, int, int]]] = [[] for _ in range(len(sv_w))]
    for k in range(0, len(s_tris) - 2, 3):
        tri = (int(s_tris[k]), int(s_tris[k + 1]), int(s_tris[k + 2]))
        vert_tris[tri[0]].append(tri)
        vert_tris[tri[1]].append(tri)
        vert_tris[tri[2]].append(tri)

    names: list[str] = []
    parents: list[int] = []
    rest_out: list[float] = []
    chains: list[list[int]] = []
    chain_angles: list[float] = []
    chain_ys: list[list[float]] = []
    patches: list[dict] = []

    kept_c = 0
    for s in range(n_sectors):
        center_ang = -math.pi + (s + 0.5) * sector_w
        half_w = sector_w * 0.5
        d_mov = np.array([_ang_diff(float(a), center_ang) for a in mov_ang], dtype=np.float64)
        in_sec_mov = mov_idx[d_mov <= half_w]
        if is_hair:
            if len(in_sec_mov) < 4:
                continue
            cand_all = np.nonzero(np.array([_ang_diff(float(a), center_ang) <= half_w * 1.15 for a in proxy_ang]))[0]
        else:
            # Expand slightly if skirt sector is sparse so every 360-deg sector has solid support
            hw_use = half_w
            while len(in_sec_mov) < 6 and hw_use < math.pi * 0.5:
                hw_use *= 1.35
                in_sec_mov = mov_idx[d_mov <= hw_use]
            if len(in_sec_mov) < 1:
                in_sec_mov = mov_idx
            cand_all = np.nonzero(np.array([_ang_diff(float(a), center_ang) <= max(half_w * 1.25, hw_use) for a in proxy_ang]))[0]
        if len(cand_all) == 0:
            cand_all = np.arange(len(sv_w), dtype=np.int64)

        sec_ys = sv_np[in_sec_mov, 1]
        y_top = float(sec_ys.max())
        y_bot = float(sec_ys.min())
        min_total_span = 0.012 * max(1, n_rows - 1)
        if y_top - y_bot < min_total_span:
            y_bot = y_top - min_total_span

        chain_local_ids: list[int] = []
        ys_this: list[float] = []
        prev_y: float | None = None
        k_patch = min(10, len(sv_w))
        for r in range(n_rows):
            frac = float(r) / float(max(1, n_rows - 1))
            y_target = y_top + (y_bot - y_top) * frac
            # Weighted distance preferring same angular sector & target Y
            ang_d_all = np.array([_ang_diff(float(a), center_ang) for a in proxy_ang], dtype=np.float64)
            y_d_all = np.abs(sv_np[:, 1] - y_target)
            # In-sector bonus + strong angular penalty outside sector
            ang_m = ang_d_all * 0.28
            score = np.hypot(ang_m, y_d_all)
            if len(cand_all) >= k_patch:
                # Prefer cand_all strongly
                pen = np.full(len(sv_w), 0.15, dtype=np.float64)
                pen[cand_all] = 0.0
                score = score + pen
            order = np.argpartition(score, k_patch - 1)[:k_patch] if len(sv_w) > k_patch else np.arange(len(sv_w))
            order = order[np.argsort(score[order])]
            dists = score[order]
            wm = 1.0 / (dists + 0.015)
            wm = wm / float(wm.sum())
            wm_r = [round(float(w), 6) for w in wm]
            wsum = sum(wm_r)
            wm_r[0] = round(wm_r[0] + (1.0 - wsum), 6)
            pos = np.sum(sv_np[order] * wm[:, None], axis=0)
            if prev_y is not None and pos[1] > prev_y - 0.008:
                pos[1] = prev_y - 0.008
            prev_y = float(pos[1])
            assert np.all(np.isfinite(pos)), f"{part_prefix}: non-finite cloth bone pos"

            # Collect up to 18 unique triangles touching patch verts
            tri_set: list[tuple[int, int, int]] = []
            seen_t: set[tuple[int, int, int]] = set()
            for vid in order.tolist():
                for tri in vert_tris[vid]:
                    if tri not in seen_t:
                        seen_t.add(tri)
                        tri_set.append(tri)
                        if len(tri_set) >= 18:
                            break
                if len(tri_set) >= 18:
                    break
            flat_tris = [c for tri in tri_set for c in tri]

            ox = float(pos[0] - anchor[0])
            oz = float(pos[2] - anchor[2])
            olen = math.hypot(ox, oz)
            if olen > 1e-4:
                outward = [round(ox / olen, 5), 0.0, round(oz / olen, 5)]
            else:
                outward = [round(math.sin(center_ang), 5), 0.0, round(math.cos(center_ang), 5)]

            local_idx = len(names)
            names.append(f"Ez{'Hair' if is_hair else 'Skirt'}_{kept_c:02d}_{r:02d}")
            parents.append(-1 if r == 0 else local_idx - 1)
            rest_out.extend([round(float(pos[0]), 6), round(float(pos[1]), 6), round(float(pos[2]), 6)])
            patches.append({
                "ids": [int(v) for v in order.tolist()],
                "weights": wm_r,
                "tris": flat_tris,
                "outward": outward,
            })
            chain_local_ids.append(local_idx)
            ys_this.append(float(pos[1]))

        chains.append(chain_local_ids)
        chain_angles.append(center_ang)
        chain_ys.append(ys_this)
        kept_c += 1

    n_bones = len(names)
    assert n_bones > 0, f"{part_prefix}: zero planted cloth bones"
    max_joint_id = bone_base_idx + n_bones - 1
    assert max_joint_id < 240, f"{part_prefix}: total bones {max_joint_id + 1} >= 240"

    # Reskin raw display vertices smoothly between body bones and planted cloth chains
    bone_joints: list[int] = []
    bone_weights: list[float] = []
    n_chains = len(chains)
    deg45 = math.radians(45.0)
    deg8 = math.radians(8.0)

    for vi in range(len(raw_pts)):
        ra = float(raw_alpha[vi])
        free = 0.0 if ra <= 0.04 else min(1.0, max(0.0, (ra - 0.04) / 0.35))
        mix: dict[int, float] = defaultdict(float)
        if 1.0 - free > 1e-5:
            bw_body = 1.0 - free
            for k in range(4):
                w = float(oda_w[vi, k])
                if w > 1e-5:
                    mix[int(oda_j[vi, k])] += w * bw_body
        if free > 1e-4:
            px = float(raw_pts[vi, 0])
            py = float(raw_pts[vi, 1])
            pz = float(raw_pts[vi, 2])
            ang = math.atan2(px - anchor[0], pz - anchor[2])
            dists_c = [(_ang_diff(ang, chain_angles[ci]), ci) for ci in range(n_chains)]
            dists_c.sort(key=lambda x: x[0])
            d0, c0 = dists_c[0]
            sel: list[tuple[int, float]]
            if n_chains >= 2:
                d1, c1 = dists_c[1]
                blend_second = (not is_hair) or (d1 < deg45 and d1 < 2.2 * d0 + deg8)
                if blend_second:
                    w0 = 1.0 / (d0 + 0.02)
                    w1 = 1.0 / (d1 + 0.02)
                    ws_sum = w0 + w1
                    sel = [(c0, w0 / ws_sum), (c1, w1 / ws_sum)]
                else:
                    sel = [(c0, 1.0)]
            else:
                sel = [(c0, 1.0)]
            for ci, wa in sel:
                ys = chain_ys[ci]
                ch = chains[ci]
                if py >= ys[0] or len(ch) == 1:
                    mix[bone_base_idx + ch[0]] += free * wa
                elif py <= ys[-1]:
                    mix[bone_base_idx + ch[-1]] += free * wa
                else:
                    placed = False
                    for r in range(len(ch) - 1):
                        if ys[r] >= py >= ys[r + 1]:
                            t = (ys[r] - py) / max(1e-5, ys[r] - ys[r + 1])
                            t = max(0.0, min(1.0, t))
                            mix[bone_base_idx + ch[r]] += free * wa * (1.0 - t)
                            mix[bone_base_idx + ch[r + 1]] += free * wa * t
                            placed = True
                            break
                    if not placed:
                        mix[bone_base_idx + ch[-1]] += free * wa
        top = sorted(mix.items(), key=lambda kv: -kv[1])[:4]
        jj, ww = hkt._norm_weights([b for b, _ in top], [w for _, w in top])
        for jv in jj:
            assert 0 <= int(jv) <= max_joint_id, f"{part_prefix}: joint out of range {jv} > {max_joint_id}"
        assert abs(sum(ww) - 1.0) < 1e-4, f"{part_prefix}: bone weight sum {sum(ww)}"
        bone_joints.extend([int(j) for j in jj])
        bone_weights.extend([round(float(w), 6) for w in ww])
        # Fix minor rounding drift on last non-zero weight slot
        s_off = len(bone_weights) - 4
        wchk = sum(bone_weights[s_off:])
        if abs(wchk - 1.0) > 1e-6:
            bone_weights[s_off] = round(bone_weights[s_off] + (1.0 - wchk), 6)

    cloth_rig = {
        "base_index": int(bone_base_idx),
        "anchor_bone": int(anchor_bone),
        "names": names,
        "parents": parents,
        "rest": rest_out,
        "chains": chains,
        "patches": patches,
    }
    return cloth_rig, bone_joints, bone_weights


def build_dynamic_part(
    name: str,
    kind: str,
    raw_pts: np.ndarray,
    raw_uvs: np.ndarray,
    raw_tris: np.ndarray,
    raw_joints: np.ndarray,
    raw_weights: np.ndarray,
    raw_alpha: list[float],
    raw_travel: list[float],
    rest_pts: list[tuple[float, float, float]],
    tex_b64: str,
    alpha_mode: str,
    shadow_b64: str | None = None,
    bone_base_idx: int = 17,
    body_leg_metrics: dict[str, float] | None = None,
) -> tuple[dict, dict, str, int]:
    """Create both solver part (with welded display + manifold SimMesh proxy) and render_parts entry."""
    vcount = len(raw_pts)
    assert len(raw_uvs) == vcount and len(raw_joints) == vcount and len(raw_weights) == vcount
    norm_j: list[int] = []
    norm_w: list[float] = []
    norm_j_np = np.zeros((vcount, 4), dtype=np.int32)
    norm_w_np = np.zeros((vcount, 4), dtype=np.float64)
    for vi in range(vcount):
        jj, ww = hkt._norm_weights(raw_joints[vi].tolist(), raw_weights[vi].tolist())
        norm_j.extend(jj)
        norm_w.extend(ww)
        norm_j_np[vi] = jj
        norm_w_np[vi] = ww

    disp_pts = [(float(p[0]), float(p[1]), float(p[2])) for p in raw_pts]
    raw_ix = raw_tris.reshape(-1).astype(int).tolist()

    # Weld display mesh for transfer (check_hinge=False since display is driven by proxy)
    c_tris, c_used, disp_to_gid, c_adj, c_groups = hkt._weld_manifold(disp_pts, raw_ix, check_hinge=False)
    w_pts = [disp_pts[g[0]] for g in c_groups]
    w_grid, w_inv = hkt._spatial_grid(w_pts, 0.005)
    gid_to_compact = {old: new for new, old in enumerate(c_used)}
    render_map: list[int] = []
    for vi in range(vcount):
        gid = disp_to_gid[vi]
        if gid in gid_to_compact:
            render_map.append(gid_to_compact[gid])
        else:
            ni, _ = hkt._nearest_idx(disp_pts[vi], w_pts, w_grid, w_inv)
            render_map.append(ni)

    w_joints: list[int] = []
    w_weights: list[float] = []
    disp_alpha: list[float] = []
    disp_travel: list[float] = []
    max_trav = max(raw_travel) if raw_travel else 30.0
    disp_limit = max(45.0, max_trav * 1.4)
    for g in c_groups:
        v0 = g[0]
        w_joints.extend(norm_j[4 * v0 : 4 * v0 + 4])
        w_weights.extend(norm_w[4 * v0 : 4 * v0 + 4])
        pinned = any(raw_alpha[vi] <= 0.04 or raw_travel[vi] <= 0.0 for vi in g)
        if pinned:
            disp_alpha.append(0.0)
            disp_travel.append(0.0)
        else:
            disp_alpha.append(1.0)
            disp_travel.append(round(disp_limit, 4))

    # Build manifold proxy cage from raw dynamic triangles
    sv_w, s_tris, s_joints, s_weights, s_alpha, s_travel, s_adj = _build_voxel_proxy(
        raw_pts, raw_tris, norm_j_np, norm_w_np, raw_alpha, raw_travel,
    )
    # Attach welded display vertices to proxy triangles
    att_ids, att_inf, max_att_d = _bind_display_to_proxy(w_pts, disp_travel, sv_w, s_tris)
    # Also ensure floating islands in welded display alpha are pinned ONLY for fallback
    disp_alpha_fb = list(disp_alpha)
    disp_travel_fb = list(disp_travel)
    hkt._pin_floating_islands(disp_alpha_fb, disp_travel_fb, c_adj, w_pts)

    settings = default_cloth_settings(kind, rest_pts, body_leg_metrics)
    s_mov = sum(1 for a, t in zip(s_alpha, s_travel) if a > 0.04 and t > 0.0)
    s_pin = len(sv_w) - s_mov
    assert s_mov > 0 and s_pin > 0, f"{name}: invalid proxy mov={s_mov} pin={s_pin}"

    # Verify finite & weight sums
    for p in sv_w:
        assert all(math.isfinite(c) for c in p), f"{name}: non-finite proxy vert"
    for i in range(0, len(s_weights), 4):
        ws = sum(s_weights[i : i + 4])
        assert abs(ws - 1.0) < 1e-4, f"{name}: proxy weight sum {ws}"

    cloth_rig, bone_joints, bone_weights = build_part_bone_rig(
        name, kind, sv_w, s_alpha, s_tris, raw_pts, norm_j_np, norm_w_np, raw_alpha, rest_pts, bone_base_idx,
    )
    n_bones = len(cloth_rig["names"])

    part_out = {
        "name": name,
        "kind": kind,
        "hkt": "cartoon_synth",
        "indices": c_tris,
        "joints": w_joints,
        "weights": w_weights,
        "vertices": [round(c, 6) for pt in w_pts for c in pt],
        "alpha": disp_alpha_fb,
        "travelCm": disp_travel,
        "settings": settings,
        "cloth_rig": cloth_rig,
        "proxy": {
            "vertices": [round(c, 6) for pt in sv_w for c in pt],
            "indices": s_tris,
            "joints": s_joints,
            "weights": s_weights,
            "alpha": [round(a, 5) for a in s_alpha],
            "travelCm": [round(t, 4) for t in s_travel],
            "ids": att_ids,
            "influence": att_inf,
        },
    }
    render_entry = {
        "vertices": [round(float(c), 6) for pt in raw_pts for c in pt],
        "uvs": [round(float(c), 6) for uv in raw_uvs for c in uv],
        "indices": raw_ix,
        "joints": norm_j,
        "weights": norm_w,
        "bone_joints": bone_joints,
        "bone_weights": bone_weights,
        "texture_b64": tex_b64,
        "render_map": render_map,
        "toon": True,
        "render_kind": "toon",
        "double_sided": True,
        "alpha_mode": alpha_mode,
    }
    if shadow_b64:
        render_entry["shadow_texture_b64"] = shadow_b64
    summary = f"{name}({kind}:p{len(sv_w)}/{s_mov}m/{len(s_tris)//3}t->d{len(w_pts)}v,bones={n_bones},att={max_att_d*100:.1f}cm,col={len(settings['limits'])})"
    return part_out, render_entry, summary, n_bones


def build_body_part(
    name: str,
    raw_pts: np.ndarray,
    raw_uvs: np.ndarray,
    raw_tris: np.ndarray,
    raw_joints: np.ndarray,
    raw_weights: np.ndarray,
    tex_b64: str,
    alpha_mode: str,
    shadow_b64: str | None = None,
) -> tuple[dict, dict]:
    vcount = len(raw_pts)
    norm_j: list[int] = []
    norm_w: list[float] = []
    for vi in range(vcount):
        jj, ww = hkt._norm_weights(raw_joints[vi].tolist(), raw_weights[vi].tolist())
        norm_j.extend(jj)
        norm_w.extend(ww)
    raw_ix = raw_tris.reshape(-1).astype(int).tolist()
    body_out = {
        "name": name,
        "kind": "body",
        "indices": raw_ix,
        "joints": norm_j,
        "weights": norm_w,
        "vertices": [round(float(c), 6) for pt in raw_pts for c in pt],
        "alpha": [0.0] * vcount,
        "travelCm": [0.0] * vcount,
    }
    render_entry = {
        "vertices": [round(float(c), 6) for pt in raw_pts for c in pt],
        "uvs": [round(float(c), 6) for uv in raw_uvs for c in uv],
        "indices": raw_ix,
        "joints": norm_j,
        "weights": norm_w,
        "texture_b64": tex_b64,
        "toon": True,
        "render_kind": "toon",
        "double_sided": True,
        "alpha_mode": alpha_mode,
    }
    if shadow_b64:
        render_entry["shadow_texture_b64"] = shadow_b64
    return body_out, render_entry


def subset_mesh_by_faces(
    pts: np.ndarray,
    uvs: np.ndarray,
    joints: np.ndarray,
    weights: np.ndarray,
    tris: np.ndarray,
    face_mask: np.ndarray,
) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    sub_tris = tris[face_mask]
    used_v = np.unique(sub_tris)
    remap = np.full(len(pts), -1, dtype=np.int32)
    remap[used_v] = np.arange(len(used_v), dtype=np.int32)
    return (
        pts[used_v].copy(),
        uvs[used_v].copy(),
        joints[used_v].copy(),
        weights[used_v].copy(),
        remap[sub_tris],
        used_v,
    )


def synthesize_skirt_leg_weights(
    raw_pts: np.ndarray,
    raw_alpha: list[float],
    rest_pts: list[tuple[float, float, float]],
    base_j: np.ndarray,
    base_w: np.ndarray,
    max_leg_w: float = 0.88,
) -> tuple[np.ndarray, np.ndarray]:
    """Blend movable skirt target skinning weights smoothly toward Left/RightUpperLeg (ten_02 style)."""
    n = len(raw_pts)
    out_j = base_j.copy()
    out_w = base_w.copy()
    if n == 0:
        return out_j, out_w
    lu = rest_pts[11]
    ru = rest_pts[14]
    hip_y = 0.5 * (lu[1] + ru[1])
    sep = max(0.05, 0.5 * abs(lu[0] - ru[0]))
    ymin = float(raw_pts[:, 1].min())
    ymax = float(raw_pts[:, 1].max())
    y_top = min(ymax, hip_y + 0.04)
    y_bot = min(y_top - 0.08, ymin + 0.03 * (ymax - ymin))
    y_span = max(0.06, y_top - y_bot)
    leg_bones = {11, 12, 13, 14, 15, 16}

    for i in range(n):
        ra = float(raw_alpha[i])
        if ra <= 0.04:
            continue
        x = float(raw_pts[i, 0])
        y = float(raw_pts[i, 1])
        ty = max(0.0, min(1.0, (y_top - y) / y_span))
        alpha_ramp = min(1.0, max(0.0, (ra - 0.04) / 0.25))
        leg_tot = (ty * ty * (3.0 - 2.0 * ty)) * max_leg_w * alpha_ramp
        if leg_tot <= 1e-5:
            continue
        u = max(-1.0, min(1.0, x / (sep * 0.95)))
        s = 0.5 * (u + 1.0)
        s = s * s * (3.0 - 2.0 * s)

        acc: dict[int, float] = defaultdict(float)
        torso_sum = 0.0
        for k in range(4):
            bi = int(base_j[i, k])
            bw = float(base_w[i, k])
            if bw > 1e-5 and bi not in leg_bones:
                acc[bi] += bw
                torso_sum += bw
        torso_share = 1.0 - leg_tot
        if torso_sum > 1e-5:
            scale_t = torso_share / torso_sum
            for bi in list(acc.keys()):
                acc[bi] *= scale_t
        elif torso_share > 1e-5:
            acc[1] += torso_share
        acc[11] += leg_tot * s
        acc[14] += leg_tot * (1.0 - s)

        top = sorted(acc.items(), key=lambda kv: -kv[1])[:4]
        jj, ww = hkt._norm_weights([b for b, _ in top], [w for _, w in top])
        out_j[i] = jj
        out_w[i] = ww
    return out_j, out_w


def remap_weights_to_oda(joints: np.ndarray, weights: np.ndarray, bone_to_oda: dict[int, int]) -> tuple[np.ndarray, np.ndarray]:
    n = len(joints)
    out_j = np.zeros((n, 4), dtype=np.int32)
    out_w = np.zeros((n, 4), dtype=np.float64)
    for vi in range(n):
        acc: dict[int, float] = defaultdict(float)
        for k in range(4):
            w = float(weights[vi, k])
            if w <= 1e-5:
                continue
            oda_i = bone_to_oda.get(int(joints[vi, k]), 1)
            acc[oda_i] += w
        top = sorted(acc.items(), key=lambda kv: -kv[1])[:4]
        jj, ww = hkt._norm_weights([b for b, _ in top], [w for _, w in top])
        out_j[vi] = jj
        out_w[vi] = ww
    return out_j, out_w


def _merge_subparts(items: list[tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray]]):
    all_pts, all_uvs, all_j, all_w, all_t = [], [], [], [], []
    off = 0
    for pts, uvs, js, ws, tris in items:
        if len(tris) == 0:
            continue
        all_pts.append(pts)
        all_uvs.append(uvs)
        all_j.append(js)
        all_w.append(ws)
        all_t.append(tris + off)
        off += len(pts)
    return (
        np.vstack(all_pts),
        np.vstack(all_uvs),
        np.vstack(all_j),
        np.vstack(all_w),
        np.vstack(all_t),
    )


# ---------------------------------------------------------------------------
# 1) Hayakawa (CiciToon GLB + external Color/ShadowColor PNGs)
# ---------------------------------------------------------------------------

def build_hayakawa(oda: dict) -> None:
    char_id = "toon_hayakawa"
    data = HAYAKAWA_GLB.read_bytes()
    jlen, _ = struct.unpack("<II", data[12:20])
    gltf = json.loads(data[20 : 20 + jlen].decode("utf-8"))
    blen, _ = struct.unpack("<II", data[20 + jlen : 28 + jlen])
    bin_d = data[28 + jlen : 28 + jlen + blen]

    def read_acc(ai: int) -> np.ndarray:
        acc = gltf["accessors"][ai]
        bv = gltf["bufferViews"][acc["bufferView"]]
        off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
        cnt = acc["count"]
        ctype = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}[acc["componentType"]]
        ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[acc["type"]]
        sz = struct.calcsize(ctype) * ncomp
        stride = bv.get("byteStride", sz)
        if stride == sz:
            return np.frombuffer(bin_d, dtype=f"<{ctype}", count=cnt * ncomp, offset=off).reshape(cnt, ncomp).copy()
        raw = np.frombuffer(bin_d, dtype=np.uint8, count=cnt * stride, offset=off).reshape(cnt, stride)
        return raw[:, :sz].copy().view(f"<{ctype}").reshape(cnt, ncomp)

    nodes = gltf["nodes"]
    parent_of: dict[int, int] = {}
    for ni, nd in enumerate(nodes):
        for ch in nd.get("children", []):
            parent_of[ch] = ni
    world_mats: dict[int, np.ndarray] = {}

    def get_world(ni: int) -> np.ndarray:
        if ni in world_mats:
            return world_mats[ni]
        local = _trs_to_mat4(nodes[ni])
        if ni in parent_of:
            m = _mat4_mul(get_world(parent_of[ni]), local)
        else:
            m = local
        world_mats[ni] = m
        return m

    skin_joints = gltf["skins"][0]["joints"]
    jnames = [nodes[j].get("name", "") for j in skin_joints]
    jpos_raw = [get_world(j)[:3, 3] for j in skin_joints]
    name_to_pos = {n: p for n, p in zip(jnames, jpos_raw)}

    # Collect visible primitives to compute global height normalization
    prims_kept = []
    for pi, prim in enumerate(gltf["meshes"][0]["primitives"]):
        mname = gltf["materials"][prim["material"]]["name"]
        if HAYAKAWA_SKIP_RE.search(mname):
            continue
        pos = read_acc(prim["attributes"]["POSITION"]).astype(np.float64)
        uv = read_acc(prim["attributes"]["TEXCOORD_0"]).astype(np.float64)
        idx = read_acc(prim["indices"]).reshape(-1, 3).astype(np.int32)
        js = read_acc(prim["attributes"]["JOINTS_0"]).astype(np.int32)
        ws = read_acc(prim["attributes"]["WEIGHTS_0"])
        if ws.dtype == np.uint8:
            ws = ws.astype(np.float64) / 255.0
        elif ws.dtype == np.uint16:
            ws = ws.astype(np.float64) / 65535.0
        else:
            ws = ws.astype(np.float64)
        prims_kept.append((pi, mname, pos, uv, idx, js, ws))

    all_y_min = min(float(p[2][:, 1].min()) for p in prims_kept)
    all_y_max = max(float(p[2][:, 1].max()) for p in prims_kept)
    scale = TARGET_HEIGHT_M / max(0.1, all_y_max - all_y_min)

    def xform(v: np.ndarray) -> np.ndarray:
        out = v.copy()
        out[:, 1] -= all_y_min
        out *= scale
        return out

    def xform_pt(p) -> tuple[float, float, float]:
        return (round(float(p[0]) * scale, 5), round(float(p[1] - all_y_min) * scale, 5), round(float(p[2]) * scale, 5))

    def jpick(names: list[str], fallback: np.ndarray) -> tuple[float, float, float]:
        for nm in names:
            if nm in name_to_pos:
                return xform_pt(name_to_pos[nm])
        return xform_pt(fallback)

    rest_pts = [
        (0.0, 0.0, 0.0),
        jpick(["Hips"], np.array([0.0, 0.95, 0.0])),
        jpick(["Spine"], np.array([0.0, 1.05, 0.0])),
        jpick(["Chest"], np.array([0.0, 1.25, 0.0])),
        jpick(["Head"], np.array([0.0, 1.45, 0.0])),
        jpick(["L_UpperArm"], np.array([0.13, 1.33, 0.0])),
        jpick(["L_LowerArm"], np.array([0.35, 1.33, 0.0])),
        jpick(["L_Hand"], np.array([0.55, 1.33, 0.0])),
        jpick(["R_UpperArm"], np.array([-0.13, 1.33, 0.0])),
        jpick(["R_LowerArm"], np.array([-0.35, 1.33, 0.0])),
        jpick(["R_Hand"], np.array([-0.55, 1.33, 0.0])),
        jpick(["L_UpperLeg"], np.array([0.09, 0.88, 0.0])),
        jpick(["L_LowerLeg"], np.array([0.09, 0.45, 0.0])),
        jpick(["L_Foot"], np.array([0.09, 0.08, 0.0])),
        jpick(["R_UpperLeg"], np.array([-0.09, 0.88, 0.0])),
        jpick(["R_LowerLeg"], np.array([-0.09, 0.45, 0.0])),
        jpick(["R_Foot"], np.array([-0.09, 0.08, 0.0])),
    ]
    # Note: ensure Root at (0,0,0) and sanity-check left arm is +X
    if rest_pts[5][0] < 0:
        print("  WARN hayakawa L_UpperArm X < 0:", rest_pts[5])

    # Map every GLB joint index to its nearest ancestor among the 17 ODA core bones
    oda_direct = {
        "Root": 0, "Hips": 1, "Spine": 2, "Chest": 3, "Neck": 3, "Head": 4, "Hair": 4,
        "L_Shoulder": 3, "L_UpperArm": 5, "L_LowerArm": 6, "L_Hand": 7,
        "R_Shoulder": 3, "R_UpperArm": 8, "R_LowerArm": 9, "R_Hand": 10,
        "L_UpperLeg": 11, "L_LowerLeg": 12, "L_Foot": 13,
        "R_UpperLeg": 14, "R_LowerLeg": 15, "R_Foot": 16,
    }
    node_to_skin_name = {skin_joints[i]: jnames[i] for i in range(len(skin_joints))}
    bone_to_oda: dict[int, int] = {}
    for ji, nid in enumerate(skin_joints):
        cur = nid
        mapped = 1
        while cur is not None:
            nm = nodes[cur].get("name", "")
            if nm in oda_direct:
                mapped = oda_direct[nm]
                break
            cur = parent_of.get(cur)
        bone_to_oda[ji] = mapped

    hair_pb_j = {i for i, n in enumerate(jnames) if n.startswith("PB_") and "hair" in n.lower()}
    skirt_pb_j = {i for i, n in enumerate(jnames) if "skirt" in n.lower()}

    tex_by_stem = {p.stem.lower(): p for p in HAYAKAWA_TEX_DIR.glob("*.png")}
    tex_cache: dict[tuple[str, bool], tuple[str, str]] = {}

    def get_mat_tex(mname: str) -> tuple[str, str | None, str]:
        ml = mname.lower()
        cn, sn = HAYAKAWA_TEX_FALLBACK.get(ml, ("T_Cloth_Tex_Color", "T_Cloth_Tex_ShadowColor"))
        cp = tex_by_stem.get(cn.lower())
        sp = tex_by_stem.get(sn.lower()) if sn else None
        if not cp:
            raise FileNotFoundError(f"Missing Hayakawa texture {cn} for {mname}")
        cb64, amode = encode_png_b64(cp, tex_cache, force_rgb=True)
        sb64 = encode_png_b64(sp, tex_cache, force_rgb=True)[0] if sp else None
        return cb64, sb64, amode

    cloth_parts: list[dict] = []
    body_parts: list[dict] = []
    render_parts: dict[str, dict] = {}
    summary: list[str] = []

    head_y = rest_pts[4][1]
    body_buckets: dict[str, list] = defaultdict(list)
    dyn_specs: list[tuple] = []

    for pi, mname, pos_raw, uv, idx, js, ws in prims_kept:
        pos = xform(pos_raw)
        ml = mname.lower()
        if ml == "mi_kawa_hair":
            # Compute per-vertex PB_Hair weight for clean scalp pinning
            hr_w = np.zeros(len(pos), dtype=np.float64)
            for k in range(4):
                hr_w += np.isin(js[:, k], list(hair_pb_j)) * ws[:, k]
            ymin, ymax = float(pos[:, 1].min()), float(pos[:, 1].max())
            span_y = max(0.05, ymax - ymin)
            pin_cut = max(head_y + 0.08, ymax - 0.14)
            alpha: list[float] = []
            travel: list[float] = []
            for vi in range(len(pos)):
                vy = float(pos[vi, 1])
                if vy >= pin_cut or hr_w[vi] < 0.08:
                    alpha.append(0.0)
                    travel.append(0.0)
                else:
                    t = min(1.0, max(0.0, (pin_cut - vy) / max(0.10, pin_cut - ymin)))
                    alpha.append(round(min(1.0, 0.25 + 0.75 * t), 4))
                    travel.append(round(8.0 + 28.0 * t, 4))
            oda_j, oda_w = remap_weights_to_oda(js, ws, bone_to_oda)
            cb64, sb64, amode = get_mat_tex(mname)
            dyn_specs.append(("Toon_Hayakawa_Hair", "hair", pos, uv, idx, oda_j, oda_w, alpha, travel, cb64, amode, sb64))
        elif ml == "mi_kawa_cloth" and pi == 7:
            # Split skirt faces (weighted to PB_*Skirt*) from rigid blouse/socks/shoes
            sk_w = np.zeros(len(pos), dtype=np.float64)
            for k in range(4):
                sk_w += np.isin(js[:, k], list(skirt_pb_j)) * ws[:, k]
            face_sk = np.any(sk_w[idx] > 0.15, axis=1)
            if int(face_sk.sum()) > 100:
                sp, su, sj, sw, st, _ = subset_mesh_by_faces(pos, uv, js, ws, idx, face_sk)
                ymax, ymin = float(sp[:, 1].max()), float(sp[:, 1].min())
                pin_cut = ymax - 0.055
                alpha_s: list[float] = []
                travel_s: list[float] = []
                for vi in range(len(sp)):
                    vy = float(sp[vi, 1])
                    if vy >= pin_cut:
                        alpha_s.append(0.0)
                        travel_s.append(0.0)
                    else:
                        t = min(1.0, max(0.0, (pin_cut - vy) / max(0.08, pin_cut - ymin)))
                        alpha_s.append(round(min(1.0, 0.25 + 0.75 * t), 4))
                        travel_s.append(round(8.0 + 32.0 * t, 4))
                oda_sj, oda_sw = remap_weights_to_oda(sj, sw, bone_to_oda)
                oda_sj, oda_sw = synthesize_skirt_leg_weights(sp, alpha_s, rest_pts, oda_sj, oda_sw, max_leg_w=0.88)
                cb64, sb64, amode = get_mat_tex(mname)
                dyn_specs.append(("Toon_Hayakawa_Skirt", "skirt", sp, su, st, oda_sj, oda_sw, alpha_s, travel_s, cb64, amode, sb64))
            # Remainder of prim 7 goes into rigid cloth body bucket
            rem_mask = ~face_sk
            if int(rem_mask.sum()) > 0:
                rp, ru, rj, rw, rt, _ = subset_mesh_by_faces(pos, uv, js, ws, idx, rem_mask)
                oda_rj, oda_rw = remap_weights_to_oda(rj, rw, bone_to_oda)
                body_buckets[mname].append((rp, ru, oda_rj, oda_rw, rt))
        else:
            oda_j, oda_w = remap_weights_to_oda(js, ws, bone_to_oda)
            body_buckets[mname].append((pos, uv, oda_j, oda_w, idx))

    body_leg_items = [(it[0], it[2], it[3]) for lst in body_buckets.values() for it in lst]
    body_leg_metrics = measure_body_leg_metrics(body_leg_items, rest_pts)
    dyn_specs.sort(key=lambda sp: 0 if sp[1] == "hair" else 1)
    next_bone_base = len(ODA_BONE_NAMES)
    for dname, dkind, dp, du, di, dj, dw, dal, dtr, cb64, amode, sb64 in dyn_specs:
        p_out, r_out, summ, n_b = build_dynamic_part(
            dname, dkind, dp, du, di, dj, dw, dal, dtr, rest_pts, cb64, amode, sb64,
            bone_base_idx=next_bone_base, body_leg_metrics=body_leg_metrics,
        )
        next_bone_base += n_b
        cloth_parts.append(p_out)
        render_parts[dname] = r_out
        summary.append(summ)

    for mname, items in body_buckets.items():
        mp, mu, mj, mw, mt = _merge_subparts(items)
        cb64, sb64, amode = get_mat_tex(mname)
        pname = f"Toon_Hayakawa_{re.sub(r'^MI_Kawa_', '', mname)}"
        b_out, r_out = build_body_part(pname, mp, mu, mt, mj, mw, cb64, amode, sb64)
        body_parts.append(b_out)
        render_parts[pname] = r_out

    cloth_parts.sort(key=lambda p: 0 if p["kind"] == "hair" else 1)
    poses = hkt.synthesize_oda_poses(oda, rest_pts)
    ten_doc = {
        "version": 1,
        "name": "TOON_HAYAKAWA",
        "presetId": "toon_hayakawa",
        "title": "Hayakawa · CiciToon",
        "bones": ODA_BONE_NAMES,
        "rest": [round(c, 7) for pt in rest_pts for c in pt],
        "poses": poses,
        "parts": cloth_parts + body_parts,
    }
    LOCAL_DIR.mkdir(parents=True, exist_ok=True)
    tp = LOCAL_DIR / f"{char_id}.json"
    rp = LOCAL_DIR / f"{char_id}.render.json"
    tp.write_text(json.dumps(ten_doc, separators=(",", ":"), allow_nan=False), encoding="utf-8")
    rp.write_text(json.dumps({"name": "TOON_HAYAKAWA", "parts": render_parts}, separators=(",", ":")), encoding="utf-8")
    print(f"OK {char_id} json={tp.stat().st_size}B render={rp.stat().st_size}B parts={', '.join(summary)} body={len(body_parts)}")


# ---------------------------------------------------------------------------
# 2) PMX Reader + Ellen Campus & Firefly builders
# ---------------------------------------------------------------------------

class PmxReader:
    def __init__(self, data: bytes):
        self.data = data
        self.pos = 0

    def read(self, n: int) -> bytes:
        out = self.data[self.pos : self.pos + n]
        self.pos += n
        return out

    def unpack(self, fmt: str):
        return struct.unpack(fmt, self.read(struct.calcsize(fmt)))

    def read_text(self, enc: int) -> str:
        length = self.unpack("<i")[0]
        if length <= 0:
            return ""
        return self.read(length).decode("utf-16-le" if enc == 0 else "utf-8", errors="replace")

    def read_idx(self, size: int, unsigned: bool = False) -> int:
        if size == 1:
            return self.unpack("<B" if unsigned else "<b")[0]
        if size == 2:
            return self.unpack("<H" if unsigned else "<h")[0]
        return self.unpack("<i")[0]


def parse_pmx_full(pmx_path: Path) -> dict:
    r = PmxReader(pmx_path.read_bytes())
    assert r.read(4) == b"PMX "
    r.unpack("<f")
    gcnt = r.unpack("<B")[0]
    gl = list(r.read(gcnt)) + [0] * 8
    enc, add_uv, v_sz, t_sz, m_sz, b_sz, mo_sz, r_sz = gl[:8]
    for _ in range(4):
        r.read_text(enc)

    vc = r.unpack("<i")[0]
    pts = np.zeros((vc, 3), dtype=np.float64)
    uvs = np.zeros((vc, 2), dtype=np.float64)
    joints = np.zeros((vc, 4), dtype=np.int32)
    weights = np.zeros((vc, 4), dtype=np.float64)
    for vi in range(vc):
        px, py, pz = r.unpack("<3f")
        r.read(12)  # normal
        u, v = r.unpack("<2f")
        if add_uv > 0:
            r.read(16 * add_uv)
        wt = r.unpack("<B")[0]
        if wt == 0:
            b0 = r.read_idx(b_sz)
            joints[vi, 0] = max(0, b0)
            weights[vi, 0] = 1.0
        elif wt == 1:
            b0 = r.read_idx(b_sz)
            b1 = r.read_idx(b_sz)
            w0 = r.unpack("<f")[0]
            joints[vi, :2] = [max(0, b0), max(0, b1)]
            weights[vi, :2] = [w0, 1.0 - w0]
        elif wt in (2, 4):
            bs = [max(0, r.read_idx(b_sz)) for _ in range(4)]
            ws = r.unpack("<4f")
            joints[vi] = bs
            weights[vi] = ws
        elif wt == 3:
            b0 = r.read_idx(b_sz)
            b1 = r.read_idx(b_sz)
            w0 = r.unpack("<f")[0]
            r.read(36)
            joints[vi, :2] = [max(0, b0), max(0, b1)]
            weights[vi, :2] = [w0, 1.0 - w0]
        r.read(4)  # edge scale
        # PMX LH Y-up facing -Z -> Godot RH Y-up facing +Z: flip Z only, keep triangle winding (i0, i1, i2)
        pts[vi] = (px, py, -pz)
        uvs[vi] = (u, v)

    fc = r.unpack("<i")[0]
    u_v = v_sz < 4
    tris = np.array([r.read_idx(v_sz, unsigned=u_v) for _ in range(fc)], dtype=np.int32).reshape(-1, 3)

    tc = r.unpack("<i")[0]
    texs = [r.read_text(enc) for _ in range(tc)]

    mc = r.unpack("<i")[0]
    mats = []
    cur = 0
    for mi in range(mc):
        m_jp = r.read_text(enc)
        m_en = r.read_text(enc)
        diff = r.unpack("<4f")
        r.read(12 + 4 + 12)  # spec, pow, amb
        bf = r.unpack("<B")[0]
        r.read(16 + 4)  # edge col, size
        tex_idx = r.read_idx(t_sz)
        r.read_idx(t_sz)  # sph
        r.read(1)  # sph mode
        tf = r.unpack("<B")[0]
        r.read_idx(t_sz) if tf == 0 else r.unpack("<B")
        r.read_text(enc)
        fvc = r.unpack("<i")[0]
        t_cnt = fvc // 3
        mats.append({
            "idx": mi,
            "name": m_jp or m_en or f"mat_{mi}",
            "diffuse": diff,
            "double_sided": bool(bf & 0x01),
            "tex": texs[tex_idx] if 0 <= tex_idx < len(texs) else "",
            "tri_start": cur,
            "tri_count": t_cnt,
        })
        cur += t_cnt

    bc = r.unpack("<i")[0]
    bones = []
    for bi in range(bc):
        bj = r.read_text(enc)
        be = r.read_text(enc)
        bx, by, bz = r.unpack("<3f")
        par = r.read_idx(b_sz)
        r.read(4)  # layer
        fl = r.unpack("<H")[0]
        if fl & 0x0001:
            r.read_idx(b_sz)
        else:
            r.read(12)
        if fl & (0x0100 | 0x0200):
            r.read_idx(b_sz)
            r.read(4)
        if fl & 0x0400:
            r.read(12)
        if fl & 0x0800:
            r.read(24)
        if fl & 0x2000:
            r.read(4)
        if fl & 0x0020:
            r.read_idx(b_sz)
            r.read(8)
            lc = r.unpack("<i")[0]
            for _ in range(lc):
                r.read_idx(b_sz)
                hl = r.unpack("<B")[0]
                if hl:
                    r.read(24)
        bones.append({"idx": bi, "name": bj, "name_en": be, "parent": par, "pos": (bx, by, -bz)})
    return {"pts": pts, "uvs": uvs, "tris": tris, "joints": joints, "weights": weights, "mats": mats, "bones": bones, "base_dir": pmx_path.parent}


def map_mmd_bones_to_oda(bones: list[dict], scale: float, min_y: float) -> tuple[list[tuple[float, float, float]], dict[int, int]]:
    name_to_idx = {b["name"]: b["idx"] for b in bones}
    parent_of = {b["idx"]: b["parent"] for b in bones}

    def pick_pos(candidates: list[str], fallback: tuple[float, float, float]) -> tuple[float, float, float]:
        for nm in candidates:
            if nm in name_to_idx:
                p = bones[name_to_idx[nm]]["pos"]
                return (round(p[0] * scale, 5), round((p[1] - min_y) * scale, 5), round(p[2] * scale, 5))
        return fallback

    rest_pts = [
        (0.0, 0.0, 0.0),
        pick_pos(["下半身", "腰"], (0.0, 0.94, 0.0)),
        pick_pos(["上半身", "上半身1"], (0.0, 1.02, 0.0)),
        pick_pos(["上半身2", "上半身1"], (0.0, 1.18, 0.0)),
        pick_pos(["頭"], (0.0, 1.40, 0.0)),
        pick_pos(["左腕"], (0.12, 1.28, 0.0)),
        pick_pos(["左ひじ"], (0.30, 1.16, 0.0)),
        pick_pos(["左手首"], (0.45, 1.02, 0.0)),
        pick_pos(["右腕"], (-0.12, 1.28, 0.0)),
        pick_pos(["右ひじ"], (-0.30, 1.16, 0.0)),
        pick_pos(["右手首"], (-0.45, 1.02, 0.0)),
        pick_pos(["左足", "左足D"], (0.08, 0.88, 0.0)),
        pick_pos(["左ひざ", "左ひざD"], (0.10, 0.50, 0.0)),
        pick_pos(["左足首", "左足首D"], (0.12, 0.11, 0.0)),
        pick_pos(["右足", "右足D"], (-0.08, 0.88, 0.0)),
        pick_pos(["右ひざ", "右ひざD"], (-0.10, 0.50, 0.0)),
        pick_pos(["右足首", "右足首D"], (-0.12, 0.11, 0.0)),
    ]

    direct: dict[str, int] = {
        "全ての親": 0, "センター": 1, "グルーブ": 1, "腰": 1, "下半身": 1, "腰パーツ親": 1,
        "上半身": 2, "上半身1": 2, "上半身2": 3, "首": 3, "頭": 4,
        "左肩P": 3, "左肩": 3, "左肩C": 3, "左肩補助": 3, "左腕": 5, "左腕補助": 5, "左ひじ": 6, "左ひじ補助": 6, "左手首": 7,
        "右肩P": 3, "右肩": 3, "右肩C": 3, "右肩補助": 3, "右腕": 8, "右腕補助": 8, "右ひじ": 9, "右ひじ補助": 9, "右手首": 10,
        "腰キャンセル左": 1, "左足": 11, "左足D": 11, "左ひざ": 12, "左ひざD": 12, "左ひざ補助": 12, "左足首": 13, "左足首D": 13, "左足先EX": 13,
        "腰キャンセル右": 1, "右足": 14, "右足D": 14, "右ひざ": 15, "右ひざD": 15, "右ひざ補助": 15, "右足首": 16, "右足首D": 16, "右足先EX": 16,
    }
    bone_to_oda: dict[int, int] = {}
    for b in bones:
        cur = b["idx"]
        mapped = 1
        hops = 0
        while cur >= 0 and hops < 64:
            nm = bones[cur]["name"]
            if nm in direct:
                mapped = direct[nm]
                break
            if "左腕捩" in nm:
                mapped = 5; break
            if "右腕捩" in nm:
                mapped = 8; break
            if "左手捩" in nm:
                mapped = 6; break
            if "右手捩" in nm:
                mapped = 9; break
            if any(k in nm for k in ("Hair", "hair", "髪", "发", "hf_")):
                mapped = 4; break
            nxt = parent_of.get(cur, -1)
            if nxt == cur:
                break
            cur = nxt
            hops += 1
        bone_to_oda[b["idx"]] = mapped
    return rest_pts, bone_to_oda


def build_pmx_char(char_id: str, pmx_key: str, title: str, oda: dict, cfg: dict) -> None:
    pmx_map = json.loads(PMX_MAP_PATH.read_text(encoding="utf-8"))
    pmx = parse_pmx_full(Path(pmx_map[pmx_key]))
    pts_raw = pmx["pts"]
    min_y = float(pts_raw[:, 1].min())
    max_y = float(pts_raw[:, 1].max())
    scale = TARGET_HEIGHT_M / max(1e-3, max_y - min_y)
    pts = pts_raw.copy()
    pts[:, 1] -= min_y
    pts *= scale
    rest_pts, bone_to_oda = map_mmd_bones_to_oda(pmx["bones"], scale, min_y)
    head_y = rest_pts[4][1]
    bone_names = [b["name"] for b in pmx["bones"]]

    tex_cache: dict[tuple[str, bool], tuple[str, str]] = {}
    base_dir = pmx["base_dir"]

    def mat_tex(mat: dict) -> tuple[str, str]:
        p = resolve_texture_path(base_dir, mat["tex"]) if mat["tex"] else None
        if p is None:
            return solid_png_b64(mat["diffuse"][:3]), "opaque"
        force_rgb = p.name.lower() in ("头发.png", "衣服.png", "脸.png", "体.png", "尾.png", "髮.png")
        return encode_png_b64(p, tex_cache, force_rgb=force_rgb)

    hair_buckets: dict[str, list] = defaultdict(list)
    skirt_buckets: dict[str, list] = defaultdict(list)
    body_buckets: dict[str, list] = defaultdict(list)

    for mat in pmx["mats"]:
        mname = mat["name"]
        if mat["tri_count"] <= 0 or mname in cfg["skip_mats"] or mat["idx"] in cfg["skip_idxs"]:
            continue
        t_start = mat["tri_start"]
        t_end = t_start + mat["tri_count"]
        f_mask = np.zeros(len(pmx["tris"]), dtype=bool)
        f_mask[t_start:t_end] = True
        mp, mu, mj, mw, mt, _ = subset_mesh_by_faces(pts, pmx["uvs"], pmx["joints"], pmx["weights"], pmx["tris"], f_mask)
        tex_key = mat["tex"] or mname

        if mat["idx"] in cfg["hair_idxs"]:
            hair_buckets[tex_key].append((mp, mu, mj, mw, mt, mat))
        elif mat["idx"] in cfg["skirt_split_idxs"]:
            # Split skirt faces by Y cutoff (e.g. Firefly mat 9 bodice vs skirt)
            y_cut = cfg["skirt_split_y"]
            tri_y_max = mp[mt, 1].max(axis=1)
            sk_mask = tri_y_max <= y_cut
            if int(sk_mask.sum()) > 20:
                sp, su, sj, sw, st, _ = subset_mesh_by_faces(mp, mu, mj, mw, mt, sk_mask)
                skirt_buckets[tex_key].append((sp, su, sj, sw, st, mat))
            rem = ~sk_mask
            if int(rem.sum()) > 0:
                rp, ru, rj, rw, rt, _ = subset_mesh_by_faces(mp, mu, mj, mw, mt, rem)
                body_buckets[tex_key].append((rp, ru, rj, rw, rt, mat))
        elif mat["idx"] in cfg["skirt_idxs"]:
            skirt_buckets[tex_key].append((mp, mu, mj, mw, mt, mat))
        else:
            body_buckets[tex_key].append((mp, mu, mj, mw, mt, mat))

    cloth_parts: list[dict] = []
    body_parts: list[dict] = []
    render_parts: dict[str, dict] = {}
    summary: list[str] = []

    body_leg_items: list[tuple[np.ndarray, np.ndarray, np.ndarray]] = []
    for lst in body_buckets.values():
        for x in lst:
            oj, ow = remap_weights_to_oda(x[2], x[3], bone_to_oda)
            body_leg_items.append((x[0], oj, ow))
    body_leg_metrics = measure_body_leg_metrics(body_leg_items, rest_pts)
    next_bone_base = len(ODA_BONE_NAMES)

    def process_dynamic_group(label_suffix: str, kind: str, buckets: dict[str, list]):
        nonlocal next_bone_base
        if not buckets:
            return
        items = [x[:5] for lst in buckets.values() for x in lst]
        first_mat = next(iter(buckets.values()))[0][5]
        mp, mu, mj, mw, mt = _merge_subparts(items)
        ymax, ymin = float(mp[:, 1].max()), float(mp[:, 1].min())
        alpha: list[float] = []
        travel: list[float] = []
        if kind == "hair":
            # Pin crown & pure-Head verts
            pin_cut = max(head_y + 0.06, ymax - 0.14)
            head_bi = next((b["idx"] for b in pmx["bones"] if b["name"] == "頭"), -1)
            for vi in range(len(mp)):
                vy = float(mp[vi, 1])
                head_w = sum(float(mw[vi, k]) for k in range(4) if int(mj[vi, k]) == head_bi) if head_bi >= 0 else 0.0
                if vy >= pin_cut or head_w > 0.96:
                    alpha.append(0.0)
                    travel.append(0.0)
                else:
                    t = min(1.0, max(0.0, (pin_cut - vy) / max(0.08, pin_cut - ymin)))
                    alpha.append(round(min(1.0, 0.25 + 0.75 * t), 4))
                    travel.append(round(6.0 + 26.0 * t, 4))
        else:
            pin_cut = ymax - cfg.get("skirt_pin_band", 0.055)
            for vi in range(len(mp)):
                vy = float(mp[vi, 1])
                if vy >= pin_cut:
                    alpha.append(0.0)
                    travel.append(0.0)
                else:
                    t = min(1.0, max(0.0, (pin_cut - vy) / max(0.08, pin_cut - ymin)))
                    alpha.append(round(min(1.0, 0.25 + 0.75 * t), 4))
                    travel.append(round(6.0 + 24.0 * t, 4))

        # Safety check: if too few movable verts (e.g. short hair weighted to Head), relax Head threshold
        if sum(1 for a in alpha if a > 0.04) < max(20, len(mp) // 10):
            pin_cut = ymax - 0.10
            alpha = []
            travel = []
            for vi in range(len(mp)):
                vy = float(mp[vi, 1])
                if vy >= pin_cut:
                    alpha.append(0.0)
                    travel.append(0.0)
                else:
                    t = min(1.0, max(0.0, (pin_cut - vy) / max(0.08, pin_cut - ymin)))
                    alpha.append(round(min(1.0, 0.25 + 0.75 * t), 4))
                    travel.append(round(5.0 + 20.0 * t, 4))

        oda_j, oda_w = remap_weights_to_oda(mj, mw, bone_to_oda)
        if kind == "skirt":
            oda_j, oda_w = synthesize_skirt_leg_weights(
                mp, alpha, rest_pts, oda_j, oda_w,
                max_leg_w=0.55 if char_id == "toon_ellen" else 0.88,
            )
        tb64, amode = mat_tex(first_mat)
        pname = f"{title.split(' ')[0]}_{label_suffix}"
        p_out, r_out, summ, n_b = build_dynamic_part(
            pname, kind, mp, mu, mt, oda_j, oda_w, alpha, travel, rest_pts, tb64, amode,
            bone_base_idx=next_bone_base, body_leg_metrics=body_leg_metrics,
        )
        next_bone_base += n_b
        cloth_parts.append(p_out)
        render_parts[pname] = r_out
        summary.append(summ)

    process_dynamic_group("Hair", "hair", hair_buckets)
    process_dynamic_group("Skirt", "skirt", skirt_buckets)

    for bi, (tkey, lst) in enumerate(body_buckets.items()):
        items = [x[:5] for x in lst]
        first_mat = lst[0][5]
        mp, mu, mj, mw, mt = _merge_subparts(items)
        oda_j, oda_w = remap_weights_to_oda(mj, mw, bone_to_oda)
        tb64, amode = mat_tex(first_mat)
        pname = f"{title.split(' ')[0]}_Body_{bi}"
        b_out, r_out = build_body_part(pname, mp, mu, mt, oda_j, oda_w, tb64, amode)
        body_parts.append(b_out)
        render_parts[pname] = r_out

    cloth_parts.sort(key=lambda p: 0 if p["kind"] == "hair" else 1)
    poses = hkt.synthesize_oda_poses(oda, rest_pts)
    ten_doc = {
        "version": 1,
        "name": char_id.upper(),
        "presetId": char_id,
        "title": title,
        "bones": ODA_BONE_NAMES,
        "rest": [round(c, 7) for pt in rest_pts for c in pt],
        "poses": poses,
        "parts": cloth_parts + body_parts,
    }
    LOCAL_DIR.mkdir(parents=True, exist_ok=True)
    tp = LOCAL_DIR / f"{char_id}.json"
    rp = LOCAL_DIR / f"{char_id}.render.json"
    tp.write_text(json.dumps(ten_doc, separators=(",", ":"), allow_nan=False), encoding="utf-8")
    rp.write_text(json.dumps({"name": char_id.upper(), "parts": render_parts}, separators=(",", ":")), encoding="utf-8")
    print(f"OK {char_id} json={tp.stat().st_size}B render={rp.stat().st_size}B parts={', '.join(summary)} body={len(body_parts)}")


def main() -> None:
    oda = json.loads((FCS_DIR / "oda_rig_motions.json").read_text(encoding="utf-8"))
    targets = set(sys.argv[1:]) or {"hayakawa", "ellen", "firefly"}
    if "hayakawa" in targets:
        build_hayakawa(oda)
    if "ellen" in targets:
        build_pmx_char(
            "toon_ellen",
            "ellen_campus",
            "Ellen · Campus",
            oda,
            {
                "skip_mats": {"髮+"},
                "skip_idxs": {14},
                "hair_idxs": {13},
                "skirt_idxs": {16},
                "skirt_split_idxs": set(),
                "skirt_pin_band": 0.06,
            },
        )
    if "firefly" in targets:
        build_pmx_char(
            "toon_firefly",
            "firefly",
            "Firefly · HSR",
            oda,
            {
                "skip_mats": {"表情", "眼睛1"},
                "skip_idxs": {32, 33},
                "hair_idxs": {20},
                "skirt_idxs": {10, 21},
                "skirt_split_idxs": {9},
                "skirt_split_y": 1.08,  # ~13.9 / 20.62 * 1.60 = 1.08m
                "skirt_pin_band": 0.055,
            },
        )


if __name__ == "__main__":
    main()
