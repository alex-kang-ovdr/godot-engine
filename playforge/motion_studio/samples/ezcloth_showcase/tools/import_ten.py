"""Build local TEN solver inputs from the studio's Phase M mesh and UE graphs.

Only rest geometry, skinning transforms and motion masks are read from the
viewer. No cloth result or benchmark playback is used. For TEN_02 twin tails,
the original .model and .hkt drive the archived Studio KP generator. Positions
have the viewer's 0.1 mm precision. The independent surface fallback estimates
KP influence from the moving-vertex mask and vertex alpha from vertical depth.
Run: py -3 import_ten.py <FemaleCharacterStudio directory> <03-...zip>
"""
import argparse
from collections import Counter, defaultdict
from hashlib import sha256
from itertools import combinations
import json
from pathlib import Path
import re
import sys
from types import ModuleType
from unittest.mock import patch
from zipfile import ZipFile


def flatten(rows):
    return [x for row in rows for x in row]


def matrix(transform):
    a, b, c, x, y, z, w = transform
    return [(1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w), a),
            (2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w), b),
            (2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y), c)]


def shared_pivot(rows):
    # Least-squares solution for the common point of two skinning transforms.
    normal = [[sum(r[i]*r[j] for r in rows) for j in range(4)] for i in range(3)]
    for i in range(3):
        div = normal[i][i]
        if div < 1e-10:
            raise ValueError("Underconstrained joint pivot")
        normal[i] = [n/div for n in normal[i]]
        for j in range(3):
            if j != i:
                normal[j] = [a - normal[j][i]*b for a, b in zip(normal[j], normal[i])]
    pivot = [-row[3] for row in normal]
    error = max(abs(sum(x*y for x, y in zip(row, (*pivot, 1)))) for row in rows)
    if error > 1e-5:
        raise ValueError(f"Inconsistent skinning transforms ({error} m)")
    return pivot


def bind_positions(oda, poses):
    # TEN body proportions differ from SK_PC_ODA's default reference pose.
    # A child's rest pivot transforms to the same point under both bones.
    frames = [[matrix(t) for t in pose] for pose in poses]
    starts = {0: "oda_female_run", 240: "oda_kick", 480: "oda_female_jump"}
    if (oda["skeleton"] != "SK_PC_ODA" or len(oda["bones"]) != 17
            or oda["bones"][1]["name"] != "LowerTorso"):
        raise ValueError("Expected 17-bone SK_PC_ODA skeleton")
    rest = [(0, 0, 0)]
    for i, bone in enumerate(oda["bones"][1:], 1):
        rows = []
        for k in starts if i == 1 else range(len(frames)):
            frame = frames[k]
            for j, (a, b) in enumerate(zip(frame[i], frame[bone["parent"]])):
                row = [u-v for u, v in zip(a, b)]
                if i == 1:
                    # LowerTorso alone translates by its rest height times lt.
                    row[1] -= oda["clips"][starts[k]]["frames"][0]["lt"][j]
                rows.append(row)
        rest.append(shared_pivot(rows))
    return [round(n, 7) for n in flatten(rest)]


def topology(part, points):
    # Weld UV splits. Discard collapsed faces, duplicate faces (including
    # reversed copies), and faces that would introduce a third edge neighbour.
    welded = {}
    ids = [welded.setdefault(p, i) for i, p in enumerate(points)]
    faces, edges, links = set(), Counter(), defaultdict(set)
    triangles = []
    ix = part["ix"]
    if len(ix) % 3 or any(not 0 <= i < len(ids) for i in ix + part["ids"]):
        raise ValueError("Invalid mesh index")
    for i in range(0, len(ix), 3):
        tri = [ids[v] for v in ix[i:i+3]]
        key = tuple(sorted(tri))
        sides = list(combinations(key, 2))
        if len(set(tri)) < 3 or key in faces or any(edges[e] >= 2 for e in sides):
            continue
        # Positions in the record have four decimal places. Test area on
        # integer units of 0.1 mm to reject collinear faces without rounding.
        a, b, c = [[round(n * 10000) for n in points[v]] for v in tri]
        u, v = [x-y for x, y in zip(a, b)], [x-y for x, y in zip(c, b)]
        if all(u[j]*v[k] == u[k]*v[j] for j, k in combinations(range(3), 2)):
            continue
        edges.update(sides)
        faces.add(key)
        triangles.extend(tri)
        for left, right in sides:
            links[left].add(right)
            links[right].add(left)
    if not triangles:
        raise ValueError("No valid triangles")
    used = sorted(links)
    compact = {old: new for new, old in enumerate(used)}
    return used, [compact[i] for i in triangles], links, {ids[v] for v in part["ids"]}


def mobility(links, points, moving, settings):
    top = min(settings["skinMaxZ"], 100 * max(p[1] for p in points) - settings["topPinBand"])
    low = settings["skinMinZ"]
    depth = {v: top - points[v][1] * 100 for v in moving if low <= points[v][1] * 100 < top}
    # Some detached long-hair strips have no fixed vertices in the mask.
    # Pin their highest band so every simulated component has an anchor.
    unseen = set(links)
    while unseen:
        start = unseen.pop()
        group, stack = {start}, [start]
        while stack:
            adjacent = links[stack.pop()] & unseen
            unseen.difference_update(adjacent)
            group.update(adjacent)
            stack.extend(adjacent)
        if group.issubset(depth):
            band = min(depth[i] for i in group) + settings["topPinBand"]
            for i in group:
                if depth[i] <= band:
                    del depth[i]
    return depth, top - low


def alpha(depth, span, settings):
    if depth <= 0:
        return 0.0
    if "vertexAlphaA" not in settings:
        return 1.0
    a, b = settings["vertexAlphaA"], settings["vertexAlphaB"]
    t = depth / span
    if t < a["x"]:
        return a["y"] * t / a["x"]
    if t < b["x"]:
        return a["y"] + (b["y"] - a["y"]) * (t-a["x"]) / (b["x"]-a["x"])
    return 1.0


# SHA-256 values from 08-FemaleCharacterStudio-Worknotes in manifest.csv.
# Execute only these verified module bytes, without adding the archive to sys.path.
STUDIO_HASHES = {
    "havok_tagfile.py": "f1e640fc0f971f39b5d8f05424e6691ecd09a16b043e1f93fa4b93128ecec79c",
    "vision_model.py": "74b629876a9a9add9135140ac729ed13159b0cfc42ac5978642b0a239d3a8966",
    "cloth_kawaii.py": "ceb4128e4dd5f2f2adef698ea8979b23b8cfd375170ee5f6fdfea5f180dbaa05",
    "models/Female/F_Hair_027.model": "e9ee2510d315eeda00ffac7fa94925c3b7f206cdbfcd7cc70b05fae011d0639f",
    "cloth/F_Hair_027_Default.hkt": "1e799869e8031c2242d31eaf3e6e422fa771e563af1e40eb05906f0ad4f17ae0",
}


def studio_modules(studio):
    sources = {}
    for name, digest in STUDIO_HASHES.items():
        path = studio / name
        data = path.read_bytes()
        if sha256(data).hexdigest() != digest:
            raise ValueError(f"Studio archive mismatch: {path}")
        if path.suffix == ".py":
            sources[path] = data
    modules = {}
    with patch.dict(sys.modules):
        for path, data in sources.items():
            module = ModuleType(path.stem)
            module.__file__ = str(path.resolve())
            modules[path.stem] = sys.modules[path.stem] = module
            exec(compile(data, module.__file__, "exec"), module.__dict__)
    return modules["vision_model"], modules["cloth_kawaii"]


def kp_hair(studio, bones, part, points, used):
    vision, kawaii = studio_modules(studio)
    model = vision.load_vision_model(studio / "models/Female/F_Hair_027.model")
    if len(model.positions) != len(points) or list(model.indices) != part["ix"]:
        raise ValueError("TEN_02 hair topology differs from the source model")
    result = kawaii.generate_kawaii_chains_for_part(
        stem=part["name"], raw_positions=model.positions,
        deformed_positions=[(x*100, -z*100, y*100) for x, y, z in points],
        base_weights=[list(zip(part["j"][i:i+4], part["w"][i:i+4]))
                      for i in range(0, len(part["j"]), 4)],
        bone_name_to_global_idx={n: i for i, n in enumerate(bones)},
        model_bone_names=bones, next_bone_idx=len(bones), rig_mode="oda", part_slot="hair")
    if not result or result["hktMeta"]["file"] != "F_Hair_027_Default.hkt":
        raise ValueError("Expected artist-authored TEN_02 fixed and moving particles")
    positions = {}
    for bone in result["newBones"]:
        x, y, z = bone["worldPosCm"]
        positions[bone["index"]] = [round(n * .01, 7) for n in (x, z, -y)]
    chains = [dict(name=c["rootBone"], indices=c["boneIndices"],
                   positions=flatten(positions[i] for i in c["boneIndices"]))
              for c in result["chains"]]
    return dict(chains=chains, joints=flatten(result["vertexJoints"][i] for i in used),
                weights=flatten(result["vertexWeights"][i] for i in used))


def convert_part(part, settings, studio, bones):
    points = list(zip(*[iter(part["p"])] * 3, strict=True))
    used, indices, links, moving = topology(part, points)
    kind = "body"
    depth, span = {}, 1
    if settings:
        kind = "hair" if part["name"].startswith("F_Hair") else "skirt"
        depth, span = mobility(links, points, moving, settings)
    joints, weights = [], []
    for v in used:
        j = part["j"][4*v:4*v+4]
        w = part["w"][4*v:4*v+4]
        total = sum(w)
        if len(j) != 4 or len(w) != 4 or min(j) < 0 or max(j) >= 17 or min(w) < 0 or total <= 0:
            raise ValueError("Bad skinning data")
        joints.extend(j)
        weights.extend(round(x/total, 8) for x in w)
    out = dict(name=part["name"], kind=kind, indices=indices, joints=joints, weights=weights,
               vertices=flatten(points[i] for i in used),
               alpha=[round(alpha(depth.get(i, 0), span, settings), 6) for i in used],
               travelCm=[round(min(25, 0.75 * depth.get(i, 0)), 6) for i in used])
    if settings:
        out["settings"] = settings
        if part["name"] == "F_Hair_027" and studio is not None:
            kp = out["kp"] = kp_hair(studio, bones, part, points, used)
            roots = {settings["rootBone"], *settings["additionalRootBones"]}
            if {c["name"] for c in kp["chains"]} != roots:
                raise ValueError("TEN_02 chain roots do not match the graph")
            print("TEN_02 KP chains", len(kp["chains"]))
        moving_count = sum(a > settings["fixedVertexAlpha"]/255 for a in out["alpha"])
        if not 0 < moving_count < len(used):
            raise ValueError(f"Missing anchors or mobile vertices in {part['name']}")
        print(part["name"], len(used), "vertices,", len(indices)//3, "faces,", moving_count, "moving")
    return out


def convert(archive, name, model, oda, studio):
    paths = [p for p in archive.namelist()
             if f"/EzClothDemo/MotionGraphs/{name}_" in p and p.endswith("/graph.modifiers.json")]
    if len(paths) != 1:
        raise ValueError(f"Expected one modifier graph for {name}")
    graph = json.loads(archive.read(paths[0]))
    settings = {mod["name"].removeprefix("EzCloth "): dict(mod["cloth"], rootBone=mod["rootBone"])
                for mod in graph["modifiers"].values()
                if mod["type"] == "EzCloth.StaticMesh" and mod.get("version") == 1 and mod["enabled"]}
    if set(settings) != {p["name"] for p in model["parts"] if p["ids"]}:
        raise ValueError(f"Mesh/graph mismatch for {name}")
    poses = model["pose"]
    if len(poses) != 660 or any(len(p) != 17 for p in poses):
        raise ValueError("Expected 660 frames of 17 skinning transforms")
    parts = sorted(model["parts"], key=lambda p: not p["ids"])
    bones = [b["name"] for b in oda["bones"]]
    return dict(version=1, name=name, bones=bones,
                rest=bind_positions(oda, poses), poses=[flatten(p) for p in poses],
                parts=[convert_part(p, settings.get(p["name"]), studio, bones) for p in parts])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("studio", type=Path)
    parser.add_argument("graphs", type=Path)
    parser.add_argument("--surface-only", action="store_true",
                        help="Skip Studio module loading and convert only the surface fallback")
    parser.add_argument("--out", type=Path, default=Path(__file__).resolve().parents[3] / "local")
    args = parser.parse_args()
    html = (args.studio / "phaseM-motion-compare.html").read_text(encoding="utf-8")
    data = re.search(r'<script [^>]*id="records"[^>]*>(.*?)</script>', html, re.S)
    if not data:
        raise ValueError("Missing TEN records")
    models = json.loads(data[1])["chars"]
    oda = json.loads((args.studio / "oda_rig_motions.json").read_bytes())
    args.out.mkdir(parents=True, exist_ok=True)
    with ZipFile(args.graphs) as archive:
        for name, model in zip(("TEN_02", "TEN_03"), models, strict=True):
            obj = convert(archive, name, model, oda, None if args.surface_only else args.studio)
            path = args.out / f"{name.lower()}.json"
            path.write_text(json.dumps(obj, separators=(",", ":"), allow_nan=False), encoding="utf-8")
            print(path, path.stat().st_size, "bytes")


if __name__ == "__main__":
    main()
