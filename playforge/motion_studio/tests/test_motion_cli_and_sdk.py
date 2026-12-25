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
SAMPLES_DIR = MOTION_ROOT / "samples"
HERO_ROOT = SAMPLES_DIR / "hero"
NINJA_ROOT = SAMPLES_DIR / "ninja"
SOLDIER_ROOT = SAMPLES_DIR / "soldier"
RALLY_ROOT = SAMPLES_DIR / "rally_on"
HAVOK_ROOT = SAMPLES_DIR / "havok_demos"
TOOLS_DIR = MOTION_ROOT / "tools"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import motionflow_sdk as sdk  # noqa: E402
import motion_studio_mcp as mcp  # noqa: E402


def run_cli(*cli_args: str, root: Path | None = None) -> tuple[int, str, str]:
    full_args = (["--root", str(root)] if root is not None else []) + list(cli_args)
    proc = subprocess.run(
        [sys.executable, str(TOOLS_DIR / "motion_cli.py"), *full_args],
        cwd=str(MOTION_ROOT),
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    return proc.returncode, proc.stdout, proc.stderr


class TestMotionCliAndSdk(unittest.TestCase):
    def test_00_addon_purity_and_sample_separation(self) -> None:
        addon_dir = MOTION_ROOT / "addons" / "motion_studio"
        self.assertTrue((addon_dir / "plugin.cfg").is_file())
        self.assertTrue((addon_dir / "runtime" / "motion_graph.gd").is_file())

        # Pure addon root must NOT contain bundled demo assets or tennis game folders
        for forbidden_dir in (
            MOTION_ROOT / "Content" / "Characters",
            MOTION_ROOT / "Content" / "StateMachines",
            MOTION_ROOT / "Maps",
            MOTION_ROOT / "examples",
            MOTION_ROOT / "scripts",
            MOTION_ROOT / "characters",
            MOTION_ROOT / "addons" / "ball_simulator",
        ):
            self.assertFalse(forbidden_dir.exists(), f"Demo folder leaked in pure addon root: {forbidden_dir}")

        # Addon source must contain ZERO demo/example-specific features, UI, or hardcoded demo names
        forbidden_tokens = (
            "Hero Tutorials",
            "Full Demos",
            "LEGACY_HERO_TUTORIALS",
            "1v1 비교",
            "compare_rig",
            "compare_builder",
            "ODA_Nutty",
            "RallyPlayer",
            "Hero_AllViewers",
            "Hero_01",
            "Ninja_00",
            "Soldier_FireTeamLeader",
            "Orcs_Captain",
            "SiegeFiend",
            "if asset_name == \"Hero\"",
            "if asset_name == \"Soldier\"",
        )
        for src in addon_dir.rglob("*"):
            if not src.is_file() or src.suffix not in (".gd", ".tscn", ".cfg", ".json"):
                continue
            txt = src.read_text(encoding="utf-8", errors="replace")
            for tok in forbidden_tokens:
                self.assertNotIn(tok, txt, f"Demo-specific token '{tok}' leaked into addon file {src}")

        # All 5 separated sample projects must be standalone Godot projects using addons/motion_studio
        expected_samples = {
            "hero": 23,
            "ninja": 16,
            "soldier": 2,
            "rally_on": 1,
            "havok_demos": 15,
        }
        for name, expected_count in expected_samples.items():
            sdir = SAMPLES_DIR / name
            self.assertTrue((sdir / "project.godot").is_file(), f"Missing project.godot in {sdir}")
            self.assertTrue((sdir / "Content" / "graph.behavior.json").is_file(), f"Missing graph.behavior.json in {sdir}")
            self.assertTrue((sdir / "addons" / "motion_studio" / "plugin.cfg").is_file(), f"Missing linked addon in {sdir}")
            with sdk.MotionProject.open(root=sdir) as proj:
                self.assertEqual(len(proj.list_stems()), expected_count, f"Sample {name} character count mismatch")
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
        expected_counts = [
            ("hero", HERO_ROOT, 23),
            ("ninja", NINJA_ROOT, 16),
            ("soldier", SOLDIER_ROOT, 2),
            ("rally_on", RALLY_ROOT, 1),
            ("havok_demos", HAVOK_ROOT, 15),
        ]
        total_checked = 0
        total_ms = 0.0
        for label, sroot, exp_n in expected_counts:
            rc, out, err = run_cli("validate", "--all", "--contract", "--json", root=sroot)
            self.assertEqual(rc, 0, f"validate failed for {label}: {out} {err}")
            rep = json.loads(out)
            self.assertTrue(rep["ok"], f"{label} validate errors: {rep}")
            self.assertEqual(rep["checked_count"], exp_n, f"{label} count mismatch")
            total_checked += rep["checked_count"]
            total_ms += float(rep["elapsed_ms"])
        self.assertEqual(total_checked, 57)
        self.assertLess(total_ms, 2000.0)
        print(f"[BENCH] ms validate --all --contract across 5 sample projects: {total_ms:.1f} ms ({total_checked} chars, 0 errors)")

        rc, out, _ = run_cli("ls", "--project", "Hero", "--json", root=HERO_ROOT)
        self.assertEqual(rc, 0)
        ls_data = json.loads(out)
        self.assertEqual(ls_data["count"], 23)

        rc, out, _ = run_cli("inspect", "Orcs_Captain", "--json", root=HAVOK_ROOT)
        self.assertEqual(rc, 0)
        insp = json.loads(out)
        self.assertEqual(insp["asset"], "Orc_Captain")

        rc, out, _ = run_cli("graph", "Orcs_Captain", "--mermaid", root=HAVOK_ROOT)
        self.assertEqual(rc, 0)
        self.assertIn("stateDiagram-v2", out)

    def test_03_rfc6902_and_d6b_and_zero_diff_layout(self) -> None:
        doc = {"id": "t", "name": "Orig", "transitionOrder": ["a", "b"]}
        self.assertFalse(sdk.apply_json_patch(doc, [{"op": "replace", "path": "/name", "value": "X"}])["ok"])
        self.assertFalse(sdk.apply_json_patch(doc, [{"op": "replace", "path": "/transitionOrder/0", "value": "z"}])["ok"])
        good = sdk.apply_json_patch(doc, [{"op": "test", "path": "/name", "value": "Orig"}, {"op": "replace", "path": "/name", "value": "New"}])
        self.assertTrue(good["ok"])
        self.assertEqual(good["doc"]["name"], "New")

        with sdk.MotionProject.open(root=HERO_ROOT) as proj:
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
            HERO_ROOT / "Content" / "StateMachines" / f"{stem}.st.json",
            HERO_ROOT / "Content" / "Characters" / f"{stem}.character.json",
            HERO_ROOT / "Content" / "Layouts" / f"{stem}.layout.json",
            HERO_ROOT / "Maps" / "History" / f"{stem}.json",
        ]
        backups = {p: p.read_bytes() for p in paths}
        lm = sdk.LockManager(HERO_ROOT)
        studio_lock = lm._lock_path(f"{stem}.character.json")
        v3_lock = lm._lock_path(f"{stem}.json")
        v6_seq = lm._seq_path(f"{stem}.character.json")
        v3_seq = lm._seq_path(f"{stem}.json")
        seq_backups = {p: (p.read_bytes() if p.exists() else None) for p in (v6_seq, v3_seq)}

        try:
            # 1) Active Studio WRITER lock must block CLI commit without --force-steal (M4=A)
            lm.acquire_lease(f"{stem}.character.json", "fake_studio_writer", "Fake Studio GUI", force_steal=True)
            with sdk.MotionProject.open(root=HERO_ROOT, dry_run=False, force_steal=False, sync_v3=True) as proj:
                h = proj.get(stem)
                h.add_state("CliDodgeTest", clip="Idle", mode="once")
                blocked = proj.commit(notify_live=False)
                self.assertFalse(blocked["ok"])
                self.assertEqual(blocked["error_code"], "LOCKED_BY_STUDIO")

            # 2) --force-steal succeeds & atomically syncs BOTH v6 + v3 Maps/History (M6=B)
            with sdk.MotionProject.open(root=HERO_ROOT, dry_run=False, force_steal=True, sync_v3=True) as proj:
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
        tl_default = mcp.respond({"jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": {}}, legacy=False, root=HERO_ROOT)
        tool_names = [t["name"] for t in tl_default["result"]["tools"]]
        self.assertEqual(tool_names, ["motion_search_api", "motion_eval"])

        # --legacy-mcp -> all 30 tools preserved
        tl_legacy = mcp.respond({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}, legacy=True, root=HERO_ROOT)
        legacy_names = [t["name"] for t in tl_legacy["result"]["tools"]]
        self.assertEqual(len(legacy_names), 30)
        self.assertIn("v6_patch_st", legacy_names)
        self.assertIn("v6_reload", legacy_names)

        # M2=A AST Sandbox blocks unsafe imports/calls
        for bad_code in ("import os\nprint(os.getcwd())", "open('x.txt', 'w')", "print((1).__class__.__mro__)"):
            bad_res = mcp.respond({
                "jsonrpc": "2.0", "id": 3, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": bad_code}},
            }, legacy=False, root=HERO_ROOT)
            self.assertTrue(bad_res["result"]["isError"])
            payload = json.loads(bad_res["result"]["content"][0]["text"])
            self.assertEqual(payload["error_code"], "SANDBOX_REJECTED")

        # Safe Code Mode dry-run evaluation (default apply=False)
        good_res = mcp.respond({
            "jsonrpc": "2.0", "id": 4, "method": "tools/call",
            "params": {"name": "motion_eval", "arguments": {"code": "result = [c.stem for c in proj.find(project='Hero', has_state='Idle')]\nproj.get('Hero_01_Locomotion').add_state('PreviewOnly')"}},
        }, legacy=False, root=HERO_ROOT)
        self.assertFalse(good_res["result"]["isError"])
        ok_pay = json.loads(good_res["result"]["content"][0]["text"])
        self.assertFalse(ok_pay["apply"])
        self.assertTrue(ok_pay["commit"]["dry_run"])
        self.assertGreater(len(ok_pay["result"]), 10)
        # Confirm disk untouched
        st_disk = json.loads((HERO_ROOT / "Content" / "StateMachines" / "Hero_01_Locomotion.st.json").read_text(encoding="utf-8"))
        self.assertNotIn("PreviewOnly", st_disk["states"])

    def test_06_m3a_incremental_cook_and_headless_sim(self) -> None:
        # Run 1: warm cache on samples/havok_demos if missing
        rc1, out1, err1 = run_cli("cook", "--changed", "--no-pack", "--json", root=HAVOK_ROOT)
        self.assertEqual(rc1, 0, f"cook run 1 failed: {out1} {err1}")
        p1 = json.loads(out1)
        self.assertTrue(p1.get("ok", True))
        # Run 2: warm incremental hit -> all assets & 15 chars reused
        rc2, out2, err2 = run_cli("cook", "--changed", "--no-pack", "--json", root=HAVOK_ROOT)
        self.assertEqual(rc2, 0, f"cook run 2 failed: {out2} {err2}")
        p2 = json.loads(out2)
        c2 = p2["cook"]
        self.assertGreaterEqual(c2["reused_assets"], 10)
        self.assertEqual(c2["reused_characters"], 15)
        self.assertEqual(c2["cooked_assets"], 0)
        self.assertEqual(c2["cooked_characters"], 0)
        print(f"[BENCH] ms cook --changed (samples/havok_demos warm cache): godot={c2['elapsed_ms']} ms ({c2['reused_assets']} assets & 15 chars reused)")

        # Headless one-shot `ms sim` assertion on samples/havok_demos
        t0 = time.perf_counter()
        rc_s, out_s, err_s = run_cli(
            "sim", "Orcs_Captain", "--cooked",
            "--steps", "play,wait:4,event:SlashGo,wait:10",
            "--expect", "state==Slash,foot_y>=-0.05,foot_y<=0.35",
            "--json",
            root=HAVOK_ROOT,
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
        }, legacy=False, root=HERO_ROOT)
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
        }, legacy=False, root=HERO_ROOT)
        self.assertFalse(override_res["result"]["isError"])
        ov_pay = json.loads(override_res["result"]["content"][0]["text"])
        self.assertTrue(ov_pay["ok"])
        self.assertEqual(ov_pay["code"], "OK")
        self.assertTrue(ov_pay["result"]["dry_run"])
        for key in ("ok", "code", "message", "profile", "diff", "diagnostics", "losses"):
            self.assertIn(key, ov_pay)
            self.assertIn(key, ov_pay["commit"])
        st_disk = json.loads((HERO_ROOT / "Content" / "StateMachines" / "Hero_01_Locomotion.st.json").read_text(encoding="utf-8"))
        self.assertNotIn("OuterForceDryRun", st_disk["states"])

        # 4. Isolated subprocess timeout kills `while True: pass` cleanly
        loop_res = sdk.eval_code_mode_isolated("while True:\n    pass\n", root=HERO_ROOT, timeout_sec=1.0)
        self.assertFalse(loop_res["ok"])
        self.assertEqual(loop_res["code"], "SANDBOX_REJECTED")
        self.assertIn("timeout", loop_res["message"].lower())

    def test_08_unreal_parity_persistent_worker_preview_exchange_recover(self) -> None:
        # 1. Persistent worker PID reuse + warm speed + respawn after timeout (across separate sample roots!)
        r1 = sdk.eval_code_mode_isolated("result = proj.get('Hero_01_Locomotion').summary()['stem']", root=HERO_ROOT)
        t0 = time.perf_counter()
        r2 = sdk.eval_code_mode_isolated("result = proj.get('Orcs_Captain').summary()['stem']", root=HAVOK_ROOT)
        dt_warm_ms = (time.perf_counter() - t0) * 1000.0
        self.assertTrue(r1["ok"] and r2["ok"])
        self.assertEqual(r1["worker_pid"], r2["worker_pid"])
        self.assertLess(dt_warm_ms, 150.0, f"Warm persistent worker too slow: {dt_warm_ms:.1f} ms")

        to_res = sdk.eval_code_mode_isolated("while True:\n    pass\n", root=HERO_ROOT, timeout_sec=0.5)
        self.assertFalse(to_res["ok"])
        self.assertEqual(to_res["code"], "SANDBOX_REJECTED")
        r3 = sdk.eval_code_mode_isolated("result = 42", root=HERO_ROOT)
        self.assertTrue(r3["ok"] and r3["result"] == 42)
        self.assertNotEqual(r3["worker_pid"], r1["worker_pid"])

        # 2. Input size, AST node, and loop list limits
        too_big = "x = '" + ("a" * 33000) + "'\n"
        self.assertEqual(sdk.eval_code_mode_isolated(too_big, root=HERO_ROOT)["code"], "SANDBOX_REJECTED")
        too_many_nodes = "\n".join(f"x{i} = {i}" for i in range(600))
        self.assertEqual(sdk.eval_code_mode_isolated(too_many_nodes, root=HERO_ROOT)["code"], "SANDBOX_REJECTED")
        too_many_items = "for s in [" + ", ".join(f"'s{i}'" for i in range(65)) + "]:\n    pass\n"
        self.assertEqual(sdk.eval_code_mode_isolated(too_many_items, root=HERO_ROOT)["code"], "SANDBOX_REJECTED")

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
        }, legacy=False, root=HERO_ROOT)["result"]["content"][0]["text"])
        self.assertEqual(no_prev["code"], "REVISION_CONFLICT")

        files_to_restore = [
            HERO_ROOT / "Content" / "StateMachines" / "Hero_01_Locomotion.st.json",
            HERO_ROOT / "Maps" / "History" / "Hero_01_Locomotion.json",
        ]
        backups = {p: p.read_bytes() for p in files_to_restore}
        try:
            prev_res = json.loads(mcp.respond({
                "jsonrpc": "2.0", "id": 22, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": edit_code, "apply": False}},
            }, legacy=False, root=HERO_ROOT)["result"]["content"][0]["text"])
            self.assertTrue(prev_res["ok"] and prev_res["preview"] and not prev_res["applied"])

            # Mismatched code must fail with REVISION_CONFLICT
            bad_apply = json.loads(mcp.respond({
                "jsonrpc": "2.0", "id": 23, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": edit_code + "\nresult = 2", "apply": True}},
            }, legacy=False, root=HERO_ROOT)["result"]["content"][0]["text"])
            self.assertEqual(bad_apply["code"], "REVISION_CONFLICT")

            # Re-preview and apply with matching code -> succeeds
            prev_res2 = json.loads(mcp.respond({
                "jsonrpc": "2.0", "id": 24, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": edit_code, "apply": False}},
            }, legacy=False, root=HERO_ROOT)["result"]["content"][0]["text"])
            app_res = json.loads(mcp.respond({
                "jsonrpc": "2.0", "id": 25, "method": "tools/call",
                "params": {"name": "motion_eval", "arguments": {"code": edit_code, "apply": True}},
            }, legacy=False, root=HERO_ROOT)["result"]["content"][0]["text"])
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

        # 5. `.rollback` journal blocking & `ms recover --apply` on samples/havok_demos
        st_p = HAVOK_ROOT / "Content" / "StateMachines" / "Orcs_Captain.st.json"
        orig_orc = st_p.read_bytes()
        rb_dir = HAVOK_ROOT / "Maps" / "History" / ".rollback"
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
                root=HAVOK_ROOT,
                apply=True,
            )
            self.assertFalse(blk["ok"])
            self.assertEqual(blk["code"], "RECOVERY_REQUIRED")

            # `ms recover Orcs_Captain --json` reports pending; `--apply` restores exact original bytes
            rc_s, out_s, _ = run_cli("recover", "Orcs_Captain", "--json", root=HAVOK_ROOT)
            self.assertEqual(rc_s, 1)
            self.assertEqual(json.loads(out_s)["code"], "RECOVERY_REQUIRED")

            rc_r, out_r, _ = run_cli("recover", "Orcs_Captain", "--apply", "--json", root=HAVOK_ROOT)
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
        # 1. Unified `Content/graph.behavior.json` exists; legacy `project.settings.json` / `interop.settings.json` do not
        broot_p = MOTION_ROOT / "Content" / "graph.behavior.json"
        self.assertTrue(broot_p.is_file())
        self.assertFalse((MOTION_ROOT / "Content" / "project.settings.json").exists())
        self.assertFalse((MOTION_ROOT / "Content" / "interop.settings.json").exists())

        rc_p, out_p, err_p = run_cli("settings", "project", "--json")
        self.assertEqual(rc_p, 0, f"settings project failed: {out_p} {err_p}")
        ps_rep = json.loads(out_p)
        self.assertTrue(ps_rep["ok"])
        ps = ps_rep["settings"]
        self.assertEqual(ps["kind"], "Behavior")
        self.assertEqual(ps["version"], 6)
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

        # 3. Runtime target_space override leaves `Content/graph.behavior.json` untouched and creates no interop file
        br_before = broot_p.read_bytes()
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
        self.assertEqual(broot_p.read_bytes(), br_before)
        self.assertFalse((MOTION_ROOT / "Content" / "interop.settings.json").exists())

        # 4. Validation rejects parallel axes (+X / -X) and non-positive fps
        bad_space = {
            "version": 6,
            "kind": "Behavior",
            "id": sdk.DEFAULT_BEHAVIOR_ROOT_ID,
            "st": "StateMachines",
            "bt": None,
            "interchange": {
                "units": {"length": "m", "angle": "radian", "time": "second"},
                "coordinates": {"handedness": "right", "forward": "+X", "up": "-X"},
                "evaluation": {"fps": 0},
            },
        }
        bad_val = sdk.validate_behavior_root(bad_space)
        self.assertFalse(bad_val["ok"])
        self.assertTrue(any("orthogonal" in e for e in bad_val["errors"]))
        self.assertTrue(any("fps" in e for e in bad_val["errors"]))

    def test_10_pc_unreal_cross_compat_vectors_space_exchange_and_mcp(self) -> None:
        # 1. PC reference vectors SHA-256 (exact 3-vector parity)
        vec1 = {"name": "한글", "values": [0.15, 0.70710678, -0.0, 1.0, 1e-5, 1e9, 1e20]}
        self.assertEqual(
            sdk.compute_interchange_hash(vec1)["hash"],
            "ddfe2e5bfd83a058c1777de2a06b4ca01293f3c6a0fe1a81bf80a765be75ef83",
        )
        vec2 = {
            "data": {
                "initial": "idle",
                "states": {"idle": {}, "walk": {}},
                "transitionOrder": ["move"],
                "transitions": {"move": {"from": "idle", "priority": 1, "to": "walk"}},
            },
            "format": "MotionFlow",
            "id": "hero",
            "kind": "ST",
            "profile": "motionflow.interchange/1",
            "version": 1,
        }
        self.assertEqual(
            sdk.compute_interchange_hash(vec2)["hash"],
            "5626cfabf5affbe7e956da4eb798f0604e435676e466175f51afbea5aa88a263",
        )
        vec3 = {
            "data": {"initial": "idle", "states": {"idle": {}}, "transitionOrder": [], "transitions": {}},
            "format": "MotionFlow",
            "id": "hero",
            "kind": "ST",
            "profile": "motionflow.interchange/1",
            "version": 1,
        }
        self.assertEqual(
            sdk.compute_interchange_hash(vec3)["hash"],
            "ff95ec0e722fe405890d63ef150c7e5a9e1ea408da22252cd76bd2dbcce57a53",
        )

        # 2. Basis cross-product sign fix & motion_space conversion vectors + round-trip
        plan = sdk.resolve_conversion_plan(MOTION_ROOT, direction="export", profile="unreal.motionflow/1")
        self.assertTrue(plan["ok"])
        self.assertEqual(plan["transforms"]["basis_vectors"]["source"]["right"], [1, 0, 0])
        self.assertEqual(plan["transforms"]["basis_vectors"]["target"]["right"], [0, 1, 0])

        conv = sdk.convert_space_values(
            {"position": [1, 2, 3], "direction": [1, 0, 0], "rotation": [0, 1, 0, 0]},
            from_space="godot",
            to_space="unreal",
        )
        self.assertTrue(conv["ok"], conv)
        self.assertEqual(conv["converted"]["position"], [-300, 100, 200])
        self.assertEqual(conv["converted"]["direction"], [0, 1, 0])
        self.assertEqual(conv["converted"]["rotation"], [0, 0, -1, 0])
        self.assertEqual(len(conv["conversions"]), 3)

        # Round-trip Unreal -> Godot
        rt = sdk.convert_space_values(conv["converted"], from_space="unreal", to_space="godot")
        self.assertTrue(rt["ok"], rt)
        self.assertEqual(rt["converted"]["position"], [1, 2, 3])
        self.assertEqual(rt["converted"]["direction"], [1, 0, 0])
        self.assertEqual(rt["converted"]["rotation"], [0, 1, 0, 0])

        # Time frame (0.5s -> 23.976fps = 11.988) & custom length (2m -> 0.5m/unit = 4)
        t_res = sdk.convert_space_values(
            "time", 0.5,
            from_space="godot",
            to_space={"preset": "godot", "units": {"time": "frame"}, "evaluation": {"fps": 23.976}},
        )
        self.assertTrue(t_res["ok"], t_res)
        self.assertAlmostEqual(t_res["converted"], 11.988, places=6)

        t_ms = sdk.convert_space_values(
            "time", 0.25,
            from_space="godot",
            to_space={"preset": "godot", "units": {"time": "millisecond"}},
        )
        self.assertTrue(t_ms["ok"], t_ms)
        self.assertEqual(t_ms["converted"], 250)

        l_res = sdk.convert_space_values(
            "length", 2,
            from_space="godot",
            to_space={"preset": "godot", "units": {"length": "custom", "metersPerUnit": 0.5}},
        )
        self.assertTrue(l_res["ok"], l_res)
        self.assertEqual(l_res["converted"], 4)

        # Angle conversion (radian <-> degree) and identity conversion changed=False
        import math
        a_res = sdk.convert_space_values("angle", math.pi / 2.0, from_space="godot", to_space="unreal")
        self.assertTrue(a_res["ok"], a_res)
        self.assertEqual(a_res["converted"], 90)
        self.assertTrue(a_res["changed"])
        id_res = sdk.convert_space_values("position", [1, 2, 3], from_space="godot", to_space="godot")
        self.assertTrue(id_res["ok"] and not id_res["changed"] and id_res["converted"] == [1, 2, 3])

        # Non-unit quaternion rejected
        bad_q = sdk.convert_space_values("rotation", [1, 1, 0, 0], from_space="godot", to_space="unreal")
        self.assertFalse(bad_q["ok"])
        self.assertEqual(bad_q["code"], "VALIDATION_FAILED")

        # CLI `ms space` & `ms schema`
        rc_sp, out_sp, err_sp = run_cli(
            "space", "convert", "--from", "godot", "--to", "unreal",
            "--position", "1,2,3", "--direction", "1,0,0", "--rotation", "0,1,0,0", "--json",
        )
        self.assertEqual(rc_sp, 0, f"ms space failed: {out_sp} {err_sp}")
        sp_json = json.loads(out_sp)
        self.assertEqual(sp_json["converted"]["position"], [-300, 100, 200])
        self.assertEqual(sp_json["converted"]["rotation"], [0, 0, -1, 0])

        rc_sc, out_sc, _ = run_cli("schema", "--json")
        self.assertEqual(rc_sc, 0)
        self.assertIn("behavior", json.loads(out_sc)["schemas"])
        rc_sc2, out_sc2, _ = run_cli("schema", "behavior", "--json")
        self.assertEqual(rc_sc2, 0)
        self.assertEqual(json.loads(out_sc2)["schema"]["title"], "MotionFlow v6 Behavior Root")

        # MCP `doc.space()`, `doc.set_space()`, `doc.convert()` with unified `graph.behavior.json`
        mcp_space = json.loads(mcp.respond({
            "jsonrpc": "2.0", "id": 31, "method": "tools/call",
            "params": {
                "name": "motion_eval",
                "arguments": {
                    "apply": False,
                    "code": (
                        "s0 = doc.space()\n"
                        "set_r = doc.set_space({'export': {'target': 'unreal'}})\n"
                        "c_r = doc.convert('export', {'position': [1, 2, 3], 'direction': [1, 0, 0], 'rotation': [0, 1, 0, 0]})\n"
                        "result = {'s0_fps': s0['project']['evaluation']['fps'], 'exp_fps': doc.space()['export']['target']['evaluation']['fps'], 'pos': c_r['converted']['position'], 'rot': c_r['converted']['rotation'], 'changed': set_r['changed']}"
                    ),
                },
            },
        }, legacy=False)["result"]["content"][0]["text"])
        self.assertTrue(mcp_space["ok"], mcp_space)
        self.assertEqual(
            mcp_space["result"],
            {"s0_fps": 60, "exp_fps": 30, "pos": [-300, 100, 200], "rot": [0, 0, -1, 0], "changed": True},
        )
        self.assertEqual(len(mcp_space["conversions"]), 1)
        self.assertEqual(mcp_space["conversions"][0]["direction"], "export")
        self.assertEqual(mcp_space["conversions"][0]["converted"]["position"], [-300, 100, 200])

        # 2b. Unified `graph.behavior.json` closed schema & CLI `ms space NAME --settings ... --direction ... --apply`
        # Closed 6-key & interchange validation parity with Unreal MotionDocument.cpp / motion_space.py
        self.assertFalse(sdk.validate_behavior_root({"version": 6.0, "kind": "Behavior", "id": "a" * 32, "st": "graph.st.json", "bt": "graph.bt.json", "interchange": {}})["ok"])
        self.assertFalse(sdk.validate_behavior_root({"version": 6, "kind": "behavior", "id": "a" * 32, "st": "graph.st.json", "bt": "graph.bt.json", "interchange": {}})["ok"])
        self.assertFalse(sdk.validate_behavior_root({"version": 6, "kind": "Behavior", "id": "a" * 32, "st": "graph.st.json", "bt": "graph.bt.json", "interchange": {}, "format": "MotionGraph"})["ok"])
        self.assertTrue(sdk.validate_interchange_block({"units": {"length": "m", "angle": "radian", "time": "second"}}))  # partial rejected
        self.assertTrue(sdk.validate_interchange_block({"units": {"length": "m", "angle": "radian", "time": "second", "metersPerUnit": 1.0}, "coordinates": {"handedness": "right", "forward": "-Z", "up": "+Y"}, "evaluation": {"fps": 60}}))  # built-in rejects metersPerUnit
        self.assertTrue(sdk.validate_interchange_block({"project": sdk.SPACE_PRESETS["godot"]}))  # persisted project key rejected
        full_ic = {
            "units": {"length": "custom", "angle": "degree", "time": "frame", "metersPerUnit": 0.5},
            "coordinates": {"handedness": "left", "forward": "+X", "up": "+Z"},
            "evaluation": {"fps": 23.976},
            "import": {"source": "godot"},
            "export": {"target": "godot"},
        }
        self.assertEqual(sdk.validate_interchange_block(full_ic), [])
        self.assertTrue(sdk.validate_behavior_root({"version": 6, "kind": "Behavior", "id": "ad29931249beeea261c1caa37ef66a28", "st": "graph.st.json", "bt": "graph.bt.json", "interchange": full_ic}, strict_unreal_refs=True)["ok"])

        # CLI `ms space Hero_01_Locomotion` preview -> apply adds ONLY Behaviors/<stem>.behavior.json & keeps ST semantic_hash identical
        beh_p = HERO_ROOT / "Content" / "Behaviors" / "Hero_01_Locomotion.behavior.json"
        st_p_h = HERO_ROOT / "Content" / "StateMachines" / "Hero_01_Locomotion.st.json"
        st_orig_h = st_p_h.read_bytes()
        beh_orig = beh_p.read_bytes() if beh_p.exists() else None
        try:
            beh_p.unlink(missing_ok=True)
            cfg_json = json.dumps({"import": {"source": "unreal"}})
            val_json = json.dumps({"position": [-300, 100, 200]})
            rc_p1, out_p1, err_p1 = run_cli("space", "Hero_01_Locomotion", "--settings", cfg_json, "--direction", "import", "--values", val_json, "--json", root=HERO_ROOT)
            self.assertEqual(rc_p1, 0, f"ms space preview failed: {out_p1} {err_p1}")
            sp_prev = json.loads(out_p1)
            self.assertTrue(sp_prev["ok"] and sp_prev["dry_run"] and not sp_prev["applied"])
            self.assertEqual(sp_prev["converted"]["position"], [1, 2, 3])
            self.assertFalse(beh_p.exists())
            sem_before = sp_prev["semantic_hash"]

            # Apply without --expected-revision/--preview must be rejected
            rc_no, out_no, _ = run_cli("space", "Hero_01_Locomotion", "--settings", cfg_json, "--apply", "--json", root=HERO_ROOT)
            self.assertEqual(rc_no, 1)
            self.assertEqual(json.loads(out_no)["code"], "REVISION_CONFLICT")

            # Apply with matching revision & preview writes ONLY Hero_01_Locomotion.behavior.json
            rc_ap, out_ap, err_ap = run_cli(
                "space", "Hero_01_Locomotion",
                "--settings", cfg_json,
                "--expected-revision", sp_prev["base_revision"],
                "--preview", sp_prev["preview"],
                "--apply", "--json",
                root=HERO_ROOT,
            )
            self.assertEqual(rc_ap, 0, f"ms space apply failed: {out_ap} {err_ap}")
            sp_app = json.loads(out_ap)
            self.assertTrue(sp_app["ok"] and sp_app["applied"])
            self.assertEqual(sp_app["saved_files"], ["Content/Behaviors/Hero_01_Locomotion.behavior.json"])
            self.assertEqual(sp_app["semantic_hash"], sem_before)
            self.assertEqual(st_p_h.read_bytes(), st_orig_h)
            self.assertTrue(beh_p.is_file())
            written_beh = json.loads(beh_p.read_text(encoding="utf-8"))
            self.assertEqual(set(written_beh.keys()), {"version", "kind", "id", "st", "bt", "interchange"})
            self.assertEqual(written_beh["version"], 6)
            self.assertEqual(written_beh["kind"], "Behavior")
        finally:
            if beh_orig is None:
                beh_p.unlink(missing_ok=True)
                if beh_p.parent.exists() and not any(beh_p.parent.iterdir()):
                    beh_p.parent.rmdir()
            else:
                beh_p.write_bytes(beh_orig)

        # 3. `check_exchange_file()` strict PC parity edge cases
        with tempfile.TemporaryDirectory(prefix="ms_pc_exch_") as td:
            tdp = Path(td)

            def _check(name: str, payload: dict | bytes) -> dict:
                p = tdp / name
                if isinstance(payload, bytes):
                    p.write_bytes(payload)
                else:
                    p.write_bytes(sdk.stringify_interchange(payload).encode("utf-8"))
                return sdk.check_exchange_file(p)

            # Valid Hero ST vectors -> semantic_hash matches PC full canonical SHA-256
            r_v2 = _check("v2.st.json", vec2)
            self.assertTrue(r_v2["ok"], r_v2)
            self.assertEqual(r_v2["semantic_hash"], "5626cfabf5affbe7e956da4eb798f0604e435676e466175f51afbea5aa88a263")
            self.assertEqual(r_v2["result_hash"], r_v2["semantic_hash"])

            r_v3 = _check("v3.st.json", vec3)
            self.assertTrue(r_v3["ok"], r_v3)
            self.assertEqual(r_v3["semantic_hash"], "ff95ec0e722fe405890d63ef150c7e5a9e1ea408da22252cd76bd2dbcce57a53")

            # Double trailing LF rejected
            r_lf2 = _check("double_lf.st.json", sdk.stringify_interchange(vec3).encode("utf-8") + b"\n")
            self.assertFalse(r_lf2["ok"])
            self.assertEqual(r_lf2["code"], "VALIDATION_FAILED")

            # BT kind, data.bt, data.behaviorTree, wildcard from='*' -> UNSUPPORTED_FEATURE
            r_bt = _check("bt.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "BT", "id": "b1", "data": {}})
            self.assertEqual(r_bt["code"], "UNSUPPORTED_FEATURE")
            r_databt = _check("databt.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": "s1", "data": {"initial": "idle", "states": {"idle": {}}, "transitions": {}, "transitionOrder": [], "bt": {}}})
            self.assertEqual(r_databt["code"], "UNSUPPORTED_FEATURE")
            r_databtree = _check("databtree.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": "s2", "data": {"initial": "idle", "states": {"idle": {}}, "transitions": {}, "transitionOrder": [], "behaviorTree": {}}})
            self.assertEqual(r_databtree["code"], "UNSUPPORTED_FEATURE")
            r_wild = _check("wild.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": "s3", "data": {"initial": "idle", "states": {"idle": {}}, "transitions": {"e1": {"from": "*", "to": "idle", "priority": 0}}, "transitionOrder": ["e1"]}})
            self.assertEqual(r_wild["code"], "UNSUPPORTED_FEATURE")

            # ST strict rules: empty states, layout fields in state, missing/dup transitionOrder, bad priority int32, bool version, to=='*'
            self.assertEqual(_check("empty_states.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": "e1", "data": {"initial": "", "states": {}, "transitions": {}, "transitionOrder": []}})["code"], "VALIDATION_FAILED")
            self.assertEqual(_check("state_xy.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": "e2", "data": {"initial": "idle", "states": {"idle": {"x": 10}}, "transitions": {}, "transitionOrder": []}})["code"], "VALIDATION_FAILED")
            self.assertEqual(_check("state_edlay.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": "e2b", "data": {"initial": "idle", "states": {"idle": {"editorLayout": {}}}, "transitions": {}, "transitionOrder": []}})["code"], "VALIDATION_FAILED")
            self.assertEqual(_check("missing_ord.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": "e3", "data": {"initial": "idle", "states": {"idle": {}}, "transitions": {"m1": {"from": "idle", "to": "idle", "priority": 1}}, "transitionOrder": []}})["code"], "VALIDATION_FAILED")
            self.assertEqual(_check("dup_ord.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": "e3b", "data": {"initial": "idle", "states": {"idle": {}}, "transitions": {"m1": {"from": "idle", "to": "idle", "priority": 1}}, "transitionOrder": ["m1", "m1"]}})["code"], "VALIDATION_FAILED")
            self.assertEqual(_check("bool_ver.json", {"format": "MotionFlow", "version": True, "profile": "motionflow.interchange/1", "kind": "ST", "id": "e4", "data": {"initial": "idle", "states": {"idle": {}}, "transitions": {}, "transitionOrder": []}})["code"], "VALIDATION_FAILED")
            self.assertEqual(_check("wild_to.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": "e5", "data": {"initial": "idle", "states": {"idle": {}}, "transitions": {"m1": {"from": "idle", "to": "*", "priority": 1}}, "transitionOrder": ["m1"]}})["code"], "VALIDATION_FAILED")
            for idx, bad_p in enumerate((1.5, True, 2147483648, -2147483649)):
                self.assertEqual(_check(f"bad_prio_{idx}.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "ST", "id": f"p{idx}", "data": {"initial": "idle", "states": {"idle": {}}, "transitions": {"m1": {"from": "idle", "to": "idle", "priority": bad_p}}, "transitionOrder": ["m1"]}})["code"], "VALIDATION_FAILED")

            # Ragdoll / Character / Layout rules & semantic_hash parity (Layout == None, others == full canonical SHA-256)
            rag_doc = {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "Ragdoll", "id": "r1", "data": {"skeleton": "hero_skel", "origin": "Pelvis", "anchor": "Pelvis", "bodies": {"Pelvis": {}}, "bodyOrder": ["Pelvis"]}}
            r_rag_ok = _check("rag_ok.json", rag_doc)
            self.assertTrue(r_rag_ok["ok"], r_rag_ok)
            self.assertEqual(r_rag_ok["semantic_hash"], sdk.compute_sha256_bytes(sdk.stringify_interchange(rag_doc).encode("utf-8")))
            self.assertEqual(_check("rag_bad.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "Ragdoll", "id": "r2", "data": {"skeleton": "hero_skel", "origin": "*", "anchor": "Pelvis", "bodies": {"Pelvis": {}}, "bodyOrder": []}})["code"], "VALIDATION_FAILED")

            ch_doc = {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "Character", "id": "c1", "data": {"skeleton": "hero_skel", "st": "st_hero"}}
            r_ch_ok = _check("ch_ok.json", ch_doc)
            self.assertTrue(r_ch_ok["ok"], r_ch_ok)
            self.assertEqual(r_ch_ok["semantic_hash"], sdk.compute_sha256_bytes(sdk.stringify_interchange(ch_doc).encode("utf-8")))
            self.assertEqual(_check("ch_bad.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "Character", "id": "c2", "data": {"skeleton": "", "st": "*"}})["code"], "VALIDATION_FAILED")

            r_lay_ok = _check("lay_ok.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "Layout", "id": "l1", "data": {"graphId": "hero", "nodes": {"idle": {"x": 0, "y": 10.5}}}})
            self.assertTrue(r_lay_ok["ok"], r_lay_ok)
            self.assertIsNone(r_lay_ok["semantic_hash"])
            self.assertTrue(r_lay_ok["interchange_hash"])
            self.assertEqual(_check("lay_bad.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "Layout", "id": "l2", "data": {"graphId": "", "nodes": {"idle": {"x": "bad", "y": 0}}}})["code"], "VALIDATION_FAILED")
            self.assertEqual(_check("lay_bool.json", {"format": "MotionFlow", "version": 1, "profile": "motionflow.interchange/1", "kind": "Layout", "id": "l3", "data": {"graphId": "*", "nodes": {"idle": {"x": True, "y": 0}}}})["code"], "VALIDATION_FAILED")

        # 4. Profiles, IO_ERROR, CLI preview-first default, MCP 256 KiB cap & 1-shot invalidation
        self.assertIn("Behavior", sdk.PROFILES["unreal.motionflow/1"]["kinds"])
        self.assertIn("IO_ERROR", sdk.ERROR_CODES)

        # CLI write without --apply defaults to safe dry-run preview
        st_path = HERO_ROOT / "Content" / "StateMachines" / "Hero_01_Locomotion.st.json"
        before_st = st_path.read_bytes()
        rc_def, out_def, err_def = run_cli("state", "add", "Hero_01_Locomotion", "DefaultPreviewOnlyState", "--clip", "Idle", "--json", root=HERO_ROOT)
        self.assertEqual(rc_def, 0, f"ms state default preview failed: {out_def} {err_def}")
        def_res = json.loads(out_def)
        self.assertTrue(def_res["ok"] and def_res["dry_run"] and not def_res["applied"] and def_res["changed"])
        self.assertEqual(st_path.read_bytes(), before_st)

        # MCP stdio 256 KiB limit (in-process & real stdio subprocess)
        oversized = mcp.process_stdio_line(b" " * (mcp.MAX_STDIO_REQUEST_BYTES + 1))
        self.assertEqual(oversized["error"]["code"], -32600)
        proc_mcp = subprocess.run(
            [sys.executable, str(TOOLS_DIR / "motion_studio_mcp.py")],
            input=(b"{" + b" " * mcp.MAX_STDIO_REQUEST_BYTES + b"}\n"),
            capture_output=True,
            timeout=10,
        )
        self.assertEqual(proc_mcp.returncode, 0)
        mcp_err = json.loads(proc_mcp.stdout.decode("utf-8").strip())
        self.assertEqual(mcp_err["error"]["code"], -32600)

        # MCP 1-shot invalidation: mismatched apply=True invalidates _LAST_PREVIEW so matching apply=True also fails
        mcp.reset_preview_state()
        edit_code = (
            "ch = proj.get('Hero_01_Locomotion')\n"
            "ch.st_doc['states']['Idle']['_test_oneshot'] = 'v1'\n"
            "ch.dirty_st = True\n"
            "result = {'ok': True}"
        )
        p1 = json.loads(mcp.respond({
            "jsonrpc": "2.0", "id": 41, "method": "tools/call",
            "params": {"name": "motion_eval", "arguments": {"code": edit_code, "apply": False}},
        }, legacy=False, root=HERO_ROOT)["result"]["content"][0]["text"])
        self.assertTrue(p1["ok"] and p1["preview"])

        # Reject with mismatched code -> clears _LAST_PREVIEW
        rej = json.loads(mcp.respond({
            "jsonrpc": "2.0", "id": 42, "method": "tools/call",
            "params": {"name": "motion_eval", "arguments": {"code": edit_code + "\nresult = 99", "apply": True}},
        }, legacy=False, root=HERO_ROOT)["result"]["content"][0]["text"])
        self.assertEqual(rej["code"], "REVISION_CONFLICT")

        # Retrying original matching code WITHOUT re-previewing must fail (1-shot invalidated!)
        stale = json.loads(mcp.respond({
            "jsonrpc": "2.0", "id": 43, "method": "tools/call",
            "params": {"name": "motion_eval", "arguments": {"code": edit_code, "apply": True}},
        }, legacy=False, root=HERO_ROOT)["result"]["content"][0]["text"])
        self.assertEqual(stale["code"], "REVISION_CONFLICT")
        self.assertEqual(st_path.read_bytes(), before_st)
        mcp.reset_preview_state()


if __name__ == "__main__":
    unittest.main(verbosity=2)
