"""Package only runnable source files. Validate the extracted add-on in a blank project."""
import argparse
import os
from run_gpu import run as isolated_run
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(__file__).resolve().parents[1]
out = root / "results"
out.mkdir(exist_ok=True)
parser = argparse.ArgumentParser()
parser.add_argument("godot", type=Path)
args = parser.parse_args()


def package(name, dirs, files):
    source = [root / name for name in files]
    for folder in dirs:
        source.extend(p for p in (root / folder).rglob("*")
                      if p.suffix in {".md", ".gd", ".gdshader", ".gdshaderinc", ".tscn"})
    with ZipFile(out / name, "w", compression=ZIP_DEFLATED) as archive:
        for path in sorted(source):
            if path.name == "project.godot":
                archive.writestr("project.godot", path.read_text(encoding="utf-8").replace(
                    "res://demo/material_lab_poc.tscn", "res://demo/gallery.tscn"))
            else:
                archive.write(path, path.relative_to(root))
    return out / name


def run(folder, script, marker, headless=False):
    command = [str(args.godot.resolve()), "--path", str(folder), "--quit-after", "150",
               "--script", script, "--headless" if headless else "--windowed"]
    if not headless and os.name == "nt":
        output = isolated_run(folder, args.godot, script, timeout=90)
        if marker not in output:
            raise RuntimeError(output[-1500:])
        (out / ("package-" + Path(script).stem + ".log")).write_text(output, encoding="utf-8")
        print(marker)
        return
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
                            timeout=90, encoding="utf-8", errors="replace")
    (out / ("package-" + Path(script).stem + ".log")).write_text(result.stdout, encoding="utf-8")
    if result.returncode or marker not in result.stdout or any(x in result.stdout for x in ("ERROR", "WARNING")):
        raise SystemExit(result.stdout[-1500:])
    print(marker)


for standalone in (True, False):
    if standalone:
        package_path = package("MaterialLab-Addon.zip", ["addons/playforge_material_lab"], [])
    else:
        package_path = package("MaterialLab-Gallery.zip", ["addons/playforge_material_lab", "demo", "samples", "shaders"],
                               ["project.godot", "README.md", "tests/navigation.gd", "tests/legacy.gd"])
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        with ZipFile(package_path) as archive:
            archive.extractall(folder)
        if standalone:
            (folder / "project.godot").write_text("config_version=5\n")
            (folder / "standalone.gd").write_bytes((root / "tests/standalone.gd").read_bytes())
            run(folder, "standalone.gd", "STANDALONE_OK 27", True)
        else:
            (folder / "results").mkdir()
            run(folder, "tests/navigation.gd", "NAVIGATION_OK")
            run(folder, "tests/legacy.gd", "LEGACY_OK 10")
    print(package_path.name, package_path.stat().st_size)
