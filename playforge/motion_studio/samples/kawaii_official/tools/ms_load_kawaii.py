#!/usr/bin/env python3
"""Load a KawaiiPhysics v6 document into a running MotionStudio (dev build) through its local MCP bridge.

    1. MotionStudio: Network > Toggle Local MCP Server (Shift+N)  -> button shows "MCP 연결"
    2. python tools/ms_load_kawaii.py <kawaii_modifiers.json | rig_with_extras.glb> [--project <godot project dir>]

The bridge listens on 127.0.0.1:17643 and requires the per-session token MotionStudio writes to
<project>/.local-assets/map-mcp.key. Other commands: --command set_view_mode --args '{"mode": "xray"}'.
"""
from __future__ import annotations

import argparse
import json
import socket
import sys
from pathlib import Path

PORT = 17643


def call(project: Path, name: str, arguments: dict, timeout: float = 10.0) -> dict:
    key = project / ".local-assets" / "map-mcp.key"
    if not key.exists():
        raise SystemExit(f"no MCP key at {key} - enable the MCP server in MotionStudio first (Shift+N)")
    req = {"token": key.read_text(encoding="utf-8").strip(), "jsonrpc": "2.0", "id": 1, "method": "tools/call",
           "params": {"name": name, "arguments": arguments}}
    with socket.create_connection(("127.0.0.1", PORT), timeout=timeout) as s:
        s.sendall((json.dumps(req) + "\n").encode("utf-8"))
        buf = b""
        while not buf.endswith(b"\n"):
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
    if not buf:
        raise SystemExit("no reply (wrong token, or MotionStudio is busy/replaying)")
    reply = json.loads(buf.decode("utf-8"))
    result = reply.get("result", {})
    payload = json.loads(result.get("content", [{}])[0].get("text", "{}"))
    return {"isError": result.get("isError", True), **payload}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("path", nargs="?", help="kawaii_modifiers.json (v6) or a .glb with extras.kawaiiPhysicsChains")
    ap.add_argument("--project", default=str(Path(__file__).resolve().parents[1]), help="Godot project running MotionStudio")
    ap.add_argument("--command", default="load_kawaii_modifiers")
    ap.add_argument("--args", default=None, help="JSON arguments for --command (default: {\"path\": <path>})")
    a = ap.parse_args()
    if a.args is not None:
        arguments = json.loads(a.args)
    else:
        if not a.path:
            ap.error("path is required for load_kawaii_modifiers")
        arguments = {"path": str(Path(a.path).resolve()).replace("\\", "/")}
    out = call(Path(a.project), a.command, arguments)
    print(json.dumps(out, ensure_ascii=False))
    return 1 if out.get("isError") else 0


if __name__ == "__main__":
    sys.exit(main())
