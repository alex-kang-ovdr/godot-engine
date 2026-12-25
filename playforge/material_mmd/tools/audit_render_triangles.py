"""Audit indexed render triangles after skinning. Requires NumPy and render_triangle_pairs DLL.
Example: python audit_render_triangles.py cap results kernel/pairs.dll --jobs 4
The body-only control keeps the same animated skeleton, with Ez joints following
their non-Ez ancestor. Segment length is a contact measure, not penetration depth.
"""
import argparse
import ctypes as C
import csv
import json
import re
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np


def read_capture(path):
    meta = json.loads(path.read_text(encoding="utf-8-sig"))
    pos, joints, weights, indices, surfaces = [], [], [], [], []
    count = 0
    with path.with_suffix(".bin").open("rb") as stream:
        def read(dtype, rows, cols):
            return np.fromfile(stream, dtype, rows*cols).reshape(rows, cols)
        for i, s in enumerate(meta["surfaces"]):
            nv, nt = int(s["nv"]), int(s["nt"])
            pos.append(read("<f4", nv, 3))
            joints.append(read("<i4", nv, 4))
            weights.append(read("<f4", nv, 4))
            tri = read("<i4", nt, 3)
            if tri.min() < 0 or tri.max() >= nv:
                raise ValueError(f"Invalid render index in {s}")
            indices.append(tri+count)
            surfaces.extend([i]*nt)
            count += nv
        poses = np.fromfile(stream, "<f4").reshape(len(meta["frames"]),len(meta["bones"]),3,4)
    xyz, ji, wt, tri = map(np.concatenate,(pos,joints,weights,indices))
    if not np.isfinite(poses).all() or not np.isfinite(xyz).all() or not np.isfinite(wt).all():
        raise ValueError("Nonfinite skin data")
    if ((ji[wt>0] < 0) | (ji[wt>0] >= len(meta["bones"]))).any():
        raise ValueError("Unresolved bind")
    ji[wt==0] = 0
    if np.max(abs(wt.sum(axis=1)-1)) > .02:
        raise ValueError("Bad weight sum")
    wt /= wt.sum(axis=1,keepdims=True)
    return meta,xyz,ji,wt,tri,np.array(surfaces),poses


def skin(xyz,ji,wt,pose):
    out = np.zeros_like(xyz)
    for k in range(4):
        ids = np.flatnonzero(wt[:,k])
        m = pose[ji[ids,k]]
        out[ids] += (np.einsum("nij,nj->ni",m[:,:,:3],xyz[ids])+m[:,:,3])*wt[ids,k,None]
    return out


def cloth_map(meta, ji, wt, tri):
    parents = list(map(int,meta["parents"]))
    bones = meta["bones"]
    prefixes = [re.fullmatch(r"Ez(.+)_\d+_\d+", n) for n in bones]
    control = np.arange(len(bones))
    for i in range(len(bones)):
        j=i
        while prefixes[j]:
            j=parents[j]
            if j<0:
                raise ValueError("Detached Ez chain")
        control[i]=j
    names = ["rig"] + sorted({m[1].lower() for m in prefixes if m})
    group = np.array([names.index(m[1].lower()) if m else 0 for m in prefixes])
    scores = group[ji]
    influence = np.column_stack([np.where(scores==k,wt,0).sum(axis=1) for k in range(1,len(names))])
    by_tri = influence[tri].sum(axis=1)
    part = np.where(by_tri.max(axis=1)>0, by_tri.argmax(axis=1)+1, 0)
    return control,names,part


def kernel(lib):
    fn = C.CDLL(str(lib.resolve())).intersections
    ptr = C.c_void_p
    fn.argtypes = [C.c_int,ptr,C.c_int,ptr,ptr,ptr,C.c_int]
    fn.restype = C.c_int
    def pairs(xyz,tri):
        cap = 32768
        while True:
            ids = np.empty((cap,2),np.int32)
            length = np.empty(cap,np.float32)
            n = fn(len(xyz),xyz.ctypes.data,len(tri),tri.ctypes.data,ids.ctypes.data,length.ctypes.data,cap)
            if n<0:
                raise RuntimeError(f"Kernel error {n}")
            if n<=cap:
                return ids[:n],length[:n]*1000
            cap=n
    return pairs


def audit(path,out,pairs):
    meta,xyz,ji,wt,tri,sid,poses = read_capture(path)
    control,names,part = cloth_map(meta,ji,wt,tri)
    folder=out/path.stem
    folder.mkdir(parents=True,exist_ok=True)
    saved,frames,groups=[],[],[]
    surfaces=meta["surfaces"]
    # Store raw intersections including the control, authored overlaps and coplanars.
    baseline = None
    for frame,pose in enumerate(poses):
        pos=skin(xyz,ji,wt,pose)
        ids,length=pairs(pos,tri)
        key=ids[:,0].astype(np.int64)*len(tri)+ids[:,1]
        if frame==0:
            baseline=key[length>0]
            ref_ids,ref_len=ids,length
        else:
            ref_ids,ref_len=pairs(skin(xyz,ji,wt,pose[control]),tri)
        ref_key=ref_ids[:,0].astype(np.int64)*len(tri)+ref_ids[:,1]
        new=(length>0)&~np.isin(key,baseline,kind="sort")&~np.isin(key,ref_key[ref_len>0],kind="sort")
        pa,pb=part[ids].T
        dynamic=new&((pa!=0)|(pb!=0))
        vs_rig=dynamic&((pa==0)|(pb==0))
        cross=dynamic&(pa!=0)&(pb!=0)&(pa!=pb)
        label=meta["frames"][frame]
        frames.append([label,len(tri),int((length>0).sum()),int((length<0).sum()),int((ref_len>0).sum()),
                       int(dynamic.sum()),int(vs_rig.sum()),int(cross.sum()),int((dynamic&~cross&~vs_rig).sum()),
                       round(float(length[dynamic].sum()),3),round(float(length[vs_rig].sum()),3)])
        saved.append((ids.copy(),length.copy(),dynamic,ref_ids.copy(),ref_len.copy()))
        rows=ids[dynamic]
        if not len(rows):
            continue
        # Canonicalize so the cloth side is listed first.
        flip=part[rows[:,0]]<part[rows[:,1]]
        rows[flip]=rows[flip,::-1]
        code=(part[rows]*len(surfaces)+sid[rows])
        unique,inv,n=np.unique(code,axis=0,return_inverse=True,return_counts=True)
        for i,(a,b) in enumerate(unique):
            k,l=divmod(a,len(surfaces))
            m,h=divmod(b,len(surfaces))
            lengths=length[dynamic][inv.ravel()==i]
            groups.append([label,names[k],surfaces[l]["material"],names[m],surfaces[h]["material"],
                           int(n[i]),round(float(lengths.sum()),3),round(float(lengths.max()),3),l,h])
    for file,header,data in [
        ("frames","frame,triangles,proper,coplanar,control_proper,new_cloth,vs_rig,vs_other_part,self,new_mm,vs_rig_mm",frames),
        ("contacts","frame,part_a,material_a,part_b,material_b,pairs,mm,max_mm,surface_a,surface_b",groups)]:
        with (folder/(file+".csv")).open("w",encoding="utf-8-sig",newline="") as stream:
            writer=csv.writer(stream)
            writer.writerow(header.split(","))
            writer.writerows(data)
    np.savez_compressed(folder/"pairs.npz",**{name+str(i):arr for i,row in enumerate(saved)
                        for name,arr in zip(("ids","mm","new","control","control_mm"),row)})
    print(path.stem,len(frames),len(tri),sum(f[5] for f in frames),sum(f[6] for f in frames),
          round(sum(f[-1] for f in frames)),flush=True)


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture",type=Path)
    parser.add_argument("out",type=Path)
    parser.add_argument("dll",type=Path)
    parser.add_argument("--jobs",type=int,default=4)
    parser.add_argument("--slugs",nargs="+")
    opt=parser.parse_args()
    files=[opt.capture/(slug+".json") for slug in opt.slugs] if opt.slugs else sorted(opt.capture.glob("*.json"))
    if not files:
        parser.error("Missing captures")
    fn=kernel(opt.dll)
    with ThreadPoolExecutor(max_workers=opt.jobs) as pool:
        list(pool.map(lambda q:audit(q,opt.out,fn),files))
