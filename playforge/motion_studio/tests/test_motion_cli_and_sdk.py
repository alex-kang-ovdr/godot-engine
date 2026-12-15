"""Comprehensive automated test & benchmark suite for MotionFlow Python SDK,
Headless CLI (`ms.cmd`), M1..M6 policies, SHA-256 incremental Cook, and `ms sim`.
"""
from __future__ import annotations

import base64
import json
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

MOTION_ROOT = Path(__file__).resolve().parents[1]
TOOLS_DIR = MOTION_ROOT / "tools"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import motionflow_sdk as sdk  # noqa: E402
import motion_studio_mcp as mcp  # noqa: E402


def run_cli(*cli_args: str) -> tuple[int, str, str]:
    proc = subprocess.run(
        [sys.executable, str(TOOLS_DIR / "motion_cli.py"), *cli_args],
        cwd=str(MOTION_ROOT),
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    return proc.returncode, proc.stdout, proc.stderr


class TestMotionCliAndSdk(unittest.TestCase):
    def test_01_preparse_and_canonical_parity(self) -> None:
        self.assertFalse(sdk.validate_raw_bytes(b"\xef\xbb\xbf{}")["ok"])
        self.assertFalse(sdk.validate_raw_json('{"a":1,"a":2}')["ok"])
        self.assertFalse(sdk.validate_raw_json('{"a":1,"\\u0061":2}')["ok"])
        deep = ('{"k":' * 35) + "1" + ("}" * 35)
        self.assertFalse(sdk.validate_raw_json(deep)["ok"])

        ko = {"format": "MotionGraph", "kind": "ST", "version": 1, "displayName": "달리기", "x": -0.0}
        canon = sdk.stringify_canonical(ko)
        self.assertIn("달리기", canon)
        self.assertNotIn("\\u", canon)
        self.assertIn('"x": 0', canon)
        self.assertTrue(canon.endswith("\n") and "\r\n" not in canon)

    def test_02_cli_validate_ls_inspect_graph_fast_path(self) -> None:
        rc, out, err = run_cli("validate", "--all", "--contract", "--json")
        self.assertEqual(rc, 0, f"validate failed: {out} {err}")
        rep = json.loads(out)
        self.assertTrue(rep["ok"])
        self.assertEqual(rep["checked_count"], 57)
        self.assertLess(rep["elapsed_ms"], 1000.0)
        print(f"[BENCH] ms validate --all --contract: {rep['elapsed_ms']} ms (57 chars, 0 errors)")

        rc, out, _ = run_cli("ls", "--project", "Hero", "--json")
        self.assertEqual(rc, 0)
        ls_data = json.loads(out)
        self.assertGreaterEqual(ls_data["count"], 20)

        rc, out, _ = run_cli("inspect", "Orcs_Captain", "--json")
        self.assertEqual(rc, 0)
        insp = json.loads(out)
        self.assertEqual(insp["asset"], "Orc_Captain")

        rc, out, _ = run_cli("graph", "Orcs_Captain", "--mermaid")
        self.assertEqual(rc, 0)
        self.assertIn("stateDiagram-v2", out)

    def test_03_rfc6902_and_d6b_and_zero_diff_layout(self) -> None:
        doc = {"id": "t", "name": "Orig", "transitionOrder": ["a", "b"]}
        self.assertFalse(sdk.apply_json_patch(doc, [{"op": "replace", "path": "/name", "value": "X"}])["ok"])
        self.assertFalse(sdk.apply_json_patch(doc, [{"op": "replace", "path": "/transitionOrder/0", "value": "z"}])["ok"])
        good = sdk.apply_json_patch(doc, [{"op": "test", "path": "/name", "value": "Orig"}, {"op": "replace", "path": "/name", "value": "New"}])
        self.assertTrue(good["ok"])
        self.assertEqual(good["doc"]["name"], "New")

        with sdk.MotionProject.open() as proj:
            h = proj.get("Hero_01_Locomotion")
            h.add_state("BrokenState", clip="Idle")
            h.states["BrokenState"]["scriptHooks"] = {"on_activate": "definitely_missing_method_xyz"}
            h.char_doc["script"] = "res://scripts/hero_behavior.gd"
            res = h.validate(contract=True)
            self.assertFalse(res["ok"])
            self.assertTrue(any("definitely_missing_method_xyz" in e for e in res["contract_errors"]))

    def test_04_m4a_lock_and_m6b_dual_v3_v6_sync_with_restore(self) -> None:
        stem = "Hero_01_Locomotion"
        paths = [
            MOTION_ROOT / "Content" / "StateMachines" / f"{stem}.st.json",
            MOTION_ROOT / "Content" / "Characters" / f"{stem}.character.json",
            MOTION_ROOT / "Content" / "Layouts" / f"{stem}.layout.json",
            MOTION_ROOT / "Maps" / "History" / f"{stem}.json",
        ]
        backups = {p: p.read_bytes() for p in paths}
        lm = sdk.LockManager(MOTION_ROOT)
        studio_lock = lm._lock_path(f"{stem}.character.json")
        v3_lock = lm._lock_path(f"{stem}.json")
        v6_seq = lm._seq_path(f"{stem}.character.json")
        v3_seq = lm._seq_path(f"{stem}.json")
        seq_backups = {p: (p.read_bytes() if p.exists() else None) for p in (v6_seq, v3_seq)}

        try:
            # 1) Active Studio WRITER lock must block CLI commit without --force-steal (M4=A)
            lm.acquire_lease(f"{stem}.character.json", "fake_studio_writer", "Fake Studio GUI", force_steal=True)
            with sdk.MotionProject.open(dry_run=False, force_steal=False, sync_v3=True) as proj:
                h = proj.get(stem)
                h.add_state("CliDodgeTest", clip="Idle", mode="once")
                blocked = proj.commit(notify_live=False)
                self.assertFalse(blocked["ok"])
                self.assertEqual(blocked["error_code"], "LOCKED_BY_STUDIO")

            # 2) --force-steal succeeds & atomically syncs BOTH v6 + v3 Maps/History (M6=B)
            with sdk.MotionProject.open(dry_run=False, force_steal=True, sync_v3=True) as proj:
                h = proj.get(stem)
                h.add_state("CliDodgeTest", clip="Idle", mode="once")
                h.add_transition("Idle", "CliDodgeTest", edge_id="IdleToCliDodge", when="event", event_name="DodgeGo", priority=5, blend_ms=100)
                committed = proj.commit(notify_live=False)
                self.assertTrue(committed["ok"], f"commit failed: {committed}")
                saved = committed["saved_files"]
                self.assertIn(f"Content/StateMachines/{stem}.st.json", saved)
                self.assertIn(f"Maps/History/{stem}.json", saved)

            v6_after = json.loads(paths[0].read_text(encoding="utf-8"))
            self.assertIn("CliDodgeTest", v6_after["states"])
            v3_after = json.loads(paths[3].read_text(encoding="utf-8"))
            self.assertTrue(any(s.get("tool") == "map_graph" and s.get("arguments", {}).get("id") == "CliDodgeTest" for s in v3_after["steps"]))
        finally:
            for p, orig in backups.items():
                p.write_bytes(orig)
            studio_lock.unlink(missing_ok=True)
            v3_lock.unlink(missing_ok=True)
            for sp, sb in seq_backups.items():
                if sb is None:
                    sp.unlink(missing_ok=True)
                else:
                    sp.write_bytes(sb)

    def test_05_m1a_m2a_code_mode_mcp_and_ast_sandbox(self) -> None:
        # Default M1=A -> exactly 2 tools
        tl_default = mcp.respond({"jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": {}}, legacy=False)
        tool_names = [t["name"] for t in tl_default["result"]["tools"]]
        self.assertEqual(tool_names, ["motion_search_api", "motion_eval"])

        # --legacy-mcp -> all 30 tools preserved
        tl_legacy = mcp.respond({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}, legacy=True)
        legacy_names = [t["name"] for t in tl_legacy["result"]["tools"]]
        self.assertEqual(len(legacy_names), 30)
        self.assertIn("v6_patch_st", legacy_names)
        self.assertIn("v6_reload", legacy_names)

        # M2=A AST Sandbox blocks unsafe imports/calls
        for bad_code in ("import os\nprint(os.getcwd())", "open('x.txt', 'w')", "print((1).__class__.__mro__)"):
            bad_res = mcp.respond({
                "jsonrpc": "2.0", "id": 3, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": bad_code}},
            }, legacy=False)
            self.assertTrue(bad_res["result"]["isError"])
            payload = json.loads(bad_res["result"]["content"][0]["text"])
            self.assertEqual(payload["error_code"], "SANDBOX_REJECTED")

        # Safe Code Mode dry-run evaluation (default apply=False)
        good_res = mcp.respond({
            "jsonrpc": "2.0", "id": 4, "method": "tools/call",
            "params": {"name": "motion_eval", "arguments": {"code": "result = [c.stem for c in proj.find(project='Hero', has_state='Idle')]\nproj.get('Hero_01_Locomotion').add_state('PreviewOnly')"}},
        }, legacy=False)
        self.assertFalse(good_res["result"]["isError"])
        ok_pay = json.loads(good_res["result"]["content"][0]["text"])
        self.assertFalse(ok_pay["apply"])
        self.assertTrue(ok_pay["commit"]["dry_run"])
        self.assertGreater(len(ok_pay["result"]), 10)
        # Confirm disk untouched
        st_disk = json.loads((MOTION_ROOT / "Content" / "StateMachines" / "Hero_01_Locomotion.st.json").read_text(encoding="utf-8"))
        self.assertNotIn("PreviewOnly", st_disk["states"])

    def test_06_m3a_incremental_cook_and_headless_sim(self) -> None:
        # Run 1: warm cache if missing
        rc1, out1, err1 = run_cli("cook", "--changed", "--no-pack", "--json")
        self.assertEqual(rc1, 0, f"cook run 1 failed: {out1} {err1}")
        p1 = json.loads(out1)
        # Run 2: warm incremental hit -> 17 reused assets + 57 reused chars
        rc2, out2, err2 = run_cli("cook", "--changed", "--no-pack", "--json")
        self.assertEqual(rc2, 0, f"cook run 2 failed: {out2} {err2}")
        p2 = json.loads(out2)
        c2 = p2["cook"]
        self.assertEqual(c2["reused_assets"], 17)
        self.assertEqual(c2["reused_characters"], 57)
        self.assertEqual(c2["cooked_assets"], 0)
        self.assertEqual(c2["cooked_characters"], 0)
        print(f"[BENCH] ms cook --changed (warm cache): godot={c2['elapsed_ms']} ms (17 assets & 57 chars reused)")

        # Headless one-shot `ms sim` assertion
        t0 = time.perf_counter()
        rc_s, out_s, err_s = run_cli(
            "sim", "Orcs_Captain", "--cooked",
            "--steps", "play,wait:4,event:SlashGo,wait:10",
            "--expect", "state==Slash,foot_y>=-0.05,foot_y<=0.35",
            "--json",
        )
        dt_ms = round((time.perf_counter() - t0) * 1000.0, 1)
        self.assertEqual(rc_s, 0, f"ms sim failed: {out_s} {err_s}")
        s_res = json.loads(out_s)
        self.assertTrue(s_res["ok"])
        self.assertEqual(s_res["state"], "Slash")
        print(f"[BENCH] ms sim Orcs_Captain --cooked: wall={dt_ms} ms godot={s_res['elapsed_ms']} ms state={s_res['state']} foot_y={s_res['foot_y']}")

    def test_07_m1_m2_profiles_envelope_and_isolated_eval(self) -> None:
        # 1. `ms profile --json`
        rc_p, out_p, err_p = run_cli("profile", "--json")
        self.assertEqual(rc_p, 0, f"ms profile failed: {out_p} {err_p}")
        prof = json.loads(out_p)
        self.assertEqual(prof["profile"], "godot.motionflow/1")
        self.assertFalse(prof["supports_bt"])
        self.assertEqual(prof["default_rate_hz"], 60)

        # 2. `motion_eval` rejects `force_steal=True` in MCP v1
        steal_res = mcp.respond({
            "jsonrpc": "2.0", "id": 11, "method": "tools/call",
            "params": {"name": "motion_eval", "arguments": {"code": "result = 1", "force_steal": True}},
        }, legacy=False)
        self.assertTrue(steal_res["result"]["isError"])
        steal_pay = json.loads(steal_res["result"]["content"][0]["text"])
        self.assertEqual(steal_pay["code"], "UNSUPPORTED_FEATURE")

        # 3. `motion_eval` enforces outer `apply=False` even if snippet calls `proj.commit(dry_run=False)`
        override_res = mcp.respond({
            "jsonrpc": "2.0", "id": 12, "method": "tools/call",
            "params": {
                "name": "motion_eval",
                "arguments": {
                    "apply": False,
                    "code": "proj.get('Hero_01_Locomotion').add_state('OuterForceDryRun')\nresult = proj.commit(dry_run=False)",
                },
            },
        }, legacy=False)
        self.assertFalse(override_res["result"]["isError"])
        ov_pay = json.loads(override_res["result"]["content"][0]["text"])
        self.assertTrue(ov_pay["ok"])
        self.assertEqual(ov_pay["code"], "OK")
        self.assertTrue(ov_pay["result"]["dry_run"])
        for key in ("ok", "code", "message", "profile", "diff", "diagnostics", "losses"):
            self.assertIn(key, ov_pay)
            self.assertIn(key, ov_pay["commit"])
        st_disk = json.loads((MOTION_ROOT / "Content" / "StateMachines" / "Hero_01_Locomotion.st.json").read_text(encoding="utf-8"))
        self.assertNotIn("OuterForceDryRun", st_disk["states"])

        # 4. Isolated subprocess timeout kills `while True: pass` cleanly
        loop_res = sdk.eval_code_mode_isolated("while True:\n    pass\n", timeout_sec=1.0)
        self.assertFalse(loop_res["ok"])
        self.assertEqual(loop_res["code"], "SANDBOX_REJECTED")
        self.assertIn("timeout", loop_res["message"].lower())

    def test_08_unreal_parity_persistent_worker_preview_exchange_recover(self) -> None:
        # 1. Persistent worker PID reuse + warm speed + respawn after timeout
        r1 = sdk.eval_code_mode_isolated("result = proj.get('Hero_01_Locomotion').summary()['stem']")
        t0 = time.perf_counter()
        r2 = sdk.eval_code_mode_isolated("result = proj.get('Orcs_Captain').summary()['stem']")
        dt_warm_ms = (time.perf_counter() - t0) * 1000.0
        self.assertTrue(r1["ok"] and r2["ok"])
        self.assertEqual(r1["worker_pid"], r2["worker_pid"])
        self.assertLess(dt_warm_ms, 150.0, f"Warm persistent worker too slow: {dt_warm_ms:.1f} ms")

        to_res = sdk.eval_code_mode_isolated("while True:\n    pass\n", timeout_sec=0.5)
        self.assertFalse(to_res["ok"])
        self.assertEqual(to_res["code"], "SANDBOX_REJECTED")
        r3 = sdk.eval_code_mode_isolated("result = 42")
        self.assertTrue(r3["ok"] and r3["result"] == 42)
        self.assertNotEqual(r3["worker_pid"], r1["worker_pid"])

        # 2. Input size, AST node, and loop list limits
        too_big = "x = '" + ("a" * 33000) + "'\n"
        self.assertEqual(sdk.eval_code_mode_isolated(too_big)["code"], "SANDBOX_REJECTED")
        too_many_nodes = "\n".join(f"x{i} = {i}" for i in range(600))
        self.assertEqual(sdk.eval_code_mode_isolated(too_many_nodes)["code"], "SANDBOX_REJECTED")
        too_many_items = "for s in [" + ", ".join(f"'s{i}'" for i in range(65)) + "]:\n    pass\n"
        self.assertEqual(sdk.eval_code_mode_isolated(too_many_items)["code"], "SANDBOX_REJECTED")

        # 3. MCP 2-step preview gate (apply=False -> matching apply=True) + rollback restoration
        mcp.reset_preview_state()
        edit_code = (
            "ch = proj.get('Hero_01_Locomotion')\n"
            "ch.st_doc['states']['Idle']['_test_tag'] = 'p2step'\n"
            "ch.dirty_st = True\n"
            "result = {'ok': True}"
        )
        # Missing preview must fail with REVISION_CONFLICT
        no_prev = json.loads(mcp.respond({
            "jsonrpc": "2.0", "id": 21, "method": "tools/call",
            "params": {"name": "motion_eval", "arguments": {"code": edit_code, "apply": True}},
        }, legacy=False)["result"]["content"][0]["text"])
        self.assertEqual(no_prev["code"], "REVISION_CONFLICT")

        files_to_restore = [
            MOTION_ROOT / "Content" / "StateMachines" / "Hero_01_Locomotion.st.json",
            MOTION_ROOT / "Maps" / "History" / "Hero_01_Locomotion.json",
        ]
        backups = {p: p.read_bytes() for p in files_to_restore}
        try:
            prev_res = json.loads(mcp.respond({
                "jsonrpc": "2.0", "id": 22, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": edit_code, "apply": False}},
            }, legacy=False)["result"]["content"][0]["text"])
            self.assertTrue(prev_res["ok"] and prev_res["preview"] and not prev_res["applied"])

            # Mismatched code must fail with REVISION_CONFLICT
            bad_apply = json.loads(mcp.respond({
                "jsonrpc": "2.0", "id": 23, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": edit_code + "\nresult = 2", "apply": True}},
            }, legacy=False)["result"]["content"][0]["text"])
            self.assertEqual(bad_apply["code"], "REVISION_CONFLICT")

            # Re-preview and apply with matching code -> succeeds
            prev_res2 = json.loads(mcp.respond({
                "jsonrpc": "2.0", "id": 24, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": edit_code, "apply": False}},
            }, legacy=False)["result"]["content"][0]["text"])
            app_res = json.loads(mcp.respond({
                "jsonrpc": "2.0", "id": 25, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": edit_code, "apply": True}},
            }, legacy=False)["result"]["content"][0]["text"])
            self.assertTrue(app_res["ok"] and app_res["applied"])
            self.assertEqual(app_res["preview"], prev_res2["preview"])
        finally:
            mcp.reset_preview_state()
            for p, raw in backups.items():
                p.write_bytes(raw)

        # 4. `ms check-exchange` (non-canonical valid, canonical valid, CRLF invalid)
        with tempfile.TemporaryDirectory(prefix="ms_exch_") as td:
            tdp = Path(td)
            noncanon_p = tdp / "hero_noncanon.st.json"
            noncanon_doc = {
                "format": "MotionFlow",
                "version": 1,
                "profile": "motionflow.interchange/1",
                "kind": "ST",
                "id": "hero",
                "data": {"initial": "idle", "states": {"idle": {}}, "transitions": {}, "transitionOrder": []},
            }
            noncanon_p.write_bytes((json.dumps(noncanon_doc, indent=2) + "\n").encode("utf-8"))
            rc1, out1, _ = run_cli("check-exchange", str(noncanon_p), "--json")
            self.assertEqual(rc1, 0)
            ex1 = json.loads(out1)
            self.assertTrue(ex1["ok"] and not ex1["canonical"])

            canon_p = tdp / "hero_canon.st.json"
            canon_p.write_bytes(sdk.stringify_interchange(noncanon_doc).encode("utf-8"))
            rc2, out2, _ = run_cli("check-exchange", str(canon_p), "--json")
            self.assertEqual(rc2, 0)
            self.assertTrue(json.loads(out2)["canonical"])

            crlf_p = tdp / "bad_crlf.st.json"
            crlf_p.write_bytes(b'{"format":"MotionFlow"}\r\n')
            rc3, out3, _ = run_cli("check-exchange", str(crlf_p), "--json")
            self.assertEqual(rc3, 1)
            self.assertFalse(json.loads(out3)["ok"])

        # 5. `.rollback` journal blocking & `ms recover --apply`
        st_p = MOTION_ROOT / "Content" / "StateMachines" / "Orcs_Captain.st.json"
        orig_orc = st_p.read_bytes()
        rb_dir = MOTION_ROOT / "Maps" / "History" / ".rollback"
        rb_dir.mkdir(parents=True, exist_ok=True)
        rb_file = rb_dir / "Orcs_Captain.rollback.json"
        try:
            journal = {
                "stem": "Orcs_Captain",
                "base_revision": "test",
                "files": [{
                    "path": "Content/StateMachines/Orcs_Captain.st.json",
                    "existed": True,
                    "sha256": sdk.compute_sha256_bytes(orig_orc),
                    "data_b64": base64.b64encode(orig_orc).decode("ascii"),
                }],
            }
            rb_file.write_bytes(sdk.stringify_canonical(journal).encode("utf-8"))
            # Simulate interrupted write on disk
            corrupted = json.loads(orig_orc.decode("utf-8"))
            corrupted["states"]["Idle"]["_corrupted"] = True
            st_p.write_bytes(sdk.stringify_canonical(corrupted).encode("utf-8"))

            # Further commit must block with RECOVERY_REQUIRED
            blk = sdk.eval_code_mode_isolated(
                "ch = proj.get('Orcs_Captain'); ch.st_doc['states']['Idle']['_x'] = 1; ch.dirty_st = True",
                apply=True,
            )
            self.assertFalse(blk["ok"])
            self.assertEqual(blk["code"], "RECOVERY_REQUIRED")

            # `ms recover Orcs_Captain --json` reports pending; `--apply` restores exact original bytes
            rc_s, out_s, _ = run_cli("recover", "Orcs_Captain", "--json")
            self.assertEqual(rc_s, 1)
            self.assertEqual(json.loads(out_s)["code"], "RECOVERY_REQUIRED")

            rc_r, out_r, _ = run_cli("recover", "Orcs_Captain", "--apply", "--json")
            self.assertEqual(rc_r, 0, f"recover failed: {out_r}")
            rec = json.loads(out_r)
            self.assertTrue(rec["ok"])
            self.assertEqual(rec["code"], "COMMIT_ROLLED_BACK")
            self.assertEqual(st_p.read_bytes(), orig_orc)
            self.assertFalse(rb_file.exists())
        finally:
            rb_file.unlink(missing_ok=True)
            st_p.write_bytes(orig_orc)

    def test_09_project_settings_only_and_runtime_plan(self) -> None:
        # 1. Only `Content/project.settings.json` exists; no `interop.settings.json` persisted
        self.assertTrue((MOTION_ROOT / "Content" / "project.settings.json").is_file())
        self.assertFalse((MOTION_ROOT / "Content" / "interop.settings.json").exists())

        rc_p, out_p, err_p = run_cli("settings", "project", "--json")
        self.assertEqual(rc_p, 0, f"settings project failed: {out_p} {err_p}")
        ps_rep = json.loads(out_p)
        self.assertTrue(ps_rep["ok"])
        ps = ps_rep["settings"]
        self.assertEqual(ps["kind"], "ProjectSettings")
        self.assertEqual(ps["units"], {"length": "m", "angle": "radian", "time": "second"})
        self.assertEqual(ps["coordinates"], {"handedness": "right", "forward": "-Z", "up": "+Y"})
        self.assertEqual(ps["evaluation"], {"fps": 60})

        # 2. `ms settings plan` for export -> unreal and import <- unreal (runtime options only)
        rc_ex, out_ex, _ = run_cli("settings", "plan", "--direction", "export", "--profile", "unreal.motionflow/1", "--json")
        self.assertEqual(rc_ex, 0)
        ex_plan = json.loads(out_ex)
        self.assertTrue(ex_plan["ok"])
        self.assertEqual(ex_plan["transforms"]["length_scale"], 100.0)
        self.assertTrue(ex_plan["transforms"]["handedness_flip"])
        self.assertEqual(ex_plan["transforms"]["source_fps"], 60)
        self.assertEqual(ex_plan["transforms"]["target_fps"], 30)
        self.assertEqual(
            ex_plan["target_space"],
            {
                "units": {"length": "cm", "angle": "degree", "time": "second"},
                "coordinates": {"handedness": "left", "forward": "+X", "up": "+Z"},
                "evaluation": {"fps": 30},
            },
        )

        rc_im, out_im, _ = run_cli("settings", "plan", "--direction", "import", "--profile", "unreal.motionflow/1", "--json")
        self.assertEqual(rc_im, 0)
        im_plan = json.loads(out_im)
        self.assertTrue(im_plan["ok"])
        self.assertEqual(im_plan["transforms"]["length_scale"], 0.01)
        self.assertEqual(im_plan["transforms"]["source_fps"], 30)
        self.assertEqual(im_plan["transforms"]["target_fps"], 60)
        self.assertEqual(im_plan["target_space"], {"units": ps["units"], "coordinates": ps["coordinates"], "evaluation": ps["evaluation"]})

        # 3. Runtime target_space override leaves `project.settings.json` untouched and creates no interop file
        ps_before = (MOTION_ROOT / "Content" / "project.settings.json").read_bytes()
        plan24 = sdk.resolve_conversion_plan(
            MOTION_ROOT,
            direction="export",
            profile="unreal.motionflow/1",
            target_space={
                "units": {"length": "cm", "angle": "degree", "time": "second"},
                "coordinates": {"handedness": "left", "forward": "+X", "up": "+Z"},
                "evaluation": {"fps": 24},
            },
        )
        self.assertTrue(plan24["ok"])
        self.assertEqual(plan24["transforms"]["target_fps"], 24)
        self.assertEqual((MOTION_ROOT / "Content" / "project.settings.json").read_bytes(), ps_before)
        self.assertFalse((MOTION_ROOT / "Content" / "interop.settings.json").exists())

        # 4. Validation rejects parallel axes (+X / -X) and non-positive fps
        bad_space = {
            "format": "MotionGraph",
            "kind": "ProjectSettings",
            "version": 1,
            "profile": "godot.motionflow/1",
            "units": {"length": "m", "angle": "radian", "time": "second"},
            "coordinates": {"handedness": "right", "forward": "+X", "up": "-X"},
            "evaluation": {"fps": 0},
        }
        bad_val = sdk.validate_project_settings(bad_space)
        self.assertFalse(bad_val["ok"])
        self.assertTrue(any("orthogonal" in e for e in bad_val["errors"]))
        self.assertTrue(any("fps" in e for e in bad_val["errors"]))


if __name__ == "__main__":
    unittest.main(verbosity=2)
