"""Ellen Campus tail and bifurcated fin paths fitted to the weighted render surface."""
from __future__ import annotations

import re
from collections import defaultdict

from mathutils import Vector
from mathutils.bvhtree import BVHTree


_TAIL_BONE = re.compile(r"^尾_(\d+)_1$")
_MIN_TAIL_WEIGHT = 0.005


def _tail_weights(weights):
    found = defaultdict(float)
    for key, influences in weights.items():
        for name, value in influences:
            match = _TAIL_BONE.match(name)
            if match and value > _MIN_TAIL_WEIGHT:
                found[(key[0], key[1], int(match.group(1)))] += float(value)
    return found


def _surface(entries):
    """Create a BVH from complete triangles in the selected render region."""
    by_key = {(obj.name, index): point for obj, index, point in entries}
    keys = list(by_key)
    index_of = {key: i for i, key in enumerate(keys)}
    points = [by_key[key] for key in keys]
    triangles = []
    for obj in {entry[0].name: entry[0] for entry in entries}.values():
        for poly in obj.data.polygons:
            ids = [index_of.get((obj.name, vi)) for vi in poly.vertices]
            if None in ids:
                continue
            for i in range(1, len(ids) - 1):
                triangles.append((ids[0], ids[i], ids[i + 1]))
    if len(triangles) < 2:
        raise ValueError("Ellen tail region has too few complete render triangles")
    return BVHTree.FromPolygons(points, triangles, all_triangles=True)


def _nearest(tree, point):
    hit = tree.find_nearest(point)
    return hit[0] if hit and hit[0] is not None else point.copy()


def build(mesh_objs, bone_pos, guides, weights):
    """Return render-fitted tail and upper/lower fin rigs.

    bone_pos is accepted to match the common detail-builder API. PMX guide
    positions are the authoritative authored tail centerline in this profile.
    """
    del bone_pos
    tail_weights = _tail_weights(weights)
    if not tail_weights:
        raise ValueError("Ellen PMX weights contain no 尾_* tail bones")

    objects = {obj.name: obj for obj in mesh_objs}
    entries_by_key = {}
    for (obj_name, vertex_index, _row), amount in tail_weights.items():
        obj = objects.get(obj_name)
        if obj is None or vertex_index >= len(obj.data.vertices):
            continue
        entries_by_key[(obj_name, vertex_index)] = (
            obj, vertex_index, obj.matrix_world @ obj.data.vertices[vertex_index].co
        )
    tail_entries = list(entries_by_key.values())
    if len(tail_entries) < 24:
        raise ValueError(f"Ellen tail has only {len(tail_entries)} weighted render vertices")

    rows = sorted({row for _, _, row in tail_weights})
    guides_by_row = {row: guides.get(f"尾_{row}_1") for row in rows}
    guides_by_row = {row: point.copy() for row, point in guides_by_row.items() if point is not None}
    rows = sorted(guides_by_row)
    if len(rows) < 8:
        raise ValueError("Ellen tail centerline has fewer than eight authored rows")

    # The fin begins near the end of the long tail shaft. Keep a substantial
    # weighted centerline so the divided tips can respond without moving the
    # attachment on the character.
    split_at = max(2, min(len(rows) - 4, round((len(rows) - 1) * 0.78)))
    split_row = rows[split_at]
    shaft_rows = rows[:split_at + 1]

    # Give every source vertex to exactly one output part. The mean tail row
    # comes from all original PMX influences, including mixed adjacent-row
    # weights. Classifying the signed vertical offset from the authored guide
    # keeps the fin's upper and lower surfaces separate.
    per_vertex = defaultdict(list)
    for (obj_name, vi, row), amount in tail_weights.items():
        if (obj_name, vi) in entries_by_key:
            per_vertex[(obj_name, vi)].append((row, amount))

    shaft_entries, upper_entries, lower_entries = [], [], []
    vertical = Vector((0.0, 0.0, 1.0))
    for key, entry in entries_by_key.items():
        influences = per_vertex.get(key, [])
        total = sum(amount for _, amount in influences)
        if total <= 1e-6:
            continue
        mean_row = sum(row * amount for row, amount in influences) / total
        if mean_row <= split_row + 0.05:
            shaft_entries.append(entry)
            continue
        nearest_row = min(rows, key=lambda row: abs(row - mean_row))
        offset = entry[2].z - guides_by_row[nearest_row].z
        (upper_entries if offset >= 0.0 else lower_entries).append(entry)

    if not shaft_entries or not upper_entries or not lower_entries:
        raise ValueError("Ellen tail did not split into shaft, upper fin and lower fin regions")
    region_trees = {
        "shaft": _surface(shaft_entries),
        "upper": _surface(upper_entries),
        "lower": _surface(lower_entries),
    }
    shaft = [_nearest(region_trees["shaft"], guides_by_row[row]) for row in shaft_rows]
    upper_tip = max((entry[2] for entry in upper_entries), key=lambda p: p.z)
    lower_tip = min((entry[2] for entry in lower_entries), key=lambda p: p.z)
    if (upper_tip - lower_tip).length < 0.025:
        raise ValueError("Ellen tail fin does not expose distinct upper and lower render edges")

    # Use the full attachment surface at the fork. Triangles crossing a
    # skin-weight boundary belong to both branches for surface fitting.
    split_point = shaft[-1]
    fork_surface = _surface(tail_entries)
    def branch(tip, count):
        path = [split_point]
        for step in range(1, count + 1):
            target = split_point.lerp(tip, step / count)
            projected = _nearest(fork_surface, target)
            if (projected - path[-1]).length > 0.003:
                path.append(projected)
        if len(path) < 4:
            raise ValueError("Ellen fin branch collapsed on render mesh")
        return path

    upper_path = branch(upper_tip, 5)
    lower_path = branch(lower_tip, 3)

    keys = [set((entry[0].name, entry[1]) for entry in part) for part in (shaft_entries, upper_entries, lower_entries)]
    if any(keys[i] & keys[j] for i in range(3) for j in range(i + 1, 3)):
        raise ValueError("Ellen tail regions overlap in source vertex weights")

    anchor_name = f"EzTail_00_{len(shaft) - 2:02d}"
    return [
        {
            "id": "tail", "anchor": "Hips", "paths": [shaft],
            "entries": shaft_entries, "width": 0.042, "normal": None,
            "sourceRows": shaft_rows,
        },
        {
            "id": "finup", "anchor": anchor_name, "paths": [upper_path],
            "entries": upper_entries, "surface": fork_surface, "width": 0.038,
            "normal": vertical.copy(), "sourceRows": rows[split_at:],
        },
        {
            "id": "findown", "anchor": anchor_name, "paths": [lower_path],
            "entries": lower_entries, "surface": fork_surface, "width": 0.038,
            "normal": -vertical, "sourceRows": rows[split_at:],
        },
    ]
