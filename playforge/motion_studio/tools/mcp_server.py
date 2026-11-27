#!/usr/bin/env python3
"""PlayForge Godot MCP stdio server. Python standard library; no shell execution."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import socket
import sys
from typing import Any

PROTOCOL = "2025-11-25"
SUPPORTED_PROTOCOLS = {PROTOCOL}
MAX_REQUEST = 2 * 1024 * 1024
MAX_RESPONSE = 16 * 1024 * 1024
ID = {"type": "string", "minLength": 1, "maxLength": 96, "pattern": "^[A-Za-z0-9_.:-]+$"}
COMMIT = {"type": "string", "maxLength": 96, "description": "Commit ID; empty string means the live workspace for review."}
COMMANDS = {"type": "array", "minItems": 1, "maxItems": 32, "items": {"type": "object"}, "description": "Typed native authoring commands, validated atomically by MotionModel. Animation: asset_set_key, asset_move_key, asset_transform_keys (atomic move/duplicate/delete/interpolation), asset_paste_keys, asset_create_clip, asset_set_settings. Graph: set_node with values (clip_asset_id, playback_speed, phase_offset, parameter_name, blend_positions, weight, mask_bones, enabled, ik_root_bone, ik_mid_bone, ik_tip_bone, ik_target, ik_pole), connect_nodes, disconnect_nodes, asset_bind_network, set_parameters. No shell, script or file-path commands.", "examples": [[{"op": "asset_set_key", "clip_id": "clip:walk", "bone_id": "UpperLeg_L", "property": "rotation", "axis": "x", "frame": 15, "value": 18, "interpolation": "cubic"}], [{"op": "set_node", "node_id": "walk", "values": {"playback_speed": 0.75, "phase_offset": 0.25}}, {"op": "set_parameters", "values": {"speed": 1.1}}]]}
GRAPH_PARAMETERS = {"type": "object", "properties": {"speed": {"type": "number", "minimum": 0, "maximum": 6}, "turn": {"type": "number", "minimum": -1, "maximum": 1}, "blend": {"type": "number", "minimum": 0, "maximum": 1}}, "additionalProperties": False, "description": "Optional parameter overrides for evaluation or sampling; original graph defaults are unchanged."}
GRAPH_OUTPUT = {"type": "string", "maxLength": 96, "description": "Pose node ID to inspect; empty or omitted selects the graph's default output."}


GRAPH_BAKE_OPTIONS = {"type": "object", "additionalProperties": False, "properties": {
    "clip_id": ID, "name": {"type": "string", "minLength": 1, "maxLength": 96},
    "fps": {"type": "integer", "minimum": 1, "maximum": 120, "default": 30},
    "duration_frames": {"type": "integer", "minimum": 1, "maximum": 4095, "default": 60},
    "start_seconds": {"type": "number", "minimum": 0, "maximum": 36000, "default": 0},
    "loop": {"type": "boolean", "default": False}, "output_id": GRAPH_OUTPUT,
    "parameters": GRAPH_PARAMETERS},
    "description": "Fixed-parameter graph sampling recipe; no paths or file writes. Use a new clip_id. Output and total document key budgets are validated before committing."}


def tool(name: str, description: str, properties: dict | None = None,
         required: list[str] | None = None, *, read_only: bool = True, idempotent: bool | None = None) -> dict:
    return {"name": name, "description": description,
            "inputSchema": {"type": "object", "properties": properties or {},
                            "required": required or [], "additionalProperties": False},
            "annotations": {"readOnlyHint": read_only, "destructiveHint": False,
                            "openWorldHint": False, "idempotentHint": read_only if idempotent is None else idempotent},
            "outputSchema": {"type": "object", "properties": {"ok": {"type": "boolean"}},
                             "required": ["ok"], "additionalProperties": True}}


TOOLS = [
    tool("motion_read_state", "Read live authoring state, revision, cursor and review context. Read again before constructing a write.", {"include_document": {"type": "boolean", "default": True}}),
    tool("motion_history", "Read bounded commit metadata, diffs and branch paths. Snapshots are omitted.", {"limit": {"type": "integer", "minimum": 1, "maximum": 256, "default": 64}}),
    tool("motion_preview_commands", "Validate a command batch and return changes without committing.", {"commands": COMMANDS, "commit_id": COMMIT}, ["commands"]),
    tool("motion_apply_commands", "Apply one atomic authoring transaction through native EditorUndoRedoManager. Requires current revision and stable unique request_id; honors read-only and active gestures.", {"commands": COMMANDS, "base_revision": {"type": "integer", "minimum": 0}, "request_id": {"type": "string", "minLength": 1, "maxLength": 120}, "label": {"type": "string", "minLength": 1, "maxLength": 120}}, ["commands", "base_revision", "request_id"], read_only=False),
    tool("motion_review_snapshot", "Select a read-only historical snapshot. Empty commit_id returns to the live workspace. This changes the review UI only.", {"commit_id": COMMIT}, ["commit_id"], read_only=False),
    tool("motion_fork_snapshot", "Create an editable branch from a commit, preserving the original future. Requires Agent write access.", {"commit_id": ID, "label": {"type": "string", "maxLength": 120}}, ["commit_id"], read_only=False),
    tool("motion_undo_transaction", "Undo the latest native Motion transaction. Does not delete or re-export files.", read_only=False),
    tool("motion_redo_transaction", "Redo the next native Motion transaction. Does not repeat external side effects.", read_only=False),
    tool("animation_list_assets", "List clips and skeleton IDs from the selected snapshot, or a specified commit.", {"commit_id": COMMIT}),
    tool("animation_read_clip", "Read one clip and its skeleton by stable ID.", {"clip_id": ID, "commit_id": COMMIT}, ["clip_id"]),
    tool("animation_sample_pose", "Sample canonical local TRS and native FK world transforms. world values contain origin and basis_columns. raw=true preserves original root motion.", {"clip_id": ID, "commit_id": COMMIT, "frame": {"type": "number", "minimum": 0, "maximum": 36000}, "raw": {"type": "boolean", "default": False}}, ["clip_id", "frame"]),
    tool("motion_validate_graph", "Read graph diagnostics at time zero using document parameters. Reports missing bindings, incompatible skeletons and configured two-bone IK diagnostics. Does not change the document; validate again after changing parameters.", {"commit_id": COMMIT, "output_id": GRAPH_OUTPUT}),
    tool("motion_evaluate_graph", "Evaluate the actual pose graph at elapsed seconds with optional parameter overrides. Returns canonical locals, FK world transforms, root_delta, weights and diagnostics. Clip timing, blend and bone-mask layer semantics match the native preview. Configured two-bone IK is evaluated in skeleton space; inspect diagnostics for unsupported or unconfigured chains.", {"commit_id": COMMIT, "output_id": GRAPH_OUTPUT, "seconds": {"type": "number", "minimum": 0, "maximum": 36000}, "parameters": GRAPH_PARAMETERS}, ["seconds"]),
    tool("motion_preview_graph_bake", "Sample a fixed-parameter graph into a proposed clip and validate its import without changing the document, history or files. Returns a bounded clip descriptor and bake report, not the dense keys.", {"options": GRAPH_BAKE_OPTIONS, "commit_id": COMMIT}),
    tool("motion_bake_graph", "Bake the live graph into one editable animation asset through the common controller and native Undo. Requires expected_revision and stable request_id. Exact retry acknowledges the original commit, even after Undo, without creating another clip. No file export is performed.", {"options": GRAPH_BAKE_OPTIONS, "expected_revision": {"type": "integer", "minimum": 0}, "request_id": {"type": "string", "minLength": 1, "maxLength": 120}}, ["expected_revision", "request_id"], read_only=False, idempotent=True),
]
TOOL_NAMES = {entry["name"] for entry in TOOLS}


def strict_json(text: str) -> Any:
    def invalid_constant(value: str) -> None:
        raise ValueError("Non-finite JSON value")
    return json.loads(text, parse_constant=invalid_constant)


class BridgeError(Exception):
    pass


def call_bridge(connection_file: Path, name: str, arguments: dict) -> dict:
    """The connection file is re-read for each call so editor restarts rotate tokens."""
    try:
        if connection_file.stat().st_size > 16 * 1024:
            raise BridgeError("Connection file exceeds 16 KiB")
        config = strict_json(connection_file.read_text(encoding="utf-8"))
        if not isinstance(config, dict) or config.get("schema") != "playforge.godot-mcp-bridge/v1":
            raise BridgeError("Invalid connection file schema")
        port = config.get("port")
        token = config.get("token")
        if config.get("host") != "127.0.0.1" or isinstance(port, bool) or not isinstance(port, int) or not 1 <= port <= 65535:
            raise BridgeError("Only the editor's 127.0.0.1 endpoint is permitted")
        if not isinstance(token, str) or not re.fullmatch(r"[0-9a-f]{64}", token):
            raise BridgeError("Invalid connection token format")
        request = (json.dumps({"token": token, "tool": name, "arguments": arguments}, ensure_ascii=False,
                              separators=(",", ":"), allow_nan=False) + "\n").encode("utf-8")
        if len(request) > MAX_REQUEST:
            raise BridgeError("Tool request exceeds 2 MiB")
        with socket.create_connection(("127.0.0.1", port), timeout=10.0) as connection:
            connection.settimeout(60.0 if name in {"motion_preview_graph_bake", "motion_bake_graph"} else 10.0)
            connection.sendall(request)
            reply = bytearray()
            while b"\n" not in reply:
                chunk = connection.recv(65536)
                if not chunk:
                    raise BridgeError("Godot bridge closed before returning a complete result")
                reply.extend(chunk)
                if len(reply) > MAX_RESPONSE:
                    raise BridgeError("Godot result exceeds 16 MiB")
        result = strict_json(bytes(reply).split(b"\n", 1)[0].decode("utf-8"))
        if not isinstance(result, dict) or not isinstance(result.get("ok"), bool):
            raise BridgeError("Invalid Godot bridge response")
        return result
    except BridgeError:
        raise
    except (OSError, ValueError, UnicodeError, TypeError) as exc:
        # Never echo the configuration or request, which carries the local token.
        raise BridgeError("Godot bridge unavailable or invalid response; open Motion Studio and enable MCP. "
                          + type(exc).__name__) from exc


def rpc_error(request_id: Any, code: int, message: str) -> dict:
    return {"jsonrpc": "2.0", "id": request_id, "error": {"code": code, "message": message}}


class Server:
    def __init__(self, connection_file: Path):
        self.connection_file = connection_file
        self.initialized = False
        self.ready = False

    def handle(self, request: Any) -> dict | None:
        if not isinstance(request, dict) or request.get("jsonrpc") != "2.0" or not isinstance(request.get("method"), str):
            return rpc_error(None, -32600, "Invalid JSON-RPC request")
        has_id = "id" in request
        request_id = request.get("id")
        method = request["method"]
        if not has_id:
            if method == "notifications/initialized" and self.initialized:
                self.ready = True
            # Operations are synchronous and atomic; no background task is advertised.
            return None
        if isinstance(request_id, bool) or not isinstance(request_id, (str, int)):
            return rpc_error(None, -32600, "Request id must be a string or integer")
        params = request.get("params", {})
        if not isinstance(params, dict):
            return rpc_error(request_id, -32602, "params must be an object")
        if method == "ping":
            return {"jsonrpc": "2.0", "id": request_id, "result": {}}
        if method == "initialize":
            if self.initialized:
                return rpc_error(request_id, -32600, "Session is already initialized")
            version = params.get("protocolVersion")
            if not isinstance(version, str) or not isinstance(params.get("capabilities"), dict) or not isinstance(params.get("clientInfo"), dict):
                return rpc_error(request_id, -32602, "protocolVersion, capabilities and clientInfo are required")
            self.initialized = True
            return {"jsonrpc": "2.0", "id": request_id, "result": {
                "protocolVersion": version if version in SUPPORTED_PROTOCOLS else PROTOCOL,
                "capabilities": {"tools": {"listChanged": False}},
                "serverInfo": {"name": "playforge-godot-motion", "version": "0.3.0"},
                "instructions": "Read motion_read_state before writes. Preview commands or graph Bake, then apply through motion_apply_commands (base_revision) or motion_bake_graph (expected_revision) with the current revision and unique request_id. Writes share native Undo/Redo. Review is read-only; fork to edit history. File I/O and arbitrary code execution are not exposed."}}
        if not self.initialized or not self.ready:
            return rpc_error(request_id, -32002, "Initialize and send notifications/initialized first")
        if method == "tools/list":
            if params:
                return rpc_error(request_id, -32602, "tools/list has no pagination")
            return {"jsonrpc": "2.0", "id": request_id, "result": {"tools": TOOLS}}
        if method == "tools/call":
            name = params.get("name")
            arguments = params.get("arguments", {})
            if not isinstance(name, str) or name not in TOOL_NAMES:
                return rpc_error(request_id, -32602, "Unknown tool")
            if not isinstance(arguments, dict) or any(key not in {"name", "arguments", "_meta"} for key in params):
                return rpc_error(request_id, -32602, "Tool arguments must be an object")
            try:
                result = call_bridge(self.connection_file, name, arguments)
            except BridgeError as exc:
                result = {"ok": False, "error": {"code": "BRIDGE_UNAVAILABLE", "message": str(exc)}}
            return {"jsonrpc": "2.0", "id": request_id, "result": {
                "content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False, separators=(",", ":"), allow_nan=False)}],
                "structuredContent": result, "isError": not result["ok"]}}
        return rpc_error(request_id, -32601, "Method not found")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--connection-file", required=True, type=Path,
                        help="Exact connection path returned by Motion Studio's MCP enable action")
    args = parser.parse_args()
    server = Server(args.connection_file.expanduser().resolve())
    while True:
        line = sys.stdin.buffer.readline(MAX_REQUEST + 1)
        if not line:
            return 0
        if len(line) > MAX_REQUEST:
            response = rpc_error(None, -32600, "Request exceeds 2 MiB; session closed")
            sys.stdout.buffer.write((json.dumps(response, separators=(",", ":")) + "\n").encode("utf-8"))
            sys.stdout.flush()
            return 2
        if not line.strip():
            continue
        try:
            request = strict_json(line.decode("utf-8"))
            response = server.handle(request)
        except (ValueError, UnicodeError):
            response = rpc_error(None, -32700, "Parse error")
        if response is not None:
            sys.stdout.buffer.write((json.dumps(response, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n").encode("utf-8"))
            sys.stdout.flush()


if __name__ == "__main__":
    raise SystemExit(main())
