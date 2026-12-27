"""Bake the local EVE suit front and two 19-point surface rigs. Requires NumPy and SciPy."""
import ast
import json
from pathlib import Path
import re
import struct

import numpy as np
from scipy.optimize import linear_sum_assignment
from scipy.spatial import Delaunay, cKDTree

LOCAL = Path(__file__).resolve().parents[1] / "local"


def extract_suit():
    raw = (LOCAL / "nm/eve.glb").read_bytes()
    end = 20 + struct.unpack_from("<I", raw, 12)[0]
    gltf = json.loads(raw[20:end])

    def read(index):
        acc = gltf["accessors"][index]
        view = gltf["bufferViews"][acc["bufferView"]]
        width = {"SCALAR": 1, "VEC3": 3, "VEC4": 4, "MAT4": 16}[acc["type"]]
        dtype = np.dtype({5126: "<f4", 5123: "<u2", 5121: "u1", 5125: "<u4"}[acc["componentType"]])
        offset = end + 8 + view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        stride = view.get("byteStride", width * dtype.itemsize)
        return np.ndarray((acc["count"], width), dtype, raw, offset, (stride, dtype.itemsize))

    node = next(n for n in gltf["nodes"] if n.get("name") == "CH_P_EVE_09")
    skin = gltf["skins"][node["skin"]]
    joints = [gltf["nodes"][i]["name"] for i in skin["joints"]]
    ids = [joints.index(f"Ab-{side}-Breast") for side in "LR"]
    inverse = read(skin["inverseBindMatrices"])[ids].reshape(-1, 4, 4).transpose(0, 2, 1)
    bind = np.linalg.inv(inverse.astype(float))
    mesh = gltf["meshes"][node["mesh"]]
    suit = next(p for p in mesh["primitives"]
                if gltf["materials"][p["material"]]["name"] == "MI_CH_P_EVE_09_Suit")
    attrs = suit["attributes"]
    vertices = read(attrs["POSITION"]).astype(float)
    faces = read(suit["indices"]).reshape(-1, 3)
    influence = (read(attrs["WEIGHTS_0"]) * np.isin(read(attrs["JOINTS_0"]), ids)).sum(axis=1)
    # Include the last row of triangles touching the painted region.
    x, y, z = vertices[faces].mean(axis=1).T
    keep = (influence[faces].max(axis=1) > 0) & (abs(x) < .117) & (abs(y - 1.32) < .093) & (z > .025)
    used, remap = np.unique(faces[keep].ravel(), return_inverse=True)
    return vertices[used], remap.reshape(-1, 3), bind, influence[used]


def hit(triangles, origin, direction):
    """Return the outermost forward intersection with the actual suit triangles."""
    a, b, c = triangles.transpose(1, 0, 2)
    ab, ac = b - a, c - a
    h = np.cross(direction, ac)
    det = (ab * h).sum(axis=1)
    det[abs(det) < 1e-12] = np.nan
    delta = origin - a
    q = np.cross(delta, ab)
    u = (delta * h).sum(axis=1) / det
    v = (q @ direction) / det
    t = (q * ac).sum(axis=1) / det
    valid = (u >= 0) & (v >= 0) & (u + v <= 1) & (t > 0)
    if not valid.any():
        raise ValueError(f"No suit surface at {origin} along {direction}")
    return origin + direction * t[valid].max()


def rim_points():
    """Mirror chest_dynamics.gd surface_point('eve', row, col) in row-major order."""
    source = (LOCAL.parent / "scripts/ezcloth_profiles/chest.gd").read_text(encoding="utf8")

    def constant(name):
        value = re.search(rf"^const {name} := (.*?)(?=^[a-zA-Z#]|\Z)", source, re.M | re.S)
        return ast.literal_eval(value.group(1))

    rows = constant("SURFACE_ROWS")["eve"]
    points = []
    for row, data in enumerate(rows):
        for col in range(7):
            if row in (0, 7) or col == 6:
                points.append([data[1 + 2 * col], data[0], data[2 + 2 * col]])
    return np.asarray(points) * .001


def match_quads(tips, triangles, side_ids):
    """Choose a distinct convex two-triangle neighborhood for each moving bone."""
    opposite = {}
    candidates = []
    for face in triangles:
        for a, b, c in (face, np.roll(face, 1), np.roll(face, 2)):
            if (b, a) not in opposite:
                opposite[a, b] = c
                continue
            # Both faces wind CCW. Walk their perimeter, omitting the shared edge.
            quad = [a, opposite[b, a], b, c]
            xy = tips[quad, :2]
            edges = np.roll(xy, -1, axis=0) - xy
            x, y = edges.T
            if np.all(x * np.roll(y, -1) - y * np.roll(x, -1) > 1e-10):
                candidates.append(quad)

    candidates = np.asarray(candidates)
    corners = tips[candidates]
    centers = corners.mean(axis=1)
    distances = np.linalg.norm(tips[:38, None] - centers, axis=2)
    # Penalize non-parallelograms mildly, in metres, after measuring the 3D fit.
    imbalance = np.linalg.norm(corners[:, 0] + corners[:, 2] - corners[:, 1] - corners[:, 3], axis=1)
    cost = distances + .05 * imbalance
    cost[tips[:38, 0, None] * centers[:, 0] < 0] = np.inf
    rows, selected = linear_sum_assignment(cost)
    quads = candidates[selected]
    assert np.array_equal(rows, np.arange(38))
    assert len(np.unique(np.sort(quads, axis=1), axis=0)) == 38
    assert np.all(side_ids[:38, None] == side_ids[quads])
    error = distances[rows, selected] * 1000
    print(f"{len(candidates)} convex quads, center distance mean {error.mean():.2f} mm, "
          f"max {error.max():.2f} mm, {np.any(quads >= 38, axis=1).sum()} touching pins")
    return quads


def bind_surface(vertices, tips, triangles):
    """Bind each vertex to the closest point on its half of the 3D rest mesh."""
    ids = np.empty((len(vertices), 3), dtype=triangles.dtype)
    weights = np.empty((len(vertices), 3))
    best = np.full(len(vertices), np.inf)
    basis = np.eye(3)
    for face in triangles:
        corners = tips[face]
        same_side = (vertices[:, 0] >= 0) == (corners[0, 0] >= 0)
        # Orthogonal projection onto the face plane, plus closest points on
        # all three closed edges for projections outside the triangle.
        uv = (vertices - corners[0]) @ np.linalg.pinv(corners[1:] - corners[0])
        candidates = [np.column_stack((1 - uv.sum(axis=1), uv))]
        for i, j in ((0, 1), (1, 2), (2, 0)):
            edge = corners[j] - corners[i]
            t = np.clip((vertices - corners[i]) @ edge / (edge @ edge), 0, 1)
            candidates.append(basis[i] + t[:, None] * (basis[j] - basis[i]))
        for bary in candidates:
            distance_sq = ((bary @ corners - vertices) ** 2).sum(axis=1)
            closer = same_side & (bary >= 0).all(axis=1) & (distance_sq < best)
            ids[closer] = face
            weights[closer] = bary[closer]
            best[closer] = distance_sq[closer]
    assert np.isfinite(best).all() and np.isfinite(weights).all()
    assert (weights >= 0).all() and np.allclose(weights.sum(axis=1), 1)
    return ids, weights


def build():
    vertices, indices, bind, mobility = extract_suit()
    surface = vertices[indices]
    tips, roots, names, disks = [], [], [], []
    for side, matrix in zip("LR", bind):
        root = matrix[:3, 3]
        axis = matrix[:3, 1] * np.sign(matrix[2, 1])
        center = hit(surface, root, axis)
        first = len(tips)
        for level, count in enumerate((1, 6, 12)):
            for i in range(count):
                angle = 2 * np.pi * i / count
                # The suit falls away sharply above and lateral to the joint axis.
                # Bias successive rings toward the midline and lower front.
                shift = .055 * np.sign(root[0]) - center[0]
                span = [.044 * np.cos(angle) + shift, .051 * np.sin(angle) - .0075]
                xy = center[:2] + (0., .44, 1.)[level] * np.array(span)
                tip = hit(surface, np.r_[xy, 0.], np.array([0., 0., 1.]))
                tips.append(tip)
                roots.append(root)
                names.append(f"Ab-{side}-Breast-D{level}-{i:02d}")
        disks.extend(Delaunay(np.asarray(tips[first:])[:, :2]).simplices + first)

    tips = np.asarray(tips)
    disks = np.asarray(disks)
    a, b, c = tips[disks].transpose(1, 0, 2)
    assert len(tips) == 38 and len(disks) == 48
    assert np.all(np.cross(b - a, c - a)[:, 2] > 0)
    assert np.all(np.ptp(disks // 19, axis=1) == 0)

    radii = np.linalg.norm(tips.reshape(2, 19, 3) - tips[::19, None], axis=2)
    assert radii[:, 1:7].max() < radii[:, 7:].min()
    edges = tips[disks] - np.roll(tips[disks], 1, axis=1)
    unit = edges / np.linalg.norm(edges, axis=2, keepdims=True)
    cosine = (-unit * np.roll(unit, 1, axis=1)).sum(axis=2)
    min_angle = np.degrees(np.arccos(cosine.max()))
    assert min_angle > 23
    print(f"D1 max {radii[:, 1:7].max()*1000:.2f} mm, D2 min {radii[:, 7:].min()*1000:.2f} mm, "
          f"minimum angle {min_angle:.2f} degrees")

    distance, bones = cKDTree(tips).query(vertices, k=4)
    weights = 1 / (distance ** 2 + .004 ** 2)
    weights /= weights.sum(axis=1, keepdims=True)
    assert np.allclose(weights.sum(axis=1), 1) and len(np.unique(bones)) == 38
    rim = rim_points()
    patches = []
    for side, matrix in enumerate(bind):
        pins = rim * [1 - 2 * side, 1, 1] + [0, matrix[1, 3], 0]
        ids = np.r_[np.arange(19) + side * 19, np.arange(20) + len(tips)]
        tips = np.vstack((tips, pins))
        patch = tips[ids, :2]
        arm_x = np.interp(patch[:19, 1], pins[6:14, 1][::-1], abs(pins[6:14, 0][::-1]))
        print("Rim clearance (mm)", np.min(arm_x - abs(patch[:19, 0])) * 1000)
        assert np.all(abs(patch[:19, 0]) < arm_x)
        assert patch[:19, 1].max() < pins[0, 1] and patch[:19, 1].min() > pins[-1, 1]
        # Delaunay fills the convex hull across the shallow concave boundaries.
        # Drop only the thin boundary ears along the arm and sternum.
        mesh = Delaunay(patch)
        edges = patch[mesh.simplices] - np.roll(patch[mesh.simplices], 1, axis=1)
        unit = edges / np.linalg.norm(edges, axis=2, keepdims=True)
        cosine = (-unit * np.roll(unit, 1, axis=1)).sum(axis=2)
        ears = (mesh.neighbors < 0).any(axis=1) & (cosine.max(axis=1) > np.cos(np.deg2rad(10)))
        patches.extend(ids[mesh.simplices[~ears]])
    disks = np.asarray(patches)
    a, b, c = tips[disks].transpose(1, 0, 2)
    assert len(tips) == len(np.unique(disks)) == 78
    assert np.all(np.cross(b - a, c - a)[:, 2] > 0)
    # The two rims meet at X=0. Check ownership by particle ID, including centre pins.
    side_ids = np.r_[np.repeat([0, 1], 19), np.repeat([0, 1], 20)]
    assert np.all(np.ptp(side_ids[disks], axis=1) == 0)
    assert np.all(tips[:, 0] * (1 - 2 * side_ids) >= 0)
    surface_ids, surface_weights = bind_surface(vertices, tips, disks)
    offset = (vertices.min(axis=0) + vertices.max(axis=0)) / 2
    arrays = dict(vertices=vertices - offset, indices=indices, bones=bones, weights=weights,
                  surface_ids=surface_ids, surface_weights=surface_weights,
                  tips=tips - offset, roots=np.asarray(roots) - offset, triangles=disks, mobility=mobility,
                  quads=match_quads(tips, disks, side_ids))
    data = {key: values.ravel().tolist() for key, values in arrays.items()}
    data["names"] = names
    (LOCAL / "chest38.json").write_text(json.dumps(data, allow_nan=False, separators=(",", ":")), encoding="utf8")
    print(f"{len(vertices)} vertices, {len(indices)} faces, {len(names)} bones, {len(tips)} particles, {len(disks)} rig triangles")
    print("Size (m)", np.ptp(vertices, axis=0), "center", offset)
    print("Centered roots", arrays["roots"][::19], "central tips", arrays["tips"][:38:19])


if __name__ == "__main__":
    build()
