#!/usr/bin/env python3
"""Link selected playforge_material_* addons into a target Godot project via Junction (Windows) or symlink."""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADDONS_SRC = ROOT / "addons"
SHORT_MAP = {
    "yebis": "playforge_material_yebis",
    "npr": "playforge_material_npr",
    "fortlab": "playforge_material_fortlab",
    "unreal": "playforge_material_unreal",
    "studio": "playforge_material_studio",
}
ADDON_REF_RE = re.compile(r"res://addons/(playforge_material_[a-z0-9_]+)/")


def _resolve_names(raw: str) -> list[str]:
    if raw.strip().lower() == "all":
        return list(SHORT_MAP.values())
    names: list[str] = []
    for token in raw.split(","):
        key = token.strip()
        if not key:
            continue
        folder = SHORT_MAP.get(key, key)
        if not (ADDONS_SRC / folder).is_dir():
            raise ValueError(f"Unknown addon: {key} (expected {folder})")
        if folder not in names:
            names.append(folder)
    return names


def _detect_from_project(target_dir: Path) -> list[str]:
    proj = target_dir / "project.godot"
    if not proj.is_file():
        raise FileNotFoundError(f"project.godot not found in {target_dir}")
    text = proj.read_text(encoding="utf-8", errors="replace")
    found = sorted({m.group(1) for m in ADDON_REF_RE.finditer(text) if (ADDONS_SRC / m.group(1)).is_dir()})
    return found


def _is_link(p: Path) -> bool:
    if p.is_symlink():
        return True
    if os.name == "nt" and p.exists():
        try:
            return bool(getattr(os.lstat(p), "st_reparse_tag", 0))
        except OSError:
            return False
    return False


def _link_one(target_addons: Path, folder: str) -> str:
    src = ADDONS_SRC / folder
    dst = target_addons / folder
    if _is_link(dst):
        try:
            if dst.resolve() == src.resolve():
                return f"[ok] {folder} -> {src}"
        except OSError:
            pass
        if os.name == "nt":
            subprocess.run(["cmd", "/c", "rmdir", str(dst)], check=False, capture_output=True)
        else:
            dst.unlink(missing_ok=True)
    elif dst.exists():
        return f"[skip_existing] {folder} (non-link directory exists)"

    if os.name == "nt":
        proc = subprocess.run(["cmd", "/c", "mklink", "/J", str(dst), str(src)], capture_output=True, text=True)
        if proc.returncode != 0:
            raise RuntimeError(f"mklink /J failed for {folder}: {proc.stdout} {proc.stderr}")
    else:
        os.symlink(src, dst, target_is_directory=True)
    return f"[linked] {folder} -> {src}"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True, help="Target Godot project directory.")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--addons", help="Comma-separated list (yebis,npr,fortlab,unreal,studio or folder names or 'all').")
    group.add_argument("--from-project", action="store_true", help="Detect addons declared in target/project.godot.")
    args = parser.parse_args()

    target_dir = Path(args.target).resolve()
    names = _detect_from_project(target_dir) if args.from_project else _resolve_names(args.addons)
    if not names:
        print("No matching playforge_material_* addons selected.")
        return 0
    target_addons = target_dir / "addons"
    target_addons.mkdir(parents=True, exist_ok=True)
    for name in names:
        print(_link_one(target_addons, name))
    return 0


if __name__ == "__main__":
    sys.exit(main())
