#!/usr/bin/env python3
"""Minimal Godot 4 PCK v2 packer for Godot-PhysicsTest."""
import hashlib
import os
import struct
import sys

INCLUDE_FILES = [
    "project.godot",
    "main.tscn",
    ".godot/global_script_class_cache.cfg",
    "scripts/demo_builder.gd",
    "scripts/demos_basic_joints.gd",
    "scripts/demos_perf.gd",
    "scripts/demos_ray_havok.gd",
    "scripts/perf_graph.gd",
    "scripts/touch_overlay.gd",
    "scripts/physics_bench_main.gd",
]


def pack_pck(project_dir: str, out_pck: str, extra_files=None):
    files = list(INCLUDE_FILES)
    if extra_files:
        for rel in extra_files:
            if rel not in files:
                files.append(rel)

    entries = []
    for rel in files:
        full = os.path.join(project_dir, rel.replace("/", os.sep))
        if not os.path.isfile(full):
            raise FileNotFoundError(f"Missing project file: {full}")
        with open(full, "rb") as f:
            data = f.read()
        path_bytes = rel.replace("\\", "/").encode("utf-8")
        # Pad path to 4-byte boundary as Godot PCK packer does
        pad = (4 - (len(path_bytes) % 4)) % 4
        path_padded = path_bytes + (b"\x00" * pad)
        md5 = hashlib.md5(data).digest()
        entries.append((path_padded, data, md5))

    # Header (4+4+4+4+4+4+8+64 = 96 bytes) + file_count (4 bytes)
    dir_size = 4
    for path_padded, _data, _md5 in entries:
        dir_size += 4 + len(path_padded) + 8 + 8 + 16 + 4
    raw_file_base = 96 + dir_size
    file_base = (raw_file_base + 31) & ~31

    out_dir = os.path.dirname(os.path.abspath(out_pck))
    os.makedirs(out_dir, exist_ok=True)
    with open(out_pck, "wb") as out:
        out.write(b"GDPC")
        out.write(struct.pack("<IIIII", 2, 4, 7, 2, 0))  # version=2, major=4, minor=7, patch=2, flags=0
        out.write(struct.pack("<Q", file_base))
        out.write(b"\x00" * 64)
        out.write(struct.pack("<I", len(entries)))

        cur_ofs = 0
        offsets = []
        for path_padded, data, md5 in entries:
            offsets.append(cur_ofs)
            out.write(struct.pack("<I", len(path_padded)))
            out.write(path_padded)
            out.write(struct.pack("<QQ", cur_ofs, len(data)))
            out.write(md5)
            out.write(struct.pack("<I", 0))
            cur_ofs += (len(data) + 31) & ~31

        # Pad to file_base
        pos = out.tell()
        assert pos <= file_base
        out.write(b"\x00" * (file_base - pos))

        # Write payloads aligned to 32 bytes
        for (_path_padded, data, _md5), rel_ofs in zip(entries, offsets):
            assert out.tell() == file_base + rel_ofs
            out.write(data)
            rem = (32 - (len(data) % 32)) % 32
            if rem:
                out.write(b"\x00" * rem)

    print(f"Packed {len(entries)} files -> {out_pck} ({os.path.getsize(out_pck)} bytes)")


if __name__ == "__main__":
    proj = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
    out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(proj, "dist", "GodotPhysicsTest.pck")
    extras = sys.argv[3:]
    pack_pck(proj, out, extras)
