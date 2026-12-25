"""Small, exclusive Kiana HoF cloth accents fitted to the original render mesh."""

import re

from mathutils import Vector
from ezcloth_paths import surface


_FAMILIES = {
    "armclothl": ("L_UpperArm", 0.012, re.compile(r"^Kiana_C7_L_Sleeve_(?:S|X)_")),
    "armclothr": ("R_UpperArm", 0.012, re.compile(r"^Kiana_C7_R_Sleeve_")),
    "cuffr": ("R_LowerArm", .012, re.compile(r"^Kiana_C7_R[XS]_Sleeve[23]?_(?!Nail)")),
    "frontcloth": ("Chest", 0.028, re.compile(r"^Kiana_C7_FL_Armor(?:_|$)")),
}


def _family_weight(influences, pattern):
    return sum(float(weight) for name, weight in influences if pattern.match(name))


def _chain_guides(part_id, guides):
    """Use authored PMX chain nodes in their top-to-tip order."""
    if part_id == "frontcloth":
        names = ["Kiana_C7_FL_Armor_Root"]
        names += [f"Kiana_C7_FL_Armor_{row:02d}" for row in (1, 2)]
        names += ["Kiana_C7_FL_Armor_02-Kiana_C7_FL_Armor_03", "Kiana_C7_FL_Armor_03",
                  "Kiana_C7_FL_Armor_03-Kiana_C7_FL_Armor_04", "Kiana_C7_FL_Armor_04",
                  "Kiana_C7_FL_Armor_04-Kiana_C7_FL_Armor_05", "Kiana_C7_FL_Armor_05",
                  "Kiana_C7_FL_Armor_05-Kiana_C7_FL_Armor_End", "Kiana_C7_FL_Armor_End"]
        return [[Vector(guides[name]) for name in names if name in guides]]

    clean = {name.strip(): point for name, point in guides.items()}
    if part_id in ("armclothl", "armclothr"):
        # S and X each have three siblings, not a single zig-zag chain.
        side = "L" if part_id == "armclothl" else "R"
        names = [f"Kiana_C7_{side}_Sleeve_{group}_{i:02d}" for group in "SX" for i in range(1, 4)]
        return [[clean[name], clean[name+"_End"]] for name in names]
    paths = []
    for group in "XS":
        for suffix in ("", "2", "3"):
            prefix = f"Kiana_C7_R{group}_Sleeve{suffix}_"
            paths.append([clean[prefix+k] for k in ("01","02","End") if prefix+k in clean])
    return paths


def _surface_normal(entries):
    normals = Vector((0.0, 0.0, 0.0))
    for obj, vi, _ in entries:
        normals += obj.matrix_world.to_3x3().inverted_safe().transposed() @ obj.data.vertices[vi].normal
    return normals.normalized() if normals.length > 1e-8 else Vector((0.0, 0.0, 1.0))


def build(mesh_objs, bone_pos, guides, weights):
    """Return left/right sleeve ornaments and the long floating chest panel.

    Each render vertex is assigned to at most one family. Faces touching a
    family boundary are omitted so every generated SimMesh input island keeps
    complete triangles. The PMX guide paths are projected to their own islands.
    """
    vertex_owner = {}
    for obj in mesh_objs:
        if obj.type != "MESH":
            continue
        for vertex in obj.data.vertices:
            influences = weights.get((obj.name, vertex.index), ())
            scores = {part_id: _family_weight(influences, rule[2]) for part_id, rule in _FAMILIES.items()}
            winner = max(scores, key=scores.get)
            vertex_owner[(obj.name, vertex.index)] = winner if scores[winner] >= 0.08 else None

    # Soft MMD weights can omit a few face corners at a cloth boundary. Fill
    # only corners supported by two matching neighbors, for at most two rings.
    for _ in range(2):
        additions = {}
        for obj in mesh_objs:
            if obj.type != "MESH":
                continue
            for poly in obj.data.polygons:
                keys = [(obj.name, vi) for vi in poly.vertices]
                owners = [vertex_owner.get(key) for key in keys]
                assigned = [owner for owner in owners if owner is not None]
                if not assigned or len(set(assigned)) != 1 or len(assigned) < 2:
                    continue
                owner = assigned[0]
                for key, existing in zip(keys, owners):
                    if existing is None:
                        additions[key] = owner
        vertex_owner.update(additions)
        if not additions:
            break
    face_entries = {part_id: [] for part_id in _FAMILIES}
    face_keys = {part_id: set() for part_id in _FAMILIES}
    face_normals = {part_id: [] for part_id in _FAMILIES}
    for obj in mesh_objs:
        if obj.type != "MESH":
            continue
        mw = obj.matrix_world
        normal_mx = mw.to_3x3().inverted_safe().transposed()
        for poly in obj.data.polygons:
            owners = {vertex_owner.get((obj.name, vi)) for vi in poly.vertices}
            if len(owners) != 1:
                continue
            part_id = next(iter(owners))
            if part_id is None:
                continue
            for vi in poly.vertices:
                key = (obj.name, vi)
                if key not in face_keys[part_id]:
                    face_entries[part_id].append((obj, vi, mw @ obj.data.vertices[vi].co))
                    face_keys[part_id].add(key)
            face_normals[part_id].append(normal_mx @ poly.normal)

    results = []
    for part_id, (anchor, width, _) in _FAMILIES.items():
        entries = face_entries[part_id]
        if len(entries) < 6:
            continue
        tree, _, _ = surface(entries)
        paths = []
        for raw_path in _chain_guides(part_id, guides):
            projected = []
            for point in raw_path:
                hit = tree.find_nearest(point)[0]
                if not projected or (hit - projected[-1]).length >= 0.003:
                    projected.append(hit)
            if len(projected) == 2:
                mid = tree.find_nearest((projected[0] + projected[1]) * 0.5)[0]
                projected.insert(1, mid)
            if len(projected) >= 3:
                paths.append(projected)
        if not paths:
            continue
        normal = sum(face_normals[part_id], Vector((0.0, 0.0, 0.0)))
        if normal.length < 1e-8:
            normal = _surface_normal(entries)
        else:
            normal.normalize()
        results.append({"id": part_id, "anchor": anchor, "paths": paths,
                        "entries": entries, "width": width, "normal": normal})
    return results


