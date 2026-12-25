#!/usr/bin/env python3
"""PlayForge 엔진 패치 회귀 시험 실행기 (Python 3 표준 라이브러리만 사용).

사용법:
    python playforge/tests/run.py [--godot PATH] [--quick] [--only SUITE[,SUITE]] [--repeat N]

편집기 실행 파일 결정 순서: --godot 인자 > 환경 변수 GODOT_BIN > <저장소>/bin/godot.windows.editor.x86_64.console.exe
결과: playforge/tests/results/latest.json (git 제외). 실패·중단이 하나라도 있으면 종료 코드 1.
자세한 설명은 같은 폴더의 README.md.
"""

from __future__ import annotations

import argparse
import datetime as _dt
import json
import os
import subprocess
import sys
import time
from pathlib import Path

TESTS_DIR = Path(__file__).resolve().parent
PROJECT_DIR = TESTS_DIR / "project"
ANIMATION_PROJECT = TESTS_DIR.parent / "animation_studio"
MOTION_PROJECT = TESTS_DIR.parent / "motion_studio"
MOTION_SAMPLES = MOTION_PROJECT / "samples"
MOTION_SAMPLE_HERO = MOTION_SAMPLES / "hero"
MOTION_SAMPLE_NINJA = MOTION_SAMPLES / "ninja"
MOTION_SAMPLE_SOLDIER = MOTION_SAMPLES / "soldier"
MOTION_SAMPLE_RALLY_ON = MOTION_SAMPLES / "rally_on"
MOTION_SAMPLE_HAVOK = MOTION_SAMPLES / "havok_demos"
REPO_ROOT = TESTS_DIR.parent.parent
RESULTS_DIR = TESTS_DIR / "results"
DEFAULT_BIN = REPO_ROOT / "bin" / "godot.windows.editor.x86_64.console.exe"
PREFIX = "PFTEST "

# name, scene, 추가 엔진 인자, 사용자 인자(-- 뒤), 제한 시간(초), 지키는 커밋
SUITES = [
    ("avatar_bootstrap", "res://avatar/bootstrap_empty_3d.tscn", [], [], 60, "a18fb005 fe0b4fe1 ed003ce5"),
    ("avatar_bootstrap_cli_portrait", "res://avatar/bootstrap_empty_3d.tscn", [], ["--avatar-presentation-mode=upper_body"], 60, "fe0b4fe1"),
    ("avatar_seal", "res://avatar/avatar_seal.tscn", [], [], 60, "a18fb005"),
    ("corehud_seal", "res://avatar/corehud_seal.tscn", [], [], 60, "a18fb005 fe0b4fe1"),
    ("portrait_seal", "res://avatar/portrait_seal.tscn", [], [], 60, "fe0b4fe1"),
    ("portrait_mode_switch", "res://avatar/portrait_mode_switch.tscn", [], [], 60, "fe0b4fe1"),
    ("sealed_parent_free", "res://avatar/sealed_parent_free.tscn", [], [], 60, "a18fb005"),
    ("hide_budget", "res://avatar/hide_budget.tscn", [], [], 120, "ed003ce5"),
    ("vfs_seal", "res://avatar/vfs_seal.tscn", [], [], 60, "a18fb005"),
    ("seal_gaps", "res://avatar/seal_gaps.tscn", [], [], 60, "a18fb005 (관찰 전용)"),
    # 물리 스위트는 --fixed-fps 로 실시간 동기화를 끄고 최대 속도로 틱을 돌린다(틱 수는 같으므로 결과도 같다).
    ("jolt_api", "res://jolt/jolt_api.tscn", ["--fixed-fps", "60"], [], 120, "83f5f345 e7a83dd7"),
    ("jolt_determinism", "res://jolt/jolt_determinism.tscn", ["--fixed-fps", "60"], [], 300, "83f5f345 c9050da1 e7a83dd7"),
    ("jolt_contacts", "res://jolt/jolt_contacts.tscn", ["--fixed-fps", "60"], [], 120, "c9050da1"),
    ("jolt_stage5_safety", "res://jolt/jolt_stage5_safety.tscn", ["--fixed-fps", "60"], [], 120, "stage5"),
    ("jolt_manual_step_snapshot", "res://jolt/jolt_manual_step_snapshot.tscn", ["--fixed-fps", "60"], [], 180, "imp12"),
    ("jolt_joint_stability", "res://jolt/jolt_joint_stability.tscn", ["--fixed-fps", "60"], [], 180, "imp12"),
    ("jolt_stage7_ab", "res://jolt/jolt_stage7_ab.tscn", ["--fixed-fps", "60"], [], 180, "stage7"),
    ("enet_rpc_netdebug", "res://network/net_debug.tscn", [], [], 60, "Forge-Refactoring-Multiplayer E3"),
    ("animation_coexistence", "res://tests/coexistence.tscn", ["--fixed-fps", "60"], [], 30, "Animation Studio", ANIMATION_PROJECT),
    ("animation_graph_rewind", "res://tests/graph_rewind.gd", ["--fixed-fps", "60"], [], 30, "Animation Studio Stage 2", ANIMATION_PROJECT),
    ("animation_crowd_benchmark", "res://tests/crowd_benchmark.gd", ["--fixed-fps", "60"], [], 60, "Animation Studio Stage 3", ANIMATION_PROJECT),
    ("animation_active_ragdoll", "res://tests/active_ragdoll.gd", ["--fixed-fps", "60"], [], 30, "Animation Studio Stage 3", ANIMATION_PROJECT),
    ("animation_havok_demo", "res://tests/havok_demo.gd", ["--fixed-fps", "60"], [], 30, "Animation Studio", ANIMATION_PROJECT),
    ("animation_hero_behavior", "res://tests/hero_behavior.gd", ["--fixed-fps", "60"], [], 90, "Hero locomotion and IK", ANIMATION_PROJECT),
    ("animation_hero_behavior_native", "res://tests/hero_behavior.gd", ["--fixed-fps", "60"], ["--native"], 90, "Havok Hero Behavior SDK", ANIMATION_PROJECT),
    ("animation_hero_parity", "res://tests/hero_parity.gd", ["--fixed-fps", "60"], [], 90, "Havok Hero SDK", ANIMATION_PROJECT),
    ("animation_hero_same_asset", "res://tests/hero_same_asset_verify.gd", ["--fixed-fps", "60"], [], 90, "Havok Hero Same-Asset Perf+Pos", ANIMATION_PROJECT),
    ("animation_hero_studio", "res://tests/hero_locomotion_studio.gd", ["--fixed-fps", "60"], [], 60, "Hero Editor State-Machine Rewind", ANIMATION_PROJECT),
    ("animation_quadruped_locomotor", "res://tests/quadruped_locomotor.gd", ["--fixed-fps", "60"], [], 60, "Procedural Quadruped Locomotor", ANIMATION_PROJECT),
    ("animation_soldier_compare", "res://tests/soldier_demo_compare.gd", ["--fixed-fps", "60"], [], 90, "Soldier 114-Bone Native & Compare", ANIMATION_PROJECT),
    ("animation_character_roster", "res://tests/character_roster_verify.gd", ["--fixed-fps", "60"], [], 120, "All 30 Havok Characters Native Roster", ANIMATION_PROJECT),
    ("animation_havok_port_parity", "res://tests/havok_port_parity_verify.gd", ["--fixed-fps", "60"], [], 120, "414 Havok Ports Same-Asset & Godot Standard Coord/Cam/Loop Parity", ANIMATION_PROJECT),
    ("animation_havok_behavior_1to1", "res://tests/havok_behavior_1to1_verify.gd", ["--fixed-fps", "60"], [], 120, "Real Havok C++ SDK vs Godot Port 1:1 Event Timing & Position Parity", ANIMATION_PROJECT),
    ("animation_hero_arena", "res://tests/hero_arena_lua_verify.gd", ["--fixed-fps", "60"], [], 90, "Hero Environment Map & 10 Lua Scripts Restored", ANIMATION_PROJECT),
    ("animation_hero_ai_pathfinding", "res://tests/hero_ai_pathfinding_verify.gd", ["--fixed-fps", "60"], [], 120, "AI Pathfinding + Spatial Analysis + Behavior Hero Full-Map", ANIMATION_PROJECT),
    ("animation_editor_docks", "res://tests/editor_docks_verify.gd", ["--fixed-fps", "60"], [], 90, "Standard Godot 3D Viewport & Dockable Addon Panels", ANIMATION_PROJECT),
    ("animation_motion_v3", "res://tests/motion_journal_v3_verify.gd", ["--fixed-fps", "60"], [], 90, "PlayForge Motion Studio v3 UI, Journal & Agent Replay", ANIMATION_PROJECT),
    ("animation_gallery", "res://tests/animation_gallery.gd", ["--fixed-fps", "60"], [], 120, "Animation Studio", ANIMATION_PROJECT),
    ("animation_pose_parity", "res://tests/native_parity.gd", ["--fixed-fps", "60"], [], 30, "Animation Studio", ANIMATION_PROJECT),
    ("animation_compressed_parity", "res://tests/native_parity.gd", ["--fixed-fps", "60"], ["--compressed"], 30, "Animation Studio", ANIMATION_PROJECT),
    ("motion_studio_ball_simulator", "res://tests/ball_simulator.gd", ["--fixed-fps", "60"], [], 60, "Motion Studio RallyOn BallSimulator A/B", MOTION_SAMPLE_RALLY_ON),
    ("motion_studio_rally_tools", "res://tests/rally_tools.gd", ["--fixed-fps", "60"], [], 60, "Motion Studio RallyOn Drills & Highlight Replay", MOTION_SAMPLE_RALLY_ON),
    ("motion_studio_tennis", "res://tests/tennis.gd", ["--fixed-fps", "60"], [], 120, "Motion Studio RallyOn Singles Match & Motion States", MOTION_SAMPLE_RALLY_ON),
    ("motion_studio_replay", "res://addons/motion_studio/tools/replay_history.gd", ["--fixed-fps", "60"], ["RallyPlayer.json", "--exit"], 60, "Motion Studio RallyPlayer 75-Step History Replay", MOTION_SAMPLE_RALLY_ON),
    ("motion_studio_hat_parity", "res://tests/hat_parity.gd", ["--fixed-fps", "60"], [], 60, "Motion Studio StateMachine/Viewer/Timeline/Record/Shortcuts Parity", MOTION_SAMPLE_RALLY_ON),
    ("motion_studio_has_pie_live_link", "res://tests/has_pie_live_link.gd", ["--fixed-fps", "60"], [], 60, "Motion Studio Runtime Parity + Multi-Instance/Multi-Studio PIE Live Link", MOTION_SAMPLE_RALLY_ON),
    ("motion_studio_document_ssot", "res://tests/document_ssot_sync.gd", ["--fixed-fps", "60"], [], 60, "Motion Studio Save-Point SSOT, Per-File Collab Lock, Unlock Request, Force Steal & Idle Auto-Release", MOTION_SAMPLE_RALLY_ON),
    ("motion_studio_hero_tutorials", "res://tests/hero_tutorials_and_layout.gd", ["--fixed-fps", "60"], [], 120, "Hero Sample Project (23 Behaviors, PoseMirror/LookAt/Nested Refs & Layout)", MOTION_SAMPLE_HERO),
    ("motion_studio_ninja_parity", "res://tests/ninja_demo_parity.gd", ["--fixed-fps", "60"], [], 120, "Ninja Sample Project (16 Behaviors, HandIK, 4-Way Move, Ragdoll Detach & PoseMatching)", MOTION_SAMPLE_NINJA),
    ("motion_studio_soldier_parity", "res://tests/soldier_demo_parity.gd", ["--fixed-fps", "60"], [], 90, "Soldier Sample Project (2 Behaviors, Multi-Layer Upper Body & GDScript Hooks)", MOTION_SAMPLE_SOLDIER),
    ("motion_studio_havok_toolassets_full", "res://tests/havok_toolassets_full_parity.gd", ["--fixed-fps", "60"], [], 180, "Havok Demos Sample Project (7 Demo Groups x 15 Behaviors Parity & Authoring UI)", MOTION_SAMPLE_HAVOK),
    ("motion_studio_v6_and_cook", "res://tests/motionflow_v6_and_cook.gd", ["--fixed-fps", "60"], [], 180, "MotionFlow v6 Authoring SSOT, Godot Native .res Cook, Take v4 & Split PCK Parity", MOTION_SAMPLE_HAVOK),
    ("motion_studio_runtime_link_spec", "res://addons/motion_studio/tools/runtime_link_spec_test.gd", ["--fixed-fps", "60"], [], 90, "Motion Studio Common Spec: Dev Standalone 2-Process Read-Only Runtime Link, GUID/Name/Link Matching, OOO Seq, Unsaved Protection & Skeleton 3D Limit", MOTION_SAMPLE_HERO),
    ("motion_studio_kawaii_physics", "res://addons/motion_studio/tools/kawaii_physics_test.gd", ["--fixed-fps", "60"], [], 90, "KawaiiPhysics SkeletonModifier3D Port, UE v6 graph.modifiers.json, 3 Skinned GLB Samples, X-Ray/Heatmap/Wireframe View Modes & DevOnly Gate", MOTION_PROJECT),
]

# 실행으로 관찰할 수 없는 패치(빌드 플래그 등)는 소스에 표식이 남아 있는지만 확인한다.
# 경로는 저장소 루트 기준. (커밋, 파일, 있어야 할 문자열 목록)
SOURCE_MARKERS = [
    ("a18fb005", "core/object/object.h", ["struct PlatformSealScope", "_platform_sealed"]),
    ("a18fb005", "main/main.cpp", ["--playforge-core-pack", "--playforge-ugc-pack", 'seal_prefix("addons/playforge_avatar/")']),
    ("a18fb005", "scene/main/canvas_layer.cpp", ["p_xform > 100", "CanvasLayer.layer_clamped"]),
    ("fe0b4fe1", "scene/gui/control.cpp", ["platform_min_size", "Control.set_scale"]),
    ("fe0b4fe1", "scene/main/canvas_item.cpp", ["0.85f"]),
    ("ed003ce5", "modules/playforge_core/playforge_platform.h", ["AVATAR_HIDE_MAX_BUDGET_SEC = 30.0", "AVATAR_HIDE_RECHARGE_RATE = 0.2"]),
    ("83f5f345", "modules/jolt_physics/jolt_physics_server_3d.cpp", ["JPH::JobSystemThreadPool", "batch_fill_multimesh_buffer"]),
    ("83f5f345", "modules/jolt_physics/spaces/jolt_space_3d.cpp", ["JoltPreStep"]),
    ("83f5f345", "modules/playforge_core/register_types.cpp", ["GDREGISTER_CLASS(PlayForgePhysicsBatch)"]),
    ("70892ae8", "modules/jolt_physics/SCsub", ["/arch:AVX2", "-mavx2", "-mfma"]),
    ("c9050da1", "modules/jolt_physics/spaces/jolt_contact_listener_3d.h", ["has_reported_contacts", "has_area_overlaps"]),
    ("c9050da1", "modules/jolt_physics/spaces/jolt_contact_listener_3d.cpp", ["OnContactAdded(p_body1, p_body2, p_manifold, p_settings);"]),
    ("e7a83dd7", "thirdparty/jolt_physics/Jolt/Physics/Collision/PlayForgeGskExperiment.h", ["g_playforge_gsk_mode", "PlayForgeGskStats"]),
    ("e7a83dd7", "thirdparty/jolt_physics/Jolt/Physics/PhysicsSystem.cpp", ["g_playforge_gsk_stats", "SetBodyPairGskAxis"]),
    ("e7a83dd7", "modules/playforge_core/playforge_physics_batch.cpp", ["get_jolt_narrow_stats"]),
    ("imp12", "servers/physics_3d/physics_server_3d.h", ["space_set_manual_step", "space_step", "space_capture_snapshot", "space_restore_snapshot", "space_get_capabilities"]),
    ("imp12", "modules/jolt_physics/spaces/jolt_space_3d.cpp", ["JoltBufferStateRecorder", "compute_settings_hash", "compute_topology_hash", "compute_state_hash"]),
    ("imp12", "thirdparty/jolt_physics/Jolt/Physics/Constraints/ContactConstraintManager.cpp", ["inStream.Write(mGskOct)", "inStream.Read(mGskOct)"]),
    ("stage7", "thirdparty/jolt_physics/Jolt/Physics/Collision/PlayForgeGskExperiment.h", ["g_playforge_stage7_flags"]),
    ("stage7", "thirdparty/jolt_physics/Jolt/Physics/PhysicsSystem.cpp", ["RunPartialIslandDeactivation", "sCollideConvexHullVsConvexHullDirect", "sCollideConvexHullVsBoxDirect"]),
    ("stage7", "thirdparty/jolt_physics/Jolt/Physics/Constraints/ConstraintPart/PointConstraintPart.h", ["SolvePositionConstraintDirect"]),
    ("stage7", "thirdparty/jolt_physics/Jolt/Physics/Constraints/ConstraintPart/HingeRotationConstraintPart.h", ["SolvePositionConstraintDirect"]),
    ("stage7", "thirdparty/jolt_physics/Jolt/Physics/Collision/Shape/ConvexHullShape.cpp", ["sMaxDotSoA", "sCollideConvexHullVsConvexHullDirect", "sCollideConvexHullVsBoxDirect"]),
    ("stage7", "thirdparty/jolt_physics/Jolt/Physics/Collision/Shape/BoxShape.cpp", ["Stage 7B-2"]),
]


def resolve_godot(arg: str | None) -> Path:
    for cand in (arg, os.environ.get("GODOT_BIN")):
        if cand:
            return Path(cand).resolve()
    return DEFAULT_BIN


def _is_motion_project(project_dir: Path) -> bool:
    return project_dir == MOTION_PROJECT or MOTION_PROJECT in project_dir.parents


def resolve_project_godot(godot: Path, project_dir: Path) -> Path:
    if _is_motion_project(project_dir):
        env_motion = os.environ.get("GODOT_MOTION_BIN")
        if env_motion:
            return Path(env_motion).resolve()
        bundled = MOTION_PROJECT / "engine" / "Godot_v4.8-stable_win64_console.exe"
        if bundled.is_file():
            return bundled
    return godot


def git_head() -> str:
    try:
        return subprocess.run(["git", "-C", str(REPO_ROOT), "rev-parse", "HEAD"], capture_output=True, text=True, check=True).stdout.strip()
    except Exception:
        return ""


def run_suite(godot: Path, name: str, scene: str, engine_args: list[str], user_args: list[str], timeout: int, project_dir: Path = PROJECT_DIR, rhi: str | None = None) -> dict:
    godot = resolve_project_godot(godot, project_dir)
    entry = ["--script", scene] if scene.endswith(".gd") else [scene]
    render_args: list[str]
    if rhi:
        render_args = [] if rhi == "default" else ["--rendering-driver", rhi]
    else:
        render_args = ["--headless"]
    cmd = [str(godot), *render_args, *engine_args, "--path", str(project_dir), *entry]
    if user_args:
        cmd += ["--", *user_args]
    t0 = time.monotonic()
    timed_out = False
    try:
        proc = subprocess.run(cmd, capture_output=True, timeout=timeout)
        out = proc.stdout.decode("utf-8", "replace")
        err = proc.stderr.decode("utf-8", "replace")
        rc = proc.returncode
    except subprocess.TimeoutExpired as e:
        timed_out = True
        out = (e.stdout or b"").decode("utf-8", "replace")
        err = (e.stderr or b"").decode("utf-8", "replace")
        rc = None
    elapsed = time.monotonic() - t0

    records = []
    for line in out.splitlines():
        if line.startswith(PREFIX):
            try:
                records.append(json.loads(line[len(PREFIX):]))
            except json.JSONDecodeError:
                records.append({"status": "FAIL", "test": "unparseable_output", "detail": line})
    if _is_motion_project(project_dir) and not records:
        for line in out.splitlines():
            s = line.strip()
            if s.startswith("PASS: "):
                records.append({"status": "PASS", "test": s[6:].strip(), "detail": ""})
            elif s.startswith("FAIL: ") or s.startswith("FAILED "):
                records.append({"status": "FAIL", "test": s.split(" ", 1)[1].strip(), "detail": ""})
            elif s.startswith("A/B shots "):
                ok_ab = "mismatches 0" in s and rc == 0
                records.append({"status": "PASS" if ok_ab else "FAIL", "test": "ball_simulator_ab", "detail": s})
            elif s.startswith("MOVE peak ") or s.startswith("FAULT, ") or s.startswith("RESULT ") or s.startswith("NO RETURNS "):
                records.append({"status": "PASS", "test": s.split(" ", 2)[0].lower(), "detail": s})
            elif s.startswith("reference ") or s.startswith("native ") or s == "Replay, camera, tick and live restore OK":
                records.append({"status": "PASS", "test": s[:48], "detail": s})
            elif s.startswith("REPLAY count="):
                ok_rep = "error=" in s and s.endswith("error=") and rc == 0
                records.append({"status": "PASS" if ok_rep else "FAIL", "test": "history_replay", "detail": s})
        m_pass = sum(1 for r in records if r.get("status") == "PASS")
        m_fail = sum(1 for r in records if r.get("status") == "FAIL")
        if m_pass + m_fail > 0 and not timed_out:
            records.append({"status": "SUMMARY", "pass": m_pass, "fail": m_fail})
    tests = [r for r in records if r.get("status") in ("PASS", "FAIL")]
    summary = next((r for r in records if r.get("status") == "SUMMARY"), None)
    start = next((r for r in records if r.get("status") == "START"), {})
    problems = []
    if project_dir == ANIMATION_PROJECT and "ERROR:" in err:
        problems.append("engine reported an error")
    if timed_out:
        problems.append(f"timeout after {timeout}s")
    elif summary is None:
        problems.append(f"no SUMMARY line: engine exited abnormally (exit code {rc} = 0x{(rc or 0) & 0xFFFFFFFF:08X})")
    if any(r["status"] == "FAIL" for r in tests):
        problems.append("failed checks")
    if summary is not None and not timed_out and rc != (1 if summary.get("fail", 0) else 0):
        problems.append(f"exit code {rc} does not match summary")
    last_running = next((r for r in reversed(records) if r.get("status") in ("PASS", "FAIL", "INFO")), None)
    return {
        "suite": name,
        "scene": scene,
        "command": cmd,
        "ok": not problems,
        "problems": problems,
        "exit_code": rc,
        "seconds": round(elapsed, 2),
        "engine_hash": start.get("engine", ""),
        "tests": tests,
        "info": [r for r in records if r.get("status") == "INFO"],
        "gaps": [r for r in records if r.get("status") == "GAP"],
        "not_covered": [r for r in records if r.get("status") == "NOT_COVERED"],
        "last_record_before_exit": last_running if summary is None else None,
        "stderr_tail": "\n".join(err.splitlines()[-15:]) if problems else "",
    }


def check_source_markers() -> dict:
    tests = []
    for commit, rel, needles in SOURCE_MARKERS:
        path = REPO_ROOT / rel
        text = path.read_text(encoding="utf-8", errors="replace") if path.is_file() else None
        missing = [n for n in needles if text is None or n not in text]
        tests.append({
            "status": "PASS" if not missing else "FAIL",
            "suite": "source_markers",
            "test": f"{rel}",
            "commit": commit,
            "detail": "file missing" if text is None else (f"missing: {missing}" if missing else f"{len(needles)} marker(s) present"),
        })
    ok = all(t["status"] == "PASS" for t in tests)
    return {"suite": "source_markers", "ok": ok, "problems": [] if ok else ["missing source markers"], "tests": tests,
            "info": [], "gaps": [], "not_covered": [], "seconds": 0.0}


def cross_process_determinism(runs: list[dict]) -> dict:
    """같은 스위트를 두 프로세스로 돌린 결과의 xproc_hash 비교."""
    hashes = []
    for r in runs:
        h = {i["test"]: i["data"].get("xproc_hash") for i in r["info"] if isinstance(i.get("data"), dict) and "xproc_hash" in i["data"]}
        hashes.append(h)
    tests = []
    keys = sorted(set().union(*hashes)) if hashes else []
    for k in keys:
        vals = [h.get(k) for h in hashes]
        same = len(vals) >= 2 and None not in vals and len(set(vals)) == 1
        tests.append({"status": "PASS" if same else "FAIL", "suite": "jolt_determinism_cross_process", "test": k.replace("xproc_hash_", "cross_process_hash_equal_"),
                      "commit": "83f5f345 c9050da1 e7a83dd7", "detail": " vs ".join((v or "missing")[:16] for v in vals)})
    if not tests:
        tests.append({"status": "FAIL", "suite": "jolt_determinism_cross_process", "test": "hashes_collected", "commit": "83f5f345", "detail": "no xproc_hash records"})
    ok = all(t["status"] == "PASS" for t in tests)
    return {"suite": "jolt_determinism_cross_process", "ok": ok, "problems": [] if ok else ["cross-process hash mismatch"], "tests": tests,
            "info": [], "gaps": [], "not_covered": [], "seconds": 0.0}


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        try:
            # 파이프로 받을 때도 한국어가 깨지지 않게 UTF-8 로 쓴다(콘솔 직접 출력은 영향 없음).
            stream.reconfigure(encoding="utf-8", errors="replace")
        except Exception:  # noqa: BLE001
            pass
    ap = argparse.ArgumentParser(description="PlayForge engine patch regression tests")
    ap.add_argument("--godot", help="Godot editor binary (default: env GODOT_BIN, else <repo>/bin/godot.windows.editor.x86_64.console.exe)")
    ap.add_argument("--quick", action="store_true", help="skip the ~30 s hide-budget exhaustion check")
    ap.add_argument("--only", help="comma-separated suite names")
    ap.add_argument("--repeat", type=int, default=1, help="run every suite N times (stability)")
    ap.add_argument("--rhi", choices=["default", "opengl3", "vulkan", "d3d12"], help="run with real GPU RHI rendering instead of --headless")
    ap.add_argument("--output", default=str(RESULTS_DIR / "latest.json"))
    args = ap.parse_args()

    godot = resolve_godot(args.godot)
    only = set(args.only.split(",")) if args.only else None
    motion_only = bool(only) and all(
        any(s[0] == name and len(s) > 6 and _is_motion_project(s[6]) for s in SUITES)
        for name in only
    )
    if motion_only and not godot.is_file():
        godot = resolve_project_godot(godot, MOTION_PROJECT)
    if not godot.is_file():
        print(f"Godot binary not found: {godot}", file=sys.stderr)
        return 2
    try:
        version = subprocess.run([str(godot), "--headless", "--version"], capture_output=True, timeout=60).stdout.decode("utf-8", "replace").strip().splitlines()[-1]
    except Exception as e:  # noqa: BLE001
        version = f"unknown ({e})"
    head = git_head()

    results = []
    if only is None or "source_markers" in only:
        results.append(check_source_markers())
    det_runs = []
    for rep in range(max(1, args.repeat)):
        for name, scene, eargs, uargs, timeout, guards, *project in SUITES:
            if name == "animation_hero_behavior_native" and only is None:
                continue
            if name == "animation_hero_parity" and only is None and not (ANIMATION_PROJECT / "hero/generated/oracle.json").is_file():
                print(f"[skip] {name} requires optional local SDK oracle.json")
                continue
            if only and name not in only:
                continue
            uargs = list(uargs) + (["--quick"] if args.quick and name == "hide_budget" else [])
            # 결정성 스위트는 프로세스 간 비교를 위해 반복 횟수와 상관없이 최소 2회 돈다.
            n = 2 if name == "jolt_determinism" and args.repeat == 1 else 1
            for k in range(n):
                label = name if (rep == 0 and k == 0) else f"{name}#{rep * n + k + 1}"
                print(f"[run] {label}{' (RHI=' + args.rhi + ')' if args.rhi else ''} ...", flush=True)
                pdir = project[0] if project else PROJECT_DIR
                r = run_suite(godot, name, scene, eargs, uargs, timeout, pdir, rhi=args.rhi)
                r["label"] = label
                r["guards"] = guards
                results.append(r)
                if name == "jolt_determinism":
                    det_runs.append(r)
                print(f"      {'ok' if r['ok'] else 'FAIL'}  {sum(t['status'] == 'PASS' for t in r['tests'])} pass / "
                      f"{sum(t['status'] == 'FAIL' for t in r['tests'])} fail  {r['seconds']}s  {'; '.join(r['problems'])}", flush=True)
    if len(det_runs) >= 2:
        results.append(cross_process_determinism(det_runs))

    engine_hashes = sorted({r.get("engine_hash", "") for r in results if r.get("engine_hash")})
    binary_matches_head = bool(head) and engine_hashes == [head]
    overall_ok = all(r["ok"] for r in results)
    report = {
        "timestamp": _dt.datetime.now().astimezone().isoformat(timespec="seconds"),
        "godot_binary": str(godot),
        "godot_version": version,
        "engine_hash_reported": engine_hashes,
        "repo_head": head,
        "binary_matches_repo_head": binary_matches_head,
        "ok": overall_ok,
        "suites": results,
    }
    out = Path(args.output)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")

    print()
    print(f"Godot: {version}  ({godot})")
    print(f"engine hash {engine_hashes} vs repo HEAD {head[:12]}: {'match' if binary_matches_head else 'MISMATCH (runtime results describe the binary, not HEAD)'}")
    print(f"{'suite':40} {'result':6} {'pass':>5} {'fail':>5}  guards")
    for r in results:
        print(f"{r.get('label', r['suite']):40} {'ok' if r['ok'] else 'FAIL':6} {sum(t['status'] == 'PASS' for t in r['tests']):5d} "
              f"{sum(t['status'] == 'FAIL' for t in r['tests']):5d}  {r.get('guards', '')}")
        for t in r["tests"]:
            if t["status"] == "FAIL":
                print(f"    FAIL {t['test']} [{t.get('commit', '')}] {t.get('detail', '')}")
        for p in r["problems"]:
            if p != "failed checks":
                print(f"    !! {p}")
                if r.get("last_record_before_exit"):
                    print(f"       last record: {json.dumps(r['last_record_before_exit'], ensure_ascii=False)}")
    gaps = [g for r in results if r.get("label", r["suite"]) == r["suite"] for g in r["gaps"]]
    if gaps:
        print("\nGAP (관찰, 판정 없음):")
        for g in gaps:
            print(f"    {g['suite']}::{g['test']} [{g.get('commit', '')}] {g.get('detail', '')}")
    nc = [g for r in results if r.get("label", r["suite"]) == r["suite"] for g in r["not_covered"]]
    if nc:
        print("\nNOT_COVERED:")
        for g in nc:
            print(f"    {g['suite']}::{g['test']} [{g.get('commit', '')}] {g.get('detail', '')}")
    print(f"\n{'ALL GREEN' if overall_ok else 'FAILURES PRESENT'} -> {out}")
    return 0 if overall_ok else 1


if __name__ == "__main__":
    sys.exit(main())
