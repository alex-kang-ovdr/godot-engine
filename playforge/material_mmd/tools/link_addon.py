"""Link forge/Godot/addons/playforge_material_mmd into Godot-Material-MMD/addons/."""
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
SRC = HERE.parent.parent / "Godot" / "addons" / "playforge_material_mmd"
DST = HERE / "addons" / "playforge_material_mmd"


def main():
    if not SRC.is_dir():
        sys.exit(f"Missing addon source: {SRC}")
    DST.parent.mkdir(parents=True, exist_ok=True)
    if DST.exists() or DST.is_symlink():
        print(f"Already linked: {DST}")
        return
    if os.name == "nt":
        subprocess.run(["cmd", "/c", "mklink", "/J", str(DST), str(SRC)], check=True)
    else:
        os.symlink(SRC, DST)
    print(f"Linked {DST} -> {SRC}")


if __name__ == "__main__":
    main()
