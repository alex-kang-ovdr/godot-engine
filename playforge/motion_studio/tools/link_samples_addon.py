"""Ensure every separated Godot sample project under `samples/*/` links `addons/motion_studio`
and any optional extension addon (`motion_studio_nm`, `motion_studio_kawaii`, `motion_studio_ezcloth`)
declared in that sample's `project.godot` to the single-source-of-truth folders under
`playforge/motion_studio/addons/`.

NM Versus also shares the stage scripts from the EzCloth showcase's Paragon addon.
"""
from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

ADDON_ROOT = Path(__file__).resolve().parents[1]
ADDONS_SRC_DIR = ADDON_ROOT / "addons"
SAMPLES_DIR = ADDON_ROOT / "samples"
ADDON_REF_RE = re.compile(r"res://addons/(motion_studio(?:_[a-z0-9_]+)?)/")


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


def _required_addons_for_sample(sample_dir: Path) -> list[str]:
    needed = {"motion_studio"}
    proj = sample_dir / "project.godot"
    if proj.is_file():
        text = proj.read_text(encoding="utf-8", errors="replace")
        if sample_dir.name == "nm_versus" and "res://addons/paragon_materials/" in text:
            needed.add("paragon_materials")
        for m in ADDON_REF_RE.finditer(text):
            name = m.group(1)
            if (ADDONS_SRC_DIR / name).is_dir():
                needed.add(name)
    # Shader includes don't appear in the showcase project.godot.
    if sample_dir.name == "ezcloth_showcase":
        needed.add("playforge_material_deform")
    return sorted(needed)


def ensure_addon_link(sample_dir: Path, addon_name: str) -> dict[str, str]:
    src = ADDONS_SRC_DIR / addon_name
    if addon_name == "playforge_material_deform":
        src = ADDON_ROOT.parent / "rendering" / "addons" / addon_name
    if sample_dir.name == "nm_versus" and addon_name == "paragon_materials":
        src = SAMPLES_DIR / "ezcloth_showcase" / "addons" / addon_name
    if not src.is_dir():
        return {"sample": sample_dir.name, "addon": addon_name, "status": "missing_src", "path": str(src)}
    addons_dir = sample_dir / "addons"
    addons_dir.mkdir(parents=True, exist_ok=True)
    dst = addons_dir / addon_name
    if _is_junction_or_symlink(dst):
        try:
            if dst.resolve() == src.resolve():
                return {"sample": sample_dir.name, "addon": addon_name, "status": "ok", "path": str(dst)}
        except OSError:
            pass
        if os.name == "nt":
            subprocess.run(["cmd", "/c", "rmdir", str(dst)], check=False, capture_output=True)
        else:
            dst.unlink(missing_ok=True)
    elif dst.exists():
        return {"sample": sample_dir.name, "addon": addon_name, "status": "existing_dir_skipped", "path": str(dst)}

    if os.name == "nt":
        proc = subprocess.run(
            ["cmd", "/c", "mklink", "/J", str(dst), str(src)],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(f"mklink /J failed for {sample_dir.name}/{addon_name}: {proc.stdout} {proc.stderr}")
    else:
        os.symlink(src, dst, target_is_directory=True)
    return {"sample": sample_dir.name, "addon": addon_name, "status": "linked", "path": str(dst)}


def ensure_sample_addon_link(sample_dir: Path) -> list[dict[str, str]]:
    return [ensure_addon_link(sample_dir, name) for name in _required_addons_for_sample(sample_dir)]


def main() -> int:
    if not (ADDONS_SRC_DIR / "motion_studio").is_dir():
        print(f"ERROR: MotionStudio Core addon not found at {ADDONS_SRC_DIR / 'motion_studio'}", file=sys.stderr)
        return 1
    if not SAMPLES_DIR.is_dir():
        print(f"No samples directory at {SAMPLES_DIR}")
        return 0
    for sd in sorted(p for p in SAMPLES_DIR.iterdir() if p.is_dir() and (p / "project.godot").is_file()):
        for res in ensure_sample_addon_link(sd):
            print(f"[{res['status']}] {res['sample']}/{res['addon']} -> {res['path']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
