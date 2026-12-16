"""MotionStudio Headless-First CLI (`ms.cmd` / `motion_cli.py`).

Fast pure-Python path (<100 ms, 0 Godot startup) for:
  ls, inspect, graph, validate, patch, state, link, lock
Godot --headless path (~1-2 s) for:
  cook, pack, sim
Optional Live Studio TCP path (127.0.0.1:17643) for:
  live reload, live status, live event, live var
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path
from typing import Any

TOOLS_DIR = Path(__file__).resolve().parent
ADDON_ROOT = TOOLS_DIR.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import motionflow_sdk as sdk  # noqa: E402


def _godot_console_exe(root: Path) -> Path:
    local_exe = root / "engine" / "Godot_v4.8-stable_win64_console.exe"
    if local_exe.is_file():
        return local_exe
    return ADDON_ROOT / "engine" / "Godot_v4.8-stable_win64_console.exe"


def _emit(data: Any, as_json: bool) -> None:
    if as_json:
        print(json.dumps(data, indent=2, ensure_ascii=False))
    elif isinstance(data, str):
        print(data)
    else:
        print(json.dumps(data, indent=2, ensure_ascii=False))


def _load_ops_arg(raw: str) -> list[dict[str, Any]]:
    txt = Path(raw[1:]).read_text(encoding="utf-8") if raw.startswith("@") else raw
    parsed = json.loads(txt)
    if not isinstance(parsed, list):
        raise ValueError("ops must be a JSON array")
    return parsed


def cmd_ls(args: argparse.Namespace) -> int:
    with sdk.MotionProject.open() as proj:
        rows = proj.list_characters(project=args.project)
    if args.json:
        _emit({"ok": True, "count": len(rows), "characters": rows}, True)
    else:
        for r in rows:
            lk = " [LOCKED]" if r["locked"] else ""
            print(f"{r['stem']:<40} proj={r['project']:<18} asset={r['asset']:<18} S={r['state_count']:<2} T={r['transition_count']:<2}{lk}")
    return 0


def cmd_inspect(args: argparse.Namespace) -> int:
    with sdk.MotionProject.open() as proj:
        h = proj.get(args.id)
        if args.full:
            out = {"ok": True, "character": h.char_doc, "state_machine": h.st_doc, "layout": h.layout_doc}
        else:
            out = {"ok": True, **h.summary(), "transitions": list(h.transitions.keys()), "inputs": h.st_doc.get("inputs", {})}
    _emit(out, args.json)
    return 0


def cmd_graph(args: argparse.Namespace) -> int:
    with sdk.MotionProject.open() as proj:
        h = proj.get(args.id)
        if args.json and not args.mermaid:
            _emit({"ok": True, "id": h.stem, "mermaid": h.to_mermaid()}, True)
        elif args.json and args.mermaid:
            _emit({"ok": True, "id": h.stem, "mermaid": h.to_mermaid()}, True)
        else:
            print(h.to_mermaid())
    return 0


def cmd_validate(args: argparse.Namespace) -> int:
    with sdk.MotionProject.open() as proj:
        stems = None if (args.all or not args.id) else [proj.get(args.id).stem]
        rep = proj.validate_all(stems=stems, contract=args.contract)
    if args.json:
        _emit(rep, True)
    else:
        status = "OK" if rep["ok"] else "FAIL"
        print(f"VALIDATE {status}: checked={rep['checked_count']} errors={rep['error_count']} warnings={rep['warning_count']} ({rep['elapsed_ms']} ms)")
        for err in rep["errors"]:
            print("  ERROR", err["id"], err)
    return 0 if rep["ok"] else 1


def _handle_commit_result(res: dict[str, Any], args: argparse.Namespace, stem: str) -> int:
    if not res.get("ok") and res.get("error_code") == "LOCKED_BY_STUDIO" and getattr(args, "request_unlock", False):
        locks = sdk.LockManager(sdk.default_motion_root())
        reqs = [locks.request_unlock(lk["file"], "motion_cli", "MotionFlow CLI", "CLI edit request") for lk in res.get("locks", [])]
        res["unlock_requests"] = reqs
    _emit(res, args.json)
    return 0 if res.get("ok") else 1


def _resolve_dry_run(args: argparse.Namespace) -> bool:
    if bool(getattr(args, "dry_run", False)):
        return True
    return not bool(getattr(args, "apply", False))


def _commit_with_flags(proj: sdk.MotionProject, args: argparse.Namespace) -> dict[str, Any]:
    dry = _resolve_dry_run(args)
    exp_rev = str(getattr(args, "expected_revision", "") or "")
    exp_hash = str(getattr(args, "expected_hash", "") or "")
    exp_prev = str(getattr(args, "preview", "") or "")
    return proj.commit(
        dry_run=dry,
        expected_revision=exp_rev,
        expected_semantic_hash=exp_hash,
        expected_preview=exp_prev,
    )


def cmd_patch(args: argparse.Namespace) -> int:
    ops = _load_ops_arg(args.ops)
    dry = _resolve_dry_run(args)
    with sdk.MotionProject.open(dry_run=dry, force_steal=args.force_steal, sync_v3=not args.no_sync_v3) as proj:
        h = proj.get(args.id)
        h.patch_st(ops, expected_semantic_hash=args.expected_hash or "")
        res = _commit_with_flags(proj, args)
        return _handle_commit_result(res, args, h.stem)


def cmd_state(args: argparse.Namespace) -> int:
    dry = _resolve_dry_run(args)
    with sdk.MotionProject.open(dry_run=dry, force_steal=args.force_steal, sync_v3=not args.no_sync_v3) as proj:
        h = proj.get(args.id)
        if args.action == "add":
            h.add_state(args.state_id, clip=args.clip or "", name=args.name or "", mode=args.mode or "")
        elif args.action == "rm":
            h.remove_state(args.state_id)
        res = _commit_with_flags(proj, args)
        return _handle_commit_result(res, args, h.stem)


def cmd_link(args: argparse.Namespace) -> int:
    dry = _resolve_dry_run(args)
    with sdk.MotionProject.open(dry_run=dry, force_steal=args.force_steal, sync_v3=not args.no_sync_v3) as proj:
        h = proj.get(args.id)
        if args.action == "add":
            h.add_transition(
                args.from_state, args.to_state,
                edge_id=args.edge_id or "",
                when=args.when,
                event_name=args.event or "",
                priority=args.priority,
                blend_ms=args.blend_ms,
                value=args.value,
            )
        elif args.action == "rm":
            h.remove_transition(args.edge_id or args.from_state)
        res = _commit_with_flags(proj, args)
        return _handle_commit_result(res, args, h.stem)


def cmd_profile(args: argparse.Namespace) -> int:
    res = sdk.get_profile_capabilities(args.name)
    _emit(res, args.json)
    return 0 if res.get("ok") else 1


def cmd_check_exchange(args: argparse.Namespace) -> int:
    res = sdk.check_exchange_file(args.file)
    _emit(res, args.json)
    return 0 if res.get("ok") else 1


def cmd_recover(args: argparse.Namespace) -> int:
    res = sdk.recover_rollback(name=args.name or "", apply=bool(args.apply))
    _emit(res, args.json)
    return 0 if res.get("ok") else 1


def cmd_settings(args: argparse.Namespace) -> int:
    if args.action == "project":
        res = sdk.load_project_settings()
    elif args.action == "plan":
        res = sdk.resolve_conversion_plan(
            direction=args.direction,
            profile=args.profile or "",
            source_profile=args.source_profile or "",
        )
    else:
        res = {"ok": False, "error": f"Unknown settings action {args.action}"}
    _emit(res, args.json)
    return 0 if res.get("ok") else 1


def _parse_space_arg(raw: str | None, *, fps: float | None = None, time_unit: str | None = None, meters_per_unit: float | None = None) -> dict[str, Any]:
    spec: str | dict[str, Any] | None = None
    if raw:
        s = raw.strip()
        if s.startswith("{"):
            spec = json.loads(s)
        else:
            spec = s
    resolved = sdk.resolve_space_spec(spec)
    if fps is not None:
        resolved["evaluation"]["fps"] = fps
    if time_unit:
        resolved["units"]["time"] = time_unit
    if meters_per_unit is not None:
        resolved["units"]["length"] = "custom"
        resolved["units"]["metersPerUnit"] = meters_per_unit
    errs = sdk.validate_space_block(resolved)
    if errs:
        raise ValueError("; ".join(errs))
    return resolved


def _parse_num_vec(raw: str) -> list[float]:
    s = raw.strip()
    if s.startswith("["):
        vals = json.loads(s)
        if not isinstance(vals, list):
            raise ValueError("vector must be JSON array or comma-separated numbers")
        return [float(x) for x in vals]
    return [float(part.strip()) for part in s.split(",") if part.strip()]


def _load_json_input(raw: str) -> Any:
    s = raw.strip()
    if s == "-":
        return json.loads(sys.stdin.read())
    if s.startswith("@"):
        return json.loads(Path(s[1:]).read_text(encoding="utf-8"))
    return json.loads(s)


def cmd_space(args: argparse.Namespace) -> int:
    target = str(getattr(args, "target", "") or "").strip()
    if target == "presets":
        res = sdk.make_envelope(
            ok=True, code="OK", message="space presets",
            extra={"presets": sdk.SPACE_PRESETS},
        )
        _emit(res, args.json)
        return 0
    if target == "convert":
        try:
            src_sp = _parse_space_arg(
                args.from_space,
                fps=args.from_fps,
                time_unit=args.from_time_unit,
                meters_per_unit=args.from_meters_per_unit,
            )
            dst_sp = _parse_space_arg(
                args.to_space or "unreal",
                fps=args.to_fps,
                time_unit=args.to_time_unit,
                meters_per_unit=args.to_meters_per_unit,
            )
            payload: dict[str, Any] = {}
            if args.position:
                payload["position"] = _parse_num_vec(args.position)
            dir_raw = args.direction_vec or args.conv_direction
            if dir_raw:
                payload["direction"] = _parse_num_vec(dir_raw)
            if args.rotation:
                payload["rotation"] = _parse_num_vec(args.rotation)
            if args.length is not None:
                payload["length"] = args.length
            if args.angle is not None:
                payload["angle"] = args.angle
            if args.time is not None:
                payload["time"] = args.time
            if not payload:
                res = sdk.make_envelope(
                    ok=False, code="VALIDATION_FAILED",
                    message="provide at least one of --position/--direction-vec/--rotation/--length/--angle/--time",
                    extra={"error_code": "VALIDATION_FAILED"},
                )
            else:
                res = sdk.convert_space_values(payload, from_space=src_sp, to_space=dst_sp)
        except (ValueError, json.JSONDecodeError) as exc:
            res = sdk.make_envelope(ok=False, code="VALIDATION_FAILED", message=str(exc), diagnostics=[str(exc)], extra={"error_code": "VALIDATION_FAILED"})
        _emit(res, args.json)
        return 0 if res.get("ok") else 1

    # Unified `graph.behavior.json` `ms space [NAME]` flow (1:1 Unreal CLI parity)
    stem = "" if target in ("", "show") else target
    root = sdk.default_motion_root()
    st_id = ""
    sem_hash = ""
    if stem:
        try:
            with sdk.MotionProject.open(root, dry_run=True) as proj:
                h = proj.get(stem)
                stem = h.stem
                st_id = str(h.st_doc.get("id", ""))
                sem_hash = h.semantic_hash
        except FileNotFoundError as exc:
            res = sdk.make_envelope(
                ok=False, code="DOCUMENT_NOT_FOUND", message=str(exc),
                project=root.name, document_id=stem, extra={"error_code": "DOCUMENT_NOT_FOUND"},
            )
            _emit(res, args.json)
            return 1

    conv_dir = str(getattr(args, "conv_direction", "") or "").strip().lower()
    raw_values = str(getattr(args, "values", "") or "").strip()
    if bool(conv_dir) != bool(raw_values):
        res = sdk.make_envelope(
            ok=False, code="VALIDATION_FAILED",
            message="--direction and --values must be supplied together",
            project=root.name, document_id=stem or sdk.DEFAULT_BEHAVIOR_ROOT_ID,
            extra={"error_code": "VALIDATION_FAILED"},
        )
        _emit(res, args.json)
        return 1
    if conv_dir and conv_dir not in ("import", "export"):
        res = sdk.make_envelope(
            ok=False, code="VALIDATION_FAILED",
            message=f"--direction must be 'import' or 'export', got {conv_dir!r}",
            project=root.name, document_id=stem or sdk.DEFAULT_BEHAVIOR_ROOT_ID,
            extra={"error_code": "VALIDATION_FAILED"},
        )
        _emit(res, args.json)
        return 1

    raw_settings = str(getattr(args, "settings", "") or "").strip()
    want_apply = bool(getattr(args, "apply", False)) and not bool(getattr(args, "dry_run", False))
    if want_apply:
        if not raw_settings:
            res = sdk.make_envelope(
                ok=False, code="VALIDATION_FAILED",
                message="--apply requires --settings",
                project=root.name, document_id=stem or sdk.DEFAULT_BEHAVIOR_ROOT_ID,
                extra={"error_code": "VALIDATION_FAILED"},
            )
            _emit(res, args.json)
            return 1
        if not str(getattr(args, "expected_revision", "") or "").strip() or not str(getattr(args, "preview", "") or "").strip():
            res = sdk.make_envelope(
                ok=False, code="REVISION_CONFLICT",
                message="--apply requires --expected-revision and --preview from prior preview",
                project=root.name, document_id=stem or sdk.DEFAULT_BEHAVIOR_ROOT_ID,
                extra={"error_code": "REVISION_CONFLICT", "applied": False},
            )
            _emit(res, args.json)
            return 1

    if raw_settings:
        try:
            ic_cfg = _load_json_input(raw_settings)
        except (OSError, ValueError, json.JSONDecodeError) as exc:
            code = "IO_ERROR" if isinstance(exc, OSError) else "VALIDATION_FAILED"
            res = sdk.make_envelope(
                ok=False, code=code, message=str(exc),
                project=root.name, document_id=stem or sdk.DEFAULT_BEHAVIOR_ROOT_ID,
                diagnostics=[str(exc)], extra={"error_code": code},
            )
            _emit(res, args.json)
            return 1
        res = sdk.save_behavior_root(
            ic_cfg,
            root,
            stem=stem,
            st_id=st_id,
            dry_run=(not want_apply),
            expected_revision=str(getattr(args, "expected_revision", "") or ""),
            expected_preview=str(getattr(args, "preview", "") or ""),
            expected_semantic_hash=str(getattr(args, "expected_hash", "") or ""),
            semantic_hash=sem_hash,
        )
        if not res.get("ok"):
            _emit(res, args.json)
            return 1
        active_space = res["space"]
    else:
        br = sdk.load_behavior_root(root, stem=stem)
        if not br["ok"]:
            res = sdk.make_envelope(
                ok=False, code=br.get("code", "VALIDATION_FAILED"), message="; ".join(br["errors"]),
                project=root.name, document_id=stem or sdk.DEFAULT_BEHAVIOR_ROOT_ID,
                diagnostics=br["errors"], extra={"error_code": br.get("code", "VALIDATION_FAILED")},
            )
            _emit(res, args.json)
            return 1
        active_space = br["space"]
        res = sdk.make_envelope(
            ok=True, code="OK", message="resolved behavior space",
            project=root.name, document_id=stem or str(br["behavior"]["id"]),
            base_revision=br["revision"], result_revision=br["revision"],
            extra={
                "space": active_space,
                "behavior": br["behavior"],
                "path": br["path"],
                "source": br["source"],
                "exists": br["exists"],
                "semantic_hash": sem_hash,
                "presets": sorted(sdk.SPACE_PRESETS.keys()),
            },
        )

    if conv_dir and raw_values:
        try:
            vals_obj = json.loads(raw_values)
            if not isinstance(vals_obj, dict) or not vals_obj:
                raise ValueError("--values must be a non-empty JSON object")
        except (ValueError, json.JSONDecodeError) as exc:
            res = sdk.make_envelope(
                ok=False, code="VALIDATION_FAILED", message=str(exc),
                project=root.name, document_id=stem or sdk.DEFAULT_BEHAVIOR_ROOT_ID,
                diagnostics=[str(exc)], extra={"error_code": "VALIDATION_FAILED"},
            )
            _emit(res, args.json)
            return 1
        ep = active_space[conv_dir]
        c_res = sdk.convert_space_values(vals_obj, from_space=ep["source"], to_space=ep["target"], root=root)
        if not c_res.get("ok"):
            _emit(c_res, args.json)
            return 1
        res["converted"] = c_res["converted"]
        res["conversions"] = [{"direction": conv_dir, "converted": c_res["converted"]}]

    _emit(res, args.json)
    return 0 if res.get("ok") else 1


def cmd_schema(args: argparse.Namespace) -> int:
    if args.name:
        res = sdk.load_schema(args.name)
    else:
        res = sdk.list_schemas()
    _emit(res, args.json)
    return 0 if res.get("ok") else 1


def cmd_lock(args: argparse.Namespace) -> int:
    lm = sdk.LockManager(sdk.default_motion_root())
    target = args.file if args.file.endswith(".json") else f"{args.file}.character.json"
    if args.action == "status":
        res = lm.get_lock_status(target)
    elif args.action == "request-unlock":
        res = lm.request_unlock(target, "motion_cli", "MotionFlow CLI", args.reason or "CLI unlock request")
    elif args.action == "steal":
        res = lm.acquire_lease(target, "motion_cli_manual", "MotionFlow CLI", force_steal=True)
    else:
        res = {"ok": False, "error": f"Unknown lock action {args.action}"}
    _emit(res, args.json)
    return 0 if res.get("locked") is not None or res.get("ok") else 1


def cmd_cook(args: argparse.Namespace) -> int:
    root = sdk.default_motion_root()
    exe = _godot_console_exe(root)
    uargs: list[str] = ["--"]
    if args.force:
        uargs.append("--force")
    else:
        uargs.append("--changed")
    if args.id:
        uargs.append(f"--id={args.id}")
    if args.no_pack:
        uargs.append("--no-pack")
    if args.json:
        uargs.append("--json")
    proc = subprocess.run(
        [str(exe), "--headless", "--path", str(root), "--script", "res://addons/motion_studio/tools/cook_and_pack_targets.gd", *uargs],
        capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=120,
    )
    if args.json:
        payload: dict[str, Any] = {"ok": proc.returncode == 0, "exit_code": proc.returncode}
        for line in proc.stdout.splitlines():
            if line.startswith("COOK_CACHE_JSON "):
                payload["cook"] = json.loads(line[len("COOK_CACHE_JSON "):])
            elif line.startswith("SPLIT_PCK_JSON "):
                payload["pack"] = json.loads(line[len("SPLIT_PCK_JSON "):])
        payload["stdout_tail"] = proc.stdout.splitlines()[-8:]
        _emit(payload, True)
    else:
        sys.stdout.write(proc.stdout)
        sys.stderr.write(proc.stderr)
    return proc.returncode


def cmd_pack(args: argparse.Namespace) -> int:
    root = sdk.default_motion_root()
    exe = _godot_console_exe(root)
    uargs = ["--", "--changed"]
    if args.json:
        uargs.append("--json")
    proc = subprocess.run(
        [str(exe), "--headless", "--path", str(root), "--script", "res://addons/motion_studio/tools/cook_and_pack_targets.gd", *uargs],
        capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=120,
    )
    sys.stdout.write(proc.stdout)
    sys.stderr.write(proc.stderr)
    return proc.returncode


def cmd_sim(args: argparse.Namespace) -> int:
    root = sdk.default_motion_root()
    exe = _godot_console_exe(root)
    uargs = ["--", f"--char={args.id}", f"--steps={args.steps}"]
    if args.expect:
        uargs.append(f"--expect={args.expect}")
    if args.cooked:
        uargs.append("--cooked")
    if args.json:
        uargs.append("--json")
    proc = subprocess.run(
        [str(exe), "--headless", "--fixed-fps", "60", "--path", str(root), "--script", "res://addons/motion_studio/tools/sim_runner.gd", *uargs],
        capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=45,
    )
    if args.json:
        parsed: dict[str, Any] = {"ok": proc.returncode == 0, "exit_code": proc.returncode}
        for line in proc.stdout.splitlines():
            if line.startswith("SIM_RESULT_JSON "):
                parsed = json.loads(line[len("SIM_RESULT_JSON "):])
                break
        if proc.returncode != 0 and "stderr" not in parsed:
            parsed["stderr"] = proc.stderr.strip()
        _emit(parsed, True)
    else:
        sys.stdout.write(proc.stdout)
        sys.stderr.write(proc.stderr)
    return proc.returncode


def cmd_live(args: argparse.Namespace) -> int:
    root = sdk.default_motion_root()
    if args.action == "reload":
        res = sdk.notify_studio_tcp(root, "v6_reload", {})
    elif args.action == "status":
        res = sdk.notify_studio_tcp(root, "history_get", {})
    elif args.action == "event":
        res = sdk.notify_studio_tcp(root, "map_event", {"id": args.arg1 or ""})
    else:
        res = {"error": f"Unknown live action {args.action}"}
    _emit(res, args.json)
    return 0 if not res.get("error") else 1


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="ms", description="MotionStudio Headless CLI & Code Mode Runner")
    p.add_argument("--root", default="", help="Target Godot project directory (overrides MOTION_STUDIO_ROOT)")
    sub = p.add_subparsers(dest="cmd", required=True)

    p_ls = sub.add_parser("ls", help="List v6 characters")
    p_ls.add_argument("--project", default=None)
    p_ls.add_argument("--json", action="store_true")
    p_ls.set_defaults(func=cmd_ls)

    p_in = sub.add_parser("inspect", help="Inspect a v6 character")
    p_in.add_argument("id")
    p_in.add_argument("--summary", action="store_true", default=True)
    p_in.add_argument("--full", action="store_true")
    p_in.add_argument("--json", action="store_true")
    p_in.set_defaults(func=cmd_inspect)

    p_gr = sub.add_parser("graph", help="Render state machine diagram (Mermaid)")
    p_gr.add_argument("id")
    p_gr.add_argument("--mermaid", action="store_true", default=True)
    p_gr.add_argument("--json", action="store_true")
    p_gr.set_defaults(func=cmd_graph)

    p_val = sub.add_parser("validate", help="Validate v6 schemas & D6=B GDScript contract (<100 ms)")
    p_val.add_argument("id", nargs="?")
    p_val.add_argument("--all", action="store_true")
    p_val.add_argument("--contract", action="store_true", default=True)
    p_val.add_argument("--json", action="store_true")
    p_val.set_defaults(func=cmd_validate)

    def _add_write_flags(sp: argparse.ArgumentParser) -> None:
        sp.add_argument("--dry-run", action="store_true")
        sp.add_argument("--apply", action="store_true")
        sp.add_argument("--expected-revision", default="")
        sp.add_argument("--expected-hash", default="")
        sp.add_argument("--preview", default="")
        sp.add_argument("--force-steal", action="store_true")
        sp.add_argument("--request-unlock", action="store_true")
        sp.add_argument("--no-sync-v3", action="store_true")
        sp.add_argument("--json", action="store_true")

    p_pr = sub.add_parser("profile", help="Inspect engine/interchange profile capabilities")
    p_pr.add_argument("--name", default="godot.motionflow/1")
    p_pr.add_argument("--json", action="store_true")
    p_pr.set_defaults(func=cmd_profile)

    p_ce = sub.add_parser("check-exchange", help="Validate MotionFlow interchange v1 document and canonical formatting")
    p_ce.add_argument("file")
    p_ce.add_argument("--json", action="store_true")
    p_ce.set_defaults(func=cmd_check_exchange)

    p_rc = sub.add_parser("recover", help="Inspect or apply incomplete .rollback journals")
    p_rc.add_argument("name", nargs="?", default="")
    p_rc.add_argument("--apply", action="store_true")
    p_rc.add_argument("--json", action="store_true")
    p_rc.set_defaults(func=cmd_recover)

    p_cfg = sub.add_parser("settings", help="Inspect Project settings or runtime conversion plan")
    p_cfg.add_argument("action", choices=["project", "plan"])
    p_cfg.add_argument("--direction", choices=["export", "import"], default="export")
    p_cfg.add_argument("--profile", default="")
    p_cfg.add_argument("--source-profile", dest="source_profile", default="")
    p_cfg.add_argument("--json", action="store_true")
    p_cfg.set_defaults(func=cmd_settings)

    p_sp = sub.add_parser("space", help="Inspect/update graph.behavior.json space settings or convert values")
    p_sp.add_argument("target", nargs="?", default="", help="Optional character stem, or 'show'/'presets'/'convert'")
    p_sp.add_argument("--settings", default="", help="Interchange JSON, @file, or - for stdin")
    p_sp.add_argument("--direction", dest="conv_direction", default="", help="'import'|'export' (for behavior convert) or xyz vector with `space convert`")
    p_sp.add_argument("--values", default="", help="Inline JSON object of values to convert")
    p_sp.add_argument("--from", dest="from_space", default="")
    p_sp.add_argument("--to", dest="to_space", default="")
    p_sp.add_argument("--position", default="")
    p_sp.add_argument("--direction-vec", dest="direction_vec", default="")
    p_sp.add_argument("--rotation", default="")
    p_sp.add_argument("--length", type=float, default=None)
    p_sp.add_argument("--angle", type=float, default=None)
    p_sp.add_argument("--time", type=float, default=None)
    p_sp.add_argument("--from-fps", dest="from_fps", type=float, default=None)
    p_sp.add_argument("--to-fps", dest="to_fps", type=float, default=None)
    p_sp.add_argument("--from-time-unit", dest="from_time_unit", default="")
    p_sp.add_argument("--to-time-unit", dest="to_time_unit", default="")
    p_sp.add_argument("--from-meters-per-unit", dest="from_meters_per_unit", type=float, default=None)
    p_sp.add_argument("--to-meters-per-unit", dest="to_meters_per_unit", type=float, default=None)
    p_sp.add_argument("--dry-run", action="store_true")
    p_sp.add_argument("--apply", action="store_true")
    p_sp.add_argument("--expected-revision", default="")
    p_sp.add_argument("--expected-hash", default="")
    p_sp.add_argument("--preview", default="")
    p_sp.add_argument("--json", action="store_true")
    p_sp.set_defaults(func=cmd_space)

    p_sc = sub.add_parser("schema", help="List or inspect MotionFlow JSON schemas")
    p_sc.add_argument("name", nargs="?", default="")
    p_sc.add_argument("--json", action="store_true")
    p_sc.set_defaults(func=cmd_schema)

    p_pa = sub.add_parser("patch", help="Apply RFC 6902 patch with test precondition")
    p_pa.add_argument("id")
    p_pa.add_argument("--ops", required=True)
    _add_write_flags(p_pa)
    p_pa.set_defaults(func=cmd_patch)

    p_st = sub.add_parser("state", help="Add or remove a state")
    p_st.add_argument("action", choices=["add", "rm"])
    p_st.add_argument("id")
    p_st.add_argument("state_id")
    p_st.add_argument("--clip", default="")
    p_st.add_argument("--name", default="")
    p_st.add_argument("--mode", default="")
    _add_write_flags(p_st)
    p_st.set_defaults(func=cmd_state)

    p_lk = sub.add_parser("link", help="Add or remove a transition")
    p_lk.add_argument("action", choices=["add", "rm"])
    p_lk.add_argument("id")
    p_lk.add_argument("edge_id")
    p_lk.add_argument("--from", dest="from_state", default="*")
    p_lk.add_argument("--to", dest="to_state", default="")
    p_lk.add_argument("--when", default="always")
    p_lk.add_argument("--event", default="")
    p_lk.add_argument("--priority", type=int, default=10)
    p_lk.add_argument("--blend-ms", type=int, default=150)
    p_lk.add_argument("--value", type=float, default=0.0)
    _add_write_flags(p_lk)
    p_lk.set_defaults(func=cmd_link)

    p_lck = sub.add_parser("lock", help="Inspect or manage .locks/ studio collaboration lease")
    p_lck.add_argument("action", choices=["status", "request-unlock", "steal"])
    p_lck.add_argument("file")
    p_lck.add_argument("--reason", default="")
    p_lck.add_argument("--json", action="store_true")
    p_lck.set_defaults(func=cmd_lock)

    p_ck = sub.add_parser("cook", help="Compile Content/ into Godot binary .res/.scn (SHA-256 incremental)")
    p_ck.add_argument("--changed", action="store_true", default=True)
    p_ck.add_argument("--force", action="store_true")
    p_ck.add_argument("--id", default="")
    p_ck.add_argument("--no-pack", action="store_true")
    p_ck.add_argument("--json", action="store_true")
    p_ck.set_defaults(func=cmd_cook)

    p_pk = sub.add_parser("pack", help="Repack Web split .pck bundles")
    p_pk.add_argument("--target", default="web")
    p_pk.add_argument("--json", action="store_true")
    p_pk.set_defaults(func=cmd_pack)

    p_sm = sub.add_parser("sim", help="Run headless physics/state simulation assertion")
    p_sm.add_argument("id")
    p_sm.add_argument("--steps", default="play,wait:6")
    p_sm.add_argument("--expect", default="")
    p_sm.add_argument("--cooked", action="store_true")
    p_sm.add_argument("--json", action="store_true")
    p_sm.set_defaults(func=cmd_sim)

    p_lv = sub.add_parser("live", help="Communicate with running MotionStudio GUI over TCP (optional)")
    p_lv.add_argument("action", choices=["reload", "status", "event"])
    p_lv.add_argument("arg1", nargs="?")
    p_lv.add_argument("--json", action="store_true")
    p_lv.set_defaults(func=cmd_live)

    return p


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    if getattr(args, "root", ""):
        os.environ["MOTION_STUDIO_ROOT"] = str(Path(args.root).resolve())
    return int(args.func(args))


if __name__ == "__main__":
    sys.exit(main())
