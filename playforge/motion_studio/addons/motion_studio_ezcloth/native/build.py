"""Build the Windows extension using verified, external UE source inputs."""
from pathlib import Path
import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
GODOT_CPP = "27d9dd23c83871e0619fca5dc2cddfbfd69e926a"
SOURCE = "01-MotionStudioCloth-Source.zip"
PATCH = "0022-phasep-aos-integrate-springs-and-collision.patch"
HASHES = {
    SOURCE: "7b1eb27fc3f3b5a36582df1856e9a0ff04d0ef8176e8a2431bc0424750c0b919",
    PATCH: "af4a179b634542175161a9e308354f56a5b2ff988bf7408c42d631a2bfbdbe29",
}


def build(root):
    for name, expected in HASHES.items():
        if hashlib.sha256((root / name).read_bytes()).hexdigest() != expected:
            raise SystemExit(f"Unexpected input SHA-256: {name}")
    cpp = root / "godot-cpp"
    if not cpp.exists():
        subprocess.run(["git", "clone", "--depth", "1", "--branch", "4.5",
                        "https://github.com/godotengine/godot-cpp.git", str(cpp)], check=True)
        if git_head(cpp) != GODOT_CPP:
            subprocess.run(["git", "fetch", "--depth", "1", "origin", GODOT_CPP], cwd=cpp, check=True)
            subprocess.run(["git", "checkout", "--detach", GODOT_CPP], cwd=cpp, check=True)
    if git_head(cpp) != GODOT_CPP:
        raise SystemExit(f"Use a separate input directory with godot-cpp {GODOT_CPP}")
    # Only extract the plugin touched by 0022. The other UE modules stay outside the build.
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        # Keep git apply independent of the caller's repository and worktree.
        subprocess.run(["git", "init", "--quiet"], cwd=tmp, check=True)
        with zipfile.ZipFile(root / SOURCE) as archive:
            for name in archive.namelist():
                if name.startswith("Plugins/ProceduralCloth/"):
                    archive.extract(name, tmp)
        for flags in [["--check"], []]:
            subprocess.run(["git", "apply", *flags, str(root / PATCH)], cwd=tmp, check=True)
        env = dict(os.environ, EZCLOTH_ROOT=str(root), EZCLOTH_PATCHED=tmp)
        subprocess.run([sys.executable, "-m", "SCons", "-j6", "platform=windows",
                        "target=template_release", "arch=x86_64", f"build_profile={HERE / 'build_profile.json'}"],
                       cwd=HERE, env=env, check=True)
    output = HERE.parent / "bin"
    subprocess.run([str(output / "solver_test.exe")], check=True)
    subprocess.run([str(output / "free_sheet_test.exe")], check=True)
    subprocess.run([str(output / "ten_projection_test.exe")], check=True)
    subprocess.run([str(output / "ten_substeps_test.exe")], check=True)
    subprocess.run([str(output / "soft_volume_test.exe")], check=True)
    shutil.copyfile(HERE / "ezcloth.gdextension.in", output / "ezcloth.gdextension")
    shutil.copyfile(HERE / "ezcloth_sheet.gdextension.in", output / "ezcloth_sheet.gdextension")


def git_head(repo):
    return subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=repo, text=True).strip()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive_directory", type=Path)
    build(parser.parse_args().archive_directory.resolve())
