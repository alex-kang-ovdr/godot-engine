"""Run the material deformation contract in an isolated Godot project."""
import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
ADDON = Path("addons/playforge_material_deform")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default="godot", help="Godot executable or console binary")
    args = parser.parse_args()
    engine = shutil.which(args.godot)
    if not engine:
        parser.error(f"Godot executable not found: {args.godot}")

    with tempfile.TemporaryDirectory(prefix="playforge-deform-") as directory:
        project = Path(directory)
        shutil.copytree(HERE.parents[1] / ADDON, project / ADDON)
        for fixture in ("test_deform.gd", "all_modules.gdshader"):
            shutil.copyfile(HERE / fixture, project / fixture)
        (project / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/name="Deform contract tests"\n',
            encoding="utf-8",
        )
        command = [
            str(Path(engine).resolve()), "--headless", "--path", directory,
            "--log-file", str(project / "godot.log"), "--script", "res://test_deform.gd",
        ]
        try:
            result = subprocess.run(
                command, cwd=project, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                encoding="utf-8", errors="replace", timeout=60,
                creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0,
            )
        except subprocess.TimeoutExpired as error:
            print((error.stdout or b"").decode("utf-8", errors="replace"))
            raise SystemExit("Godot exceeded the 60 second test timeout") from error
        print(result.stdout, end="")
        # Shader and script errors can leave the engine exit status at zero.
        if (result.returncode or "DEFORM TESTS PASSED" not in result.stdout
                or re.search(r"\b(?:ERROR|WARNING):", result.stdout)):
            raise SystemExit("Godot deformation contract failed")


if __name__ == "__main__":
    main()
