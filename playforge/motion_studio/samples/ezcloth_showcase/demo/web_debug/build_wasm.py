"""Build the same two GDExtensions for Godot's single-threaded Web template."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

from build_web import WEB_DEBUG_DIR, OUT_ROOT


def build():
    root = Path(os.environ["EZCLOTH_ROOT"]).resolve()
    patched = Path(os.environ.get("EZCLOTH_PATCHED", root / "phaseP")).resolve()
    bt = patched / "Plugins/ProceduralCloth/Source/ProceduralCloth/Public/btCloth"
    work = OUT_ROOT.resolve() / "web-native"
    if not (bt / "btClothSolver.h").is_file():
        raise FileNotFoundError(bt)
    if not shutil.which("em++"):
        raise RuntimeError("Activate the Emscripten SDK before building the web solver")
    # Keep the bindings, generated headers and build cache separate from Windows.
    cpp = work / "godot-cpp"
    cpp.mkdir(parents=True, exist_ok=True)
    for name in ["include", "src", "gdextension", "tools", "misc"]:
        shutil.copytree(root / "godot-cpp" / name, cpp / name, dirs_exist_ok=True,
                        ignore=shutil.ignore_patterns("*.obj", "*.o", "__pycache__"))
    for name in ["SConstruct", "binding_generator.py", "build_profile.py", "doc_source_generator.py"]:
        shutil.copy2(root / "godot-cpp" / name, cpp / name)
    src = WEB_DEBUG_DIR.parents[1] / "addons" / "motion_studio_ezcloth" / "native"
    (work / "native").mkdir(exist_ok=True)
    for file in [*src.glob("*.hpp"), src / "extension.cpp", src / "free_sheet_extension.cpp"]:
        shutil.copy2(file, work / "native" / file.name)
    shutil.copy2(WEB_DEBUG_DIR / "SConstruct.web", work / "SConstruct")
    profile = work / "profile.json"
    profile.write_text(json.dumps({"enabled_classes": ["RefCounted", "OS", "Mutex"]}), encoding="utf-8")
    subprocess.run([sys.executable, "-m", "SCons", "platform=web", "target=template_release",
                    "api_version=" + os.getenv("EZCLOTH_GODOT_API", "4.7"), "threads=no", "lto=none", "arch=wasm32", f"build_profile={profile.as_posix()}",
                    "-j", os.getenv("EZCLOTH_JOBS", "6")], cwd=work, check=True,
                   env={**os.environ, "EZCLOTH_BT": bt.as_posix()})

    # Consumers such as MMD package this same build from the addon bin directory.
    output = src.parent / "bin"
    output.mkdir(exist_ok=True)
    for name in ("ezcloth.wasm", "ezcloth_sheet.wasm"):
        shutil.copy2(work / name, output / name)


if __name__ == "__main__":
    build()
