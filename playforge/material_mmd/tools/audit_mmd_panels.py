"""Summarize the 15 barycentric samples per triangle captured by check_furina_panels.gd."""
import csv,json,sys
from pathlib import Path
import numpy as np
root=Path(sys.argv[1])
weights=np.array([(i,j,4-i-j) for i in range(5) for j in range(5-i)],float)/4
rows=[]
for file in sorted(root.glob("*/panels.jsonl")):
    meta={}
    frames=[json.loads(line) for line in file.open()]
    expected = {(i, yaw) for i in range(0,181,12) for yaw in (0,90,180,-90)}
    assert len(frames) == 64 and {(f['frame'],f['yaw']) for f in frames} == expected, file
    for frame in frames:
        assert len(frame['shapes']) == 14 and frame['parts'], file
        for pid,d in frame["parts"].items():
            if not frame['frame']:
                tri=np.array(d["indices"]).reshape(-1,3)
                if '--baseline' not in sys.argv:
                    edges = {tuple(sorted((a,b))) for row in tri for a,b in zip(row, np.roll(row,1))}
                    assert d['edges'] == len(edges) > 0, (file, pid)
                active=np.array(d["alpha"])>1e-6
                mobility=(active[tri]@weights.T).ravel()
                movable=mobility>1e-8
                head=(np.array(d["head"])[tri]@weights.T).ravel()
                meta[pid]=tri,movable,mobility,head,d['edges']
            tri,movable,mobility,head,edges=meta[pid]
            points=(weights@np.array(d['xyz']).reshape(-1,3)[tri]).reshape(-1,3)
            assert np.isfinite(points).all() and len(points)
            for c in frame['shapes']:
                if c['part'] not in ('all',pid):continue
                v=np.array(c['v']).reshape(-1,3)
                if c['type']=='box':
                    depth=(v[4]-np.abs(points@v[:3]+v[3])).min(axis=1)
                else:
                    axis=v[1]-v[0]
                    delta=points-v[0]
                    h=np.clip((delta@axis)/max(axis@axis,1e-10),0,1)
                    radius=c['r'][0]+h*(c['r'][1]-c['r'][0])
                    if c['clamp_head'] and pid=='hair':radius=np.where(head<.015,0,np.minimum(radius,head))
                    depth=radius-np.linalg.norm(delta-h[:,None]*axis,axis=1)
                peak=lambda mask:round(depth[mask].max(initial=0)*1000,3)
                rows.append([file.parent.name,pid,frame['yaw'],frame['frame'],c['id'],edges,peak(movable),peak(~movable),int(((depth>.001)&movable).sum()),peak(mobility==1)])
assert rows, 'No captures found'
with (root/'audit.csv').open('w',newline='') as f:
    w=csv.writer(f)
    w.writerow('slug part yaw frame collider edges mobile_mm pinned_mm samples_gt_1mm free_mm'.split())
    w.writerows(rows)
for key in sorted(set(tuple(r[:2]) for r in rows)):
    subset=[r for r in rows if tuple(r[:2])==key]
    worst=max(subset,key=lambda r:r[6])
    print(*key,worst[5],worst[4],worst[6],max(r[7] for r in subset),max(r[9] for r in subset))


# Fitted seams must clear both the mobile and fixed samples.

if "--check-fitted-roots" in sys.argv:
    expected = {("firefly", "wing"), ("himeko", "hair"), ("mei", "hair"),
                ("hayakawa", "skirt"), ("ellen_campus", "skirt")}
    missing = expected - {tuple(row[:2]) for row in rows}
    if missing:
        raise SystemExit(f"Missing fitted parts {sorted(missing)}")
    failures = [row for row in rows if tuple(row[:2]) in expected and max(row[6:8]) > 1.0]
    if failures:
        raise SystemExit(f"Fitted-root penetration exceeds 1 mm in {len(failures)} records, first {failures[0]}")
    print("FITTED_ROOTS_OK", len(expected))
