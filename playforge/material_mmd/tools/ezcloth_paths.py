"""Surface-fitted bone paths and one quad per segment, in Blender world space."""
import math
from mathutils import Vector, geometry
from mathutils.bvhtree import BVHTree


def surface(entries):
    points = {(o.name, i): v for o, i, v in entries}
    index = {key: i for i, key in enumerate(points)}
    faces = []
    for name, obj in {o.name: o for o, _, _ in entries}.items():
        for poly in obj.data.polygons:
            ids = [index.get((name, i)) for i in poly.vertices]
            if None not in ids:
                faces.append(ids)
    if not faces:
        raise ValueError("No complete render triangles in cloth selection")
    verts = list(points.values())
    triangles = [(face[0], face[i], face[i+1]) for face in faces for i in range(1, len(face)-1)]
    return BVHTree.FromPolygons(verts, triangles, all_triangles=True), verts, triangles


def next_on_surface(mesh, start, target, length, side):
    """Intersect a bone-length sphere with nearby triangles, choosing the closest forward point."""
    tree, verts, triangles = mesh
    best, score = None, float("inf")
    for _, normal, fi, _ in tree.find_nearest_range(start, length + 1e-6):
        a,b,c = (verts[j] for j in triangles[fi])
        offset = (a-start).dot(normal)
        radius2 = length*length-offset*offset
        if radius2 < 0:
            continue
        center = start+normal*offset
        delta = target-center
        projected = center+(delta-normal*delta.dot(normal)).normalized()*math.sqrt(radius2)
        candidates = []
        if (geometry.closest_point_on_tri(projected,a,b,c)-projected).length < 1e-6:
            candidates.append(projected)
        for u,v in ((a,b),(b,c),(c,a)):
            edge = v-u
            if edge.length_squared < 1e-12:
                continue
            t = (start-u).dot(edge)/edge.length_squared
            d2 = length*length-(u+edge*t-start).length_squared
            if d2 >= 0:
                dt = math.sqrt(d2/edge.length_squared)
                candidates.extend(u+edge*k for k in (t-dt,t+dt) if 0 <= k <= 1)
        for point in candidates:
            if point.z >= start.z - 0.06*length or point.x * side < -0.003:
                continue
            error = (point-target).length_squared
            if error < score:
                best, score = point, error
    return best


def fit_paths(entries, seeds, chains, taper=False, split_sides=False):
    mesh = surface(entries)
    tree = mesh[0]
    result = []
    for chain in chains:
        path = [tree.find_nearest(seeds[i])[0] for i in chain]
        # Resample along the surface, then constrain Euclidean bone lengths.
        # Project back to triangles between passes to handle folds and flares.
        count = len(path) - 1
        ratio = 0.85 if taper else 1.0
        weights = [ratio ** i for i in range(count)]
        span = (path[-1] - path[0]).length
        if span < 0.025:
            path[-1] = tree.find_nearest(path[0] + Vector((0, 0, -0.075)))[0]
            span = (path[-1] - path[0]).length
        if span < 0.012:
            raise ValueError("Degenerate cloth path")
        root, tip = path[0], path[-1]
        side = (1 if root.x >= 0 else -1) if split_sides else 0
        if side and tip.x * side < 0:
            tip = min((v for v in mesh[1] if v.x * side > 0.02), key=lambda v: (v-seeds[chain[-1]]).length)
            span = (tip-root).length
        for attempt in range(20):
            fitted = [root]
            scale = span * (0.91 ** attempt) / sum(weights)
            for i, weight in enumerate(weights):
                target = root.lerp(tip, sum(weights[:i+1])/sum(weights))
                point = next_on_surface(mesh, fitted[-1], target, scale*weight, side)
                if point is None:
                    break
                fitted.append(point)
            if len(fitted) == count+1:
                path = fitted
                break
        else:
            raise ValueError(f"No descending path from {root} to {tip}")
        result.extend(path)
    return result, tree


def hair_paths(entries, painted, head):
    """Cluster only mobile strands. Pick ordered samples on actual render vertices."""
    tree = surface(entries)[0]
    pts = list({tuple(p): p for _, _, p, _ in painted}.values())
    # Weight vertical distance less so long locks keep their roots and tips together.
    features = [Vector((p.x, p.y, p.z*0.17)) for p in pts]
    centres = [features[min(range(len(pts)), key=lambda i: pts[i].z)]]
    distances = [float("inf")] * len(pts)
    while len(centres) < 11:
        distances = [min(d, (p-centres[-1]).length_squared) for p,d in zip(features, distances)]
        centres.append(features[distances.index(max(distances))])
    for _ in range(10):
        groups = [[] for c in centres]
        for i, p in enumerate(features):
            groups[min(range(11), key=lambda j: (p-centres[j]).length_squared)].append(i)
        centres = [sum((features[i] for i in group), Vector())/len(group) for group in groups]
    points, chains, meta = [], [], []
    used = set()
    for col, group in enumerate(groups):
        pool = [pts[i] for i in group]
        if len(pool) < 18 or max(p.z for p in pool)-min(p.z for p in pool) < 0.035:
            pool = [pts[i] for i in sorted(range(len(pts)), key=lambda i: (features[i]-centres[col]).length_squared)[:60]]
        pool.sort(key=lambda p: -p.z)
        chain = []
        for r in range(6):
            band = pool[r*len(pool)//6:(r+1)*len(pool)//6]
            mean = sum(band, Vector())/len(band)
            candidates = [p for p in band if tuple(p) not in used and (not chain or p.z < points[-1].z-0.001)]
            if not candidates:
                candidates = [p for p in pts if tuple(p) not in used and (not chain or p.z < points[-1].z-0.001)]
            if not candidates:
                raise ValueError("Insufficient vertical extent in hair card")
            target_z = pool[0].z + (pool[-1].z-pool[0].z)*r/5
            p = min(candidates, key=lambda p: (p-mean).length + 1.5*abs(p.z-target_z) + (0.3*(p-points[-1]).length if chain else 0))
            used.add(tuple(p))
            chain.append(len(points))
            points.append(p)
        # A cluster on a long lock can cover only the lower curl. Trace it
        # upward through the same material instead of fixing the curl in air.
        if points[chain[0]].z < head.z - 0.105:
            tip = points[chain[-1]]
            for idx in chain[:-1]:
                used.discard(tuple(points[idx]))
            previous = tip
            for row in range(4, -1, -1):
                z = tip.z + (head.z-tip.z)*(5-row)/5
                candidates = [p for p in pts if tuple(p) not in used and p.z > previous.z+0.002]
                p = min(candidates, key=lambda p: 3*abs(p.z-z) + math.hypot(p.x-previous.x, p.y-previous.y))
                points[chain[row]] = previous = p
                used.add(tuple(p))
        chains.append(chain)
        meta.append({"label": f"hair_{col:02d}", "indices": chain})
    return points, chains, meta, tree


def coat_seeds(slug, guides, seeds, chains, waist):
    """Follow authored column order along the open front, including asymmetric hems."""
    columns = []
    for group, count in ([("HB1", 9)] if slug == "furina" else [("yq", 10), ("zq", 10)]):
        for col in range(count):
            path = [guides[f"{group}_{i}_{col}"] for i in range(10) if f"{group}_{i}_{col}" in guides]
            columns.append((path[0], path[-1]))
    for col, chain in enumerate(chains):
        u = (col + 0.5) * (len(columns)-1) / len(chains)
        i = int(u)
        root, tip = [a.lerp(b, u-i) for a,b in zip(columns[i], columns[i+1])]
        root = root.lerp(tip, max(0.0, (root.z-waist+0.012) / (root.z-tip.z)))
        for r, idx in enumerate(chain):
            seeds[idx] = root.lerp(tip, r/(len(chain)-1))


def balance_ribbon(guide, strip, surface_tree):
    """Fit wide fabric edges as well as the densely tessellated centre.
    Keep both attachments, the original ordering and the PMX island.
    """
    source = list(guide)
    for step in (0.025, 0.014, 0.007):
        bands = [[] for _ in guide]
        for _, _, p in strip:
            nearest = min(range(len(guide)), key=lambda i: (p-guide[i]).length_squared)
            bands[nearest].append(p)
        for i in range(1, len(guide)-1):
            samples = bands[i-1] + bands[i] + bands[i+1]
            if not samples:
                continue
            a, b = guide[i-1], guide[i+1]
            def cost(q):
                if (a-q).length < 0.008 or (b-q).length < 0.008 or not b.z < q.z < a.z:
                    return float("inf")
                residual = sum(max(0.0, (q-p).length - 0.115)**2 for p in samples)
                return residual + (q-source[i]).length_squared * 2 + (q-(a+b)*0.5).length_squared
            options = [guide[i]]
            for axis in (Vector((step,0,0)), Vector((0,step,0)), Vector((0,0,step))):
                for sign in (-1,1):
                    options.append(surface_tree.find_nearest(guide[i]+axis*sign)[0])
            guide[i] = min(options, key=cost)


def fit_panel_edges(guide, strip, tree, wide):
    """Add a second column for the broad HB2 panel. Fit the worst-supported
    edges to their own painted surface without exchanging rows or islands.
    """
    rails = [list(guide)]
    if wide:
        # The inside edge of HB2 fans out above the crossing, then tapers.
        offsets = (0.075, 0.125, 0.17, 0.19, 0.18, 0.16, 0.13,
                   0.105, 0.085, 0.065, 0.045, 0.025, 0.008)
        inner = []
        for p, shift in zip(guide, offsets):
            q = tree.find_nearest(p - Vector((shift, 0, 0)))[0]
            inner.append(q)
        rails.insert(0, inner)
    for step in (0.030, 0.020, 0.012, 0.007, 0.004):
        for rail in rails:
            for i, p in enumerate(rail):
                if i and p.z > rail[i-1].z - 0.002:
                    rail[i] = tree.find_nearest(p.lerp(guide[i], 0.65))[0]
        for _, _, v in strip:
            def closest(rail, i):
                a, b = rail[i:i+2]
                delta = b-a
                t = min(1, max(0, (v-a).dot(delta)/max(1e-9, delta.length_squared)))
                return (v-a.lerp(b,t)).length, i, t
            distance, i, t, k = min((*closest(rail, i), k) for k,rail in enumerate(rails)
                                     for i in range(len(rail)-1))
            if distance <= 0.125:
                continue
            rail = rails[k]
            j = i + int(t > 0.5)
            if j in (0, len(rail)-1):
                j = 1 if j == 0 else len(rail)-2
            p = rail[j]
            candidate = tree.find_nearest(p+(v-p).normalized()*min(step, distance-0.125))[0]
            if rail[j+1].z+0.002 < candidate.z < rail[j-1].z-0.002:
                rail[j] = candidate
    return rails


def tail_paths(slug, entries, guides, weights):
    """Project each original PMX strip onto its own fabric before skinning."""
    tree = surface(entries)[0]
    points, chains = [], []
    for col in range(3 if slug == "furina" else 5):
        if slug == "furina":
            prefix = f"HB{col+2}_"
            strip = [e for e in entries if any(name.startswith(prefix) for name, _ in weights[e[0].name, e[1]])]
            local = surface(strip)[0]
            # PMX handles can run along one edge of a broad panel. Recenter
            # each cross-section on the fabric painted to that handle.
            guide = []
            for i in range(20-col):
                name = f"{prefix}{i}_1"
                band = [(p, w) for o, vi, p in strip for bone, w in weights[o.name, vi] if bone == name]
                if band:
                    guide.append(sum((p*w for p,w in band), Vector()) / sum(w for _,w in band))
                else:
                    guide.append(guides[name])
            # Some terminal handles have no painted faces beyond the true hem.
            # Resample only the descending surface arc to avoid folding the tip back.
            arc = []
            for sample in guide:
                point = local.find_nearest(sample)[0]
                if not arc or point.z < arc[-1].z - 0.002:
                    arc.append(point)
            lengths = [0.0]
            for a, b in zip(arc, arc[1:]):
                lengths.append(lengths[-1] + (b-a).length)
            guide = []
            edge = 0
            for row in range(13):
                distance = lengths[-1]*row/12
                while edge < len(arc)-2 and distance > lengths[edge+1]:
                    edge += 1
                guide.append(arc[edge].lerp(arc[edge+1], (distance-lengths[edge])/(lengths[edge+1]-lengths[edge])))
        else:
            local = tree
            guide = [guides[f"qhds_{i}_{col}"] for i in range(16)]
        if slug == "furina":
            balance_ribbon(guide, strip, local)
            for rail in fit_panel_edges(guide, strip, local, col == 0):
                chains.append(list(range(len(points),len(points)+len(rail))))
                points.extend(rail)
            continue
        chain = []
        for row in range(13):
            t = row * (len(guide)-1) / 12
            i = min(int(t), len(guide)-2)
            p = local.find_nearest(guide[i].lerp(guide[i+1], t-i))[0]
            if chain and (p-points[-1]).length < 0.001:
                raise ValueError(f"{slug} tail {col} collapsed row {row}")
            chain.append(len(points))
            points.append(p)
        chains.append(chain)
    return points, chains, tree


def wing_paths(entries):
    seeds, chains = [], []
    for sign in (-1, 1):
        side = [p for _, _, p in entries if p.x * sign > 0]
        root = max(side, key=lambda p: p.z)
        tip = min(side, key=lambda p: p.z)
        chain = []
        for i in range(11):
            z = root.z + (tip.z-root.z)*i/10
            band = sorted(side, key=lambda p: abs(p.z-z))[:8]
            chain.append(len(seeds))
            seeds.append(sum(band, Vector()) / len(band) if 0 < i < 10 else (root if i == 0 else tip))
        chains.append(chain)
    return seeds, chains


def ribbons(points, chains, tree, width):
    verts, faces, pins, errors = [], [], [], []
    for chain in chains:
        base = len(verts)
        previous = None
        for row, idx in enumerate(chain):
            center = points[idx]
            _, normal, _, distance = tree.find_nearest(center)
            errors.append(distance)
            tangent = points[chain[min(row+1,len(chain)-1)]] - points[chain[max(row-1,0)]]
            side = tangent.cross(normal).normalized()
            if side.length < 0.01:
                side = previous if previous is not None else Vector((1,0,0))
            if previous is not None:
                if previous.dot(side) < 0:
                    side = -side
                side = (previous + side).normalized()
            previous = side
            half = side * width * 0.5
            verts.extend((center-half, center+half))
            pins.extend([row/(len(chain)-1)]*2)
            if row:
                k = base + 2*row
                faces.append((k-2,k-1,k+1,k))
    return verts, faces, pins, [round(d*1000, 2) for d in errors]


def garment_grid(points, chains, tree, closed):
    """Share both particles on every vertical seam. Only skirts wrap at the front."""
    cols, rows = len(chains), len(chains[0])
    verts, pins, faces, grid = [], [], [], []
    # Build each boundary once. An open cloak has two free selvedges.
    for col in range(cols if closed else cols + 1):
        for row in range(rows):
            if not closed and col in (0, cols):
                end, neighbor = (0, 1) if col == 0 else (-1, -2)
                a, b = points[chains[end][row]], points[chains[neighbor][row]]
                seam = a + (a-b)*0.5
            else:
                a, b = points[chains[col-1][row]], points[chains[col % cols][row]]
                seam = (a+b)*0.5
            # Limit the correction so a projection cannot jump onto another fold.
            closest = tree.find_nearest(seam)[0]
            offset = closest-seam
            limit = min(0.008, (b-a).length*0.18)
            if offset.length > limit:
                offset = offset.normalized()*limit
            verts.append(seam+offset)
            pins.append(row/(rows-1))
    # Long coat tails and short front panels can converge onto the same fold.
    # Relax only uneven rows, then distribute seam samples along their arc.
    rails = len(verts) // rows
    for row in range(rows):
        line = verts[row::rows]
        lengths = [(line[(i+1) % rails]-line[i]).length for i in range(cols)]
        if min(lengths) >= 0.001:
            continue
        if not closed:
            # Preserve the two open edges; extrapolation past a curled tip can
            # otherwise turn the last quad back across the rest of the coat.
            line[0] = points[chains[0][row]].copy()
            line[-1] = points[chains[-1][row]].copy()
        for _ in range(2):
            line = [p if not closed and i in (0, rails-1) else
                    (line[i-1]+2*p+line[(i+1)%rails])*0.25 for i,p in enumerate(line)]
        arc = [0.0]
        for i in range(cols):
            arc.append(arc[-1] + (line[(i+1)%rails]-line[i]).length)
        seg = 0
        for i in range(rails):
            target = arc[-1]*i/cols
            while seg < cols-1 and arc[seg+1] < target:
                seg += 1
            t = (target-arc[seg])/max(1e-8, arc[seg+1]-arc[seg])
            verts[i*rows+row] = line[seg].lerp(line[(seg+1)%rails], t)
    for col in range(cols):
        right = (col+1) % cols if closed else col+1
        strip = [[col*rows+r, right*rows+r] for r in range(rows)]
        grid.append(strip)
        for (a,b),(c,d) in zip(strip, strip[1:]):
            faces.append((a,b,d,c))
    errors = [round(tree.find_nearest(p)[3]*1000, 2) for p in points]
    return verts, faces, pins, errors, grid
