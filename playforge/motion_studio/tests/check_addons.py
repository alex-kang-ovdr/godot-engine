"""Verify MotionStudio Core + optional extension add-ons (`motion_studio_nm`,
`motion_studio_kawaii`, `motion_studio_ezcloth`) in isolated temp projects:
  1. EditorPlugin enable -> disable -> enable autoload registration round trip.
  2. All 2^3 = 8 subsets of installed extension add-ons on top of Core:
     - Zero ERROR: lines in Godot output.
     - Exact discovered provider IDs in priority order (nm 10 < kawaii 20 < ezcloth 30).
     - Lossless v6 modifier round trip (`KawaiiPhysics`, `EzCloth.StaticMesh`, `NM.Protect`)
       across every combination, including Core-only (0 extensions).

Usage:
  python tests/check_addons.py [godot_console_exe]
"""
from __future__ import annotations

import itertools
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
DEFAULT_GODOT = ROOT / "engine" / "Godot_v4.8-stable_win64_console.exe"
NAMES = {"nm": "NM", "kawaii": "Kawaii", "ezcloth": "EzCloth"}
IDS = tuple(key for key in NAMES if (ROOT / "addons" / ("motion_studio_" + key) / "plugin.cfg").is_file())
HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)

SMOKE_GDSCRIPT = r'''extends SceneTree

const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const CoreCodec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var expected_raw := args[0] if not args.is_empty() else ""
	var expected: Array[String] = []
	for tok in expected_raw.split(","):
		var s := tok.strip_edges()
		if s != "":
			expected.append(s)

	var providers := ExtRegistry.discover_scene_providers(self)
	var actual: Array[String] = []
	for p in providers:
		actual.append(str(p.get("id", "")))
	if actual != expected:
		printerr("ERROR: Provider mismatch expected=%s actual=%s" % [str(expected), str(actual)])
		quit(1)
		return

	# Verify priority ordering (nm 10 < kawaii 20 < ezcloth 30)
	var prev_prio := -999999
	for p in providers:
		var pr := int(p.get("priority", 100))
		if pr < prev_prio:
			printerr("ERROR: Priority order violated: %s" % str(providers))
			quit(1)
			return
		prev_prio = pr

	# Lossless v6 round-trip across ALL 8 combinations (even Core-only with 0 extensions)
	var doc := {
		"id": "matrix_test",
		"kind": "Modifiers",
		"version": 6,
		"order": ["protect", "hair", "cloth"],
		"modifiers": {
			"protect": {
				"type": "NM.Protect",
				"version": 1,
				"name": "Protect",
				"enabled": true,
				"alpha": 1.0,
				"rootBone": "UpperTorso02",
				"parameters": {"stiffness": 30, "damping": 2, "maxTorque": 15, "fallSpeed": 150},
				"states": ["React"],
			},
			"hair": {
				"name": "Hair",
				"enabled": true,
				"alpha": 1.0,
				"rootBone": "Hair01",
				"damping": 0.1,
				"stiffness": 0.05,
			},
			"cloth": {
				"type": "EzCloth.StaticMesh",
				"version": 1,
				"name": "Cape",
				"enabled": true,
				"alpha": 1.0,
				"rootBone": "Spine02",
			},
		},
	}
	var known := {"Idle": true, "React": true}
	var parsed := CoreCodec.parse_document(doc, known)
	if not parsed.ok:
		printerr("ERROR: CoreCodec parse failed: %s" % str(parsed.error))
		quit(1)
		return
	var saved := CoreCodec.to_ue_v6_document(parsed.modifiers, parsed.id, parsed.passthrough, parsed.order)
	if saved.order != doc.order:
		printerr("ERROR: order lost expected=%s actual=%s" % [str(doc.order), str(saved.order)])
		quit(1)
		return
	for k in ["protect", "hair", "cloth"]:
		if not saved.modifiers.has(k):
			printerr("ERROR: modifier '%s' lost on round trip" % k)
			quit(1)
			return
	if saved.modifiers.protect != doc.modifiers.protect or saved.modifiers.cloth != doc.modifiers.cloth:
		printerr("ERROR: passthrough record mutated on round trip")
		quit(1)
		return
	var expect_kawaii_norm := expected.has("kawaii")
	if expect_kawaii_norm and parsed.modifiers.size() != 1:
		printerr("ERROR: expected Kawaii record normalized when kawaii addon active")
		quit(1)
		return
	if (not expect_kawaii_norm) and parsed.modifiers.size() != 0:
		printerr("ERROR: expected Kawaii record in passthrough when kawaii addon absent")
		quit(1)
		return
	if (not expect_kawaii_norm) and saved.modifiers.hair != doc.modifiers.hair:
		printerr("ERROR: Kawaii record mutated while kawaii addon absent")
		quit(1)
		return

	print("PASS addons=%s" % ",".join(actual))
	quit(0)
'''


def _ignore_local(_dir: str, names: list[str]) -> set[str]:
    return {n for n in names if n.endswith(".uid") or n == "__pycache__" or n == ".godot"}


def check_editor(godot: str) -> None:
    with tempfile.TemporaryDirectory(prefix="ms-editor-") as temp:
        path = pathlib.Path(temp)
        shutil.copytree(ROOT / "addons", path / "addons", ignore=_ignore_local)
        driver = path / "addons" / "verify_registration"
        driver.mkdir()
        (driver / "plugin.cfg").write_text(
            '[plugin]\nname="Verify"\nauthor="Test"\nversion="1"\ndescription="Test"\nscript="plugin.gd"\n',
            encoding="utf-8",
        )
        (driver / "plugin.gd").write_text('''@tool
extends EditorPlugin

func _enter_tree() -> void:
\tcall_deferred("check")

func check() -> void:
\tawait get_tree().create_timer(0.35).timeout
\twhile EditorInterface.get_resource_filesystem().is_scanning():
\t\tawait get_tree().process_frame
\tfor suffix in ["NM", "Kawaii", "EzCloth"]:
\t\tvar addon: String = "motion_studio_" + suffix.to_lower()
\t\tif not FileAccess.file_exists("res://addons/" + addon + "/plugin.cfg"):
\t\t\tcontinue
\t\tvar key: String = "autoload/MotionStudio" + suffix
\t\tfor on in [true, false, true]:
\t\t\tEditorInterface.set_plugin_enabled(addon, on)
\t\t\tvar expected: String = "res://addons/" + addon + "/provider.gd" if on else ""
\t\t\tvar source: String = ProjectSettings.get_setting(key, "")
\t\t\tif ResourceUID.ensure_path(source.trim_prefix("*")) != expected:
\t\t\t\tpush_error("Registration failed: " + addon + " on=" + str(on) + " got=" + source)
\t\t\t\treturn
\tprint("PASS editor registration")
''', encoding="utf-8")
        (path / "project.godot").write_text(
            'config_version=5\n[application]\nconfig/features=PackedStringArray("4.8")\n'
            '[editor_plugins]\nenabled=PackedStringArray("res://addons/motion_studio/plugin.cfg", "res://addons/verify_registration/plugin.cfg")\n',
            encoding="utf-8",
        )
        result = subprocess.run(
            [godot, "--headless", "--editor", "--path", temp, "--quit-after", "300"],
            creationflags=HIDDEN, timeout=90, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            encoding="utf-8", errors="replace",
        )
        if result.returncode or "ERROR:" in result.stdout or "PASS editor registration" not in result.stdout:
            print(result.stdout)
            raise SystemExit(1)
        print("PASS editor registration")


def run_subset(godot: str, enabled: tuple[str, ...]) -> None:
    with tempfile.TemporaryDirectory(prefix="ms-addons-") as temp:
        path = pathlib.Path(temp)
        shutil.copytree(ROOT / "addons" / "motion_studio", path / "addons" / "motion_studio", ignore=_ignore_local)
        enabled_plugins = ['"res://addons/motion_studio/plugin.cfg"']
        autoloads = []
        for key in enabled:
            addon = "motion_studio_" + key
            shutil.copytree(ROOT / "addons" / addon, path / "addons" / addon, ignore=_ignore_local)
            enabled_plugins.append(f'"res://addons/{addon}/plugin.cfg"')
            autoloads.append(f'MotionStudio{NAMES[key]}="*res://addons/{addon}/provider.gd"')
        (path / "smoke.gd").write_text(SMOKE_GDSCRIPT, encoding="utf-8")
        cfg = [
            "config_version=5",
            "[application]",
            'config/features=PackedStringArray("4.8")',
        ]
        if autoloads:
            cfg.append("[autoload]")
            cfg.extend(autoloads)
        cfg.extend([
            "[editor_plugins]",
            "enabled=PackedStringArray(" + ", ".join(enabled_plugins) + ")",
        ])
        (path / "project.godot").write_text("\n".join(cfg) + "\n", encoding="utf-8")
        # Build script class cache once per temp project before running smoke.gd
        imp = subprocess.run(
            [godot, "--headless", "--path", temp, "--import", "--quit"],
            creationflags=HIDDEN, timeout=60, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            encoding="utf-8", errors="replace",
        )
        if imp.returncode or "ERROR:" in imp.stdout:
            print(f"IMPORT FAILED for {enabled}:\n{imp.stdout}")
            raise SystemExit(1)
        result = subprocess.run(
            [godot, "--headless", "--path", temp, "--script", "res://smoke.gd", "--", ",".join(enabled)],
            creationflags=HIDDEN, timeout=45, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            encoding="utf-8", errors="replace",
        )
        out = result.stdout.strip()
        print(out.splitlines()[-1] if out else f"(no output for {enabled})")
        if result.returncode or "ERROR:" in result.stdout or "PASS addons=" not in result.stdout:
            print(result.stdout)
            raise SystemExit(1)


def main() -> int:
    godot = sys.argv[1] if len(sys.argv) > 1 else str(DEFAULT_GODOT)
    print(f"Using Godot: {godot} | Extensions: {IDS}")
    check_editor(godot)
    for size in range(len(IDS) + 1):
        for subset in itertools.combinations(IDS, size):
            run_subset(godot, subset)
    print("ALL_ADDON_MATRIX_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
