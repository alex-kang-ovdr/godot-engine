#!/usr/bin/env python3
"""One-way deploy script to copy selected playforge_material_* addons to a consumer repo (e.g., GoDotProjects)."""
from __future__ import annotations

import argparse
import shutil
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
    "deform": "playforge_material_deform",
}
DEPENDENCIES = {"playforge_material_unreal": ["playforge_material_deform"]}


def _resolve(raw: str) -> list[str]:
    tokens = list(SHORT_MAP.values()) if raw.strip().lower() == "all" else raw.split(",")
    out: list[str] = []
    for tok in tokens:
        key = tok.strip()
        if not key:
            continue
        folder = SHORT_MAP.get(key, key)
        if not (ADDONS_SRC / folder).is_dir():
            raise ValueError(f"Unknown addon: {key}")
        for selected in [*DEPENDENCIES.get(folder, []), folder]:
            if not (ADDONS_SRC / selected).is_dir():
                raise ValueError(f"Missing dependency for {folder}: {selected}")
            if selected not in out:
                out.append(selected)
    return out


def _ignore(_src: str, names: list[str]) -> set[str]:
    return {n for n in names if n in {".godot", "__pycache__"} or n.endswith(".import") or n.endswith(".pyc")}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dest", required=True, help="Destination addons directory (e.g., GoDotProjects/forge/Godot/addons).")
    parser.add_argument("--addons", default="all", help="Comma-separated list or 'all'.")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="Print planned operations without writing (default).")
    mode.add_argument("--apply", action="store_true", help="Perform the copy.")
    args = parser.parse_args()

    dry_run = not args.apply
    dest = Path(args.dest).resolve()
    folders = _resolve(args.addons)
    for folder in folders:
        src = ADDONS_SRC / folder
        tgt = dest / folder
        files = [
            p for p in src.rglob("*")
            if p.is_file() and ".godot" not in p.parts and "__pycache__" not in p.parts and p.suffix not in {".import", ".pyc"}
        ]
        if dry_run:
            action = "REPLACE" if tgt.exists() else "CREATE"
            print(f"[DRY-RUN] {action} {folder} ({len(files)} files) -> {tgt}")
        else:
            dest.mkdir(parents=True, exist_ok=True)
            if tgt.exists():
                shutil.rmtree(tgt)
            shutil.copytree(src, tgt, ignore=_ignore)
            print(f"[SYNCED] {folder} ({len(files)} files) -> {tgt}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
