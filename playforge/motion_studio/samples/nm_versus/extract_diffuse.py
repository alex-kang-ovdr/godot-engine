"""Extract the source PNGs for Nutty001 using the UE checkout's Oodle library."""
import argparse
import ctypes
from pathlib import Path
import struct
import zlib


def extract(data, decompress):
    start = data.index(bytes.fromhex("b7756362"))
    buf = data[start:]
    bits, blocks, total, size = struct.unpack_from(">BIQQ", buf, 11)
    if bits != 18 or blocks != (total + (1 << bits) - 1) >> bits or total > 32 << 20:
        raise ValueError("Unexpected UE compressed buffer layout")
    offset = 64 + 4 * blocks
    sizes = struct.unpack_from(f">{blocks}I", buf, 64)
    if offset + sum(sizes) != size or size > len(buf):
        raise ValueError("Invalid compressed size")
    raw = bytearray()
    for length in sizes:
        payload = buf[offset:offset + length]
        expected = min(1 << bits, total - len(raw))
        if length == expected:
            raw.extend(payload)
        else:
            dest = ctypes.create_string_buffer(expected)
            actual = decompress(payload, length, dest, expected, 1, 0, 0,
                                None, 0, None, None, None, 0, 3)
            if actual != expected:
                raise ValueError("Oodle decompression failed")
            raw.extend(dest.raw)
        offset += length
    if not raw.startswith(b"\x89PNG\r\n\x1a\n") or raw[-8:-4] != b"IEND":
        raise ValueError("Expected PNG payload")
    at = 8
    while at < len(raw):
        length = struct.unpack_from(">I", raw, at)[0]
        end = at + 8 + length
        if zlib.crc32(raw[at+4:end]) != struct.unpack_from(">I", raw, end)[0]:
            raise ValueError("Invalid PNG CRC")
        at = end + 4
    return raw


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkout", type=Path)
    root = parser.parse_args().checkout.resolve()
    dll = root / "unreal-engine/Engine/Binaries/DotNET/UnrealBuildTool/oo2core_9_win64.dll"
    decompress = ctypes.CDLL(str(dll)).OodleLZ_Decompress
    folder = root / "Meta/Content/PlayerPlatform/_Master/Character/ODA/Content/MeshPart/Nutty/Texture"
    out = Path(__file__).resolve().parents[3] / "local/nm"
    out.mkdir(parents=True, exist_ok=True)
    for section in ("Body", "Head", "L_Arm", "L_Leg", "R_Arm", "R_Leg"):
        path, = folder.rglob(f"T_PC_ODA_Nutty_{section}001_01_D.uasset")
        raw = extract(path.read_bytes(), decompress)
        target = out / f"Nutty_{section}.png"
        target.write_bytes(raw)
        print(target.name, struct.unpack_from(">II", raw, 16), len(raw))


if __name__ == "__main__":
    main()
