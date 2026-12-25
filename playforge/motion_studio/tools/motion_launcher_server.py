#!/usr/bin/env python3
"""MotionStudio Interactive Screenshot Gallery & CMD Launcher Server.

Binds strictly to 127.0.0.1 (loopback only) so it can be opened inside
T3 Code's Preview sidebar or a local browser. Allows inspecting real GPU
screenshots of the pure MotionStudio addon and its 5 separated sample
projects, choosing project / mode / behavior / flags / extra args, and
executing allow-listed Windows commands safely with live output streaming.
"""
from __future__ import annotations

import argparse
import json
import os
import shlex
import subprocess
import sys
import threading
import time
import urllib.parse
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

TOOLS_DIR = Path(__file__).resolve().parent
MOTION_ROOT = TOOLS_DIR.parent
PLAYFORGE_ROOT = MOTION_ROOT.parent
SAMPLES_DIR = MOTION_ROOT / "samples"
TEST_RESULTS_DIR = MOTION_ROOT / "test-results"
GALLERY_OUT_DIR = TEST_RESULTS_DIR / "separated_gallery"
GODOT_CONSOLE = MOTION_ROOT / "engine" / "Godot_v4.8-stable_win64_console.exe"
GODOT_GUI = MOTION_ROOT / "engine" / "Godot_v4.8-stable_win64.exe"

PROJECTS: list[dict[str, Any]] = [
    {
        "id": "hero",
        "label": "Hero",
        "subtitle": "Hero Locomotion & Tutorials",
        "path": SAMPLES_DIR / "hero",
        "default_behavior": "Hero.json",
        "has_play": False,
        "godot_suites": ["motion_studio_hero_tutorials"],
    },
    {
        "id": "ninja",
        "label": "Ninja",
        "subtitle": "HandIK, Ragdoll & PoseMatching",
        "path": SAMPLES_DIR / "ninja",
        "default_behavior": "Ninja_00_CharacterProxy.json",
        "has_play": False,
        "godot_suites": ["motion_studio_ninja_parity"],
    },
    {
        "id": "soldier",
        "label": "Soldier",
        "subtitle": "Upper-Body Layers & GDScript Hooks",
        "path": SAMPLES_DIR / "soldier",
        "default_behavior": "Soldier_FireTeamLeader_Layers.json",
        "has_play": False,
        "godot_suites": ["motion_studio_soldier_parity"],
    },
    {
        "id": "rally_on",
        "label": "Rally On",
        "subtitle": "Tennis Game Demo + BallSimulator",
        "path": SAMPLES_DIR / "rally_on",
        "default_behavior": "RallyPlayer.json",
        "has_play": True,
        "godot_suites": [
            "motion_studio_ball_simulator",
            "motion_studio_rally_tools",
            "motion_studio_tennis",
            "motion_studio_replay",
            "motion_studio_hat_parity",
            "motion_studio_has_pie_live_link",
            "motion_studio_document_ssot",
        ],
    },
    {
        "id": "havok_demos",
        "label": "Havok Demos",
        "subtitle": "7 Demo Groups (Orcs, SiegeFiend, Retargeting...)",
        "path": SAMPLES_DIR / "havok_demos",
        "default_behavior": "Orcs_Captain.json",
        "has_play": False,
        "godot_suites": [
            "motion_studio_havok_toolassets_full",
            "motion_studio_v6_and_cook",
            "motion_studio_runtime_link_spec",
            "motion_studio_kawaii_physics",
        ],
    },
    {
        "id": "addon",
        "label": "Addon (Pure)",
        "subtitle": "Pure MotionStudio Addon Root (0 Demo Assets)",
        "path": MOTION_ROOT,
        "default_behavior": "",
        "has_play": False,
        "godot_suites": [
            "motion_studio_ball_simulator",
            "motion_studio_rally_tools",
            "motion_studio_tennis",
            "motion_studio_replay",
            "motion_studio_hat_parity",
            "motion_studio_has_pie_live_link",
            "motion_studio_document_ssot",
            "motion_studio_hero_tutorials",
            "motion_studio_ninja_parity",
            "motion_studio_soldier_parity",
            "motion_studio_havok_toolassets_full",
            "motion_studio_v6_and_cook",
            "motion_studio_runtime_link_spec",
            "motion_studio_kawaii_physics",
        ],
    },
]
PROJECTS_BY_ID = {p["id"]: p for p in PROJECTS}

MODES: list[dict[str, Any]] = [
    {"id": "studio", "group": "GUI", "label": "Studio (Editor 메인 탭)", "detached": True, "needs_behavior": False, "desc": "Godot 4.8 에디터 [비었음] 옆 메인 뷰포트 탭에 MotionStudio 도킹 실행 (UnDock 별도 OS 창 지원)"},
    {"id": "dev_standalone", "group": "GUI", "label": "Dev 독립 프로세스 (Read-Only)", "detached": True, "needs_behavior": False, "desc": "별도 OS 프로세스(Dev 전용 읽기 전용 런타임 연동)로 실행 · PID 연결 및 자동 재접속 지원"},
    {"id": "edit", "group": "GUI", "label": "Edit (Standalone)", "detached": True, "needs_behavior": True, "desc": "단독 MotionStudio 창으로 비헤이비어 편집"},
    {"id": "play", "group": "GUI", "label": "Play (Game)", "detached": True, "needs_behavior": False, "only_play": True, "desc": "샘플 메인 씬 실행 (Rally On 테니스)"},
    {"id": "replay", "group": "GUI", "label": "Replay (History)", "detached": True, "needs_behavior": True, "desc": "편집 이력 재생 (--exit 체크 시 헤드리스 즉시 종료)"},
    {"id": "cli_validate", "group": "CLI", "label": "ms validate", "detached": False, "needs_behavior": False, "desc": "프로젝트 전체 v6 문서/스키마/계약 검증"},
    {"id": "cli_ls", "group": "CLI", "label": "ms ls", "detached": False, "needs_behavior": False, "desc": "프로젝트 내 캐릭터/비헤이비어 목록 조회"},
    {"id": "cli_inspect", "group": "CLI", "label": "ms inspect", "detached": False, "needs_behavior": True, "desc": "선택 캐릭터 상세 스펙·상태·전이 조회"},
    {"id": "cli_graph", "group": "CLI", "label": "ms graph", "detached": False, "needs_behavior": True, "desc": "상태 머신 그래프 출력 (Mermaid/JSON)"},
    {"id": "cli_cook", "group": "CLI", "label": "ms cook", "detached": False, "needs_behavior": False, "desc": "Godot 네이티브 .res 증분 쿡 실행"},
    {"id": "cli_sim", "group": "CLI", "label": "ms sim", "detached": False, "needs_behavior": True, "desc": "헤드리스 원샷 시뮬레이션 및 조건 검증"},
    {"id": "cli_space", "group": "CLI", "label": "ms space", "detached": False, "needs_behavior": False, "desc": "graph.behavior.json 좌표/단위/FPS 설정 조회"},
    {"id": "cli_profile", "group": "CLI", "label": "ms profile", "detached": False, "needs_behavior": False, "desc": "프로파일 및 기능 지원 표 조회"},
    {"id": "test_pie", "group": "TEST", "label": "PIE Auto Test", "detached": False, "needs_behavior": False, "desc": "프로젝트 PIE + Live Link TCP + 이벤트/입력 + 3D 크게 보기 자동화 테스트 (with RHI 지원)"},
    {"id": "test_runtime_spec", "group": "TEST", "label": "공통 스펙 Read-Only 연동 테스트", "detached": False, "needs_behavior": False, "desc": "Dev 독립 2프로세스 Read-Only 연동, GUID/이름 매칭, 순서 역전 무시, 미저장 보호, 스켈레톤 3D 제한 검증"},
    {"id": "test_kawaii_physics", "group": "TEST", "label": "KawaiiPhysics 포팅 · 3D 뷰 모드 검증", "detached": False, "needs_behavior": False, "desc": "SkeletonModifier3D KawaiiPhysics 솔버, UE v6 graph.modifiers.json, Skinned GLB 3종, X-Ray/히트맵/와이어프레임 및 DevOnly 게이트 검증"},
    {"id": "test_editor_addon", "group": "TEST", "label": "Editor 메인 탭 · 크게 보기 검증", "detached": False, "needs_behavior": False, "desc": "실제 Godot 에디터에서 메인 뷰포트 탭 도킹·크게 보기·UnDock·잠금 자동 검증 (with RHI)"},
    {"id": "test_godot", "group": "TEST", "label": "Godot Test Suite", "detached": False, "needs_behavior": False, "desc": "선택 프로젝트의 Godot 4.8 회귀 테스트 실행 (Headless 또는 with RHI)"},
    {"id": "test_python", "group": "TEST", "label": "Python SDK/CLI Tests", "detached": False, "needs_behavior": False, "desc": "애드온 순수성 + 57캐릭터 전수 검증 + MCP 테스트"},
    {"id": "test_m0", "group": "TEST", "label": "M0 Golden Fixtures", "detached": False, "needs_behavior": False, "desc": "Python <-> Godot JSON/Hash 골든 픽스처 대조"},
    {"id": "capture", "group": "CAPTURE", "label": "GPU 스샷 캡처", "detached": False, "needs_behavior": True, "desc": "선택 비헤이비어의 실시간 GPU RHI 스크린샷 촬영 후 갤러리 반영"},
]
MODES_BY_ID = {m["id"]: m for m in MODES}

JOBS_LOCK = threading.Lock()
JOBS: dict[str, dict[str, Any]] = {}
JOB_PROCS: dict[str, subprocess.Popen[str]] = {}
JOB_ORDER: list[str] = []


def _godot_bin(gui_preferred: bool = False) -> Path:
    if gui_preferred and GODOT_GUI.is_file():
        return GODOT_GUI
    return GODOT_CONSOLE


def _list_behaviors(proj_path: Path) -> list[str]:
    names: set[str] = set()
    hdir = proj_path / "Maps" / "History"
    if hdir.is_dir():
        for f in hdir.glob("*.json"):
            names.add(f.name)
    cdir = proj_path / "Content" / "Characters"
    if cdir.is_dir():
        for f in cdir.glob("*.character.json"):
            stem = f.name[: -len(".character.json")]
            if f"{stem}.json" not in names:
                names.add(f"{stem}.json")
    return sorted(names)


def _classify_shot(rel_posix: str) -> str:
    low = rel_posix.lower()
    if low.startswith("separated_gallery/"):
        return "separated"
    if "hero" in low:
        return "hero"
    if "ninja" in low:
        return "ninja"
    if "soldier" in low:
        return "soldier"
    if "rally" in low or "oda" in low or "tennis" in low or "pie-" in low or "hat-" in low:
        return "rally_on"
    if any(k in low for k in ("orcs", "siege", "retarget", "layering", "animated_attachments", "animation_bundles", "animation_sets", "toolassets", "cooked_v6")):
        return "havok_demos"
    return "editor"


def _infer_project_from_shot(rel_posix: str) -> str:
    low = rel_posix.lower()
    if "hero" in low:
        return "hero"
    if "ninja" in low:
        return "ninja"
    if "soldier" in low:
        return "soldier"
    if any(k in low for k in ("rally", "oda", "tennis", "hat-", "pie-")):
        return "rally_on"
    if any(k in low for k in ("orcs", "siege", "retarget", "layering", "havok", "toolassets", "animated_attachments", "animation_bundles", "animation_sets")):
        return "havok_demos"
    return "addon"


def _list_screenshots() -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    if not TEST_RESULTS_DIR.is_dir():
        return items
    for p in TEST_RESULTS_DIR.rglob("*.png"):
        if not p.is_file():
            continue
        rel = p.relative_to(TEST_RESULTS_DIR).as_posix()
        st = p.stat()
        cat = _classify_shot(rel)
        items.append({
            "rel": rel,
            "name": p.name,
            "folder": p.parent.relative_to(TEST_RESULTS_DIR).as_posix(),
            "url": "/shot/" + urllib.parse.quote(rel),
            "category": cat,
            "project_hint": _infer_project_from_shot(rel),
            "size_kb": round(st.st_size / 1024.0, 1),
            "mtime": st.st_mtime,
            "is_fresh": cat == "separated",
        })
    items.sort(key=lambda x: (0 if x["is_fresh"] else 1, -x["mtime"], x["rel"]))
    return items


def _quote_cmd(argv: list[str]) -> str:
    parts: list[str] = []
    for a in argv:
        if not a or any(ch in a for ch in (' ', '\t', '"', '&', '|', '<', '>')):
            parts.append('"' + a.replace('"', '\\"') + '"')
        else:
            parts.append(a)
    return " ".join(parts)


def build_command(req: dict[str, Any]) -> dict[str, Any]:
    proj_id = str(req.get("project", "hero"))
    if proj_id not in PROJECTS_BY_ID:
        raise ValueError(f"Unknown project: {proj_id}")
    proj = PROJECTS_BY_ID[proj_id]
    proj_path: Path = proj["path"]

    mode_id = str(req.get("mode", "studio"))
    if mode_id not in MODES_BY_ID:
        raise ValueError(f"Unknown mode: {mode_id}")
    mode = MODES_BY_ID[mode_id]

    if mode.get("only_play") and not proj.get("has_play"):
        raise ValueError(f"Project '{proj_id}' has no standalone Play main scene (use Rally On)")

    behavior = str(req.get("behavior", "") or "").strip()
    if behavior:
        # Ensure basename only (no path traversal)
        behavior = Path(behavior).name
    stem = behavior[:-5] if behavior.endswith(".json") else behavior
    if not behavior and proj["default_behavior"] and mode.get("needs_behavior"):
        behavior = proj["default_behavior"]
        stem = behavior[:-5] if behavior.endswith(".json") else behavior

    flags = req.get("flags") or {}
    if not isinstance(flags, dict):
        flags = {}

    extra_raw = str(req.get("extra_args", "") or "").strip()
    extra_args: list[str] = []
    if extra_raw:
        try:
            extra_args = shlex.split(extra_raw, posix=False)
            extra_args = [a.strip('"') for a in extra_args]
        except ValueError as exc:
            raise ValueError(f"Invalid extra_args syntax: {exc}") from exc

    detached = bool(mode.get("detached", False))
    cwd = proj_path
    argv: list[str] = []
    capture_out: Path | None = None
    rhi_driver = str(req.get("rhi_driver", "opengl3") or "opengl3").strip().lower()
    if rhi_driver not in ("default", "opengl3", "vulkan", "d3d12"):
        rhi_driver = "opengl3"

    def _rhi_args(enabled: bool) -> list[str]:
        if not enabled:
            return ["--headless"]
        return [] if rhi_driver == "default" else ["--rendering-driver", rhi_driver]

    if mode_id == "studio":
        gbin = _godot_bin(gui_preferred=not bool(flags.get("console_window")))
        argv = [str(gbin), "--editor", "--path", str(proj_path)]
        if flags.get("with_rhi", True) and rhi_driver != "default":
            argv += ["--rendering-driver", rhi_driver]
        user_args: list[str] = []
        if behavior:
            user_args.append(f"--motion={behavior}")
        if flags.get("motion_floating"):
            user_args.append("--motion-floating")
        if flags.get("motion_maximize"):
            user_args.append("--motion-maximize")
        user_args += extra_args
        if user_args:
            argv += ["--", *user_args]

    elif mode_id == "dev_standalone":
        gbin = _godot_bin(gui_preferred=not bool(flags.get("console_window")))
        argv = [str(gbin), "--path", str(proj_path)]
        if flags.get("with_rhi", True) and rhi_driver != "default":
            argv += ["--rendering-driver", rhi_driver]
        argv += ["--script", "res://addons/motion_studio/tools/open_history.gd", "--", "--dev-standalone", "--read-only-link"]
        if flags.get("auto_reconnect", True):
            argv.append("--auto-reconnect")
        target_pid = str(req.get("target_pid", "") or "").strip()
        if target_pid.isdigit() and int(target_pid) > 0:
            argv.append(f"--pid={int(target_pid)}")
        if behavior:
            argv.append(behavior)
        argv += extra_args

    elif mode_id == "edit":
        gbin = _godot_bin(gui_preferred=not bool(flags.get("console_window")))
        argv = [str(gbin), "--path", str(proj_path)]
        if flags.get("with_rhi", True) and rhi_driver != "default":
            argv += ["--rendering-driver", rhi_driver]
        argv += ["--script", "res://addons/motion_studio/tools/open_history.gd"]
        user_args = ([behavior] if behavior else []) + extra_args
        if user_args:
            argv += ["--", *user_args]

    elif mode_id == "play":
        gbin = _godot_bin(gui_preferred=not bool(flags.get("console_window")))
        argv = [str(gbin), "--path", str(proj_path)]
        if flags.get("with_rhi", True) and rhi_driver != "default":
            argv += ["--rendering-driver", rhi_driver]
        argv += extra_args

    elif mode_id == "replay":
        exit_flag = bool(flags.get("exit"))
        headless_flag = bool(flags.get("headless")) or (exit_flag and not bool(flags.get("with_rhi")))
        detached = not (headless_flag or exit_flag)
        gbin = GODOT_CONSOLE if (headless_flag or exit_flag) else _godot_bin(gui_preferred=True)
        argv = [str(gbin)]
        if headless_flag:
            argv += ["--headless", "--fixed-fps", "60"]
        else:
            if flags.get("with_rhi", True) and rhi_driver != "default":
                argv += ["--rendering-driver", rhi_driver]
            if exit_flag:
                argv += ["--fixed-fps", "60"]
        argv += ["--path", str(proj_path), "--script", "res://addons/motion_studio/tools/replay_history.gd", "--"]
        if behavior:
            argv.append(behavior)
        if exit_flag:
            argv.append("--exit")
        argv += extra_args

    elif mode_id == "cli_validate":
        cwd = MOTION_ROOT
        argv = [sys.executable, str(TOOLS_DIR / "motion_cli.py"), "--root", str(proj_path), "validate", "--all"]
        if flags.get("contract", True):
            argv.append("--contract")
        if flags.get("json", True):
            argv.append("--json")
        argv += extra_args

    elif mode_id == "cli_ls":
        cwd = MOTION_ROOT
        argv = [sys.executable, str(TOOLS_DIR / "motion_cli.py"), "--root", str(proj_path), "ls"]
        if flags.get("json", True):
            argv.append("--json")
        argv += extra_args

    elif mode_id == "cli_inspect":
        if not stem:
            raise ValueError("Select a behavior/character to inspect")
        cwd = MOTION_ROOT
        argv = [sys.executable, str(TOOLS_DIR / "motion_cli.py"), "--root", str(proj_path), "inspect", stem]
        if flags.get("json", True):
            argv.append("--json")
        argv += extra_args

    elif mode_id == "cli_graph":
        if not stem:
            raise ValueError("Select a behavior/character for graph output")
        cwd = MOTION_ROOT
        argv = [sys.executable, str(TOOLS_DIR / "motion_cli.py"), "--root", str(proj_path), "graph", stem]
        if flags.get("mermaid", True):
            argv.append("--mermaid")
        elif flags.get("json"):
            argv.append("--json")
        argv += extra_args

    elif mode_id == "cli_cook":
        cwd = MOTION_ROOT
        argv = [sys.executable, str(TOOLS_DIR / "motion_cli.py"), "--root", str(proj_path), "cook"]
        if flags.get("changed", True):
            argv.append("--changed")
        if flags.get("no_pack", True):
            argv.append("--no-pack")
        if flags.get("json", True):
            argv.append("--json")
        argv += extra_args

    elif mode_id == "cli_sim":
        if not stem:
            raise ValueError("Select a behavior/character for headless sim")
        cwd = MOTION_ROOT
        sim_steps = str(req.get("sim_steps", "play,wait:10") or "play,wait:10").strip()
        sim_expect = str(req.get("sim_expect", "") or "").strip()
        argv = [sys.executable, str(TOOLS_DIR / "motion_cli.py"), "--root", str(proj_path), "sim", stem]
        if flags.get("cooked"):
            argv.append("--cooked")
        argv += ["--steps", sim_steps]
        if sim_expect:
            argv += ["--expect", sim_expect]
        if flags.get("json", True):
            argv.append("--json")
        argv += extra_args

    elif mode_id == "cli_space":
        cwd = MOTION_ROOT
        argv = [sys.executable, str(TOOLS_DIR / "motion_cli.py"), "--root", str(proj_path), "space"]
        if stem and not flags.get("project_only", True):
            argv.append(stem)
        if flags.get("json", True):
            argv.append("--json")
        argv += extra_args

    elif mode_id == "cli_profile":
        cwd = MOTION_ROOT
        argv = [sys.executable, str(TOOLS_DIR / "motion_cli.py"), "--root", str(proj_path), "profile"]
        if flags.get("json", True):
            argv.append("--json")
        argv += extra_args

    elif mode_id == "test_pie":
        if proj_id == "addon":
            raise ValueError("PIE Auto Test는 비헤이비어가 있는 샘플 프로젝트(Hero/Ninja/Soldier/Rally On/Havok Demos)에서 실행하세요.")
        with_rhi = bool(flags.get("with_rhi", True))
        run_all = bool(flags.get("pie_all", False))
        argv = [str(GODOT_CONSOLE), *_rhi_args(with_rhi), "--fixed-fps", "60", "--path", str(proj_path),
                "--script", "res://addons/motion_studio/tools/pie_auto_test.gd", "--"]
        if run_all:
            argv.append("--all")
        elif behavior:
            argv += ["--preset", behavior]
        if with_rhi:
            GALLERY_OUT_DIR.mkdir(parents=True, exist_ok=True)
            safe_stem = "".join(ch if (ch.isalnum() or ch in ("_", "-")) else "_" for ch in (stem or proj_id))
            capture_out = GALLERY_OUT_DIR / f"pie_rhi_{proj_id}_{safe_stem}.png"
            argv += ["--shot", str(capture_out)]
        argv += extra_args

    elif mode_id == "test_runtime_spec":
        target_proj = proj_path if proj_id != "addon" else (SAMPLES_DIR / "hero")
        cwd = target_proj
        with_rhi = bool(flags.get("with_rhi", False))
        argv = [str(GODOT_CONSOLE), *_rhi_args(with_rhi), "--fixed-fps", "60", "--path", str(target_proj),
                "--script", "res://addons/motion_studio/tools/runtime_link_spec_test.gd", "--", *extra_args]

    elif mode_id == "test_kawaii_physics":
        cwd = MOTION_ROOT
        with_rhi = bool(flags.get("with_rhi", False))
        argv = [str(GODOT_CONSOLE), *_rhi_args(with_rhi), "--fixed-fps", "60", "--path", str(MOTION_ROOT),
                "--script", "res://addons/motion_studio/tools/kawaii_physics_test.gd", "--", *extra_args]

    elif mode_id == "test_editor_addon":
        target_proj = proj_path if proj_id != "addon" else (SAMPLES_DIR / "hero")
        cwd = target_proj
        with_rhi = bool(flags.get("with_rhi", True))
        argv = [str(GODOT_CONSOLE), "--editor", *_rhi_args(with_rhi), "--path", str(target_proj),
                "--", "--verify-editor-addon", *extra_args]
        if with_rhi:
            capture_out = GALLERY_OUT_DIR / "editor_01_main_viewport_tab.png"

    elif mode_id == "test_godot":
        cwd = MOTION_ROOT
        suites = proj["godot_suites"]
        argv = [sys.executable, str(PLAYFORGE_ROOT / "tests" / "run.py"), "--only", ",".join(suites)]
        if flags.get("with_rhi"):
            argv += ["--rhi", rhi_driver]
        argv += extra_args

    elif mode_id == "test_python":
        cwd = MOTION_ROOT
        argv = [sys.executable, str(MOTION_ROOT / "tests" / "test_motion_cli_and_sdk.py")] + extra_args

    elif mode_id == "test_m0":
        cwd = MOTION_ROOT
        argv = [sys.executable, str(MOTION_ROOT / "tests" / "verify_m0_fixtures.py")] + extra_args

    elif mode_id == "capture":
        GALLERY_OUT_DIR.mkdir(parents=True, exist_ok=True)
        safe_stem = "".join(ch if (ch.isalnum() or ch in ("_", "-")) else "_" for ch in (stem or proj_id))
        ts = time.strftime("%H%M%S")
        fname = f"live_{proj_id}_{safe_stem}_{ts}.png"
        capture_out = GALLERY_OUT_DIR / fname
        w = str(int(req.get("cap_width", 1280) or 1280))
        h = str(int(req.get("cap_height", 720) or 720))
        fr = str(int(req.get("cap_frames", 12) or 12))
        argv = [
            str(GODOT_CONSOLE),
            *_rhi_args(True),
            "--path", str(proj_path),
            "--script", "res://addons/motion_studio/tools/capture_behavior_shot.gd",
            "--",
            behavior or "",
            str(capture_out),
            "--width", w,
            "--height", h,
            "--frames", fr,
            *extra_args,
        ]

    # Build a friendly copyable display command
    display_argv = list(argv)
    if mode_id.startswith("cli_"):
        # Show concise `ms.cmd` equivalent for user readability
        rel_root = os.path.relpath(proj_path, MOTION_ROOT)
        display_argv = ["ms.cmd", "--root", rel_root] + argv[4:]
    return {
        "argv": argv,
        "cwd": str(cwd),
        "detached": detached,
        "display_cmd": _quote_cmd(display_argv),
        "raw_cmd": _quote_cmd(argv),
        "project": proj_id,
        "mode": mode_id,
        "behavior": behavior,
        "capture_rel": capture_out.relative_to(TEST_RESULTS_DIR).as_posix() if capture_out else "",
    }


def start_job(req: dict[str, Any]) -> dict[str, Any]:
    spec = build_command(req)
    job_id = uuid.uuid4().hex[:10]
    now = time.time()
    job: dict[str, Any] = {
        "id": job_id,
        "project": spec["project"],
        "mode": spec["mode"],
        "behavior": spec["behavior"],
        "cwd": spec["cwd"],
        "display_cmd": spec["display_cmd"],
        "detached": spec["detached"],
        "capture_rel": spec["capture_rel"],
        "status": "running",
        "pid": None,
        "exit_code": None,
        "started_at": now,
        "elapsed_ms": 0,
        "output": "",
    }

    with JOBS_LOCK:
        JOBS[job_id] = job
        JOB_ORDER.insert(0, job_id)
        if len(JOB_ORDER) > 30:
            old = JOB_ORDER.pop()
            JOBS.pop(old, None)

    if spec["detached"]:
        cflags = 0
        if os.name == "nt":
            cflags = subprocess.CREATE_NEW_PROCESS_GROUP | subprocess.DETACHED_PROCESS
        try:
            proc = subprocess.Popen(
                spec["argv"],
                cwd=spec["cwd"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                creationflags=cflags,
                close_fds=True,
            )
            with JOBS_LOCK:
                job["pid"] = proc.pid
                job["status"] = "launched"
                job["exit_code"] = 0
                job["elapsed_ms"] = round((time.time() - now) * 1000.0, 1)
                job["output"] = (
                    f"[LAUNCHED GUI PROCESS] PID={proc.pid}\n"
                    f"CWD: {spec['cwd']}\n"
                    f"CMD: {spec['display_cmd']}\n"
                    f"데스크톱에 창이 실행되었습니다."
                )
        except Exception as exc:
            with JOBS_LOCK:
                job["status"] = "error"
                job["exit_code"] = 1
                job["output"] = f"Launch error: {exc}"
        return dict(job)

    def _runner() -> None:
        t0 = time.monotonic()
        try:
            proc = subprocess.Popen(
                spec["argv"],
                cwd=spec["cwd"],
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                encoding="utf-8",
                errors="replace",
                bufsize=1,
            )
            with JOBS_LOCK:
                job["pid"] = proc.pid
                JOB_PROCS[job_id] = proc
            chunks: list[str] = []
            assert proc.stdout is not None
            for line in proc.stdout:
                chunks.append(line)
                if sum(len(c) for c in chunks) > 120000:
                    chunks = chunks[-200:]
                with JOBS_LOCK:
                    job["output"] = "".join(chunks)
                    job["elapsed_ms"] = round((time.monotonic() - t0) * 1000.0, 1)
            rc = proc.wait()
            with JOBS_LOCK:
                JOB_PROCS.pop(job_id, None)
                if job["status"] != "stopped":
                    job["status"] = "done" if rc == 0 else "failed"
                job["exit_code"] = rc
                job["elapsed_ms"] = round((time.monotonic() - t0) * 1000.0, 1)
        except Exception as exc:
            with JOBS_LOCK:
                JOB_PROCS.pop(job_id, None)
                job["status"] = "error"
                job["exit_code"] = 1
                job["output"] += f"\n[RUNNER ERROR] {exc}"
                job["elapsed_ms"] = round((time.monotonic() - t0) * 1000.0, 1)

    threading.Thread(target=_runner, daemon=True).start()
    return dict(job)


def stop_job(job_id: str) -> dict[str, Any]:
    with JOBS_LOCK:
        proc = JOB_PROCS.get(job_id)
        job = JOBS.get(job_id)
    if job is None:
        return {"ok": False, "error": "Unknown job id"}
    if proc is not None and proc.poll() is None:
        try:
            proc.terminate()
            try:
                proc.wait(timeout=2.0)
            except subprocess.TimeoutExpired:
                proc.kill()
        except OSError:
            pass
        with JOBS_LOCK:
            job["status"] = "stopped"
            job["output"] += "\n[STOPPED BY USER]\n"
    return {"ok": True, "job": dict(job)}


HTML_PAGE = r"""<!doctype html>
<html lang="ko">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>MotionStudio Launcher & Screenshots</title>
<style>
  :root {
    --bg: #0d1117;
    --surface: #151b23;
    --surface-2: #1c2430;
    --border: #2a3444;
    --text: #e6edf3;
    --muted: #8b98ab;
    --accent: #3b82f6;
    --accent-hover: #2563eb;
    --accent-soft: rgba(59,130,246,0.16);
    --green: #22c55e;
    --green-soft: rgba(34,197,94,0.16);
    --red: #ef4444;
    --red-soft: rgba(239,68,68,0.16);
    --amber: #f59e0b;
    --amber-soft: rgba(245,158,11,0.16);
    --radius: 10px;
    --mono: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
    --sans: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Malgun Gothic", sans-serif;
  }
  * { box-sizing: border-box; }
  html, body {
    margin: 0; padding: 0;
    background: var(--bg); color: var(--text);
    font-family: var(--sans); font-size: 13px; line-height: 1.45;
  }
  .app { max-width: 1180px; margin: 0 auto; padding: 12px; display: flex; flex-direction: column; gap: 12px; }
  .topbar {
    display: flex; align-items: center; justify-content: space-between; gap: 8px; flex-wrap: wrap;
    padding: 10px 12px; background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius);
  }
  .brand { display: flex; align-items: center; gap: 8px; font-weight: 700; font-size: 14px; }
  .brand-dot { width: 9px; height: 9px; border-radius: 50%; background: var(--green); box-shadow: 0 0 8px var(--green); }
  .tabs { display: flex; gap: 6px; flex-wrap: wrap; }
  .tab-btn {
    border: 1px solid var(--border); background: var(--surface-2); color: var(--muted);
    padding: 5px 11px; border-radius: 7px; cursor: pointer; font-weight: 600; font-size: 12px;
  }
  .tab-btn.active { background: var(--accent-soft); border-color: var(--accent); color: #93c5fd; }
  .card {
    background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius); padding: 12px;
    display: flex; flex-direction: column; gap: 10px;
  }
  .sec-title { font-size: 11px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.06em; color: var(--muted); display: flex; align-items: center; justify-content: space-between; gap: 8px; }
  .pill-grid { display: flex; flex-wrap: wrap; gap: 6px; }
  .pill {
    border: 1px solid var(--border); background: var(--surface-2); color: var(--text);
    padding: 6px 10px; border-radius: 8px; cursor: pointer; font-size: 12px; font-weight: 600;
    display: inline-flex; align-items: center; gap: 6px; transition: 0.12s ease;
  }
  .pill:hover { border-color: #4b5d78; }
  .pill.active { background: var(--accent-soft); border-color: var(--accent); color: #bfdbfe; }
  .pill .cnt { font-size: 10px; padding: 1px 5px; border-radius: 99px; background: rgba(255,255,255,0.08); color: var(--muted); }
  .pill.active .cnt { background: rgba(59,130,246,0.3); color: #dbeafe; }
  .pill.disabled { opacity: 0.38; pointer-events: none; }
  .mode-group { display: flex; flex-direction: column; gap: 5px; }
  .mode-group-lbl { font-size: 10px; font-weight: 700; color: var(--muted); }
  .row { display: grid; grid-template-columns: repeat(auto-fit, minmax(180px, 1fr)); gap: 8px; }
  label.fld { display: flex; flex-direction: column; gap: 4px; font-size: 11px; color: var(--muted); font-weight: 600; }
  select, input[type="text"], input[type="number"] {
    width: 100%; background: #0b0f15; color: var(--text); border: 1px solid var(--border);
    border-radius: 7px; padding: 7px 9px; font-size: 12px; font-family: var(--sans); outline: none;
  }
  select:focus, input:focus { border-color: var(--accent); }
  .flags-wrap { display: flex; flex-wrap: wrap; gap: 6px; }
  .flag-chip {
    display: inline-flex; align-items: center; gap: 5px; padding: 4px 8px;
    border-radius: 6px; border: 1px solid var(--border); background: #0f141c;
    font-size: 11px; font-family: var(--mono); cursor: pointer; user-select: none;
  }
  .flag-chip input { margin: 0; accent-color: var(--accent); }
  .cmd-box {
    background: #090d12; border: 1px solid var(--border); border-radius: 8px;
    padding: 9px 10px; font-family: var(--mono); font-size: 11.5px; color: #c9d8ef;
    word-break: break-all;
  }
  #cmdPreview { white-space: pre-wrap; }
  .cmd-cwd { font-size: 10.5px; color: var(--muted); margin-bottom: 4px; }
  .actions { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
  .btn {
    border: 1px solid var(--border); background: var(--surface-2); color: var(--text);
    padding: 7px 13px; border-radius: 8px; cursor: pointer; font-weight: 700; font-size: 12px;
    display: inline-flex; align-items: center; gap: 6px;
  }
  .btn:hover { filter: brightness(1.1); }
  .btn.primary { background: var(--accent); border-color: var(--accent); color: #fff; }
  .btn.primary:hover { background: var(--accent-hover); }
  .btn.danger { background: var(--red-soft); border-color: var(--red); color: #fca5a5; }
  .btn.green { background: var(--green-soft); border-color: var(--green); color: #86efac; }
  .btn:disabled { opacity: 0.45; cursor: not-allowed; }
  .badge {
    font-size: 11px; font-weight: 700; padding: 2px 8px; border-radius: 99px;
    border: 1px solid var(--border); background: var(--surface-2); color: var(--muted);
  }
  .badge.ok { background: var(--green-soft); border-color: var(--green); color: #86efac; }
  .badge.run { background: var(--amber-soft); border-color: var(--amber); color: #fcd34d; }
  .badge.err { background: var(--red-soft); border-color: var(--red); color: #fca5a5; }
  .console {
    background: #070a0f; border: 1px solid var(--border); border-radius: 8px;
    padding: 10px; font-family: var(--mono); font-size: 11.5px; color: #d4e1f5;
    min-height: 110px; max-height: 300px; overflow: auto; white-space: pre-wrap; word-break: break-word;
  }
  .shot-grid {
    display: grid; grid-template-columns: repeat(auto-fill, minmax(210px, 1fr)); gap: 10px;
  }
  .shot-card {
    background: var(--surface-2); border: 1px solid var(--border); border-radius: 9px;
    overflow: hidden; cursor: pointer; display: flex; flex-direction: column; transition: transform 0.12s ease, border-color 0.12s ease;
  }
  .shot-card:hover { transform: translateY(-2px); border-color: var(--accent); }
  .shot-thumb { width: 100%; aspect-ratio: 16/9; object-fit: cover; background: #070a0f; display: block; }
  .shot-meta { padding: 7px 9px; display: flex; flex-direction: column; gap: 3px; }
  .shot-name { font-size: 11.5px; font-weight: 700; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .shot-sub { font-size: 10.5px; color: var(--muted); display: flex; justify-content: space-between; gap: 6px; }
  .tag-fresh { color: #86efac; font-weight: 700; }
  .mini-strip {
    display: grid; grid-template-columns: repeat(auto-fill, minmax(140px, 1fr)); gap: 8px;
  }
  .mini-shot {
    border: 1px solid var(--border); border-radius: 8px; overflow: hidden; cursor: pointer; background: #090d12;
  }
  .mini-shot.active { border-color: var(--accent); box-shadow: 0 0 0 1px var(--accent); }
  .mini-shot img { width: 100%; aspect-ratio: 16/9; object-fit: cover; display: block; }
  .mini-shot div { padding: 4px 6px; font-size: 10.5px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .hidden { display: none !important; }
  .history-item {
    padding: 8px 10px; border: 1px solid var(--border); border-radius: 8px; background: var(--surface-2);
    display: flex; flex-direction: column; gap: 4px; cursor: pointer;
  }
  .history-item:hover { border-color: var(--accent); }
  .lightbox {
    position: fixed; inset: 0; background: rgba(5,8,13,0.9); z-index: 9999;
    display: flex; flex-direction: column; align-items: center; justify-content: center; padding: 16px; gap: 10px;
  }
  .lightbox img { max-width: 96vw; max-height: 76vh; border-radius: 8px; border: 1px solid var(--border); background: #000; }
  .lb-bar {
    width: 100%; max-width: 960px; display: flex; justify-content: space-between; align-items: center; gap: 8px; flex-wrap: wrap;
    background: var(--surface); border: 1px solid var(--border); border-radius: 8px; padding: 8px 12px;
  }
</style>
</head>
<body>
<div class="app">
  <div class="topbar">
    <div class="brand">
      <span class="brand-dot"></span>
      <span>MotionStudio Launcher</span>
    </div>
    <div class="tabs">
      <button class="tab-btn active" data-tab="launcher">CMD 실행기</button>
      <button class="tab-btn" data-tab="gallery">스샷 갤러리 <span id="shotCountBadge"></span></button>
      <button class="tab-btn" data-tab="history">실행 기록 <span id="histCountBadge"></span></button>
    </div>
  </div>

  <!-- TAB 1: LAUNCHER -->
  <div id="tab-launcher" class="tab-panel" style="display:flex;flex-direction:column;gap:12px;">
    <div class="card">
      <div class="sec-title">
        <span>1. 분리 프로젝트 선택 (5 Samples + Pure Addon)</span>
        <span id="projSubtitle" style="font-weight:500;text-transform:none;letter-spacing:0;"></span>
      </div>
      <div id="projectPills" class="pill-grid"></div>
      <div id="freshMiniStrip" class="mini-strip"></div>
    </div>

    <div class="card">
      <div class="sec-title">
        <span>2. 실행 모드 선택</span>
        <span id="modeDesc" style="font-weight:500;text-transform:none;letter-spacing:0;"></span>
      </div>
      <div id="modeGroups" style="display:flex;flex-direction:column;gap:8px;"></div>
    </div>

    <div class="card">
      <div class="sec-title"><span>3. 인자 · 비헤이비어 · 옵션</span></div>
      <div class="row">
        <label class="fld" id="behaviorWrap">
          <span>비헤이비어 (Behavior / Character)</span>
          <select id="behaviorSelect"></select>
        </label>
        <label class="fld" id="rhiRow">
          <span>RHI 드라이버 (--rendering-driver)</span>
          <select id="rhiSelect">
            <option value="opengl3" selected>opengl3 (Compatibility GPU RHI)</option>
            <option value="vulkan">vulkan (Forward+ / Mobile RHI)</option>
            <option value="d3d12">d3d12 (Direct3D 12 RHI)</option>
            <option value="default">default (프로젝트 기본 RHI)</option>
          </select>
        </label>
        <label class="fld">
          <span>추가 인자 (Extra Args)</span>
          <input type="text" id="extraArgs" placeholder="예: --verbose 또는 --project Hero" />
        </label>
      </div>
      <div id="pidExtraRow" class="row hidden">
        <label class="fld">
          <span>연동 대상 게임 PID (선택 · 비우면 자동 탐색)</span>
          <input type="text" id="targetPid" placeholder="예: 12345 (실행 중인 게임 PID)" />
        </label>
      </div>
      <div id="simExtraRow" class="row hidden">
        <label class="fld">
          <span>--steps (ms sim)</span>
          <input type="text" id="simSteps" value="play,wait:10" />
        </label>
        <label class="fld">
          <span>--expect (선택)</span>
          <input type="text" id="simExpect" placeholder="예: state==Idle,foot_y>=-0.05" />
        </label>
      </div>
      <div id="capExtraRow" class="row hidden">
        <label class="fld">
          <span>Width</span>
          <input type="number" id="capWidth" value="1280" min="640" max="2560" />
        </label>
        <label class="fld">
          <span>Height</span>
          <input type="number" id="capHeight" value="720" min="360" max="1440" />
        </label>
        <label class="fld">
          <span>Sim Frames</span>
          <input type="number" id="capFrames" value="12" min="0" max="120" />
        </label>
      </div>
      <div id="flagsWrap" class="flags-wrap"></div>
    </div>

    <div class="card">
      <div class="sec-title">
        <span>4. 생성된 CMD 실행</span>
        <span id="runBadge" class="badge">IDLE</span>
      </div>
      <div class="cmd-box">
        <div class="cmd-cwd" id="cmdCwd"></div>
        <div id="cmdPreview">로딩 중...</div>
      </div>
      <div class="actions">
        <button id="btnRun" class="btn primary">▶ CMD 실행</button>
        <button id="btnQuickShot" class="btn green">📸 현재 비헤이비어 스샷 캡처</button>
        <button id="btnCopy" class="btn">📋 CMD 복사</button>
        <button id="btnStop" class="btn danger hidden">■ 중지</button>
        <button id="btnClearOut" class="btn" style="margin-left:auto;">출력 지우기</button>
      </div>
      <div id="outputConsole" class="console">모드와 인자를 고른 뒤 [▶ CMD 실행]을 누르세요.</div>
    </div>
  </div>

  <!-- TAB 2: GALLERY -->
  <div id="tab-gallery" class="tab-panel hidden" style="display:flex;flex-direction:column;gap:12px;">
    <div class="card">
      <div class="sec-title">
        <span>스크린샷 갤러리 (클릭해서 확대 / 프로젝트 연동)</span>
        <button id="btnRefreshShots" class="btn" style="padding:4px 9px;font-size:11px;">새로고침</button>
      </div>
      <div class="row" style="grid-template-columns: 1fr;">
        <div id="shotFilters" class="pill-grid"></div>
        <input type="text" id="shotSearch" placeholder="파일명 검색 (예: hero, ninja, soldier, orcs, rally)..." />
      </div>
      <div id="shotGrid" class="shot-grid"></div>
    </div>
  </div>

  <!-- TAB 3: HISTORY -->
  <div id="tab-history" class="tab-panel hidden" style="display:flex;flex-direction:column;gap:12px;">
    <div class="card">
      <div class="sec-title"><span>최근 실행 기록</span></div>
      <div id="historyList" style="display:flex;flex-direction:column;gap:8px;"></div>
    </div>
  </div>
</div>

<!-- LIGHTBOX -->
<div id="lightbox" class="lightbox hidden">
  <div class="lb-bar">
    <div>
      <div id="lbTitle" style="font-weight:700;font-size:13px;"></div>
      <div id="lbPath" style="font-family:var(--mono);font-size:11px;color:var(--muted);"></div>
    </div>
    <div class="actions">
      <button id="lbPrev" class="btn">◀ 이전</button>
      <button id="lbNext" class="btn">다음 ▶</button>
      <button id="lbUseProject" class="btn primary">이 프로젝트로 런처 열기</button>
      <button id="lbClose" class="btn danger">닫기</button>
    </div>
  </div>
  <img id="lbImg" src="" alt="screenshot" />
</div>

<script>
const FLAG_DEFS = {
  studio: [
    { key: "with_rhi", label: "with RHI (GPU 드라이버 지정)", def: true },
    { key: "motion_maximize", label: "크게 보기 시작 (--motion-maximize)", def: false },
    { key: "motion_floating", label: "별도 창으로 시작 (--motion-floating)", def: false },
    { key: "console_window", label: "console stdout 창 표시", def: false },
  ],
  dev_standalone: [
    { key: "with_rhi", label: "with RHI (GPU 드라이버 지정)", def: true },
    { key: "auto_reconnect", label: "--auto-reconnect (종료·재접속 자동 복구)", def: true },
    { key: "console_window", label: "console stdout 창 표시", def: false },
  ],
  edit: [
    { key: "with_rhi", label: "with RHI (GPU 드라이버 지정)", def: true },
    { key: "console_window", label: "console stdout 창 표시", def: false },
  ],
  play: [
    { key: "with_rhi", label: "with RHI (GPU 드라이버 지정)", def: true },
    { key: "console_window", label: "console stdout 창 표시", def: false },
  ],
  replay: [
    { key: "with_rhi", label: "with RHI (GPU 렌더링)", def: true },
    { key: "exit", label: "--exit (자동 종료)", def: false },
    { key: "headless", label: "--headless", def: false },
  ],
  cli_validate: [
    { key: "contract", label: "--contract (GDScript 훅 검증)", def: true },
    { key: "json", label: "--json", def: true },
  ],
  cli_ls: [
    { key: "json", label: "--json", def: true },
  ],
  cli_inspect: [
    { key: "json", label: "--json", def: true },
  ],
  cli_graph: [
    { key: "mermaid", label: "--mermaid", def: true },
    { key: "json", label: "--json", def: false },
  ],
  cli_cook: [
    { key: "changed", label: "--changed (증분 쿡)", def: true },
    { key: "no_pack", label: "--no-pack", def: true },
    { key: "json", label: "--json", def: true },
  ],
  cli_sim: [
    { key: "cooked", label: "--cooked", def: false },
    { key: "json", label: "--json", def: true },
  ],
  cli_space: [
    { key: "project_only", label: "프로젝트 루트 설정만 보기", def: true },
    { key: "json", label: "--json", def: true },
  ],
  cli_profile: [
    { key: "json", label: "--json", def: true },
  ],
  test_pie: [
    { key: "with_rhi", label: "with RHI (실제 GPU 렌더링 + 스샷)", def: true },
    { key: "pie_all", label: "--all (프로젝트 전체 비헤이비어 검증)", def: false },
  ],
  test_runtime_spec: [
    { key: "with_rhi", label: "with RHI (GPU 렌더링으로 실행)", def: false },
  ],
  test_editor_addon: [
    { key: "with_rhi", label: "with RHI (에디터 GPU 렌더링 + 스샷)", def: true },
  ],
  test_godot: [
    { key: "with_rhi", label: "with RHI (Headless 대신 실제 GPU RHI 실행)", def: false },
  ],
  test_python: [],
  test_m0: [],
  capture: [],
};

const CAT_LABELS = {
  separated: "✨ 최신 분리",
  all: "전체",
  hero: "Hero",
  ninja: "Ninja",
  soldier: "Soldier",
  rally_on: "Rally On",
  havok_demos: "Havok Demos",
  editor: "Addon / Editor",
};

let STATE = null;
let selProject = "hero";
let selMode = "studio";
let selBehavior = "";
let selFlags = {};
let shotFilter = "separated";
let activeJobId = null;
let pollTimer = null;
let filteredShots = [];
let lbIndex = -1;

async function api(url, opts) {
  const res = await fetch(url, opts);
  return await res.json();
}

function getProj() {
  return STATE.projects.find(p => p.id === selProject) || STATE.projects[0];
}

function getMode() {
  return STATE.modes.find(m => m.id === selMode) || STATE.modes[0];
}

function resetFlagsForMode(modeId) {
  const defs = FLAG_DEFS[modeId] || [];
  selFlags = {};
  for (const d of defs) selFlags[d.key] = d.def;
}

function switchTab(tabName) {
  document.querySelectorAll(".tab-btn").forEach(b => b.classList.toggle("active", b.dataset.tab === tabName));
  document.querySelectorAll(".tab-panel").forEach(p => p.classList.toggle("hidden", p.id !== "tab-" + tabName));
}

function renderProjects() {
  const wrap = document.getElementById("projectPills");
  wrap.innerHTML = "";
  for (const p of STATE.projects) {
    const btn = document.createElement("button");
    btn.className = "pill" + (p.id === selProject ? " active" : "");
    btn.innerHTML = `<span>${p.label}</span><span class="cnt">${p.behaviors.length}</span>`;
    btn.onclick = () => {
      selProject = p.id;
      selBehavior = p.default_behavior || (p.behaviors[0] || "");
      if (selMode === "play" && !p.has_play) {
        selMode = "studio";
        resetFlagsForMode(selMode);
      }
      renderAllLauncher();
    };
    wrap.appendChild(btn);
  }
  const cur = getProj();
  document.getElementById("projSubtitle").textContent = cur.subtitle;

  // Mini strip of fresh separated screenshots
  const strip = document.getElementById("freshMiniStrip");
  strip.innerHTML = "";
  const fresh = STATE.screenshots.filter(s => s.is_fresh).slice(0, 5);
  for (const s of fresh) {
    const div = document.createElement("div");
    div.className = "mini-shot" + (s.project_hint === selProject ? " active" : "");
    div.innerHTML = `<img src="${s.url}?t=${Math.floor(s.mtime)}" loading="lazy" /><div>${s.project_hint.toUpperCase()} · ${s.name.replace(/^\d+_/, "")}</div>`;
    div.onclick = () => openLightboxByRel(s.rel);
    strip.appendChild(div);
  }
}

function renderModes() {
  const wrap = document.getElementById("modeGroups");
  wrap.innerHTML = "";
  const proj = getProj();
  const groups = [
    ["GUI", "GUI 실행 (Godot Editor / Standalone / Game)"],
    ["CLI", "Headless CLI (ms.cmd)"],
    ["TEST", "자동화 테스트"],
    ["CAPTURE", "GPU 스크린샷"],
  ];
  for (const [gKey, gLabel] of groups) {
    const gDiv = document.createElement("div");
    gDiv.className = "mode-group";
    const lbl = document.createElement("div");
    lbl.className = "mode-group-lbl";
    lbl.textContent = gLabel;
    const pills = document.createElement("div");
    pills.className = "pill-grid";
    for (const m of STATE.modes.filter(x => x.group === gKey)) {
      const btn = document.createElement("button");
      const disabled = m.only_play && !proj.has_play;
      btn.className = "pill" + (m.id === selMode ? " active" : "") + (disabled ? " disabled" : "");
      btn.textContent = m.label;
      btn.title = m.desc;
      btn.onclick = () => {
        if (disabled) return;
        selMode = m.id;
        resetFlagsForMode(selMode);
        renderModes();
        renderOptions();
        refreshCmdPreview();
      };
      pills.appendChild(btn);
    }
    gDiv.appendChild(lbl);
    gDiv.appendChild(pills);
    wrap.appendChild(gDiv);
  }
  document.getElementById("modeDesc").textContent = getMode().desc;
}

function renderOptions() {
  const proj = getProj();
  const sel = document.getElementById("behaviorSelect");
  sel.innerHTML = "";
  const optNone = document.createElement("option");
  optNone.value = "";
  optNone.textContent = proj.behaviors.length ? "(기본 / 선택 안 함)" : "(이 프로젝트에는 비헤이비어 없음)";
  sel.appendChild(optNone);
  for (const b of proj.behaviors) {
    const o = document.createElement("option");
    o.value = b;
    o.textContent = b;
    sel.appendChild(o);
  }
  if (!proj.behaviors.includes(selBehavior)) {
    selBehavior = proj.default_behavior || (proj.behaviors[0] || "");
  }
  sel.value = selBehavior;

  const rhiModes = new Set(["studio", "dev_standalone", "edit", "play", "replay", "test_pie", "test_runtime_spec", "test_editor_addon", "test_godot", "capture"]);
  document.getElementById("rhiRow").classList.toggle("hidden", !rhiModes.has(selMode));
  document.getElementById("pidExtraRow").classList.toggle("hidden", selMode !== "dev_standalone");
  document.getElementById("simExtraRow").classList.toggle("hidden", selMode !== "cli_sim");
  document.getElementById("capExtraRow").classList.toggle("hidden", selMode !== "capture");

  const fwrap = document.getElementById("flagsWrap");
  fwrap.innerHTML = "";
  for (const fd of (FLAG_DEFS[selMode] || [])) {
    const lbl = document.createElement("label");
    lbl.className = "flag-chip";
    const cb = document.createElement("input");
    cb.type = "checkbox";
    cb.checked = !!selFlags[fd.key];
    cb.onchange = () => {
      selFlags[fd.key] = cb.checked;
      refreshCmdPreview();
    };
    lbl.appendChild(cb);
    lbl.appendChild(document.createTextNode(fd.label));
    fwrap.appendChild(lbl);
  }
}

function collectPayload(overrideMode) {
  return {
    project: selProject,
    mode: overrideMode || selMode,
    behavior: document.getElementById("behaviorSelect").value,
    rhi_driver: document.getElementById("rhiSelect").value,
    target_pid: document.getElementById("targetPid").value,
    flags: selFlags,
    extra_args: document.getElementById("extraArgs").value,
    sim_steps: document.getElementById("simSteps").value,
    sim_expect: document.getElementById("simExpect").value,
    cap_width: Number(document.getElementById("capWidth").value || 1280),
    cap_height: Number(document.getElementById("capHeight").value || 720),
    cap_frames: Number(document.getElementById("capFrames").value || 12),
  };
}

async function refreshCmdPreview() {
  try {
    const res = await api("/api/preview-cmd", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(collectPayload()),
    });
    if (res.ok) {
      document.getElementById("cmdCwd").textContent = "CWD: " + res.cwd + (res.detached ? "  [GUI 창 실행]" : "  [인라인 출력]");
      document.getElementById("cmdPreview").textContent = res.display_cmd;
    } else {
      document.getElementById("cmdPreview").textContent = "오류: " + res.error;
    }
  } catch (e) {
    document.getElementById("cmdPreview").textContent = "미리보기 실패: " + e;
  }
}

function setRunBadge(status, text) {
  const b = document.getElementById("runBadge");
  b.className = "badge" + (status === "ok" ? " ok" : status === "run" ? " run" : status === "err" ? " err" : "");
  b.textContent = text;
}

async function runCommand(overrideMode) {
  const payload = collectPayload(overrideMode);
  setRunBadge("run", "RUNNING...");
  document.getElementById("outputConsole").textContent = "실행 중...\n";
  const res = await api("/api/run", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
  if (!res.ok) {
    setRunBadge("err", "ERROR");
    document.getElementById("outputConsole").textContent = "오류: " + res.error;
    return;
  }
  const job = res.job;
  activeJobId = job.id;
  updateJobUI(job);
  if (job.status === "running") {
    document.getElementById("btnStop").classList.remove("hidden");
    if (pollTimer) clearInterval(pollTimer);
    pollTimer = setInterval(pollActiveJob, 300);
  } else {
    loadState(false);
  }
}

async function pollActiveJob() {
  if (!activeJobId) return;
  const res = await api("/api/job/" + activeJobId);
  if (!res.ok) return;
  const job = res.job;
  updateJobUI(job);
  if (job.status !== "running") {
    clearInterval(pollTimer);
    pollTimer = null;
    document.getElementById("btnStop").classList.add("hidden");
    await loadState(false);
    if ((job.mode === "capture" || job.mode === "test_pie" || job.mode === "test_editor_addon") && job.status === "done" && job.capture_rel) {
      shotFilter = "separated";
      renderGallery();
      openLightboxByRel(job.capture_rel);
    }
  }
}

function updateJobUI(job) {
  const out = document.getElementById("outputConsole");
  out.textContent = job.output || "(출력 대기 중...)";
  out.scrollTop = out.scrollHeight;
  if (job.status === "running") {
    setRunBadge("run", `RUNNING (${Math.round(job.elapsed_ms)} ms)`);
  } else if (job.status === "launched") {
    setRunBadge("ok", `LAUNCHED PID ${job.pid}`);
  } else if (job.status === "done") {
    setRunBadge("ok", `EXIT 0 (${Math.round(job.elapsed_ms)} ms)`);
  } else if (job.status === "stopped") {
    setRunBadge("err", `STOPPED (${Math.round(job.elapsed_ms)} ms)`);
  } else {
    setRunBadge("err", `EXIT ${job.exit_code} (${Math.round(job.elapsed_ms)} ms)`);
  }
}

function renderGallery() {
  const fwrap = document.getElementById("shotFilters");
  fwrap.innerHTML = "";
  const counts = { all: STATE.screenshots.length };
  for (const s of STATE.screenshots) counts[s.category] = (counts[s.category] || 0) + 1;
  for (const key of ["separated", "all", "hero", "ninja", "soldier", "rally_on", "havok_demos", "editor"]) {
    const c = counts[key] || 0;
    if (key !== "all" && c === 0) continue;
    const btn = document.createElement("button");
    btn.className = "pill" + (shotFilter === key ? " active" : "");
    btn.innerHTML = `<span>${CAT_LABELS[key] || key}</span><span class="cnt">${c}</span>`;
    btn.onclick = () => { shotFilter = key; renderGallery(); };
    fwrap.appendChild(btn);
  }

  const q = (document.getElementById("shotSearch").value || "").trim().toLowerCase();
  filteredShots = STATE.screenshots.filter(s => {
    if (shotFilter !== "all" && s.category !== shotFilter) return false;
    if (q && !s.rel.toLowerCase().includes(q)) return false;
    return true;
  });

  const grid = document.getElementById("shotGrid");
  grid.innerHTML = "";
  for (let i = 0; i < filteredShots.length; i++) {
    const s = filteredShots[i];
    const card = document.createElement("div");
    card.className = "shot-card";
    card.innerHTML = `
      <img class="shot-thumb" src="${s.url}?t=${Math.floor(s.mtime)}" loading="lazy" />
      <div class="shot-meta">
        <div class="shot-name" title="${s.rel}">${s.name}</div>
        <div class="shot-sub">
          <span class="${s.is_fresh ? 'tag-fresh' : ''}">${CAT_LABELS[s.category] || s.category}</span>
          <span>${s.size_kb} KB</span>
        </div>
      </div>
    `;
    card.onclick = () => openLightboxIndex(i);
    grid.appendChild(card);
  }
}

function renderHistory() {
  const wrap = document.getElementById("historyList");
  document.getElementById("histCountBadge").textContent = STATE.jobs.length ? `(${STATE.jobs.length})` : "";
  wrap.innerHTML = "";
  if (!STATE.jobs.length) {
    wrap.innerHTML = `<div style="color:var(--muted);">아직 실행 기록이 없습니다.</div>`;
    return;
  }
  for (const j of STATE.jobs) {
    const div = document.createElement("div");
    div.className = "history-item";
    const cls = (j.status === "done" || j.status === "launched") ? "ok" : j.status === "running" ? "run" : "err";
    div.innerHTML = `
      <div style="display:flex;justify-content:space-between;align-items:center;gap:6px;">
        <strong>${j.project} · ${j.mode}${j.behavior ? " · " + j.behavior : ""}</strong>
        <span class="badge ${cls}">${j.status.toUpperCase()} (${Math.round(j.elapsed_ms)}ms)</span>
      </div>
      <div style="font-family:var(--mono);font-size:11px;color:var(--muted);word-break:break-all;">${j.display_cmd}</div>
    `;
    div.onclick = () => {
      switchTab("launcher");
      updateJobUI(j);
    };
    wrap.appendChild(div);
  }
}

function openLightboxIndex(idx) {
  if (idx < 0 || idx >= filteredShots.length) return;
  lbIndex = idx;
  const s = filteredShots[idx];
  document.getElementById("lbTitle").textContent = `${s.name} (${s.size_kb} KB)`;
  document.getElementById("lbPath").textContent = "test-results/" + s.rel;
  document.getElementById("lbImg").src = `${s.url}?t=${Math.floor(s.mtime)}`;
  document.getElementById("lightbox").classList.remove("hidden");
}

function openLightboxByRel(rel) {
  let idx = filteredShots.findIndex(s => s.rel === rel);
  if (idx < 0) {
    filteredShots = STATE.screenshots.slice();
    idx = filteredShots.findIndex(s => s.rel === rel);
  }
  if (idx >= 0) openLightboxIndex(idx);
}

function renderAllLauncher() {
  renderProjects();
  renderModes();
  renderOptions();
  refreshCmdPreview();
}

async function loadState(resetUI = true) {
  STATE = await api("/api/state");
  document.getElementById("shotCountBadge").textContent = `(${STATE.screenshots.length})`;
  if (resetUI) {
    resetFlagsForMode(selMode);
    renderAllLauncher();
  } else {
    renderProjects();
  }
  renderGallery();
  renderHistory();
}

document.querySelectorAll(".tab-btn").forEach(b => b.onclick = () => switchTab(b.dataset.tab));
document.getElementById("behaviorSelect").onchange = (e) => { selBehavior = e.target.value; refreshCmdPreview(); };
document.getElementById("rhiSelect").onchange = () => refreshCmdPreview();
["extraArgs", "targetPid", "simSteps", "simExpect", "capWidth", "capHeight", "capFrames"].forEach(id => {
  document.getElementById(id).oninput = () => refreshCmdPreview();
});
document.getElementById("shotSearch").oninput = () => renderGallery();
document.getElementById("btnRun").onclick = () => runCommand();
document.getElementById("btnQuickShot").onclick = () => runCommand("capture");
document.getElementById("btnCopy").onclick = async () => {
  const txt = document.getElementById("cmdPreview").textContent;
  try {
    await navigator.clipboard.writeText(txt);
    setRunBadge("ok", "COPIED!");
  } catch {
    setRunBadge("run", "COPY FAILED");
  }
};
document.getElementById("btnStop").onclick = async () => {
  if (activeJobId) await api("/api/stop/" + activeJobId, { method: "POST" });
};
document.getElementById("btnClearOut").onclick = () => {
  document.getElementById("outputConsole").textContent = "";
  setRunBadge("", "IDLE");
};
document.getElementById("btnRefreshShots").onclick = () => loadState(false);
document.getElementById("lbClose").onclick = () => document.getElementById("lightbox").classList.add("hidden");
document.getElementById("lbPrev").onclick = () => openLightboxIndex((lbIndex - 1 + filteredShots.length) % filteredShots.length);
document.getElementById("lbNext").onclick = () => openLightboxIndex((lbIndex + 1) % filteredShots.length);
document.getElementById("lbUseProject").onclick = () => {
  if (lbIndex >= 0 && filteredShots[lbIndex]) {
    selProject = filteredShots[lbIndex].project_hint || "hero";
    document.getElementById("lightbox").classList.add("hidden");
    switchTab("launcher");
    renderAllLauncher();
  }
};
document.addEventListener("keydown", (e) => {
  if (document.getElementById("lightbox").classList.contains("hidden")) return;
  if (e.key === "Escape") document.getElementById("lightbox").classList.add("hidden");
  if (e.key === "ArrowLeft") document.getElementById("lbPrev").click();
  if (e.key === "ArrowRight") document.getElementById("lbNext").click();
});

loadState(true);
</script>
</body>
</html>
"""


class LauncherHandler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: Any) -> None:
        return  # Keep daemon console quiet

    def _send_json(self, data: Any, status: int = 200) -> None:
        raw = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def _read_json(self) -> dict[str, Any]:
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length <= 0 or length > 262144:
            return {}
        raw = self.rfile.read(length)
        return json.loads(raw.decode("utf-8"))

    def do_GET(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path in ("/", "/index.html"):
            raw = HTML_PAGE.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)
            return

        if path == "/api/state":
            proj_list = []
            for p in PROJECTS:
                proj_list.append({
                    "id": p["id"],
                    "label": p["label"],
                    "subtitle": p["subtitle"],
                    "path": str(p["path"]),
                    "default_behavior": p["default_behavior"],
                    "has_play": bool(p["has_play"]),
                    "behaviors": _list_behaviors(p["path"]),
                    "godot_suites": p["godot_suites"],
                })
            with JOBS_LOCK:
                jobs = [dict(JOBS[jid]) for jid in JOB_ORDER if jid in JOBS]
            self._send_json({
                "ok": True,
                "motion_root": str(MOTION_ROOT),
                "projects": proj_list,
                "modes": MODES,
                "screenshots": _list_screenshots(),
                "jobs": jobs,
            })
            return

        if path.startswith("/api/job/"):
            jid = path[len("/api/job/"):]
            with JOBS_LOCK:
                j = JOBS.get(jid)
            if j is None:
                self._send_json({"ok": False, "error": "Job not found"}, 404)
            else:
                self._send_json({"ok": True, "job": dict(j)})
            return

        if path.startswith("/shot/"):
            rel = urllib.parse.unquote(path[len("/shot/"):])
            try:
                target = (TEST_RESULTS_DIR / rel).resolve()
                root_resolved = TEST_RESULTS_DIR.resolve()
                if not target.is_relative_to(root_resolved) or target.suffix.lower() != ".png" or not target.is_file():
                    self.send_error(404)
                    return
                raw = target.read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "image/png")
                self.send_header("Cache-Control", "no-cache")
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)
            except OSError:
                self.send_error(404)
            return

        self.send_error(404)

    def do_POST(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path == "/api/preview-cmd":
            try:
                body = self._read_json()
                spec = build_command(body)
                self._send_json({"ok": True, **spec})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 400)
            return

        if path == "/api/run":
            try:
                body = self._read_json()
                job = start_job(body)
                self._send_json({"ok": True, "job": job})
            except Exception as exc:
                self._send_json({"ok": False, "error": str(exc)}, 400)
            return

        if path.startswith("/api/stop/"):
            jid = path[len("/api/stop/"):]
            self._send_json(stop_job(jid))
            return

        self.send_error(404)


def main() -> int:
    ap = argparse.ArgumentParser(description="MotionStudio Screenshot & CMD Launcher Server")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=17680)
    args = ap.parse_args()

    srv = ThreadingHTTPServer((args.host, args.port), LauncherHandler)
    print(f"MOTION_LAUNCHER_READY http://{args.host}:{args.port}", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        srv.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
