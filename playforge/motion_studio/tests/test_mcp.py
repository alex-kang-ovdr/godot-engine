#!/usr/bin/env python3
"""Real Godot/controller/TCP/stdio integration checks. No LLM or external service."""
from __future__ import annotations

import importlib.util
import json
import os
from pathlib import Path
import queue
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("playforge_mcp", ROOT / "tools/mcp_server.py")
MCP = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MCP)

HARNESS = '''extends SceneTree
var controller
var bridge
func _initialize():
 call_deferred("run")
func run():
 controller = load("res://addons/playforge_motion/controller.gd").new()
 root.add_child(controller)
 controller.configure()
 bridge = load("res://addons/playforge_motion/io/mcp_bridge.gd").new()
 root.add_child(bridge)
 var info = bridge.start(controller)
 print("MCP_TEST_READY " + JSON.stringify(info))
func _process(_delta):
 if FileAccess.file_exists("user://stop_test"):
  if bridge: bridge.stop()
  if controller: controller.queue_free()
  quit(0)
 if FileAccess.file_exists("user://readonly_test"):
  if controller: controller.agent_write_enabled = false
 elif controller:
  controller.agent_write_enabled = true
 if FileAccess.file_exists("user://busy_test"):
  if controller: controller.busy = true
 elif controller:
  controller.busy = false
 if controller:
  controller.journal.agent_write_allowed = not FileAccess.file_exists("user://capability_test")
  if FileAccess.file_exists("user://gesture_test"):
   if controller.journal.gesture_owner.is_empty(): controller.journal.begin_gesture("test-native-drag")
  elif controller.journal.gesture_owner == "test-native-drag":
   controller.journal.end_gesture("test-native-drag")
 return false
'''


class NativeMCPTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        binary = os.environ.get("GODOT", shutil.which("godot") or shutil.which("godot4") or "")
        if not binary:
            raise unittest.SkipTest("Godot executable is required")
        cls.temp = tempfile.TemporaryDirectory(prefix="playforge-mcp-test-")
        work = Path(cls.temp.name)
        addon = ROOT / "addons/playforge_motion"
        dependencies = ["controller.gd", "io/motion_io.gd", "io/graph_export.gd", "io/mcp_bridge.gd", "io/session_precision.gd", "resources/default_document.json"]
        dependencies += [str(path.relative_to(addon)) for path in (addon / "core").glob("*.gd")]
        for rel in dependencies:
            target = work / "addons/playforge_motion" / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / "addons/playforge_motion" / rel, target)
        (work / "project.godot").write_text('config_version=5\n[application]\nconfig/name="PlayForge MCP Integration Test"\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n', encoding="utf-8")
        (work / "harness.gd").write_text(HARNESS, encoding="utf-8")
        env = dict(os.environ, XDG_DATA_HOME=str(work / "data"), APPDATA=str(work / "data"))
        cls.process = subprocess.Popen([binary, "--headless", "--path", str(work), "--script", "res://harness.gd"],
                                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=env)
        lines: queue.Queue[str] = queue.Queue()
        cls.log: list[str] = []
        def capture():
            for line in cls.process.stdout:
                cls.log.append(line)
                lines.put(line)
        cls.thread = threading.Thread(target=capture, daemon=True)
        cls.thread.start()
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            try:
                line = lines.get(timeout=0.5)
            except queue.Empty:
                if cls.process.poll() is not None:
                    break
                continue
            if line.startswith("MCP_TEST_READY "):
                info = json.loads(line.partition("MCP_TEST_READY ")[2])
                if not info.get("ok"):
                    raise AssertionError(info)
                cls.connection = Path(info["config_path"])
                cls.config = json.loads(cls.connection.read_text())
                return
        cls.process.terminate()
        raise AssertionError("Godot bridge did not start:\n" + "".join(cls.log))

    @classmethod
    def tearDownClass(cls):
        if getattr(cls, "connection", None):
            (cls.connection.parent / "stop_test").touch()
            cls.process.wait(timeout=10)
            assert not cls.connection.exists(), "Token file must be removed on shutdown"
        elif hasattr(cls, "process"):
            cls.process.terminate()
        if hasattr(cls, "temp"):
            cls.temp.cleanup()

    def call(self, name, arguments=None):
        return MCP.call_bridge(self.connection, name, arguments or {})

    def test_01_loopback_and_file_permissions(self):
        self.assertEqual(self.config["host"], "127.0.0.1")
        self.assertEqual(len(self.config["token"]), 64)
        if os.name == "posix":
            self.assertEqual(self.connection.stat().st_mode & 0o777, 0o600)
        state = self.call("motion_read_state", {"include_document": False})
        self.assertTrue(state["ok"])
        self.assertNotIn("document", state)

    def test_02_invalid_token(self):
        with socket.create_connection(("127.0.0.1", self.config["port"]), timeout=5) as stream:
            stream.sendall((json.dumps({"token": "0" * 64, "tool": "motion_read_state", "arguments": {}}) + "\n").encode())
            result = json.loads(stream.makefile("rb").readline())
        self.assertEqual(result["error"]["code"], "UNAUTHORIZED")

    def test_03_read_and_pose(self):
        clips = self.call("animation_list_assets")["clips"]
        self.assertTrue({"clip:walk", "clip:jump", "clip:idle"}.issubset({clip["id"] for clip in clips}))
        pose = self.call("animation_sample_pose", {"clip_id": "clip:walk", "frame": 15})
        self.assertTrue(pose["ok"])
        self.assertEqual(len(pose["world"]), 17)
        self.assertEqual(len(pose["world"]["Head"]["basis_columns"]), 3)
        self.assertEqual(len(pose["root_delta"]), 3)

    def test_04_apply_retry_undo_review(self):
        state = self.call("motion_read_state")
        command = {"op": "asset_set_key", "clip_id": "clip:walk", "bone_id": "UpperLeg_L", "property": "rotation", "axis": "x", "frame": 15, "value": 18}
        preview = self.call("motion_preview_commands", {"commands": [command]})
        self.assertTrue(preview["ok"])
        self.assertNotIn("document", preview)
        self.assertEqual(self.call("motion_read_state", {"include_document": False})["revision"], state["revision"])
        request = {"commands": [command], "base_revision": state["revision"], "request_id": "mcp-test-change", "label": "MCP 키 수정"}
        applied = self.call("motion_apply_commands", request)
        self.assertTrue(applied["ok"], applied)
        self.assertTrue(self.call("motion_apply_commands", request)["duplicate"])
        changed_request = {**request, "request_id": "mcp-stale"}
        self.assertEqual(self.call("motion_apply_commands", changed_request)["error"]["code"], "STALE_REVISION")
        self.assertTrue(self.call("motion_undo_transaction")["ok"])
        self.assertTrue(self.call("motion_redo_transaction")["ok"])
        self.assertTrue(self.call("motion_review_snapshot", {"commit_id": "c000"})["ok"])
        request["base_revision"] = self.call("motion_read_state", {"include_document": False})["revision"]
        request["request_id"] = "mcp-review-write"
        self.assertEqual(self.call("motion_apply_commands", request)["error"]["code"], "READ_ONLY")
        self.assertTrue(self.call("motion_fork_snapshot", {"commit_id": "c000", "label": "MCP branch"})["ok"])
        history = self.call("motion_history")
        self.assertGreaterEqual(len(history["branches"]), 2)
        self.assertTrue(any(e["source"] == "mcp" for e in history["entries"]))
        self.assertTrue(all("snapshot" not in e for e in history["entries"]))

    def test_05_capability_and_gesture(self):
        marker = self.connection.parent / "readonly_test"
        marker.touch()
        time.sleep(0.1)
        self.assertEqual(self.call("motion_undo_transaction")["error"]["code"], "READ_ONLY")
        marker.unlink()
        marker = self.connection.parent / "busy_test"
        marker.touch()
        time.sleep(0.1)
        self.assertEqual(self.call("motion_review_snapshot", {"commit_id": ""})["error"]["code"], "GESTURE_BUSY")
        marker.unlink()

    def test_06_invalid_arguments_and_no_file_tools(self):
        self.assertFalse(self.call("animation_sample_pose", {"clip_id": "clip:walk", "frame": "15"})["ok"])
        self.assertFalse(self.call("motion_apply_commands", {"commands": [], "base_revision": -1, "request_id": ""})["ok"])
        self.assertEqual(self.call("animation_export_fbx", {"path": "/tmp/test.fbx"})["error"]["code"], "UNKNOWN_TOOL")
        self.assertFalse(self.call("motion_read_state", {"exec": "anything"})["ok"])

    def test_07_real_stdio_lifecycle(self):
        messages = [
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "integration", "version": "1"}}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
            {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "animation_list_assets", "arguments": {}}},
            {"jsonrpc": "2.0", "id": 4, "method": "ping"},
        ]
        completed = subprocess.run([sys.executable, str(ROOT / "tools/mcp_server.py"), "--connection-file", str(self.connection)],
                                   input="".join(json.dumps(x) + "\n" for x in messages), text=True, capture_output=True, timeout=15, check=True)
        replies = [json.loads(line) for line in completed.stdout.splitlines()]
        self.assertEqual(len(replies), 4)
        self.assertEqual(replies[0]["result"]["protocolVersion"], "2025-11-25")
        self.assertEqual(len(replies[1]["result"]["tools"]), 15)
        tool_index = {tool["name"]: tool for tool in replies[1]["result"]["tools"]}
        self.assertTrue(tool_index["motion_preview_graph_bake"]["annotations"]["readOnlyHint"])
        self.assertFalse(tool_index["motion_bake_graph"]["annotations"]["readOnlyHint"])
        self.assertTrue(tool_index["motion_bake_graph"]["annotations"]["idempotentHint"])
        self.assertEqual(replies[0]["result"]["serverInfo"]["version"], "0.3.0")
        self.assertTrue(replies[2]["result"]["structuredContent"]["ok"])
        self.assertFalse(replies[2]["result"]["isError"])
        self.assertEqual(completed.stderr, "")

    def test_08_graph_validation_evaluation_and_read_only(self):
        before = self.call("motion_read_state")
        validation = self.call("motion_validate_graph")
        self.assertTrue(validation["ok"], validation)
        slow = self.call("motion_evaluate_graph", {"seconds": 0.5, "parameters": {"speed": 1.1}})
        fast = self.call("motion_evaluate_graph", {"seconds": 0.5, "parameters": {"speed": 4.1}})
        self.assertTrue(slow["ok"], slow)
        self.assertTrue(fast["ok"], fast)
        self.assertEqual(len(slow["world"]), 17)
        self.assertEqual(len(slow["world"]["Head"]["basis_columns"]), 3)
        self.assertNotEqual(slow["weights"]["locomotion"], fast["weights"]["locomotion"])
        self.assertNotEqual(slow["locals"]["UpperLeg_L"]["rotation"], fast["locals"]["UpperLeg_L"]["rotation"])
        self.assertEqual(before, self.call("motion_read_state"))
        historical = self.call("motion_evaluate_graph", {"seconds": 0.5, "commit_id": "c000"})
        self.assertTrue(historical["ok"], historical)
        marker = self.connection.parent / "readonly_test"
        marker.touch()
        try:
            time.sleep(0.1)
            self.assertTrue(self.call("motion_evaluate_graph", {"seconds": 0.25})["ok"])
            self.assertTrue(self.call("motion_validate_graph")["ok"])
        finally:
            marker.unlink()

    def test_09_graph_diagnostics_arguments_and_node_commands(self):
        self.assertFalse(self.call("motion_evaluate_graph", {"seconds": "0.5"})["ok"])
        self.assertFalse(self.call("motion_evaluate_graph", {"seconds": -1})["ok"])
        self.assertFalse(self.call("motion_evaluate_graph", {"seconds": 0, "parameters": {"speed": 99}})["ok"])
        self.assertFalse(self.call("motion_validate_graph", {"output_id": "missing"})["ok"])
        self.assertFalse(self.call("motion_validate_graph", {"path": "/tmp/unused"})["ok"])
        before = self.call("motion_read_state")
        commands = [{"op": "set_node", "node_id": "walk", "values": {"playback_speed": 0.5, "phase_offset": 0.25}}]
        self.assertTrue(self.call("motion_preview_commands", {"commands": commands})["ok"])
        applied = self.call("motion_apply_commands", {"commands": commands, "base_revision": before["revision"], "request_id": "mcp-node-timing", "label": "Graph timing"})
        self.assertTrue(applied["ok"], applied)
        sampled = self.call("motion_evaluate_graph", {"seconds": 0.5, "output_id": "walk"})
        self.assertTrue(sampled["ok"], sampled)
        self.assertAlmostEqual(sampled["samples"]["walk"]["frame"], 22.5)
        self.assertTrue(self.call("motion_undo_transaction")["ok"])
        self.assertEqual(before["document"], self.call("motion_read_state")["document"])

    def test_10_bake_preview_is_bounded_and_non_mutating(self):
        before = self.call("motion_read_state")
        history = self.call("motion_history")
        options = {"clip_id": "clip:mcp_v03_preview", "name": "MCP preview", "fps": 30,
                   "duration_frames": 4, "parameters": {"speed": 3.4}}
        preview = self.call("motion_preview_graph_bake", {"options": options})
        self.assertTrue(preview["ok"], preview)
        self.assertTrue(preview["preview_only"])
        self.assertEqual(preview["source_commit_id"], before["cursor_id"])
        self.assertEqual(preview["revision"], before["revision"])
        self.assertEqual(preview["clip"]["scalar_tracks"], 17 * 9)
        self.assertEqual(preview["clip"]["scalar_keys"], 17 * 9 * 5)
        self.assertEqual(preview["report"]["source_document_hash_scheme"], "playforge.motion-document/canonical-json-number-v1")
        self.assertEqual(len(preview["report"]["source_document_sha256"]), 64)
        self.assertNotIn("tracks", preview["clip"])
        self.assertNotIn("document", preview)
        self.assertNotIn("skeleton", preview)
        self.assertLess(len(json.dumps(preview)), 32768)
        historical = self.call("motion_preview_graph_bake", {"options": options, "commit_id": "c000"})
        self.assertTrue(historical["ok"], historical)
        self.assertEqual(historical["source_commit_id"], "c000")
        self.assertEqual(historical["source_revision"], 0)
        self.assertEqual(before, self.call("motion_read_state"))
        self.assertEqual(history, self.call("motion_history"))
        self.assertFalse(self.call("motion_preview_graph_bake", {"options": {"path": "/tmp/not-exposed"}})["ok"])
        self.assertEqual(self.call("motion_preview_graph_bake", {"commit_id": "absent"})["error"]["code"], "COMMIT_NOT_FOUND")

    def test_11_bake_write_revision_gesture_and_review_guards(self):
        before = self.call("motion_read_state")
        options = {"clip_id": "clip:mcp_v03_guarded", "duration_frames": 2}
        request = {"options": options, "expected_revision": before["revision"], "request_id": "mcp-v03-guarded"}
        for bad in [
            {"options": options, "request_id": "missing-revision"},
            {"options": options, "expected_revision": before["revision"]},
            {**request, "expected_revision": "0"},
            {**request, "expected_revision": -1},
            {**request, "request_id": " "},
            {**request, "commit_id": "c000"},
        ]:
            self.assertEqual(self.call("motion_bake_graph", bad)["error"]["code"], "INVALID_ARGUMENTS")
        self.assertEqual(self.call("motion_bake_graph", {**request, "expected_revision": before["revision"] + 99})["error"]["code"], "STALE_REVISION")
        for marker_name, code in [("readonly_test", "READ_ONLY"), ("capability_test", "READ_ONLY"),
                                  ("busy_test", "GESTURE_BUSY"), ("gesture_test", "GESTURE_BUSY")]:
            marker = self.connection.parent / marker_name
            marker.touch()
            try:
                time.sleep(0.1)
                self.assertEqual(self.call("motion_bake_graph", request)["error"]["code"], code)
                self.assertTrue(self.call("motion_preview_graph_bake", {"options": options})["ok"])
            finally:
                marker.unlink()
                time.sleep(0.1)
        self.assertTrue(self.call("motion_review_snapshot", {"commit_id": "c000"})["ok"])
        try:
            self.assertEqual(self.call("motion_bake_graph", request)["error"]["code"], "READ_ONLY")
            self.assertTrue(self.call("motion_preview_graph_bake", {"options": options})["ok"])
        finally:
            self.call("motion_review_snapshot", {"commit_id": ""})
        after = self.call("motion_read_state")
        self.assertEqual(before["document"], after["document"])
        self.assertEqual(before["revision"], after["revision"])
        self.assertEqual(before["cursor_id"], after["cursor_id"])

    def test_12_real_stdio_bake_retry_undo_redo(self):
        before = self.call("motion_read_state", {"include_document": False})
        count = self.call("motion_history")["total_entries"]
        options = {"clip_id": "clip:mcp_v03_stdio", "name": "MCP Bake", "duration_frames": 4,
                   "parameters": {"speed": 3.4}}
        request = {"options": options, "expected_revision": before["revision"], "request_id": "mcp-v03-stdio-bake"}
        calls = [
            ("motion_preview_graph_bake", {"options": options}),
            ("motion_bake_graph", {**request, "expected_revision": before["revision"] + 99}),
            ("motion_bake_graph", request),
            ("motion_bake_graph", request),
            ("motion_history", {"limit": 1}),
            ("motion_undo_transaction", {}),
            ("motion_bake_graph", request),
            ("animation_read_clip", {"clip_id": options["clip_id"]}),
            ("motion_redo_transaction", {}),
            ("animation_read_clip", {"clip_id": options["clip_id"]}),
        ]
        messages = [
            {"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "bake-integration", "version": "1"}}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
        ]
        messages += [{"jsonrpc": "2.0", "id": i, "method": "tools/call", "params": {"name": name, "arguments": arguments}}
                     for i, (name, arguments) in enumerate(calls, 1)]
        completed = subprocess.run([sys.executable, str(ROOT / "tools/mcp_server.py"), "--connection-file", str(self.connection)],
                                   input="".join(json.dumps(x) + "\n" for x in messages), text=True,
                                   capture_output=True, timeout=45, check=True)
        replies = {item["id"]: item["result"] for item in map(json.loads, completed.stdout.splitlines())}
        self.assertEqual(len(replies), 11)
        self.assertEqual(completed.stderr, "")
        results = {key: reply["structuredContent"] for key, reply in replies.items() if key}
        self.assertTrue(results[1]["preview_only"])
        self.assertTrue(replies[2]["isError"])
        self.assertEqual(results[2]["error"]["code"], "STALE_REVISION")
        self.assertTrue(results[3]["ok"], results[3])
        self.assertFalse(replies[3]["isError"])
        self.assertEqual(results[3]["revision"], before["revision"] + 1)
        self.assertEqual(results[3]["source_commit_id"], before["cursor_id"])
        self.assertEqual(results[3]["report"]["source_document_hash_scheme"], results[1]["report"]["source_document_hash_scheme"])
        self.assertEqual(results[3]["report"]["source_document_sha256"], results[1]["report"]["source_document_sha256"])
        self.assertTrue(results[4]["duplicate"])
        self.assertEqual(results[4]["commit_id"], results[3]["commit_id"])
        self.assertEqual(results[4]["report"], results[3]["report"])
        self.assertEqual(results[5]["total_entries"], count + 1)
        entry = results[5]["entries"][0]
        self.assertEqual(entry["source"], "mcp")
        self.assertEqual(entry["requestId"], request["request_id"])
        self.assertEqual(len(entry["arguments"]["commands"]), 1)
        self.assertEqual(entry["arguments"]["commands"][0]["op"], "asset_import_clip")
        self.assertTrue(results[6]["ok"])
        self.assertTrue(results[7]["duplicate"])
        self.assertFalse(results[7]["clip_in_live"])
        self.assertEqual(results[8]["error"]["code"], "CLIP_NOT_FOUND")
        self.assertTrue(results[9]["ok"])
        self.assertTrue(results[10]["ok"])
        self.assertEqual(results[10]["clip"]["source"]["commitId"], before["cursor_id"])
        self.assertEqual(results[10]["clip"]["source"]["graphBake"]["parameters"]["speed"], 3.4)
        self.assertEqual(results[10]["clip"]["source"]["graphBake"]["sourceDocumentHashScheme"], "playforge.motion-document/canonical-json-number-v1")
        for key in [1, 3, 4, 7]:
            self.assertLess(len(json.dumps(results[key])), 32768)
            self.assertNotIn("document", results[key])
            self.assertNotIn("skeleton", results[key])
        changed = {**request, "options": {**options, "duration_frames": 5}}
        self.assertEqual(self.call("motion_bake_graph", changed)["error"]["code"], "REQUEST_ID_REUSED")
        self.assertFalse(self.call("motion_preview_graph_bake", {"options": options})["ok"])
        self.assertEqual(self.call("motion_history")["total_entries"], count + 1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
