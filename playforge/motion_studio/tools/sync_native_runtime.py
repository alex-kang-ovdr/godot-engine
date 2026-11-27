#!/usr/bin/env python3
"""Optional helper to sync the built C++ GDExtension accelerator into
playforge/motion_studio/addons/playforge_motion/bin/ (gitignored).
Motion Studio runs cleanly without this (GDScript WorkerThreadPool fallback);
when present on Windows x64 debug, CrowdEvaluator & PoseClip automatically use C++ 8T."""
from __future__ import annotations

import argparse
import shutil
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
MOTION_ROOT = SCRIPT_DIR.parent
TARGET_BIN = MOTION_ROOT / "addons" / "playforge_motion" / "bin"

DESCRIPTOR = """[configuration]
entry_symbol = "animation_studio_pose_sampler_library_init"
compatibility_minimum = "4.7"

[libraries]
windows.debug.x86_64 = "res://addons/playforge_motion/bin/animation_studio_pose_sampler.windows.template_debug.x86_64.dll"
"""


def find_source_dll(explicit: str | None) -> Path | None:
    candidates: list[Path] = []
    if explicit:
        candidates.append(Path(explicit))
    repo_root = MOTION_ROOT.parent.parent
    candidates.extend([
        repo_root / "playforge" / "animation_studio" / "addons" / "animation_studio" / "bin" / "animation_studio_pose_sampler.windows.template_debug.x86_64.dll",
        repo_root.parent / "Forge-Refactoring-AnimationStudio" / "playforge" / "animation_studio" / "addons" / "animation_studio" / "bin" / "animation_studio_pose_sampler.windows.template_debug.x86_64.dll",
    ])
    for c in candidates:
        if c.is_file():
            return c
    return None


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--dll", help="Explicit path to animation_studio_pose_sampler.windows.template_debug.x86_64.dll")
    args = parser.parse_args()
    src = find_source_dll(args.dll)
    if src is None:
        print("Native C++ DLL not found; Motion Studio will use GDScript WorkerThreadPool fallback.")
        return 1
    TARGET_BIN.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, TARGET_BIN / src.name)
    (TARGET_BIN / "animation_studio_pose_sampler.gdextension").write_text(DESCRIPTOR, encoding="utf-8", newline="\n")
    (TARGET_BIN / ".gdignore").write_text("", encoding="utf-8", newline="\n")
    print(f"Synced native runtime GDExtension from {src} -> {TARGET_BIN}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
