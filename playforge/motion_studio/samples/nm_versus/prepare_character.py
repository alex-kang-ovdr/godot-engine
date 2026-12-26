"""Convert BladeDemo-REA Eve and Tachy .blend outputs into clean glTF 2.0 GLBs.

Read-only on C:/Temp/BladeDemo-REA.
Fixes:
  1. CUE4Parse conjugated local quaternions in raw GLB skeletons.
  2. Active open-mouth facial shape keys (ME03_162 / voice) reset to Basis.
  3. Unifies body, face, bangs, ponytail, and hairpin onto one single armature.
  4. Strips 0-alpha occlusion/helper polygons that turn black in Godot.
  5. Evaluates Blender shader node trees into packed PNGs wired directly to
     Principled BSDF for faithful glTF 2.0 export.
  6. Runs a pre-export Blender depsgraph deformation audit.
"""
from __future__ import annotations

import hashlib
import heapq
import json
import math
import shutil
import struct
import sys
from pathlib import Path

BLENDERLIB = Path(r"C:\Temp\BladeDemo-REA\blenderlib")
if str(BLENDERLIB) not in sys.path:
    sys.path.insert(0, str(BLENDERLIB))

import bpy
import numpy as np
from mathutils import Euler, Matrix, Quaternion, Vector

SOURCE_ROOT = Path(r"C:\Temp\BladeDemo-REA")
DEMO_DIR = Path(__file__).resolve().parent
LOCAL_DIR = DEMO_DIR.parents[2] / "local" / "nm"
ARCHIVE_DIR = Path(r"D:\Github\output\MotionStudio\incoming\character_pack")


def linear_to_srgb(x: np.ndarray) -> np.ndarray:
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(x, 1.0 / 2.4) - 0.055)


def srgb_to_linear(x: np.ndarray) -> np.ndarray:
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.04045, x / 12.92, np.power((x + 0.055) / 1.055, 2.4))


def read_image_rgba(img: bpy.types.Image) -> np.ndarray:
    """Return HxWx4 float32 array in the image's stored space (linear for Non-Color, sRGB for sRGB? Blender pixels = raw byte/255)."""
    w, h = img.size[0], img.size[1]
    buf = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(buf)
    return buf.reshape((h, w, 4))


def resize_rgba(arr: np.ndarray, target_w: int, target_h: int) -> np.ndarray:
    h, w, c = arr.shape
    if w == target_w and h == target_h:
        return arr
    # Bilinear resize in numpy (handles integer downsample cleanly too).
    ys = (np.arange(target_h, dtype=np.float32) + 0.5) * (h / target_h) - 0.5
    xs = (np.arange(target_w, dtype=np.float32) + 0.5) * (w / target_w) - 0.5
    ys = np.clip(ys, 0.0, h - 1.0)
    xs = np.clip(xs, 0.0, w - 1.0)
    y0 = np.floor(ys).astype(np.int32)
    x0 = np.floor(xs).astype(np.int32)
    y1 = np.minimum(y0 + 1, h - 1)
    x1 = np.minimum(x0 + 1, w - 1)
    wy = (ys - y0)[:, None, None]
    wx = (xs - x0)[None, :, None]
    top = arr[y0][:, x0] * (1.0 - wx) + arr[y0][:, x1] * wx
    bot = arr[y1][:, x0] * (1.0 - wx) + arr[y1][:, x1] * wx
    return (top * (1.0 - wy) + bot * wy).astype(np.float32)


def sample_rgba(arr: np.ndarray, u: np.ndarray, v: np.ndarray) -> np.ndarray:
    """Bilinear sample HxWx4 array with CLAMP/EXTEND at UV coords (u, v)."""
    h, w, _ = arr.shape
    x = np.clip(u, 0.0, 1.0) * (w - 1)
    y = np.clip(v, 0.0, 1.0) * (h - 1)
    x0 = np.floor(x).astype(np.int32)
    y0 = np.floor(y).astype(np.int32)
    x1 = np.minimum(x0 + 1, w - 1)
    y1 = np.minimum(y0 + 1, h - 1)
    fx = (x - x0)[..., None]
    fy = (y - y0)[..., None]
    top = arr[y0, x0] * (1.0 - fx) + arr[y0, x1] * fx
    bot = arr[y1, x0] * (1.0 - fx) + arr[y1, x1] * fx
    return top * (1.0 - fy) + bot * fy


def make_packed_image(name: str, rgba: np.ndarray, colorspace: str = "sRGB", alpha: bool = False) -> bpy.types.Image:
    h, w, _ = rgba.shape
    old = bpy.data.images.get(name)
    if old is not None:
        bpy.data.images.remove(old)
    img = bpy.data.images.new(name=name, width=w, height=h, alpha=alpha, float_buffer=False)
    img.colorspace_settings.name = colorspace
    img.alpha_mode = "STRAIGHT" if alpha else "NONE"
    out = np.clip(rgba, 0.0, 1.0).astype(np.float32)
    if not alpha:
        out[..., 3] = 1.0
    img.pixels.foreach_set(out.ravel())
    img.pack()
    return img


def downsample_image_node(img: bpy.types.Image, max_size: int = 2048) -> bpy.types.Image:
    w, h = img.size[0], img.size[1]
    if max(w, h) <= max_size:
        return img
    scale = max_size / max(w, h)
    nw, nh = max(1, int(round(w * scale))), max(1, int(round(h * scale)))
    cs = img.colorspace_settings.name
    alpha = img.alpha_mode != "NONE"
    arr = read_image_rgba(img)
    arr_small = resize_rgba(arr, nw, nh)
    new_img = make_packed_image(f"{img.name}_{nw}", arr_small, colorspace=cs, alpha=alpha)
    print(f"    downsampled {img.name} ({w}x{h} -> {nw}x{nh}, cs={cs})")
    return new_img


def load_glb_joints(glb_path: Path) -> list[dict]:
    """Read skeleton joints from raw CUE4Parse GLB and fix conjugated quaternions."""
    with open(glb_path, "rb") as f:
        magic, ver, length = struct.unpack("<4sII", f.read(12))
        assert magic == b"glTF", f"Bad GLB magic in {glb_path}"
        clen, ctype = struct.unpack("<I4s", f.read(8))
        assert ctype == b"JSON"
        gltf = json.loads(f.read(clen))
    nodes = gltf["nodes"]
    skin = gltf["skins"][0]
    joint_set = set(skin["joints"])
    parent_map: dict[int, int] = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent_map[c] = i

    # glTF Y-up -> Blender Z-up: (gx, gy, gz) -> (gx, -gz, gy)
    C = Matrix((
        (1.0, 0.0, 0.0, 0.0),
        (0.0, 0.0, -1.0, 0.0),
        (0.0, 1.0, 0.0, 0.0),
        (0.0, 0.0, 0.0, 1.0),
    ))
    C_inv = C.inverted()
    Rz = Matrix.Rotation(-math.pi * 0.5, 4, "Z")

    # Compute glTF world transform per node with conjugated local quaternion.
    gltf_world: dict[int, Matrix] = {}

    def get_gltf_world(idx: int) -> Matrix:
        if idx in gltf_world:
            return gltf_world[idx]
        n = nodes[idx]
        M = Matrix.Identity(4)
        if "translation" in n:
            t = n["translation"]
            M = Matrix.Translation((t[0], t[1], t[2]))
        if "rotation" in n:
            x, y, z, w = n["rotation"]
            # CUE4Parse exports conjugated local quaternions; negate vector part.
            q = Quaternion((w, -x, -y, -z)).normalized()
            M = M @ q.to_matrix().to_4x4()
        if "scale" in n:
            s = n["scale"]
            S = Matrix.Diagonal((s[0], s[1], s[2], 1.0))
            M = M @ S
        p = parent_map.get(idx)
        if p is not None and p in joint_set:
            M = get_gltf_world(p) @ M
        gltf_world[idx] = M
        return M

    # Ensure topological order (parent before child).
    order: list[int] = []
    visited: set[int] = set()

    def visit(idx: int) -> None:
        if idx in visited:
            return
        p = parent_map.get(idx)
        if p is not None and p in joint_set:
            visit(p)
        visited.add(idx)
        order.append(idx)

    for j in skin["joints"]:
        visit(j)

    result = []
    for idx in order:
        n = nodes[idx]
        p = parent_map.get(idx)
        pname = nodes[p]["name"] if (p is not None and p in joint_set) else None
        M_gltf = get_gltf_world(idx)
        M_bl = C @ M_gltf @ C_inv
        M_final = Rz @ M_bl
        result.append({
            "name": n["name"],
            "parent": pname,
            "matrix": M_final,
        })
    return result


def build_armature(name: str, joints: list[dict]) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new(name + "_Data")
    arm_obj = bpy.data.objects.new(name, arm_data)
    bpy.context.scene.collection.objects.link(arm_obj)
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    ebones = arm_data.edit_bones
    created: dict[str, bpy.types.EditBone] = {}
    for j in joints:
        eb = ebones.new(j["name"])
        mat = j["matrix"]
        head = mat.to_translation()
        # Keep orthonormal rotation and non-degenerate length >= 0.03m.
        eb.head = head
        y_axis = Vector(mat.col[1][:3]).normalized()
        if y_axis.length < 1e-4:
            y_axis = Vector((0.0, 1.0, 0.0))
        eb.tail = head + y_axis * 0.04
        eb.matrix = Matrix.Translation(head) @ mat.to_3x3().normalized().to_4x4()
        eb.length = 0.04
        if j["parent"] is not None:
            eb.parent = created[j["parent"]]
            eb.use_connect = False
        created[j["name"]] = eb
    bpy.ops.object.mode_set(mode="OBJECT")
    return arm_obj


def clear_shape_keys_to_basis(mesh_obj: bpy.types.Object) -> None:
    sk = mesh_obj.data.shape_keys
    if not sk:
        return
    print(f"    clearing {len(sk.key_blocks)} shape keys on {mesh_obj.name} to Basis")
    for kb in sk.key_blocks:
        kb.value = 0.0
    basis = sk.key_blocks[0]
    basis.value = 1.0
    mesh_obj.active_shape_key_index = 0
    bpy.ops.object.select_all(action="DESELECT")
    mesh_obj.select_set(True)
    bpy.context.view_layer.objects.active = mesh_obj
    bpy.ops.object.shape_key_remove(all=True, apply_mix=False)


def remove_faces_by_materials(mesh_obj: bpy.types.Object, drop_names: set[str]) -> None:
    me = mesh_obj.data
    drop_slots = {i for i, m in enumerate(me.materials) if m and m.name.split(".")[0] in drop_names}
    if not drop_slots:
        return
    bpy.ops.object.select_all(action="DESELECT")
    mesh_obj.select_set(True)
    bpy.context.view_layer.objects.active = mesh_obj
    bpy.ops.object.mode_set(mode="EDIT")
    import bmesh
    bm = bmesh.from_edit_mesh(me)
    bm.faces.ensure_lookup_table()
    to_del = [f for f in bm.faces if f.material_index in drop_slots]
    if to_del:
        print(f"    removed {len(to_del)} helper faces from {mesh_obj.name} (slots={sorted(drop_slots)})")
        bmesh.ops.delete(bm, geom=to_del, context="FACES")
        bmesh.update_edit_mesh(me)
    bpy.ops.object.mode_set(mode="OBJECT")
    # Remove unused material slots in descending index order.
    for slot_idx in sorted(drop_slots, reverse=True):
        mesh_obj.active_material_index = slot_idx
        bpy.ops.object.material_slot_remove()


def assign_single_bone(mesh_obj: bpy.types.Object, bone_name: str) -> None:
    mesh_obj.vertex_groups.clear()
    vg = mesh_obj.vertex_groups.new(name=bone_name)
    vg.add(list(range(len(mesh_obj.data.vertices))), 1.0, "REPLACE")


EZ_HAIR_SECTORS = [
    ("EzHair_Side_R", -105.0, -70.0),
    ("EzHair_Side_RF", -70.0, -42.0),
    ("EzHair_Bang_R1", -42.0, -21.0),
    ("EzHair_Bang_CR", -21.0, 0.0),
    ("EzHair_Bang_CL", 0.0, 21.0),
    ("EzHair_Bang_L1", 21.0, 42.0),
    ("EzHair_Side_LF", 42.0, 70.0),
    ("EzHair_Side_L", 70.0, 105.0),
]


def _classify_eve_hair_islands(me: bpy.types.Mesh) -> tuple[np.ndarray, np.ndarray, np.ndarray, list[list[int]], dict[int, set[int]]]:
    """Partition Eve's hair vertices into mutually exclusive Front Bangs / Side Hair / Scalp masks by island grain."""
    n_verts = len(me.vertices)
    coords = np.empty(n_verts * 3, dtype=np.float32)
    me.vertices.foreach_get("co", coords)
    coords = coords.reshape((n_verts, 3))

    adj: dict[int, set[int]] = {}
    for poly in me.polygons:
        vs = poly.vertices
        nv = len(vs)
        for j in range(nv):
            u = int(vs[j])
            v = int(vs[(j + 1) % nv])
            if u == v:
                continue
            adj.setdefault(u, set()).add(v)
            adj.setdefault(v, set()).add(u)

    bang_mask = np.zeros(n_verts, dtype=bool)
    side_mask = np.zeros(n_verts, dtype=bool)
    islands: list[list[int]] = []
    visited: set[int] = set()
    for start in adj:
        if start in visited:
            continue
        comp: list[int] = []
        stack = [start]
        visited.add(start)
        while stack:
            u = stack.pop()
            comp.append(u)
            for w in adj[u]:
                if w not in visited:
                    visited.add(w)
                    stack.append(w)
        islands.append(comp)
        c_arr = coords[comp]
        cx = float(c_arr[:, 0].mean())
        cy = float(c_arr[:, 1].mean())
        cz = float(c_arr[:, 2].mean())
        abs_ang = abs(math.degrees(math.atan2(cx, -cy)))
        top_i = int(c_arr[:, 2].argmax())
        bot_i = int(c_arr[:, 2].argmin())
        flow = c_arr[bot_i] - c_arr[top_i]
        flen = float(np.linalg.norm(flow))
        flow_y = float(flow[1] / flen) if flen > 0.005 else 0.0

        # True forward/downward forehead bangs vs backward-sweeping temple/side locks.
        if cy < -0.025 and cz < 1.695 and abs_ang < 44.0 and flow_y <= 0.025:
            bang_mask[comp] = True
        elif cy <= 0.025 and cz < 1.695 and abs_ang <= 105.0:
            side_mask[comp] = True
    scalp_mask = ~(bang_mask | side_mask)
    return bang_mask, side_mask, scalp_mask, islands, adj


def _closest_point_on_segment(p: np.ndarray, a: np.ndarray, b: np.ndarray) -> np.ndarray:
    ab = b - a
    denom = float(np.dot(ab, ab))
    if denom < 1e-10:
        return a
    t = np.clip((p - a) @ ab / denom, 0.0, 1.0)
    return a + t[:, None] * ab[None, :]


def _compute_bangs_stiff_alpha(me: bpy.types.Mesh, is_tachy: bool) -> np.ndarray:
    """Compute per-vertex root-to-tip stiffness gradient [0.06..1.0] along each hair-card island."""
    n_verts = len(me.vertices)
    stiff_alpha = np.ones(n_verts, dtype=np.float32)
    if n_verts == 0:
        return stiff_alpha

    coords = np.empty(n_verts * 3, dtype=np.float32)
    me.vertices.foreach_get("co", coords)
    coords = coords.reshape((n_verts, 3))

    if is_tachy:
        bangs_slots = {
            i for i, m in enumerate(me.materials)
            if m and "bangs" in m.name.lower()
        }
        if not bangs_slots:
            return stiff_alpha
        target_polys = [p for p in me.polygons if p.material_index in bangs_slots]
        if not target_polys:
            return stiff_alpha
        adj: dict[int, set[int]] = {}
        for poly in target_polys:
            vs = poly.vertices
            nv = len(vs)
            for j in range(nv):
                u = int(vs[j])
                v = int(vs[(j + 1) % nv])
                if u == v:
                    continue
                adj.setdefault(u, set()).add(v)
                adj.setdefault(v, set()).add(u)
        visited: set[int] = set()
        islands: list[list[int]] = []
        for start in adj:
            if start in visited:
                continue
            comp: list[int] = []
            stack = [start]
            visited.add(start)
            while stack:
                u = stack.pop()
                comp.append(u)
                for w in adj[u]:
                    if w not in visited:
                        visited.add(w)
                        stack.append(w)
            islands.append(comp)
        bang_mask = np.zeros(n_verts, dtype=bool)
        side_mask = np.zeros(n_verts, dtype=bool)
        for comp in islands:
            bang_mask[comp] = True
    else:
        bang_mask, side_mask, _scalp_mask, islands, adj = _classify_eve_hair_islands(me)

    t_card = np.zeros(n_verts, dtype=np.float32)
    in_scope = np.zeros(n_verts, dtype=bool)
    for comp in islands:
        in_scope[comp] = True
        c_arr = coords[comp]
        is_bang_isl = bool(bang_mask[comp[0]])
        is_side_isl = bool(side_mask[comp[0]])
        if not is_tachy and not (is_bang_isl or is_side_isl):
            continue
        # Grain-specific root scoring: Front Bangs root is top-back crown; Side Hair root is top-front temple.
        if is_side_isl and not is_tachy:
            scores = c_arr[:, 2] - 0.35 * c_arr[:, 1]
        else:
            scores = c_arr[:, 2] + 0.65 * c_arr[:, 1]
        s_min = float(scores.min())
        s_max = float(scores.max())
        s_span = max(0.0, s_max - s_min)
        if s_span < 1e-5:
            continue
        thresh = s_max - max(0.004, 0.10 * s_span)

        # Multi-source edge-length Dijkstra from the island's root edge.
        dist: dict[int, float] = {}
        pq: list[tuple[float, int]] = []
        for idx_l, vid in enumerate(comp):
            if float(scores[idx_l]) >= thresh:
                dist[vid] = 0.0
                heapq.heappush(pq, (0.0, vid))
        while pq:
            d, u = heapq.heappop(pq)
            if d > dist.get(u, float("inf")):
                continue
            pu = coords[u]
            for w in adj[u]:
                nd = d + float(np.linalg.norm(coords[w] - pu))
                if nd < dist.get(w, float("inf")):
                    dist[w] = nd
                    heapq.heappush(pq, (nd, w))
        max_d = max(dist.values()) if dist else 0.0
        if max_d > 1e-6:
            for vid, d in dist.items():
                t_card[vid] = float(np.clip(d / max_d, 0.0, 1.0))

    z = coords[:, 2]
    if is_tachy:
        t_global = np.clip((1.665 - z) / (1.665 - 1.460), 0.0, 1.0)
        t_eff = np.clip(t_card * (0.45 + 0.55 * t_global), 0.0, 1.0)
        sm = t_eff * t_eff * (3.0 - 2.0 * t_eff)
        grad = np.clip((1.0 - sm) ** 1.25, 0.08, 1.0)
        stiff_alpha[in_scope] = grad[in_scope].astype(np.float32)
    else:
        # Side hair keeps temple root and upper-mid locked, softening gently only near bottom wisp tips.
        t_side = np.clip((t_card - 0.68) / 0.32, 0.0, 1.0)
        sm_side = t_side * t_side * (3.0 - 2.0 * t_side)
        stiff_alpha[side_mask] = (1.0 - 0.50 * sm_side[side_mask]).astype(np.float32)

        # Front bangs soften smoothly from 1.0 at scalp root edge down to 0.04 at card tip for skyward flutter.
        t_global = np.clip((1.682 - z) / (1.682 - 1.560), 0.0, 1.0)
        t_eff = np.clip(t_card * (0.45 + 0.55 * t_global), 0.0, 1.0)
        sm = t_eff * t_eff * (3.0 - 2.0 * t_eff)
        stiff_alpha[bang_mask] = np.clip((1.0 - sm[bang_mask]) ** 1.35, 0.04, 1.0).astype(np.float32)

    return stiff_alpha


def paint_bangs_vertex_alpha_stiffness(mesh_obj: bpy.types.Object, is_tachy: bool) -> None:
    """Bake root-to-tip stiffness gradient into COLOR_0.a on hair bangs mesh (call after face sorting)."""
    me = mesh_obj.data
    stiff_alpha = _compute_bangs_stiff_alpha(me, is_tachy=is_tachy)

    if len(me.color_attributes) == 0:
        attr = me.color_attributes.new(name="Color", type="BYTE_COLOR", domain="CORNER")
    else:
        attr = me.color_attributes[0]
    me.color_attributes.active_index = 0
    me.color_attributes.render_color_index = 0

    if attr.domain == "CORNER":
        n_loops = len(me.loops)
        v_ids = np.empty(n_loops, dtype=np.int32)
        me.loops.foreach_get("vertex_index", v_ids)
        rgba = np.ones((n_loops, 4), dtype=np.float32)
        rgba[:, 3] = stiff_alpha[v_ids]
        attr.data.foreach_set("color", rgba.ravel())
    else:
        n_verts = len(me.vertices)
        rgba = np.ones((n_verts, 4), dtype=np.float32)
        rgba[:, 3] = stiff_alpha
        attr.data.foreach_set("color", rgba.ravel())

    me.update()
    if is_tachy:
        bslots = {i for i, m in enumerate(me.materials) if m and "bangs" in m.name.lower()}
        bverts = sorted({int(v) for p in me.polygons if p.material_index in bslots for v in p.vertices})
        bvals = stiff_alpha[bverts] if bverts else stiff_alpha
        print(f"    painted COLOR_0.a stiffness on {mesh_obj.name}: domain={attr.domain} min={float(bvals.min()):.3f} max={float(bvals.max()):.3f} bangs_avg={float(bvals.mean()):.3f}")
    else:
        bang_mask, side_mask, _scalp, _isl, _adj = _classify_eve_hair_islands(me)
        bvals = stiff_alpha[bang_mask] if bang_mask.any() else stiff_alpha
        svals = stiff_alpha[side_mask] if side_mask.any() else stiff_alpha
        print(f"    painted COLOR_0.a stiffness on {mesh_obj.name}: domain={attr.domain} bang_min={float(bvals.min()):.3f} bang_avg={float(bvals.mean()):.3f} side_min={float(svals.min()):.3f} side_avg={float(svals.mean()):.3f}")


def plant_eve_hair_bones(arm_obj: bpy.types.Object, hair_obj: bpy.types.Object) -> list[dict]:
    """Plant 8x3=24 EzHair_* bones on Eve's actual bangs/side-lock geometry and paint smooth weights."""
    me = hair_obj.data
    n_verts = len(me.vertices)
    coords = np.empty(n_verts * 3, dtype=np.float32)
    me.vertices.foreach_get("co", coords)
    coords = coords.reshape((n_verts, 3))

    # Final Blender space: +X left, -Y forward, +Z up. Head center ~ (0, 0, 1.59).
    ang_deg = np.degrees(np.arctan2(coords[:, 0], -coords[:, 1]))
    mobile_mask = (coords[:, 1] < 0.03) & (coords[:, 2] < 1.695)
    bang_mask, side_mask, scalp_mask, _isl, _adj = _classify_eve_hair_islands(me)

    chains = []
    for cname, lo, hi in EZ_HAIR_SECTORS:
        group_mask = bang_mask if "Bang_" in cname else side_mask
        sel = coords[group_mask & (ang_deg >= lo) & (ang_deg < hi)]
        if len(sel) < 16:
            sel = coords[mobile_mask & (ang_deg >= lo) & (ang_deg < hi)]
        assert len(sel) >= 16, f"Sector {cname} too few vertices: {len(sel)}"
        zs = sel[:, 2]
        # 4 control points along hairline (90% height) -> tip (5% height).
        qs = [0.90, 0.62, 0.34, 0.05]
        pts = []
        for q in qs:
            zq = float(np.quantile(zs, q))
            band = sel[np.abs(zs - zq) <= max(0.012, (zs.max() - zs.min()) * 0.14)]
            if len(band) == 0:
                band = sel
            pts.append(band.mean(axis=0).astype(np.float64))
        # Ensure strictly descending Z so every planted bone has clean length >= 0.015m.
        for k in range(3):
            diff = pts[k + 1] - pts[k]
            if float(np.linalg.norm(diff)) < 0.015:
                pts[k + 1] = pts[k] + np.array([0.0, 0.0, -0.018], dtype=np.float64)
        chains.append({"name": cname, "points": pts})

    # Add the 24 edit bones onto EveRig under Bip001-Head.
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    ebones = arm_obj.data.edit_bones
    head_eb = ebones["Bip001-Head"]
    head_center = Vector((0.0, 0.0, 1.59))

    planted_segments = []
    for ch in chains:
        cname = ch["name"]
        pts = ch["points"]
        parent_eb = head_eb
        for k in range(3):
            bname = f"{cname}_{k + 1:02d}"
            p0 = Vector((float(pts[k][0]), float(pts[k][1]), float(pts[k][2])))
            p1 = Vector((float(pts[k + 1][0]), float(pts[k + 1][1]), float(pts[k + 1][2])))
            eb = ebones.new(bname)
            eb.head = p0
            eb.tail = p1
            eb.parent = parent_eb
            eb.use_connect = False
            # Align roll so local +Z points outward from head center.
            outward = (p0 - head_center).normalized()
            eb.align_roll(outward)
            parent_eb = eb
            planted_segments.append((bname, pts[k].astype(np.float32), pts[k + 1].astype(np.float32)))
    bpy.ops.object.mode_set(mode="OBJECT")
    print(f"    planted {len(planted_segments)} hair bones across {len(chains)} chains on {arm_obj.name} (total={len(arm_obj.data.bones)})")

    # Smooth procedural skin weight painting on CH_P_EVE_Hair_Seperate_001-1_Hair_V01.
    hair_obj.vertex_groups.clear()
    vg_head = hair_obj.vertex_groups.new(name="Bip001-Head")
    vgs = {bname: hair_obj.vertex_groups.new(name=bname) for bname, _, _ in planted_segments}

    # Precompute distance matrix (n_verts x 24) to each planted bone segment.
    n_seg = len(planted_segments)
    dists = np.empty((n_verts, n_seg), dtype=np.float32)
    for s, (_, a, b) in enumerate(planted_segments):
        cp = _closest_point_on_segment(coords, a, b)
        dists[:, s] = np.linalg.norm(coords - cp, axis=1)

    sigma = 0.028
    inv_2s2 = 1.0 / (2.0 * sigma * sigma)
    abs_ang = np.abs(ang_deg)
    stiff_alpha = _compute_bangs_stiff_alpha(me, is_tachy=False)
    bang_seg_idx = np.array([si for si, (bn, _, _) in enumerate(planted_segments) if "Bang_" in bn], dtype=np.int32)
    side_seg_idx = np.array([si for si, (bn, _, _) in enumerate(planted_segments) if "Side_" in bn], dtype=np.int32)

    for i in range(n_verts):
        if bool(scalp_mask[i]):
            vg_head.add([i], 1.0, "REPLACE")
            continue
        is_bang_v = bool(bang_mask[i])
        z = float(coords[i, 2])
        aa = float(abs_ang[i])
        y = float(coords[i, 1])
        # Strict group isolation: zero skin weight cross-bleed between Front Bangs and Side Hair.
        h_z = np.clip((z - 1.662) / (1.688 - 1.662), 0.0, 1.0) if is_bang_v else np.clip((z - 1.655) / (1.682 - 1.655), 0.0, 1.0)
        h_a = np.clip((aa - 100.0) / (112.0 - 100.0), 0.0, 1.0)
        h_y = np.clip((y - 0.015) / (0.045 - 0.015), 0.0, 1.0)
        sa = float(stiff_alpha[i])
        alpha_head = (sa ** 3.0) if is_bang_v else (sa ** 1.4)
        head_w = float(max(h_z, h_a, h_y, alpha_head))
        if head_w >= 0.999:
            vg_head.add([i], 1.0, "REPLACE")
            continue
        rem = 1.0 - head_w
        cand_idx = bang_seg_idx if is_bang_v else side_seg_idx
        drow = dists[i, cand_idx]
        keep_k = min(len(cand_idx), 3 if head_w > 0.01 else 4)
        local_top = np.argpartition(drow, keep_k - 1)[:keep_k] if keep_k < len(cand_idx) else np.arange(len(cand_idx))
        top_idx = cand_idx[local_top]
        raw_w = np.exp(-(dists[i, top_idx] ** 2) * inv_2s2)
        wsum = float(raw_w.sum())
        if wsum < 1e-8:
            vg_head.add([i], 1.0, "REPLACE")
            continue
        norm_w = (raw_w / wsum) * rem
        if head_w > 0.01:
            vg_head.add([i], head_w, "REPLACE")
        else:
            norm_w = norm_w / float(norm_w.sum())
        for idx_s, wval in zip(top_idx, norm_w):
            if float(wval) > 1e-4:
                vgs[planted_segments[int(idx_s)][0]].add([i], float(wval), "REPLACE")
    print(f"    isolated skin weights: bang_verts={int(bang_mask.sum())} side_verts={int(side_mask.sum())} scalp_verts={int(scalp_mask.sum())}")
    return chains


def plant_eve_ponytail_chains(arm_obj: bpy.types.Object, tail_obj: bpy.types.Object) -> list[dict]:
    """Split Eve's CH_P_EVE_Hair_PonyTail_2 into 10 Ward-clustered 1-to-1 island chains.

    Blender space before glTF Y-up export: +X = left, -Y = forward, +Y = backward, +Z = up.
    Uses deterministic vertex-weighted Ward agglomerative clustering on 5-height (x, y) 3D
    curve descriptors to discover 1 Core lock (mapped to Ab-TL-HairB02..09) + 9 Ring locks
    (EzTail_01..09, 7 bones each = 63 new bones, total Eve bones = 288). All chains share
    the rigid Ab-TL-HairB01 hair-tie anchor with zero cross-chain weight bleed.
    """
    from collections import deque

    me = tail_obj.data
    n_verts = len(me.vertices)
    coords = np.empty(n_verts * 3, dtype=np.float32)
    me.vertices.foreach_get("co", coords)
    coords = coords.reshape((n_verts, 3))

    spine_names = [f"Ab-TL-HairB{i:02d}" for i in range(1, 10)]
    spine_pts = []
    for bn in spine_names:
        b = arm_obj.data.bones[bn]
        spine_pts.append(np.array([b.head_local.x, b.head_local.y, b.head_local.z], dtype=np.float64))
    spine_pts = np.array(spine_pts, dtype=np.float64)
    tie_pos = spine_pts[0].copy()

    order_asc = np.argsort(spine_pts[:, 2])
    sz_asc = spine_pts[order_asc, 2]
    sx_asc = spine_pts[order_asc, 0]
    sy_asc = spine_pts[order_asc, 1]

    def spine_xy_scalar(z_val: float) -> tuple[float, float]:
        return float(np.interp(z_val, sz_asc, sx_asc)), float(np.interp(z_val, sz_asc, sy_asc))

    # Build connected vertex islands via mesh edge adjacency BFS.
    adj = [[] for _ in range(n_verts)]
    for ed in me.edges:
        a, b = ed.vertices[0], ed.vertices[1]
        adj[a].append(b)
        adj[b].append(a)

    seen = np.zeros(n_verts, dtype=bool)
    islands = []
    heights = [1.50, 1.32, 1.14, 0.96, 0.78]
    for v0 in range(n_verts):
        if seen[v0]:
            continue
        q = deque([v0])
        seen[v0] = True
        comp = []
        while q:
            u = q.popleft()
            comp.append(u)
            for nb in adj[u]:
                if not seen[nb]:
                    seen[nb] = True
                    q.append(nb)
        comp_arr = np.array(comp, dtype=np.int32)
        cpos = coords[comp_arr]
        low = cpos[cpos[:, 2] < 1.55]
        ref = low if len(low) >= 1 else cpos
        ix = float(ref[:, 0].mean())
        iy = float(ref[:, 1].mean())
        feat = []
        for h in heights:
            near = cpos[np.abs(cpos[:, 2] - h) < 0.12]
            if len(near) >= 1:
                feat.append(float(near[:, 0].mean()))
                feat.append(float(near[:, 1].mean()))
            else:
                feat.append(ix)
                feat.append(iy)
        islands.append((comp_arr, ix, iy, np.array(feat, dtype=np.float64)))

    # Vertex-weighted horizontal centroid of lower-half ponytail.
    tot_w = max(1, sum(len(it[0]) for it in islands))
    cx0 = sum(it[1] * len(it[0]) for it in islands) / tot_w
    cy0 = sum(it[2] * len(it[0]) for it in islands) / tot_w

    # Deterministic vertex-weighted Ward agglomerative clustering down to k = 10 chains.
    target_k = min(10, len(islands))
    clusters = [{"ids": [idx], "w": float(len(islands[idx][0])), "mean": islands[idx][3].copy()} for idx in range(len(islands))]
    while len(clusters) > target_k:
        best_cost = 1e18
        best_pair = (0, 1)
        nc = len(clusters)
        for i in range(nc):
            ci = clusters[i]
            wi = ci["w"]
            mi = ci["mean"]
            for j in range(i + 1, nc):
                cj = clusters[j]
                wj = cj["w"]
                diff = mi - cj["mean"]
                cost = (wi * wj / (wi + wj)) * float(np.dot(diff, diff))
                if cost < best_cost:
                    best_cost = cost
                    best_pair = (i, j)
        i, j = best_pair
        ci, cj = clusters[i], clusters[j]
        nw = ci["w"] + cj["w"]
        nmean = (ci["mean"] * ci["w"] + cj["mean"] * cj["w"]) / nw
        clusters[i] = {"ids": ci["ids"] + cj["ids"], "w": nw, "mean": nmean}
        clusters.pop(j)

    # Identify inner Core cluster (minimum radial dist from overall axis), sort remaining 9 ring clusters by polar angle.
    cl_meta = []
    for cl in clusters:
        cverts = np.concatenate([islands[k][0] for k in cl["ids"]])
        cw = float(len(cverts))
        mx = sum(islands[k][1] * len(islands[k][0]) for k in cl["ids"]) / cw
        my = sum(islands[k][2] * len(islands[k][0]) for k in cl["ids"]) / cw
        r = math.hypot(mx - cx0, my - cy0)
        ang = math.degrees(math.atan2(my - cy0, mx - cx0))
        cl_meta.append({"ids": cl["ids"], "verts": cverts, "mx": mx, "my": my, "r": r, "ang": ang, "z_min": float(coords[cverts, 2].min())})

    core_pos = min(range(len(cl_meta)), key=lambda idx: cl_meta[idx]["r"])
    ordered_clusters = [cl_meta[core_pos]]
    ring_clusters = [cl_meta[idx] for idx in range(len(cl_meta)) if idx != core_pos]
    ring_clusters.sort(key=lambda it: it["ang"])
    ordered_clusters.extend(ring_clusters)

    n_chains = len(ordered_clusters)
    chain_vert_lists: list[np.ndarray] = [it["verts"] for it in ordered_clusters]
    chain_isl_counts = [len(it["ids"]) for it in ordered_clusters]
    vert_chain = np.full(n_verts, -1, dtype=np.int32)
    for cid, cverts in enumerate(chain_vert_lists):
        vert_chain[cverts] = cid
    assert (vert_chain >= 0).all(), "Unassigned ponytail vertices remain!"

    qs = [0.95, 0.82, 0.69, 0.56, 0.43, 0.30, 0.16, 0.03]
    new_chains = []
    for cid in range(1, n_chains):
        cname = f"EzTail_{cid:02d}"
        meta = ordered_clusters[cid]
        sel = coords[meta["verts"]]
        body_sel = sel[sel[:, 2] < 1.64]
        if len(body_sel) < 12:
            body_sel = sel
        zs = body_sel[:, 2]
        pts = []
        for qv in qs:
            zq = float(np.quantile(zs, qv))
            band_h = max(0.032, (float(zs.max()) - float(zs.min())) * 0.12)
            band = body_sel[np.abs(zs - zq) <= band_h]
            if len(band) >= 4:
                p = band.mean(axis=0).astype(np.float64)
            else:
                fx, fy = spine_xy_scalar(zq)
                dx = meta["mx"] - cx0
                dy = meta["my"] - cy0
                p = np.array([fx + dx, fy + dy, zq], dtype=np.float64)
            pts.append(p)
        # Anchor top right at Ab-TL-HairB01 tie exit collar.
        pts[0] = 0.78 * tie_pos + 0.22 * pts[0]
        # Enforce strictly descending Z and minimum segment length (>= 0.034m).
        for k in range(7):
            if pts[k + 1][2] > pts[k][2] - 0.032:
                pts[k + 1][2] = pts[k][2] - 0.032
            diff = pts[k + 1] - pts[k]
            if float(np.linalg.norm(diff)) < 0.034:
                pts[k + 1] = pts[k] + np.array([0.0, 0.0, -0.036], dtype=np.float64)
        new_chains.append({"name": cname, "cid": cid, "points": pts})

    # Add 63 edit bones (EzTail_01..09 _01..07) parented to rigid Ab-TL-HairB01.
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    ebones = arm_obj.data.edit_bones
    tie_eb = ebones["Ab-TL-HairB01"]
    out_ref = Vector((0.0, 1.0, 0.0))

    chain_segs: dict[int, list[tuple[str, np.ndarray, np.ndarray]]] = {c: [] for c in range(n_chains)}
    new_bone_names = []
    for ch in new_chains:
        cname = ch["name"]
        cid = int(ch["cid"])
        pts = ch["points"]
        parent_eb = tie_eb
        for k in range(7):
            bname = f"{cname}_{k + 1:02d}"
            p0 = Vector((float(pts[k][0]), float(pts[k][1]), float(pts[k][2])))
            p1 = Vector((float(pts[k + 1][0]), float(pts[k + 1][1]), float(pts[k + 1][2])))
            eb = ebones.new(bname)
            eb.head = p0
            eb.tail = p1
            eb.parent = parent_eb
            eb.use_connect = False
            eb.align_roll(out_ref)
            parent_eb = eb
            new_bone_names.append(bname)
            chain_segs[cid].append((bname, pts[k].astype(np.float32), pts[k + 1].astype(np.float32)))
    bpy.ops.object.mode_set(mode="OBJECT")

    # Chain 0 (Core) drives Ab-TL-HairB02..09 ONLY (Ab-TL-HairB01 is rigid tie anchor).
    for i in range(1, 9):
        b = arm_obj.data.bones[spine_names[i]]
        a = np.array([b.head_local.x, b.head_local.y, b.head_local.z], dtype=np.float32)
        t_end = np.array([b.tail_local.x, b.tail_local.y, b.tail_local.z], dtype=np.float32)
        chain_segs[0].append((spine_names[i], a, t_end))

    # Build vertex groups & precompute segment distances strictly per chain.
    tail_obj.vertex_groups.clear()
    vg_tie = tail_obj.vertex_groups.new(name="Ab-TL-HairB01")
    vgs: dict[str, bpy.types.VertexGroup] = {}
    chain_dists: dict[int, np.ndarray] = {}
    bone_owner: dict[str, int] = {"Ab-TL-HairB01": -1}
    for cid in range(n_chains):
        segs = chain_segs[cid]
        d_mat = np.empty((n_verts, len(segs)), dtype=np.float32)
        for s, (bn, a, b_end) in enumerate(segs):
            vgs[bn] = tail_obj.vertex_groups.new(name=bn)
            bone_owner[bn] = cid
            cp = _closest_point_on_segment(coords, a, b_end)
            d_mat[:, s] = np.linalg.norm(coords - cp, axis=1)
        chain_dists[cid] = d_mat

    sigma = 0.055
    inv_2s2 = 1.0 / (2.0 * sigma * sigma)
    tie_vec = tie_pos.astype(np.float32)
    tie_dists = np.linalg.norm(coords - tie_vec[None, :], axis=1)

    chain_vert_counts = [0] * n_chains
    for i in range(n_verts):
        cid = int(vert_chain[i])
        chain_vert_counts[cid] += 1
        d_tie = float(tie_dists[i])
        if d_tie <= 0.010:
            tie_w = 1.0
        else:
            t_move = float(np.clip((d_tie - 0.010) / (0.220 - 0.010), 0.0, 1.0))
            t_move = t_move * t_move * (3.0 - 2.0 * t_move)
            moving_w = max(0.001, t_move)
            tie_w = 1.0 - moving_w
        if tie_w >= 1.0:
            vg_tie.add([i], 1.0, "REPLACE")
            continue
        rem = 1.0 - tie_w
        drow = chain_dists[cid][i]
        keep_k = min(3, len(drow))
        top_idx = np.argpartition(drow, keep_k - 1)[:keep_k]
        nearest = drow[top_idx].astype(np.float64)
        # Subtract the nearest distance before exponentiation so at least one
        # Gaussian remains exactly 1 even for vertices far from their chain.
        raw_w = np.exp(-((nearest * nearest) - (float(nearest.min()) ** 2)) * inv_2s2)
        wsum = float(raw_w.sum())
        assert wsum > 0.0 and math.isfinite(wsum), f"Invalid ponytail Gaussian weights at vertex {i}"
        norm_w = (raw_w / wsum) * rem
        if tie_w > 0.005:
            vg_tie.add([i], tie_w, "REPLACE")
        else:
            norm_w = norm_w / float(norm_w.sum())
        segs = chain_segs[cid]
        for idx_s, wval in zip(top_idx, norm_w):
            if float(wval) > 1e-4:
                vgs[segs[int(idx_s)][0]].add([i], float(wval), "REPLACE")

    # Audit zero cross-chain weight bleed.
    vg_names = {vg.index: vg.name for vg in tail_obj.vertex_groups}
    cross_chain_verts = 0
    for v in me.vertices:
        owners = set()
        for g in v.groups:
            if g.weight <= 1e-4:
                continue
            ow = bone_owner.get(vg_names[g.group], -1)
            if ow >= 0:
                owners.add(ow)
        if len(owners) > 1:
            cross_chain_verts += 1
    print(f"    planted {len(new_bone_names)} ponytail bones across 10 Ward-clustered 1-to-1 chains (cross_chain_verts={cross_chain_verts}, total_bones={len(arm_obj.data.bones)})")
    for cid, meta in enumerate(ordered_clusters):
        nm = "Ab-TL-HairB" if cid == 0 else f"EzTail_{cid:02d}"
        print(f"      C{cid:02d} {nm:12s} isl={len(meta['ids']):2d} v={len(meta['verts']):4d} ang={meta['ang']:+6.1f}deg r={meta['r']*1000.0:4.1f}mm z_min={meta['z_min']:.2f}m")
    assert cross_chain_verts == 0, f"Cross-chain ponytail bleed detected: {cross_chain_verts}"
    assert len(arm_obj.data.bones) == 288, f"Expected 288 Eve bones, got {len(arm_obj.data.bones)}"
    return new_chains


def reset_principled_material(mat: bpy.types.Material):
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    out.location = (400, 0)
    bs = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bs.location = (0, 0)
    nt.links.new(bs.outputs[0], out.inputs[0])
    return nt, bs


def add_tex_node(nt: bpy.types.NodeTree, img: bpy.types.Image, loc=(-600, 0)):
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    tex.location = loc
    return tex


def find_node_by_img(nt: bpy.types.NodeTree, substr: str):
    low = substr.lower()
    for n in nt.nodes:
        if n.type == "TEX_IMAGE" and n.image and low in n.image.name.lower():
            return n
    return None


def bake_head_material(mat: bpy.types.Material, prefix: str) -> None:
    nt_old = mat.node_tree
    base_node = find_node_by_img(nt_old, "head_a")
    norm_node = find_node_by_img(nt_old, "head_n")
    orss_node = find_node_by_img(nt_old, "orss")
    bs_old = next(n for n in nt_old.nodes if n.type == "BSDF_PRINCIPLED")
    spec = float(bs_old.inputs["Specular IOR Level"].default_value)

    # Extract tint, rough mul/add from node tree.
    tint_color = (1.0, 1.0, 1.0)
    tint_fac = 0.0
    ao_fac = 0.22
    rough_mul = 0.22
    rough_add = 0.29
    for n in nt_old.nodes:
        if n.type == "MIX_RGB" and n.blend_type == "MULTIPLY":
            if not n.inputs[2].is_linked:
                tint_fac = float(n.inputs[0].default_value)
                c = n.inputs[2].default_value
                tint_color = (float(c[0]), float(c[1]), float(c[2]))
            else:
                ao_fac = float(n.inputs[0].default_value)
        elif n.type == "MATH" and n.operation == "MULTIPLY":
            rough_mul = float(n.inputs[1].default_value)
        elif n.type == "MATH" and n.operation == "ADD":
            rough_add = float(n.inputs[1].default_value)

    head_a = read_image_rgba(base_node.image)
    h, w, _ = head_a.shape
    orss = resize_rgba(read_image_rgba(orss_node.image), w, h)
    # MixRGB multiply works in linear space inside Blender.
    lin_rgb = srgb_to_linear(head_a[..., :3])
    tinted = lin_rgb * (1.0 - tint_fac) + (lin_rgb * np.array(tint_color, dtype=np.float32)) * tint_fac
    ao_r = orss[..., 0:1]
    tinted = tinted * (1.0 - ao_fac) + (tinted * ao_r) * ao_fac
    out_bc = np.ones((h, w, 4), dtype=np.float32)
    out_bc[..., :3] = linear_to_srgb(tinted)

    rough = np.clip(rough_add + orss[..., 1] * rough_mul, 0.2, 0.85)
    orm_out = np.zeros((h, w, 4), dtype=np.float32)
    orm_out[..., 0] = np.clip(orss[..., 0], 0.0, 1.0)
    orm_out[..., 1] = rough
    orm_out[..., 2] = 0.0
    orm_out[..., 3] = 1.0

    bc_img = make_packed_image(f"{prefix}_Head_BC", out_bc, colorspace="sRGB", alpha=False)
    orm_img = make_packed_image(f"{prefix}_Head_ORM", orm_out, colorspace="Non-Color", alpha=False)
    n_img = downsample_image_node(norm_node.image, 2048)

    nt, bs = reset_principled_material(mat)
    nt.links.new(add_tex_node(nt, bc_img, (-600, 300)).outputs["Color"], bs.inputs["Base Color"])
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    sep.location = (-300, 0)
    nt.links.new(add_tex_node(nt, orm_img, (-600, 0)).outputs["Color"], sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], bs.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], bs.inputs["Metallic"])
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nm.location = (-300, -300)
    nm.inputs["Strength"].default_value = 0.72
    nt.links.new(add_tex_node(nt, n_img, (-600, -300)).outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bs.inputs["Normal"])
    bs.inputs["Specular IOR Level"].default_value = spec
    mat.use_backface_culling = True
    print(f"    baked head {mat.name}: tint={tuple(round(x,3) for x in tint_color)} fac={tint_fac} rough=[{rough.min():.2f},{rough.max():.2f}]")


def bake_eye_material(mat: bpy.types.Material, prefix: str) -> None:
    nt_old = mat.node_tree
    iris_node = next(n for n in nt_old.nodes if n.type == "TEX_IMAGE" and n.image and "sclera" not in n.image.name.lower())
    sclera_node = find_node_by_img(nt_old, "sclera")
    map_nodes = sorted([n for n in nt_old.nodes if n.type == "MAP_RANGE"], key=lambda x: float(x.inputs[2].default_value))
    # MapRange with FromMin ~0.046 is pupil warp; FromMin ~0.133 is iris edge blend.
    pupil_mr = map_nodes[0]
    edge_mr = map_nodes[1]
    p_min = float(pupil_mr.inputs[1].default_value)
    p_max = float(pupil_mr.inputs[2].default_value)
    p_to_min = float(pupil_mr.inputs[3].default_value)
    p_to_max = float(pupil_mr.inputs[4].default_value)
    e_min = float(edge_mr.inputs[1].default_value)
    e_max = float(edge_mr.inputs[2].default_value)

    iris_mul = (1.0, 1.0, 1.0)
    iris_tint = None
    sclera_screen_fac = 0.5
    sclera_screen_col = (0.78, 0.73, 0.72)
    for n in nt_old.nodes:
        if n.type == "MIX_RGB" and n.blend_type == "MULTIPLY":
            c = n.inputs[2].default_value
            val = (float(c[0]), float(c[1]), float(c[2]))
            if val[0] > 1.5:
                iris_mul = val
            else:
                iris_tint = (float(n.inputs[0].default_value), val)
        elif n.type == "MIX_RGB" and n.blend_type == "SCREEN":
            sclera_screen_fac = float(n.inputs[0].default_value)
            c = n.inputs[2].default_value
            sclera_screen_col = (float(c[0]), float(c[1]), float(c[2]))

    rad = (e_min + e_max) * 0.5 + 0.003
    size = 1024
    # Build pixel-center UV grid (bottom-to-top to match Blender image pixels).
    lin = (np.arange(size, dtype=np.float32) + 0.5) / size
    u, v = np.meshgrid(lin, lin)
    du = u - 0.5
    dv = v - 0.5
    dist = np.sqrt(du * du + dv * dv)

    t_p = np.clip((dist - p_min) / max(p_max - p_min, 1e-6), 0.0, 1.0)
    pupil_scale = p_to_min + (p_to_max - p_to_min) * t_p
    warp_scale = 0.5 / rad
    iu = (du * pupil_scale) * warp_scale + 0.5
    iv = (dv * pupil_scale) * warp_scale + 0.5

    iris_raw = read_image_rgba(iris_node.image)
    iris_lin = srgb_to_linear(sample_rgba(iris_raw, iu, iv)[..., :3])
    iris_lin = iris_lin * np.array(iris_mul, dtype=np.float32)
    if iris_tint is not None:
        tf, tc = iris_tint
        iris_lin = iris_lin * (1.0 - tf) + (iris_lin * np.array(tc, dtype=np.float32)) * tf
    iris_lin = np.clip(iris_lin, 0.0, 1.0)

    sclera_raw = resize_rgba(read_image_rgba(sclera_node.image), size, size)
    # T_EyeScleraBaseColor is tagged Non-Color in .blend; treat directly as linear.
    sc_lin = sclera_raw[..., :3]
    sc_col = np.array(sclera_screen_col, dtype=np.float32)
    screened = 1.0 - (1.0 - sc_lin) * (1.0 - sc_col)
    sclera_lin = sc_lin * (1.0 - sclera_screen_fac) + screened * sclera_screen_fac

    edge_t = np.clip((dist - e_min) / max(e_max - e_min, 1e-6), 0.0, 1.0)[..., None]
    out_lin = iris_lin * (1.0 - edge_t) + sclera_lin * edge_t
    out_rgba = np.ones((size, size, 4), dtype=np.float32)
    out_rgba[..., :3] = linear_to_srgb(out_lin)

    eye_img = make_packed_image(f"{prefix}_Eye_BC", out_rgba, colorspace="sRGB", alpha=False)
    nt, bs = reset_principled_material(mat)
    nt.links.new(add_tex_node(nt, eye_img, (-500, 100)).outputs["Color"], bs.inputs["Base Color"])
    bs.inputs["Metallic"].default_value = 0.0
    bs.inputs["Roughness"].default_value = 0.12
    bs.inputs["Specular IOR Level"].default_value = 0.65
    mat.use_backface_culling = True
    print(f"    baked eye {mat.name}: rad={rad:.3f} iris_mul={iris_mul[0]:.2f}")


def bake_hair_material(mat: bpy.types.Material, prefix: str, idx: int) -> None:
    nt_old = mat.node_tree
    bs_old = next(n for n in nt_old.nodes if n.type == "BSDF_PRINCIPLED")
    rough = float(bs_old.inputs["Roughness"].default_value)
    spec = float(bs_old.inputs["Specular IOR Level"].default_value)
    alpha_node = find_node_by_img(nt_old, "alpha")
    alpha_arr = read_image_rgba(alpha_node.image)
    h, w, _ = alpha_arr.shape
    size = min(1024, max(w, h))
    alpha_arr = resize_rgba(alpha_arr, size, size)
    a_chan = alpha_arr[..., 0]

    # Preserve soft translucent hair alpha gradients for real-time 2-pass rendering
    # (avoid Cycles MAP_RANGE(0.225, 0.442) binary crush / a_mul oversaturation).
    mr = next((n for n in nt_old.nodes if n.type == "MAP_RANGE"), None)
    if mr is not None:
        alpha_out = np.clip((a_chan - 0.04) / 0.90, 0.0, 1.0)
    else:
        alpha_out = np.clip((a_chan - 0.02) / 0.96, 0.0, 1.0)

    # Compute RGB color.
    pack_node = find_node_by_img(nt_old, "ch_hr_ponytail")
    root_node = find_node_by_img(nt_old, "hair_root")
    id_node = find_node_by_img(nt_old, "hair_id")

    mix_base = next((n for n in nt_old.nodes if n.type == "MIX_RGB" and n.blend_type == "MIX"), None)
    bright_mul = (1.0, 1.0, 1.0)
    for n in nt_old.nodes:
        if n.type == "MIX_RGB" and n.blend_type == "MULTIPLY" and not n.inputs[2].is_linked:
            c = n.inputs[2].default_value
            bright_mul = (float(c[0]), float(c[1]), float(c[2]))

    id_mul, id_add = 0.95, 0.42
    for n in nt_old.nodes:
        if n.type == "MATH" and n.operation == "MULTIPLY" and not n.use_clamp:
            id_mul = float(n.inputs[1].default_value)
        elif n.type == "MATH" and n.operation == "ADD":
            id_add = float(n.inputs[1].default_value)

    ids = None
    if mix_base is not None and (pack_node is not None or (root_node is not None and id_node is not None)):
        c1 = np.array(mix_base.inputs[1].default_value[:3], dtype=np.float32)
        c2 = np.array(mix_base.inputs[2].default_value[:3], dtype=np.float32)
        if pack_node is not None:
            pk = resize_rgba(read_image_rgba(pack_node.image), size, size)
            roots = pk[..., 3:4]
            ids = pk[..., 1:2]
        else:
            roots = resize_rgba(read_image_rgba(root_node.image), size, size)[..., 0:1]
            ids = resize_rgba(read_image_rgba(id_node.image), size, size)[..., 0:1]
        col_lin = c1 * (1.0 - roots) + c2 * roots
        var = id_add + ids * id_mul
        col_lin = col_lin * var * np.array(bright_mul, dtype=np.float32)
        # Ensure dark hair remains nicely legible under Godot real-time lighting.
        col_lin = np.clip(col_lin * 1.45, 0.0, 1.0)
    else:
        bc = bs_old.inputs["Base Color"].default_value
        col_lin = np.broadcast_to(np.array([bc[0], bc[1], bc[2]], dtype=np.float32), (size, size, 3)).copy()
        col_lin = np.clip(col_lin * 0.45, 0.0, 1.0)

    # Tune alpha specifically for real-time semi-transparent rendering:
    # 1) Horizontal-biased 3x3 micro-feathering for softer strand edges.
    ap_x = np.pad(alpha_out, ((0, 0), (1, 1)), mode="edge")
    a_hx = 0.22 * ap_x[:, :-2] + 0.56 * ap_x[:, 1:-1] + 0.22 * ap_x[:, 2:]
    ap_y = np.pad(a_hx, ((1, 1), (0, 0)), mode="edge")
    a_blur = 0.15 * ap_y[:-2, :] + 0.70 * ap_y[1:-1, :] + 0.15 * ap_y[2:, :]
    a_soft = np.clip(0.62 * alpha_out + 0.38 * a_blur, 0.0, 1.0)

    # 2) Per-fiber translucency modulation from hair_id map (keeps depth between strands).
    if ids is not None:
        a_soft = np.clip(a_soft * (0.85 + 0.15 * ids[..., 0]), 0.0, 1.0)

    # 3) Soft translucent shoulder roll-off split by UV atlas side (keep V axis intact!).
    u_grid = ((np.arange(size, dtype=np.float32) + 0.5) / size)[None, :]
    is_wisp_mat = "hair_new2" in mat.name.lower()
    if is_wisp_mat:
        alpha_tuned = np.power(a_soft, 1.28) * 0.80
    else:
        a_left = np.power(a_soft, 1.15) * 0.90
        a_right = np.power(a_soft, 1.28) * 0.80
        alpha_tuned = np.where(u_grid < 0.50, a_left, a_right)
    alpha_tuned = np.clip(alpha_tuned, 0.0, 1.0).astype(np.float32)

    # 4) 2-pass alpha-weighted 3x3 RGB edge color bleed to kill dark mip halos.
    rgb_srgb = linear_to_srgb(col_lin).astype(np.float32)
    w_mask = alpha_tuned.copy()
    for _pass in range(2):
        need = w_mask < 0.05
        if not need.any():
            break
        w_pad = np.pad(w_mask, 1, mode="edge")
        c_pad = np.pad(rgb_srgb * w_mask[..., None], ((1, 1), (1, 1), (0, 0)), mode="edge")
        w_sum = np.zeros_like(w_mask)
        c_sum = np.zeros_like(rgb_srgb)
        for dy in (0, 1, 2):
            for dx in (0, 1, 2):
                w_sum += w_pad[dy:dy + size, dx:dx + size]
                c_sum += c_pad[dy:dy + size, dx:dx + size, :]
        fill = need & (w_sum > 1e-4)
        if fill.any():
            rgb_srgb[fill] = c_sum[fill] / w_sum[fill, None]
            w_mask[fill] = np.clip(w_sum[fill] / 9.0, 0.06, 1.0)

    out_rgba = np.empty((size, size, 4), dtype=np.float32)
    out_rgba[..., :3] = np.clip(rgb_srgb, 0.0, 1.0)
    out_rgba[..., 3] = alpha_tuned

    hair_img = make_packed_image(f"{prefix}_Hair_{idx}_RGBA", out_rgba, colorspace="sRGB", alpha=True)
    nt, bs = reset_principled_material(mat)
    tex = add_tex_node(nt, hair_img, (-500, 100))
    nt.links.new(tex.outputs["Color"], bs.inputs["Base Color"])
    nt.links.new(tex.outputs["Alpha"], bs.inputs["Alpha"])
    bs.inputs["Metallic"].default_value = 0.0
    bs.inputs["Roughness"].default_value = max(0.38, min(0.55, rough))
    bs.inputs["Specular IOR Level"].default_value = max(0.28, spec)
    mat.use_backface_culling = False
    a0_pct = float((alpha_tuned < 0.02).mean() * 100.0)
    amid_pct = float(((alpha_tuned >= 0.02) & (alpha_tuned < 0.80)).mean() * 100.0)
    ahi_pct = float((alpha_tuned >= 0.80).mean() * 100.0)
    print(f"    baked hair {mat.name}: size={size} rgb_mean={out_rgba[...,:3].mean():.3f} alpha_0={a0_pct:.1f}% alpha_mid={amid_pct:.1f}% alpha_hi={ahi_pct:.1f}%")


def bake_alpha_card_material(mat: bpy.types.Material, prefix: str, tag: str) -> None:
    nt_old = mat.node_tree
    bs_old = next(n for n in nt_old.nodes if n.type == "BSDF_PRINCIPLED")
    bc = bs_old.inputs["Base Color"].default_value
    col_srgb = linear_to_srgb(np.array([bc[0], bc[1], bc[2]], dtype=np.float32))
    tex_node = next((n for n in nt_old.nodes if n.type == "TEX_IMAGE" and n.image), None)
    mul_node = next((n for n in nt_old.nodes if n.type == "MATH" and n.operation == "MULTIPLY"), None)
    a_mul = float(mul_node.inputs[1].default_value) if mul_node else 1.0
    arr = read_image_rgba(tex_node.image)
    h, w, _ = arr.shape
    alpha_out = np.clip(arr[..., 0] * a_mul, 0.0, 1.0)
    out_rgba = np.empty((h, w, 4), dtype=np.float32)
    out_rgba[..., :3] = col_srgb
    out_rgba[..., 3] = alpha_out
    img = make_packed_image(f"{prefix}_{tag}_RGBA", out_rgba, colorspace="sRGB", alpha=True)
    nt, bs = reset_principled_material(mat)
    tex = add_tex_node(nt, img, (-500, 100))
    nt.links.new(tex.outputs["Color"], bs.inputs["Base Color"])
    nt.links.new(tex.outputs["Alpha"], bs.inputs["Alpha"])
    bs.inputs["Metallic"].default_value = 0.0
    bs.inputs["Roughness"].default_value = 0.45
    mat.use_backface_culling = False
    print(f"    baked card {mat.name}: mul={a_mul:.2f} alpha_max={alpha_out.max():.2f}")


def bake_oral_material(mat: bpy.types.Material, prefix: str, tag: str) -> None:
    nt_old = mat.node_tree
    bs_old = next(n for n in nt_old.nodes if n.type == "BSDF_PRINCIPLED")
    a_node = next(
        n for n in nt_old.nodes
        if n.type == "TEX_IMAGE" and n.image
        and "teeth" in n.image.name.lower()
        and not any(k in n.image.name.lower() for k in ("mask", "orm", "_n."))
        and not n.image.name.lower().endswith("_n")
    )
    mask_node = find_node_by_img(nt_old, "mask01")
    orm_node = find_node_by_img(nt_old, "teeth_orm")
    n_node = find_node_by_img(nt_old, "teeth_n")
    gamma_node = next((n for n in nt_old.nodes if n.type == "GAMMA"), None)
    gamma_val = float(gamma_node.inputs[1].default_value) if gamma_node else 1.0
    nm_old = next((n for n in nt_old.nodes if n.type == "NORMAL_MAP"), None)
    nm_strength = float(nm_old.inputs["Strength"].default_value) if nm_old else 0.8

    # Identify the MixRGB nodes by blend type & connectivity.
    mix_tone = next(n for n in nt_old.nodes if n.type == "MIX_RGB" and n.blend_type == "MIX" and n.inputs[1].default_value[0] > 0.5)
    mix_rough = next(n for n in nt_old.nodes if n.type == "MIX_RGB" and n.blend_type == "MIX" and n is not mix_tone)
    mr = next(n for n in nt_old.nodes if n.type == "MAP_RANGE")
    r_min, r_max = float(mr.inputs[3].default_value), float(mr.inputs[4].default_value)
    r_teeth = float(mix_rough.inputs[2].default_value[0])
    ao_fac = 0.8
    extra_tint = None
    for n in nt_old.nodes:
        if n.type == "MIX_RGB" and n.blend_type == "MULTIPLY":
            if n.inputs[2].is_linked and float(n.inputs[0].default_value) < 0.99:
                ao_fac = float(n.inputs[0].default_value)
            elif not n.inputs[2].is_linked:
                c = n.inputs[2].default_value
                extra_tint = np.array([c[0], c[1], c[2]], dtype=np.float32)

    a_raw = read_image_rgba(a_node.image)
    h, w, _ = a_raw.shape
    mask = resize_rgba(read_image_rgba(mask_node.image), w, h)[..., 0:1]
    orm = resize_rgba(read_image_rgba(orm_node.image), w, h)
    # Blender Gamma node operates on linear RGB.
    col_lin = np.power(np.clip(srgb_to_linear(a_raw[..., :3]), 1e-6, 1.0), gamma_val)
    c1 = np.array(mix_tone.inputs[1].default_value[:3], dtype=np.float32)
    c2 = np.array(mix_tone.inputs[2].default_value[:3], dtype=np.float32)
    tone = c1 * (1.0 - mask) + c2 * mask
    col_lin = col_lin * tone
    ao = orm[..., 0:1]
    col_lin = col_lin * (1.0 - ao_fac) + (col_lin * ao) * ao_fac
    if extra_tint is not None:
        col_lin = col_lin * extra_tint
    col_lin = np.clip(col_lin, 0.0, 1.0)
    bc_out = np.ones((h, w, 4), dtype=np.float32)
    bc_out[..., :3] = linear_to_srgb(col_lin)

    rng_r = r_min + (r_max - r_min) * np.clip(orm[..., 1], 0.0, 1.0)
    rough = rng_r * (1.0 - mask[..., 0]) + r_teeth * mask[..., 0]
    orm_out = np.zeros((h, w, 4), dtype=np.float32)
    orm_out[..., 0] = np.clip(orm[..., 0], 0.0, 1.0)
    orm_out[..., 1] = np.clip(rough, 0.15, 0.75)
    orm_out[..., 3] = 1.0

    # Flip normal green channel (DIFFERENCE with (0,1,0)).
    n_raw = resize_rgba(read_image_rgba(n_node.image), w, h)
    n_out = n_raw.copy()
    n_out[..., 1] = 1.0 - n_out[..., 1]
    n_out[..., 3] = 1.0

    bc_img = make_packed_image(f"{prefix}_{tag}_BC", bc_out, colorspace="sRGB", alpha=False)
    orm_img = make_packed_image(f"{prefix}_{tag}_ORM", orm_out, colorspace="Non-Color", alpha=False)
    n_img = make_packed_image(f"{prefix}_{tag}_N", n_out, colorspace="Non-Color", alpha=False)

    coat_w = float(bs_old.inputs["Coat Weight"].default_value)
    coat_r = float(bs_old.inputs["Coat Roughness"].default_value)
    nt, bs = reset_principled_material(mat)
    nt.links.new(add_tex_node(nt, bc_img, (-600, 250)).outputs["Color"], bs.inputs["Base Color"])
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    sep.location = (-300, 0)
    nt.links.new(add_tex_node(nt, orm_img, (-600, 0)).outputs["Color"], sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], bs.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], bs.inputs["Metallic"])
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nm.location = (-300, -250)
    nm.inputs["Strength"].default_value = nm_strength
    nt.links.new(add_tex_node(nt, n_img, (-600, -250)).outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bs.inputs["Normal"])
    bs.inputs["Coat Weight"].default_value = coat_w
    bs.inputs["Coat Roughness"].default_value = coat_r
    mat.use_backface_culling = True
    print(f"    baked oral {mat.name}: tint={extra_tint is not None} gamma={gamma_val}")


def simplify_standard_material(mat: bpy.types.Material, is_tachy: bool) -> None:
    nt = mat.node_tree
    if not nt:
        return
    bs = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if not bs:
        return
    low = mat.name.lower()
    # Downsample 4K textures for fast Godot import.
    for n in nt.nodes:
        if n.type == "TEX_IMAGE" and n.image and max(n.image.size) > 2048:
            n.image = downsample_image_node(n.image, 2048)
    # Remove any non-glTF emission links on Tachy suit so suit stays black/metallic.
    if "10_suit" in low and is_tachy:
        es = bs.inputs["Emission Strength"]
        for link in list(es.links):
            nt.links.remove(link)
        es.default_value = 0.0
        bs.inputs["Emission Color"].default_value = (0.0, 0.0, 0.0, 1.0)
    if "wireemissive" in low:
        bs.inputs["Emission Color"].default_value = (1.0, 0.18, 0.05, 1.0)
        bs.inputs["Emission Strength"].default_value = 1.5
    if "plastic" in low:
        bs.inputs["Alpha"].default_value = 0.32
        mat.use_backface_culling = False
    if "eyelash" in low or low.startswith("newmaterial"):
        mat.use_backface_culling = False
        bs.inputs["Roughness"].default_value = 0.45
    if "tearline" in low:
        mat.use_backface_culling = False
        bs.inputs["Alpha"].default_value = 0.20
        bs.inputs["Roughness"].default_value = 0.09
    if "sword_02" in low:
        # Clean metal hairpin shader.
        bs.inputs["Metallic"].default_value = 0.72
        bs.inputs["Roughness"].default_value = 0.26


def _dist_to_polyline(p: Vector, pts: list[Vector]) -> float:
    best = float("inf")
    for i in range(len(pts) - 1):
        a = pts[i]
        b = pts[i + 1]
        ab = b - a
        denom = ab.dot(ab)
        if denom < 1e-10:
            d = (p - a).length
        else:
            t = max(0.0, min(1.0, (p - a).dot(ab) / denom))
            d = (p - (a + ab * t)).length
        if d < best:
            best = d
    return best if best < float("inf") else 0.0


def split_and_sort_hair_cards(
    mesh_obj: bpy.types.Object,
    head_center: Vector,
    bangs_mat_name: str | None = None,
    bangs_predicate=None,
    spine_pts: list[Vector] | None = None,
) -> None:
    """Split front-bangs cards into their own material slot and sort all hair islands inner->outer."""
    import bmesh
    from collections import deque

    me = mesh_obj.data
    hair_slots = [
        si for si, m in enumerate(me.materials)
        if m and ("hair" in m.name.lower() or "hr_01" in m.name.lower() or "tail" in m.name.lower())
    ]
    if not hair_slots:
        return

    # Append bangs material copy BEFORE building BMesh so material slot index matches cleanly.
    bangs_slot = -1
    src_bangs_slot = -1
    if bangs_mat_name and bangs_predicate is not None:
        for si in hair_slots:
            low = me.materials[si].name.lower()
            if "hair_new2" not in low and "bangs" not in low:
                src_bangs_slot = si
                break
        if src_bangs_slot >= 0:
            orig_mat = me.materials[src_bangs_slot]
            bmat = orig_mat.copy()
            bmat.name = bangs_mat_name
            me.materials.append(bmat)
            bangs_slot = len(me.materials) - 1

    bm = bmesh.new()
    bm.from_mesh(me)
    bm.faces.ensure_lookup_table()
    uv_layer = bm.loops.layers.uv.active

    hair_slot_set = set(hair_slots)
    visited = set()
    face_sort_key: dict[int, tuple] = {}
    bangs_islands = 0
    bangs_faces = 0
    sorted_islands = 0

    island_id = 0
    for f in bm.faces:
        if f.index in visited:
            continue
        if f.material_index not in hair_slot_set:
            visited.add(f.index)
            face_sort_key[f.index] = (0, f.material_index, 0, 0.0, f.index)
            continue
        slot = f.material_index
        q = deque([f])
        visited.add(f.index)
        comp = []
        while q:
            cur = q.popleft()
            comp.append(cur)
            for e in cur.edges:
                for lf in e.link_faces:
                    if lf.index not in visited and lf.material_index == slot:
                        visited.add(lf.index)
                        q.append(lf)

        # Island centroid, mean U, radial distance.
        verts_seen = set()
        pts: list[Vector] = []
        for cf in comp:
            for v in cf.verts:
                if v.index not in verts_seen:
                    verts_seen.add(v.index)
                    pts.append(v.co)
        c = sum(pts, Vector((0.0, 0.0, 0.0))) / max(1, len(pts))
        if uv_layer is not None:
            us = [loop[uv_layer].uv.x % 1.0 for cf in comp for loop in cf.loops]
            um = sum(us) / max(1, len(us))
        else:
            um = 0.0
        is_outer = 1 if um >= 0.50 else 0
        if spine_pts:
            r = _dist_to_polyline(c, spine_pts)
        else:
            r = (c - head_center).length

        target_slot = slot
        if slot == src_bangs_slot and bangs_slot >= 0 and bangs_predicate(c):
            target_slot = bangs_slot
            bangs_islands += 1
            bangs_faces += len(comp)
            for cf in comp:
                cf.material_index = bangs_slot

        key = (1, target_slot, is_outer, round(float(r), 5), island_id)
        for cf in comp:
            face_sort_key[cf.index] = key
        island_id += 1
        sorted_islands += 1

    ordered = sorted(face_sort_key.items(), key=lambda kv: kv[1])
    rank = {fi: idx for idx, (fi, _) in enumerate(ordered)}
    bm.faces.sort(key=lambda f: rank[f.index])
    bm.faces.index_update()
    bm.to_mesh(me)
    bm.free()
    me.update()
    print(f"    sorted {mesh_obj.name}: split {bangs_islands} bangs islands ({bangs_faces} faces -> {bangs_mat_name}), sorted {sorted_islands} hair islands inner->outer")


def convert_materials(meshes: list[bpy.types.Object], prefix: str, is_tachy: bool) -> None:
    seen: set[str] = set()
    hair_idx = 0
    for mo in meshes:
        for mat in mo.data.materials:
            if not mat or mat.name in seen:
                continue
            seen.add(mat.name)
            low = mat.name.lower()
            if "head_v02_jali" in low or "na_21_head" in low:
                bake_head_material(mat, prefix)
            elif ("eyerefractive1" in low or "na_21_eye" in low) and not any(k in low for k in ("eyebrow", "eyelash", "eyeshadow")):
                bake_eye_material(mat, prefix)
            elif "hair" in low or "eve_hr" in low:
                bake_hair_material(mat, prefix, hair_idx)
                hair_idx += 1
            elif "eyebrow" in low:
                bake_alpha_card_material(mat, prefix, "Eyebrow")
            elif "eyeshadow" in low:
                bake_alpha_card_material(mat, prefix, "Eyeshadow")
            elif "tongue" in low:
                bake_oral_material(mat, prefix, "Tongue")
            elif "teeth" in low:
                bake_oral_material(mat, prefix, "Teeth")
            else:
                simplify_standard_material(mat, is_tachy)


def eval_verts(arm_obj: bpy.types.Object, mesh_obj: bpy.types.Object) -> np.ndarray:
    deps = bpy.context.evaluated_depsgraph_get()
    ev = mesh_obj.evaluated_get(deps)
    me = ev.to_mesh()
    n = len(me.vertices)
    buf = np.empty(n * 3, dtype=np.float32)
    me.vertices.foreach_get("co", buf)
    ev.to_mesh_clear()
    return buf.reshape((n, 3))


def verify_deformation(arm_obj: bpy.types.Object, body_mesh: bpy.types.Object, head_meshes: list[bpy.types.Object]) -> None:
    print(f"  running pre-export deformation test on {arm_obj.name}...")
    rest_body = eval_verts(arm_obj, body_mesh)
    rest_head = [eval_verts(arm_obj, m) for m in head_meshes]

    # Raw mesh vertex coordinates should match rest-posed evaluated vertices.
    raw_body = np.empty(len(body_mesh.data.vertices) * 3, dtype=np.float32)
    body_mesh.data.vertices.foreach_get("co", raw_body)
    raw_body = raw_body.reshape((-1, 3))
    rest_drift = float(np.linalg.norm(rest_body - raw_body, axis=1).max())
    print(f"    rest_drift_max={rest_drift:.6f}m")
    assert rest_drift < 0.005, f"Rest pose vertex drift too high: {rest_drift}"

    # Rotate Bip001-L-UpperArm by +30 deg and confirm hand moves, right hand & feet stay put.
    pb_arm = arm_obj.pose.bones["Bip001-L-UpperArm"]
    pb_arm.rotation_mode = "XYZ"
    pb_arm.rotation_euler = Euler((0.5236, 0.0, 0.0))
    bpy.context.view_layer.update()
    posed_body = eval_verts(arm_obj, body_mesh)
    delta = np.linalg.norm(posed_body - rest_body, axis=1)

    def max_delta_for_group(gname: str) -> float:
        vg = body_mesh.vertex_groups.get(gname)
        if not vg:
            return -1.0
        idxs = [v.index for v in body_mesh.data.vertices if any(g.group == vg.index and g.weight > 0.5 for g in v.groups)]
        return float(delta[idxs].max()) if idxs else -1.0

    l_hand_d = max_delta_for_group("Bip001-L-Hand")
    r_hand_d = max_delta_for_group("Bip001-R-Hand")
    l_foot_d = max_delta_for_group("Bip001-L-Foot")
    print(f"    L-UpperArm +30deg: L-Hand={l_hand_d:.4f}m, R-Hand={r_hand_d:.6f}m, L-Foot={l_foot_d:.6f}m")
    assert l_hand_d > 0.08, f"Left hand barely moved: {l_hand_d}"
    assert r_hand_d < 0.001, f"Right hand moved unexpectedly: {r_hand_d}"
    assert l_foot_d < 0.001, f"Left foot moved unexpectedly: {l_foot_d}"

    # Reset arm, rotate Bip001-Head by +25 deg.
    pb_arm.rotation_euler = Euler((0.0, 0.0, 0.0))
    pb_head = arm_obj.pose.bones["Bip001-Head"]
    pb_head.rotation_mode = "XYZ"
    pb_head.rotation_euler = Euler((0.0, 0.0, 0.4363))
    bpy.context.view_layer.update()
    for m, r0 in zip(head_meshes, rest_head):
        p1 = eval_verts(arm_obj, m)
        d = float(np.linalg.norm(p1 - r0, axis=1).max())
        print(f"    Head +25deg: {m.name} max_delta={d:.4f}m")
        assert d > 0.02, f"Head mesh {m.name} did not follow Bip001-Head: {d}"
    pb_head.rotation_euler = Euler((0.0, 0.0, 0.0))
    bpy.context.view_layer.update()

    # For Eve, also verify planted EzHair_* bones move mobile bangs without touching scalp or face.
    if "EzHair_Bang_CL_01" in arm_obj.pose.bones and "EzHair_Side_L_01" in arm_obj.pose.bones:
        bangs_obj = bpy.data.objects["CH_P_EVE_Hair_Seperate_001-1_Hair_V01"]
        face_obj = bpy.data.objects["CH_P_EVE_Face_Jali3"]
        b0 = eval_verts(arm_obj, bangs_obj)
        f0 = eval_verts(arm_obj, face_obj)
        for bn in ("EzHair_Bang_CL_01", "EzHair_Side_L_01"):
            pb = arm_obj.pose.bones[bn]
            pb.rotation_mode = "XYZ"
            pb.rotation_euler = Euler((0.3491, 0.0, 0.0))
        bpy.context.view_layer.update()
        b1 = eval_verts(arm_obj, bangs_obj)
        f1 = eval_verts(arm_obj, face_obj)
        bd = np.linalg.norm(b1 - b0, axis=1)
        fd = float(np.linalg.norm(f1 - f0, axis=1).max())
        scalp_mask = b0[:, 2] > 1.695
        scalp_d = float(bd[scalp_mask].max()) if scalp_mask.any() else 0.0
        mobile_d = float(bd.max())
        print(f"    EzHair +20deg: bangs_max={mobile_d:.4f}m, scalp_apex={scalp_d:.6f}m, face_max={fd:.6f}m")
        assert mobile_d > 0.012, f"Planted hair bones barely moved bangs: {mobile_d}"
        assert scalp_d < 0.001, f"Scalp apex moved unexpectedly: {scalp_d}"
        assert fd < 0.0001, f"Face moved unexpectedly: {fd}"
        for bn in ("EzHair_Bang_CL_01", "EzHair_Side_L_01"):
            arm_obj.pose.bones[bn].rotation_euler = Euler((0.0, 0.0, 0.0))
        bpy.context.view_layer.update()

    # For Eve, verify 1-to-1 10-chain ponytail isolation & zero root detachment on CH_P_EVE_Hair_PonyTail_2.
    if "EzTail_01_03" in arm_obj.pose.bones and "Ab-TL-HairB01" in arm_obj.data.bones:
        tail_obj = bpy.data.objects["CH_P_EVE_Hair_PonyTail_2"]
        face_obj = bpy.data.objects["CH_P_EVE_Face_Jali3"]
        t0 = eval_verts(arm_obj, tail_obj)
        f0 = eval_verts(arm_obj, face_obj)
        tie_b = arm_obj.data.bones["Ab-TL-HairB01"]
        tie_co = np.array([tie_b.head_local.x, tie_b.head_local.y, tie_b.head_local.z], dtype=np.float32)
        tie_mask = np.linalg.norm(t0 - tie_co[None, :], axis=1) <= 0.010
        best_cid = max(range(1, 10), key=lambda c: float(arm_obj.data.bones[f"EzTail_{c:02d}_01"].head_local.z - arm_obj.data.bones[f"EzTail_{c:02d}_07"].tail_local.z))
        test_prefix = f"EzTail_{best_cid:02d}_"
        test_bone = f"{test_prefix}03"
        vg_map = {vg.index: vg.name for vg in tail_obj.vertex_groups}
        t_mask = np.zeros(len(t0), dtype=bool)
        other_mask = np.zeros(len(t0), dtype=bool)
        for vi, v in enumerate(tail_obj.data.vertices):
            has_t = any(vg_map[g.group].startswith(test_prefix) and g.weight > 1e-4 for g in v.groups)
            has_o = any(((vg_map[g.group].startswith("EzTail_") and not vg_map[g.group].startswith(test_prefix)) or (vg_map[g.group].startswith("Ab-TL-HairB") and vg_map[g.group] != "Ab-TL-HairB01")) and g.weight > 1e-4 for g in v.groups)
            if has_t:
                t_mask[vi] = True
            if has_o:
                other_mask[vi] = True
        pb = arm_obj.pose.bones[test_bone]
        pb.rotation_mode = "XYZ"
        pb.rotation_euler = Euler((0.5236, 0.0, 0.0))  # +30deg
        bpy.context.view_layer.update()
        t1 = eval_verts(arm_obj, tail_obj)
        f1 = eval_verts(arm_obj, face_obj)
        td_all = np.linalg.norm(t1 - t0, axis=1)
        t_max = float(td_all[t_mask].max()) if t_mask.any() else 0.0
        tie_max = float(td_all[tie_mask].max()) if tie_mask.any() else 0.0
        other_max = float(td_all[other_mask].max()) if other_mask.any() else 0.0
        fd = float(np.linalg.norm(f1 - f0, axis=1).max())
        print(f"    {test_bone} +30deg: chain_max={t_max:.4f}m, tie_root_max={tie_max:.6f}m, other_9chains_max={other_max:.6f}m, face_max={fd:.6f}m")
        assert t_max > 0.10, f"{test_bone} barely moved its chain: {t_max}"
        assert tie_max < 0.0001, f"Ponytail tie root moved unexpectedly: {tie_max}"
        assert other_max < 0.0001, f"Cross-chain deformation detected on other ponytail chains: {other_max}"
        assert fd < 0.0001, f"Face moved from EzTail: {fd}"
        pb.rotation_euler = Euler((0.0, 0.0, 0.0))
        bpy.context.view_layer.update()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(1 << 20):
            h.update(chunk)
    return h.hexdigest()


def export_character(cfg: dict) -> dict:
    print(f"\n=== Exporting {cfg['name']} ===")
    bpy.ops.wm.open_mainfile(filepath=str(cfg["blend"]))
    keep_names = set(cfg["meshes"])
    joints = load_glb_joints(cfg["raw_glb"])
    print(f"  loaded {len(joints)} joints from {cfg['raw_glb'].name}")

    # Capture world matrices for each kept mesh BEFORE deleting old armatures/parents.
    y_shift = Matrix.Translation((0.0, -cfg["y_offset"], 0.0))
    Rz = Matrix.Rotation(-math.pi * 0.5, 4, "Z")

    kept_meshes: list[bpy.types.Object] = []
    for name in cfg["meshes"]:
        obj = bpy.data.objects.get(name)
        assert obj is not None, f"Missing mesh {name} in {cfg['blend']}"
        # Ensure visible in viewport and render.
        obj.hide_set(False)
        obj.hide_viewport = False
        obj.hide_render = False
        kept_meshes.append(obj)

    # Clear shape keys and capture baked vertex positions in final Blender space.
    baked_transforms: dict[str, Matrix] = {}
    for obj in kept_meshes:
        clear_shape_keys_to_basis(obj)
        baked_transforms[obj.name] = Rz @ y_shift @ obj.matrix_world.copy()

    # Unlink all objects from hidden collections and keep only kept_meshes in Scene Collection.
    sc = bpy.context.scene.collection
    for obj in kept_meshes:
        if obj.name not in sc.objects:
            sc.objects.link(obj)
        for col in list(obj.users_collection):
            if col != sc:
                col.objects.unlink(obj)
    for obj in list(bpy.data.objects):
        if obj.name not in keep_names:
            bpy.data.objects.remove(obj, do_unlink=True)
    for col in list(sc.children):
        bpy.data.collections.remove(col)

    # Reset parenting & bake world transform directly into vertices.
    for obj in kept_meshes:
        obj.parent = None
        obj.modifiers.clear()
        obj.matrix_world = Matrix.Identity(4)
        obj.data.transform(baked_transforms[obj.name])
        obj.data.update()
        remove_faces_by_materials(obj, set(cfg["drop_materials"]))

    # Re-assign rigid head-bound accessories/bangs cleanly to Bip001-Head.
    for rigid_name in cfg.get("rigid_head_meshes", []):
        obj = bpy.data.objects[rigid_name]
        assign_single_bone(obj, "Bip001-Head")
        print(f"    rebound {rigid_name} 100% to Bip001-Head")

    # Build unified single armature.
    arm_obj = build_armature(cfg["rig_name"], joints)
    planted_hair_count = 0
    if cfg.get("plant_eve_hair"):
        planted_chains = plant_eve_hair_bones(arm_obj, bpy.data.objects["CH_P_EVE_Hair_Seperate_001-1_Hair_V01"])
        planted_hair_count = len(planted_chains) * 3
        planted_tail_chains = plant_eve_ponytail_chains(arm_obj, bpy.data.objects["CH_P_EVE_Hair_PonyTail_2"])
        planted_hair_count += len(planted_tail_chains) * 7
    valid_bones = {b.name for b in arm_obj.data.bones}

    # Prune any vertex groups not in unified armature (safety check).
    for obj in kept_meshes:
        missing = [vg.name for vg in obj.vertex_groups if vg.name not in valid_bones]
        if missing:
            print(f"    WARN {obj.name}: removing {len(missing)} unknown vertex groups: {missing[:5]}")
            for m in missing:
                obj.vertex_groups.remove(obj.vertex_groups[m])
        obj.parent = arm_obj
        mod = obj.modifiers.new(name="Armature", type="ARMATURE")
        mod.object = arm_obj
        mod.use_vertex_groups = True

    # Convert shader graphs to glTF-2.0-native packed Principled BSDF.
    convert_materials(kept_meshes, cfg["prefix"], cfg["is_tachy"])

    # Split front-bangs material slots & sort hair islands inner->outer to prevent layer inversion.
    hc = Vector((0.0, 0.01, 1.59))
    if not cfg["is_tachy"]:
        split_and_sort_hair_cards(
            bpy.data.objects["CH_P_EVE_Hair_Seperate_001-1_Hair_V01"],
            hc,
            bangs_mat_name="MI_EVE_HR_01_Bangs",
            bangs_predicate=lambda c: (c.y < -0.025 and c.z < 1.695 and abs(math.degrees(math.atan2(c.x, -c.y))) < 44.0),
        )
        tail_pts = []
        for i in range(1, 10):
            bn = f"Ab-TL-HairB{i:02d}"
            if bn in arm_obj.data.bones:
                tail_pts.append(arm_obj.data.bones[bn].head_local.copy())
        split_and_sort_hair_cards(
            bpy.data.objects["CH_P_EVE_Hair_PonyTail_2"],
            hc,
            bangs_mat_name=None,
            spine_pts=tail_pts if len(tail_pts) >= 2 else None,
        )
        paint_bangs_vertex_alpha_stiffness(
            bpy.data.objects["CH_P_EVE_Hair_Seperate_001-1_Hair_V01"],
            is_tachy=False,
        )
    else:
        split_and_sort_hair_cards(
            bpy.data.objects["CH_NPC_TachyNPC_Body"],
            hc,
            bangs_mat_name="MI_CH_M_NA_21_Hair_Bangs",
            bangs_predicate=lambda c: (c.y < -0.020 and c.z > 1.40),
        )
        paint_bangs_vertex_alpha_stiffness(
            bpy.data.objects["CH_NPC_TachyNPC_Body"],
            is_tachy=True,
        )

    # Strip stale black color_attributes from all meshes except the bangs mesh painted above
    # so export_vertex_color="ACTIVE" never multiplies non-hair/eye/skin materials by (0,0,0).
    painted_mesh_name = "CH_NPC_TachyNPC_Body" if cfg["is_tachy"] else "CH_P_EVE_Hair_Seperate_001-1_Hair_V01"
    for obj in kept_meshes:
        if obj.name == painted_mesh_name:
            continue
        me_clean = obj.data
        if len(me_clean.color_attributes) > 0:
            while len(me_clean.color_attributes) > 0:
                me_clean.color_attributes.remove(me_clean.color_attributes[0])
            me_clean.update()
            print(f"    cleared stale color_attributes on {obj.name}")

    # Normalize mesh names and print final bounding boxes.
    total_verts = 0
    total_tris = 0
    for obj in kept_meshes:
        zs = [v.co.z for v in obj.data.vertices]
        ys = [v.co.y for v in obj.data.vertices]
        xs = [v.co.x for v in obj.data.vertices]
        total_verts += len(obj.data.vertices)
        total_tris += sum(max(0, len(p.vertices) - 2) for p in obj.data.polygons)
        print(f"  mesh {obj.name:40s} v={len(obj.data.vertices):6d} X=[{min(xs):+.3f},{max(xs):+.3f}] Y=[{min(ys):+.3f},{max(ys):+.3f}] Z=[{min(zs):+.3f},{max(zs):+.3f}]")

    # Verify deformation before exporting!
    body_obj = bpy.data.objects[cfg["body_mesh"]]
    head_objs = [bpy.data.objects[n] for n in cfg["head_meshes"]]
    verify_deformation(arm_obj, body_obj, head_objs)

    LOCAL_DIR.mkdir(parents=True, exist_ok=True)
    out_path = LOCAL_DIR / cfg["out_name"]
    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    for obj in kept_meshes:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj

    bpy.ops.export_scene.gltf(
        filepath=str(out_path),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_skins=True,
        export_all_influences=False,
        export_def_bones=False,
        export_vertex_color="ACTIVE",
        export_all_vertex_colors=False,
    )

    size_bytes = out_path.stat().st_size
    digest = sha256_file(out_path)
    print(f"  EXPORTED {out_path} ({size_bytes / 1e6:.2f} MB, sha256={digest[:16]}...)")

    ARCHIVE_DIR.mkdir(parents=True, exist_ok=True)
    arch_path = ARCHIVE_DIR / cfg["out_name"]
    shutil.copy2(out_path, arch_path)

    return {
        "name": cfg["name"],
        "file": cfg["out_name"],
        "source_blend": str(cfg["blend"]),
        "source_raw_glb": str(cfg["raw_glb"]),
        "bones": len(arm_obj.data.bones),
        "planted_hair_bones": planted_hair_count,
        "meshes": cfg["meshes"],
        "vertices": total_verts,
        "triangles": total_tris,
        "size_bytes": size_bytes,
        "sha256": digest,
    }


def main() -> None:
    configs = [
        {
            "name": "Eve",
            "prefix": "EVE",
            "is_tachy": False,
            "blend": SOURCE_ROOT / "Recheck" / "EVE-tint.blend",
            "raw_glb": SOURCE_ROOT / "studio" / "SB" / "Content" / "Art" / "Character" / "PC" / "CH_P_EVE_09" / "CH_P_EVE_09.glb",
            "rig_name": "EveRig",
            "y_offset": -0.46,
            "meshes": [
                "CH_P_EVE_09",
                "CH_P_EVE_Face_Jali3",
                "CH_P_EVE_Hair_Seperate_001-1_Hair_V01",
                "CH_P_EVE_Hair_PonyTail_2",
                "CH_ACC_HairPin",
            ],
            "body_mesh": "CH_P_EVE_09",
            "head_meshes": [
                "CH_P_EVE_Face_Jali3",
                "CH_P_EVE_Hair_Seperate_001-1_Hair_V01",
                "CH_P_EVE_Hair_PonyTail_2",
                "CH_ACC_HairPin",
            ],
            "rigid_head_meshes": [
                "CH_ACC_HairPin",
            ],
            "plant_eve_hair": True,
            "drop_materials": {
                "M_MikeEyeBlend_Inst",
                "EyeLight_Inst",
                "MA_TeethOcculusion_Inst1",
            },
            "out_name": "eve.glb",
        },
        {
            "name": "Tachy",
            "prefix": "TACHY",
            "is_tachy": True,
            "blend": SOURCE_ROOT / "Recheck" / "Tachy-tint.blend",
            "raw_glb": SOURCE_ROOT / "studio" / "SB" / "Content" / "Art" / "Character" / "NPC" / "CH_NPC_TachyNPC" / "CH_NPC_TachyNPC_Body.glb",
            "rig_name": "TachyRig",
            "y_offset": 0.46,
            "meshes": [
                "CH_NPC_TachyNPC_Body",
                "CH_NPC_TachyNPC_Face_Jali2",
            ],
            "body_mesh": "CH_NPC_TachyNPC_Body",
            "head_meshes": ["CH_NPC_TachyNPC_Face_Jali2"],
            "rigid_head_meshes": [],
            "drop_materials": {
                "MA_TeethOcculusion_Inst_tachy_jaliv2",
            },
            "out_name": "tachy.glb",
        },
    ]

    entries = [export_character(c) for c in configs]
    manifest = {
        "source_thread": "5bc5d519-fcf3-40f6-be91-2c1d3dfdb6a7",
        "source_environment": "7d95ea91-daac-426d-93b8-1e7270193928",
        "source_root": str(SOURCE_ROOT),
        "characters": entries,
    }
    manifest_path = ARCHIVE_DIR / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"\nManifest written: {manifest_path}")


if __name__ == "__main__":
    main()
