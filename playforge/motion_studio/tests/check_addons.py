"""Run the preview from isolated copies with each subset of installed add-ons."""
import itertools
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
NAMES = {"nm": "NM", "kawaii": "Kawaii", "ezcloth": "EzCloth"}
IDS = tuple(key for key in NAMES if (ROOT / "addons" / ("motion_studio_" + key) / "plugin.cfg").is_file())
HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)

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
        if not FileAccess.file_exists("res://addons/" + addon + "/plugin.cfg"):
            continue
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
            creationflags=HIDDEN, timeout=40, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="replace"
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
        # Run the real default configuration with no ezCloth folder. Other
        # combinations explicitly register just the copied providers.
        if enabled != ("nm", "kawaii"):
            autoloads = [
                f'MotionStudio{NAMES[key]}="*res://addons/motion_studio_{key}/provider.gd"'
                for key in enabled
            ]
            lines = []
            for line in config.splitlines():
                if line.startswith('MotionStudio') and '="*res://addons/motion_studio_' in line:
                    continue
                if line.startswith("enabled=PackedStringArray("):
                    line = "enabled=PackedStringArray(" + ", ".join(paths) + ")"
                lines.append(line)
                if line == "[autoload]":
                    lines.extend(autoloads)
            config = "\n".join(lines) + "\n"
        (path / "project.godot").write_text(config, encoding="utf-8")
        result = subprocess.run(
            [godot, "--headless", "--path", temp, "--script", "res://tests/smoke.gd",
             "--", str(rig), ",".join(enabled)], creationflags=HIDDEN, timeout=30, stdout=subprocess.PIPE,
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
