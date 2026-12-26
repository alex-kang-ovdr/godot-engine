"""Bake only Eve's Bangs skin weights. Usage: python bake_eve_fringe.py source.glb output.glb"""
import json
import struct
import sys
from pathlib import Path

import numpy as np


def bake(data):
    end = 20 + struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:end])

    def array(index):
        a = doc["accessors"][index]
        view = doc["bufferViews"][a["bufferView"]]
        if "byteStride" in view or "sparse" in a:
            raise ValueError("Expected packed Eve accessors")
        width = {"VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
        dtype = {5121: "u1", 5123: "<u2", 5126: "<f4"}[a["componentType"]]
        start = end + 8 + view.get("byteOffset", 0) + a.get("byteOffset", 0)
        return np.frombuffer(data, dtype, a["count"] * width, start).reshape(-1, width)

    (mesh,) = [i for i, m in enumerate(doc["meshes"]) if "Hair_Seperate_001-1_Hair_V01" in m["name"]]
    (node,) = [n for n in doc["nodes"] if n.get("mesh") == mesh]
    skin = doc["skins"][node["skin"]]
    names = [doc["nodes"][i]["name"] for i in skin["joints"]]
    (attrs,) = [p["attributes"] for p in doc["meshes"][mesh]["primitives"]
                if doc["materials"][p["material"]]["name"] == "MI_EVE_HR_01_Bangs"]
    pos, joints, weights = (array(attrs[k]) for k in ("POSITION", "JOINTS_0", "WEIGHTS_0"))
    chains = np.array([[names.index(f"EzHair_Bang_{part}_{i:02}") for i in (1, 2, 3)]
                       for part in ("R1", "CR", "CL", "L1")])
    bind = np.linalg.inv(array(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1))
    roots = bind[chains[:, 0], :3, 3]
    # Preserve authored blends between simulated bones. Remove all Head and
    # Side influences, including those shared with the separate ear cards.
    valid = np.isin(joints, chains)
    missing = ~((weights > 0) & valid).any(axis=1)
    if not ((weights > 0) & ~valid).any():
        return
    weights[~valid] = 0
    joints[~valid] = 0
    weights[~missing] /= weights[~missing].sum(axis=1, keepdims=True)

    # Interpolate between adjacent root pivots across the hairline. For the
    # outer cards, also interpolate down the chain using bind-pose height.
    points = pos[missing]
    x = points[:, 0]
    left = np.clip(np.searchsorted(roots[:, 0], x) - 1, 0, 2)
    mix = np.clip((x - roots[left, 0]) / (roots[left+1, 0] - roots[left, 0]), 0, 1)
    for slot, chain, amount in [(0, left, 1-mix), (2, left+1, mix)]:
        ids = chains[chain]
        y = bind[ids, 1, 3]
        row = np.arange(len(points))
        seg = (points[:, 1] < y[:, 1]).astype(int)
        top = y[row, seg]
        t = np.clip((top - points[:, 1]) / (top - y[row, seg+1]), 0, 1)
        joints[missing, slot] = ids[row, seg]
        joints[missing, slot+1] = ids[row, seg+1]
        weights[missing, slot] = amount * (1-t)
        weights[missing, slot+1] = amount * t
    if not np.allclose(weights.sum(axis=1), 1) or not np.isin(joints[weights > 0], chains).all():
        raise ValueError("Incomplete fringe binding")
    print(f"Mapped {len(pos)} fringe vertices, {missing.sum()} newly bound")


if __name__ == "__main__":
    source, target = map(Path, sys.argv[1:])
    payload = bytearray(source.read_bytes())
    bake(payload)
    if not target.exists() or target.read_bytes() != payload:
        target.write_bytes(payload)
