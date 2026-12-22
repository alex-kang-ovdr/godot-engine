"""Universal 10-region face vertex color classifier and Blender baker (Ch.03 face-rgb.svg parity).

Exact 8-bit sRGB palette (01..10):
  01 (255,   0, 128) : +X side head/ear (front right / Side A)
  02 (  0,   0, 128) : -X side head/ear (front left  / Side B) + nose bridge shadow
  03 (128, 255, 128) : forehead / upper face + center front neck + eyes
  04 (128, 255, 255) : cheeks / lower face / chin + front collarbone
  05 (128, 128,   0) : brows/lashes + upper lip + under-chin neck band + Side A jaw wedge
  06 (  0,   0, 255) : -X left neck/shoulder
  07 (255,   0, 255) : +X right neck/shoulder
  08 (128, 128, 255) : lower lip
  09 (128,   0, 128) : back of head / upper back neck
  10 (128,   0, 255) : lower back neck / nape
"""
import numpy as np

SUBROLE_NONE = 0
SUBROLE_FACE = 1
SUBROLE_NECK_BODY = 2
SUBROLE_BROW_LASH = 3
SUBROLE_EYE = 4
SUBROLE_MOUTH = 5

FACE_REGION_PALETTE_8BIT = (
    (255, 0, 128),    # 01
    (0, 0, 128),      # 02
    (128, 255, 128),  # 03
    (128, 255, 255),  # 04
    (128, 128, 0),    # 05
    (0, 0, 255),      # 06
    (255, 0, 255),    # 07
    (128, 128, 255),  # 08
    (128, 0, 128),    # 09
    (128, 0, 255),    # 10
)

FACE_REGION_PALETTE_SRGB = np.array(FACE_REGION_PALETTE_8BIT, dtype=np.float32) / 255.0


def _srgb_to_linear_np(c: np.ndarray) -> np.ndarray:
    x = np.clip(c, 0.0, 1.0)
    return np.where(x <= 0.04045, x / 12.92, np.power((x + 0.055) / 1.055, 2.4)).astype(np.float32)


FACE_REGION_PALETTE_LIN = _srgb_to_linear_np(FACE_REGION_PALETTE_SRGB)

# Precomputed continuous Blender Z-up normal directions decoded from 10-region sRGB palette (1:1 Godot parity).
_REGION_DEC = FACE_REGION_PALETTE_SRGB * 2.0 - 1.0
_R_IS_SIDE = np.abs(_REGION_DEC[:, 0])
_R_IS_LIP_CHIN = np.maximum(0.0, (1.0 - np.abs(_REGION_DEC[:, 0])) * (1.0 - np.abs(_REGION_DEC[:, 1])))
_R_FRONT_Z = _REGION_DEC[:, 1] * (1.0 - _R_IS_SIDE) + 0.28 * _R_IS_SIDE + 0.70 * _R_IS_LIP_CHIN
_R_UP_Y = _REGION_DEC[:, 2] * (0.06 * (1.0 - _R_IS_LIP_CHIN) + 0.45 * _R_IS_LIP_CHIN)
_REGION_RAW_N = np.stack([_REGION_DEC[:, 0] * 0.88, -_R_FRONT_Z, _R_UP_Y], axis=1)
_REGION_LEN = np.linalg.norm(_REGION_RAW_N, axis=1, keepdims=True)
REGION_PROXY_NORMALS_B = np.where(
    _REGION_LEN > 1e-5,
    _REGION_RAW_N / np.maximum(_REGION_LEN, 1e-5),
    np.array([0.0, -1.0, 0.0], dtype=np.float32),
).astype(np.float32)
REGION_SHADOW_BIAS = np.clip(0.5 + 0.5 * _REGION_DEC[:, 2], 0.0, 1.0).astype(np.float32)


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


def classify_head_subrole(entry: dict, mat_name: str, surface_name: str = "") -> int:
    """Map material metadata/name to head subrole (0=NONE..5=MOUTH)."""
    combined = f"{entry.get('orig_name', '')} {mat_name} {surface_name}".lower()
    # Exclude non-eye accessories such as Genshin Vision ("神之眼")
    if "神之眼" in combined or "vision" in combined:
        return SUBROLE_NONE
    # Exclude hair / clothes / props early unless explicitly face/detail
    role_str = str(entry.get("role", "")).lower()
    if role_str == "face" and not any(k in combined for k in ("face01", "blush", "脸红", "cheek")):
        return SUBROLE_FACE
    if any(k in combined for k in ("blush", "脸红", "cheek", "face01")):
        return SUBROLE_NONE
    if "morth" in combined and not any(k in combined for k in ("mouth", "lip", "口", "舌", "唇")):
        return SUBROLE_NONE
    if any(k in combined for k in ("mouth", "tongue", "teeth", "lip", "口", "舌", "唇", "齿", "牙")):
        return SUBROLE_MOUTH
    if any(k in combined for k in ("brow", "lash", "目枠", "眉", "睫")):
        return SUBROLE_BROW_LASH
    if any(k in combined for k in ("eye", "iris", "sclera", "白目", "眼白", "目", "星目", "目光", "眼", "瞳")):
        return SUBROLE_EYE
    if role_str == "hair" or any(k in combined for k in ("hair", "髪", "发", "髮", "發", "cloth", "dress", "skirt", "ribbon", "bow", "hat", "flower", "jacket", "shirt", "swimsuit", "shoe", "boot", "glove", "sock", "wing", "ring")):
        return SUBROLE_NONE
    if any(k in combined for k in ("face", "脸", "颜", "顔")) and not bool(entry.get("use_alpha", False)):
        return SUBROLE_FACE
    if bool(entry.get("is_skin", False)) or any(k in combined for k in ("skin", "body", "neck", "体", "肌", "肤", "首", "皮肤", "身体", "手・足")) or ("手" in combined and "足" in combined):
        # Exclude hands/gloves mis-tagged as skin
        if any(k in combined for k in ("手甲", "手套", "胸饰", "glove")):
            return SUBROLE_NONE
        return SUBROLE_NECK_BODY
    return SUBROLE_NONE


def _world_to_norm(wcos: np.ndarray, face_pivot_w: np.ndarray, face_radii_w: np.ndarray):
    rx = max(float(face_radii_w[0]), 0.005)
    ry = max(float(face_radii_w[1]), 0.005)
    rz = max(float(face_radii_w[2]), 0.005)
    nx = (wcos[:, 0] - float(face_pivot_w[0])) / rx
    ny = (wcos[:, 2] - float(face_pivot_w[2])) / rz
    nz = (float(face_pivot_w[1]) - wcos[:, 1]) / ry
    return nx, ny, nz


def estimate_face_anchors(meshes: list, mesh_slot_roles: dict, face_pivot_w: np.ndarray, face_radii_w: np.ndarray) -> dict:
    """Estimate eye_ny, mouth_ny, nose_ny in normalized face-ellipsoid coordinates."""
    eye_y_pts = []
    brow_y_pts = []
    mouth_y_pts = []
    for obj in meshes:
        mesh = obj.data
        nv = len(mesh.vertices)
        np_polys = len(mesh.polygons)
        nl = len(mesh.loops)
        if nv == 0 or np_polys == 0 or nl == 0:
            continue
        roles = mesh_slot_roles.get(obj, {})
        eye_slots = []
        brow_slots = []
        mouth_slots = []
        for si, r in roles.items():
            sr = r.get("head_subrole")
            if sr is None:
                sr = classify_head_subrole(r.get("entry", {}), r.get("mat_name", "") or (obj.material_slots[si].material.name if si < len(obj.material_slots) and obj.material_slots[si].material else ""))
            if sr == SUBROLE_EYE:
                eye_slots.append(si)
            elif sr == SUBROLE_BROW_LASH:
                brow_slots.append(si)
            elif sr == SUBROLE_MOUTH:
                mouth_slots.append(si)
        if not eye_slots and not brow_slots and not mouth_slots:
            continue

        cos = np.empty(nv * 3, dtype=np.float32)
        mesh.vertices.foreach_get("co", cos)
        cos = cos.reshape(-1, 3)
        mw = np.array(obj.matrix_world, dtype=np.float32)
        wcos = cos @ mw[:3, :3].T + mw[:3, 3]
        nx, ny, nz = _world_to_norm(wcos, face_pivot_w, face_radii_w)

        mat_ids = np.empty(np_polys, dtype=np.int32)
        mesh.polygons.foreach_get("material_index", mat_ids)
        l_totals = np.empty(np_polys, dtype=np.int32)
        mesh.polygons.foreach_get("loop_total", l_totals)
        loop_v = np.empty(nl, dtype=np.int32)
        mesh.loops.foreach_get("vertex_index", loop_v)
        poly_of_loop = np.repeat(np.arange(np_polys, dtype=np.int32), l_totals)
        loop_mat = mat_ids[poly_of_loop]

        if eye_slots:
            vs = np.unique(loop_v[np.isin(loop_mat, eye_slots)])
            near = (np.abs(nx[vs]) < 1.5) & (np.abs(ny[vs]) < 1.5) & (np.abs(nz[vs]) < 1.6)
            if np.any(near):
                eye_y_pts.append(ny[vs[near]])
        if brow_slots:
            vs = np.unique(loop_v[np.isin(loop_mat, brow_slots)])
            near = (np.abs(nx[vs]) < 1.5) & (ny[vs] > -0.60) & (ny[vs] < 0.45) & (np.abs(nz[vs]) < 1.6)
            if np.any(near):
                brow_y_pts.append(ny[vs[near]])
        if mouth_slots:
            vs = np.unique(loop_v[np.isin(loop_mat, mouth_slots)])
            near = (np.abs(nx[vs]) < 1.0) & (ny[vs] > -1.2) & (ny[vs] < 0.2) & (nz[vs] > -0.2) & (nz[vs] < 1.8)
            if np.any(near):
                mouth_y_pts.append(ny[vs[near]])

    if eye_y_pts:
        eye_ny = float(np.median(np.concatenate(eye_y_pts)))
    elif brow_y_pts:
        eye_ny = float(np.median(np.concatenate(brow_y_pts)))
    else:
        eye_ny = 0.06
    eye_ny = float(np.clip(eye_ny, -0.30, 0.45))
    # Filter mouth anchor candidates to central lower face below eyes so eyelid morph sheets do not pull mouth_ny upward
    if mouth_y_pts:
        m_all = np.concatenate(mouth_y_pts)
        m_low = m_all[(m_all < (eye_ny - 0.30)) & (m_all > -0.95)]
        mouth_ny = float(np.median(m_low)) if m_low.size > 0 else min(-0.44, eye_ny - 0.36)
    else:
        mouth_ny = min(-0.44, eye_ny - 0.36)
    mouth_ny = float(np.clip(mouth_ny, -0.82, eye_ny - 0.28))
    nose_ny = 0.55 * eye_ny + 0.45 * mouth_ny
    return {
        "eye_ny": eye_ny,
        "mouth_ny": mouth_ny,
        "nose_ny": nose_ny,
    }


def classify_face_regions_np(
    wcos: np.ndarray,
    subrole_arr: np.ndarray,
    face_pivot_w: np.ndarray,
    face_radii_w: np.ndarray,
    anchors: dict,
) -> np.ndarray:
    """Vectorized 10-region classifier returning int32 array (0=none, 1..10=region id)."""
    n = wcos.shape[0]
    zones = np.zeros(n, dtype=np.int32)
    if n == 0:
        return zones

    nx, ny, nz = _world_to_norm(wcos, face_pivot_w, face_radii_w)
    ax = np.abs(nx)
    eye_ny = float(anchors.get("eye_ny", 0.06))
    mouth_ny = float(anchors.get("mouth_ny", -0.44))
    nose_ny = float(anchors.get("nose_ny", 0.55 * eye_ny + 0.45 * mouth_ny))

    in_head = (ax < 1.8) & (ny > -1.5) & (ny < 1.6) & (np.abs(nz) < 1.8)

    # 3 = BROW_LASH -> 5
    m_brow = (subrole_arr == SUBROLE_BROW_LASH) & in_head
    zones[m_brow] = 5

    # 4 = EYE -> 3
    m_eye = (subrole_arr == SUBROLE_EYE) & in_head
    zones[m_eye] = 3

    # 5 = MOUTH -> 8 lower / 5 upper (upper eyelid morphs near eye row map to 5)
    m_mouth = (subrole_arr == SUBROLE_MOUTH) & in_head
    if np.any(m_mouth):
        m_is_lip = (ax[m_mouth] < 0.38) & (ny[m_mouth] < (eye_ny - 0.26))
        zones[m_mouth] = np.where(m_is_lip, np.where(ny[m_mouth] < mouth_ny, 8, 5), 5)

    # 2 = NECK_BODY (neck, collarbone, upper shoulders)
    m_neck = (subrole_arr == SUBROLE_NECK_BODY) & (ny >= -2.9) & (ny <= 0.25) & (ax < 2.4) & (np.abs(nz) < 2.2)
    if np.any(m_neck):
        nnx = nx[m_neck]
        nax = ax[m_neck]
        nny = ny[m_neck]
        nnz = nz[m_neck]
        c_mask = (nny > -1.75) & (nny < -1.00) & (nax < 0.55)
        neck_cz = 0.5 * (float(nnz[c_mask].min()) + float(nnz[c_mask].max())) if np.any(c_mask) else -0.35
        back_z_thresh = neck_cz - 0.08
        nz_out = np.where(nny > -2.05, 3, 4)
        # Under-chin neck shadow band (visible on front neck above collarbone)
        m_chin_band = (nny > (-1.38 + 0.32 * nax)) & (nnz >= back_z_thresh)
        nz_out = np.where(m_chin_band, 5, nz_out)
        # Side neck & shoulders
        m_side = nax > 0.52
        side_lo = np.where(nnx > 0.0, 7, 6)
        side_hi = np.where(nnx > 0.0, 1, 2)
        nz_out = np.where(m_side, np.where(nny < -1.10, side_lo, side_hi), nz_out)
        # Back of neck (strictly behind neck centerline so front neck stays green/olive)
        m_back = (nnz < back_z_thresh) & (nax < 0.72)
        nz_out = np.where(m_back, np.where(nny > -1.85, 9, 10), nz_out)
        zones[m_neck] = nz_out

    # 1 = FACE
    m_face = subrole_arr == SUBROLE_FACE
    if np.any(m_face):
        fnx = nx[m_face]
        fax = ax[m_face]
        fny = ny[m_face]
        fnz = nz[m_face]

        # Front forehead / cheek curved split
        split_y = eye_ny - 0.14 - 0.10 * np.exp(-np.square((fax - 0.36) / 0.24))
        fz_out = np.where(fny > split_y, 3, 4)

        # Chin underside band
        fz_out = np.where((fny < -0.86) & (fnz < 0.55), 5, fz_out)

        # Nose bridge shadow triangle (region 02)
        nd_t = 1.0 - np.abs(fny - nose_ny) / 0.16
        m_nose = (fny > (nose_ny - 0.12)) & (fny < (nose_ny + 0.16)) & (fnx > -0.075 * np.maximum(nd_t, 0.0)) & (fnx < 0.015)
        fz_out = np.where(m_nose, 2, fz_out)

        # Mouth ellipse on face surface (upper=05, lower=08)
        mx_t = fax / 0.21
        lo_lip = mouth_ny - 0.08 * (1.0 - mx_t * mx_t)
        hi_lip = mouth_ny + 0.065 * (1.0 - mx_t)
        m_lip = (fax < 0.21) & (fnz > 0.20) & (fny > lo_lip) & (fny < hi_lip)
        fz_out = np.where(m_lip, np.where(fny < mouth_ny, 8, 5), fz_out)

        # Side head / ears (01 / 02) + Side A jaw wedge (05)
        m_side = (fax > 0.74) | (fnz < 0.16)
        side_col = np.where(fnx > 0.0, 1, 2)
        m_jaw_wedge = (fnx > 0.0) & (fny > -0.72) & (fny < -0.40) & (fnz > -0.08) & (fnz < 0.32)
        side_col = np.where(m_jaw_wedge, 5, side_col)
        fz_out = np.where(m_side, side_col, fz_out)

        # Back head / upper-lower nape (09 / 10)
        m_back = (fnz < -0.18) & (fax < 0.68)
        fz_out = np.where(m_back, np.where(fny > -0.55, 9, 10), fz_out)

        zones[m_face] = fz_out

    return zones


def _write_attr(mesh, name: str, attr_type: str, domain: str, data_flat: np.ndarray):
    attr = mesh.color_attributes.get(name)
    if attr is not None and (attr.data_type != attr_type or attr.domain != domain):
        mesh.color_attributes.remove(attr)
        attr = None
    if attr is None:
        attr = mesh.color_attributes.new(name=name, type=attr_type, domain=domain)
    prop = "color_srgb" if attr_type == "BYTE_COLOR" else "color"
    attr.data.foreach_set(prop, np.ascontiguousarray(data_flat, dtype=np.float32).ravel())
    return attr


def bake_face_regions_on_mesh(
    obj,
    slot_roles: dict,
    face_pivot_w: np.ndarray,
    face_radii_w: np.ndarray,
    anchors: dict,
    set_active: bool = False,
) -> dict:
    """Write FaceRegions (BYTE POINT), FaceRegionsSharp (BYTE CORNER), and CG_FN_VREG (FLOAT CORNER)."""
    mesh = obj.data
    nv = len(mesh.vertices)
    np_polys = len(mesh.polygons)
    nl = len(mesh.loops)
    if nv == 0 or np_polys == 0 or nl == 0:
        return {"has_regions": False, "zone_counts": {}}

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

    max_slot = max(int(loop_mat.max()), len(obj.material_slots) - 1, 0)
    slot_sr = np.zeros(max_slot + 1, dtype=np.int32)
    for si, role in slot_roles.items():
        if si <= max_slot:
            sr = role.get("head_subrole")
            if sr is None:
                mat_nm = obj.material_slots[si].material.name if (si < len(obj.material_slots) and obj.material_slots[si].material) else ""
                sr = classify_head_subrole(role.get("entry", {}), mat_nm)
            slot_sr[si] = int(sr)

    # World positions of vertices & polygon centers
    mw = np.array(obj.matrix_world, dtype=np.float32)
    rot_w = mw[:3, :3]
    inv_rot_w = np.linalg.inv(rot_w)
    wcos = cos @ rot_w.T + mw[:3, 3]

    # Per-vertex dominant subrole (higher priority wins for shared boundary vertices)
    v_sr = np.zeros(nv, dtype=np.int32)
    np.maximum.at(v_sr, loop_v, slot_sr[loop_mat])
    v_zones = classify_face_regions_np(wcos, v_sr, face_pivot_w, face_radii_w, anchors)

    # Per-polygon center classification for razor-sharp FaceRegionsSharp
    p_centers = np.empty(np_polys * 3, dtype=np.float32)
    mesh.polygons.foreach_get("center", p_centers)
    p_centers = p_centers.reshape(-1, 3)
    wp_centers = p_centers @ rot_w.T + mw[:3, 3]
    p_sr = slot_sr[np.clip(mat_ids, 0, max_slot)]
    p_zones = classify_face_regions_np(wp_centers, p_sr, face_pivot_w, face_radii_w, anchors)
    l_zones = p_zones[poly_of_loop]

    # Build sRGB RGBA arrays
    v_rgba = np.zeros((nv, 4), dtype=np.float32)
    v_valid = v_zones > 0
    if np.any(v_valid):
        v_rgba[v_valid, :3] = FACE_REGION_PALETTE_SRGB[v_zones[v_valid] - 1]
        v_rgba[v_valid, 3] = 1.0

    l_rgba = np.zeros((nl, 4), dtype=np.float32)
    l_valid = l_zones > 0
    if np.any(l_valid):
        l_rgba[l_valid, :3] = FACE_REGION_PALETTE_SRGB[l_zones[l_valid] - 1]
        l_rgba[l_valid, 3] = 1.0

    attr_pt = _write_attr(mesh, "FaceRegions", "BYTE_COLOR", "POINT", v_rgba)
    _write_attr(mesh, "FaceRegionsSharp", "BYTE_COLOR", "CORNER", l_rgba)

    # CG_FN_VREG: smooth hybrid Ellipsoid (0.55) + 10-region proxy (0.45) on Face; pure 10-region proxy on Neck/Body (1:1 Godot parity)
    raw_n_l = _safe_normalize_rows(v_norms, np.array([0.0, -1.0, 0.0], dtype=np.float32))
    v_n_local = raw_n_l.copy()
    v_bias = np.ones(nv, dtype=np.float32)
    if np.any(v_valid):
        n_zone_b = REGION_PROXY_NORMALS_B[v_zones[v_valid] - 1].copy()
        is_v_face = v_sr[v_valid] == SUBROLE_FACE
        if np.any(is_v_face):
            rel_b = wcos[v_valid][is_v_face] - face_pivot_w[None, :]
            rel_g = np.stack([rel_b[:, 0], rel_b[:, 2], -rel_b[:, 1]], axis=1)
            rad_g = np.maximum(np.array([face_radii_w[0], face_radii_w[2], face_radii_w[1]], dtype=np.float32), 0.005)
            fwd_g = np.array([0.0, 0.0, 1.0], dtype=np.float32)
            d_ell = rel_g + fwd_g[None, :] * (rad_g[2] * 0.35)
            r2_ell = rad_g * rad_g * np.array([1.15 * 1.15, 1.15 * 1.15, 1.35 * 1.35], dtype=np.float32)
            n_ell_g = _safe_normalize_rows(d_ell / np.maximum(r2_ell[None, :], 1e-5), fwd_g)
            n_ell_b = np.stack([n_ell_g[:, 0], -n_ell_g[:, 2], n_ell_g[:, 1]], axis=1)
            n_zone_b[is_v_face] = _safe_normalize_rows(
                n_ell_b * 0.55 + n_zone_b[is_v_face] * 0.45, n_ell_b
            )
        n_loc = _safe_normalize_rows(n_zone_b @ inv_rot_w.T, np.array([0.0, -1.0, 0.0], dtype=np.float32))
        v_n_local[v_valid] = n_loc
        v_bias[v_valid] = REGION_SHADOW_BIAS[v_zones[v_valid] - 1]
    l_n_local = v_n_local[loop_v]
    l_bias = v_bias[loop_v]
    vreg_packed = np.empty((nl, 4), dtype=np.float32)
    vreg_packed[:, :3] = l_n_local * 0.5 + 0.5
    vreg_packed[:, 3] = l_bias
    _write_attr(mesh, "CG_FN_VREG", "FLOAT_COLOR", "CORNER", vreg_packed)

    if set_active:
        mesh.color_attributes.active_color = attr_pt
        try:
            idx = mesh.color_attributes.find("FaceRegions")
            if idx >= 0:
                mesh.color_attributes.render_color_index = idx
        except Exception:
            pass

    uniq, cnts = np.unique(l_zones[l_valid], return_counts=True)
    zone_counts = {int(k): int(v) for k, v in zip(uniq, cnts)}
    return {
        "has_regions": bool(np.any(l_valid)),
        "zone_counts": zone_counts,
        "valid_verts": int(np.sum(v_valid)),
        "valid_loops": int(np.sum(l_valid)),
    }
