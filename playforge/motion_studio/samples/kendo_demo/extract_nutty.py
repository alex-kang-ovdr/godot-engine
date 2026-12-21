"""Extract the original Nutty001 editor LOD0 and reference pose, no UE installation needed."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct

DEFAULT = Path("D:/Github/Master-client/Meta/Content/PlayerPlatform/_Master/Character/ODA/Content/MeshPart/Nutty/SKM_PC_ODA_Nutty001.uasset")
OUT = Path(__file__).resolve().parents[3] / "local/nm/nutty.json"
# These offsets describe only this exact UE editor asset. Never guess on another version.
HASH = "15f6d92a91f0b1435882f79a54bb1ab9c0c07008c0699cb22c6ab4b2bcde3979"
SECTIONS = dict(Torso=117866, RightLeg=168493, RightArm=214500,
                Head=278001, LeftLeg=314114, LeftArm=359305)
VERT = struct.Struct("<3f24x3f4x2f28x12H12H")


def mul(a, b):
    x, y, z, w = a
    i, j, k, r = b
    return (w*i+x*r+y*k-z*j, w*j-x*k+y*r+z*i, w*k+x*j-y*i+z*r, w*r-x*i-y*j-z*k)


def godot(v, scale=0.01):
    return [v[0]*scale, v[2]*scale, -v[1]*scale]


def reference(data):
    names, world = [], []
    offset = 114463
    for i in range(28):
        _, _, parent, length = struct.unpack_from("<IIiI", data, offset)
        names.append(data[offset+16:offset+15+length].decode("ascii"))
        offset += 16 + length
        transform = struct.unpack_from("<10d", data, 115241 + i*80)
        q, pos = transform[:4], transform[4:7]
        if parent >= 0:
            rotation, translation = world[parent]
            conjugate = (*(-x for x in rotation[:3]), rotation[3])
            delta = mul(mul(rotation, (*pos, 0)), conjugate)
            pos = tuple(a+b for a, b in zip(translation, delta))
            q = mul(rotation, q)
        world.append((q, pos))
    rest = {names[i]: godot(world[i][1]) for i in (0, *range(9, 15), 16, 17, 18, 20, *range(22, 28))}
    return names, rest


def clockwise(a, b, c, n):
    x, y, z = (j-i for i, j in zip(a, b))
    u, v, w = (j-i for i, j in zip(a, c))
    return (y*w-z*v)*n[0]+(z*u-x*w)*n[1]+(x*v-y*u)*n[2] < 0


def extract(data):
    if hashlib.sha256(data).hexdigest() != HASH:
        raise ValueError("Unexpected SKM_PC_ODA_Nutty001 revision")
    names, rest = reference(data)
    sections = []
    used = set()
    for name, start in SECTIONS.items():
        material, base, count = struct.unpack_from("<HII", data, start-31)
        first, size = struct.unpack_from("<II", data, start-8)
        end = start + size*VERT.size
        palette_size, = struct.unpack_from("<I", data, end+4)
        palette = struct.unpack_from(f"<{palette_size}H", data, end+8)
        positions, normals, uv, weights = [], [], [], []
        for vertex in VERT.iter_unpack(data[start:end]):
            positions.append(godot(vertex))
            normals.append(godot(vertex[3:6], 1))
            uv.append(vertex[6:8])
            assert abs(math.hypot(*normals[-1])-1) < .001 and sum(vertex[20:]) == 65535
            weights.append([(names[palette[j]], w/65535)
                            for j, w in zip(vertex[8:20], vertex[20:]) if w])
            used.update(bone for bone, _ in weights[-1])
        indices = [j-first for j in struct.unpack_from(f"<{count*3}I", data, 421123+4*base)]
        assert min(indices) >= 0 and max(indices) < size
        # Godot renders clockwise triangles as front faces.
        front = sum(clockwise(positions[a], positions[b], positions[c], normals[a])
                    for a,b,c in zip(*[iter(indices)]*3))
        if front < count/2:
            indices[1::3], indices[2::3] = indices[2::3], indices[1::3]
        sections.append(dict(name=name, positions=positions, normals=normals,
                             uv=uv, indices=indices, weights=weights))
        print(material, name, size, count, "clockwise:", front)
    assert used == set(rest) - {"Root"}
    return dict(rest=rest, sections=sections)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("asset", type=Path, nargs="?", default=DEFAULT)
    parser.add_argument("--out", type=Path, default=OUT)
    args = parser.parse_args()
    result = extract(args.asset.read_bytes())
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(result, separators=(",", ":")), encoding="utf-8")
    print(args.out)
