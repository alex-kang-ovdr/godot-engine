"""Stage the Paragon studio shaders and per-character web texture sets."""
from __future__ import annotations

import json
import re
import shutil
import struct
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def _stage_png(ffmpeg: str, source: Path, target: Path, limit: int) -> None:
    with source.open("rb") as stream:
        header = stream.read(24)
    if len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Invalid Paragon PNG: {source}")
    width, height = struct.unpack(">II", header[16:24])
    target.parent.mkdir(parents=True, exist_ok=True)
    if max(width, height) <= limit:
        shutil.copy2(source, target)
        return

    # MRSA, normals and masks use independent channels. Avoid YUV conversion
    # and alpha premultiplication when reducing them for WebGL.
    filters = (f"format=gbrap,scale={limit}:{limit}:force_original_aspect_ratio=decrease"
               ":flags=area,format=rgba")
    subprocess.run([
        ffmpeg, "-nostdin", "-loglevel", "error", "-y", "-i", str(source),
        "-filter_threads", "1", "-vf", filters, "-threads", "1",
        "-compression_level", "6", str(target),
    ], check=True)


def stage_paragon(project: Path, stage: Path, dist: Path) -> None:
    """Keep shader resources in the PCK and fetch only the selected hero's PNGs."""
    import imageio_ffmpeg

    addon = Path("addons/paragon_materials")
    scripts = ("paragon_material_library.gd", "paragon_studio_env.gd", "stage_background.gd")
    shared = set()
    for name in scripts:
        source = project / addon / "runtime" / name
        target = stage / addon / "runtime" / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
        # Shared detail bindings and the studio cubemap are outside materials.json.
        shared.update("_shared/" + filename for filename in re.findall(
            r'"(?:res://local/paragon_textures/_shared/)?([^"/]+\.png)"',
            source.read_text(encoding="utf-8"),
        ))
    for shader in ("layered_pbr", "skin", "eye", "eyelash", "hair"):
        path = addon / "shaders" / f"paragon_{shader}.gdshader"
        (stage / path).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(project / path, stage / path)

    local = project / "local"
    source_root = local / "paragon_textures"
    output = dist / "paragon_textures"
    catalog = json.loads((local / "paragon_characters/catalog.json").read_text(encoding="utf-8"))
    limits = {path: 512 for path in shared}
    manifests = {}
    for entry in catalog["characters"]:
        hero = entry["id"]
        manifest = f"{hero}/materials.json"
        if not re.fullmatch(r"[a-zA-Z0-9_-]+", hero) or entry["materials"] != "res://local/paragon_textures/" + manifest:
            raise ValueError(f"Unexpected Paragon material path for {hero}")
        raw = (source_root / manifest).read_bytes()
        materials = json.loads(raw)["materials"]
        if not materials:
            raise ValueError(f"Empty Paragon material manifest: {manifest}")
        files = shared.copy()
        for spec in materials.values():
            for uniform, filename in spec.get("textures", {}).items():
                if Path(filename).name != filename or not filename.endswith(".png"):
                    raise ValueError(f"Invalid Paragon texture in {manifest}: {filename}")
                path = f"{hero}/{filename}"
                files.add(path)
                # Keep thin strands and facial details sharp at close range.
                high = uniform == "tex_alpha" or (
                    uniform == "tex_albedo" and spec.get("shader") in ("skin", "eyelash")
                )
                limits[path] = max(limits.get(path, 0), 1024 if high else 512)
        manifests[manifest] = raw, sorted(files)

    for path in limits:
        if not (source_root / path).is_file():
            raise FileNotFoundError(source_root / path)
    ffmpeg = imageio_ffmpeg.get_ffmpeg_exe()

    def convert(path: str) -> None:
        _stage_png(ffmpeg, source_root / path, output / path, limits[path])

    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(convert, sorted(limits)))
    for manifest, (raw, files) in manifests.items():
        target = output / manifest
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(raw)
        target.with_name("files.json").write_text(
            json.dumps([manifest, *files], ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
        size = sum((output / path).stat().st_size for path in files)
        print(f"PARAGON {target.parent.name}: {len(files)} PNGs, {size / 1e6:.2f} MB")
