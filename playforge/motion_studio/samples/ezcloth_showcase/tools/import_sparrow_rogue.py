"""Extract Paragon Sparrow Rogue SkeletalMesh, APEX SimMesh, colliders, and bindings.

Reads the uncooked UE 4.19 (ue4=516) Sparrow_Rogue.uasset directly in pure Python
and emits local/sparrow_rogue.json + local/sparrow_rogue.bin for the Godot
motion_studio_ezcloth demo.

Coordinate conversion:
  UE cm (x, y, z) -> Godot right-handed Y-up metres (x, z, y) * 0.01
  (+X = Left, +Y = Up, +Z = Forward, matching SK_PC_ODA in core/oda_motion.gd).
  Because this map has determinant -1, all triangle windings are flipped
  (a, b, c) -> (a, c, b), smooth vertex normals are recomputed in Godot space,
  and the per-vertex FMeshToMeshVertData normal-offset sign is calibrated
  against the imported render rest position.

Run:
  py -3 import_sparrow_rogue.py [--uasset <path>] [--out <dir>]
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import json
import math
from pathlib import Path
import struct

DEFAULT_UASSET = Path(
    r"D:\Github\output\ParagonAssets-20261220_135757_628369\Sparrow\rogue"
    r"\Modeling\skin\Characters\Heroes\Sparrow\Skins\Rogue\Meshes\Sparrow_Rogue.uasset"
)
DEFAULT_OUT = Path(__file__).resolve().parents[3] / "local"
ASSET_MAGIC = 0x9E2A83C1
EXPECTED_UE4_VER = 516
EXPORT_STRIDE = 104
SOFT_VERTEX_STRIDE = 76
CLOTH_MAP_STRIDE = 64
HIDDEN_BY_DEFAULT = {"M05_EyeLash", "M07_Cornea", "M15_EyeShadow"}
STRAP_CHAIN_NAMES = (
    ("skirt_front_strap_c", ["skirt_front_strap_c_01", "skirt_front_strap_c_02", "skirt_front_strap_c_03", "skirt_front_strap_c_04"]),
    ("skirt_front_strap_l", ["skirt_front_strap_l_01", "skirt_front_strap_l_02", "skirt_front_strap_l_03"]),
    ("skirt_front_strap_r", ["skirt_front_strap_r_01", "skirt_front_strap_r_02", "skirt_front_strap_r_03", "skirt_front_strap_r_04"]),
)
CLOAK_SECTION_NAME = "M08_Cloak"


class Reader:
    def __init__(self, data: bytes, pos: int = 0) -> None:
        self.d = data
        self.p = pos

    def i32(self) -> int:
        v = struct.unpack_from("<i", self.d, self.p)[0]
        self.p += 4
        return v

    def u32(self) -> int:
        v = struct.unpack_from("<I", self.d, self.p)[0]
        self.p += 4
        return v

    def i16(self) -> int:
        v = struct.unpack_from("<h", self.d, self.p)[0]
        self.p += 2
        return v

    def u16(self) -> int:
        v = struct.unpack_from("<H", self.d, self.p)[0]
        self.p += 2
        return v

    def u8(self) -> int:
        v = self.d[self.p]
        self.p += 1
        return v

    def f32(self) -> float:
        v = struct.unpack_from("<f", self.d, self.p)[0]
        self.p += 4
        return v

    def fstr(self) -> str:
        length = self.i32()
        if length == 0:
            return ""
        if length < 0:
            size = (-length) * 2
            s = self.d[self.p : self.p + size].decode("utf-16le").rstrip("\x00")
            self.p += size
            return s
        s = self.d[self.p : self.p + length].decode("latin1").rstrip("\x00")
        self.p += length
        return s

    def fname(self, names: list[str]) -> str:
        idx = self.i32()
        num = self.i32()
        if not (0 <= idx < len(names)):
            raise ValueError(f"Bad FName index {idx} at offset {self.p - 8}")
        return f"{names[idx]}_{num - 1}" if num > 0 else names[idx]


def ue_cm_to_godot_m(v: tuple[float, float, float]) -> tuple[float, float, float]:
    return (v[0] * 0.01, v[2] * 0.01, v[1] * 0.01)


def qmul(
    a: tuple[float, float, float, float],
    b: tuple[float, float, float, float],
) -> tuple[float, float, float, float]:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def qrot(
    q: tuple[float, float, float, float],
    v: tuple[float, float, float],
) -> tuple[float, float, float]:
    x, y, z, w = q
    vx, vy, vz = v
    tx = 2.0 * (y * vz - z * vy)
    ty = 2.0 * (z * vx - x * vz)
    tz = 2.0 * (x * vy - y * vx)
    return (
        vx + w * tx + y * tz - z * ty,
        vy + w * ty + z * tx - x * tz,
        vz + w * tz + x * ty - y * tx,
    )


def compute_smooth_normals(
    verts: list[tuple[float, float, float]],
    indices: list[int],
) -> list[tuple[float, float, float]]:
    nx = [0.0] * len(verts)
    ny = [0.0] * len(verts)
    nz = [0.0] * len(verts)
    for k in range(0, len(indices), 3):
        a, b, c = indices[k], indices[k + 1], indices[k + 2]
        ax, ay, az = verts[a]
        abx, aby, abz = verts[b][0] - ax, verts[b][1] - ay, verts[b][2] - az
        acx, acy, acz = verts[c][0] - ax, verts[c][1] - ay, verts[c][2] - az
        cx = aby * acz - abz * acy
        cy = abz * acx - abx * acz
        cz = abx * acy - aby * acx
        nx[a] += cx; ny[a] += cy; nz[a] += cz
        nx[b] += cx; ny[b] += cy; nz[b] += cz
        nx[c] += cx; ny[c] += cy; nz[c] += cz
    out: list[tuple[float, float, float]] = []
    for x, y, z in zip(nx, ny, nz):
        length = math.sqrt(x * x + y * y + z * z)
        if length > 1e-12:
            inv = 1.0 / length
            out.append((x * inv, y * inv, z * inv))
        else:
            out.append((0.0, 1.0, 0.0))
    return out


def compute_tangents(
    verts: list[tuple[float, float, float]],
    normals: list[tuple[float, float, float]],
    uvs: list[tuple[float, float]],
    indices: list[int],
) -> list[tuple[float, float, float, float]]:
    nv = len(verts)
    t1x = [0.0] * nv; t1y = [0.0] * nv; t1z = [0.0] * nv
    t2x = [0.0] * nv; t2y = [0.0] * nv; t2z = [0.0] * nv
    for k in range(0, len(indices), 3):
        i0, i1, i2 = indices[k], indices[k + 1], indices[k + 2]
        p0, p1, p2 = verts[i0], verts[i1], verts[i2]
        uv0, uv1, uv2 = uvs[i0], uvs[i1], uvs[i2]
        x1, y1, z1 = p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]
        x2, y2, z2 = p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2]
        s1, s2 = uv1[0] - uv0[0], uv2[0] - uv0[0]
        t1, t2 = uv1[1] - uv0[1], uv2[1] - uv0[1]
        det = s1 * t2 - s2 * t1
        if abs(det) < 1e-8:
            continue
        r = 1.0 / det
        sdx = (x1 * t2 - x2 * t1) * r
        sdy = (y1 * t2 - y2 * t1) * r
        sdz = (z1 * t2 - z2 * t1) * r
        tdx = (x2 * s1 - x1 * s2) * r
        tdy = (y2 * s1 - y1 * s2) * r
        tdz = (z2 * s1 - z1 * s2) * r
        for i in (i0, i1, i2):
            t1x[i] += sdx; t1y[i] += sdy; t1z[i] += sdz
            t2x[i] += tdx; t2y[i] += tdy; t2z[i] += tdz

    out: list[tuple[float, float, float, float]] = []
    for i in range(nv):
        nx, ny, nz = normals[i]
        tx, ty, tz = t1x[i], t1y[i], t1z[i]
        ndott = nx * tx + ny * ty + nz * tz
        ox = tx - nx * ndott
        oy = ty - ny * ndott
        oz = tz - nz * ndott
        olen = math.sqrt(ox * ox + oy * oy + oz * oz)
        if olen > 1e-6:
            inv = 1.0 / olen
            ox *= inv; oy *= inv; oz *= inv
        else:
            # Fallback orthonormal axis perpendicular to normal
            ax, ay, az = (0.0, 0.0, 1.0) if abs(nz) < 0.9 else (1.0, 0.0, 0.0)
            ox = ay * nz - az * ny
            oy = az * nx - ax * nz
            oz = ax * ny - ay * nx
            olen = math.sqrt(ox * ox + oy * oy + oz * oz)
            inv = 1.0 / max(olen, 1e-8)
            ox *= inv; oy *= inv; oz *= inv
        # handedness = sign(dot(cross(n, t), t2))
        cx = ny * oz - nz * oy
        cy = nz * ox - nx * oz
        cz = nx * oy - ny * ox
        w = -1.0 if (cx * t2x[i] + cy * t2y[i] + cz * t2z[i]) < 0.0 else 1.0
        out.append((ox, oy, oz, w))
    return out


def parse_package(data: bytes) -> tuple[list[str], dict[str, tuple[int, int]]]:
    r = Reader(data)
    magic = r.u32()
    if magic != ASSET_MAGIC:
        raise ValueError(f"Unexpected package magic: {hex(magic)}")
    legacy = r.i32()
    if legacy != -4:
        r.i32()
    ue4_ver = r.i32()
    r.i32()  # licensee_ver
    if ue4_ver != EXPECTED_UE4_VER:
        raise ValueError(f"Expected UE4 file version {EXPECTED_UE4_VER}, got {ue4_ver}")
    cv_count = r.i32()
    r.p += cv_count * 20
    r.i32()  # total_header_size
    r.fstr()  # folder name
    r.u32()  # package_flags
    name_cnt = r.i32()
    name_off = r.i32()
    r.fstr()  # localization id
    r.i32()  # gatherable text count
    r.i32()  # gatherable text offset
    exp_cnt = r.i32()
    exp_off = r.i32()
    imp_cnt = r.i32()
    imp_off = r.i32()
    dep_off = r.i32()
    if exp_cnt > 0 and (dep_off - exp_off) != exp_cnt * EXPORT_STRIDE:
        raise ValueError(
            f"Unexpected export stride: ({dep_off} - {exp_off}) / {exp_cnt}"
        )

    nr = Reader(data, name_off)
    names: list[str] = []
    for _ in range(name_cnt):
        names.append(nr.fstr())
        nr.u32()  # hashes

    # Validate import table readable
    if imp_cnt < 0 or imp_off < 0:
        raise ValueError("Invalid import table")

    er = Reader(data, exp_off)
    exports: dict[str, tuple[int, int]] = {}
    for _ in range(exp_cnt):
        _cls, _sup, _tmpl, _outer, on_i, on_n, _oflags, ssize, soff = struct.unpack_from(
            "<iiiiiiIqq", data, er.p
        )
        er.p += EXPORT_STRIDE
        ename = f"{names[on_i]}_{on_n - 1}" if on_n > 0 else names[on_i]
        exports[ename] = (soff, ssize)
    return names, exports


def read_tagged_props(
    r: Reader,
    names: list[str],
    depth: int = 0,
    max_depth: int = 5,
    parse_struct_arrays: set[str] | None = None,
) -> dict[str, object]:
    out: dict[str, object] = {}
    while True:
        pname = r.fname(names)
        if pname == "None":
            break
        ptype = r.fname(names)
        size = r.i32()
        arr_idx = r.i32()
        extra: dict[str, str] = {}
        if ptype == "StructProperty":
            extra["struct"] = r.fname(names)
            r.p += 16  # struct guid
        elif ptype == "BoolProperty":
            val = bool(r.u8())
            if r.u8():
                r.p += 16
            out[pname] = val
            continue
        elif ptype in ("ByteProperty", "EnumProperty"):
            extra["enum"] = r.fname(names)
        elif ptype == "ArrayProperty":
            extra["inner"] = r.fname(names)
        elif ptype == "MapProperty":
            extra["key"] = r.fname(names)
            extra["val"] = r.fname(names)
        if r.u8():
            r.p += 16  # property guid
        start = r.p
        end = start + size

        val: object = None
        if ptype == "IntProperty":
            val = r.i32()
        elif ptype == "UInt32Property":
            val = r.u32()
        elif ptype == "UInt16Property":
            val = r.u16()
        elif ptype == "FloatProperty":
            val = r.f32()
        elif ptype == "NameProperty":
            val = r.fname(names)
        elif ptype == "StrProperty":
            val = r.fstr()
        elif ptype == "ObjectProperty":
            val = r.i32()
        elif ptype in ("ByteProperty", "EnumProperty"):
            val = r.fname(names) if extra["enum"] != "None" else r.u8()
        elif ptype == "StructProperty":
            st = extra["struct"]
            if st == "Vector":
                val = (r.f32(), r.f32(), r.f32())
            elif st == "Rotator":
                val = (r.f32(), r.f32(), r.f32())
            elif st == "Quat":
                val = (r.f32(), r.f32(), r.f32(), r.f32())
            elif st == "Guid":
                val = r.d[r.p : r.p + 16].hex()
                r.p += 16
            elif depth < max_depth:
                val = read_tagged_props(r, names, depth + 1, max_depth, parse_struct_arrays)
        elif ptype == "ArrayProperty":
            cnt = r.i32()
            inner = extra["inner"]
            if inner == "StructProperty":
                r.fname(names)  # inner name
                r.fname(names)  # inner type
                in_sz = r.i32()
                r.i32()  # inner array idx
                in_st = r.fname(names)
                r.p += 16  # inner struct guid
                if r.u8():
                    r.p += 16
                if in_st == "Vector":
                    val = [struct.unpack_from("<3f", r.d, r.p + i * 12) for i in range(cnt)]
                elif in_st == "ClothVertBoneData":
                    val = (cnt, in_sz, r.p)
                elif in_st == "ClothLODData":
                    # Only parse LOD[0]; subsequent LODs follow custom binary transition arrays.
                    val = [read_tagged_props(r, names, depth + 1, max_depth, parse_struct_arrays)]
                elif parse_struct_arrays and in_st in parse_struct_arrays:
                    val = [
                        read_tagged_props(r, names, depth + 1, max_depth, parse_struct_arrays)
                        for _ in range(cnt)
                    ]
                else:
                    val = None
            elif inner == "FloatProperty":
                val = list(struct.unpack_from(f"<{cnt}f", r.d, r.p))
            elif inner == "UInt32Property":
                val = list(struct.unpack_from(f"<{cnt}I", r.d, r.p))
            elif inner == "IntProperty":
                val = list(struct.unpack_from(f"<{cnt}i", r.d, r.p))
            elif inner == "NameProperty":
                val = [r.fname(names) for _ in range(cnt)]
        r.p = end

        if pname in ("SphereIndices", "BoneIndices", "BoneWeights"):
            out.setdefault(pname, []).append((arr_idx, val))
        else:
            out[pname] = val
    return out


def parse_cloth_bone_data(
    data: bytes,
    names: list[str],
    cnt: int,
    start: int,
    used_bone_names: list[str],
    bone_name_to_idx: dict[str, int],
) -> tuple[list[int], list[float]]:
    used_to_global: list[int] = []
    for bn in used_bone_names:
        if bn not in bone_name_to_idx:
            raise ValueError(f"APEX UsedBoneName not found in RefSkeleton: {bn}")
        used_to_global.append(bone_name_to_idx[bn])

    r = Reader(data, start)
    out_bones: list[int] = []
    out_weights: list[float] = []
    for _ in range(cnt):
        bd = read_tagged_props(r, names, depth=0, max_depth=1)
        num_inf = int(bd.get("NumInfluences", 0))  # type: ignore[arg-type]
        raw_idx = {int(ai): int(v) for ai, v in bd.get("BoneIndices", [])}  # type: ignore[union-attr]
        raw_w = {int(ai): float(v) for ai, v in bd.get("BoneWeights", [])}  # type: ignore[union-attr]
        pairs: list[tuple[float, int]] = []
        limit = max(0, min(num_inf, 8))
        for k in range(limit):
            bidx = raw_idx.get(k, -1)
            w = raw_w.get(k, 0.0)
            if 0 <= bidx < len(used_to_global) and math.isfinite(w) and w > 0.0:
                pairs.append((w, used_to_global[bidx]))
        if not pairs:
            pairs = [(1.0, 0)]
        pairs.sort(key=lambda x: x[0], reverse=True)
        pairs = pairs[:4]
        total = sum(w for w, _ in pairs)
        if total <= 0.0:
            pairs = [(1.0, 0)]
            total = 1.0
        while len(pairs) < 4:
            pairs.append((0.0, pairs[0][1]))
        for w, gidx in pairs:
            out_bones.append(gidx)
            out_weights.append(w / total)
    return out_bones, out_weights


def validate_simmesh_topology(
    verts: list[tuple[float, float, float]],
    indices: list[int],
    max_distances: list[float],
) -> tuple[int, int]:
    if len(indices) % 3 != 0:
        raise ValueError("SimMesh index count is not divisible by 3")
    if len(indices) > len(verts) * 12:
        raise ValueError(f"SimMesh index count {len(indices)} exceeds 12 * verts ({len(verts) * 12})")
    edges: Counter[tuple[int, int]] = Counter()
    faces: set[tuple[int, int, int]] = set()
    adj: dict[int, set[int]] = defaultdict(set)
    degen = 0
    dup_face = 0
    zero_edges = 0
    for k in range(0, len(indices), 3):
        a, b, c = indices[k], indices[k + 1], indices[k + 2]
        if a == b or b == c or c == a:
            degen += 1
            continue
        fk = tuple(sorted((a, b, c)))
        if fk in faces:
            dup_face += 1
        faces.add(fk)
        for u, v in ((a, b), (b, c), (c, a)):
            ek = (min(u, v), max(u, v))
            edges[ek] += 1
            adj[u].add(v)
            adj[v].add(u)
            if math.dist(verts[u], verts[v]) < 1e-6:
                zero_edges += 1
    non_manifold = sum(1 for c in edges.values() if c > 2)
    if degen or dup_face or non_manifold or zero_edges:
        raise ValueError(
            f"SimMesh topology invalid: degen={degen} dup={dup_face} "
            f"non_manifold={non_manifold} zero_edges={zero_edges}"
        )
    seen: set[int] = set()
    for v in range(len(verts)):
        if v in seen:
            continue
        stack = [v]
        comp: set[int] = set()
        while stack:
            x = stack.pop()
            if x in seen:
                continue
            seen.add(x)
            comp.add(x)
            stack.extend(adj[x] - seen)
        fixed_in_comp = sum(1 for x in comp if max_distances[x] <= 0.0)
        if fixed_in_comp == 0:
            raise ValueError(f"SimMesh component of size {len(comp)} has no pinned vertices")
    fixed_count = sum(1 for d in max_distances if d <= 0.0)
    moving_count = len(max_distances) - fixed_count
    if fixed_count == 0 or moving_count == 0:
        raise ValueError(f"Expected both fixed and moving vertices, got {fixed_count}/{moving_count}")
    return fixed_count, moving_count


def pack_f32(buf: bytearray, values: list[float] | tuple[float, ...]) -> tuple[int, int]:
    off = len(buf)
    buf.extend(struct.pack(f"<{len(values)}f", *values))
    return off, len(buf) - off


def pack_i32(buf: bytearray, values: list[int] | tuple[int, ...]) -> tuple[int, int]:
    off = len(buf)
    buf.extend(struct.pack(f"<{len(values)}i", *values))
    return off, len(buf) - off


def parse_skeletal_mesh(
    data: bytes,
    names: list[str],
    exp_offset: int,
) -> tuple[
    list[str],
    list[dict[str, object]],
    list[tuple[float, float, float, float]],
    list[tuple[float, float, float]],
    list[dict[str, object]],
    tuple[int, int] | None,
]:
    r = Reader(data, exp_offset)
    read_tagged_props(r, names, depth=0, max_depth=1)
    r.i32()  # bHasGuid
    r.u8(); r.u8()  # StripFlags
    r.p += 28  # FBoxSphereBounds (origin 3f + boxExtent 3f + sphereRadius 1f)

    mat_cnt = r.i32()
    mat_names: list[str] = []
    for _ in range(mat_cnt):
        r.i32()  # mat ref
        slot_name = r.fname(names)
        r.fname(names)  # imported slot name
        r.p += 24  # FMeshUVChannelInfo
        mat_names.append(slot_name)

    bone_cnt = r.i32()
    bone_info: list[tuple[str, int]] = []
    for _ in range(bone_cnt):
        bname = r.fname(names)
        parent = r.i32()
        r.fstr()  # export name
        bone_info.append((bname, parent))
    pose_cnt = r.i32()
    if pose_cnt != bone_cnt:
        raise ValueError(f"Bone count {bone_cnt} != pose count {pose_cnt}")
    ref_pose: list[tuple[tuple[float, float, float, float], tuple[float, float, float]]] = []
    for _ in range(pose_cnt):
        q = (r.f32(), r.f32(), r.f32(), r.f32())
        t = (r.f32(), r.f32(), r.f32())
        r.p += 12  # scale
        ref_pose.append((q, t))

    name_map_cnt = r.i32()
    if name_map_cnt == bone_cnt:
        for _ in range(name_map_cnt):
            r.fname(names)
            r.i32()
    else:
        r.p -= 4

    world_q: list[tuple[float, float, float, float]] = []
    world_t: list[tuple[float, float, float]] = []
    bones: list[dict[str, object]] = []
    for i, (bname, parent) in enumerate(bone_info):
        lq, lt = ref_pose[i]
        if parent == -1:
            wq, wt = lq, lt
        else:
            pq, pt = world_q[parent], world_t[parent]
            rt = qrot(pq, lt)
            wt = (pt[0] + rt[0], pt[1] + rt[1], pt[2] + rt[2])
            wq = qmul(pq, lq)
        world_q.append(wq)
        world_t.append(wt)
        gx, gy, gz = ue_cm_to_godot_m(wt)
        bones.append({"name": bname, "parent": parent, "rest": [round(gx, 7), round(gy, 7), round(gz, 7)]})

    lod_cnt = r.i32()
    if lod_cnt < 1:
        raise ValueError("SkeletalMesh has no LOD models")
    r.u8(); r.u8()  # LOD0 StripFlags
    sec_cnt = r.i32()

    raw_sections: list[dict[str, object]] = []
    cloak_map_info: tuple[int, int] | None = None
    for si in range(sec_cnt):
        r.u8(); r.u8()  # section StripFlags
        mat_idx = r.u16()
        base_idx = r.u32()
        num_tris = r.u32()
        r.p += 9  # bRecomputeTangent .. bCastShadow
        base_vtx = r.u32()
        nv = r.i32()
        vstart = r.p
        r.p += nv * SOFT_VERTEX_STRIDE
        bm_cnt = r.i32()
        bone_map = [r.u16() for _ in range(bm_cnt)]
        r.i32()  # num_verts
        r.i32()  # max_bone_influences
        cloth_cnt = r.i32()
        cstart = r.p
        r.p += cloth_cnt * CLOTH_MAP_STRIDE
        r.i16()  # CorrespondClothAssetIndex
        r.p += 16  # AssetGuid
        r.i32()  # ClothAssetLODIndex
        ov_cnt = r.i32()
        for _ in range(ov_cnt):
            r.i32()
            vc = r.i32()
            r.p += vc * 4
        r.i32()  # bDisabled

        sname = mat_names[mat_idx]
        if sname == CLOAK_SECTION_NAME:
            if cloth_cnt != nv:
                raise ValueError(f"Cloak mapping count {cloth_cnt} != vertex count {nv}")
            cloak_map_info = (cstart, cloth_cnt)
        raw_sections.append(
            {
                "index": si,
                "name": sname,
                "baseIdx": base_idx,
                "numTris": num_tris,
                "baseVtx": base_vtx,
                "nv": nv,
                "vstart": vstart,
                "boneMap": bone_map,
            }
        )

    idx_cnt = r.i32()
    index_buffer = struct.unpack_from(f"<{idx_cnt}I", data, r.p)
    r.p += idx_cnt * 4

    sections: list[dict[str, object]] = []
    for raw in raw_sections:
        nv = int(raw["nv"])  # type: ignore[arg-type]
        vstart = int(raw["vstart"])  # type: ignore[arg-type]
        base_idx = int(raw["baseIdx"])  # type: ignore[arg-type]
        num_tris = int(raw["numTris"])  # type: ignore[arg-type]
        base_vtx = int(raw["baseVtx"])  # type: ignore[arg-type]
        bone_map: list[int] = raw["boneMap"]  # type: ignore[assignment]

        verts: list[tuple[float, float, float]] = []
        uvs: list[tuple[float, float]] = []
        v_bones: list[int] = []
        v_weights: list[float] = []
        for k in range(nv):
            off = vstart + k * SOFT_VERTEX_STRIDE
            px, py, pz = struct.unpack_from("<3f", data, off)
            verts.append(ue_cm_to_godot_m((px, py, pz)))
            u0, v0 = struct.unpack_from("<2f", data, off + 24)
            uvs.append((u0, v0))
            ib = data[off + 60 : off + 68]
            iw = data[off + 68 : off + 76]
            pairs: list[tuple[float, int]] = []
            for slot in range(8):
                w = iw[slot]
                if w > 0 and ib[slot] < len(bone_map):
                    pairs.append((float(w), bone_map[ib[slot]]))
            if not pairs:
                pairs = [(1.0, 0)]
            pairs.sort(key=lambda x: x[0], reverse=True)
            pairs = pairs[:4]
            total = sum(w for w, _ in pairs)
            while len(pairs) < 4:
                pairs.append((0.0, pairs[0][1]))
            for w, gidx in pairs:
                v_bones.append(gidx)
                v_weights.append(w / total)

        local_indices: list[int] = []
        slice_end = base_idx + num_tris * 3
        if slice_end > idx_cnt:
            raise ValueError(f"Section {raw['name']} index slice exceeds buffer")
        for k in range(base_idx, slice_end, 3):
            a = int(index_buffer[k]) - base_vtx
            b = int(index_buffer[k + 1]) - base_vtx
            c = int(index_buffer[k + 2]) - base_vtx
            if not (0 <= a < nv and 0 <= b < nv and 0 <= c < nv):
                raise ValueError(f"Section {raw['name']} index out of range: {(a, b, c)} nv={nv}")
            # Flip winding for det = -1 coordinate swap.
            local_indices.extend((a, c, b))

        normals = compute_smooth_normals(verts, local_indices)
        tangents = compute_tangents(verts, normals, uvs, local_indices)
        sections.append(
            {
                "index": raw["index"],
                "name": raw["name"],
                "verts": verts,
                "normals": normals,
                "uvs": uvs,
                "tangents": tangents,
                "bones": v_bones,
                "weights": v_weights,
                "indices": local_indices,
            }
        )

    return mat_names, bones, world_q, world_t, sections, cloak_map_info


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    if abs(edge1 - edge0) < 1e-12:
        return 1.0 if x >= edge1 else 0.0
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def fit_point_on_simmesh(
    sim_verts: list[tuple[float, float, float]],
    sim_indices: list[int],
    tx: float,
    ty: float,
) -> tuple[tuple[float, float, float], tuple[int, int, int], tuple[float, float, float], float]:
    best_d = 1e9
    best_pos = (tx, ty, 0.0)
    best_tri = (0, 0, 0)
    best_bary = (1.0, 0.0, 0.0)
    for k in range(0, len(sim_indices), 3):
        i0, i1, i2 = sim_indices[k], sim_indices[k + 1], sim_indices[k + 2]
        a, b, c = sim_verts[i0], sim_verts[i1], sim_verts[i2]
        if (a[2] + b[2] + c[2]) / 3.0 >= -0.02:
            continue
        abx, aby, abz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
        acx, acy, acz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
        cx = aby * acz - abz * acy
        cy = abz * acx - abx * acz
        cz = abx * acy - aby * acx
        area = 0.5 * math.sqrt(cx * cx + cy * cy + cz * cz)
        if area <= 1e-4:
            continue
        den = abx * acy - acx * aby
        if abs(den) < 1e-10:
            continue
        v2x, v2y = tx - a[0], ty - a[1]
        b1 = (v2x * acy - acx * v2y) / den
        b2 = (abx * v2y - v2x * aby) / den
        b0 = 1.0 - b1 - b2
        cb0, cb1, cb2 = max(0.0, b0), max(0.0, b1), max(0.0, b2)
        cs = cb0 + cb1 + cb2
        if cs <= 1e-12:
            continue
        cb0 /= cs; cb1 /= cs; cb2 /= cs
        px = a[0] * cb0 + b[0] * cb1 + c[0] * cb2
        py = a[1] * cb0 + b[1] * cb1 + c[1] * cb2
        pz = a[2] * cb0 + b[2] * cb1 + c[2] * cb2
        d = math.hypot(px - tx, py - ty)
        if d < best_d:
            best_d = d
            best_pos = (px, py, pz)
            best_tri = (i0, i1, i2)
            best_bary = (cb0, cb1, cb2)
    return best_pos, best_tri, best_bary, best_d


def build_yfork_cloak_bones(
    bones: list[dict[str, object]],
    bone_name_to_idx: dict[str, int],
    sim_verts: list[tuple[float, float, float]],
    sim_indices: list[int],
    sim_alpha: list[float],
) -> list[dict[str, object]]:
    def half_w(y: float) -> float:
        band = [v for v in sim_verts if abs(v[1] - y) < 0.06 and v[2] < -0.05]
        if not band:
            raise ValueError(f"No back-sheet SimMesh vertices near y={y:.2f}")
        return 0.5 * (max(v[0] for v in band) - min(v[0] for v in band))

    specs: list[tuple[str, str, str, float, float, bool]] = [
        ("cloak_stem_0", "spine_03", "stem", 0.0, 1.48, True),
        ("cloak_stem_1", "cloak_stem_0", "stem", 0.0, 1.24, False),
        ("cloak_stem_2", "cloak_stem_1", "stem", 0.0, 1.00, False),
        ("cloak_l_0", "cloak_stem_2", "left", +0.50 * half_w(0.96), 0.96, False),
        ("cloak_l_1", "cloak_l_0", "left", +0.50 * half_w(0.72), 0.72, False),
        ("cloak_l_2", "cloak_l_1", "left", +0.50 * half_w(0.48), 0.48, False),
        ("cloak_l_3", "cloak_l_2", "left", +0.50 * half_w(0.24), 0.24, False),
        ("cloak_r_0", "cloak_stem_2", "right", -0.50 * half_w(0.96), 0.96, False),
        ("cloak_r_1", "cloak_r_0", "right", -0.50 * half_w(0.72), 0.72, False),
        ("cloak_r_2", "cloak_r_1", "right", -0.50 * half_w(0.48), 0.48, False),
        ("cloak_r_3", "cloak_r_2", "right", -0.50 * half_w(0.24), 0.24, False),
    ]
    cloak_bones: list[dict[str, object]] = []
    for name, parent_name, branch, tx, ty, is_root in specs:
        pos, tri, bary, xy_err = fit_point_on_simmesh(sim_verts, sim_indices, tx, ty)
        if xy_err >= 0.005:
            raise ValueError(f"Cloak bone {name} fit xy_err={xy_err:.5f} m >= 0.005 m at ({tx:.3f}, {ty:.3f})")
        b_alpha = sum(bary[k] * sim_alpha[tri[k]] for k in range(3))
        b_idx = len(bones)
        p_idx = bone_name_to_idx[parent_name]
        rest = [round(pos[0], 7), round(pos[1], 7), round(pos[2], 7)]
        bones.append({"name": name, "parent": p_idx, "rest": rest})
        bone_name_to_idx[name] = b_idx
        cloak_bones.append(
            {
                "boneIndex": b_idx,
                "name": name,
                "parent": p_idx,
                "branch": branch,
                "isRoot": is_root,
                "rest": rest,
                "simTri": list(tri),
                "simBary": [round(bary[0], 7), round(bary[1], 7), round(bary[2], 7)],
                "alpha": round(b_alpha, 6),
                "fitErrM": round(xy_err, 6),
            }
        )
    return cloak_bones


def _piecewise_station_weights(
    y: float,
    stations: list[tuple[float, str]],
) -> dict[str, float]:
    # stations ordered from highest y to lowest y
    if y >= stations[0][0]:
        return {stations[0][1]: 1.0}
    if y <= stations[-1][0]:
        return {stations[-1][1]: 1.0}
    for i in range(len(stations) - 1):
        y_hi, n_hi = stations[i]
        y_lo, n_lo = stations[i + 1]
        if y_lo <= y <= y_hi:
            t = (y_hi - y) / max(1e-6, y_hi - y_lo)
            t = t * t * (3.0 - 2.0 * t)
            return {n_hi: 1.0 - t, n_lo: t}
    return {stations[-1][1]: 1.0}


def build_cloak_bone_skin(
    cloak_sec: dict[str, object],
    cloak_bones: list[dict[str, object]],
    bone_name_to_idx: dict[str, int],
    map_src_idx: list[int],
    map_bary_dist: list[float],
    sim_alpha: list[float],
) -> tuple[list[int], list[float], dict[str, int]]:
    cloak_verts: list[tuple[float, float, float]] = cloak_sec["verts"]  # type: ignore[assignment]
    body_bones: list[int] = cloak_sec["bones"]  # type: ignore[assignment]
    body_weights: list[float] = cloak_sec["weights"]  # type: ignore[assignment]
    by_name = {str(b["name"]): b for b in cloak_bones}
    stem_stations = [
        (float(by_name["cloak_stem_0"]["rest"][1]), "cloak_stem_0"),  # type: ignore[index]
        (float(by_name["cloak_stem_1"]["rest"][1]), "cloak_stem_1"),  # type: ignore[index]
        (float(by_name["cloak_stem_2"]["rest"][1]), "cloak_stem_2"),  # type: ignore[index]
    ]
    left_stations = [
        (float(by_name["cloak_l_0"]["rest"][1]), "cloak_l_0"),  # type: ignore[index]
        (float(by_name["cloak_l_1"]["rest"][1]), "cloak_l_1"),  # type: ignore[index]
        (float(by_name["cloak_l_2"]["rest"][1]), "cloak_l_2"),  # type: ignore[index]
        (float(by_name["cloak_l_3"]["rest"][1]), "cloak_l_3"),  # type: ignore[index]
    ]
    right_stations = [
        (float(by_name["cloak_r_0"]["rest"][1]), "cloak_r_0"),  # type: ignore[index]
        (float(by_name["cloak_r_1"]["rest"][1]), "cloak_r_1"),  # type: ignore[index]
        (float(by_name["cloak_r_2"]["rest"][1]), "cloak_r_2"),  # type: ignore[index]
        (float(by_name["cloak_r_3"]["rest"][1]), "cloak_r_3"),  # type: ignore[index]
    ]
    left_ids = {int(by_name[f"cloak_l_{k}"]["boneIndex"]) for k in range(4)}  # type: ignore[arg-type]
    right_ids = {int(by_name[f"cloak_r_{k}"]["boneIndex"]) for k in range(4)}  # type: ignore[arg-type]
    all_cloak_ids = {int(b["boneIndex"]) for b in cloak_bones}  # type: ignore[arg-type]

    out_bones: list[int] = []
    out_weights: list[float] = []
    coverage: dict[str, int] = {str(b["name"]): 0 for b in cloak_bones}
    mobile_total = 0
    mobile_covered = 0

    for k, (x, y, _z) in enumerate(cloak_verts):
        i0, i1, i2 = map_src_idx[k * 3 : k * 3 + 3]
        b0, b1, b2, _dist = map_bary_dist[k * 4 : k * 4 + 4]
        v_alpha = max(0.0, min(1.0, b0 * sim_alpha[i0] + b1 * sim_alpha[i1] + b2 * sim_alpha[i2]))

        combined: dict[int, float] = {}
        body_scale = 1.0 - v_alpha
        if body_scale > 1e-6:
            for slot in range(4):
                bi = body_bones[k * 4 + slot]
                bw = body_weights[k * 4 + slot] * body_scale
                if bw > 0.0:
                    combined[bi] = combined.get(bi, 0.0) + bw

        if v_alpha > 1e-6:
            t_branch = smoothstep(1.08, 0.88, y)
            stem_share = 1.0 - t_branch
            if stem_share > 1e-6:
                for bname, sw in _piecewise_station_weights(y, stem_stations).items():
                    gidx = bone_name_to_idx[bname]
                    combined[gidx] = combined.get(gidx, 0.0) + v_alpha * stem_share * sw
            if t_branch > 1e-6:
                if y <= 0.42:
                    left_share = 1.0 if x >= 0.0 else 0.0
                else:
                    blend_half_w = 0.14 * max(0.0, min(1.0, (y - 0.42) / 0.58))
                    left_share = smoothstep(-blend_half_w, blend_half_w, x)
                right_share = 1.0 - left_share
                if left_share > 1e-6:
                    for bname, lw in _piecewise_station_weights(y, left_stations).items():
                        gidx = bone_name_to_idx[bname]
                        combined[gidx] = combined.get(gidx, 0.0) + v_alpha * t_branch * left_share * lw
                if right_share > 1e-6:
                    for bname, rw in _piecewise_station_weights(y, right_stations).items():
                        gidx = bone_name_to_idx[bname]
                        combined[gidx] = combined.get(gidx, 0.0) + v_alpha * t_branch * right_share * rw

        pairs = sorted(((w, bi) for bi, w in combined.items() if w > 0.0), reverse=True)[:4]
        if not pairs:
            pairs = [(1.0, bone_name_to_idx["spine_03"])]
        total = sum(w for w, _ in pairs)
        pairs = [(w / total, bi) for w, bi in pairs]
        while len(pairs) < 4:
            pairs.append((0.0, pairs[0][1]))

        has_cloak = False
        for w, bi in pairs:
            out_bones.append(bi)
            out_weights.append(w)
            if bi in all_cloak_ids and w > 0.0:
                has_cloak = True
            if bi in all_cloak_ids and w > 0.05:
                coverage[str(cloak_bones[bi - int(cloak_bones[0]["boneIndex"])]["name"])] += 1  # type: ignore[arg-type]
            if y < 0.40 and w > 1e-5:
                if x >= 0.01 and bi in right_ids:
                    raise ValueError(f"Cross-slit leak: left vertex k={k} ({x:.3f}, {y:.3f}) -> right bone {bi} w={w:.4f}")
                if x <= -0.01 and bi in left_ids:
                    raise ValueError(f"Cross-slit leak: right vertex k={k} ({x:.3f}, {y:.3f}) -> left bone {bi} w={w:.4f}")
        if v_alpha > 0.05:
            mobile_total += 1
            if has_cloak:
                mobile_covered += 1

    if mobile_covered != mobile_total:
        raise ValueError(f"Mobile cloak vertex coverage incomplete: {mobile_covered}/{mobile_total}")
    for bname, cnt in coverage.items():
        if cnt < 25:
            raise ValueError(f"Cloak bone {bname} under-covered: {cnt} verts (< 25)")
    return out_bones, out_weights, coverage


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--uasset", type=Path, default=DEFAULT_UASSET)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    args = parser.parse_args()

    data = args.uasset.read_bytes()
    names, exports = parse_package(data)
    if "Sparrow_Rogue" not in exports or "Sparrow_Rogue_APEX" not in exports:
        raise ValueError(f"Expected Sparrow_Rogue & Sparrow_Rogue_APEX exports, found {list(exports)}")

    _mat_names, bones, world_q, world_t, sections, cloak_map_info = parse_skeletal_mesh(
        data, names, exports["Sparrow_Rogue"][0]
    )
    if cloak_map_info is None:
        raise ValueError(f"Missing ClothMappingData for {CLOAK_SECTION_NAME}")
    bone_name_to_idx = {str(b["name"]): i for i, b in enumerate(bones)}

    r0 = Reader(data, exports["Sparrow_Rogue_APEX"][0])
    apex = read_tagged_props(
        r0,
        names,
        depth=0,
        max_depth=5,
        parse_struct_arrays={"ClothCollisionPrim_Sphere", "ClothCollisionPrim_SphereConnection"},
    )
    used_bone_names: list[str] = apex["UsedBoneNames"]  # type: ignore[assignment]
    lod0: dict[str, object] = apex["LodData"][0]  # type: ignore[index]
    pm: dict[str, object] = lod0["PhysicalMeshData"]  # type: ignore[assignment]
    col: dict[str, object] = lod0["CollisionData"]  # type: ignore[assignment]

    sim_ue_verts: list[tuple[float, float, float]] = pm["Vertices"]  # type: ignore[assignment]
    sim_ue_inds: list[int] = pm["Indices"]  # type: ignore[assignment]
    max_distances: list[float] = pm["MaxDistances"]  # type: ignore[assignment]
    bd_cnt, _bd_sz, bd_start = pm["BoneData"]  # type: ignore[misc]
    if bd_cnt != len(sim_ue_verts):
        raise ValueError(f"BoneData count {bd_cnt} != SimMesh verts {len(sim_ue_verts)}")

    sim_verts = [ue_cm_to_godot_m(v) for v in sim_ue_verts]
    sim_indices: list[int] = []
    for k in range(0, len(sim_ue_inds), 3):
        sim_indices.extend((sim_ue_inds[k], sim_ue_inds[k + 2], sim_ue_inds[k + 1]))

    fixed_count, moving_count = validate_simmesh_topology(sim_verts, sim_indices, max_distances)
    sim_bones, sim_weights = parse_cloth_bone_data(
        data, names, bd_cnt, bd_start, used_bone_names, bone_name_to_idx
    )
    sim_raw_max_dist_cm = [round(float(d), 5) for d in max_distances]
    movable_ys = [sim_verts[i][1] for i, d in enumerate(max_distances) if d > 0.0]
    y_top = max(movable_ys) if movable_ys else 1.50
    y_bot = min(v[1] for v in sim_verts)
    y_span = max(1e-4, y_top - y_bot)
    sim_depth_t = [
        0.0 if d <= 0.0 else round(max(0.0, min(1.0, (y_top - sim_verts[i][1]) / y_span)), 6)
        for i, d in enumerate(max_distances)
    ]
    sim_alpha = [
        0.0 if d <= 0.0 else min(1.0, 0.35 + 0.65 * (d / 60.0))
        for d in max_distances
    ]
    sim_travel_cm = [
        0.0 if d <= 0.0 else min(d, 80.0)
        for d in max_distances
    ]

    # Calibrate exact FMeshToMeshVertData binding against M08_Cloak render vertices in Godot space.
    cloak_sec = next(s for s in sections if s["name"] == CLOAK_SECTION_NAME)
    cloak_verts: list[tuple[float, float, float]] = cloak_sec["verts"]  # type: ignore[assignment]
    cstart, ccount = cloak_map_info
    map_src_idx: list[int] = []
    map_bary_dist: list[float] = []
    max_err = 0.0
    for k in range(ccount):
        off = cstart + k * CLOTH_MAP_STRIDE
        b0, b1, b2, b3 = struct.unpack_from("<4f", data, off)
        i0, i1, i2, _i3 = struct.unpack_from("<4H", data, off + 48)
        if max(i0, i1, i2) >= len(sim_verts):
            raise ValueError(f"Cloak mapping vertex {k} references out-of-range SimMesh index {(i0, i1, i2)}")
        ax, ay, az = sim_verts[i0]
        bx, by, bz = sim_verts[i1]
        cx, cy, cz = sim_verts[i2]
        abx, aby, abz = bx - ax, by - ay, bz - az
        acx, acy, acz = cx - ax, cy - ay, cz - az
        fx = aby * acz - abz * acy
        fy = abz * acx - abx * acz
        fz = abx * acy - aby * acx
        fl = math.sqrt(fx * fx + fy * fy + fz * fz)
        if fl < 1e-12:
            raise ValueError(f"Degenerate SimMesh triangle {(i0, i1, i2)} for render vertex {k}")
        fx /= fl; fy /= fl; fz /= fl
        base_x = ax * b0 + bx * b1 + cx * b2
        base_y = ay * b0 + by * b1 + cy * b2
        base_z = az * b0 + bz * b1 + cz * b2
        dist_m = b3 * 0.01
        rp = cloak_verts[k]
        p_pos = (base_x + fx * dist_m, base_y + fy * dist_m, base_z + fz * dist_m)
        p_neg = (base_x - fx * dist_m, base_y - fy * dist_m, base_z - fz * dist_m)
        err_pos = math.dist(rp, p_pos)
        err_neg = math.dist(rp, p_neg)
        if err_pos <= err_neg:
            sign = 1.0
            err = err_pos
        else:
            sign = -1.0
            err = err_neg
        if err > max_err:
            max_err = err
        map_src_idx.extend((i0, i1, i2))
        map_bary_dist.extend((b0, b1, b2, sign * dist_m))
    if max_err >= 0.0005:
        raise ValueError(f"FMeshToMeshVertData reconstruction max_err={max_err:.6f} m >= 0.0005 m")

    # Build 11 surface-fitted Y-fork cloak bones (indices 165..175) & split-aware skinning
    cloak_bones = build_yfork_cloak_bones(bones, bone_name_to_idx, sim_verts, sim_indices, sim_alpha)
    cloak_bone_skin_b, cloak_bone_skin_w, cloak_cov = build_cloak_bone_skin(
        cloak_sec, cloak_bones, bone_name_to_idx, map_src_idx, map_bary_dist, sim_alpha
    )

    # Collision spheres & tapered-capsule connections
    raw_spheres: list[dict[str, object]] = col["Spheres"]  # type: ignore[assignment]
    raw_conns: list[dict[str, object]] = col["SphereConnections"]  # type: ignore[assignment]
    spheres: list[dict[str, object]] = []
    for sp in raw_spheres:
        ub_idx = int(sp["BoneIndex"])  # type: ignore[arg-type]
        bn = used_bone_names[ub_idx]
        gb_idx = bone_name_to_idx[bn]
        lp: tuple[float, float, float] = sp["LocalPosition"]  # type: ignore[assignment]
        rot_lp = qrot(world_q[gb_idx], lp)
        wp_ue = (world_t[gb_idx][0] + rot_lp[0], world_t[gb_idx][1] + rot_lp[1], world_t[gb_idx][2] + rot_lp[2])
        gx, gy, gz = ue_cm_to_godot_m(wp_ue)
        spheres.append(
            {
                "bone": gb_idx,
                "boneName": bn,
                "center": [round(gx, 7), round(gy, 7), round(gz, 7)],
                "radius": round(float(sp["Radius"]) * 0.01, 7),  # type: ignore[arg-type]
            }
        )
    connections: list[list[int]] = []
    connected_ids: set[int] = set()
    for conn in raw_conns:
        idx_map = {int(ai): int(v) for ai, v in conn["SphereIndices"]}  # type: ignore[union-attr]
        a, b = idx_map[0], idx_map[1]
        connections.append([a, b])
        connected_ids.add(a)
        connected_ids.add(b)
    standalone_spheres = [i for i in range(len(spheres)) if i not in connected_ids]

    # Secondary strap bone chains
    pelvis_idx = bone_name_to_idx["pelvis"]
    strap_chains: list[dict[str, object]] = []
    for chain_name, bone_list in STRAP_CHAIN_NAMES:
        indices_list = [bone_name_to_idx[bn] for bn in bone_list]
        positions = [bones[idx]["rest"] for idx in indices_list]
        strap_chains.append(
            {
                "name": chain_name,
                "parentBone": pelvis_idx,
                "boneNames": bone_list,
                "boneIndices": indices_list,
                "positions": positions,
            }
        )

    # Pack binary buffers (all 4-byte aligned f32 / i32)
    blob = bytearray()
    sec_meta: list[dict[str, object]] = []
    for s in sections:
        verts: list[tuple[float, float, float]] = s["verts"]  # type: ignore[assignment]
        normals: list[tuple[float, float, float]] = s["normals"]  # type: ignore[assignment]
        uvs: list[tuple[float, float]] = s["uvs"]  # type: ignore[assignment]
        tangents: list[tuple[float, float, float, float]] = s["tangents"]  # type: ignore[assignment]
        v_bones: list[int] = s["bones"]  # type: ignore[assignment]
        v_weights: list[float] = s["weights"]  # type: ignore[assignment]
        l_inds: list[int] = s["indices"]  # type: ignore[assignment]
        v_off, v_len = pack_f32(blob, [c for v in verts for c in v])
        n_off, n_len = pack_f32(blob, [c for n in normals for c in n])
        uv_off, uv_len = pack_f32(blob, [c for uv in uvs for c in uv])
        tan_off, tan_len = pack_f32(blob, [c for t in tangents for c in t])
        b_off, b_len = pack_i32(blob, v_bones)
        w_off, w_len = pack_f32(blob, v_weights)
        i_off, i_len = pack_i32(blob, l_inds)
        sname = str(s["name"])
        sec_meta.append(
            {
                "index": s["index"],
                "name": sname,
                "vertexCount": len(verts),
                "indexCount": len(l_inds),
                "isCloak": sname == CLOAK_SECTION_NAME,
                "visibleByDefault": sname not in HIDDEN_BY_DEFAULT,
                "buffers": {
                    "vertices": [v_off, v_len],
                    "normals": [n_off, n_len],
                    "uvs": [uv_off, uv_len],
                    "tangents": [tan_off, tan_len],
                    "bones": [b_off, b_len],
                    "weights": [w_off, w_len],
                    "indices": [i_off, i_len],
                },
            }
        )

    sv_off, sv_len = pack_f32(blob, [c for v in sim_verts for c in v])
    si_off, si_len = pack_i32(blob, sim_indices)
    sb_off, sb_len = pack_i32(blob, sim_bones)
    sw_off, sw_len = pack_f32(blob, sim_weights)
    sa_off, sa_len = pack_f32(blob, sim_alpha)
    st_off, st_len = pack_f32(blob, sim_travel_cm)
    sd_off, sd_len = pack_f32(blob, sim_depth_t)
    sr_off, sr_len = pack_f32(blob, sim_raw_max_dist_cm)
    cm_idx_off, cm_idx_len = pack_i32(blob, map_src_idx)
    cm_bd_off, cm_bd_len = pack_f32(blob, map_bary_dist)
    cbs_b_off, cbs_b_len = pack_i32(blob, cloak_bone_skin_b)
    cbs_w_off, cbs_w_len = pack_f32(blob, cloak_bone_skin_w)

    default_settings = {
        "gravity": {"x": 0.0, "y": 0.0, "z": -850.0},
        "standardStiffness": 0.98,
        "stretchStiffness": 0.80,
        "bendStiffness": 0.22,
        "enableStretch": True,
        "enableBend": True,
        "damping": 0.055,
        "stiffness": 0.008,
        "worldDampingLocation": 0.30,
        "worldDampingRotation": 0.28,
        "allowedStretch": 0.08,
        "particleRadius": 1.4,
        "particleFriction": 0.30,
        "fixedVertexAlpha": 10,
        "subSteps": 3,
        "targetFramerate": 60,
        "useFixedTimeStep": True,
        "resetAfterTeleport": True,
        "teleportVelocity": 1500.0,
    }

    manifest = {
        "version": 1,
        "name": "Sparrow_Rogue",
        "source": str(args.uasset),
        "binFile": "sparrow_rogue.bin",
        "bones": bones,
        "sections": sec_meta,
        "simMesh": {
            "vertexCount": len(sim_verts),
            "triangleCount": len(sim_indices) // 3,
            "indexCount": len(sim_indices),
            "fixedCount": fixed_count,
            "movingCount": moving_count,
            "buffers": {
                "vertices": [sv_off, sv_len],
                "indices": [si_off, si_len],
                "bones": [sb_off, sb_len],
                "weights": [sw_off, sw_len],
                "alpha": [sa_off, sa_len],
                "travelCm": [st_off, st_len],
                "depthT": [sd_off, sd_len],
                "rawMaxDistCm": [sr_off, sr_len],
            },
            "settings": default_settings,
        },
        "cloakMapping": {
            "sectionName": CLOAK_SECTION_NAME,
            "vertexCount": ccount,
            "maxRestErrorM": round(max_err, 8),
            "buffers": {
                "srcIdx": [cm_idx_off, cm_idx_len],
                "baryDist": [cm_bd_off, cm_bd_len],
            },
        },
        "cloakBones": cloak_bones,
        "cloakBoneSkin": {
            "vertexCount": ccount,
            "coverage": cloak_cov,
            "buffers": {
                "bones": [cbs_b_off, cbs_b_len],
                "weights": [cbs_w_off, cbs_w_len],
            },
        },
        "colliders": {
            "spheres": spheres,
            "connections": connections,
            "standaloneSpheres": standalone_spheres,
        },
        "strapChains": strap_chains,
        "odaRetarget": {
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
        },
    }

    args.out.mkdir(parents=True, exist_ok=True)
    bin_path = args.out / "sparrow_rogue.bin"
    json_path = args.out / "sparrow_rogue.json"
    bin_path.write_bytes(blob)
    json_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")

    print(
        f"Exported Sparrow_Rogue: bones={len(bones)} cloakBones={len(cloak_bones)} sections={len(sec_meta)} "
        f"simMesh={len(sim_verts)}v/{len(sim_indices)//3}t (fixed={fixed_count}, moving={moving_count}) "
        f"cloakMap={ccount}v maxErr={max_err:.6f}m "
        f"colliders={len(spheres)}s/{len(connections)}c/standalone={standalone_spheres} "
        f"straps={len(strap_chains)}"
    )
    print("CloakBone coverage (>0.05 weight):", cloak_cov)
    print("CloakBone fit errors (mm):", {b["name"]: round(float(b["fitErrM"]) * 1000.0, 3) for b in cloak_bones})
    print(f"Wrote {bin_path} ({len(blob):,} bytes)")
    print(f"Wrote {json_path} ({json_path.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
