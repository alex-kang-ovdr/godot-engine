"""Comprehensive automated test & benchmark suite for MotionFlow Python SDK,
Headless CLI (`ms.cmd`), M1..M6 policies, SHA-256 incremental Cook, and `ms sim`.
"""
from __future__ import annotations

import json
import subprocess
import sys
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


if __name__ == "__main__":
    unittest.main(verbosity=2)
