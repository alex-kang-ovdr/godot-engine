"""Blender 4.3 EEVEE Next Cartoon Guide runtime baker, node-group builder, compositor, and NumPy LUT post-processor.

Provides 1:1 math parity with the Godot 4.7.2 shaders:
- mmd_cartoon_mesh_baker.gd
- mmd_toon_core.gdshaderinc
- mmd_outline.gdshader
- mmd_toon_composite.gdshader
- mmd_inverse_lut.gd
"""
import math

import bpy
import numpy as np
from mathutils import Vector

WELD_SCALE = 5000.0
ACES_WHITE = 0.78107134
AWP_CROSSOVER = 0.18
LUT_SIZE = 33

FT_PRESETS = {
    0: dict(ft_skin=False, ft_nmode=0, ft_nblend=0.0, ft_back=0.35, ft_pitch=0.0, ft_smooth=False, ft_soft=0.14, ft_mouth=0.0, ft_sss=0.0, ft_fshw=1.0, ft_omask=False),
    1: dict(ft_skin=True, ft_nmode=1, ft_nblend=0.78, ft_back=0.35, ft_pitch=0.60, ft_smooth=True, ft_soft=0.14, ft_mouth=0.12, ft_sss=0.14, ft_fshw=0.85, ft_omask=True),
    2: dict(ft_skin=True, ft_nmode=3, ft_nblend=0.85, ft_back=0.35, ft_pitch=0.75, ft_smooth=True, ft_soft=0.16, ft_mouth=0.14, ft_sss=0.12, ft_fshw=0.80, ft_omask=True),
    3: dict(ft_skin=True, ft_nmode=2, ft_nblend=0.72, ft_back=0.30, ft_pitch=0.50, ft_smooth=True, ft_soft=0.18, ft_mouth=0.10, ft_sss=0.22, ft_fshw=0.85, ft_omask=True),
}

_LUT_CACHE = {}


def _smoothstep_np(edge0, edge1, x):
    t = np.clip((x - edge0) / np.maximum(edge1 - edge0, 1e-5), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def is_face_entry(entry: dict, mat_name: str, surface_name: str = "") -> bool:
    if bool(entry.get("use_alpha", False)):
        return False
    if str(entry.get("role", "")).lower() == "face":
        return True
    combined = f"{entry.get('orig_name', '')} {mat_name} {surface_name}".lower()
    for ex in (
        "blush", "脸红", "cheek", "face01", "eye", "lash", "brow", "mouth", "morth",
        "tongue", "teeth", "lens", "neck", "body", "hair", "cloth",
        "眼", "睫", "唇", "嘴", "舌", "齿", "牙", "腮红", "高光",
    ):
        if ex in combined:
            return False
    for inc in ("face", "脸", "颜", "顔"):
        if inc in combined:
            return True
    return False


def is_hair_entry(entry: dict, mat_name: str, surface_name: str = "") -> bool:
    if bool(entry.get("use_alpha", False)):
        return False
    if str(entry.get("role", "")).lower() == "hair":
        return True
    combined = f"{entry.get('orig_name', '')} {mat_name} {surface_name}".lower()
    for ex in ("eye", "face", "lash", "brow", "body", "cloth", "dress", "skirt", "ribbon", "bow", "hat", "flower", "headband"):
        if ex in combined:
            return False
    for inc in ("hair", "髪", "发", "髮", "發", "bang", "pony", "tail", "braid", "ahoge", "twintail"):
        if inc in combined:
            return True
    return False


def is_eye_or_detail_entry(entry: dict, mat_name: str, surface_name: str = "") -> bool:
    combined = f"{entry.get('orig_name', '')} {mat_name} {surface_name}".lower()
    for inc in (
        "eye", "iris", "pupil", "lash", "brow", "mouth", "morth", "tongue", "teeth",
        "blush", "lens", "highlight", "cheek", "瞳", "目", "眉", "まつ毛", "口", "歯",
        "脸红", "眼", "睫", "唇", "嘴", "舌", "齿", "牙", "腮红", "高光",
    ):
        if inc in combined:
            return True
    return False


def compute_part_id(entry: dict, mat_name: str, is_face: bool, is_hair: bool, is_eye: bool, counters: dict) -> float:
    if is_face or is_eye:
        return 0.12
    combined = f"{entry.get('orig_name', '')} {mat_name}".lower()
    if bool(entry.get("is_skin", False)) or any(k in combined for k in ("skin", "body", "neck", "arm", "leg")):
        return 0.18
    if is_hair:
        hi = int(counters.get("hair", 0))
        counters["hair"] = hi + 1
        return 0.34 + float(hi % 4) * 0.05
    if any(k in combined for k in (
        "ribbon", "bow", "collar", "flower", "gem", "jewel", "metal", "gold", "silver",
        "ring", "brooch", "ornament", "hat", "cape", "tie", "acc", "decor", "star", "crown", "earring", "clip",
    )):
        ai = int(counters.get("acc", 0))
        counters["acc"] = ai + 1
        return 0.80 + float(ai % 4) * 0.05
    ci = int(counters.get("cloth", 0))
    counters["cloth"] = ci + 1
    return 0.54 + float(ci % 5) * 0.06


def estimate_face_and_hair_bounds(meshes: list, mesh_slot_roles: dict):
    """Estimate rest world-space face ellipsoid pivot/radii and hair center in Blender Z-up coordinates."""
    best_vol = -1.0
    face_pivot_w = np.array([0.0, 0.0, 1.45], dtype=np.float32)
    face_radii_w = np.array([0.09, 0.07, 0.10], dtype=np.float32)
    hair_min = None
    hair_max = None

    for obj in meshes:
        mesh = obj.data
        nv = len(mesh.vertices)
        np_polys = len(mesh.polygons)
        if nv == 0 or np_polys == 0:
            continue
        roles = mesh_slot_roles.get(obj, {})
        face_idxs = {si for si, r in roles.items() if r["is_face"]}
        hair_idxs = {si for si, r in roles.items() if r["is_hair"]}
        if not face_idxs and not hair_idxs:
            continue

        cos = np.empty(nv * 3, dtype=np.float32)
        mesh.vertices.foreach_get("co", cos)
        cos = cos.reshape(-1, 3)
        mw = np.array(obj.matrix_world, dtype=np.float32)
        wcos = cos @ mw[:3, :3].T + mw[:3, 3]

        mat_ids = np.empty(np_polys, dtype=np.int32)
        mesh.polygons.foreach_get("material_index", mat_ids)
        l_totals = np.empty(np_polys, dtype=np.int32)
        l_starts = np.empty(np_polys, dtype=np.int32)
        mesh.polygons.foreach_get("loop_total", l_totals)
        mesh.polygons.foreach_get("loop_start", l_starts)
        nl = len(mesh.loops)
        loop_v = np.empty(nl, dtype=np.int32)
        mesh.loops.foreach_get("vertex_index", loop_v)
        poly_of_loop = np.repeat(np.arange(np_polys, dtype=np.int32), l_totals)
        loop_mat = mat_ids[poly_of_loop]

        for si in face_idxs:
            mask = loop_mat == si
            if not np.any(mask):
                continue
            pts = wcos[loop_v[mask]]
            pmin = pts.min(axis=0)
            pmax = pts.max(axis=0)
            sz = pmax - pmin
            vol = float(sz[0] * sz[1] * sz[2])
            if vol > best_vol:
                best_vol = vol
                face_pivot_w = (pmin + pmax) * 0.5
                face_radii_w = np.maximum(sz * 0.5, 0.005)

        if hair_idxs:
            hmask = np.isin(loop_mat, list(hair_idxs))
            if np.any(hmask):
                pts = wcos[loop_v[hmask]]
                pmin = pts.min(axis=0)
                pmax = pts.max(axis=0)
                hair_min = pmin if hair_min is None else np.minimum(hair_min, pmin)
                hair_max = pmax if hair_max is None else np.maximum(hair_max, pmax)

    if hair_min is not None and hair_max is not None:
        hair_center_w = (hair_min + hair_max) * 0.5
    else:
        hair_center_w = face_pivot_w + np.array([0.0, 0.0, 0.05], dtype=np.float32)

    return face_pivot_w, face_radii_w, hair_center_w, (best_vol > 0.0)


def estimate_pelvis_pivot_blender(arms: list, meshes: list, face_pivot_w: np.ndarray, face_radii_w: np.ndarray, has_face: bool) -> Vector:
    """Resolve pelvis pivot in Blender world space (bone exact -> substring -> static spine-pelvis fallback)."""
    cands = ("pelvis", "hips", "hip", "lowerbody", "下半身", "腰", "骨盆", "盆骨")
    for cand in cands:
        for arm in arms:
            for pb in arm.pose.bones:
                if pb.name.lower() == cand:
                    return arm.matrix_world @ pb.head
    for cand in cands:
        for arm in arms:
            for pb in arm.pose.bones:
                if cand in pb.name.lower():
                    return arm.matrix_world @ pb.head

    # Static-mesh fallback matching mmd_studio_viewer.gd
    wmin = None
    wmax = None
    for obj in meshes:
        mesh = obj.data
        nv = len(mesh.vertices)
        if nv == 0:
            continue
        cos = np.empty(nv * 3, dtype=np.float32)
        mesh.vertices.foreach_get("co", cos)
        cos = cos.reshape(-1, 3)
        mw = np.array(obj.matrix_world, dtype=np.float32)
        wcos = cos @ mw[:3, :3].T + mw[:3, 3]
        omin = wcos.min(axis=0)
        omax = wcos.max(axis=0)
        wmin = omin if wmin is None else np.minimum(wmin, omin)
        wmax = omax if wmax is None else np.maximum(wmax, omax)

    if wmin is None or wmax is None:
        return Vector((0.0, 0.0, 0.85))
    pz = float(wmin[2] + 0.54 * (wmax[2] - wmin[2]))
    if has_face:
        return Vector((float(face_pivot_w[0]), float(face_pivot_w[1] + face_radii_w[1] * 0.35), pz))
    cx = float(0.5 * (wmin[0] + wmax[0]))
    cy = float(0.5 * (wmin[1] + wmax[1]))
    return Vector((cx, cy, pz))


def _write_corner_float_color(mesh, name: str, rgba_arr: np.ndarray) -> None:
    attr = mesh.color_attributes.get(name)
    if attr is None:
        attr = mesh.color_attributes.new(name=name, type="FLOAT_COLOR", domain="CORNER")
    attr.data.foreach_set("color", np.ascontiguousarray(rgba_arr, dtype=np.float32).ravel())


def _safe_normalize_rows(vecs: np.ndarray, fallback: np.ndarray) -> np.ndarray:
    lens = np.linalg.norm(vecs, axis=1, keepdims=True)
    good = lens[:, 0] > 1e-6
    out = np.empty_like(vecs, dtype=np.float32)
    out[good] = vecs[good] / lens[good]
    if fallback.ndim == 1:
        out[~good] = fallback
    else:
        out[~good] = fallback[~good]
    return out


def bake_mesh_cartoon_attributes(obj, slot_roles: dict, face_pivot_w: np.ndarray, face_radii_w: np.ndarray, hair_center_w: np.ndarray) -> dict:
    """Bake per-corner Cartoon Guide attributes directly onto mesh.color_attributes.

    Returns per-vertex arrays for shadow-free outline extrusion:
    smooth_normals_local, raw_normals_local, mouth_keep_v, is_face_v, is_eye_v.
    """
    mesh = obj.data
    nv = len(mesh.vertices)
    np_polys = len(mesh.polygons)
    nl = len(mesh.loops)
    if nv == 0 or np_polys == 0 or nl == 0:
        return {}

    cos = np.empty(nv * 3, dtype=np.float32)
    mesh.vertices.foreach_get("co", cos)
    cos = cos.reshape(-1, 3)

    v_norms = np.empty(nv * 3, dtype=np.float32)
    mesh.vertices.foreach_get("normal", v_norms)
    v_norms = v_norms.reshape(-1, 3)

    loop_v = np.empty(nl, dtype=np.int32)
    mesh.loops.foreach_get("vertex_index", loop_v)

    l_totals = np.empty(np_polys, dtype=np.int32)
    mesh.polygons.foreach_get("loop_total", l_totals)
    mat_ids = np.empty(np_polys, dtype=np.int32)
    mesh.polygons.foreach_get("material_index", mat_ids)
    poly_of_loop = np.repeat(np.arange(np_polys, dtype=np.int32), l_totals)
    loop_mat = mat_ids[poly_of_loop]

    # Quantized position weld matching mmd_cartoon_mesh_baker.gd (WELD_SCALE = 5000)
    qkeys = np.round(cos * WELD_SCALE).astype(np.int64)
    _, inv_weld = np.unique(qkeys, axis=0, return_inverse=True)
    inv_weld = inv_weld.astype(np.int32)
    num_welds = int(inv_weld.max()) + 1 if nv > 0 else 0

    # Triangulate indices in NumPy (fan per polygon)
    mesh.calc_loop_triangles()
    nt = len(mesh.loop_triangles)
    tri_l = np.empty(nt * 3, dtype=np.int32)
    mesh.loop_triangles.foreach_get("loops", tri_l)
    tri_l = tri_l.reshape(-1, 3)
    tri_v = loop_v[tri_l]

    p0 = cos[tri_v[:, 0]]
    p1 = cos[tri_v[:, 1]]
    p2 = cos[tri_v[:, 2]]
    cross_n = np.cross(p1 - p0, p2 - p0)
    fn_len = np.linalg.norm(cross_n, axis=1)
    valid_tri = fn_len > 1e-8
    tri_v_val = tri_v[valid_tri]
    cross_val = cross_n[valid_tri]
    len_val = fn_len[valid_tri]
    fn_unit = cross_val / len_val[:, None]

    # Area-weighted welded smooth normals + coherence
    w0 = inv_weld[tri_v_val[:, 0]]
    w1 = inv_weld[tri_v_val[:, 1]]
    w2 = inv_weld[tri_v_val[:, 2]]
    weld_norm_acc = np.zeros((num_welds, 3), dtype=np.float32)
    weld_area_acc = np.zeros(num_welds, dtype=np.float32)
    for wc in (w0, w1, w2):
        np.add.at(weld_norm_acc, wc, cross_val)
        np.add.at(weld_area_acc, wc, len_val)
    acc_len = np.linalg.norm(weld_norm_acc, axis=1)
    smooth_w = np.zeros((num_welds, 3), dtype=np.float32)
    good_w = acc_len > 1e-7
    smooth_w[good_w] = weld_norm_acc[good_w] / acc_len[good_w, None]
    smooth_coh = acc_len / np.maximum(weld_area_acc, 1e-7)

    # Weld centroid position for concavity AO
    weld_pos_acc = np.zeros((num_welds, 3), dtype=np.float32)
    weld_pos_cnt = np.zeros(num_welds, dtype=np.int32)
    np.add.at(weld_pos_acc, inv_weld, cos)
    np.add.at(weld_pos_cnt, inv_weld, 1)
    weld_pos = weld_pos_acc / np.maximum(weld_pos_cnt[:, None], 1)

    # Sharp crease detection via dihedral edge dot product < 0.50 (matches Godot baker)
    ea = np.concatenate([w0, w1, w2])
    eb = np.concatenate([w1, w2, w0])
    efn = np.concatenate([fn_unit, fn_unit, fn_unit], axis=0)
    non_deg = ea != eb
    ea, eb, efn = ea[non_deg], eb[non_deg], efn[non_deg]
    lo = np.minimum(ea, eb)
    hi = np.maximum(ea, eb)
    edge_keys = lo.astype(np.int64) * max(num_welds, 1) + hi.astype(np.int64)
    order = np.argsort(edge_keys)
    sk = edge_keys[order]
    slo = lo[order]
    shi = hi[order]
    sfn = efn[order]

    first_mask = np.empty(len(sk), dtype=bool)
    first_mask[0] = True
    if len(sk) > 1:
        first_mask[1:] = sk[1:] != sk[:-1]
    u_lo = slo[first_mask]
    u_hi = shi[first_mask]

    df_vals = np.ones(num_welds, dtype=np.float32)
    if len(sk) > 1:
        same_prev = sk[1:] == sk[:-1]
        if np.any(same_prev):
            dots = np.sum(sfn[1:][same_prev] * sfn[:-1][same_prev], axis=1)
            crease_m = dots < 0.50
            if np.any(crease_m):
                df_vals[slo[1:][same_prev][crease_m]] = 0.0
                df_vals[shi[1:][same_prev][crease_m]] = 0.0

    # 1 relaxation sweep (+0.55) matching Godot baker
    next_df = df_vals.copy()
    np.minimum.at(next_df, u_lo, df_vals[u_hi] + 0.55)
    np.minimum.at(next_df, u_hi, df_vals[u_lo] + 0.55)
    df_vals = np.clip(next_df, 0.0, 1.0)

    # Concavity AO on unique edges
    dvec = weld_pos[u_hi] - weld_pos[u_lo]
    dlen = np.linalg.norm(dvec, axis=1)
    vd = dlen > 1e-7
    conc_sum = np.zeros(num_welds, dtype=np.float32)
    conc_cnt = np.zeros(num_welds, dtype=np.int32)
    if np.any(vd):
        du = dvec[vd] / dlen[vd, None]
        ua = u_lo[vd]
        ub = u_hi[vd]
        np.add.at(conc_sum, ua, np.maximum(0.0, np.sum(du * smooth_w[ua], axis=1)))
        np.add.at(conc_cnt, ua, 1)
        np.add.at(conc_sum, ub, np.maximum(0.0, np.sum((-du) * smooth_w[ub], axis=1)))
        np.add.at(conc_cnt, ub, 1)
    avg_conc = conc_sum / np.maximum(conc_cnt, 1)
    cavity_ao_w = np.clip(1.0 - avg_conc * 2.4, 0.08, 1.0).astype(np.float32)

    # Coherence-guarded smooth normals per vertex (in object local space)
    raw_n_v = _safe_normalize_rows(v_norms, np.array([0.0, 0.0, 1.0], dtype=np.float32))
    sn_v = smooth_w[inv_weld]
    coh_v = smooth_coh[inv_weld]
    sn_len_sq = np.sum(sn_v * sn_v, axis=1)
    dots_n = np.sum(sn_v * raw_n_v, axis=1)
    fallback_m = (coh_v < 0.35) | (sn_len_sq < 0.5) | (dots_n < 0.20)
    sn_v[fallback_m] = raw_n_v[fallback_m]

    # World-space offset converted to Godot axes: godot(x, y, z) = blender(x, z, -y)
    mw = np.array(obj.matrix_world, dtype=np.float32)
    rot_w = mw[:3, :3]
    # Inverse rotation (robust against uniform/non-uniform scale)
    inv_rot_w = np.linalg.inv(rot_w)
    wcos = cos @ rot_w.T + mw[:3, 3]
    rel_b = wcos - face_pivot_w[None, :]
    rel_g = np.stack([rel_b[:, 0], rel_b[:, 2], -rel_b[:, 1]], axis=1)
    rad_g = np.maximum(np.array([face_radii_w[0], face_radii_w[2], face_radii_w[1]], dtype=np.float32), 0.005)
    nc = rel_g / rad_g[None, :]

    rlen = np.linalg.norm(rel_g, axis=1)
    fwd_d = np.where(rlen > 1e-4, rel_g[:, 2] / np.maximum(rlen, 1e-4), 1.0)
    w_fwd = _smoothstep_np(-0.05, 0.25, fwd_d)
    w_ear = 1.0 - _smoothstep_np(0.82, 1.08, np.abs(nc[:, 0]))
    w_neck = _smoothstep_np(-1.08, -0.78, nc[:, 1])
    fw_v = np.clip(w_fwd * w_ear * w_neck, 0.0, 1.0).astype(np.float32)

    # Mouth lift mask (exact mirror of mmd_toon_core.gdshaderinc lines 283-286)
    md = (nc - np.array([0.0, -0.58, 0.62], dtype=np.float32)[None, :]) / np.array([0.36, 0.28, 0.55], dtype=np.float32)[None, :]
    mouth_mask_v = (np.exp(-np.sum(md * md, axis=1) * 1.6) * _smoothstep_np(0.15, 0.45, nc[:, 2])).astype(np.float32)

    # Mouth outline suppress mask (exact mirror of mmd_outline.gdshader lines 36-40)
    mx = 1.0 - _smoothstep_np(0.22, 0.34, np.abs(nc[:, 0]))
    my = _smoothstep_np(-0.84, -0.76, nc[:, 1]) * (1.0 - _smoothstep_np(-0.26, -0.16, nc[:, 1]))
    mz = _smoothstep_np(0.18, 0.35, nc[:, 2])
    mouth_keep_v = (1.0 - mx * my * mz).astype(np.float32)

    # Build per-slot lookup tables
    max_slot = max(int(loop_mat.max()), len(obj.material_slots) - 1, 0)
    slot_is_face = np.zeros(max_slot + 1, dtype=np.float32)
    slot_is_hair = np.zeros(max_slot + 1, dtype=np.float32)
    slot_is_eye = np.zeros(max_slot + 1, dtype=np.float32)
    slot_part_id = np.full(max_slot + 1, 0.50, dtype=np.float32)
    any_face = False
    any_hair = False
    for si, role in slot_roles.items():
        if si <= max_slot:
            if role["is_face"]:
                slot_is_face[si] = 1.0
                any_face = True
            if role["is_hair"]:
                slot_is_hair[si] = 1.0
                any_hair = True
            if role["is_eye"]:
                slot_is_eye[si] = 1.0
            slot_part_id[si] = float(role["part_id"])

    l_is_face = slot_is_face[loop_mat]
    l_is_hair = slot_is_hair[loop_mat]
    l_part_id = slot_part_id[loop_mat]
    l_weld = inv_weld[loop_v]

    cg_data = np.empty((nl, 4), dtype=np.float32)
    cg_data[:, 0] = cavity_ao_w[l_weld]
    cg_data[:, 1] = fw_v[loop_v] * l_is_face
    cg_data[:, 2] = df_vals[l_weld]
    cg_data[:, 3] = l_part_id
    _write_corner_float_color(mesh, "CG_DATA", cg_data)

    cg_extra = np.empty((nl, 4), dtype=np.float32)
    cg_extra[:, 0] = mouth_mask_v[loop_v] * l_is_face
    cg_extra[:, 1] = mouth_keep_v[loop_v]
    cg_extra[:, 2] = l_is_face
    cg_extra[:, 3] = l_is_hair
    _write_corner_float_color(mesh, "CG_EXTRA", cg_extra)

    def pack_world_dir_to_corner(dirs_w: np.ndarray, name: str):
        dirs_l = _safe_normalize_rows(dirs_w @ inv_rot_w.T, np.array([0.0, -1.0, 0.0], dtype=np.float32))
        packed = np.empty((nl, 4), dtype=np.float32)
        packed[:, :3] = dirs_l[loop_v] * 0.5 + 0.5
        packed[:, 3] = 1.0
        _write_corner_float_color(mesh, name, packed)

    # Pre-bake 4 stylized face normal modes in local space (packed 0..1) so CharTurntable rotates them natively
    if any_face:
        fwd_g = np.array([0.0, 0.0, 1.0], dtype=np.float32)
        d_ell = rel_g + fwd_g[None, :] * (rad_g[2] * 0.35)
        r2_ell = rad_g * rad_g * np.array([1.15 * 1.15, 1.15 * 1.15, 1.35 * 1.35], dtype=np.float32)
        n_ell_g = _safe_normalize_rows(d_ell / np.maximum(r2_ell[None, :], 1e-5), fwd_g)
        n_ell_b = np.stack([n_ell_g[:, 0], -n_ell_g[:, 2], n_ell_g[:, 1]], axis=1)
        pack_world_dir_to_corner(n_ell_b, "CG_FN_ELL")

        d_sph = rel_g + fwd_g[None, :] * (rad_g[2] * 0.30)
        n_sph_g = _safe_normalize_rows(d_sph, fwd_g)
        n_sph_b = np.stack([n_sph_g[:, 0], -n_sph_g[:, 2], n_sph_g[:, 1]], axis=1)
        pack_world_dir_to_corner(n_sph_b, "CG_FN_SPH")

        d_cyl = rel_g + fwd_g[None, :] * (rad_g[2] * 0.35)
        n_cyl_g = _safe_normalize_rows(np.stack([d_cyl[:, 0], d_cyl[:, 1] * 0.08, d_cyl[:, 2]], axis=1), fwd_g)
        n_cyl_b = np.stack([n_cyl_g[:, 0], -n_cyl_g[:, 2], n_cyl_g[:, 1]], axis=1)
        pack_world_dir_to_corner(n_cyl_b, "CG_FN_CYL")

        n_fwd_b = np.tile(np.array([0.0, -1.0, 0.0], dtype=np.float32), (nv, 1))
        pack_world_dir_to_corner(n_fwd_b, "CG_FN_FWD")

    # Pre-bake hair strand tangent directions (Mode 0 = head-ellipsoid downward, Mode 1 = raw UV bitangent)
    if any_hair:
        rel_h_b = wcos - hair_center_w[None, :]
        rel_h_g = np.stack([rel_h_b[:, 0], rel_h_b[:, 2], -rel_h_b[:, 1]], axis=1)
        ell_raw = rel_h_g / np.array([1.0, 1.15, 1.0], dtype=np.float32)[None, :]
        raw_n_w_g = np.stack([(raw_n_v @ rot_w.T)[:, 0], (raw_n_v @ rot_w.T)[:, 2], -(raw_n_v @ rot_w.T)[:, 1]], axis=1)
        ell_n = _safe_normalize_rows(ell_raw, raw_n_w_g)
        down_g = np.array([0.0, -1.0, 0.0], dtype=np.float32)
        dot_dn = np.sum(down_g[None, :] * ell_n, axis=1, keepdims=True)
        proj = down_g[None, :] - dot_dn * ell_n
        plen_sq = np.sum(proj * proj, axis=1)
        bad_p = plen_sq < 1e-4
        if np.any(bad_p):
            c1 = np.cross(ell_n[bad_p], np.array([1.0, 0.0, 0.0], dtype=np.float32))
            c1_sq = np.sum(c1 * c1, axis=1)
            c2 = np.cross(ell_n[bad_p], np.array([0.0, 0.0, 1.0], dtype=np.float32))
            proj[bad_p] = np.where((c1_sq < 1e-4)[:, None], c2, c1)
        t0_g = _safe_normalize_rows(proj, down_g)
        t0_b = np.stack([t0_g[:, 0], -t0_g[:, 2], t0_g[:, 1]], axis=1)
        pack_world_dir_to_corner(t0_b, "CG_HAIR_T0")

        # Mode 1: Raw UV bitangent (dP/dv) accumulated per vertex
        t1_l = np.zeros((nv, 3), dtype=np.float32)
        uv_layer = mesh.uv_layers.active
        if uv_layer is not None and len(uv_layer.data) == nl and nt > 0:
            uvs = np.empty(nl * 2, dtype=np.float32)
            uv_layer.data.foreach_get("uv", uvs)
            uvs = uvs.reshape(-1, 2)
            uv0 = uvs[tri_l[:, 0]]
            uv1 = uvs[tri_l[:, 1]]
            uv2 = uvs[tri_l[:, 2]]
            du1 = uv1[:, 0] - uv0[:, 0]
            dv1 = uv1[:, 1] - uv0[:, 1]
            du2 = uv2[:, 0] - uv0[:, 0]
            dv2 = uv2[:, 1] - uv0[:, 1]
            det = du1 * dv2 - du2 * dv1
            good_uv = np.abs(det) > 1e-8
            if np.any(good_uv):
                inv_d = 1.0 / det[good_uv, None]
                dp1 = p1[good_uv] - p0[good_uv]
                dp2 = p2[good_uv] - p0[good_uv]
                # dP/dv = (-du2 * dp1 + du1 * dp2) / det
                bitan = (-du2[good_uv, None] * dp1 + du1[good_uv, None] * dp2) * inv_d
                tvg = tri_v[good_uv]
                np.add.at(t1_l, tvg[:, 0], bitan)
                np.add.at(t1_l, tvg[:, 1], bitan)
                np.add.at(t1_l, tvg[:, 2], bitan)
        fallback_t1 = np.cross(raw_n_v, np.array([0.0, 0.0, 1.0], dtype=np.float32))
        fallback_t1 = _safe_normalize_rows(fallback_t1, np.array([0.0, 0.0, 1.0], dtype=np.float32))
        t1_l = _safe_normalize_rows(t1_l, fallback_t1)
        packed_t1 = np.empty((nl, 4), dtype=np.float32)
        packed_t1[:, :3] = t1_l[loop_v] * 0.5 + 0.5
        packed_t1[:, 3] = 1.0
        _write_corner_float_color(mesh, "CG_HAIR_T1", packed_t1)

    # Mark per-vertex flags for outline mesh (face/eye/mouth_keep)
    is_face_v = np.zeros(nv, dtype=np.float32)
    is_eye_v = np.zeros(nv, dtype=np.float32)
    np.maximum.at(is_face_v, loop_v, l_is_face)
    np.maximum.at(is_eye_v, loop_v, slot_is_eye[loop_mat])

    return {
        "smooth_normals_local": sn_v,
        "raw_normals_local": raw_n_v,
        "mouth_keep_v": mouth_keep_v,
        "is_face_v": is_face_v,
        "is_eye_v": is_eye_v,
        "any_face": any_face,
        "any_hair": any_hair,
    }


def _new_group(name: str):
    old = bpy.data.node_groups.get(name)
    if old is not None:
        bpy.data.node_groups.remove(old, do_unlink=True)
    ng = bpy.data.node_groups.new(name, "ShaderNodeTree")
    gi = ng.nodes.new("NodeGroupInput")
    go = ng.nodes.new("NodeGroupOutput")
    return ng, gi, go


def _sock(ng, name: str, in_out: str, stype: str, default=None):
    s = ng.interface.new_socket(name=name, in_out=in_out, socket_type=stype)
    if default is not None and hasattr(s, "default_value"):
        s.default_value = default
    return s


def _build_math(nt, op: str, a=None, b=None, c=None, clamp: bool = False):
    n = nt.nodes.new("ShaderNodeMath")
    n.operation = op
    n.use_clamp = clamp
    if a is not None:
        if isinstance(a, (int, float)):
            n.inputs[0].default_value = float(a)
        else:
            nt.links.new(a, n.inputs[0])
    if b is not None:
        if isinstance(b, (int, float)):
            n.inputs[1].default_value = float(b)
        else:
            nt.links.new(b, n.inputs[1])
    if c is not None:
        if isinstance(c, (int, float)):
            n.inputs[2].default_value = float(c)
        else:
            nt.links.new(c, n.inputs[2])
    return n.outputs["Value"]


def _build_vec(nt, op: str, a=None, b=None, scale=None):
    n = nt.nodes.new("ShaderNodeVectorMath")
    n.operation = op
    if a is not None:
        if isinstance(a, (tuple, list)):
            n.inputs[0].default_value = (float(a[0]), float(a[1]), float(a[2]))
        else:
            nt.links.new(a, n.inputs[0])
    if b is not None:
        if isinstance(b, (tuple, list)):
            n.inputs[1].default_value = (float(b[0]), float(b[1]), float(b[2]))
        else:
            nt.links.new(b, n.inputs[1])
    if scale is not None:
        if isinstance(scale, (int, float)):
            n.inputs["Scale"].default_value = float(scale)
        else:
            nt.links.new(scale, n.inputs["Scale"])
    return n


def _build_map_range(nt, val, fmin, fmax, tmin=0.0, tmax=1.0, smooth: bool = False, clamp: bool = True):
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.interpolation_type = "SMOOTHSTEP" if smooth else "LINEAR"
    mr.clamp = clamp
    if isinstance(val, (int, float)):
        mr.inputs["Value"].default_value = float(val)
    else:
        nt.links.new(val, mr.inputs["Value"])
    for key, v in (("From Min", fmin), ("From Max", fmax), ("To Min", tmin), ("To Max", tmax)):
        if isinstance(v, (int, float)):
            mr.inputs[key].default_value = float(v)
        else:
            nt.links.new(v, mr.inputs[key])
    return mr.outputs["Result"]


def _build_mix_rgba(nt, fac, a, b, blend: str = "MIX", clamp: bool = False):
    mx = nt.nodes.new("ShaderNodeMix")
    mx.data_type = "RGBA"
    mx.blend_type = blend
    mx.clamp_result = clamp
    if isinstance(fac, (int, float)):
        mx.inputs[0].default_value = float(fac)
    else:
        nt.links.new(fac, mx.inputs[0])
    if isinstance(a, (tuple, list)):
        mx.inputs[6].default_value = (float(a[0]), float(a[1]), float(a[2]), 1.0)
    else:
        nt.links.new(a, mx.inputs[6])
    if isinstance(b, (tuple, list)):
        mx.inputs[7].default_value = (float(b[0]), float(b[1]), float(b[2]), 1.0)
    else:
        nt.links.new(b, mx.inputs[7])
    return mx.outputs[2]


def ensure_cartoon_node_groups() -> dict:
    """Create shared reusable Blender 4.3 shader node groups for all Cartoon Guide effects."""
    groups = {}

    # 1) MMD_ShadowLift
    ng, gi, go = _new_group("MMD_ShadowLift")
    nt = ng
    _sock(ng, "ShadowCol", "INPUT", "NodeSocketColor", (0.5, 0.5, 0.5, 1.0))
    _sock(ng, "BaseCol", "INPUT", "NodeSocketColor", (1.0, 1.0, 1.0, 1.0))
    _sock(ng, "Lift", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "Out", "OUTPUT", "NodeSocketColor")
    b_scaled = _build_vec(nt, "SCALE", gi.outputs["BaseCol"], scale=0.45).outputs["Vector"]
    b_floor = _build_vec(nt, "ADD", b_scaled, (0.08, 0.08, 0.08)).outputs["Vector"]
    lifted = _build_vec(nt, "MAXIMUM", gi.outputs["ShadowCol"], b_floor).outputs["Vector"]
    res = _build_mix_rgba(nt, gi.outputs["Lift"], gi.outputs["ShadowCol"], lifted, "MIX")
    nt.links.new(res, go.inputs["Out"])
    groups["shadow_lift"] = ng

    # 2) MMD_HiGuard
    ng, gi, go = _new_group("MMD_HiGuard")
    nt = ng
    _sock(ng, "Color", "INPUT", "NodeSocketColor", (1.0, 1.0, 1.0, 1.0))
    _sock(ng, "Enabled", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "Out", "OUTPUT", "NodeSocketColor")
    c_sub = _build_vec(nt, "SUBTRACT", gi.outputs["Color"], (0.88, 0.88, 0.88)).outputs["Vector"]
    over = _build_vec(nt, "MAXIMUM", c_sub, (0.0, 0.0, 0.0)).outputs["Vector"]
    base_c = _build_vec(nt, "MINIMUM", gi.outputs["Color"], (0.88, 0.88, 0.88)).outputs["Vector"]
    denom = _build_vec(nt, "ADD", _build_vec(nt, "SCALE", over, scale=2.4).outputs["Vector"], (1.0, 1.0, 1.0)).outputs["Vector"]
    comp = _build_vec(nt, "DIVIDE", over, denom).outputs["Vector"]
    guarded = _build_vec(nt, "ADD", base_c, comp).outputs["Vector"]
    res = _build_mix_rgba(nt, gi.outputs["Enabled"], gi.outputs["Color"], guarded, "MIX")
    nt.links.new(res, go.inputs["Out"])
    groups["hi_guard"] = ng

    # 3) MMD_FxMask (matches mmd_toon_core.gdshaderinc lines 156-169)
    ng, gi, go = _new_group("MMD_FxMask")
    nt = ng
    _sock(ng, "BaseCol", "INPUT", "NodeSocketColor", (0.5, 0.5, 0.5, 1.0))
    _sock(ng, "Mode", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "Thresh", "INPUT", "NodeSocketFloat", 0.05)
    _sock(ng, "Skip", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "Mask", "OUTPUT", "NodeSocketFloat")
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(gi.outputs["BaseCol"], sep.inputs["Color"])
    r, g, b = sep.outputs["Red"], sep.outputs["Green"], sep.outputs["Blue"]
    th = gi.outputs["Thresh"]
    m0 = _build_map_range(nt, _build_math(nt, "SUBTRACT", b, g), th, _build_math(nt, "ADD", th, 0.18), 0.0, 1.0, smooth=True)
    max_c = _build_math(nt, "MAXIMUM", r, _build_math(nt, "MAXIMUM", g, b))
    min_c = _build_math(nt, "MINIMUM", r, _build_math(nt, "MINIMUM", g, b))
    chroma = _build_math(nt, "SUBTRACT", max_c, min_c)
    m1 = _build_math(
        nt,
        "MULTIPLY",
        _build_map_range(nt, chroma, _build_math(nt, "ADD", th, 0.12), _build_math(nt, "ADD", th, 0.35), 0.0, 1.0, smooth=True),
        _build_map_range(nt, max_c, 0.10, 0.28, 0.0, 1.0, smooth=True),
    )
    warm = _build_math(nt, "SUBTRACT", r, b)
    m2 = _build_math(
        nt,
        "MULTIPLY",
        _build_map_range(nt, warm, _build_math(nt, "ADD", th, 0.10), _build_math(nt, "ADD", th, 0.32), 0.0, 1.0, smooth=True),
        _build_map_range(nt, g, 0.18, 0.38, 0.0, 1.0, smooth=True),
    )
    is_m1 = _build_math(nt, "LESS_THAN", _build_math(nt, "ABSOLUTE", _build_math(nt, "SUBTRACT", gi.outputs["Mode"], 1.0)), 0.4)
    is_m2 = _build_math(nt, "GREATER_THAN", gi.outputs["Mode"], 1.5)
    mix01 = _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", m0, _build_math(nt, "SUBTRACT", 1.0, is_m1)), _build_math(nt, "MULTIPLY", m1, is_m1))
    msel = _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", mix01, _build_math(nt, "SUBTRACT", 1.0, is_m2)), _build_math(nt, "MULTIPLY", m2, is_m2))
    out_m = _build_math(nt, "MULTIPLY", msel, _build_math(nt, "SUBTRACT", 1.0, gi.outputs["Skip"]), clamp=True)
    nt.links.new(out_m, go.inputs["Mask"])
    groups["fx_mask"] = ng

    # 4) MMD_MultiToneCel (exact 2/3/4-tone cel ramp + face smoothstep)
    ng, gi, go = _new_group("MMD_MultiToneCel")
    nt = ng
    _sock(ng, "BwRamp", "INPUT", "NodeSocketFloat", 0.5)
    _sock(ng, "BaseCol", "INPUT", "NodeSocketColor", (1.0, 1.0, 1.0, 1.0))
    _sock(ng, "ShadowCol", "INPUT", "NodeSocketColor", (0.7, 0.7, 0.8, 1.0))
    _sock(ng, "RampLo", "INPUT", "NodeSocketFloat", 0.44)
    _sock(ng, "RampHi", "INPUT", "NodeSocketFloat", 0.49)
    _sock(ng, "CelTones", "INPUT", "NodeSocketFloat", 2.0)
    _sock(ng, "CelMid", "INPUT", "NodeSocketFloat", 0.34)
    _sock(ng, "CelDeep", "INPUT", "NodeSocketFloat", 0.72)
    _sock(ng, "SmoothMode", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "CelCol", "OUTPUT", "NodeSocketColor")
    _sock(ng, "CelFac", "OUTPUT", "NodeSocketFloat")

    bw = gi.outputs["BwRamp"]
    base_c = gi.outputs["BaseCol"]
    sh_c = gi.outputs["ShadowCol"]
    rlo = gi.outputs["RampLo"]
    rhi = gi.outputs["RampHi"]
    fac_lin = _build_map_range(nt, bw, rlo, rhi, 0.0, 1.0, smooth=False, clamp=True)
    fac_sm = _build_map_range(nt, bw, rlo, rhi, 0.0, 1.0, smooth=True, clamp=True)
    cel_fac = _build_math(
        nt,
        "ADD",
        _build_math(nt, "MULTIPLY", fac_lin, _build_math(nt, "SUBTRACT", 1.0, gi.outputs["SmoothMode"])),
        _build_math(nt, "MULTIPLY", fac_sm, gi.outputs["SmoothMode"]),
        clamp=True,
    )
    deep_mid = _build_math(nt, "MULTIPLY", gi.outputs["CelMid"], rlo)
    deep_t = _build_map_range(nt, bw, _build_math(nt, "SUBTRACT", deep_mid, 0.02), _build_math(nt, "ADD", deep_mid, 0.02), 0.0, 1.0, smooth=True)
    sh_deep = _build_vec(nt, "SCALE", sh_c, scale=gi.outputs["CelDeep"]).outputs["Vector"]
    sh_band = _build_mix_rgba(nt, deep_t, sh_deep, sh_c, "MIX")
    col_2 = _build_mix_rgba(nt, cel_fac, sh_c, base_c, "MIX")
    col_3 = _build_mix_rgba(nt, cel_fac, sh_band, base_c, "MIX")
    hi_pos = _build_math(nt, "MINIMUM", 0.95, _build_math(nt, "ADD", rhi, 0.24))
    hi_t = _build_map_range(nt, bw, _build_math(nt, "SUBTRACT", hi_pos, 0.025), _build_math(nt, "ADD", hi_pos, 0.025), 0.0, 1.0, smooth=True)
    lit_mid = _build_mix_rgba(nt, 0.74, sh_c, base_c, "MIX")
    lit_hi = _build_vec(nt, "SCALE", base_c, scale=1.04).outputs["Vector"]
    lit_band = _build_mix_rgba(nt, hi_t, lit_mid, lit_hi, "MIX")
    col_4 = _build_mix_rgba(nt, cel_fac, sh_band, lit_band, "MIX")
    is_t3 = _build_math(nt, "GREATER_THAN", gi.outputs["CelTones"], 2.5)
    is_t4 = _build_math(nt, "GREATER_THAN", gi.outputs["CelTones"], 3.5)
    col_23 = _build_mix_rgba(nt, is_t3, col_2, col_3, "MIX")
    col_out = _build_mix_rgba(nt, is_t4, col_23, col_4, "MIX")
    nt.links.new(col_out, go.inputs["CelCol"])
    nt.links.new(cel_fac, go.inputs["CelFac"])
    groups["cel"] = ng

    # 5) MMD_Halftone (exact circular dots / crosshatch / stripes using Window UV * Res)
    ng, gi, go = _new_group("MMD_Halftone")
    nt = ng
    _sock(ng, "CelCol", "INPUT", "NodeSocketColor", (0.8, 0.8, 0.8, 1.0))
    _sock(ng, "BwRamp", "INPUT", "NodeSocketFloat", 0.5)
    _sock(ng, "WindowUV", "INPUT", "NodeSocketVector", (0.5, 0.5, 0.0))
    _sock(ng, "ResX", "INPUT", "NodeSocketFloat", 900.0)
    _sock(ng, "ResY", "INPUT", "NodeSocketFloat", 900.0)
    _sock(ng, "Mode", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "Pitch", "INPUT", "NodeSocketFloat", 10.0)
    _sock(ng, "Strength", "INPUT", "NodeSocketFloat", 0.78)
    _sock(ng, "Lo", "INPUT", "NodeSocketFloat", 0.16)
    _sock(ng, "Hi", "INPUT", "NodeSocketFloat", 0.72)
    _sock(ng, "Skip", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "Out", "OUTPUT", "NodeSocketColor")

    sep_w = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(gi.outputs["WindowUV"], sep_w.inputs["Vector"])
    pitch = _build_math(nt, "MAXIMUM", gi.outputs["Pitch"], 2.0)
    px = _build_math(nt, "DIVIDE", _build_math(nt, "MULTIPLY", sep_w.outputs["X"], gi.outputs["ResX"]), pitch)
    py = _build_math(nt, "DIVIDE", _build_math(nt, "MULTIPLY", sep_w.outputs["Y"], gi.outputs["ResY"]), pitch)

    # shade = (1 - smoothstep(lo, max(hi, lo + 0.05), bw)) * 0.75
    hi_eff = _build_math(nt, "MAXIMUM", gi.outputs["Hi"], _build_math(nt, "ADD", gi.outputs["Lo"], 0.05))
    shade = _build_math(
        nt,
        "MULTIPLY",
        _build_math(nt, "SUBTRACT", 1.0, _build_map_range(nt, gi.outputs["BwRamp"], gi.outputs["Lo"], hi_eff, 0.0, 1.0, smooth=True)),
        0.75,
        clamp=True,
    )

    # Rotated stripe coords q = (p.x+p.y, p.x-p.y) * 0.70710678
    qx = _build_math(nt, "MULTIPLY", _build_math(nt, "ADD", px, py), 0.70710678)
    qy = _build_math(nt, "MULTIPLY", _build_math(nt, "SUBTRACT", px, py), 0.70710678)
    sx = _build_math(nt, "MULTIPLY", _build_math(nt, "ABSOLUTE", _build_math(nt, "SUBTRACT", _build_math(nt, "FRACT", qx), 0.5)), 2.0)
    sy = _build_math(nt, "MULTIPLY", _build_math(nt, "ABSOLUTE", _build_math(nt, "SUBTRACT", _build_math(nt, "FRACT", qy), 0.5)), 2.0)
    aa_line = _build_math(nt, "DIVIDE", 1.0, pitch)
    aa_dot = _build_math(nt, "DIVIDE", 0.5, pitch)

    # Mode 3: Stripes
    ink_stripe = _build_math(nt, "SUBTRACT", 1.0, _build_map_range(nt, sx, _build_math(nt, "SUBTRACT", shade, aa_line), _build_math(nt, "ADD", shade, aa_line), 0.0, 1.0, smooth=True))
    # Mode 2: Crosshatch
    d_cross = _build_math(nt, "MINIMUM", sx, sy)
    lim_cross = _build_math(nt, "SUBTRACT", 1.0, _build_math(nt, "SQRT", _build_math(nt, "MAXIMUM", _build_math(nt, "SUBTRACT", 1.0, shade), 0.0)))
    ink_cross = _build_math(nt, "SUBTRACT", 1.0, _build_map_range(nt, d_cross, _build_math(nt, "SUBTRACT", lim_cross, aa_line), _build_math(nt, "ADD", lim_cross, aa_line), 0.0, 1.0, smooth=True))
    # Mode 1: Circular dots
    dx = _build_math(nt, "ABSOLUTE", _build_math(nt, "SUBTRACT", _build_math(nt, "FRACT", px), 0.5))
    dy = _build_math(nt, "ABSOLUTE", _build_math(nt, "SUBTRACT", _build_math(nt, "FRACT", py), 0.5))
    r_lo = _build_math(nt, "SQRT", _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", dx, dx), _build_math(nt, "MULTIPLY", dy, dy)))
    ndx = _build_math(nt, "SUBTRACT", 0.5, dx)
    ndy = _build_math(nt, "SUBTRACT", 0.5, dy)
    r_hi = _build_math(nt, "MULTIPLY", -1.0, _build_math(nt, "SQRT", _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", ndx, ndx), _build_math(nt, "MULTIPLY", ndy, ndy))))
    l_lo = _build_math(nt, "SQRT", _build_math(nt, "MAXIMUM", _build_math(nt, "DIVIDE", shade, 3.14159265), 0.0))
    l_hi = _build_math(nt, "MULTIPLY", -1.0, _build_math(nt, "SQRT", _build_math(nt, "MAXIMUM", _build_math(nt, "DIVIDE", _build_math(nt, "SUBTRACT", 1.0, shade), 3.14159265), 0.0)))
    use_hi = _build_math(nt, "GREATER_THAN", shade, 0.5)
    d_dot = _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", r_lo, _build_math(nt, "SUBTRACT", 1.0, use_hi)), _build_math(nt, "MULTIPLY", r_hi, use_hi))
    lim_dot = _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", l_lo, _build_math(nt, "SUBTRACT", 1.0, use_hi)), _build_math(nt, "MULTIPLY", l_hi, use_hi))
    ink_dot = _build_math(nt, "SUBTRACT", 1.0, _build_map_range(nt, d_dot, _build_math(nt, "SUBTRACT", lim_dot, aa_dot), _build_math(nt, "ADD", lim_dot, aa_dot), 0.0, 1.0, smooth=True))

    is_m1 = _build_math(nt, "LESS_THAN", _build_math(nt, "ABSOLUTE", _build_math(nt, "SUBTRACT", gi.outputs["Mode"], 1.0)), 0.4)
    is_m2 = _build_math(nt, "LESS_THAN", _build_math(nt, "ABSOLUTE", _build_math(nt, "SUBTRACT", gi.outputs["Mode"], 2.0)), 0.4)
    is_on = _build_math(nt, "GREATER_THAN", gi.outputs["Mode"], 0.5)
    cov_23 = _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", ink_stripe, _build_math(nt, "SUBTRACT", 1.0, is_m2)), _build_math(nt, "MULTIPLY", ink_cross, is_m2))
    cov_all = _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", cov_23, _build_math(nt, "SUBTRACT", 1.0, is_m1)), _build_math(nt, "MULTIPLY", ink_dot, is_m1))
    cov_clamped = _build_math(nt, "MULTIPLY", cov_all, _build_math(nt, "GREATER_THAN", shade, 0.001), clamp=True)
    fac = _build_math(nt, "MULTIPLY", _build_math(nt, "MULTIPLY", cov_clamped, gi.outputs["Strength"]), _build_math(nt, "MULTIPLY", is_on, _build_math(nt, "SUBTRACT", 1.0, gi.outputs["Skip"])), clamp=True)
    tinted = _build_vec(nt, "MULTIPLY", gi.outputs["CelCol"], (0.16, 0.09, 0.25)).outputs["Vector"]
    nt.links.new(_build_mix_rgba(nt, fac, gi.outputs["CelCol"], tinted, "MIX"), go.inputs["Out"])
    groups["halftone"] = ng

    # 6) MMD_HairGloss (Kajiya-Kay anisotropic gloss band)
    ng, gi, go = _new_group("MMD_HairGloss")
    nt = ng
    _sock(ng, "T0Packed", "INPUT", "NodeSocketColor", (0.5, 0.5, 0.0, 1.0))
    _sock(ng, "T1Packed", "INPUT", "NodeSocketColor", (0.5, 0.5, 0.0, 1.0))
    _sock(ng, "Mode", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "NormalW", "INPUT", "NodeSocketVector", (0.0, -1.0, 0.0))
    _sock(ng, "ViewW", "INPUT", "NodeSocketVector", (0.0, -1.0, 0.0))
    _sock(ng, "UV", "INPUT", "NodeSocketVector", (0.0, 0.0, 0.0))
    _sock(ng, "BaseCol", "INPUT", "NodeSocketColor", (0.5, 0.5, 0.5, 1.0))
    _sock(ng, "KeyDirW", "INPUT", "NodeSocketVector", (0.4, -0.6, 0.6))
    _sock(ng, "Enabled", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "Strength", "INPUT", "NodeSocketFloat", 0.65)
    _sock(ng, "Shift", "INPUT", "NodeSocketFloat", -0.10)
    _sock(ng, "Exp", "INPUT", "NodeSocketFloat", 68.0)
    _sock(ng, "ToonStep", "INPUT", "NodeSocketFloat", 1.0)
    _sock(ng, "SpecCol", "OUTPUT", "NodeSocketColor")
    _sock(ng, "StrandVis", "OUTPUT", "NodeSocketColor")

    def unpack_to_world(packed_sock):
        dec = _build_vec(nt, "SUBTRACT", _build_vec(nt, "SCALE", packed_sock, scale=2.0).outputs["Vector"], (1.0, 1.0, 1.0)).outputs["Vector"]
        vt = nt.nodes.new("ShaderNodeVectorTransform")
        vt.vector_type = "VECTOR"
        vt.convert_from = "OBJECT"
        vt.convert_to = "WORLD"
        nt.links.new(dec, vt.inputs["Vector"])
        return _build_vec(nt, "NORMALIZE", vt.outputs["Vector"]).outputs["Vector"]

    t0_w = unpack_to_world(gi.outputs["T0Packed"])
    t1_w = unpack_to_world(gi.outputs["T1Packed"])
    mx_t = nt.nodes.new("ShaderNodeMix")
    mx_t.data_type = "VECTOR"
    nt.links.new(gi.outputs["Mode"], mx_t.inputs[0])
    nt.links.new(t0_w, mx_t.inputs[4])
    nt.links.new(t1_w, mx_t.inputs[5])
    t_dir = _build_vec(nt, "NORMALIZE", mx_t.outputs[1]).outputs["Vector"]

    # View-space strand color for Diag 5
    vt_cam = nt.nodes.new("ShaderNodeVectorTransform")
    vt_cam.vector_type = "VECTOR"
    vt_cam.convert_from = "WORLD"
    vt_cam.convert_to = "CAMERA"
    nt.links.new(t_dir, vt_cam.inputs["Vector"])
    t_vis_n = _build_vec(nt, "NORMALIZE", vt_cam.outputs["Vector"]).outputs["Vector"]
    t_vis = _build_vec(nt, "ADD", _build_vec(nt, "SCALE", t_vis_n, scale=0.5).outputs["Vector"], (0.5, 0.5, 0.5)).outputs["Vector"]
    nt.links.new(t_vis, go.inputs["StrandVis"])

    sep_uv = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(gi.outputs["UV"], sep_uv.inputs["Vector"])
    jit = _build_math(
        nt,
        "MULTIPLY",
        _build_math(
            nt,
            "ADD",
            _build_math(nt, "MULTIPLY", _build_math(nt, "SINE", _build_math(nt, "MULTIPLY", sep_uv.outputs["X"], 130.0)), 0.5),
            _build_math(nt, "MULTIPLY", _build_math(nt, "COSINE", _build_math(nt, "MULTIPLY", sep_uv.outputs["X"], 210.0)), 0.5),
        ),
        0.04,
    )
    eff_shift = _build_math(nt, "ADD", gi.outputs["Shift"], jit)
    n_w = _build_vec(nt, "NORMALIZE", gi.outputs["NormalW"]).outputs["Vector"]
    v_w = _build_vec(nt, "NORMALIZE", gi.outputs["ViewW"]).outputs["Vector"]
    l_w = _build_vec(nt, "NORMALIZE", gi.outputs["KeyDirW"]).outputs["Vector"]
    h_w = _build_vec(nt, "NORMALIZE", _build_vec(nt, "ADD", v_w, l_w).outputs["Vector"]).outputs["Vector"]
    t_shift = _build_vec(nt, "NORMALIZE", _build_vec(nt, "ADD", t_dir, _build_vec(nt, "SCALE", n_w, scale=eff_shift).outputs["Vector"]).outputs["Vector"]).outputs["Vector"]
    tdoth = _build_vec(nt, "DOT_PRODUCT", t_shift, h_w).outputs["Value"]
    sin_th = _build_math(nt, "SQRT", _build_math(nt, "MAXIMUM", _build_math(nt, "SUBTRACT", 1.0, _build_math(nt, "MULTIPLY", tdoth, tdoth)), 0.0))
    gloss_raw = _build_math(nt, "POWER", sin_th, gi.outputs["Exp"])
    gloss_step = _build_map_range(nt, gloss_raw, 0.28, 0.42, 0.0, 1.0, smooth=True)
    gloss = _build_math(
        nt,
        "ADD",
        _build_math(nt, "MULTIPLY", gloss_raw, _build_math(nt, "SUBTRACT", 1.0, gi.outputs["ToonStep"])),
        _build_math(nt, "MULTIPLY", gloss_step, gi.outputs["ToonStep"]),
    )
    l_mask = _build_map_range(nt, _build_vec(nt, "DOT_PRODUCT", n_w, l_w).outputs["Value"], -0.15, 0.35, 0.0, 1.0, smooth=True)
    tint_b = _build_vec(nt, "ADD", gi.outputs["BaseCol"], (0.35, 0.35, 0.35)).outputs["Vector"]
    spec_tint = _build_mix_rgba(nt, 0.35, (1.0, 0.96, 0.92), tint_b, "MIX")
    amp = _build_math(nt, "MULTIPLY", _build_math(nt, "MULTIPLY", _build_math(nt, "MULTIPLY", gloss, gi.outputs["Strength"]), l_mask), _build_math(nt, "MULTIPLY", 0.55, gi.outputs["Enabled"]))
    nt.links.new(_build_vec(nt, "SCALE", spec_tint, scale=amp).outputs["Vector"], go.inputs["SpecCol"])
    groups["hair_gloss"] = ng

    # 7) MMD_FaceNormal (unpacked local normals transformed OBJECT -> WORLD for CharTurntable compatibility)
    ng, gi, go = _new_group("MMD_FaceNormal")
    nt = ng
    _sock(ng, "MeshNormalW", "INPUT", "NodeSocketVector", (0.0, -1.0, 0.0))
    _sock(ng, "FnEll", "INPUT", "NodeSocketColor", (0.5, 0.0, 0.5, 1.0))
    _sock(ng, "FnSph", "INPUT", "NodeSocketColor", (0.5, 0.0, 0.5, 1.0))
    _sock(ng, "FnCyl", "INPUT", "NodeSocketColor", (0.5, 0.0, 0.5, 1.0))
    _sock(ng, "FnFwd", "INPUT", "NodeSocketColor", (0.5, 0.0, 0.5, 1.0))
    _sock(ng, "FnVreg", "INPUT", "NodeSocketColor", (0.5, 0.0, 0.5, 1.0))
    _sock(ng, "W1", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "W2", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "W3", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "W4", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "W5", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "Blend", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "FaceWeight", "INPUT", "NodeSocketFloat", 1.0)
    _sock(ng, "UseFW", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "FwFalloff", "INPUT", "NodeSocketFloat", 1.0)
    _sock(ng, "OutNormalW", "OUTPUT", "NodeSocketVector")

    def dec_vec(s):
        return _build_vec(nt, "SUBTRACT", _build_vec(nt, "SCALE", s, scale=2.0).outputs["Vector"], (1.0, 1.0, 1.0)).outputs["Vector"]

    acc = _build_vec(nt, "SCALE", dec_vec(gi.outputs["FnEll"]), scale=gi.outputs["W1"]).outputs["Vector"]
    acc = _build_vec(nt, "ADD", acc, _build_vec(nt, "SCALE", dec_vec(gi.outputs["FnSph"]), scale=gi.outputs["W2"]).outputs["Vector"]).outputs["Vector"]
    acc = _build_vec(nt, "ADD", acc, _build_vec(nt, "SCALE", dec_vec(gi.outputs["FnCyl"]), scale=gi.outputs["W3"]).outputs["Vector"]).outputs["Vector"]
    acc = _build_vec(nt, "ADD", acc, _build_vec(nt, "SCALE", dec_vec(gi.outputs["FnFwd"]), scale=gi.outputs["W4"]).outputs["Vector"]).outputs["Vector"]
    acc = _build_vec(nt, "ADD", acc, _build_vec(nt, "SCALE", dec_vec(gi.outputs["FnVreg"]), scale=gi.outputs["W5"]).outputs["Vector"]).outputs["Vector"]
    acc = _build_vec(nt, "ADD", acc, (0.0, -0.0001, 0.0)).outputs["Vector"]
    vt_fn = nt.nodes.new("ShaderNodeVectorTransform")
    vt_fn.vector_type = "NORMAL"
    vt_fn.convert_from = "OBJECT"
    vt_fn.convert_to = "WORLD"
    nt.links.new(acc, vt_fn.inputs["Vector"])
    pn_w = _build_vec(nt, "NORMALIZE", vt_fn.outputs["Vector"]).outputs["Vector"]

    fw_pow = _build_math(nt, "POWER", _build_math(nt, "MAXIMUM", gi.outputs["FaceWeight"], 0.0001), gi.outputs["FwFalloff"], clamp=True)
    fw_mask = _build_math(nt, "ADD", _build_math(nt, "SUBTRACT", 1.0, gi.outputs["UseFW"]), _build_math(nt, "MULTIPLY", fw_pow, gi.outputs["UseFW"]))
    w_sum = _build_math(nt, "ADD", _build_math(nt, "ADD", _build_math(nt, "ADD", gi.outputs["W1"], gi.outputs["W2"]), _build_math(nt, "ADD", gi.outputs["W3"], gi.outputs["W4"])), gi.outputs["W5"])
    has_mode = _build_math(nt, "GREATER_THAN", w_sum, 0.5)
    eff_b = _build_math(nt, "MULTIPLY", _build_math(nt, "MULTIPLY", gi.outputs["Blend"], fw_mask), has_mode, clamp=True)
    mx_n = nt.nodes.new("ShaderNodeMix")
    mx_n.data_type = "VECTOR"
    nt.links.new(eff_b, mx_n.inputs[0])
    nt.links.new(gi.outputs["MeshNormalW"], mx_n.inputs[4])
    nt.links.new(pn_w, mx_n.inputs[5])
    nt.links.new(_build_vec(nt, "NORMALIZE", mx_n.outputs[1]).outputs["Vector"], go.inputs["OutNormalW"])
    groups["face_normal"] = ng

    # 8) MMD_FaceBwAdjust (exact EEVEE BW when Active=0; stylized normal/pitch/shadow_w/mouth_lift when Active=1)
    ng, gi, go = _new_group("MMD_FaceBwAdjust")
    nt = ng
    _sock(ng, "BwEevee", "INPUT", "NodeSocketFloat", 0.5)
    _sock(ng, "MeshNormalW", "INPUT", "NodeSocketVector", (0.0, -1.0, 0.0))
    _sock(ng, "ShadeNormalW", "INPUT", "NodeSocketVector", (0.0, -1.0, 0.0))
    _sock(ng, "KeyDirRaw", "INPUT", "NodeSocketVector", (0.4, -0.6, 0.6))
    _sock(ng, "KeyDirFlat", "INPUT", "NodeSocketVector", (0.4, -0.6, 0.6))
    _sock(ng, "FillDir", "INPUT", "NodeSocketVector", (-0.5, 0.7, 0.4))
    _sock(ng, "KeyLuma", "INPUT", "NodeSocketFloat", 0.94)
    _sock(ng, "FillLuma", "INPUT", "NodeSocketFloat", 0.18)
    _sock(ng, "WorldLuma", "INPUT", "NodeSocketFloat", 0.12)
    _sock(ng, "ShadowWeight", "INPUT", "NodeSocketFloat", 1.0)
    _sock(ng, "MouthMask", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "MouthLift", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "Active", "INPUT", "NodeSocketFloat", 0.0)
    _sock(ng, "OutBw", "OUTPUT", "NodeSocketFloat")

    n_mesh = _build_vec(nt, "NORMALIZE", gi.outputs["MeshNormalW"]).outputs["Vector"]
    n_sh = _build_vec(nt, "NORMALIZE", gi.outputs["ShadeNormalW"]).outputs["Vector"]
    l_raw = _build_vec(nt, "NORMALIZE", gi.outputs["KeyDirRaw"]).outputs["Vector"]
    l_flat = _build_vec(nt, "NORMALIZE", gi.outputs["KeyDirFlat"]).outputs["Vector"]
    l_fill = _build_vec(nt, "NORMALIZE", gi.outputs["FillDir"]).outputs["Vector"]
    k_lum = gi.outputs["KeyLuma"]
    f_lum = gi.outputs["FillLuma"]
    w_lum = gi.outputs["WorldLuma"]

    ndotl_m = _build_math(nt, "MAXIMUM", _build_vec(nt, "DOT_PRODUCT", n_mesh, l_raw).outputs["Value"], 0.0)
    ndotl_mf = _build_math(nt, "MAXIMUM", _build_vec(nt, "DOT_PRODUCT", n_mesh, l_fill).outputs["Value"], 0.0)
    denom = _build_math(nt, "MULTIPLY", k_lum, ndotl_m)
    raw_att = _build_math(
        nt,
        "DIVIDE",
        _build_math(nt, "SUBTRACT", gi.outputs["BwEevee"], _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", f_lum, ndotl_mf), w_lum)),
        _build_math(nt, "MAXIMUM", denom, 0.005),
        clamp=True,
    )
    valid_m = _build_map_range(nt, ndotl_m, 0.01, 0.08, 0.0, 1.0, smooth=True)
    att_est = _build_math(nt, "ADD", _build_math(nt, "SUBTRACT", 1.0, valid_m), _build_math(nt, "MULTIPLY", raw_att, valid_m), clamp=True)
    eff_att = _build_math(nt, "ADD", _build_math(nt, "SUBTRACT", 1.0, gi.outputs["ShadowWeight"]), _build_math(nt, "MULTIPLY", att_est, gi.outputs["ShadowWeight"]))

    ndotl_sf = _build_math(nt, "MAXIMUM", _build_vec(nt, "DOT_PRODUCT", n_sh, l_flat).outputs["Value"], 0.0)
    ndotl_sfill = _build_math(nt, "MAXIMUM", _build_vec(nt, "DOT_PRODUCT", n_sh, l_fill).outputs["Value"], 0.0)
    bw_face = _build_math(
        nt,
        "ADD",
        _build_math(nt, "ADD", _build_math(nt, "MULTIPLY", _build_math(nt, "MULTIPLY", k_lum, ndotl_sf), eff_att), _build_math(nt, "MULTIPLY", f_lum, ndotl_sfill)),
        _build_math(nt, "ADD", w_lum, _build_math(nt, "MULTIPLY", gi.outputs["MouthLift"], gi.outputs["MouthMask"])),
        clamp=True,
    )
    out_bw = _build_math(
        nt,
        "ADD",
        _build_math(nt, "MULTIPLY", gi.outputs["BwEevee"], _build_math(nt, "SUBTRACT", 1.0, gi.outputs["Active"])),
        _build_math(nt, "MULTIPLY", bw_face, gi.outputs["Active"]),
    )
    nt.links.new(out_bw, go.inputs["OutBw"])
    groups["face_bw"] = ng

    return groups


def enhance_outline_material(outline_mat):
    """Add camera-distance far-color blend to CanonicalOutline emission material."""
    nt = outline_mat.node_tree
    em = next((n for n in nt.nodes if n.type == "EMISSION"), None)
    if em is None:
        return None, None
    cd = nt.nodes.new("ShaderNodeCameraData")
    dist_t = _build_map_range(nt, cd.outputs["View Z Depth"], 1.0, 6.0, 0.0, 1.0, smooth=True, clamp=True)
    far_mul = nt.nodes.new("ShaderNodeMath")
    far_mul.operation = "MULTIPLY"
    far_mul.inputs[1].default_value = 0.0
    nt.links.new(dist_t, far_mul.inputs[0])

    mx = nt.nodes.new("ShaderNodeMix")
    mx.data_type = "RGBA"
    mx.blend_type = "MIX"
    mx.inputs[6].default_value = em.inputs["Color"].default_value[:]
    mx.inputs[7].default_value = (0.22, 0.25, 0.36, 1.0)
    nt.links.new(far_mul.outputs["Value"], mx.inputs[0])
    nt.links.new(mx.outputs[2], em.inputs["Color"])
    return mx.inputs[6], far_mul.inputs[1]


def enhance_toon_material(mat, em_node, mode_sockets: dict, entry: dict, defaults: dict, role: dict, base_img, node_groups: dict) -> dict:
    """Extend a canonical toon material with all 12 Cartoon Guide live controls + PartID AOV."""
    nt = mat.node_tree
    is_face = bool(role["is_face"])
    is_hair = bool(role["is_hair"])
    is_eye = bool(role["is_eye"])
    head_subrole = int(role.get("head_subrole", 0))
    is_neck_vreg = (head_subrole == 2) and not is_face
    is_soft_alpha = bool(entry.get("use_alpha", False)) and str(entry.get("alpha_mode", "")).lower() != "scissor" and float(entry.get("alpha_scissor", 0.0)) <= 0.0

    # Find core canonical nodes created by render_blender_ref.build_canonical_toon_mat
    bw_node = next((n for n in nt.nodes if n.type == "RGBTOBW"), None)
    cel_mix = next((n for n in nt.nodes if n.type == "MIX" and n.blend_type == "MIX" and n.inputs[0].is_linked and n.inputs[0].links[0].from_node.type == "VALTORGB"), None)
    rim_mix = next((
        n for n in nt.nodes
        if n.type == "MIX" and n.blend_type == "ADD" and n.inputs[7].is_linked
        and n.inputs[7].links[0].from_node.type == "VALTORGB"
        and n.inputs[7].links[0].from_node.inputs["Fac"].is_linked
        and n.inputs[7].links[0].from_node.inputs["Fac"].links[0].from_node.type == "LAYER_WEIGHT"
        and n.inputs[6].is_linked and n.inputs[6].links[0].from_node == cel_mix
    ), None)
    d_cel = next((n for n in nt.nodes if n.type == "MIX" and n.blend_type == "MIX" and n != cel_mix and n.inputs[0].is_linked and n.inputs[0].links[0].from_node.type == "VALTORGB"), None)
    base_sock = mode_sockets.get("albedo")
    sh_orig_sock = cel_mix.inputs[6].links[0].from_socket if (cel_mix and cel_mix.inputs[6].is_linked) else None
    sh_mul_node = sh_orig_sock.node if (sh_orig_sock and sh_orig_sock.node.type == "MIX" and sh_orig_sock.node.blend_type == "MULTIPLY") else None
    rim_ramp_sock = rim_mix.inputs[7].links[0].from_socket if (rim_mix and rim_mix.inputs[7].is_linked) else None
    em_tex_sock = None
    if mode_sockets.get("lit") is not None:
        lit_node = mode_sockets["lit"].node
        if lit_node.type == "MIX" and lit_node.blend_type == "ADD" and lit_node != rim_mix and lit_node.inputs[7].is_linked:
            em_tex_sock = lit_node.inputs[7].links[0].from_socket

    # UV Checker spliced right after base_sock (inactive when Factor=0.0)
    tc = nt.nodes.new("ShaderNodeTexCoord")
    chk = nt.nodes.new("ShaderNodeTexChecker")
    chk.inputs["Scale"].default_value = 24.0
    chk.inputs["Color1"].default_value = (0.14, 0.14, 0.14, 1.0)
    chk.inputs["Color2"].default_value = (0.20, 0.72, 0.56, 1.0)
    nt.links.new(tc.outputs["UV"], chk.inputs["Vector"])
    uv_mix = nt.nodes.new("ShaderNodeMix")
    uv_mix.data_type = "RGBA"
    uv_mix.blend_type = "MIX"
    uv_mix.inputs[0].default_value = 0.0
    if base_sock is not None:
        existing = [lnk for lnk in list(nt.links) if lnk.from_socket == base_sock]
        nt.links.new(base_sock, uv_mix.inputs[6])
        nt.links.new(chk.outputs["Color"], uv_mix.inputs[7])
        for lnk in existing:
            to_s = lnk.to_socket
            nt.links.remove(lnk)
            nt.links.new(uv_mix.outputs[2], to_s)
        base_uv_sock = uv_mix.outputs[2]
        mode_sockets["albedo"] = base_uv_sock
    else:
        base_uv_sock = chk.outputs["Color"]

    # Geometry attribute readers
    attr_data = nt.nodes.new("ShaderNodeAttribute")
    attr_data.attribute_name = "CG_DATA"
    sep_data = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(attr_data.outputs["Color"], sep_data.inputs["Color"])
    cavity_ao_s = sep_data.outputs["Red"]
    face_w_s = sep_data.outputs["Green"]
    crease_df_s = sep_data.outputs["Blue"]
    part_id_s = attr_data.outputs["Alpha"]

    attr_extra = nt.nodes.new("ShaderNodeAttribute")
    attr_extra.attribute_name = "CG_EXTRA"
    sep_extra = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(attr_extra.outputs["Color"], sep_extra.inputs["Color"])
    mouth_mask_s = sep_extra.outputs["Red"]

    # Emit PartID AOV on non-soft-alpha surfaces (R=PartID, G=1.0, B=FaceWeight)
    if not is_soft_alpha:
        comb_aov = nt.nodes.new("ShaderNodeCombineColor")
        nt.links.new(part_id_s, comb_aov.inputs["Red"])
        comb_aov.inputs["Green"].default_value = 1.0
        nt.links.new(face_w_s, comb_aov.inputs["Blue"])
        aov_out = nt.nodes.new("ShaderNodeOutputAOV")
        aov_out.aov_name = "PartID"
        nt.links.new(comb_aov.outputs["Color"], aov_out.inputs["Color"])

    geom = nt.nodes.new("ShaderNodeNewGeometry")
    bw_raw_sock = bw_node.outputs["Val"] if bw_node is not None else None

    # Face normal + BW adjustment (instantiated on face materials and neck/body materials for ft_nmode=5)
    face_n_node = None
    face_bw_node = None
    if (is_face or is_neck_vreg) and bw_raw_sock is not None:
        a_vreg = nt.nodes.new("ShaderNodeAttribute"); a_vreg.attribute_name = "CG_FN_VREG"

        face_n_node = nt.nodes.new("ShaderNodeGroup")
        face_n_node.node_tree = node_groups["face_normal"]
        nt.links.new(geom.outputs["Normal"], face_n_node.inputs["MeshNormalW"])
        nt.links.new(a_vreg.outputs["Color"], face_n_node.inputs["FnVreg"])
        if is_face:
            a_ell = nt.nodes.new("ShaderNodeAttribute"); a_ell.attribute_name = "CG_FN_ELL"
            a_sph = nt.nodes.new("ShaderNodeAttribute"); a_sph.attribute_name = "CG_FN_SPH"
            a_cyl = nt.nodes.new("ShaderNodeAttribute"); a_cyl.attribute_name = "CG_FN_CYL"
            a_fwd = nt.nodes.new("ShaderNodeAttribute"); a_fwd.attribute_name = "CG_FN_FWD"
            nt.links.new(a_ell.outputs["Color"], face_n_node.inputs["FnEll"])
            nt.links.new(a_sph.outputs["Color"], face_n_node.inputs["FnSph"])
            nt.links.new(a_cyl.outputs["Color"], face_n_node.inputs["FnCyl"])
            nt.links.new(a_fwd.outputs["Color"], face_n_node.inputs["FnFwd"])
            nt.links.new(face_w_s, face_n_node.inputs["FaceWeight"])
        else:
            face_n_node.inputs["FaceWeight"].default_value = 1.0

        face_bw_node = nt.nodes.new("ShaderNodeGroup")
        face_bw_node.node_tree = node_groups["face_bw"]
        nt.links.new(bw_raw_sock, face_bw_node.inputs["BwEevee"])
        nt.links.new(geom.outputs["Normal"], face_bw_node.inputs["MeshNormalW"])
        nt.links.new(face_n_node.outputs["OutNormalW"], face_bw_node.inputs["ShadeNormalW"])
        if is_face:
            nt.links.new(mouth_mask_s, face_bw_node.inputs["MouthMask"])
        else:
            face_bw_node.inputs["MouthMask"].default_value = 0.0
        bw_for_ramp = face_bw_node.outputs["OutBw"]
    else:
        bw_for_ramp = bw_raw_sock if bw_raw_sock is not None else 0.5

    # Pre-ramp Cavity AO
    ao_pre_amt = nt.nodes.new("ShaderNodeMath")
    ao_pre_amt.operation = "MULTIPLY"
    ao_pre_amt.inputs[1].default_value = 0.0
    nt.links.new(_build_math(nt, "SUBTRACT", 1.0, cavity_ao_s), ao_pre_amt.inputs[0])
    bw_after_ao = _build_math(
        nt,
        "SUBTRACT",
        bw_for_ramp,
        _build_math(nt, "MULTIPLY", ao_pre_amt.outputs["Value"], 0.65),
        clamp=True,
    )

    # Shadow Lift on shadow branch
    sh_lift_node = nt.nodes.new("ShaderNodeGroup")
    sh_lift_node.node_tree = node_groups["shadow_lift"]
    if sh_orig_sock is not None:
        nt.links.new(sh_orig_sock, sh_lift_node.inputs["ShadowCol"])
    else:
        nt.links.new(base_uv_sock, sh_lift_node.inputs["ShadowCol"])
    nt.links.new(base_uv_sock, sh_lift_node.inputs["BaseCol"])

    # Multi-tone Cel Ramp (2/3/4-tone + face smoothstep)
    cel_grp = nt.nodes.new("ShaderNodeGroup")
    cel_grp.node_tree = node_groups["cel"]
    nt.links.new(bw_after_ao, cel_grp.inputs["BwRamp"])
    nt.links.new(base_uv_sock, cel_grp.inputs["BaseCol"])
    nt.links.new(sh_lift_node.outputs["Out"], cel_grp.inputs["ShadowCol"])
    cel_grp.inputs["RampLo"].default_value = float(defaults.get("ramp_lo", 0.44))
    cel_grp.inputs["RampHi"].default_value = float(defaults.get("ramp_hi", 0.49))

    # Keep detail view synced to cel_fac
    if d_cel is not None:
        nt.links.new(cel_grp.outputs["CelFac"], d_cel.inputs[0])

    # Post-ramp Cavity AO
    ao_post_mx = nt.nodes.new("ShaderNodeMix")
    ao_post_mx.data_type = "RGBA"
    ao_post_mx.blend_type = "MULTIPLY"
    ao_post_mx.inputs[0].default_value = 0.0
    nt.links.new(cel_grp.outputs["CelCol"], ao_post_mx.inputs[6])
    nt.links.new(cavity_ao_s, ao_post_mx.inputs[7])
    cur = ao_post_mx.outputs[2]

    # Face SSS Terminator Band (only on face)
    sss_inp = None
    if is_face:
        cf = cel_grp.outputs["CelFac"]
        sss_band = _build_math(nt, "MULTIPLY", _build_math(nt, "MULTIPLY", cf, _build_math(nt, "SUBTRACT", 1.0, cf)), 4.0)
        sss_mul = nt.nodes.new("ShaderNodeMath")
        sss_mul.operation = "MULTIPLY"
        sss_mul.inputs[1].default_value = 0.0
        nt.links.new(sss_band, sss_mul.inputs[0])
        sss_col = _build_vec(nt, "MULTIPLY", base_uv_sock, (0.95, 0.42, 0.30)).outputs["Vector"]
        cur = _build_vec(nt, "ADD", cur, _build_vec(nt, "SCALE", sss_col, scale=sss_mul.outputs["Value"]).outputs["Vector"]).outputs["Vector"]
        sss_inp = sss_mul.inputs[1]

    # Screen-Space Halftone (skips eyes/details)
    ht_grp = nt.nodes.new("ShaderNodeGroup")
    ht_grp.node_tree = node_groups["halftone"]
    nt.links.new(cur, ht_grp.inputs["CelCol"])
    nt.links.new(bw_after_ao, ht_grp.inputs["BwRamp"])
    nt.links.new(tc.outputs["Window"], ht_grp.inputs["WindowUV"])
    ht_grp.inputs["Skip"].default_value = 1.0 if is_eye else 0.0
    cur = ht_grp.outputs["Out"]

    # Rim add (mirrors canonical rim node)
    rim_add = nt.nodes.new("ShaderNodeMix")
    rim_add.data_type = "RGBA"
    rim_add.blend_type = "ADD"
    rim_add.inputs[0].default_value = float(defaults.get("rim_strength", 0.14))
    nt.links.new(cur, rim_add.inputs[6])
    if rim_ramp_sock is not None:
        nt.links.new(rim_ramp_sock, rim_add.inputs[7])
    else:
        rim_add.inputs[7].default_value = (0.0, 0.0, 0.0, 1.0)
    cur = rim_add.outputs[2]

    # Hair ellipsoid anisotropic gloss band (only on hair)
    hg_grp = None
    strand_vis_sock = None
    if is_hair:
        a_t0 = nt.nodes.new("ShaderNodeAttribute"); a_t0.attribute_name = "CG_HAIR_T0"
        a_t1 = nt.nodes.new("ShaderNodeAttribute"); a_t1.attribute_name = "CG_HAIR_T1"
        hg_grp = nt.nodes.new("ShaderNodeGroup")
        hg_grp.node_tree = node_groups["hair_gloss"]
        nt.links.new(a_t0.outputs["Color"], hg_grp.inputs["T0Packed"])
        nt.links.new(a_t1.outputs["Color"], hg_grp.inputs["T1Packed"])
        nt.links.new(geom.outputs["Normal"], hg_grp.inputs["NormalW"])
        nt.links.new(geom.outputs["Incoming"], hg_grp.inputs["ViewW"])
        nt.links.new(tc.outputs["UV"], hg_grp.inputs["UV"])
        nt.links.new(base_uv_sock, hg_grp.inputs["BaseCol"])
        cur = _build_vec(nt, "ADD", cur, hg_grp.outputs["SpecCol"]).outputs["Vector"]
        strand_vis_sock = hg_grp.outputs["StrandVis"]

    # Emissive texture pass (if present)
    if em_tex_sock is not None:
        cur = _build_mix_rgba(nt, 0.85, cur, em_tex_sock, "ADD")

    # Selective Accent / Jewel FX Glow Mask (skips face & hair)
    fx_grp = nt.nodes.new("ShaderNodeGroup")
    fx_grp.node_tree = node_groups["fx_mask"]
    nt.links.new(base_uv_sock, fx_grp.inputs["BaseCol"])
    fx_grp.inputs["Skip"].default_value = 1.0 if (is_face or is_hair) else 0.0
    fx_str_mul = nt.nodes.new("ShaderNodeMath")
    fx_str_mul.operation = "MULTIPLY"
    fx_str_mul.inputs[1].default_value = 0.0
    nt.links.new(fx_grp.outputs["Mask"], fx_str_mul.inputs[0])
    cur = _build_vec(nt, "ADD", cur, _build_vec(nt, "SCALE", base_uv_sock, scale=fx_str_mul.outputs["Value"]).outputs["Vector"]).outputs["Vector"]

    # Surface Distance Field (DF) Ink Lines (geo crease_df + 2-tap texture gradient if base_img exists)
    df_val_sock = crease_df_s
    if base_img is not None and not is_eye:
        w, h = int(base_img.size[0]), int(base_img.size[1])
        px = 1.0 / max(w, 16)
        py = 1.0 / max(h, 16)
        tex_r = nt.nodes.new("ShaderNodeTexImage"); tex_r.image = base_img; tex_r.extension = "REPEAT"
        tex_u = nt.nodes.new("ShaderNodeTexImage"); tex_u.image = base_img; tex_u.extension = "REPEAT"
        nt.links.new(_build_vec(nt, "ADD", tc.outputs["UV"], (px, 0.0, 0.0)).outputs["Vector"], tex_r.inputs["Vector"])
        nt.links.new(_build_vec(nt, "ADD", tc.outputs["UV"], (0.0, py, 0.0)).outputs["Vector"], tex_u.inputs["Vector"])
        dr = _build_vec(nt, "LENGTH", _build_vec(nt, "SUBTRACT", tex_r.outputs["Color"], base_uv_sock).outputs["Vector"]).outputs["Value"]
        du = _build_vec(nt, "LENGTH", _build_vec(nt, "SUBTRACT", tex_u.outputs["Color"], base_uv_sock).outputs["Vector"]).outputs["Value"]
        edge = _build_math(nt, "MULTIPLY", _build_math(nt, "ADD", dr, du), 4.4, clamp=True)
        tex_df = _build_math(nt, "SUBTRACT", 1.0, edge, clamp=True)
        df_val_sock = _build_math(nt, "MINIMUM", crease_df_s, tex_df)

    cd_df = nt.nodes.new("ShaderNodeCameraData")
    df_dist_t = _build_map_range(nt, cd_df.outputs["View Z Depth"], 1.2, 6.0, 0.0, 1.0, smooth=True, clamp=True)
    df_near_node = nt.nodes.new("ShaderNodeValue"); df_near_node.outputs[0].default_value = 0.24
    df_far_node = nt.nodes.new("ShaderNodeValue"); df_far_node.outputs[0].default_value = 0.38
    df_thresh_s = _build_math(
        nt,
        "ADD",
        _build_math(nt, "MULTIPLY", df_near_node.outputs[0], _build_math(nt, "SUBTRACT", 1.0, df_dist_t)),
        _build_math(nt, "MULTIPLY", df_far_node.outputs[0], df_dist_t),
    )
    df_ink_raw = _build_math(
        nt,
        "SUBTRACT",
        1.0,
        _build_map_range(nt, df_val_sock, _build_math(nt, "SUBTRACT", df_thresh_s, 0.025), _build_math(nt, "ADD", df_thresh_s, 0.025), 0.0, 1.0, smooth=True),
    )
    df_str_mul = nt.nodes.new("ShaderNodeMath")
    df_str_mul.operation = "MULTIPLY"
    df_str_mul.inputs[1].default_value = 0.0
    nt.links.new(df_ink_raw, df_str_mul.inputs[0])
    df_mx = nt.nodes.new("ShaderNodeMix")
    df_mx.data_type = "RGBA"
    df_mx.blend_type = "MIX"
    df_mx.inputs[7].default_value = (0.04, 0.03, 0.06, 1.0)
    nt.links.new(df_str_mul.outputs["Value"], df_mx.inputs[0])
    nt.links.new(cur, df_mx.inputs[6])
    cur = df_mx.outputs[2]

    # Soft highlight clip protection (Ch.12)
    hi_grp = nt.nodes.new("ShaderNodeGroup")
    hi_grp.node_tree = node_groups["hi_guard"]
    nt.links.new(cur, hi_grp.inputs["Color"])
    cur = hi_grp.outputs["Out"]

    mode_sockets["lit"] = cur

    # Diagnostic channel outputs (2=FaceW, 3=CavityAO, 4=SurfaceDF, 5=HairT, 6=FXMask, 7=FaceRegionsSharp)
    attr_fr_sharp = nt.nodes.new("ShaderNodeAttribute")
    attr_fr_sharp.attribute_name = "FaceRegionsSharp"
    mode_sockets["diag_2"] = _build_mix_rgba(nt, face_w_s if is_face else 0.0, (0.08, 0.09, 0.12), (0.18, 0.90, 0.72), "MIX")
    mode_sockets["diag_3"] = _build_vec(nt, "SCALE", (1.0, 1.0, 1.0), scale=cavity_ao_s).outputs["Vector"]
    mode_sockets["diag_4"] = _build_vec(nt, "SCALE", (1.0, 1.0, 1.0), scale=df_val_sock).outputs["Vector"]
    mode_sockets["diag_5"] = strand_vis_sock if strand_vis_sock is not None else _build_vec(nt, "SCALE", base_uv_sock, scale=0.10).outputs["Vector"]
    mode_sockets["diag_6"] = _build_vec(nt, "SCALE", (1.0, 1.0, 1.0), scale=fx_grp.outputs["Mask"]).outputs["Vector"]
    mode_sockets["diag_7"] = attr_fr_sharp.outputs["Color"]

    # Splice diag_7 visibility gate before Material Output (transparent on non-head meshes when active)
    diag7_val = nt.nodes.new("ShaderNodeValue")
    diag7_val.outputs[0].default_value = 0.0
    out_node = next((n for n in nt.nodes if n.type == "OUTPUT_MATERIAL" and n.is_active_output), None) or next((n for n in nt.nodes if n.type == "OUTPUT_MATERIAL"), None)
    if out_node is not None and out_node.inputs["Surface"].is_linked:
        prev_surf_sock = out_node.inputs["Surface"].links[0].from_socket
        tr_bsdf = nt.nodes.new("ShaderNodeBsdfTransparent")
        diag7_sh_mix = nt.nodes.new("ShaderNodeMixShader")
        inv_a = _build_math(nt, "SUBTRACT", 1.0, attr_fr_sharp.outputs["Alpha"], clamp=True)
        hid = _build_math(nt, "MULTIPLY", diag7_val.outputs[0], inv_a, clamp=True)
        vis = _build_math(nt, "SUBTRACT", 1.0, hid, clamp=True)
        nt.links.new(vis, diag7_sh_mix.inputs["Fac"])
        nt.links.new(tr_bsdf.outputs["BSDF"], diag7_sh_mix.inputs[1])
        nt.links.new(prev_surf_sock, diag7_sh_mix.inputs[2])
        for lnk in list(out_node.inputs["Surface"].links):
            nt.links.remove(lnk)
        nt.links.new(diag7_sh_mix.outputs["Shader"], out_node.inputs["Surface"])

    # Determine shadow tint base (for non-shadow-tex materials)
    is_skin = bool(entry.get("is_skin", False))
    base_st = [float(x) for x in (entry.get("shadow_tint") or defaults.get("shadow_tint_skin" if is_skin else "shadow_tint_other") or [0.74, 0.70, 0.81])]
    skin_st = [float(x) for x in (defaults.get("shadow_tint_skin") or [0.91, 0.78, 0.75])]

    # Connect lit branch initially
    for lnk in list(em_node.inputs["Color"].links):
        nt.links.remove(lnk)
    nt.links.new(mode_sockets["lit"], em_node.inputs["Color"])

    return {
        "is_face": is_face,
        "is_hair": is_hair,
        "is_eye": is_eye,
        "head_subrole": head_subrole,
        "is_neck_vreg": is_neck_vreg,
        "diag7_active": diag7_val.outputs[0],
        "uv_mix_fac": uv_mix.inputs[0],
        "uv_scale": chk.inputs["Scale"],
        "ao_pre_str": ao_pre_amt.inputs[1],
        "ao_post_str": ao_post_mx.inputs[0],
        "sh_lift": sh_lift_node.inputs["Lift"],
        "cel_lo": cel_grp.inputs["RampLo"],
        "cel_hi": cel_grp.inputs["RampHi"],
        "cel_tones": cel_grp.inputs["CelTones"],
        "cel_mid": cel_grp.inputs["CelMid"],
        "cel_deep": cel_grp.inputs["CelDeep"],
        "cel_smooth": cel_grp.inputs["SmoothMode"],
        "rim_str": rim_add.inputs[0],
        "ht_mode": ht_grp.inputs["Mode"],
        "ht_pitch": ht_grp.inputs["Pitch"],
        "ht_str": ht_grp.inputs["Strength"],
        "ht_lo": ht_grp.inputs["Lo"],
        "ht_hi": ht_grp.inputs["Hi"],
        "ht_rx": ht_grp.inputs["ResX"],
        "ht_ry": ht_grp.inputs["ResY"],
        "hg_grp": hg_grp,
        "fx_mode": fx_grp.inputs["Mode"],
        "fx_thresh": fx_grp.inputs["Thresh"],
        "fx_str": fx_str_mul.inputs[1],
        "df_near": df_near_node.outputs[0],
        "df_far": df_far_node.outputs[0],
        "df_str": df_str_mul.inputs[1],
        "df_col": df_mx.inputs[7],
        "hi_guard": hi_grp.inputs["Enabled"],
        "face_n_node": face_n_node,
        "face_bw_node": face_bw_node,
        "sss_str": sss_inp,
        "sh_tint_inp": sh_mul_node.inputs[7] if sh_mul_node is not None else None,
        "base_st": base_st,
        "skin_st": skin_st,
    }


def setup_part_id_compositor(scene) -> dict:
    """Register PartID AOV and build Blender 4.3 GPU compositor for 1-sided overlap lines & diag_1."""
    vl = scene.view_layers[0]
    if "PartID" not in [a.name for a in vl.aovs]:
        aov = vl.aovs.add()
        aov.name = "PartID"
        aov.type = "COLOR"

    scene.use_nodes = True
    nt = scene.node_tree
    nt.nodes.clear()

    rl = nt.nodes.new("CompositorNodeRLayers")
    comp = nt.nodes.new("CompositorNodeComposite")

    sep_c = nt.nodes.new("CompositorNodeSeparateColor")
    sep_c.mode = "RGB"
    nt.links.new(rl.outputs["PartID"], sep_c.inputs["Image"])

    def cmath(op, a, b=None, clamp=False):
        m = nt.nodes.new("CompositorNodeMath")
        m.operation = op
        m.use_clamp = clamp
        if isinstance(a, (int, float)):
            m.inputs[0].default_value = float(a)
        else:
            nt.links.new(a, m.inputs[0])
        if b is not None:
            if isinstance(b, (int, float)):
                m.inputs[1].default_value = float(b)
            else:
                nt.links.new(b, m.inputs[1])
        return m.outputs["Value"]

    rad_nodes = []
    edge_outs = []
    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        tr = nt.nodes.new("CompositorNodeTranslate")
        tr.use_relative = False
        tr.interpolation = "Nearest"
        tr.inputs["X"].default_value = dx * 1.5
        tr.inputs["Y"].default_value = dy * 1.5
        nt.links.new(rl.outputs["PartID"], tr.inputs["Image"])
        rad_nodes.append((tr, dx, dy))
        sep_n = nt.nodes.new("CompositorNodeSeparateColor")
        sep_n.mode = "RGB"
        nt.links.new(tr.outputs["Image"], sep_n.inputs["Image"])
        diff = cmath("SUBTRACT", sep_c.outputs["Red"], sep_n.outputs["Red"])
        nb_valid = cmath("GREATER_THAN", sep_n.outputs["Green"], 0.5)
        edge_outs.append(cmath("MULTIPLY", diff, nb_valid))

    max_x = cmath("MAXIMUM", edge_outs[0], edge_outs[1])
    max_y = cmath("MAXIMUM", edge_outs[2], edge_outs[3])
    max_e = cmath("MAXIMUM", max_x, max_y)

    mr_edge = nt.nodes.new("CompositorNodeMapRange")
    mr_edge.use_clamp = True
    mr_edge.inputs["From Min"].default_value = 0.10
    mr_edge.inputs["From Max"].default_value = 0.13
    mr_edge.inputs["To Min"].default_value = 0.0
    mr_edge.inputs["To Max"].default_value = 1.0
    nt.links.new(max_e, mr_edge.inputs["Value"])

    fg_valid = cmath("GREATER_THAN", sep_c.outputs["Green"], 0.5)
    ovl_str_node = nt.nodes.new("CompositorNodeMath")
    ovl_str_node.operation = "MULTIPLY"
    ovl_str_node.use_clamp = True
    ovl_str_node.inputs[1].default_value = 0.0
    nt.links.new(cmath("MULTIPLY", mr_edge.outputs["Value"], fg_valid), ovl_str_node.inputs[0])

    mix_ovl = nt.nodes.new("CompositorNodeMixRGB")
    mix_ovl.blend_type = "MIX"
    mix_ovl.inputs[2].default_value = (0.005, 0.003, 0.010, 1.0)
    nt.links.new(ovl_str_node.outputs["Value"], mix_ovl.inputs["Fac"])
    nt.links.new(rl.outputs["Image"], mix_ovl.inputs[1])

    # Diag 1: Part-ID buffer visualization (matches mmd_toon_composite.gdshader lines 32-38)
    d1_fac = cmath("MULTIPLY", sep_c.outputs["Blue"], 0.45, clamp=True)
    d1_gray = nt.nodes.new("CompositorNodeCombineColor")
    d1_gray.mode = "RGB"
    nt.links.new(sep_c.outputs["Red"], d1_gray.inputs["Red"])
    nt.links.new(sep_c.outputs["Red"], d1_gray.inputs["Green"])
    nt.links.new(sep_c.outputs["Red"], d1_gray.inputs["Blue"])
    d1_tint = nt.nodes.new("CompositorNodeMixRGB")
    d1_tint.blend_type = "MIX"
    d1_tint.inputs[2].default_value = (0.027, 0.694, 0.824, 1.0)
    nt.links.new(d1_fac, d1_tint.inputs["Fac"])
    nt.links.new(d1_gray.outputs["Image"], d1_tint.inputs[1])

    d1_bg = nt.nodes.new("CompositorNodeMixRGB")
    d1_bg.blend_type = "MIX"
    d1_bg.inputs[1].default_value = (0.007, 0.009, 0.012, 1.0)
    nt.links.new(fg_valid, d1_bg.inputs["Fac"])
    nt.links.new(d1_tint.outputs["Image"], d1_bg.inputs[2])

    diag1_mix = nt.nodes.new("CompositorNodeMixRGB")
    diag1_mix.blend_type = "MIX"
    diag1_mix.inputs["Fac"].default_value = 0.0
    nt.links.new(mix_ovl.outputs["Image"], diag1_mix.inputs[1])
    nt.links.new(d1_bg.outputs["Image"], diag1_mix.inputs[2])

    # Alpha carries foreground mask (PartID.G) when encoding for NumPy inv_lut post-pass, else 1.0
    alpha_mix = nt.nodes.new("CompositorNodeMath")
    alpha_mix.operation = "ADD"
    alpha_mix.use_clamp = True
    alpha_mix.inputs[1].default_value = 1.0
    nt.links.new(fg_valid, alpha_mix.inputs[0])

    set_a = nt.nodes.new("CompositorNodeSetAlpha")
    set_a.mode = "REPLACE_ALPHA"
    nt.links.new(diag1_mix.outputs["Image"], set_a.inputs["Image"])
    nt.links.new(alpha_mix.outputs["Value"], set_a.inputs["Alpha"])
    nt.links.new(set_a.outputs["Image"], comp.inputs["Image"])

    scene.use_nodes = False
    return {
        "rad_nodes": rad_nodes,
        "mr_edge": mr_edge,
        "ovl_str": ovl_str_node.inputs[1],
        "ovl_col": mix_ovl.inputs[2],
        "diag1_fac": diag1_mix.inputs["Fac"],
        "alpha_bias": alpha_mix.inputs[1],
    }


def _srgb_to_linear_np(x):
    c = np.clip(x, 0.0, 1.0)
    return np.where(c < 0.04045, c / 12.92, np.power((c + 0.055) / 1.055, 2.4))


def _linear_to_srgb_np(x):
    c = np.maximum(x, 0.0)
    return np.where(c < 0.0031308, c * 12.92, 1.055 * np.power(c, 1.0 / 2.4) - 0.055)


def _aces_rrt():
    return np.array([
        [0.59719, 0.35458, 0.04823],
        [0.07600, 0.90834, 0.01566],
        [0.02840, 0.13383, 0.83777],
    ], dtype=np.float32) * 1.8


def _aces_odt():
    return np.array([
        [1.60475, -0.53108, -0.07367],
        [-0.10208, 1.10813, -0.00605],
        [-0.00327, -0.07276, 1.07602],
    ], dtype=np.float32)


def _aces_curve_np(v):
    x = np.maximum(v, 0.0)
    return (x * (x + 0.0245786) - 0.000090537) / (x * (0.983729 * x + 0.432951) + 0.238081)


def _inv_aces_curve_np(v):
    y = np.clip(v, 0.0, 1.0)
    a = y * 0.983729 - 1.0
    b = y * 0.432951 - 0.0245786
    c = y * 0.238081 + 0.000090537
    disc = np.maximum(b * b - 4.0 * a * c, 0.0)
    return np.maximum((-b - np.sqrt(disc)) / (2.0 * a), 0.0)


def _build_inverse_lut(mode: str, contrast: float = 1.25, white: float = 16.29) -> np.ndarray:
    key = (mode, round(contrast, 2), round(white, 2))
    if key in _LUT_CACHE:
        return _LUT_CACHE[key]
    axis = np.linspace(0.0, 1.0, LUT_SIZE, dtype=np.float32)
    b, g, r = np.meshgrid(axis, axis, axis, indexing="ij")
    disp = np.stack([r, g, b], axis=-1)
    out_lin = _srgb_to_linear_np(disp)

    if mode == "aces":
        odt_inv = np.linalg.inv(_aces_odt())
        rrt_inv = np.linalg.inv(_aces_rrt())
        curve_in = (out_lin * ACES_WHITE) @ odt_inv.T
        rrt_in = _inv_aces_curve_np(curve_in)
        src_lin = rrt_in @ rrt_inv.T
    else:
        inset = np.array([
            [0.544814746488245, 0.373787398372697, 0.0813978551390581],
            [0.140416948464053, 0.754137554567394, 0.105445496968552],
            [0.0888104196149096, 0.178871756420858, 0.732317823964232],
        ], dtype=np.float32)
        outset = np.array([
            [1.96488741169489, -0.855988495690215, -0.108898916004672],
            [-0.299313364904742, 1.32639796461980, -0.0270845997150571],
            [-0.164352742528393, -0.238183969428088, 1.40253671195648],
        ], dtype=np.float32)
        smax = 1.0 - AWP_CROSSOVER
        agx_w = max(2.0, white)
        toe_a = ((1.0 / AWP_CROSSOVER) - 1.0) * (AWP_CROSSOVER ** contrast)
        denom = (AWP_CROSSOVER ** contrast) + toe_a
        slope = (contrast * (AWP_CROSSOVER ** (contrast - 1.0)) * toe_a) / (denom * denom)
        w = ((agx_w - AWP_CROSSOVER) ** 2 / smax) * slope
        curved = np.clip(out_lin @ np.linalg.inv(outset).T, 0.0, 0.9999)
        low = np.power(np.clip(curved * toe_a / np.maximum(1.0 - curved, 1e-6), 0.0, 1e6), 1.0 / max(contrast, 0.05))
        k = curved - AWP_CROSSOVER
        qa = slope / max(w, 1e-6)
        qb = slope * (1.0 - k / smax)
        qc = -k
        disc = np.maximum(qb * qb - 4.0 * qa * qc, 0.0)
        hi = AWP_CROSSOVER + np.maximum((-qb + np.sqrt(disc)) / max(2.0 * qa, 1e-8), 0.0)
        p = np.where(curved < AWP_CROSSOVER, low, hi)
        src_lin = p @ np.linalg.inv(inset).T

    lut = np.clip(_linear_to_srgb_np(src_lin), 0.0, 1.0).astype(np.float32)
    lut[0, 0, 0] = 0.0
    _LUT_CACHE[key] = lut
    return lut


def _sample_lut33(rgb_srgb: np.ndarray, lut: np.ndarray) -> np.ndarray:
    coords = np.clip(rgb_srgb, 0.0, 1.0) * (LUT_SIZE - 1)
    i0 = np.clip(np.floor(coords).astype(np.int32), 0, LUT_SIZE - 2)
    f = coords - i0
    fx, fy, fz = f[:, 0:1], f[:, 1:2], f[:, 2:3]
    x0, y0, z0 = i0[:, 0], i0[:, 1], i0[:, 2]
    x1, y1, z1 = x0 + 1, y0 + 1, z0 + 1
    c000 = lut[z0, y0, x0]; c100 = lut[z0, y0, x1]
    c010 = lut[z0, y1, x0]; c110 = lut[z0, y1, x1]
    c001 = lut[z1, y0, x0]; c101 = lut[z1, y0, x1]
    c011 = lut[z1, y1, x0]; c111 = lut[z1, y1, x1]
    c00 = c000 * (1.0 - fx) + c100 * fx
    c01 = c001 * (1.0 - fx) + c101 * fx
    c10 = c010 * (1.0 - fx) + c110 * fx
    c11 = c011 * (1.0 - fx) + c111 * fx
    c0 = c00 * (1.0 - fy) + c10 * fy
    c1 = c01 * (1.0 - fy) + c11 * fy
    return c0 * (1.0 - fz) + c1 * fz


def apply_aces_and_inv_lut_np(rgba_srgb: np.ndarray, do_aces: bool, inv_mode: str, inv_str: float) -> np.ndarray:
    """Apply Godot ACES tonemapper and/or character-masked 33^3 Inverse LUT in-place."""
    out = rgba_srgb.copy()
    rgb = out[:, :, :3]
    alpha = out[:, :, 3]

    if do_aces:
        rrt = _aces_rrt()
        odt = _aces_odt()
        lin = _srgb_to_linear_np(rgb)
        curved = _aces_curve_np(lin @ rrt.T)
        mapped = (curved @ odt.T) / ACES_WHITE
        rgb = np.clip(_linear_to_srgb_np(mapped), 0.0, 1.0).astype(np.float32)

    if inv_mode in ("aces", "agx") and inv_str > 0.001:
        lut = _build_inverse_lut(inv_mode, contrast=1.25, white=16.29)
        fg = alpha > 0.5
        if np.any(fg):
            fg_rgb = rgb[fg]
            restored = _sample_lut33(fg_rgb, lut)
            rgb[fg] = fg_rgb * (1.0 - inv_str) + restored * inv_str

    out[:, :, :3] = np.clip(rgb, 0.0, 1.0)
    out[:, :, 3] = 1.0
    return out
