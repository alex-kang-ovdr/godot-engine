"""Insert real 00 joints above Tachy's 01 hair bones without moving skinned joints."""
import argparse
import json
from pathlib import Path
import re
import struct

import numpy as np


def insert_roots(data):
    magic, version, size, length, tag = struct.unpack_from("<4sIII4s", data)
    assert (magic, version, size, tag) == (b"glTF", 2, len(data), b"JSON")
    doc = json.loads(data[20:20+length])
    binary = data[28+length:]
    assert len(binary) == doc["buffers"][0]["byteLength"]
    nodes = doc["nodes"]
    skin, = doc["skins"]
    joints = skin["joints"]
    acc = doc["accessors"][skin["inverseBindMatrices"]]
    view = doc["bufferViews"][acc["bufferView"]]
    assert acc["type"] == "MAT4" and acc["componentType"] == 5126
    assert not acc.get("byteOffset") and not view.get("byteStride")
    assert view["byteLength"] == len(joints)*64 == acc["count"]*64
    off = view["byteOffset"]
    binds = np.frombuffer(binary, "<f4", len(joints)*16, off).reshape(-1,4,4)
    head, = [i for i in joints if nodes[i]["name"] == "Bip001-Head"]
    head_inv = binds[joints.index(head)].T.astype(float)
    delta = head_inv[:3,:3] @ [0, 0.05, 0]
    added = []
    for slot, child in enumerate(nodes[head]["children"]):
        node = nodes[child]
        if not re.fullmatch(r"Ab_Hair_(?:[LR][1-4]_|K[LR])01", node["name"]):
            continue
        assert not any(ch["target"].get("node") == child and ch["target"]["path"] == "translation"
                       for anim in doc.get("animations", []) for ch in anim["channels"])
        local = np.array(node["translation"]) + delta
        node["translation"] = (-delta).tolist()
        nodes[head]["children"][slot] = len(nodes)
        joints.append(len(nodes))
        nodes.append(dict(name=node["name"][:-2]+"00", translation=local.tolist(), children=[child]))
        inv = head_inv.copy()
        inv[:3,3] -= local
        added.append(inv.T.astype("<f4").tobytes())
    if len(added) != 10:
        raise ValueError("Expected ten original Tachy roots. Check whether already converted.")
    end = off + view["byteLength"]
    for other in doc["bufferViews"]:
        if other.get("byteOffset", 0) >= end:
            other["byteOffset"] += 64*len(added)
    binary = binary[:end] + b"".join(added) + binary[end:]
    view["byteLength"] = len(joints)*64
    acc["count"] = len(joints)
    doc["buffers"][0]["byteLength"] = len(binary)
    meta = json.dumps(doc, separators=(",", ":")).encode()
    meta += b" " * (-len(meta) % 4)
    return (struct.pack("<4sIII4s", magic, version, 28+len(meta)+len(binary), len(meta), tag)
            + meta + struct.pack("<I4s", len(binary), b"BIN\0") + binary)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("target", type=Path)
    args = parser.parse_args()
    args.target.write_bytes(insert_roots(args.source.read_bytes()))
