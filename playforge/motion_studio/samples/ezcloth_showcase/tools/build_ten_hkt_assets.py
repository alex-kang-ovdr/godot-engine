"""Restore exact original TEN Havok Cloth (.hkt) parameters, masks, LocalRange,
colliders, and 2-mesh SimMesh proxy cages for all 12 unique Cloth-preset female
characters from FemaleCharacterStudio/assembler.py (SHOWCASE_PRESETS).

Writes samples/ezcloth_showcase/local/ten_XX.json and ten_XX.render.json.
Does NOT modify the read-only ten-havok-20261220 archive.
"""
from __future__ import annotations

import base64
import json
import math
import struct
import sys
from collections import Counter, defaultdict
from itertools import combinations, product
from pathlib import Path

FCS_DIR = Path(r"D:\Github\output\MotionStudio\ten-havok-20261220\FemaleCharacterStudio")
CLOTH_DIR = FCS_DIR / "cloth"
LOCAL_DIR = Path(__file__).resolve().parents[1] / "local"

sys.path.insert(0, str(FCS_DIR))
import assembler  # noqa: E402
from havok_tagfile import TagReader  # noqa: E402

# 1-based indices into assembler.SHOWCASE_PRESETS (12 unique HKT-backed female presets).
# TEN_04 duplicates TEN_02 on SK_PC_ODA; TEN_08, TEN_11, TEN_15 have no .hkt cloth files.
PRESET_NUMS = [1, 2, 3, 5, 6, 7, 9, 10, 12, 13, 14, 16]
CLIPS_SPEC = [("oda_female_run", 240), ("oda_kick", 240), ("oda_female_jump", 180)]


def flatten(rows) -> list[float]:
    return [x for row in rows for x in row]


def mat4_pt(m: list[float], p: tuple[float, float, float]) -> tuple[float, float, float]:
    x, y, z = p
    return (
        m[0] * x + m[4] * y + m[8] * z + m[12],
        m[1] * x + m[5] * y + m[9] * z + m[13],
        m[2] * x + m[6] * y + m[10] * z + m[14],
    )


def q_rot(q: tuple[float, float, float, float], v: tuple[float, float, float]) -> tuple[float, float, float]:
    qx, qy, qz, qw = q
    vx, vy, vz = v
    tx = 2.0 * (qy * vz - qz * vy)
    ty = 2.0 * (qz * vx - qx * vz)
    tz = 2.0 * (qx * vy - qy * vx)
    return (
        vx + qw * tx + (qy * tz - qz * ty),
        vy + qw * ty + (qz * tx - qx * tz),
        vz + qw * tz + (qx * ty - qy * tx),
    )


def q_slerp(a, b, t: float) -> tuple[float, float, float, float]:
    dot = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3]
    if dot < 0.0:
        b = (-b[0], -b[1], -b[2], -b[3])
        dot = -dot
    if dot > 0.9995:
        r = [a[k] + (b[k] - a[k]) * t for k in range(4)]
    else:
        th = math.acos(min(1.0, dot))
        s = math.sin(th)
        w0 = math.sin((1.0 - t) * th) / s
        w1 = math.sin(t * th) / s
        r = [w0 * a[k] + w1 * b[k] for k in range(4)]
    n = math.sqrt(r[0] * r[0] + r[1] * r[1] + r[2] * r[2] + r[3] * r[3]) or 1.0
    return (r[0] / n, r[1] / n, r[2] / n, r[3] / n)


def synthesize_oda_poses(oda: dict, rest_pts: list[tuple[float, float, float]]) -> list[list[float]]:
    parents = [b["parent"] for b in oda["bones"]]
    lt_h = rest_pts[1][1]
    poses: list[list[float]] = []
    for clip_key, frame_count in CLIPS_SPEC:
        clip = oda["clips"][clip_key]
        frames = clip["frames"]
        dur = float(clip["duration"])
        n_frames = len(frames)
        for fi in range(frame_count):
            t_sec = fi / 60.0
            pos = (t_sec % dur) / dur * n_frames
            lo = int(math.floor(pos)) % n_frames
            hi = (lo + 1) % n_frames
            frac = pos - math.floor(pos)
            fa, fb = frames[lo], frames[hi]
            lt = [fa["lt"][k] + (fb["lt"][k] - fa["lt"][k]) * frac for k in range(3)]
            wpos: list[tuple[float, float, float]] = [(0.0, 0.0, 0.0)] * 17
            wrot: list[tuple[float, float, float, float]] = [(0.0, 0.0, 0.0, 1.0)] * 17
            for i in range(17):
                q = q_slerp(fa["q"][i], fb["q"][i], frac)
                wrot[i] = q
                p = parents[i]
                if i == 1:
                    wpos[i] = (
                        rest_pts[1][0] + lt[0] * lt_h,
                        rest_pts[1][1] + lt[1] * lt_h,
                        rest_pts[1][2] + lt[2] * lt_h,
                    )
                elif p < 0:
                    wpos[i] = rest_pts[i]
                else:
                    dx = rest_pts[i][0] - rest_pts[p][0]
                    dy = rest_pts[i][1] - rest_pts[p][1]
                    dz = rest_pts[i][2] - rest_pts[p][2]
                    rd = q_rot(wrot[p], (dx, dy, dz))
                    wpos[i] = (wpos[p][0] + rd[0], wpos[p][1] + rd[1], wpos[p][2] + rd[2])
            row: list[float] = []
            for i in range(17):
                qr = q_rot(wrot[i], rest_pts[i])
                row.extend([
                    round(wpos[i][0] - qr[0], 7),
                    round(wpos[i][1] - qr[1], 7),
                    round(wpos[i][2] - qr[2], 7),
                    round(wrot[i][0], 7),
                    round(wrot[i][1], 7),
                    round(wrot[i][2], 7),
                    round(wrot[i][3], 7),
                ])
            poses.append(row)
    return poses


def read_hkx_mesh(tr: TagReader, mesh_obj: dict) -> tuple[list[tuple[float, float, float]], list[int], dict]:
    sec = tr.objects[mesh_obj["sections"][0]]
    vb = tr.objects[sec["vertexBuffer"]]["data"]
    nv = int(vb["numVerts"])
    sf = int(vb["vectorStride"]) // 4
    vr = vb["vectorData"]
    verts = [
        (
            struct.unpack("<f", struct.pack("<i", vr[i * sf]))[0],
            struct.unpack("<f", struct.pack("<i", vr[i * sf + 1]))[0],
            struct.unpack("<f", struct.pack("<i", vr[i * sf + 2]))[0],
        )
        for i in range(nv)
    ]
    ib = tr.objects[sec["indexBuffers"][0]]
    idx = list(ib.get("indices16") or ib.get("indices32") or [])
    infos = [tr.objects[r].get("name", "") for r in (mesh_obj.get("userChannelInfos") or []) if 0 < r < len(tr.objects) and tr.objects[r]]
    ch: dict[str, tuple[str, list]] = {}
    for k, ref in enumerate(sec.get("userChannels") or []):
        u = tr.objects[ref] if 0 < ref < len(tr.objects) else None
        nm = infos[k] if k < len(infos) else f"ch{k}"
        if not u:
            continue
        cls = u.get("__class__")
        if cls == "hkxVertexFloatDataChannel":
            ch[nm] = ("F", list(u.get("perVertexFloats") or []))
        elif cls == "hkxVertexSelectionChannel":
            ch[nm] = ("S", list(u.get("selectedVertices") or []))
    return verts, idx, ch


def _find_channel(ch: dict, pred) -> tuple[str, list]:
    for nm, (kind, vals) in ch.items():
        if kind == "S" and pred(nm.lower()):
            return nm, vals
    return "", []


def _parse_float_param(d: dict | None, default: float) -> float:
    if not isinstance(d, dict):
        return default
    v = d.get("constantValue")
    if isinstance(v, (int, float)) and math.isfinite(v):
        return float(v)
    return default


def parse_hkt_full(stem: str) -> dict:
    hkt_path = CLOTH_DIR / f"{stem}_Default.hkt"
    tr = TagReader(hkt_path.read_bytes())
    try:
        tr.parse()
    except Exception:
        # Trailing scene animation stops after hkxScene/skinBindings/hkxMesh/setup objects are read.
        pass
    objs = tr.objects
    scene = next((o for o in objs[1:] if o and o.get("__class__") == "hkxScene"), None)
    sim = next((o for o in objs[1:] if o and o.get("__class__") == "hclSimClothSetupObject"), None)
    op = next((o for o in objs[1:] if o and o.get("__class__") == "hclSimulateSetupObject"), None)
    if not scene or not sim:
        raise RuntimeError(f"Missing hkxScene or hclSimClothSetupObject in {hkt_path.name}")

    rules = [objs[k] for k in (sim.get("constraintSetSetups") or []) if 0 < k < len(objs) and objs[k]]
    std_rule = next((r for r in rules if r.get("__class__") == "hclStandardLinkSetupObject"), {})
    str_rule = next((r for r in rules if r.get("__class__") == "hclStretchLinkSetupObject"), {})
    bend_rules = [r for r in rules if r.get("__class__") == "hclBendStiffnessSetupObject"]
    bend_rule = bend_rules[0] if bend_rules else {}
    lr_rule = next((r for r in rules if r.get("__class__") == "hclLocalRangeSetupObject"), None)

    sbs = [objs[r] for r in scene["skinBindings"] if 0 < r < len(objs) and objs[r]]
    if len(sbs) == 2:
        sb_sim = min(sbs, key=lambda s: objs[objs[objs[s["mesh"]]["sections"][0]]["vertexBuffer"]]["data"]["numVerts"])
        sb_disp = max(sbs, key=lambda s: objs[objs[objs[s["mesh"]]["sections"][0]]["vertexBuffer"]]["data"]["numVerts"])
        is_two_mesh = sb_sim is not sb_disp
    else:
        sb_sim = sb_disp = sbs[0]
        is_two_mesh = False

    sv_raw, sidx, sch = read_hkx_mesh(tr, objs[sb_sim["mesh"]])
    ist_sim = sb_sim.get("initSkinTransform") or [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
    sv = [mat4_pt(ist_sim, p) for p in sv_raw]

    dv_raw, didx, dch = read_hkx_mesh(tr, objs[sb_disp["mesh"]])
    ist_disp = sb_disp.get("initSkinTransform") or [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]
    dv = [mat4_pt(ist_disp, p) for p in dv_raw]

    # Exact fixed / sim selections on SimMesh
    fix_name = (sim.get("fixedParticles") or {}).get("channelName", "")
    if fix_name in sch and sch[fix_name][0] == "S":
        sim_fix = set(sch[fix_name][1])
    else:
        _, vals = _find_channel(sch, lambda s: "fix" in s)
        sim_fix = set(vals)

    _, sim_sel_vals = _find_channel(sch, lambda s: "sim" in s and "fix" not in s and "lr_" not in s)
    sim_sel = set(sim_sel_vals) if sim_sel_vals else set(range(len(sv)))

    # Exact fixed / sim selections on DisplayMesh
    _, disp_fix_vals = _find_channel(dch, lambda s: "fix" in s)
    disp_fix = set(disp_fix_vals)
    _, disp_sim_vals = _find_channel(dch, lambda s: "sim" in s and "fix" not in s and "lr_" not in s)
    disp_sim = set(disp_sim_vals) if disp_sim_vals else set(range(len(dv)))

    # Exact per-vertex LocalRange maximumDistance (cm) on SimMesh
    if lr_rule:
        md = lr_rule.get("maximumDistance") or {}
        if md.get("type") == 1 and md.get("channelName") in sch and sch[md["channelName"]][0] == "F":
            ch_vals = sch[md["channelName"]][1]
            sim_lr_cm = [max(0.0, float(ch_vals[i]) * 100.0) if i < len(ch_vals) else 0.0 for i in range(len(sv))]
        elif isinstance(md.get("constantValue"), (int, float)):
            c_cm = max(0.0, float(md["constantValue"]) * 100.0)
            sim_lr_cm = [c_cm] * len(sv)
        else:
            sim_lr_cm = [45.0] * len(sv)
    else:
        sim_lr_cm = [45.0] * len(sv)

    # Particle radius (cm)
    pr_obj = sim.get("particleRadius") or {}
    if pr_obj.get("type") == 1 and pr_obj.get("channelName") in sch and sch[pr_obj["channelName"]][0] == "F":
        r_vals = [float(x) for x in sch[pr_obj["channelName"]][1] if x > 0.0]
        p_rad_cm = (sum(r_vals) / len(r_vals)) * 100.0 if r_vals else 0.8
    elif isinstance(pr_obj.get("constantValue"), (int, float)):
        p_rad_cm = float(pr_obj["constantValue"]) * 100.0
    else:
        p_rad_cm = 0.8
    p_rad_cm = max(0.3, min(3.0, p_rad_cm))

    g_raw = sim.get("gravity") or [0.0, 0.0, -9.81, 0.0]
    std_k = _parse_float_param(std_rule.get("stiffness"), 1.0)
    str_k = _parse_float_param(str_rule.get("stiffness"), 1.0)
    bend_k = _parse_float_param(bend_rule.get("bendStiffness"), 0.2)
    allow_str = _parse_float_param(std_rule.get("allowedStretching"), 0.0)
    mass = _parse_float_param(sim.get("particleMass"), 0.03)
    fric = _parse_float_param(sim.get("particleFriction"), 0.5)
    damp = float(sim.get("globalDampingPerSecond") or 0.001)
    substeps = int(op.get("numberOfSubsteps", 1)) if op else 1

    settings = {
        "allowedStretch": round(allow_str, 6),
        "bendStiffness": round(bend_k, 6),
        "damping": round(damp, 6),
        "doubleSided": True,
        "enableBend": True,
        "enableStretch": True,
        "enableStandard": True,
        "fixedVertexAlpha": 10,
        "gravity": {"x": round(float(g_raw[0]) * 100.0, 4), "y": round(float(g_raw[1]) * 100.0, 4), "z": round(float(g_raw[2]) * 100.0, 4)},
        "particleFriction": round(fric, 6),
        "particleMass": round(mass, 6),
        "particleRadius": round(p_rad_cm, 6),
        "resetAfterTeleport": True,
        "simpleExternalForce": {"x": 0.0, "y": 0.0, "z": 0.0},
        "standardStiffness": round(std_k, 6),
        "stiffness": 0.0,
        "stretchStiffness": round(str_k, 6),
        "subSteps": max(1, substeps),
        "targetFramerate": 60,
        "teleportVelocity": 1500.0,
        "useFixedTimeStep": True,
        "wind": {"x": 0.0, "y": 0.0, "z": 0.0},
        "windScale": 1.0,
        "worldDampingLocation": 0.0,
        "worldDampingRotation": 0.0,
    }

    return {
        "file": hkt_path.name,
        "is_two_mesh": is_two_mesh,
        "settings": settings,
        "sv": sv,
        "sidx": sidx,
        "sim_fix": sim_fix,
        "sim_sel": sim_sel,
        "sim_lr_cm": sim_lr_cm,
        "dv": dv,
        "didx": didx,
        "disp_fix": disp_fix,
        "disp_sim": disp_sim,
    }


def _col_to_ue_limit(col: dict) -> dict:
    s = col["startLocal"]  # Godot Y-up metres (r0 endpoint)
    e = col["endLocal"]    # Godot Y-up metres (r1 endpoint)
    r0 = float(col["radius0"]) * 100.0
    r1 = float(col["radius1"]) * 100.0
    mid = [(s[k] + e[k]) * 50.0 for k in range(3)]
    diff = [s[k] - e[k] for k in range(3)]
    seg_len = math.sqrt(diff[0] * diff[0] + diff[1] * diff[1] + diff[2] * diff[2])
    stype = col.get("shapeType", "Capsule")
    if stype == "Sphere" or seg_len < 1e-5:
        stype = "Sphere"
        length = 0.0
        rot = {"pitch": 0.0, "yaw": 0.0, "roll": 0.0}
    else:
        u = [d / seg_len for d in diff]
        # Exact inverse of binding.gd:_axis() with roll = 0:
        #   axis = (-sin(p)*cos(y), cos(p), -sin(p)*sin(y))
        pitch = -math.degrees(math.acos(max(-1.0, min(1.0, u[1]))))
        yaw = math.degrees(math.atan2(u[2], u[0]))
        length = round(seg_len * 100.0, 4)
        rot = {"pitch": round(pitch, 6), "yaw": round(yaw, 6), "roll": 0.0}
    return {
        "type": stype,
        "drivingBone": col["boneName"],
        "offsetLocation": {"x": round(mid[0], 4), "y": round(mid[2], 4), "z": round(mid[1], 4)},
        "offsetRotation": rot,
        "radius": round(r0, 4),
        "radius0": round(r0, 4),
        "radius1": round(r1, 4),
        "length": length,
        "extent": {"x": 5, "y": 5, "z": 5},
    }


def _weld_manifold(
    points: list[tuple[float, float, float]],
    raw_indices: list[int],
    check_hinge: bool = True,
) -> tuple[list[int], list[int], list[int], dict[int, set], list[list[int]]]:
    """Weld identical positions (0.1mm grid), reject degenerate/duplicate/non-manifold
    faces, and (when check_hinge=True) reject folded-back faces whose opposite bend-link
    vertices coincide (< 1e-4 m) so EzClothSolver's pack_fold_links always succeeds."""
    key_map: dict[tuple[int, int, int], int] = {}
    ids: list[int] = []
    groups: list[list[int]] = []
    for raw_i, p in enumerate(points):
        k = (round(p[0] * 10000), round(p[1] * 10000), round(p[2] * 10000))
        if k not in key_map:
            key_map[k] = len(groups)
            groups.append([])
        gid = key_map[k]
        ids.append(gid)
        groups[gid].append(raw_i)

    faces: set[tuple[int, int, int]] = set()
    edges: Counter = Counter()
    edge_opp: dict[tuple[int, int], int] = {}
    adj: dict[int, set[int]] = defaultdict(set)
    triangles: list[int] = []
    # Representative coordinate per welded vertex
    rep_pts = [points[g[0]] for g in groups]

    for i in range(0, len(raw_indices), 3):
        tri = [ids[raw_indices[i]], ids[raw_indices[i + 1]], ids[raw_indices[i + 2]]]
        if len(set(tri)) < 3:
            continue
        key = tuple(sorted(tri))
        if key in faces:
            continue
        sides = [tuple(sorted((tri[0], tri[1]))), tuple(sorted((tri[1], tri[2]))), tuple(sorted((tri[2], tri[0])))]
        opps = [tri[2], tri[0], tri[1]]
        if any(edges[e] >= 2 for e in sides):
            continue
        # Reject collinear/tiny area triangles (< 1e-8 m^2 cross len ~ 1e-6 m edge check)
        pa, pb, pc = rep_pts[tri[0]], rep_pts[tri[1]], rep_pts[tri[2]]
        ux, uy, uz = pb[0] - pa[0], pb[1] - pa[1], pb[2] - pa[2]
        vx, vy, vz = pc[0] - pa[0], pc[1] - pa[1], pc[2] - pa[2]
        cx = uy * vz - uz * vy
        cy = uz * vx - ux * vz
        cz = ux * vy - uy * vx
        if cx * cx + cy * cy + cz * cz < 1e-14:
            continue
        if any(math.dist(rep_pts[e[0]], rep_pts[e[1]]) < 1e-4 for e in sides):
            continue
        if check_hinge:
            bad_hinge = False
            for e, opp in zip(sides, opps):
                prev_opp = edge_opp.get(e)
                if prev_opp is not None:
                    if prev_opp == opp or math.dist(rep_pts[prev_opp], rep_pts[opp]) < 1e-4:
                        bad_hinge = True
                        break
            if bad_hinge:
                continue
        faces.add(key)
        edges.update(sides)
        for e, opp in zip(sides, opps):
            if e not in edge_opp:
                edge_opp[e] = opp
        triangles.extend(tri)
        for a, b in sides:
            adj[a].add(b)
            adj[b].add(a)

    if not triangles:
        raise RuntimeError("No valid triangles after manifold weld")
    used = sorted(adj)
    compact = {old: new for new, old in enumerate(used)}
    compact_tris = [compact[v] for v in triangles]
    compact_adj = {compact[u]: {compact[v] for v in nbs} for u, nbs in adj.items()}
    compact_groups = [groups[u] for u in used]
    return compact_tris, used, ids, compact_adj, compact_groups


def _spatial_grid(pts: list[tuple[float, float, float]], cell: float = 0.01):
    inv = 1.0 / cell
    grid: dict[tuple[int, int, int], list[int]] = defaultdict(list)
    for i, p in enumerate(pts):
        grid[(int(math.floor(p[0] * inv)), int(math.floor(p[1] * inv)), int(math.floor(p[2] * inv)))].append(i)
    return grid, inv


def _nearest_idx(query: tuple[float, float, float], pts: list[tuple[float, float, float]], grid, inv: float) -> tuple[int, float]:
    cx = int(math.floor(query[0] * inv))
    cy = int(math.floor(query[1] * inv))
    cz = int(math.floor(query[2] * inv))
    best_i = -1
    best_d2 = float("inf")
    for r in (1, 2):
        for dx in range(-r, r + 1):
            for dy in range(-r, r + 1):
                for dz in range(-r, r + 1):
                    for idx in grid.get((cx + dx, cy + dy, cz + dz), ()):
                        p = pts[idx]
                        d2 = (query[0] - p[0]) ** 2 + (query[1] - p[1]) ** 2 + (query[2] - p[2]) ** 2
                        if d2 < best_d2:
                            best_d2 = d2
                            best_i = idx
        if best_i >= 0 and best_d2 <= (r * 0.01) ** 2:
            return best_i, math.sqrt(best_d2)
    # Linear fallback for exactness
    for idx, p in enumerate(pts):
        d2 = (query[0] - p[0]) ** 2 + (query[1] - p[1]) ** 2 + (query[2] - p[2]) ** 2
        if d2 < best_d2:
            best_d2 = d2
            best_i = idx
    return best_i, math.sqrt(best_d2)


def _closest_point_bary(
    p: tuple[float, float, float],
    a: tuple[float, float, float],
    b: tuple[float, float, float],
    c: tuple[float, float, float],
) -> tuple[float, float, float, float]:
    """Exact closest point on triangle (a,b,c) -> (dist2, w0, w1, w2) with w>=0, sum=1."""
    ab = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
    ac = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
    ap = (p[0] - a[0], p[1] - a[1], p[2] - a[2])
    d1 = ab[0] * ap[0] + ab[1] * ap[1] + ab[2] * ap[2]
    d2 = ac[0] * ap[0] + ac[1] * ap[1] + ac[2] * ap[2]
    if d1 <= 0.0 and d2 <= 0.0:
        return (ap[0] ** 2 + ap[1] ** 2 + ap[2] ** 2, 1.0, 0.0, 0.0)

    bp = (p[0] - b[0], p[1] - b[1], p[2] - b[2])
    d3 = ab[0] * bp[0] + ab[1] * bp[1] + ab[2] * bp[2]
    d4 = ac[0] * bp[0] + ac[1] * bp[1] + ac[2] * bp[2]
    if d3 >= 0.0 and d4 <= d3:
        return (bp[0] ** 2 + bp[1] ** 2 + bp[2] ** 2, 0.0, 1.0, 0.0)

    vc = d1 * d4 - d3 * d2
    if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
        v = d1 / (d1 - d3)
        q = (a[0] + v * ab[0], a[1] + v * ab[1], a[2] + v * ab[2])
        return ((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2, 1.0 - v, v, 0.0)

    cp = (p[0] - c[0], p[1] - c[1], p[2] - c[2])
    d5 = ab[0] * cp[0] + ab[1] * cp[1] + ab[2] * cp[2]
    d6 = ac[0] * cp[0] + ac[1] * cp[1] + ac[2] * cp[2]
    if d6 >= 0.0 and d5 <= d6:
        return (cp[0] ** 2 + cp[1] ** 2 + cp[2] ** 2, 0.0, 0.0, 1.0)

    vb = d5 * d2 - d1 * d6
    if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
        w = d2 / (d2 - d6)
        q = (a[0] + w * ac[0], a[1] + w * ac[1], a[2] + w * ac[2])
        return ((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2, 1.0 - w, 0.0, w)

    va = d3 * d6 - d5 * d4
    if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
        w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
        q = (b[0] + w * (c[0] - b[0]), b[1] + w * (c[1] - b[1]), b[2] + w * (c[2] - b[2]))
        return ((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2, 0.0, 1.0 - w, w)

    denom = 1.0 / max(va + vb + vc, 1e-18)
    v = vb * denom
    w = vc * denom
    u = 1.0 - v - w
    q = (u * a[0] + v * b[0] + w * c[0], u * a[1] + v * b[1] + w * c[1], u * a[2] + v * b[2] + w * c[2])
    return ((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2, u, v, w)


def _pin_floating_islands(alpha: list[float], travel: list[float], adj: dict[int, set[int]], pts: list[tuple[float, float, float]], pin_band_m: float = 0.015) -> None:
    unseen = set(adj)
    while unseen:
        start = unseen.pop()
        comp = {start}
        stack = [start]
        while stack:
            nb = adj[stack.pop()] & unseen
            unseen -= nb
            comp |= nb
            stack.extend(nb)
        if all(alpha[i] > 0.04 and travel[i] > 0.0 for i in comp):
            max_y = max(pts[i][1] for i in comp)
            pinned = False
            for i in comp:
                if pts[i][1] >= max_y - pin_band_m:
                    alpha[i] = 0.0
                    travel[i] = 0.0
                    pinned = True
            if not pinned:
                top_i = max(comp, key=lambda i: pts[i][1])
                alpha[top_i] = 0.0
                travel[top_i] = 0.0


def _norm_weights(j_raw: list[int], w_raw: list[float]) -> tuple[list[int], list[float]]:
    out_j = list(j_raw[:4]) + [0] * max(0, 4 - len(j_raw))
    out_w = [max(0.0, float(x)) for x in w_raw[:4]] + [0.0] * max(0, 4 - len(w_raw))
    total = sum(out_w)
    if total <= 0.0:
        return [0, 0, 0, 0], [1.0, 0.0, 0.0, 0.0]
    out_w = [round(x / total, 8) for x in out_w]
    return out_j, out_w


def _to_godot_pt(raw_ten_cm: tuple[float, float, float]) -> tuple[float, float, float]:
    # Vision cm (x, y, z) -> Godot Y-up metres (x, z, -y) * 0.01
    return (raw_ten_cm[0] * 0.01, raw_ten_cm[2] * 0.01, -raw_ten_cm[1] * 0.01)


def _hkt_to_godot_pt(hkt_m: tuple[float, float, float]) -> tuple[float, float, float]:
    # HKT Z-up metres (x, y, z) -> Godot Y-up metres (x, z, -y)
    return (hkt_m[0], hkt_m[2], -hkt_m[1])


def build_preset(num: int, oda: dict, hkt_cache: dict[str, dict]) -> None:
    char_id = f"ten_{num:02d}"
    pr = assembler.SHOWCASE_PRESETS[num - 1]
    cfg = dict(pr["cfg"], rigMode="oda")
    pv_skin = assembler.build_preview_json(cfg, original_skin=True)
    pv_col = assembler.build_preview_json(cfg, original_skin=False)

    rest_pts = [tuple(float(c) for c in b["pos"]) for b in pv_skin["skeleton"][:17]]
    poses = synthesize_oda_poses(oda, rest_pts)

    min_y = min(p["positions"][i + 1] for p in pv_skin["parts"] for i in range(0, len(p["positions"]), 3))
    if not (-0.01 <= min_y <= 0.01):
        print(f"  WARN {char_id} min_y={min_y:.5f}m (outside [-0.01, 0.01])")

    limits_by_stem: dict[str, list[dict]] = defaultdict(list)
    for col in pv_col.get("kawaiiColliders", []):
        stem = col.get("sourcePart", "")
        if stem:
            limits_by_stem[stem].append(_col_to_ue_limit(col))

    out_parts: list[dict] = []
    render_parts: dict[str, dict] = {}
    png_cache: dict[Path, str] = {}

    # Track cloth vs body ordering (hair, skirt, body)
    hkt_parts = []
    body_parts = []
    summary_parts = []

    for part in pv_skin["parts"]:
        stem = part["name"]
        raw_p = part["positions"]
        vcount = len(raw_p) // 3
        disp_pts = [(float(raw_p[3 * i]), float(raw_p[3 * i + 1]), float(raw_p[3 * i + 2])) for i in range(vcount)]
        raw_ix = [int(x) for x in part["indices"]]
        raw_uv = [float(x) for x in part["uvs"]]
        raw_j = part["joints"]
        raw_w = part["weights"]

        # Normalize per-vertex skin weights for render buffer
        norm_j: list[int] = []
        norm_w: list[float] = []
        for vi in range(vcount):
            jj, ww = _norm_weights(raw_j[4 * vi : 4 * vi + 4], raw_w[4 * vi : 4 * vi + 4])
            norm_j.extend(jj)
            norm_w.extend(ww)

        tex_url = part.get("texUrl", "")
        if not tex_url:
            raise RuntimeError(f"{char_id}/{stem}: missing texUrl")
        tex_path = FCS_DIR / tex_url.lstrip("/")
        if tex_path not in png_cache:
            png_cache[tex_path] = base64.b64encode(tex_path.read_bytes()).decode("ascii")

        render_entry = {
            "vertices": [round(x, 6) for x in raw_p],
            "uvs": [round(x, 6) for x in raw_uv],
            "indices": raw_ix,
            "joints": norm_j,
            "weights": norm_w,
            "texture_b64": png_cache[tex_path],
        }

        hkt_path = CLOTH_DIR / f"{stem}_Default.hkt"
        is_cloth = hkt_path.is_file()

        if not is_cloth:
            body_parts.append({
                "name": stem,
                "kind": "body",
                "indices": raw_ix,
                "joints": norm_j,
                "weights": norm_w,
                "vertices": [round(x, 6) for x in raw_p],
                "alpha": [0.0] * vcount,
                "travelCm": [0.0] * vcount,
            })
            render_parts[stem] = render_entry
            continue

        if stem not in hkt_cache:
            hkt_cache[stem] = parse_hkt_full(stem)
        hk = hkt_cache[stem]
        kind = "hair" if stem.startswith("F_Hair") else "skirt"

        # Original raw VisionModel vertex positions in metres (matching HKT space)
        vm = assembler.get_model(stem)
        if len(vm.positions) != vcount:
            raise RuntimeError(f"{char_id}/{stem}: VisionModel vertex count mismatch {len(vm.positions)} vs {vcount}")
        vm_m = [(p[0] * 0.01, p[1] * 0.01, p[2] * 0.01) for p in vm.positions]

        # Weld display mesh for cloth/transfer
        c_tris, _used, disp_to_gid, c_adj, c_groups = _weld_manifold(disp_pts, raw_ix, check_hinge=not hk["is_two_mesh"])
        # Map every raw unwelded vertex to the closest welded vertex in c_groups (for render_map)
        w_pts = [disp_pts[g[0]] for g in c_groups]
        w_orig_m = [vm_m[g[0]] for g in c_groups]
        w_grid, w_inv = _spatial_grid(w_pts, 0.005)
        render_map: list[int] = []
        max_weld_err = 0.0
        gid_to_compact = {old: new for new, old in enumerate(_used)}
        for vi in range(vcount):
            gid = disp_to_gid[vi]
            if gid in gid_to_compact:
                render_map.append(gid_to_compact[gid])
            else:
                ni, dist = _nearest_idx(disp_pts[vi], w_pts, w_grid, w_inv)
                max_weld_err = max(max_weld_err, dist)
                render_map.append(ni)
        render_entry["render_map"] = render_map

        # Build welded vertex joints & weights
        w_joints: list[int] = []
        w_weights: list[float] = []
        for g in c_groups:
            v0 = g[0]
            w_joints.extend(norm_j[4 * v0 : 4 * v0 + 4])
            w_weights.extend(norm_w[4 * v0 : 4 * v0 + 4])

        settings = json.loads(json.dumps(hk["settings"]))
        settings["limits"] = limits_by_stem.get(stem, [])
        if not settings["limits"]:
            raise RuntimeError(f"{char_id}/{stem}: missing HKT colliders")

        # Match raw display vertices to HKT display mesh
        dv_grid, dv_inv = _spatial_grid(hk["dv"], 0.01)
        d_match = [_nearest_idx(p, hk["dv"], dv_grid, dv_inv)[0] for p in vm_m]

        if not hk["is_two_mesh"]:
            # Single-mesh cloth: exact HKT fixed/sim/LocalRange per welded vertex
            alpha: list[float] = []
            travel_cm: list[float] = []
            for g in c_groups:
                has_fix = any(d_match[vi] in hk["sim_fix"] for vi in g)
                has_sim = any(d_match[vi] in hk["sim_sel"] for vi in g)
                if has_sim and not has_fix:
                    lr_vals = [hk["sim_lr_cm"][d_match[vi]] for vi in g if hk["sim_lr_cm"][d_match[vi]] > 0.0]
                    lr_v = min(lr_vals) if lr_vals else 0.0
                    if lr_v > 0.0:
                        alpha.append(1.0)
                        travel_cm.append(round(lr_v, 4))
                    else:
                        alpha.append(0.0)
                        travel_cm.append(0.0)
                else:
                    alpha.append(0.0)
                    travel_cm.append(0.0)
            _pin_floating_islands(alpha, travel_cm, c_adj, w_pts)
            mov_cnt = sum(1 for a, t in zip(alpha, travel_cm) if a > 0.04 and t > 0.0)
            if mov_cnt <= 0 or mov_cnt >= len(w_pts):
                raise RuntimeError(f"{char_id}/{stem}: invalid single-mesh moving count {mov_cnt}/{len(w_pts)}")
            part_out = {
                "name": stem,
                "kind": kind,
                "hkt": hk["file"],
                "indices": c_tris,
                "joints": w_joints,
                "weights": w_weights,
                "vertices": [round(c, 6) for pt in w_pts for c in pt],
                "alpha": alpha,
                "travelCm": travel_cm,
                "settings": settings,
            }
            summary_parts.append(f"{stem}(1m:{len(w_pts)}v/{mov_cnt}m,col={len(settings['limits'])},b={settings['bendStiffness']})")
        else:
            # Two-mesh cloth: display mesh + embedded original HKT SimMesh proxy
            # 1) Display alpha/travelCm (used for render transfer clamp & legacy links=false fallback)
            disp_alpha: list[float] = []
            max_proxy_lr = max(hk["sim_lr_cm"]) if hk["sim_lr_cm"] else 45.0
            disp_limit = max(60.0, max_proxy_lr * 1.5)
            disp_travel: list[float] = []
            for g in c_groups:
                has_fix = any(d_match[vi] in hk["disp_fix"] for vi in g)
                has_sim = any(d_match[vi] in hk["disp_sim"] for vi in g)
                if has_sim and not has_fix:
                    disp_alpha.append(1.0)
                    disp_travel.append(round(disp_limit, 4))
                else:
                    disp_alpha.append(0.0)
                    disp_travel.append(0.0)
            _pin_floating_islands(disp_alpha, disp_travel, c_adj, w_pts)
            # Re-enable display vertices that are truly dynamic in HKT for proxy transfer?
            # Wait: floating islands on HKT display mesh (e.g. hair strands detached from scalp)
            # ARE meant to move with the SimMesh proxy! Keep disp_dyn for proxy render_travel,
            # while disp_alpha pins floating islands ONLY for links=false fallback.
            proxy_render_travel: list[float] = []
            for g in c_groups:
                has_fix = any(d_match[vi] in hk["disp_fix"] for vi in g)
                has_sim = any(d_match[vi] in hk["disp_sim"] for vi in g)
                proxy_render_travel.append(round(disp_limit, 4) if (has_sim and not has_fix) else 0.0)

            # 2) Weld original HKT SimMesh
            s_tris, _s_used, _s_map, s_adj, s_groups = _weld_manifold(hk["sv"], hk["sidx"], check_hinge=True)
            sv_w = [hk["sv"][g[0]] for g in s_groups]
            s_alpha: list[float] = []
            s_travel: list[float] = []
            for g in s_groups:
                has_fix = any(si in hk["sim_fix"] for si in g)
                has_sim = any(si in hk["sim_sel"] for si in g)
                if has_sim and not has_fix:
                    lr_vals = [hk["sim_lr_cm"][si] for si in g if hk["sim_lr_cm"][si] > 0.0]
                    lr_v = min(lr_vals) if lr_vals else 0.0
                    if lr_v > 0.0:
                        s_alpha.append(1.0)
                        s_travel.append(round(lr_v, 4))
                    else:
                        s_alpha.append(0.0)
                        s_travel.append(0.0)
                else:
                    s_alpha.append(0.0)
                    s_travel.append(0.0)
            _pin_floating_islands(s_alpha, s_travel, s_adj, [_hkt_to_godot_pt(p) for p in sv_w])
            s_mov = sum(1 for a, t in zip(s_alpha, s_travel) if a > 0.04 and t > 0.0)
            if s_mov <= 0 or s_mov >= len(sv_w):
                raise RuntimeError(f"{char_id}/{stem}: invalid proxy moving count {s_mov}/{len(sv_w)}")

            # 3) Deform welded HKT SimMesh into preset's ODA pose & transfer 4-bone skin weights
            #    using 4-NN inverse-distance interpolation from (original display -> ODA deformed display)
            disp_orig_g = [_hkt_to_godot_pt(p) for p in vm_m]
            disp_def_g = disp_pts
            proxy_verts: list[tuple[float, float, float]] = []
            proxy_joints: list[int] = []
            proxy_weights: list[float] = []
            for sp in sv_w:
                sp_g = _hkt_to_godot_pt(sp)
                # 4 nearest display vertices in raw HKT/Vision space
                dists = [
                    ((sp[0] - op[0]) ** 2 + (sp[1] - op[1]) ** 2 + (sp[2] - op[2]) ** 2, di)
                    for di, op in enumerate(vm_m)
                ]
                dists.sort(key=lambda x: x[0])
                top4 = dists[:4]
                inv_w = [1.0 / max(d2, 1e-12) for d2, _ in top4]
                wsum = sum(inv_w)
                inv_w = [iw / wsum for iw in inv_w]
                dx = dy = dz = 0.0
                inf: dict[int, float] = defaultdict(float)
                for (_, di), fw in zip(top4, inv_w):
                    dx += (disp_def_g[di][0] - disp_orig_g[di][0]) * fw
                    dy += (disp_def_g[di][1] - disp_orig_g[di][1]) * fw
                    dz += (disp_def_g[di][2] - disp_orig_g[di][2]) * fw
                    for slot in range(4):
                        b_idx = norm_j[4 * di + slot]
                        b_wt = norm_w[4 * di + slot]
                        if b_wt > 0.0:
                            inf[b_idx] += b_wt * fw
                proxy_verts.append((sp_g[0] + dx, sp_g[1] + dy, sp_g[2] + dz))
                top_b = sorted(inf.items(), key=lambda kv: -kv[1])[:4]
                jj, ww = _norm_weights([b for b, _ in top_b], [w for _, w in top_b])
                proxy_joints.extend(jj)
                proxy_weights.extend(ww)

            # 4) Smooth triangle-barycentric attachment from welded display mesh -> SimMesh triangles
            s_tri_pts = [
                (sv_w[s_tris[t]], sv_w[s_tris[t + 1]], sv_w[s_tris[t + 2]], s_tris[t], s_tris[t + 1], s_tris[t + 2])
                for t in range(0, len(s_tris), 3)
            ]
            att_ids: list[int] = []
            att_inf: list[float] = []
            max_att_d = 0.0
            for wi, r_trav in enumerate(proxy_render_travel):
                if r_trav <= 0.0:
                    att_ids.extend([0, 0, 0])
                    att_inf.extend([1.0, 0.0, 0.0])
                    continue
                q = w_orig_m[wi]
                best_d2 = float("inf")
                best_t = (0, 0, 0)
                best_w = (1.0, 0.0, 0.0)
                for a, b, c, ia, ib, ic in s_tri_pts:
                    d2, u, v, w = _closest_point_bary(q, a, b, c)
                    if d2 < best_d2:
                        best_d2 = d2
                        best_t = (ia, ib, ic)
                        best_w = (u, v, w)
                max_att_d = max(max_att_d, math.sqrt(best_d2))
                s_w = best_w[0] + best_w[1] + best_w[2]
                bw = [max(0.0, x) / s_w for x in best_w]
                att_ids.extend(best_t)
                att_inf.extend([round(x, 7) for x in bw])

            # Ensure exact sum==1.0 after rounding
            for wi in range(len(w_pts)):
                s_chk = att_inf[3 * wi] + att_inf[3 * wi + 1] + att_inf[3 * wi + 2]
                if abs(s_chk - 1.0) > 1e-6:
                    att_inf[3 * wi] = round(att_inf[3 * wi] + (1.0 - s_chk), 7)

            part_out = {
                "name": stem,
                "kind": kind,
                "hkt": hk["file"],
                "indices": c_tris,
                "joints": w_joints,
                "weights": w_weights,
                "vertices": [round(c, 6) for pt in w_pts for c in pt],
                "alpha": disp_alpha,
                "travelCm": proxy_render_travel,
                "settings": settings,
                "proxy": {
                    "vertices": [round(c, 6) for pt in proxy_verts for c in pt],
                    "indices": s_tris,
                    "joints": proxy_joints,
                    "weights": proxy_weights,
                    "travelCm": s_travel,
                    "ids": att_ids,
                    "influence": att_inf,
                },
            }
            summary_parts.append(f"{stem}(2m:{len(sv_w)}p/{s_mov}m->d{len(w_pts)}v,att={max_att_d*100:.1f}cm,col={len(settings['limits'])},b={settings['bendStiffness']})")

        hkt_parts.append(part_out)
        render_parts[stem] = render_entry

    # Order: hair cloth -> skirt/dress cloth -> body
    hkt_parts.sort(key=lambda p: 0 if p["kind"] == "hair" else 1)
    out_parts = hkt_parts + body_parts

    ten_doc = {
        "version": 1,
        "name": char_id.upper(),
        "presetId": pr["id"],
        "title": pr["title"],
        "bones": [b["name"] for b in oda["bones"]],
        "rest": [round(c, 7) for pt in rest_pts for c in pt],
        "poses": poses,
        "parts": out_parts,
    }

    LOCAL_DIR.mkdir(parents=True, exist_ok=True)
    ten_path = LOCAL_DIR / f"{char_id}.json"
    render_path = LOCAL_DIR / f"{char_id}.render.json"
    ten_path.write_text(json.dumps(ten_doc, separators=(",", ":"), allow_nan=False), encoding="utf-8")
    render_path.write_text(json.dumps({"name": char_id.upper(), "parts": render_parts}, separators=(",", ":")), encoding="utf-8")

    print(
        f"OK {char_id} ({pr['id']:22s}) "
        f"json={ten_path.stat().st_size:>8d}B render={render_path.stat().st_size:>8d}B "
        f"min_y={min_y:+.4f}m parts={', '.join(summary_parts)}"
    )


def main() -> None:
    oda = json.loads((FCS_DIR / "oda_rig_motions.json").read_text(encoding="utf-8"))
    hkt_cache: dict[str, dict] = {}
    for num in PRESET_NUMS:
        build_preset(num, oda, hkt_cache)
    print(f"BUILT {len(PRESET_NUMS)} TEN HKT presets -> {LOCAL_DIR}")


if __name__ == "__main__":
    main()
