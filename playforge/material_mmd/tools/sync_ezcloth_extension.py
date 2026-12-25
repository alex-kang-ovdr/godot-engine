"""Copy shared MotionStudio EzCloth extension binaries into the MMD project package."""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
from pathlib import Path


HERE = Path(__file__).resolve().parent
PROJECT_ROOT = HERE.parent
PLAYFORGE_ROOT = PROJECT_ROOT.parent
DEFAULT_BIN_DIR = (
    PLAYFORGE_ROOT
    / "motion_studio"
    / "addons"
    / "motion_studio_ezcloth"
    / "bin"
)
REQUIRED = ("ezcloth.dll", "ezcloth.wasm")


def _sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--bin-dir",
        type=Path,
        default=Path(os.environ["MOTIONSTUDIO_EZCLOTH_BIN_DIR"])
        if os.environ.get("MOTIONSTUDIO_EZCLOTH_BIN_DIR")
        else DEFAULT_BIN_DIR,
        help="Shared MotionStudio EzCloth native/web build directory (defaults to ../motion_studio/addons/motion_studio_ezcloth/bin)",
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
        src = source / name
        dst = destination / name
        shutil.copy2(src, dst)
        print(f"Synced {name}: sha256={_sha256(dst)} size={dst.stat().st_size}")
    print(f"Synced shared EzCloth binaries from {source} to {destination}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
