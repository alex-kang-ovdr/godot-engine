"""Small surface-fitted Furina forelock chain, kept separate from her long hair."""

from mathutils import Vector

from ezcloth_paths import surface


_HAIR_MATERIALS = {"Mat_10_Mat_10", "Mat_11_2"}
_FORELOCK_PREFIX = "DM_"


def build(mesh_objs, bone_pos, guides, weights):
    """Return the PMX DM forelock as a gently moving strand.

    ``weights`` maps ``(mesh name, vertex index)`` to original PMX
    ``(bone name, weight)`` influences. The returned entries are the precise
    render vertices reserved for this chain, so callers should exclude these
    keys from the general hair simulation before creating its SimMesh.
    ``guides`` contains aligned PMX bone positions in Blender world space.
    """
    entries = []
    for obj in mesh_objs:
        if obj.type != "MESH":
            continue
        if not ({mat.name for mat in obj.data.materials if mat} & _HAIR_MATERIALS):
            continue
        for vertex in obj.data.vertices:
            influences = weights.get((obj.name, vertex.index), ())
            amount = sum(float(w) for name, w in influences if name.startswith(_FORELOCK_PREFIX))
            if amount < 0.08:
                continue
            entries.append((obj, vertex.index, obj.matrix_world @ vertex.co))

    guide_names = sorted(
        (name for name in guides if name.startswith(_FORELOCK_PREFIX) and name.endswith("_1")),
        key=lambda name: int(name[len(_FORELOCK_PREFIX):].split("_", 1)[0]),
    )
    if len(entries) < 6 or len(guide_names) < 3:
        raise ValueError("Furina forelock guides or painted triangles missing")

    tree, _, _ = surface(entries)
    path = []
    for name in guide_names:
        point = tree.find_nearest(Vector(guides[name]))[0]
        if not path or (point - path[-1]).length >= 0.004:
            path.append(point)
    if len(path) < 3:
        raise ValueError("Furina forelock guides or painted triangles missing")

    curl = {
        "id": "curl",
        "anchor": "Head",
        "paths": [path],
        "entries": entries,
        "width": 0.012,
        "normal": Vector((0, -1, 0)),
    }

    # Cut only free ends of the forehead cards below the shared scalp seam.
    # Weld UV duplicates when finding strips, but preserve separate skin vertices.
    paths, selected, ids = [], [], []
    for obj in mesh_objs:
        if not any(m and m.name == "Mat_10_Mat_10" for m in obj.data.materials):
            continue
        pts = {v.index: obj.matrix_world @ v.co for v in obj.data.vertices}
        linked, weld = {}, {}
        for face in obj.data.polygons:
            if not all(1.34 < pts[i].z < 1.438 and pts[i].y < -0.247 for i in face.vertices):
                continue
            for i in face.vertices:
                key = tuple(round(x, 5) for x in pts[i])
                j = weld.setdefault(key, i)
                linked.setdefault(i, set()).update([j, *face.vertices])
                linked[j].add(i)
        while linked:
            group, todo = set(), [next(iter(linked))]
            while todo:
                i = todo.pop()
                if i not in group:
                    group.add(i)
                    todo.extend(linked.pop(i))
            if len(group) < 14:
                continue
            card = [(obj, i, pts[i]) for i in sorted(group)]
            tree = surface(card)[0]
            ordered = sorted((q[2] for q in card), key=lambda v: -v.z)
            rail = []
            for t in (0, .33, .67, 1):
                z = ordered[0].z * (1-t) + ordered[-1].z * t
                near = sorted(ordered, key=lambda v: abs(v.z-z))[:5]
                point = tree.find_nearest(sum(near, Vector()) / len(near))[0]
                if not rail or (point-rail[-1]).length > .003:
                    rail.append(point)
            if len(rail) < 3:
                continue
            ids.extend([len(paths)]*len(card))
            selected.extend(card)
            paths.append(rail)
    if not paths:
        raise ValueError("No forehead strips on the Furina render mesh")
    return [curl, dict(id="bangs", anchor="Head", paths=paths, entries=selected,
                       chain_ids=ids, width=.009, normal=Vector((0, -1, 0)))]
