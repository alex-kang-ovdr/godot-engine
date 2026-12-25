"""Copy shared MotionStudio EzCloth extension binaries into an MMD project package."""

from __future__ import annotations

import argparse
import os
import shutil
from pathlib import Path


HERE = Path(__file__).resolve().parent
PROJECT_ROOT = HERE.parent
WORKTREES_ROOT = PROJECT_ROOT.parents[3]
DEFAULT_BIN_DIR = (
    WORKTREES_ROOT
    / "Godot-Refactoring-MotionStudio"
    / "playforge"
    / "motion_studio"
    / "addons"
    / "motion_studio_ezcloth"
    / "bin"
)
REQUIRED = ("ezcloth.dll", "ezcloth.wasm")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--bin-dir",
        type=Path,
        default=Path(os.environ["MOTIONSTUDIO_EZCLOTH_BIN_DIR"])
        if os.environ.get("MOTIONSTUDIO_EZCLOTH_BIN_DIR")
        else DEFAULT_BIN_DIR,
        help="MotionStudio native/web build output directory (defaults to the sibling MotionStudio worktree)",
    )
    parser.add_argument(
        "--project-root",
        type=Path,
        default=PROJECT_ROOT,
        help="MMD Godot project root to package (use a staging copy for isolated QA)",
    )
    args = parser.parse_args()
    source = args.bin_dir.resolve()
    project_root = args.project_root.resolve()
    destination = project_root / "addons" / "playforge_material_mmd" / "bin"

    missing = [name for name in REQUIRED if not (source / name).is_file()]
    if missing:
        parser.error(f"missing shared extension binaries in {source}: {', '.join(missing)}")
    if not (project_root / "project.godot").is_file():
        parser.error(f"not a Godot project root: {project_root}")
    extension = project_root / "addons" / "playforge_material_mmd" / "playforge_material_mmd.gdextension"
    if not extension.is_file():
        parser.error(f"missing extension registration file: {extension}")

    destination.mkdir(parents=True, exist_ok=True)
    for name in REQUIRED:
        shutil.copy2(source / name, destination / name)
    print(f"Synced shared EzCloth binaries from {source} to {destination}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
