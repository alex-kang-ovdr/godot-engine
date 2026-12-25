"""Check exported body/cloth contacts offline with Blender's triangle BVH.

An added hit is a movable cloth face intersecting the body only in bone mode.
Faces are counted once per frame. Overlap does not measure penetration depth.
"""
import argparse
import hashlib
import json
import sys
from pathlib import Path

import numpy as np
from mathutils.bvhtree import BVHTree


def read_array(stream, dtype, count):
    data = np.fromfile(stream, dtype, count)
    if len(data) != count or not np.isfinite(data).all():
        raise ValueError("Truncated or non-finite contact data")
    return data


def tree(points, faces):
    return BVHTree.FromPolygons(points.tolist(), faces, all_triangles=True)


def check_clip(stream, meta):
    nb, nc = meta["nb"], meta["nc"]
    body = read_array(stream, "<i4", meta["ib"]).reshape(-1, 3)
    cloth = read_array(stream, "<i4", meta["ic"]).reshape(-1, 3)
    for faces, size in ((body, nb), (cloth, nc)):
        if not len(faces) or faces.min() < 0 or faces.max() >= size:
            raise ValueError("Invalid triangle indices")
    free = read_array(stream, "u1", nc).astype(bool)
    if not free.any() or free.all():
        raise ValueError("Expected both pinned and moving vertices")
    movable = free[cloth].any(axis=1)
    body_faces, cloth_faces = body.tolist(), cloth.tolist()
    streak = np.zeros(len(cloth), dtype=int)
    sim_hash = hashlib.sha256()
    inputs = hashlib.sha256()
    for array in (body, cloth, free):
        inputs.update(array.tobytes())
    rows = []
    previous = None
    for frame in range(meta["frames"]):
        xyz = read_array(stream, "<f4", 3 * (nb + 3 * nc + meta["ns"])).reshape(-1, 3)
        skin, original, surface, mapped, sim = np.split(xyz, [nb, nb+nc, nb+2*nc, nb+3*nc])
        sim_hash.update(sim.tobytes())
        inputs.update(xyz[:nb+2*nc].tobytes())
        bvh = tree(skin, body_faces)

        def hits(points):
            # Count each cloth face once, even when it crosses several body faces.
            result = np.zeros(len(cloth), dtype=bool)
            for _, index in bvh.overlap(tree(points, cloth_faces)):
                result[index] = True
            return result

        raw, direct, bone = map(hits, (original, surface, mapped))
        added = bone & ~direct & ~raw & movable
        streak = (streak + 1) * added
        delta = np.linalg.norm(mapped - surface, axis=1)
        pin = np.linalg.norm(mapped[~free] - original[~free], axis=1)
        step = np.linalg.norm(mapped - previous, axis=1).max() if previous is not None else 0.0
        previous = mapped
        face = int(streak.argmax()) if added.any() else -1
        rows.append(dict(frame=frame, original=int(raw.sum()), surface=int(direct.sum()),
                         bone=int(bone.sum()), pinned=int((bone & ~movable).sum()),
                         added=int(added.sum()), streak=int(streak.max()),
                         face=face, vertices=cloth[face].tolist() if face >= 0 else [],
                         motion_mm=float(np.sqrt(np.mean(np.sum((mapped-original)**2, axis=1)))*1000),
                         rms_mm=float(np.sqrt(np.mean(delta**2))*1000),
                         pin_mm=float(pin.max(initial=0)*1000), step_mm=float(step*1000)))
    stats = {k:sum(r[k] for r in rows) for k in ("original", "surface", "bone", "pinned", "added")}
    stats.update({k:max(r[k] for r in rows) for k in ("streak", "pin_mm", "step_mm")})
    stats.update(rms_mm=float(np.mean([r["rms_mm"] for r in rows])),
                 motion_mm=float(np.mean([r["motion_mm"] for r in rows])),
                 worst=max(rows, key=lambda r:r["added"])["frame"], sim_hash=sim_hash.hexdigest())
    print(meta["id"], meta["clip"], {k:round(v, 3) for k,v in stats.items() if k != "sim_hash"}, flush=True)
    return dict(meta=meta, input_hash=inputs.hexdigest(), stats=stats, frames=rows)


def compare(reports, baseline):
    if reports.keys() != baseline.keys():
        raise ValueError("Clip set changed")
    failures = []
    for key, report in reports.items():
        ref = baseline[key]
        old, new = ref["stats"], report["stats"]
        if (ref["meta"] != report["meta"] or ref["input_hash"] != report["input_hash"]
                or old["sim_hash"] != new["sim_hash"]):
            raise ValueError(f"{key}: different inputs or SimMesh trajectory")
        if new["added"] > old["added"] or new["bone"] > old["bone"]:
            failures.append(f"{key}: increased face contacts")
        if new["step_mm"] > old["step_mm"] + 0.1 or new["streak"] > old["streak"]:
            failures.append(f"{key}: larger single-frame motion or longer contact")
        if new["motion_mm"] < old["motion_mm"] * 0.95:
            failures.append(f"{key}: lost more than 5% of motion relative to body skinning")
    for actor in {v["meta"]["id"] for v in reports.values()}:
        keys = [k for k, v in reports.items() if v["meta"]["id"] == actor]
        before = sum(baseline[k]["stats"]["added"] for k in keys)
        after = sum(reports[k]["stats"]["added"] for k in keys)
        if before and after >= before:
            failures.append(f"{actor}: no reduction in added contacts ({before} -> {after})")
    if failures:
        raise ValueError("; ".join(failures))
    print("PASS display contact comparison")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--baseline", type=Path, help="Reference JSON from the original binding")
    args = parser.parse_args(sys.argv[sys.argv.index("--")+1:])
    reports = {}
    with args.source.open("rb") as stream:
        if stream.readline() != b"EZCONTACT1\n":
            raise ValueError("Unexpected data format")
        while (line := stream.readline()) != b"END\n":
            meta = json.loads(line)
            key = f'{meta["id"]}/{meta["clip"]}'
            if key in reports:
                raise ValueError("Duplicate clip")
            reports[key] = check_clip(stream, meta)
        if len(reports) != 6 or stream.read(1):
            raise ValueError("Incomplete or trailing data")
    with args.report.open("x") as output:
        json.dump(reports, output, indent=2, allow_nan=False)
    for key, report in reports.items():
        if report["stats"]["pin_mm"] > 0.1:
            raise ValueError(f"{key}: pinned vertices moved over 0.1 mm")
    if args.baseline:
        compare(reports, json.loads(args.baseline.read_text(encoding="utf-8")))


if __name__ == "__main__":
    main()
