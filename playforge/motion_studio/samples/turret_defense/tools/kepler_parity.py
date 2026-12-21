"""Render tests/kepler_parity.tscn with the original Kepler shader and the MultiMesh shader and
compare the frames. Exit 1 if they differ beyond rounding noise.

  python tools/kepler_parity.py [--godot path] [--assets before]
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image

PROJECT = Path(__file__).resolve().parents[1]
DEFAULT_GODOT = PROJECT.parents[1] / "engine" / "Godot_v4.8-stable_win64_console.exe"
OVERRIDE = """[display]
window/size/no_focus=true
window/size/initial_position_type=0
window/size/initial_position=Vector2i(-32000, -32000)
"""


def render(godot: Path, variant: str, assets: str, out_dir: Path) -> Image.Image:
    out = out_dir / f"{variant}.png"
    flags = 0x08000000 if os.name == "nt" else 0  # CREATE_NO_WINDOW
    subprocess.run([str(godot), "--path", str(PROJECT), "--resolution", "1280x720", "res://tests/kepler_parity.tscn",
                    "--write-movie", str(out), "--fixed-fps", "30", "--quit-after", "4", "--",
                    f"--variant={variant}", f"--assets={assets}"],
                   check=True, capture_output=True, creationflags=flags, timeout=300)
    frames = sorted(out_dir.glob(f"{variant}*.png"))
    return Image.open(frames[-1]).convert("RGB")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--godot", type=Path, default=DEFAULT_GODOT)
    ap.add_argument("--assets", default="before")
    ap.add_argument("--keep", type=Path, help="copy the frames and diff image here")
    args = ap.parse_args()
    override = PROJECT / "override.cfg"
    override.write_text(OVERRIDE)
    try:
        with tempfile.TemporaryDirectory() as tmp:
            a = render(args.godot, "original", args.assets, Path(tmp))
            b = render(args.godot, "instanced", args.assets, Path(tmp))
    finally:
        override.unlink(missing_ok=True)
    da = np.asarray(a, dtype=np.int16)
    db = np.asarray(b, dtype=np.int16)
    diff = np.abs(da - db).max(axis=2)
    bg = np.median(da.reshape(-1, 3), axis=0)
    lit = (np.abs(da - bg).max(axis=2) > 12).mean()
    bad = (diff > 8).mean()
    print(f"assets={args.assets} mean_abs={diff.mean():.4f} max={diff.max()} pixels>8={bad * 100:.3f}% (turret coverage {lit * 100:.1f}%)")
    if args.keep:
        args.keep.mkdir(parents=True, exist_ok=True)
        a.save(args.keep / f"parity_original_{args.assets}.png")
        b.save(args.keep / f"parity_instanced_{args.assets}.png")
        Image.fromarray(np.clip(diff * 16, 0, 255).astype(np.uint8)).save(args.keep / f"parity_diff_{args.assets}.png")
    if lit < 0.02:
        print("turrets not in frame")
        return 1
    return 0 if bad < 0.001 and diff.mean() < 0.5 else 1


if __name__ == "__main__":
    sys.exit(main())
