"""
Surgically append glTF 2.0 animations from an extra GLB into a base GLB without touching
any existing meshes, skins, nodes, materials, textures, or original animations.
Uses only Python stdlib (json + struct).
"""
import json
import struct
import sys
from pathlib import Path

MAGIC_GLTF = 0x46546C67
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942


def read_glb(path: Path):
    data = path.read_bytes()
    if len(data) < 20:
        raise ValueError(f"GLB too short: {path}")
    magic, version, total_len = struct.unpack_from("<III", data, 0)
    if magic != MAGIC_GLTF or version != 2 or total_len != len(data):
        raise ValueError(f"Invalid GLB header in {path}: magic={magic:#x} ver={version} len={total_len}/{len(data)}")
    off = 12
    gltf_json = None
    bin_blob = b""
    while off < len(data):
        clen, ctype = struct.unpack_from("<II", data, off)
        off += 8
        chunk = data[off : off + clen]
        off += clen
        if ctype == CHUNK_JSON:
            gltf_json = json.loads(chunk.decode("utf-8"))
        elif ctype == CHUNK_BIN:
            bin_blob = chunk
    if gltf_json is None:
        raise ValueError(f"Missing JSON chunk in {path}")
    return gltf_json, bytearray(bin_blob)


def pad4(buf: bytearray, fill: bytes) -> int:
    rem = len(buf) % 4
    if rem:
        buf.extend(fill * (4 - rem))
    return len(buf)


def write_glb(path: Path, gltf_json: dict, bin_blob: bytearray):
    json_bytes = bytearray(json.dumps(gltf_json, separators=(",", ":"), ensure_ascii=False).encode("utf-8"))
    pad4(json_bytes, b" ")
    bin_bytes = bytearray(bin_blob)
    pad4(bin_bytes, b"\x00")
    total_len = 12 + 8 + len(json_bytes) + 8 + len(bin_bytes)
    header = struct.pack("<III", MAGIC_GLTF, 2, total_len)
    j_hdr = struct.pack("<II", len(json_bytes), CHUNK_JSON)
    b_hdr = struct.pack("<II", len(bin_bytes), CHUNK_BIN)
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "wb") as f:
        f.write(header)
        f.write(j_hdr)
        f.write(json_bytes)
        f.write(b_hdr)
        f.write(bin_bytes)
    print(f"WROTE {path} ({total_len:,} bytes, animations={len(gltf_json.get('animations', []))})")


def copy_accessor(src_gltf: dict, src_bin: bytearray, acc_idx: int, dst_gltf: dict, dst_bin: bytearray, bv_cache: dict, time_scale: float = 1.0) -> int:
    acc = dict(src_gltf["accessors"][acc_idx])
    if "sparse" in acc:
        raise ValueError(f"Sparse accessor not supported: {acc_idx}")
    src_bv_idx = acc["bufferView"]
    cache_key = (src_bv_idx, round(time_scale, 6))
    if cache_key in bv_cache:
        dst_bv_idx = bv_cache[cache_key]
    else:
        src_bv = dict(src_gltf["bufferViews"][src_bv_idx])
        bv_off = int(src_bv.get("byteOffset", 0))
        bv_len = int(src_bv["byteLength"])
        raw = bytearray(src_bin[bv_off : bv_off + bv_len])
        if abs(time_scale - 1.0) > 1e-6 and acc.get("componentType") == 5126 and acc.get("type") == "SCALAR":
            count = int(acc["count"])
            a_off = int(acc.get("byteOffset", 0))
            stride = int(src_bv.get("byteStride", 4))
            vals = []
            for i in range(count):
                pos = a_off + i * stride
                v = struct.unpack_from("<f", raw, pos)[0] * time_scale
                struct.pack_into("<f", raw, pos, v)
                vals.append(v)
            if vals:
                acc["min"] = [min(vals)]
                acc["max"] = [max(vals)]
        pad4(dst_bin, b"\x00")
        new_off = len(dst_bin)
        dst_bin.extend(raw)
        new_bv = {
            "buffer": 0,
            "byteOffset": new_off,
            "byteLength": len(raw),
        }
        if "byteStride" in src_bv:
            new_bv["byteStride"] = int(src_bv["byteStride"])
        dst_bv_idx = len(dst_gltf.setdefault("bufferViews", []))
        dst_gltf["bufferViews"].append(new_bv)
        bv_cache[cache_key] = dst_bv_idx
    if abs(time_scale - 1.0) > 1e-6 and acc.get("componentType") == 5126 and acc.get("type") == "SCALAR":
        # Recompute min/max cleanly even if bufferView was cached
        a_off = int(acc.get("byteOffset", 0))
        new_bv = dst_gltf["bufferViews"][dst_bv_idx]
        bv_off = int(new_bv["byteOffset"])
        stride = int(new_bv.get("byteStride", 4))
        vals = [struct.unpack_from("<f", dst_bin, bv_off + a_off + i * stride)[0] for i in range(int(acc["count"]))]
        if vals:
            acc["min"] = [min(vals)]
            acc["max"] = [max(vals)]
    acc["bufferView"] = dst_bv_idx
    dst_acc_idx = len(dst_gltf.setdefault("accessors", []))
    dst_gltf["accessors"].append(acc)
    return dst_acc_idx


def merge(base_path: Path, extra_path: Path, out_path: Path, only_names=None, time_scales=None):
    time_scales = time_scales or {}
    base_gltf, base_bin = read_glb(base_path)
    extra_gltf, extra_bin = read_glb(extra_path)

    base_nodes = base_gltf.get("nodes", [])
    base_node_map = {}
    for idx, n in enumerate(base_nodes):
        name = n.get("name")
        if name:
            if name not in base_node_map:
                base_node_map[name] = idx

    base_anims = base_gltf.setdefault("animations", [])
    existing_names = {a.get("name") for a in base_anims}
    orig_count = len(base_anims)
    bv_cache = {}
    acc_cache = {}

    extra_nodes = extra_gltf.get("nodes", [])
    added = []

    for anim in extra_gltf.get("animations", []):
        aname = anim.get("name", "")
        if not aname:
            raise ValueError("Unnamed animation in extra GLB")
        if only_names is not None and aname not in only_names:
            continue
        if aname in existing_names:
            raise ValueError(f"Animation name collision with base GLB: {aname}")

        new_samplers = []
        new_channels = []
        seen_tracks = set()
        sampler_remap = {}

        for ch in anim.get("channels", []):
            tgt = ch.get("target", {})
            src_node_idx = tgt.get("node")
            if src_node_idx is None:
                continue
            node_name = extra_nodes[src_node_idx].get("name", "")
            path_prop = tgt.get("path", "")
            if node_name not in base_node_map:
                # Skip container nodes like Armature/RootNode if accidentally keyed
                print(f"  [skip non-bone channel] {aname}: {node_name}.{path_prop}")
                continue
            dst_node_idx = base_node_map[node_name]
            tkey = (dst_node_idx, path_prop)
            if tkey in seen_tracks:
                print(f"  [dedup channel] {aname}: {node_name}.{path_prop}")
                continue
            seen_tracks.add(tkey)

            src_s_idx = ch["sampler"]
            if src_s_idx not in sampler_remap:
                s = anim["samplers"][src_s_idx]
                in_k = s["input"]
                out_k = s["output"]
                ts = float(time_scales.get(aname, 1.0))
                in_cache_k = (in_k, round(ts, 6))
                if in_cache_k not in acc_cache:
                    acc_cache[in_cache_k] = copy_accessor(extra_gltf, extra_bin, in_k, base_gltf, base_bin, bv_cache, ts)
                if out_k not in acc_cache:
                    acc_cache[out_k] = copy_accessor(extra_gltf, extra_bin, out_k, base_gltf, base_bin, bv_cache, 1.0)
                new_s = {
                    "input": acc_cache[in_cache_k],
                    "output": acc_cache[out_k],
                    "interpolation": s.get("interpolation", "LINEAR"),
                }
                sampler_remap[src_s_idx] = len(new_samplers)
                new_samplers.append(new_s)

            new_channels.append({
                "sampler": sampler_remap[src_s_idx],
                "target": {"node": dst_node_idx, "path": path_prop},
            })

        if not new_channels:
            raise ValueError(f"Animation {aname} produced 0 valid channels after remapping!")

        base_anims.append({
            "name": aname,
            "samplers": new_samplers,
            "channels": new_channels,
        })
        existing_names.add(aname)
        added.append((aname, len(new_channels)))
        print(f"  MERGED {aname}: channels={len(new_channels)}")

    base_gltf["buffers"][0]["byteLength"] = len(base_bin)
    write_glb(out_path, base_gltf, base_bin)
    print(f"SUMMARY: base={orig_count} added={len(added)} total={len(base_anims)}")


if __name__ == "__main__":
    if len(sys.argv) < 4:
        print("Usage: merge_glb_animations.py <base.glb> <extra.glb> <out.glb> [--only name1,name2,...] [--scale name=factor,...]")
        sys.exit(2)
    only = None
    scales = {}
    i = 4
    while i < len(sys.argv):
        if sys.argv[i] == "--only" and i + 1 < len(sys.argv):
            only = {s.strip() for s in sys.argv[i + 1].split(",") if s.strip()}
            i += 2
        elif sys.argv[i] == "--scale" and i + 1 < len(sys.argv):
            for part in sys.argv[i + 1].split(","):
                if "=" in part:
                    k, v = part.split("=", 1)
                    scales[k.strip()] = float(v.strip())
            i += 2
        else:
            i += 1
    merge(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), only, scales)
