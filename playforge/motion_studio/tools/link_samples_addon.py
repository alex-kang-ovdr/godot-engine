"""Ensure every separated Godot sample project under `samples/*/` links `addons/motion_studio`
to the single-source-of-truth MotionStudio addon (`playforge/motion_studio/addons/motion_studio`).

Zero addon code duplication across Hero, Ninja, Soldier, RallyOn, and Havok Demos projects.
"""
from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

ADDON_ROOT = Path(__file__).resolve().parents[1]
ADDON_SRC = ADDON_ROOT / "addons" / "motion_studio"
SAMPLES_DIR = ADDON_ROOT / "samples"


def _is_junction_or_symlink(p: Path) -> bool:
    if p.is_symlink():
        return True
    if os.name == "nt" and p.exists():
        try:
            st = os.lstat(p)
            return bool(getattr(st, "st_reparse_tag", 0))
        except OSError:
            return False
    return False


def ensure_sample_addon_link(sample_dir: Path) -> dict[str, str]:
    addons_dir = sample_dir / "addons"
    addons_dir.mkdir(parents=True, exist_ok=True)
    dst = addons_dir / "motion_studio"
    if _is_junction_or_symlink(dst):
        try:
            if dst.resolve() == ADDON_SRC.resolve():
                return {"sample": sample_dir.name, "status": "ok", "path": str(dst)}
        except OSError:
            pass
        if os.name == "nt":
            subprocess.run(["cmd", "/c", "rmdir", str(dst)], check=False, capture_output=True)
        else:
            dst.unlink(missing_ok=True)
    elif dst.exists():
        return {"sample": sample_dir.name, "status": "existing_dir_skipped", "path": str(dst)}

    if os.name == "nt":
        proc = subprocess.run(
            ["cmd", "/c", "mklink", "/J", str(dst), str(ADDON_SRC)],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(f"mklink /J failed for {sample_dir.name}: {proc.stdout} {proc.stderr}")
    else:
        os.symlink(ADDON_SRC, dst, target_is_directory=True)
    return {"sample": sample_dir.name, "status": "linked", "path": str(dst)}


def main() -> int:
    if not ADDON_SRC.is_dir():
        print(f"ERROR: MotionStudio addon not found at {ADDON_SRC}", file=sys.stderr)
        return 1
    if not SAMPLES_DIR.is_dir():
        print(f"No samples directory at {SAMPLES_DIR}")
        return 0
    for sd in sorted(p for p in SAMPLES_DIR.iterdir() if p.is_dir() and (p / "project.godot").is_file()):
        res = ensure_sample_addon_link(sd)
        print(f"[{res['status']}] {res['sample']} -> {res['path']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
