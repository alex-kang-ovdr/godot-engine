"""Fetch the Kepler3D turret GLBs into samples/turret_defense/assets/kepler/.

The GLBs come from the Kepler3D Material Studio handoff package
(Kepler3D_Material_Studio_AI_Handoff_*.zip). They are not committed; run this once per checkout.

  python tools/fetch_kepler_assets.py --zip path/to/Kepler3D_Material_Studio_AI_Handoff_20261216.zip
  python tools/fetch_kepler_assets.py --rclone-remote gdrive: --drive-folder <folder id>
  python tools/fetch_kepler_assets.py --optimized-zip path/to/Kepler_Optimized_GLB.zip
  python tools/fetch_kepler_assets.py --optimized-drive "<remote path of the Kepler_Optimized_GLB folder>"

Copies <kind>-after.glb (Material Studio PBR) and <kind>-before.glb (original materials)
for heavy_turret, cannon and aa_turret, then verifies COLOR_0 motion masks are present.

--optimized-*: the OVDR (UE) optimized meshes, Kepler_Optimized_GLB.zip. Its Shader/ folder holds
<kind>_LOD0..2.glb with the COLOR_0 motion mask (Preview/ is the plain PBR copy with a custom
_MOTION attribute instead). They go to assets/kepler/optimized/; the demo uses them with
--assets=optimized as one LOD chain (UE screen sizes 1.0 / 0.24 / 0.085).
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

KINDS = ("heavy_turret", "cannon", "aa_turret")
VARIANTS = ("after", "before")
ZIP_GLOB = "Kepler3D_Material_Studio_AI_Handoff_"
DEST = Path(__file__).resolve().parents[1] / "assets" / "kepler"
LODS = 3


def _glb_json(data: bytes) -> dict:
    length = struct.unpack_from("<I", data, 12)[0]
    return json.loads(data[20:20 + length])


def _check(name: str, data: bytes) -> str:
    js = _glb_json(data)
    masked = sum(1 for m in js.get("meshes", []) for p in m["primitives"] if "COLOR_0" in p["attributes"])
    muzzles = sorted(n["name"] for n in js.get("nodes", []) if n.get("name", "").startswith("Muzzle"))
    return f"{name}: meshes={len(js.get('meshes', []))} masked_primitives={masked} muzzles={muzzles}"


def extract(zip_path: Path) -> None:
    DEST.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(zip_path) as zf:
        names = zf.namelist()
        for kind in KINDS:
            for variant in VARIANTS:
                want = f"dist/assets/models/{kind}-{variant}.glb"
                match = next((n for n in names if n.replace("\\", "/").endswith(want)), None)
                if match is None:
                    print(f"missing in zip: {want}", file=sys.stderr)
                    continue
                data = zf.read(match)
                (DEST / f"{kind}-{variant}.glb").write_bytes(data)
                print(_check(f"{kind}-{variant}.glb", data))


def extract_optimized(zip_path: Path) -> int:
    out = DEST / "optimized"
    out.mkdir(parents=True, exist_ok=True)
    missing = 0
    with zipfile.ZipFile(zip_path) as zf:
        names = {n.replace("\\", "/"): n for n in zf.namelist()}
        for kind in KINDS:
            for lod in range(LODS):
                want = f"Shader/{kind}_LOD{lod}.glb"
                match = next((orig for norm, orig in names.items() if norm.endswith(want)), None)
                if match is None:
                    print(f"missing in zip: {want}", file=sys.stderr)
                    missing += 1
                    continue
                data = zf.read(match)
                js = _glb_json(data)
                acc = js["accessors"]
                tris = sum(acc[p["indices"]]["count"] // 3 for m in js["meshes"] for p in m["primitives"])
                (out / f"{kind}_LOD{lod}.glb").write_bytes(data)
                print(_check(f"optimized/{kind}_LOD{lod}.glb", data) + f" triangles={tris}")
    return 1 if missing else 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--zip", type=Path, help="local handoff zip")
    ap.add_argument("--rclone-remote", default="gdrive:", help="rclone remote (default gdrive:)")
    ap.add_argument("--drive-folder", default=os.environ.get("KEPLER_DRIVE_FOLDER", ""), help="Drive folder id holding the handoff zip")
    ap.add_argument("--optimized-zip", type=Path, help="local Kepler_Optimized_GLB.zip (OVDR LOD meshes)")
    ap.add_argument("--optimized-drive", default=os.environ.get("KEPLER_OPTIMIZED_DRIVE", ""),
                    help="rclone path of the folder holding Kepler_Optimized_GLB.zip (relative to --rclone-remote)")
    args = ap.parse_args()
    flags = 0x08000000 if os.name == "nt" else 0  # CREATE_NO_WINDOW
    if args.optimized_zip:
        return extract_optimized(args.optimized_zip)
    if args.optimized_drive:
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run(["rclone", "copy", f"{args.rclone_remote}{args.optimized_drive}", tmp, "--include", "Kepler_Optimized_GLB.zip"],
                           check=True, creationflags=flags)
            return extract_optimized(Path(tmp) / "Kepler_Optimized_GLB.zip")
    if args.zip:
        extract(args.zip)
        return 0
    if not args.drive_folder:
        ap.error("give --zip, --drive-folder (or KEPLER_DRIVE_FOLDER), --optimized-zip or --optimized-drive")
    listing = subprocess.run(["rclone", "lsf", args.rclone_remote, "--drive-root-folder-id", args.drive_folder],
                             capture_output=True, text=True, check=True, creationflags=flags).stdout.split()
    zips = sorted(n for n in listing if n.startswith(ZIP_GLOB) and n.endswith(".zip"))
    if not zips:
        print("no handoff zip in folder", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["rclone", "copy", f"{args.rclone_remote}{zips[-1]}", tmp, "--drive-root-folder-id", args.drive_folder],
                       check=True, creationflags=flags)
        extract(Path(tmp) / zips[-1])
    return 0


if __name__ == "__main__":
    sys.exit(main())
