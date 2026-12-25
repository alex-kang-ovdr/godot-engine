"""Firefly detached chest bow, wrist streamers and five PMX leaf ornaments."""
from mathutils import Vector
from ezcloth_paths import surface


def _strip(entries, count):
    tree = surface(entries)[0]
    points = [e[2] for e in entries]
    z0, z1 = max(v.z for v in points), min(v.z for v in points)
    path = []
    for i in range(count+1):
        z = z0+(z1-z0)*i/count
        near = sorted(points, key=lambda v: abs(v.z-z))[:max(2, len(points)//8)]
        path.append(tree.find_nearest(sum(near, Vector())/len(near))[0])
    return path


def _pair(mesh_objs, material, spans, pid, anchor, width, normal):
    obj, = [o for o in mesh_objs if any(m and m.name == material for m in o.data.materials)]
    paths, entries, ids = [], [], []
    linked, weld = {}, {}
    for face in obj.data.polygons:
        for i in face.vertices:
            key = tuple(round(v, 5) for v in obj.matrix_world @ obj.data.vertices[i].co)
            j = weld.setdefault(key, i)
            linked.setdefault(i, set()).update([j, *face.vertices])
            linked[j].add(i)
    for ci, (seed, expected) in enumerate(spans):
        keys, stack = set(), [seed]
        while stack:
            i = stack.pop()
            if i not in keys:
                keys.add(i)
                stack.extend(linked[i])
        if len(keys) != expected:
            raise ValueError(f"Changed {pid} seam at vertex {seed}")
        strip = [(obj, i, obj.matrix_world @ obj.data.vertices[i].co) for i in sorted(keys)]
        paths.append(_strip(strip, 4))
        entries.extend(strip)
        ids.extend([ci]*len(strip))
    return dict(id=pid, anchor=anchor, paths=paths, entries=entries, chain_ids=ids,
                width=width, normal=Vector(normal))


def build(mesh_objs, bone_pos, guides, weights):
    # CoatM is near the waist. The free pieces below the chest brooch are Mat_08.
    parts = [_pair(mesh_objs, "Mat_08_Mat_08", [(50,114), (164,114)],
                   "chestcloth", "Chest", .022, (0,-1,0)),
             _pair(mesh_objs, "Mat_00_Mat_00", [(1809,18), (1825,18)],
                   "handcloth", "R_Hand", .007, (0,1,0))]
    for branch in "abcde":
        prefix = f"LeafR_{branch}_"
        names = sorted(k for k in guides if k.startswith(prefix))
        entries = []
        for obj in mesh_objs:
            selected = {v.index for v in obj.data.vertices
                        if any(k.startswith(prefix) for k, _ in weights.get((obj.name,v.index), ()))}
            if not selected:
                continue
            keys = {i for poly in obj.data.polygons if selected.intersection(poly.vertices)
                    for i in poly.vertices}
            entries.extend((obj, i, obj.matrix_world @ obj.data.vertices[i].co) for i in sorted(keys))
        tree = surface(entries)[0]
        a, b = (tree.find_nearest(guides[k])[0] for k in (names[0], names[-1]))
        if (b-a).length < .005:
            b = max((entry[2] for entry in entries), key=lambda v: (v-a).length)
        mid = tree.find_nearest((a+b)*.5)[0]
        outward = ((a+b)*.5 - bone_pos["R_Hand"]).normalized()
        parts.append(dict(id="armcloth_r_"+branch, anchor="R_LowerArm", paths=[[a,mid,b]],
                          entries=entries, width=.009, normal=outward))
    return parts
