"""MotionStudio MCP stdio server.
Default (Code Mode, M1=A): 2 slim tools (`motion_search_api`, `motion_eval`) with dry-run=True + AST guard (M2=A).
Legacy Mode (`--legacy-mcp`): exposes all GUI TCP tools (127.0.0.1:17643).
"""
import json
import socket
import sys
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import motionflow_sdk as sdk  # noqa: E402

KEY = sdk.default_motion_root() / ".local-assets" / "map-mcp.key"
LEGACY_MODE = "--legacy-mcp" in sys.argv
CLI_ROOT: Path | None = None
for _idx, _arg in enumerate(sys.argv):
    if _arg == "--root" and _idx + 1 < len(sys.argv):
        CLI_ROOT = Path(sys.argv[_idx + 1]).resolve()
        KEY = CLI_ROOT / ".local-assets" / "map-mcp.key"
        break
ACTIONS = {
    "rig": "Attach a previously imported MotionStudio rig by SHA-256. Local paths are selected in the add-on.",
    "section": "Place a project scene from history_get.sections.",
    "graph": "Edit by ID. state uses name,x,y. duplicate uses from. link uses from,to,when,priority,blend,value and optional key for event transitions. Use pressed:action, held:action, released:action, sensor:id or flag:ID in when. playback sets loop, speed (-1 for input) and launch in m/s on a basic controller. controls replaces keys and settings from history_get.controls. bones maps rig_slots to unique skeleton bones. variable defines a Boolean with name and value. set_flag updates a live value.",
    "event": "Raise an event by transition ID during simulation.",
    "floor": "Add a collision floor.", "lighting": "Add scene lights.",
    "character": "Place an imported character from history_get.assets.",
    "bind": "Map a clip from history_get.clips to a movement slot.",
    "camera": "Add a follow camera.", "speed": "Set running speed in m/s.",
    "save": "Export a new scene.", "play": "Start simulation.",
    "input": "Press or release a key.", "orbit": "Orbit by a mouse drag delta.",
    "zoom": "Change camera distance by one wheel notch.", "stop": "Stop simulation.",
}
TOOLS = {"map_" + key: value for key, value in ACTIONS.items()}
TOOLS.update({
    "history_get": "Inspect history, controls, physics_profile, rig_slots, bindings, available actions and replay state. Omit friction, damping, ccd and drive from a ragdoll physics edit to restore the rig.",
    "history_undo": "Undo one operation.", "history_redo": "Redo one operation.",
    "history_save": "Save steps, redo tail, cursor and theme as a new history JSON.",
    "history_load": "Open a history by filename after saving any unsaved changes.",
    "history_replay": "Replay applied steps with a virtual pointer, then restore the original.",
    "history_stop": "Stop replay and restore the editor.",
    "history_theme": "Update pointer label, RGB color, step seconds or tips by action ID.",
    "v6_list": "List MotionFlow v6 Character and StateMachine documents under res://Content/.",
    "v6_open": "Open a MotionFlow v6 character (*.character.json) in MotionStudio and return canonical docs + semantic_hash.",
    "v6_validate": "Validate the active (or specified) MotionFlow v6 documents against JSON schema and D6=B script callback contract.",
    "v6_patch_st": "Apply RFC 6902 JSON Patch ops to the active *.st.json with mandatory test precondition and semantic hash guard.",
    "v6_cook": "Validate and cook MotionFlow v6 Content into Godot binary resources (.st.res/.character.res/model.scn/*.anim.res).",
    "v6_reload": "Hot-reload the active v6 character from disk inside a running MotionStudio GUI window.",
})
PROPS = {
    "map_rig": {"sha256":{"type":"string","pattern":"^[0-9a-f]{64}$"}},
    "map_character": {"asset": {"type":"string","maxLength":100}},
    "map_section": {"id": {"type":"string","maxLength":200}},
    "map_bind": {"slot":{"type":"string"},"clip":{"type":"string","maxLength":100}},
    "map_event": {"id":{"type":"string"}},
    "map_graph": {"op":{"enum":["state","duplicate","remove","start","link","unlink","move","clear","blend","layer","rig","impulse","variable","erase_flag","set_flag","physics","controls","bones","playback"]},
        "key":{"type":"string"},"loop":{"type":"boolean"},
        "keys":{"type":"object","additionalProperties":{"type":"array","maxItems":2,"items":{"type":"string"}}},
        "settings":{"type":"object","additionalProperties":{"type":"number"}},
        "mapping":{"type":"object","additionalProperties":{"type":"string"}},
        "speed":{"type":"number","minimum":-1,"maximum":100},"launch":{"type":"number","minimum":0,"maximum":50},"gravity":{"type":"number","minimum":0.1,"maximum":100},
        "height":{"type":"number","minimum":0,"maximum":0.5},"friction":{"type":"number","minimum":0,"maximum":1},
        "drive":{"type":"number","minimum":0,"maximum":3},"damping":{"type":"number","minimum":0,"maximum":60},"ccd":{"type":"boolean"},
        **{k:{"type":"string"} for k in ("left","right","torso")},
        "mode":{"enum":["off","speed","direction","motion","launch","fall","ragdoll","recover","climb","roll","once"]},"clips":{"type":"array","items":{"type":"string"},"maxItems":4},
        "clip":{"type":"string"},"bone":{"type":"string"},"weight":{"type":"number","minimum":0,"maximum":1},"additive":{"type":"boolean"},
        **{k:{"type":"string"} for k in ("id","name","from","to","when")},
        "value":{"type":["number","boolean"]},
        **{k:{"type":"number"} for k in ("x","y","priority","blend")}},
    "map_speed": {"value":{"type":"number","minimum":0.1,"maximum":30}},
    "map_input": {"key":{"enum":[*list("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"),"Shift","Space","Left","Right","Up","Down","Ctrl","Alt","RMB"]},"down":{"type":"boolean"}},
    "map_orbit": {key:{"type":"number","minimum":-10000,"maximum":10000} for key in ("x","y")},
    "map_zoom": {"direction":{"enum":[-1,1]}},
    "history_load": {"name": {"type": "string", "maxLength": 128},"read_only":{"type":"boolean"}},
    "history_theme": {
        "comments":{"type":"object","additionalProperties":{"type":"string","maxLength":200}},
        "label": {"type": "string", "minLength": 1, "maxLength": 32},
        "color": {"type": "string", "pattern": "^#?[0-9a-fA-F]{6}$"},
        "seconds": {"type": "number", "minimum": 0.5, "maximum": 15},
        "tips": {"type": "object", "properties": {
            key: {"type": "string", "maxLength": 200} for key in ACTIONS
        }, "additionalProperties": False},
    },
    "v6_open": {"character": {"type": "string", "maxLength": 160}},
    "v6_validate": {"character": {"type": "string", "maxLength": 160}},
    "v6_patch_st": {
        "ops": {"type": "array", "items": {"type": "object"}},
        "expected_semantic_hash": {"type": "string", "maxLength": 128},
        "dry_run": {"type": "boolean"},
    },
}

REQUIRED_FIELDS = {
    "map_graph": ["op"],
    "history_load": ["name"],
    "v6_open": ["character"],
    "v6_validate": [],
    "v6_patch_st": ["ops", "expected_semantic_hash"],
}

def schema(name):
    result = {"type": "object", "properties": PROPS.get(name, {}), "additionalProperties": False}
    if name in REQUIRED_FIELDS:
        result["required"] = REQUIRED_FIELDS[name]
    elif name in PROPS and name != "history_theme":
        result["required"] = list(PROPS[name])
    return {"name": name, "description": TOOLS[name], "inputSchema": result}

def execute(name, args):
    payload = {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":name,"arguments":args}}
    try:
        payload["token"] = KEY.read_text(encoding="utf-8")
        wire = json.dumps(payload, ensure_ascii=False, allow_nan=False).encode() + b"\n"
        if len(wire) > 262144:
            raise ValueError("Tool request exceeds 256 KiB")
        with socket.create_connection(("127.0.0.1", 17643), timeout=12) as client:
            client.sendall(wire)
            with client.makefile("rb") as reply:
                message = json.loads(reply.readline(4 * 1024 * 1024))
                return json.loads(message["result"]["content"][0]["text"])
    except OSError:
        return {"error": "MotionStudio 맵 제작 창의 MCP 연결을 확인하세요."}

CODE_MODE_API_DOCS = {
    "sdk": {
        "MotionProject.open(dry_run=True, force_steal=False, sync_v3=True)": "Open headless v6 project (respects Maps/History/.locks/ and M6=B dual v3+v6 sync).",
        "proj.list_stems(project=None)": "List sorted character stems in the active project (optionally filter by prefix/project).",
        "proj.list_characters(project=None)": "List compact character summaries (states/transitions/lock state).",
        "proj.find(project=None, has_state=None, has_script=None)": "Filter CharacterHandle instances across characters in the active project.",
        "proj.get(stem_or_id)": "Load CharacterHandle (.character.json + .st.json + .layout.json).",
        "handle.add_state(state_id, clip='', name='', mode='', x=None, y=None)": "Add state + optional clip binding & layout coord.",
        "handle.remove_state(state_id)": "Remove non-initial state and connected transitions.",
        "handle.add_transition(from_s, to_s, edge_id='', when='always', event_name='', priority=10, blend_ms=150, value=0.0)": "Append deterministic transition.",
        "handle.patch_st(ops, expected_semantic_hash='')": "Apply RFC 6902 patch with mandatory test + transitionOrder protection.",
        "handle.to_mermaid()": "Render stateDiagram-v2 string.",
        "proj.validate_all(stems=None, contract=True)": "Pre-parse BOM/duplicate-key/depth + schema + D6=B GDScript contract check.",
        "proj.commit(dry_run=None)": "Acquire short .locks/ lease, validate, write v6 + v3 atomically, and notify Studio v6_reload.",
        "proj.behavior_root(stem='')": "Load unified v6 graph.behavior.json (root Content/graph.behavior.json or Content/Behaviors/<stem>.behavior.json).",
        "proj.project_settings()": "Load project space view from unified Content/graph.behavior.json.",
        "proj.conversion_plan(direction='export', profile='', target_space=None)": "Resolve unit/axis/fps conversion plan from graph.behavior.json + runtime target options.",
        "doc.space()": "Return resolved {project, import:{source,target}, export:{source,target}} from graph.behavior.json.",
        "doc.set_space(config)": "Stage unified graph.behavior.json interchange settings (leaves ST semantic_hash unchanged; committed on apply=True).",
        "doc.convert(direction, values)": "Convert values using import/export space (or direct kind/from_space/to_space); appended to response `conversions`.",
    },
    "cli": "PlayForge/motion_studio/ms.cmd {ls|inspect|graph|validate|patch|state|link|lock|recover|check-exchange|profile|schema|space|settings|cook|pack|sim|live} [--json]",
    "sandbox": "Persistent isolated worker (timeout=2s, mem=96MiB, output<=64KiB, stdio request<=256KiB); code<=32KiB, AST<=2048 nodes, list<=64 items; apply=False preview required before apply=True.",
}

MAX_STDIO_REQUEST_BYTES = 262144

_LAST_PREVIEW: dict | None = None


def reset_preview_state() -> None:
    global _LAST_PREVIEW
    _LAST_PREVIEW = None

CODE_MODE_TOOLS = [
    {
        "name": "motion_search_api",
        "description": "Search MotionStudio Code Mode Python SDK, Headless CLI (ms.cmd), and v6 file schema reference without loading 29 schemas.",
        "inputSchema": {
            "type": "object",
            "properties": {"query": {"type": "string", "maxLength": 120}},
            "additionalProperties": False,
        },
    },
    {
        "name": "motion_eval",
        "description": "Run AST-sandboxed Python against injected `proj` (MotionProject) headless in persistent worker. `apply` defaults to False (preview required before apply=True).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "code": {"type": "string", "minLength": 1, "maxLength": 32768},
                "apply": {"type": "boolean"},
                "force_steal": {"type": "boolean"},
                "profile": {"type": "string", "maxLength": 64},
            },
            "required": ["code"],
            "additionalProperties": False,
        },
    },
]


def _search_code_api(query: str) -> dict:
    q = (query or "").strip().lower()
    profiles = sorted(sdk.PROFILES.keys())
    if not q:
        return {**CODE_MODE_API_DOCS, "profiles": profiles, "active_profile": "godot.motionflow/1"}
    matched_sdk = {k: v for k, v in CODE_MODE_API_DOCS["sdk"].items() if q in k.lower() or q in v.lower()}
    return {
        "sdk": matched_sdk or CODE_MODE_API_DOCS["sdk"],
        "cli": CODE_MODE_API_DOCS["cli"],
        "sandbox": CODE_MODE_API_DOCS["sandbox"],
        "profiles": profiles,
        "active_profile": "godot.motionflow/1",
    }


def respond(req, legacy=None, root=None):
    if not isinstance(req, dict) or req.get("jsonrpc") != "2.0" or not isinstance(req.get("method"), str):
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid request"}}
    if "id" not in req:
        return None
    use_legacy = LEGACY_MODE if legacy is None else bool(legacy)
    eff_root = Path(root).resolve() if root is not None else CLI_ROOT
    method = req["method"]
    params = req.get("params", {})
    out = {"jsonrpc": "2.0", "id": req["id"]}
    if not isinstance(params, dict):
        out["error"] = {"code": -32602, "message": "Invalid params"}
    elif method == "initialize":
        version = params.get("protocolVersion")
        if version not in ("2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"):
            version = "2025-06-18"
        out["result"] = {"protocolVersion": version, "capabilities": {"tools": {}},
                         "serverInfo": {"name": "motion-studio", "version": "2.0.0-codemode"}}
    elif method == "ping":
        out["result"] = {}
    elif method == "tools/list":
        out["result"] = {"tools": [schema(name) for name in TOOLS] if use_legacy else CODE_MODE_TOOLS}
    elif method == "tools/call":
        name, args = params.get("name"), params.get("arguments", {})
        if not use_legacy and name in ("motion_search_api", "motion_eval") and isinstance(args, dict):
            if name == "motion_search_api":
                result = _search_code_api(str(args.get("query", "")))
                out["result"] = {"content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False)}], "isError": False}
            else:
                global _LAST_PREVIEW
                code = args.get("code")
                if not isinstance(code, str):
                    if args.get("apply"):
                        _LAST_PREVIEW = None
                    out["error"] = {"code": -32602, "message": "`code` string required"}
                else:
                    apply_flag = bool(args.get("apply", False))
                    prof = str(args.get("profile", "godot.motionflow/1"))
                    force_steal_flag = bool(args.get("force_steal", False))
                    if apply_flag:
                        if force_steal_flag:
                            _LAST_PREVIEW = None
                            result = sdk.make_envelope(
                                ok=False, code="UNSUPPORTED_FEATURE",
                                message="force_steal=true is disabled in MCP v1",
                                profile=prof, extra={"error_code": "UNSUPPORTED_FEATURE", "applied": False},
                            )
                        elif (
                            _LAST_PREVIEW is None
                            or _LAST_PREVIEW.get("code") != code
                            or _LAST_PREVIEW.get("profile") != prof
                            or not _LAST_PREVIEW.get("preview")
                        ):
                            _LAST_PREVIEW = None
                            result = sdk.make_envelope(
                                ok=False, code="REVISION_CONFLICT",
                                message="matching apply=false preview required before apply=true on same connection",
                                profile=prof, extra={"error_code": "REVISION_CONFLICT", "applied": False},
                            )
                        else:
                            result = sdk.eval_code_mode_isolated(
                                code,
                                root=eff_root,
                                apply=True,
                                force_steal=False,
                                profile=prof,
                                expected_revision=str(_LAST_PREVIEW.get("base_revision", "")),
                                expected_preview=str(_LAST_PREVIEW.get("preview", "")),
                            )
                            _LAST_PREVIEW = None
                    else:
                        result = sdk.eval_code_mode_isolated(
                            code,
                            root=eff_root,
                            apply=False,
                            force_steal=force_steal_flag,
                            profile=prof,
                        )
                        if result.get("ok") and result.get("preview"):
                            _LAST_PREVIEW = {
                                "code": code,
                                "profile": prof,
                                "preview": str(result.get("preview", "")),
                                "base_revision": str(result.get("base_revision", "")),
                            }
                        else:
                            _LAST_PREVIEW = None
                    out["result"] = {"content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False)}], "isError": not bool(result.get("ok", False))}
        elif not isinstance(name, str) or name not in TOOLS or not isinstance(args, dict) or args.keys() - PROPS.get(name, {}).keys():
            out["error"] = {"code": -32602, "message": "Unknown tool or invalid arguments"}
        else:
            result = execute(name, args)
            out["result"] = {"content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False)}],
                             "isError": bool(result.get("error"))}
    else:
        out["error"] = {"code": -32601, "message": "Method not found"}
    return out

def process_stdio_line(line: bytes, legacy=None):
    if len(line) > MAX_STDIO_REQUEST_BYTES:
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Request exceeds 256 KiB limit"}}
    try:
        return respond(json.loads(line), legacy=legacy)
    except (ValueError, RecursionError):
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}}


if __name__ == "__main__":
    while True:
        line = sys.stdin.buffer.readline(MAX_STDIO_REQUEST_BYTES + 1)
        if not line:
            break
        if len(line) > MAX_STDIO_REQUEST_BYTES and not line.endswith(b"\n"):
            while True:
                chunk = sys.stdin.buffer.readline(65536)
                if not chunk or chunk.endswith(b"\n"):
                    break
        response = process_stdio_line(line)
        if response is not None:
            sys.stdout.buffer.write(json.dumps(response).encode() + b"\n")
            sys.stdout.buffer.flush()
