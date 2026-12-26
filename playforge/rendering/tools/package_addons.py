#!/usr/bin/env python3
"""Package PlayForge Material addons into 6 standalone ZIPs + 1 combined Suite ZIP,
and optionally verify all 7 packages in isolated blank Godot 4.7.2 sandboxes.
"""
from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADDONS_DIR = ROOT / "addons"
TESTS_DIR = ROOT / "tests"
DIST_DIR = ROOT / "dist"
RESULTS_DIR = ROOT / "results" / "package_verify"
VERSION = "1.0.0"

ADDONS = [
    ("yebis", ["playforge_material_yebis"], f"PlayForgeMaterial-Yebis-{VERSION}.zip", ["tests/yebis/test_yebis_contracts.gd"]),
    ("npr", ["playforge_material_npr"], f"PlayForgeMaterial-NPR-{VERSION}.zip", ["tests/npr/test_npr_standalone.gd"]),
    ("fortlab", ["playforge_material_fortlab"], f"PlayForgeMaterial-FortLab-{VERSION}.zip", ["tests/fortlab/test_fortlab_standalone.gd"]),
    (
        "unreal",
        ["playforge_material_unreal", "playforge_material_deform"],
        f"PlayForgeMaterial-Unreal-{VERSION}.zip",
        [
            "tests/unreal/studio_test.gd",
            "tests/unreal/manifest_test.gd",
            "tests/unreal/binder_test.gd",
            "tests/unreal/tear_test.gd",
        ],
    ),
    ("studio", ["playforge_material_studio"], f"PlayForgeMaterial-Studio-{VERSION}.zip", ["tests/studio/test_studio_bridge.gd"]),
    ("deform", ["playforge_material_deform"], f"PlayForgeMaterial-Deform-{VERSION}.zip", ["tests/deform/test_deform.gd"]),
]
SUITE_ZIP = f"PlayForgeMaterial-Suite-{VERSION}.zip"

BAD_LOG_RE = re.compile(r"SCRIPT ERROR|SHADER ERROR|ERROR:|WARNING:|failed|FAIL:")
# Known Godot 4.7.2 engine bug when ResourceImporterShaderFile imports raw .glsl files on worker threads in headless mode.
KNOWN_GODOT_HEADLESS_GLSL_IMPORT_RE = re.compile(
    r"ShaderFile: The function `is_visible_in_tree\(\)`|Attempting to parent and popup a dialog that already has a parent\."
)


def _run_hidden(command, **kwargs):
    return subprocess.run(command, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), **kwargs)


def _should_skip(path: Path) -> bool:
    if path.suffix in {".import"}:
        return True
    parts = set(path.parts)
    if ".godot" in parts or "__pycache__" in parts:
        return True
    return False


def build_zip(zip_path: Path, folders: list[str]) -> int:
    zip_path.parent.mkdir(parents=True, exist_ok=True)
    if zip_path.exists():
        zip_path.unlink()
    count = 0
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for folder in folders:
            src_dir = ADDONS_DIR / folder
            if not src_dir.is_dir():
                raise FileNotFoundError(f"Missing addon folder: {src_dir}")
            for file_path in sorted(p for p in src_dir.rglob("*") if p.is_file()):
                if _should_skip(file_path):
                    continue
                arcname = file_path.relative_to(ROOT).as_posix()
                zf.write(file_path, arcname)
                count += 1
    return count


def _check_log(log_path: Path, allow_known_glsl_import: bool = False) -> list[str]:
    if not log_path.is_file():
        return [f"Missing log: {log_path}"]
    hits: list[str] = []
    for line in log_path.read_text(encoding="utf-8", errors="replace").splitlines():
        if not BAD_LOG_RE.search(line):
            continue
        if allow_known_glsl_import and KNOWN_GODOT_HEADLESS_GLSL_IMPORT_RE.search(line):
            continue
        hits.append(line)
    return hits


def _write_project(sandbox: Path, title: str, enabled_folders: list[str]) -> None:
    enabled = ", ".join(f'"res://addons/{f}/plugin.cfg"' for f in enabled_folders if (sandbox / "addons" / f / "plugin.cfg").is_file())
    content = (
        "config_version=5\n\n"
        "[application]\n"
        f'config/name="{title}"\n'
        'config/features=PackedStringArray("4.7", "GL Compatibility")\n\n'
        "[editor_plugins]\n"
        f"enabled=PackedStringArray({enabled})\n\n"
        "[rendering]\n"
        'renderer/rendering_method="gl_compatibility"\n'
    )
    (sandbox / "project.godot").write_text(content, encoding="utf-8")


def verify_package(godot: str, label: str, zip_path: Path, folders: list[str], test_scripts: list[str], glb_dir: str | None, paragon_dir: str | None) -> bool:
    sandbox = RESULTS_DIR / label
    if sandbox.exists():
        shutil.rmtree(sandbox)
    sandbox.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(zip_path, "r") as zf:
        zf.extractall(sandbox)
    _write_project(sandbox, f"Verify {label}", folders)

    # Copy only the needed test subdirs.
    for rel in test_scripts:
        sub = Path(rel).parts[1]
        src_sub = TESTS_DIR / sub
        if sub == "deform" and not src_sub.is_dir():
            src_sub = (ADDONS_DIR / "playforge_material_deform").resolve().parents[1] / "tests/deform"
        dst_sub = sandbox / "tests" / sub
        if src_sub.is_dir() and not dst_sub.exists():
            dst_sub.parent.mkdir(parents=True, exist_ok=True)
            shutil.copytree(src_sub, dst_sub)

    has_glsl = any(p.suffix == ".glsl" for p in (sandbox / "addons").rglob("*"))
    imp1_log = sandbox / "import1.log"
    p1 = _run_hidden([godot, "--headless", "--import", "--path", str(sandbox), "--log-file", str(imp1_log)], capture_output=True, text=True)
    imp1_bad = _check_log(imp1_log, allow_known_glsl_import=has_glsl)
    if p1.returncode != 0 or imp1_bad:
        print(f"FAIL [{label}] import1 rc={p1.returncode} bad={imp1_bad[:5]}", file=sys.stderr)
        return False

    if has_glsl:
        imp2_log = sandbox / "import2.log"
        p2 = _run_hidden([godot, "--headless", "--import", "--path", str(sandbox), "--log-file", str(imp2_log)], capture_output=True, text=True)
        imp2_bad = _check_log(imp2_log, allow_known_glsl_import=False)
        if p2.returncode != 0 or imp2_bad:
            print(f"FAIL [{label}] import2 rc={p2.returncode} bad={imp2_bad[:5]}", file=sys.stderr)
            return False

    scripts_to_run = list(test_scripts)
    if glb_dir and ("unreal" in label or label == "suite"):
        if Path(glb_dir).is_dir():
            scripts_to_run.append("tests/unreal/glb_test.gd")

    for rel in scripts_to_run:
        tlog = sandbox / f"{Path(rel).stem}.log"
        cmd = [godot, "--headless", "--path", str(sandbox), "--log-file", str(tlog), "--script", f"res://{rel}"]
        if rel.endswith("glb_test.gd") and glb_dir:
            cmd.extend(["--", glb_dir])
        elif rel.endswith("manifest_test.gd") and paragon_dir and Path(paragon_dir).is_dir():
            cmd.extend(["--", paragon_dir])
        pt = _run_hidden(cmd, capture_output=True, text=True)
        tbad = _check_log(tlog, allow_known_glsl_import=False)
        if pt.returncode != 0 or tbad:
            print(f"FAIL [{label}] {rel} rc={pt.returncode} bad={tbad[:5]}", file=sys.stderr)
            return False

    print(f"PASS [{label}] zip={zip_path.name} tests={len(scripts_to_run)} glsl_second_import={'ok' if has_glsl else 'n/a'}")
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verify", action="store_true", help="Verify all 7 ZIPs in isolated blank Godot sandboxes.")
    parser.add_argument("--godot", default="godot", help="Path to Godot 4.7.2 console executable.")
    parser.add_argument("--glb-dir", default="", help="Optional folder containing eve.glb and tachy.glb for glb_test.gd.")
    parser.add_argument("--paragon-dir", default="", help="Optional folder containing Paragon character texture folders for manifest_test.gd.")
    args = parser.parse_args()

    built: list[tuple[str, Path, list[str], list[str]]] = []
    all_folders: list[str] = []
    all_tests: list[str] = []
    for key, folders, zip_name, tests in ADDONS:
        zpath = DIST_DIR / zip_name
        cnt = build_zip(zpath, folders)
        print(f"PACK {zip_name} files={cnt} bytes={zpath.stat().st_size}")
        built.append((key, zpath, folders, tests))
        for folder in folders:
            if folder not in all_folders:
                all_folders.append(folder)
        all_tests.extend(tests)

    suite_path = DIST_DIR / SUITE_ZIP
    scnt = build_zip(suite_path, all_folders)
    print(f"PACK {SUITE_ZIP} files={scnt} bytes={suite_path.stat().st_size}")
    built.append(("suite", suite_path, all_folders, all_tests))

    if not args.verify:
        return 0

    glb_dir = args.glb_dir.strip() or None
    paragon_dir = args.paragon_dir.strip() or None
    ok = True
    for label, zpath, folders, tests in built:
        if not verify_package(args.godot, label, zpath, folders, tests, glb_dir, paragon_dir):
            ok = False
    if not ok:
        return 1
    print("ALL_PACKAGES_VERIFIED 7/7")
    return 0


if __name__ == "__main__":
    sys.exit(main())
