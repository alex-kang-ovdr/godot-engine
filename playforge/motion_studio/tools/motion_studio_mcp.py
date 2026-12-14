"""MotionStudio tools over MCP stdio. The editor owns the live scene and history."""
import json
import socket
import sys
from pathlib import Path

KEY = Path(__file__).resolve().parents[1] / ".local-assets" / "map-mcp.key"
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

def respond(req):
    if not isinstance(req, dict) or req.get("jsonrpc") != "2.0" or not isinstance(req.get("method"), str):
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid request"}}
    if "id" not in req:
        return None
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
                         "serverInfo": {"name": "motion-studio", "version": "1.0.0"}}
    elif method == "ping":
        out["result"] = {}
    elif method == "tools/list":
        out["result"] = {"tools": [schema(name) for name in TOOLS]}
    elif method == "tools/call":
        name, args = params.get("name"), params.get("arguments", {})
        if not isinstance(name, str) or name not in TOOLS or not isinstance(args, dict) or args.keys() - PROPS.get(name, {}).keys():
            out["error"] = {"code": -32602, "message": "Unknown tool or invalid arguments"}
        else:
            result = execute(name, args)
            out["result"] = {"content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False)}],
                             "isError": bool(result.get("error"))}
    else:
        out["error"] = {"code": -32601, "message": "Method not found"}
    return out

if __name__ == "__main__":
    for line in sys.stdin.buffer:
        try:
            response = respond(json.loads(line))
        except (ValueError, RecursionError):
            response = {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}}
        if response is not None:
            sys.stdout.buffer.write(json.dumps(response).encode() + b"\n")
            sys.stdout.buffer.flush()
