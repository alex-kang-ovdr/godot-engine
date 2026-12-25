#!/usr/bin/env python3
"""KawaiiPhysics official sample (v1.21.0) -> Godot reconstruction pipeline. Every tool runs hidden
(no console popups, no focus stealing); Godot render captures use an off-screen, no-focus window.

    python tools/kps_pipeline.py ue-cameras     # place CAM_<id> per example in the official map (UE, nullrhi)
    python tools/kps_pipeline.py ue-export      # environment/characters/anims -> glb (UE, offscreen RHI)
    python tools/kps_pipeline.py ue-reexport-kano  # test_kano1 FBX sidecar (glTF exporter corrupts its skin weights)
    python tools/kps_pipeline.py ue-capture     # PIE @60fps: reference PNGs + runtime KP settings + poses
    python tools/kps_pipeline.py build-scene    # -> data/kps_scene.json
    python tools/kps_pipeline.py calibrate      # -> data/kps_anim_calibration.json
    python tools/kps_pipeline.py test           # headless reconstruction parity test
    python tools/kps_pipeline.py godot-capture  # studio shots + 2x2 compare + metrics (.local-assets/evidence)
    python tools/kps_pipeline.py ugc-kit        # MotionStudio UGC kit: <case>/<char>.glb + kawaii_modifiers.json
    python tools/kps_pipeline.py motionstudio-capture  # MotionStudio app + KawaiiPhysics settings shots (evidence/motionstudio)
    python tools/kps_pipeline.py sheets         # 원본|스튜디오|모션 스튜디오 sheets, EVIDENCE.md, docs/images
    python tools/kps_pipeline.py guide-pdf      # docs/UGC_KawaiiPhysics_Guide.md -> .pdf (headless Edge, hidden)
    python tools/kps_pipeline.py all

Environment: KPS_UE_PROJECT (default D:/KPS121/KawaiiPhysicsSample.uproject), KPS_UE_ROOT (default D:/UE_5.6_Stock).
The UE project is the official repo at tag 20260624-v1.21.0 with KawaiiPhysics + tools/ue/KPSExportTools
built via `RunUAT BuildPlugin` (never Build.bat against the Launcher engine).
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SAMPLE = HERE.parent
sys.path.insert(0, str(HERE))
from run_hidden import run_hidden  # noqa: E402

UE_PROJECT = os.environ.get("KPS_UE_PROJECT", "D:/KPS121/KawaiiPhysicsSample.uproject")
UE_ROOT = Path(os.environ.get("KPS_UE_ROOT", "D:/UE_5.6_Stock"))
UE_CMD = UE_ROOT / "Engine/Binaries/Win64/UnrealEditor-Cmd.exe"
UE_GUI = UE_ROOT / "Engine/Binaries/Win64/UnrealEditor.exe"
GODOT = SAMPLE.parents[1] / "engine" / "Godot_v4.8-stable_win64_console.exe"
EXPORT = SAMPLE / ".local-assets" / "ue_export"
LOGS = SAMPLE / ".local-assets" / "logs"
UE_COMMON = ["-unattended", "-nosplash", "-nopause", "-stdout", "-FullStdOutLogOutput", "-noxgeshadercompile", "-NoShaderDistrib"]
OVERRIDE = """[display]
window/size/no_focus=true
window/size/borderless=true
window/size/initial_position_type=0
window/size/initial_position=Vector2i(-3400, -3400)
window/size/viewport_width=1600
window/size/viewport_height=900
"""


def _p(path: Path | str) -> str:
    return str(path).replace("\\", "/")


def _log(name: str) -> str:
    LOGS.mkdir(parents=True, exist_ok=True)
    return _p(LOGS / (name + ".log"))


def _grep(log: str, *keys: str) -> None:
    with open(log, encoding="utf-8", errors="replace") as f:
        for line in f:
            if any(k in line for k in keys):
                print("   " + line.rstrip()[:220])


def ue_script(name: str, script: str, gui: bool = False, rhi: bool = False, timeout: int = 900) -> int:
    EXPORT.mkdir(parents=True, exist_ok=True)
    sp = _p(HERE / "ue" / script)
    if gui:
        cmd = [str(UE_GUI), UE_PROJECT, f"-ExecCmds=py {sp} {_p(EXPORT)}", "-RenderOffscreen"] + UE_COMMON
    else:
        cmd = [str(UE_CMD), UE_PROJECT, f"-ExecutePythonScript={sp} {_p(EXPORT)}", "-RenderOffscreen" if rhi else "-nullrhi"] + UE_COMMON
    log = _log(name)
    rc = run_hidden(cmd, log, timeout)
    _grep(log, "KPS_", "LogPython: Error", "Traceback")
    return rc


def godot(name: str, script: str, headless: bool = True, timeout: int = 1200, user_args: list[str] | None = None,
          resolution: str = "1600x900") -> int:
    cmd = [str(GODOT)] + (["--headless"] if headless else ["--resolution", resolution]) + ["--path", _p(SAMPLE), "--script", script]
    if user_args:
        cmd += ["--"] + user_args
    override = SAMPLE / "override.cfg"
    try:
        if not headless:
            w, h = resolution.split("x")
            override.write_text(OVERRIDE.replace("viewport_width=1600", "viewport_width=" + w)
                                .replace("viewport_height=900", "viewport_height=" + h), encoding="utf-8")
        log = _log(name)
        rc = run_hidden(cmd, log, timeout, show_no_activate=not headless)
    finally:
        if override.exists():
            override.unlink()
    _grep(log, "KPS_", "PASS", "FAIL", "SCRIPT ERROR")
    return rc


def step(name: str) -> int:
    if name == "ue-cameras":
        return ue_script("ue_cameras", "kps_place_cameras.py")
    if name == "ue-export":
        return ue_script("ue_export", "kps_export_assets.py", rhi=True, timeout=1500)
    if name == "ue-reexport-kano":
        return ue_script("ue_reexport_kano", "kps_reexport_kano.py", rhi=True, timeout=1500)
    if name == "ue-capture":
        return ue_script("ue_capture", "kps_capture.py", gui=True, timeout=900)
    if name == "build-scene":
        import kps_build_scene
        return kps_build_scene.main()
    if name == "import":
        return run_hidden([str(GODOT), "--headless", "--path", _p(SAMPLE), "--import"], _log("godot_import"), 600)
    if name == "calibrate":
        return godot("calibrate", "res://tools/kps_calibrate_anims.gd")
    if name == "test":
        return godot("test", "res://tests/kps_reconstruction_test.gd")
    if name == "ugc-kit":
        return godot("ugc_kit", "res://tools/kps_make_ugc_kit.gd", headless=False, timeout=900)
    if name == "motionstudio-capture":
        return godot("motionstudio_capture", "res://tools/kps_capture_motionstudio.gd", headless=False, timeout=1800,
                     user_args=sys.argv[2:], resolution="1920x1080")
    if name == "sheets":
        return run_hidden([sys.executable, str(HERE / "kps_evidence_sheets.py")], _log("sheets"), 600)
    if name == "guide-pdf":
        return run_hidden([sys.executable, str(HERE / "kps_guide_pdf.py")], _log("guide_pdf_step"), 600)
    if name == "godot-capture":
        return godot("godot_capture", "res://tools/kps_capture_godot.gd", headless=False, timeout=2400, user_args=sys.argv[2:])
    if name == "all":
        for s in ("ue-cameras", "ue-export", "ue-reexport-kano", "ue-capture", "build-scene", "import", "calibrate", "test", "godot-capture", "ugc-kit",
                  "motionstudio-capture", "sheets", "guide-pdf"):
            print(f"== {s}")
            rc = step(s)
            if rc != 0:
                print(f"!! {s} failed rc={rc}")
                return rc
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(step(sys.argv[1] if len(sys.argv) > 1 else ""))
