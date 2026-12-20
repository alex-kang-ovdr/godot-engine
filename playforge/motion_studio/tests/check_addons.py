"""Run the preview from isolated copies with each subset of installed add-ons."""
import itertools
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
IDS = ("nm", "kawaii", "ezcloth")

def check_editor(godot):
    # Install a temporary editor-only driver to exercise real add-on callbacks.
    with tempfile.TemporaryDirectory(prefix="motion-editor-") as temp:
        path = pathlib.Path(temp)
        shutil.copytree(ROOT / "addons", path / "addons")
        driver = path / "addons/verify_registration"
        driver.mkdir()
        (driver / "plugin.cfg").write_text(
            '[plugin]\nname="Verify"\nauthor="Test"\nversion="1"\ndescription="Test"\nscript="plugin.gd"\n',
            encoding="utf-8",
        )
        (driver / "plugin.gd").write_text('''@tool
extends EditorPlugin

func _enter_tree() -> void:
    call_deferred("check")

func check() -> void:
    await get_tree().create_timer(0.35).timeout
    while EditorInterface.get_resource_filesystem().is_scanning():
        await get_tree().process_frame
    for suffix in ["NM", "Kawaii", "EzCloth"]:
        var addon: String = "motion_studio_" + suffix.to_lower()
        var key: String = "autoload/MotionStudio" + suffix
        for on in [true, false, true]:
            EditorInterface.set_plugin_enabled(addon, on)
            var expected: String = "res://addons/" + addon + "/provider.gd" if on else ""
            var source: String = ProjectSettings.get_setting(key, "")
            if ResourceUID.ensure_path(source.trim_prefix("*")) != expected:
                push_error("Registration failed: " + addon)
                return
    print("PASS editor registration")
''', encoding="utf-8")
        (path / "project.godot").write_text(
            'config_version=5\n[editor_plugins]\nenabled=PackedStringArray("res://addons/verify_registration/plugin.cfg")\n',
            encoding="utf-8",
        )
        result = subprocess.run(
            [godot, "--headless", "--editor", "--path", temp, "--quit-after", "300"],
            timeout=40, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="replace"
        )
        if result.returncode or "ERROR:" in result.stdout or "PASS editor registration" not in result.stdout:
            print(result.stdout)
            raise SystemExit(1)
        print("PASS editor registration")


def run(godot, rig, enabled):
    with tempfile.TemporaryDirectory(prefix="motion-addons-") as temp:
        path = pathlib.Path(temp)
        for folder in ("core", "studio", "tests"):
            shutil.copytree(ROOT / folder, path / folder)
        paths = []
        for key in enabled:
            addon = "addons/motion_studio_" + key
            shutil.copytree(ROOT / addon, path / addon)
            paths.append('"res://' + addon + '/plugin.cfg"')
        config = (ROOT / "project.godot").read_text(encoding="utf-8")
        lines = []
        for line in config.splitlines():
            if line.startswith("enabled=PackedStringArray("):
                line = "enabled=PackedStringArray(" + ", ".join(paths) + ")"
            if '="*res://addons/' in line and not any(
                "motion_studio_" + key + "/" in line for key in enabled
            ):
                continue
            lines.append(line)
        (path / "project.godot").write_text("\n".join(lines) + "\n", encoding="utf-8")
        result = subprocess.run(
            [godot, "--headless", "--path", temp, "--script", "res://tests/smoke.gd",
             "--", str(rig), ",".join(enabled)], timeout=30, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, encoding="utf-8", errors="replace"
        )
        print(result.stdout.strip())
        if result.returncode or "ERROR:" in result.stdout or "PASS addons=" not in result.stdout:
            raise SystemExit(1)


if __name__ == "__main__":
    check_editor(sys.argv[1])
    for size in range(len(IDS) + 1):
        for subset in itertools.combinations(IDS, size):
            run(sys.argv[1], pathlib.Path(sys.argv[2]).resolve(), subset)
