#!/usr/bin/env python3
"""Run the actual EditorUndoRedoManager harness in a disposable Godot project.

The user's editor, project settings and undo history are never modified.
Usage: python3 tests/run_editor_undo.py [--godot /path/to/godot]
"""
from __future__ import annotations

import argparse
import pathlib
import shutil
import subprocess
import tempfile


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=shutil.which("godot") or "/usr/local/bin/godot")
    args = parser.parse_args()
    source = pathlib.Path(__file__).resolve().parents[1]
    with tempfile.TemporaryDirectory(prefix="playforge_editor_undo_") as directory:
        target = pathlib.Path(directory)
        addon = target / "addons/playforge_motion"
        addon.mkdir(parents=True)
        dependencies = [
            "controller.gd",
            "io/motion_io.gd",
            "io/session_precision.gd",
            "resources/default_document.json",
        ]
        source_addon = source / "addons/playforge_motion"
        dependencies += [str(path.relative_to(source_addon)) for path in (source_addon / "core").glob("*.gd")]
        for relative in dependencies:
            destination = addon / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source / "addons/playforge_motion" / relative, destination)
        (target / "samples").mkdir()
        shutil.copy2(source / "samples/Web_v4_Review_Session.json", target / "samples")
        shutil.copytree(source / "tests/editor_undo", target / "addons/native_undo_harness")
        (target / "validation_scene.tscn").write_text(
            '[gd_scene format=3]\n\n[node name="UnrelatedOpenScene" type="Node3D"]\n',
            encoding="utf-8",
        )
        (target / "project.godot").write_text(
            'config_version=5\n'
            '[application]\nconfig/name="PlayForge Native Undo Validation"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
            '[editor_plugins]\nenabled=PackedStringArray("res://addons/native_undo_harness/plugin.cfg")\n',
            encoding="utf-8",
        )
        result = subprocess.run(
            [args.godot, "--headless", "--editor", "--path", str(target)],
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            timeout=90,
            check=False,
        )
        print(result.stdout, end="")
        if "EDITOR UNDO RESULT:" not in result.stdout:
            return 1
        if "SCRIPT ERROR" in result.stdout or "ERROR:" in result.stdout:
            return 1
        return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
