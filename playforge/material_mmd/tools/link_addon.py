"""Verify or link playforge_material_mmd inside playforge/material_mmd/addons/."""
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
DST = HERE / "addons" / "playforge_material_mmd"
LEGACY_SRC = HERE.parent.parent / "Godot" / "addons" / "playforge_material_mmd"


def main():
    if (DST / "plugin.cfg").is_file():
        print(f"Addon already in-tree: {DST}")
        return
    if not LEGACY_SRC.is_dir():
        sys.exit(f"Missing addon source: {DST} (legacy fallback not found: {LEGACY_SRC})")
    DST.parent.mkdir(parents=True, exist_ok=True)
    if os.name == "nt":
        subprocess.run(["cmd", "/c", "mklink", "/J", str(DST), str(LEGACY_SRC)], check=True)
    else:
        os.symlink(LEGACY_SRC, DST)
    print(f"Linked {DST} -> {LEGACY_SRC}")


if __name__ == "__main__":
    main()
