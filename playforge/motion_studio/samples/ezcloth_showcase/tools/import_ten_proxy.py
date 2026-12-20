"""Bake TEN proxy sidecars from static SDK mesh exports. No motion samples are used.

Run after import_ten.py with NumPy on the Python path. The export directory
contains <section>_Default.hkt.proxy.json (poses, triangles, fixed, ranges,
and gather/deformer tables) and <section>.bind.npy (display XYZ in metres).
Optional matching .params.json exports enable the single-pass TEN solver.
The SDK, source data and generated sidecars stay outside the add-on.
"""
import argparse
import json
from pathlib import Path
import re
import sys

import numpy as np


def nearest(query, points):
    return np.sum((query[:, None] - points[None, :]) ** 2, axis=2)


def attachments(op, triangles, sim, display, source, moving):
    # Output indices refer to the original unwelded display buffer.
    if "map" in op:
        ids = np.asarray(op["map"])[source]
        if np.any(ids[moving] < 0):
            raise ValueError("Missing cloth gather entry")
        return np.maximum(ids, 0)[:, None], np.ones((len(source), 1))

    # Retain the authored triangle influences. Interpolate the displacement
    # within each triangle, clamping projections outside its edges.
    rows = {row[0]: row[1:] for row in op["blend"]}
    subset = op["subset"]
    links = []
    for vertex, active in zip(source, moving):
        accum = {}
        if active:
            for index, influence in rows[vertex]:
                tri = triangles[subset[index] if subset else index]
                a, b, c = sim[tri]
                uv = np.linalg.lstsq(np.array([b-a, c-a]).T, display[vertex]-a, rcond=None)[0]
                weights = np.maximum([1-uv.sum(), *uv], 0)
                for node, weight in zip(tri, weights/weights.sum()):
                    accum[node] = accum.get(node, 0) + weight*influence
        links.append([(int(k), v) for k, v in accum.items() if v > 0] or [(0, 1)])
    width = max(map(len, links))
    ids = np.zeros((len(links), width), dtype=int)
    weights = np.zeros_like(ids, dtype=float)
    for i, row in enumerate(links):
        ids[i, :len(row)], weights[i, :len(row)] = zip(*row)
    weights /= weights.sum(axis=1)[:, None]
    return ids, weights


def simulation_profile(path, cloth):
    """Accept only the TEN single-pass configuration implemented by EzClothTen."""
    data = json.loads(path.read_bytes())
    cfg, = data["configs"]
    sim, = data["cloths"]
    order = [sim[key+"Index"] for key in ("local", "standard", "bend", "stretch")] + [-1]
    if (cfg["steps"] != 1 or cfg["iterations"] != 1 or cfg["order"] != order or not cfg["useAll"]
            or sim["shapeType"] or sim["localStiffness"] != 1 or not sim["applyNormal"]
            or not sim["useRestPose"] or sim["pinch"] or sim["landscape"]):
        raise ValueError("Unsupported TEN simulation configuration")
    particles = cloth["particles"]
    inv_mass, radius, friction = next(p for p in particles if p[0])
    mask = (1 << len(sim["colliders"])) - 1
    for (inv, r, f), bits in zip(particles, sim["collisionMasks"], strict=True):
        if (inv and inv != inv_mass) or r != radius or f != friction or bits != (mask if inv else 0):
            raise ValueError("Incompatible TEN particle properties")
    limits = [0.] * len(particles)
    if [row[:3] for row in sim["local"]] != cloth["ranges"]:
        raise ValueError("Mismatched range tables")
    for i, _, travel, low, high in sim["local"]:
        if low != 0 or high < 0:
            raise ValueError("Unsupported normal range")
        limits[i] = 100 * min(high, travel)
    def pairs(key):
        return [v for a, b, rest, k in sim[key] for v in (a, b, rest*100, k)]
    return dict(links=pairs("standard"), tethers=pairs("stretch"), normalCm=limits,
                quads=[v for row in sim["bend"] for v in (*row[:9], row[9]/100)],
                particleMass=1/inv_mass, particleRadius=radius*100, particleFriction=friction,
                dampingPerSecond=sim["damping"], gravity=sim["gravity"],
                transferMotion=bool(sim["transferMotion"]), motion=sim["motion"])


def convert(part, raw, model, folder):
    name = part["name"]
    data = json.loads((folder / (name+"_Default.hkt.proxy.json")).read_text())
    cloth, = data["cloths"]
    sim = np.asarray(cloth["poses"][0])
    triangles = np.array(cloth["triangles"]).reshape(-1, 3)
    display = np.load(folder / (name+".bind.npy"), allow_pickle=False)
    vertices = np.asarray(part["vertices"]).reshape(-1, 3)
    index = {tuple(v): i for i, v in enumerate(np.asarray(raw["p"]).reshape(-1, 3))}
    # Undo the display weld using the source ordering. The Godot rest mesh
    # has already been fitted to ODA proportions by the original exporter.
    original = np.asarray(model.positions)[[index[tuple(v)] for v in vertices]] * .01
    distance = nearest(original, display)
    moving = np.asarray(part["travelCm"]) > 0
    if distance.min(axis=1)[moving].max() > .002**2:
        raise ValueError("Display mesh does not match HKT")
    ids, weights = attachments(data["ops"][-1], triangles, sim, display, distance.argmin(axis=1), moving)
    if ids.min() < 0 or ids.max() >= len(sim):
        raise ValueError("Invalid attachment")
    # Transfer bind-shape corrections and bone weights locally. A matched
    # vertex keeps its original ODA skinning; internal cage points blend four.
    dist = nearest(sim, original)
    closest = np.argsort(dist, axis=1)[:, :4]
    factor = 1 / np.maximum(np.take_along_axis(dist, closest, axis=1), 1.e-12)
    factor /= factor.sum(axis=1)[:, None]
    def godot(xyz):
        return xyz[:, [0, 2, 1]] * [1, 1, -1]
    rest = godot(sim) + np.sum((vertices-godot(original))[closest]*factor[:, :, None], axis=1)
    joints = np.asarray(part["joints"]).reshape(-1, 4)
    skin = np.asarray(part["weights"]).reshape(-1, 4)
    influences = np.zeros((len(sim), joints.max()+1))
    for i, neighbours in enumerate(closest):
        for vertex, w in zip(neighbours, factor[i]):
            np.add.at(influences[i], joints[vertex], skin[vertex]*w)
    bones = np.argsort(-influences, axis=1)[:, :4]
    skin = np.take_along_axis(influences, bones, axis=1)
    skin /= skin.sum(axis=1)[:, None]
    travel = np.zeros(len(sim))
    for i, _, metres in cloth["ranges"]:
        travel[i] = 100*metres
    if set(np.flatnonzero(travel == 0)) != set(cloth["fixed"]):
        raise ValueError("Proxy pins do not match local ranges")
    print(name, len(vertices), "->", len(rest), "vertices,", len(triangles), "faces,",
          np.count_nonzero(travel), "movable, attachment width", ids.shape[1])
    result = dict(vertices=rest.ravel().tolist(), indices=cloth["triangles"],
                joints=bones.ravel().tolist(), weights=skin.ravel().tolist(), travelCm=travel.tolist(),
                ids=ids.ravel().tolist(), influence=weights.ravel().tolist())
    params = folder / (name+"_Default.hkt.params.json")
    if params.exists():
        result["profile"] = simulation_profile(params, cloth)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("studio", type=Path)
    parser.add_argument("exports", type=Path)
    parser.add_argument("--out", type=Path, default=Path(__file__).resolve().parents[3] / "local")
    args = parser.parse_args()
    sys.path.insert(0, str(args.studio))
    from assembler import get_model
    html = (args.studio / "phaseM-motion-compare.html").read_text(encoding="utf8")
    models = json.loads(re.search(r'<script [^>]*id="records"[^>]*>(.*?)</script>', html, re.S)[1])["chars"]
    for name, model in zip(("ten_02", "ten_03"), models, strict=True):
        character = json.loads((args.out / (name+".json")).read_bytes())
        raw = {p["name"]: p for p in model["parts"]}
        parts = {p["name"]: convert(p, raw[p["name"]], get_model(p["name"]), args.exports)
                 for p in character["parts"] if p["kind"] != "body" and "kp" not in p}
        output = dict(version=1, name=character["name"], parts=parts)
        (args.out / (name+".proxy.json")).write_text(json.dumps(output, separators=(",", ":"), allow_nan=False))


if __name__ == "__main__":
    main()
