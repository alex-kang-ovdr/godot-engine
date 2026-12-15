"""MotionFlow v6 Python SDK: Headless-first authoring, validation, Code Mode sandbox,
lock interop (.locks/), RFC 6902 patching, and M6=B dual v3+v6 atomic sync.

Zero Godot engine core dependencies. Follows the exact canonical format,
semantic hash, RFC 6902 test/order protection, and D6=B script contract
rules of `runtime/motion_v6_codec.gd` and `addons/motion_studio/document_sync.gd`.
"""
from __future__ import annotations

import ast
import atexit
import base64
import contextlib
import copy
import difflib
import hashlib
import io
import json
import math
import os
import queue
import re
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any

FORMAT_ID = "MotionGraph"
SCHEMA_VERSION = 1
MAX_DEPTH = 32
HEARTBEAT_TTL_MS = 60_000
MCP_PORT = 17643
MAX_CODE_BYTES = 32 * 1024
MAX_AST_NODES = 2048
MAX_FOR_LIST_ITEMS = 64
DEFAULT_EVAL_TIMEOUT_SEC = 2.0
DEFAULT_WORKER_MEMORY_MB = 96
MAX_OUTPUT_BYTES = 65536
ERROR_CODES = (
    "OK",
    "VALIDATION_FAILED",
    "DOCUMENT_NOT_FOUND",
    "IO_ERROR",
    "SHA_CONFLICT",
    "REVISION_CONFLICT",
    "LOCKED_BY_STUDIO",
    "RECOVERY_REQUIRED",
    "COMMIT_ROLLED_BACK",
    "SANDBOX_REJECTED",
    "UNSUPPORTED_FEATURE",
    "LOSS_CONFIRMATION_REQUIRED",
)
VALID_KEYS = {
    *list("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"),
    "Shift", "Space", "Left", "Right", "Up", "Down", "Ctrl", "Alt", "RMB",
}
SAFE_MODES = {"continue", "reset", "blend"}


def default_motion_root() -> Path:
    env = os.environ.get("MOTION_STUDIO_ROOT")
    if env:
        return Path(env).resolve()
    return Path(__file__).resolve().parents[1]


# ---------------------------------------------------------------------------
# 1. Pre-parse Validator & Canonical JSON Serializer (Parity w/ MotionV6Codec)
# ---------------------------------------------------------------------------

def _max_tree_depth(val: Any, depth: int = 0) -> int:
    if isinstance(val, dict):
        if not val:
            return depth + 1
        return max(_max_tree_depth(v, depth + 1) for v in val.values())
    if isinstance(val, list):
        if not val:
            return depth + 1
        return max(_max_tree_depth(v, depth + 1) for v in val)
    return depth


def _no_dup_pairs_hook(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in pairs:
        if k in out:
            raise ValueError(f"Duplicate JSON key '{k}'")
        out[k] = v
    return out


def _reject_non_finite(token: str) -> Any:
    raise ValueError(f"Non-finite JSON constant '{token}' is forbidden")


def validate_raw_json(text: str, *, strict_lf: bool = False) -> dict[str, Any]:
    if not isinstance(text, str) or text.strip() == "":
        return {"ok": False, "error": "empty JSON"}
    if text.startswith("\ufeff"):
        return {"ok": False, "error": "UTF-8 BOM is forbidden"}
    if strict_lf:
        if "\r" in text:
            return {"ok": False, "error": "CRLF is forbidden in strict interchange mode"}
        if not text.endswith("\n"):
            return {"ok": False, "error": "trailing LF required in strict interchange mode"}
        if text.endswith("\n\n"):
            return {"ok": False, "error": "multiple trailing LF forbidden in strict interchange mode"}
    try:
        parsed = json.loads(text, object_pairs_hook=_no_dup_pairs_hook, parse_constant=_reject_non_finite)
    except (ValueError, RecursionError) as exc:
        return {"ok": False, "error": str(exc)}
    depth = _max_tree_depth(parsed)
    if depth > MAX_DEPTH:
        return {"ok": False, "error": f"JSON nesting depth exceeded ({depth} > {MAX_DEPTH})"}
    return {"ok": True, "data": parsed, "depth": depth}


def validate_raw_bytes(data: bytes, *, strict_lf: bool = False) -> dict[str, Any]:
    if data.startswith(b"\xef\xbb\xbf"):
        return {"ok": False, "error": "UTF-8 BOM is forbidden"}
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as exc:
        return {"ok": False, "error": f"UTF-8 decode error: {exc}"}
    return validate_raw_json(text, strict_lf=strict_lf)


def _norm_number(val: Any) -> Any:
    if isinstance(val, bool) or not isinstance(val, (int, float)):
        return val
    if isinstance(val, int):
        return val
    fv = round(float(val), 4)
    if abs(fv) < 1e-6:
        return 0
    ri = int(round(fv))
    if abs(fv - ri) < 1e-6 and abs(fv) < 1e9:
        return ri
    return fv


def _norm_interchange_number(val: Any) -> Any:
    """Shortest round-trip canonical number matching binary64 repr(v).removesuffix('.0'), -0.0 -> 0."""
    if isinstance(val, bool) or not isinstance(val, (int, float)):
        return val
    if isinstance(val, int):
        return val
    fv = float(val)
    if not math.isfinite(fv):
        raise ValueError("Non-finite float forbidden")
    if fv == 0.0:  # covers -0.0 -> 0
        return 0
    r = repr(fv)
    if r.endswith(".0"):
        return int(fv)
    return fv


def _normalize_for_canonical(val: Any) -> Any:
    if isinstance(val, dict):
        return {str(k): _normalize_for_canonical(val[k]) for k in sorted(val.keys(), key=lambda s: str(s))}
    if isinstance(val, list):
        return [_normalize_for_canonical(x) for x in val]
    if isinstance(val, float):
        return _norm_number(val)
    return val


def _normalize_for_interchange(val: Any) -> Any:
    if isinstance(val, dict):
        return {str(k): _normalize_for_interchange(val[k]) for k in sorted(val.keys(), key=lambda s: str(s))}
    if isinstance(val, list):
        return [_normalize_for_interchange(x) for x in val]
    if isinstance(val, float):
        return _norm_interchange_number(val)
    return val


def stringify_canonical(val: Any) -> str:
    norm = _normalize_for_canonical(val)
    return json.dumps(norm, indent=2, ensure_ascii=False, sort_keys=True, allow_nan=False) + "\n"


def stringify_interchange(val: Any) -> str:
    """ECMAScript/Python shortest round-trip canonical JSON with -0.0->0, Korean UTF-8, LF."""
    norm = _normalize_for_interchange(val)
    return json.dumps(norm, indent=2, ensure_ascii=False, sort_keys=True, allow_nan=False) + "\n"


def compute_sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def compute_semantic_hash(doc: dict[str, Any]) -> str:
    clean = copy.deepcopy(doc)
    clean.pop("editorLayout", None)
    return compute_sha256_bytes(stringify_canonical(clean).encode("utf-8"))


def compute_interchange_hash(doc: dict[str, Any]) -> dict[str, Any]:
    clean = copy.deepcopy(doc)
    clean.pop("editorLayout", None)
    clean.pop("layout", None)
    digest = compute_sha256_bytes(stringify_interchange(clean).encode("utf-8"))
    return {"algorithm": "sha256", "schema_version": 1, "hash": digest}


# ---------------------------------------------------------------------------
# 1.5 Profile Capabilities & Common Response Envelope (M1/M2 Interop)
# ---------------------------------------------------------------------------

PROFILES: dict[str, dict[str, Any]] = {
    "godot.motionflow/1": {
        "profile": "godot.motionflow/1",
        "engine": "Godot 4.8",
        "format": "MotionGraph",
        "version": 1,
        "kinds": ["ST", "Behavior", "Character", "Ragdoll", "Layout", "Clips"],
        "units": {"length": "m", "angle": "radian", "time": "second"},
        "coordinates": {"handedness": "right", "forward": "-Z", "up": "+Y"},
        "evaluation": {"fps": 60},
        "default_rate_hz": 60,
        "supports_wildcard_transitions": True,
        "supports_bt": False,
        "supports_gdscript_hooks": True,
        "supports_lua_hooks": False,
        "supports_force_steal_cli": True,
        "supports_force_steal_mcp": False,
        "supports_v3_sync": True,
        "number_canonicalization": "4-decimal-rounded",
        "loss_policy": "reject_unless_confirmed",
    },
    "unreal.motionflow/1": {
        "profile": "unreal.motionflow/1",
        "engine": "Unreal",
        "format": "MotionStudio",
        "version": 6,
        "kinds": ["ST", "BT", "Behavior", "Character", "Layout", "Ragdoll"],
        "units": {"length": "cm", "angle": "degree", "time": "second"},
        "coordinates": {"handedness": "left", "forward": "+X", "up": "+Z"},
        "evaluation": {"fps": 30},
        "default_rate_hz": 30,
        "supports_wildcard_transitions": False,
        "supports_bt": True,
        "supports_gdscript_hooks": False,
        "supports_lua_hooks": True,
        "supports_force_steal_cli": False,
        "supports_force_steal_mcp": False,
        "supports_v3_sync": False,
        "number_canonicalization": "shortest-round-trip-interchange",
        "loss_policy": "reject_unless_confirmed",
    },
    "motionflow.interchange/1": {
        "profile": "motionflow.interchange/1",
        "engine": "Interchange",
        "format": "MotionFlow",
        "version": 1,
        "kinds": ["ST", "Character", "Ragdoll", "Layout"],
        "units": {"length": "m", "angle": "degree", "time": "second"},
        "coordinates": {"handedness": "right", "forward": "-Z", "up": "+Y"},
        "evaluation": {"fps": None},
        "default_rate_hz": None,
        "supports_wildcard_transitions": False,
        "supports_bt": False,
        "supports_gdscript_hooks": False,
        "supports_lua_hooks": False,
        "supports_force_steal_cli": False,
        "supports_force_steal_mcp": False,
        "supports_v3_sync": False,
        "number_canonicalization": "shortest-round-trip",
        "loss_policy": "reject_unless_confirmed",
    },
}


VALID_LENGTH_UNITS = {"m": 1.0, "cm": 0.01, "mm": 0.001}
VALID_ANGLE_UNITS = {"radian": 1.0, "degree": math.pi / 180.0}
VALID_TIME_UNITS = {"second": 1.0, "millisecond": 0.001}
VALID_HANDEDNESS = {"left", "right"}
VALID_AXES = {"+X", "-X", "+Y", "-Y", "+Z", "-Z"}
BEHAVIOR_ROOT_VERSION = 6
DEFAULT_BEHAVIOR_ROOT_ID = "4d6f74696f6e53747564696f476f646f"
_HEX32_RE = re.compile(r"^[0-9a-f]{32}$")

SPACE_PRESETS: dict[str, dict[str, Any]] = {
    "unreal": {
        "units": {"length": "cm", "angle": "degree", "time": "second"},
        "coordinates": {"handedness": "left", "forward": "+X", "up": "+Z"},
        "evaluation": {"fps": 30},
    },
    "godot": {
        "units": {"length": "m", "angle": "radian", "time": "second"},
        "coordinates": {"handedness": "right", "forward": "-Z", "up": "+Y"},
        "evaluation": {"fps": 60},
    },
    "interchange": {
        "units": {"length": "m", "angle": "degree", "time": "second"},
        "coordinates": {"handedness": "right", "forward": "-Z", "up": "+Y"},
        "evaluation": {"fps": 60},
    },
}

DEFAULT_BEHAVIOR_ROOT: dict[str, Any] = {
    "version": BEHAVIOR_ROOT_VERSION,
    "kind": "Behavior",
    "id": DEFAULT_BEHAVIOR_ROOT_ID,
    "st": "StateMachines",
    "bt": None,
    "interchange": copy.deepcopy(SPACE_PRESETS["godot"]),
}

DEFAULT_PROJECT_SETTINGS: dict[str, Any] = {
    "format": FORMAT_ID,
    "kind": "Behavior",
    "version": BEHAVIOR_ROOT_VERSION,
    "profile": "godot.motionflow/1",
    "units": {"length": "m", "angle": "radian", "time": "second"},
    "coordinates": {"handedness": "right", "forward": "-Z", "up": "+Y"},
    "evaluation": {"fps": 60},
}


def _is_finite_number(val: Any) -> bool:
    return not isinstance(val, bool) and isinstance(val, (int, float)) and math.isfinite(float(val))


def _axis_vec(axis: str) -> tuple[int, int, int]:
    sign = 1 if axis[0] == "+" else -1
    idx = {"X": 0, "Y": 1, "Z": 2}[axis[1]]
    v = [0, 0, 0]
    v[idx] = sign
    return (v[0], v[1], v[2])


def _cross(a: tuple[int, int, int], b: tuple[int, int, int]) -> tuple[int, int, int]:
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def _space_basis(space: dict[str, Any]) -> dict[str, tuple[int, int, int]]:
    coords = space["coordinates"]
    fwd = _axis_vec(coords["forward"])
    up = _axis_vec(coords["up"])
    # Right-handed: right = cross(forward, up) (e.g. Godot -Z x +Y = +X)
    # Left-handed:  right = cross(up, forward) (e.g. Unreal +Z x +X = +Y)
    right = _cross(fwd, up) if coords["handedness"] == "right" else _cross(up, fwd)
    return {"right": right, "up": up, "forward": fwd}


def _meters_per_unit(space: dict[str, Any]) -> float:
    units = space["units"]
    lu = units["length"]
    if lu == "custom":
        return float(units["metersPerUnit"])
    return float(VALID_LENGTH_UNITS[lu])


def _seconds_per_unit(space: dict[str, Any]) -> float:
    tu = space["units"]["time"]
    if tu == "frame":
        return 1.0 / float(space["evaluation"]["fps"])
    return float(VALID_TIME_UNITS[tu])


def _clean_space_num(val: float) -> int | float:
    fv = float(val)
    if not math.isfinite(fv):
        raise ValueError("Non-finite number in space conversion")
    if abs(fv) < 1e-12:
        return 0
    return _norm_interchange_number(fv)


def validate_space_block(block: Any, *, prefix: str = "", closed: bool = True) -> list[str]:
    errs: list[str] = []
    if not isinstance(block, dict):
        return [f"{prefix}must be an object"]
    if closed:
        extra_top = sorted(set(block.keys()) - {"units", "coordinates", "evaluation"})
        if extra_top:
            errs.append(f"{prefix}unexpected keys: {extra_top}")
    units = block.get("units")
    if not isinstance(units, dict):
        errs.append(f"{prefix}units must be an object")
    else:
        lu = units.get("length")
        if lu == "custom":
            expected_u = {"length", "angle", "time", "metersPerUnit"}
            extra_u = sorted(set(units.keys()) - expected_u)
            if extra_u:
                errs.append(f"{prefix}units unexpected keys: {extra_u}")
            mpu = units.get("metersPerUnit")
            if not _is_finite_number(mpu) or float(mpu) <= 0.0:
                errs.append(f"{prefix}units.metersPerUnit must be finite number > 0 for custom length, got {mpu!r}")
        elif lu in VALID_LENGTH_UNITS:
            extra_u = sorted(set(units.keys()) - {"length", "angle", "time"})
            if extra_u:
                errs.append(f"{prefix}units unexpected keys for built-in length '{lu}': {extra_u}")
        else:
            errs.append(f"{prefix}units.length invalid: {lu!r}")
        if units.get("angle") not in VALID_ANGLE_UNITS:
            errs.append(f"{prefix}units.angle invalid: {units.get('angle')!r}")
        tu = units.get("time")
        if tu not in VALID_TIME_UNITS and tu != "frame":
            errs.append(f"{prefix}units.time invalid: {tu!r}")
    coords = block.get("coordinates")
    if not isinstance(coords, dict):
        errs.append(f"{prefix}coordinates must be an object")
    else:
        extra_c = sorted(set(coords.keys()) - {"handedness", "forward", "up"})
        if extra_c:
            errs.append(f"{prefix}coordinates unexpected keys: {extra_c}")
        if coords.get("handedness") not in VALID_HANDEDNESS:
            errs.append(f"{prefix}coordinates.handedness invalid: {coords.get('handedness')!r}")
        fwd = coords.get("forward")
        up = coords.get("up")
        if fwd not in VALID_AXES:
            errs.append(f"{prefix}coordinates.forward invalid: {fwd!r}")
        if up not in VALID_AXES:
            errs.append(f"{prefix}coordinates.up invalid: {up!r}")
        if fwd in VALID_AXES and up in VALID_AXES and fwd[1] == up[1]:
            errs.append(f"{prefix}coordinates.forward ({fwd}) and up ({up}) must be orthogonal")
    ev = block.get("evaluation")
    if not isinstance(ev, dict):
        errs.append(f"{prefix}evaluation must be an object")
    else:
        extra_e = sorted(set(ev.keys()) - {"fps"})
        if extra_e:
            errs.append(f"{prefix}evaluation unexpected keys: {extra_e}")
        fps = ev.get("fps")
        if not _is_finite_number(fps) or float(fps) <= 0.0:
            errs.append(f"{prefix}evaluation.fps must be number > 0, got {fps!r}")
    return errs


def validate_interchange_block(ic: Any, *, prefix: str = "interchange.") -> list[str]:
    """Validate Unreal/Godot unified graph.behavior.json `interchange` object (closed schema)."""
    errs: list[str] = []
    if not isinstance(ic, dict):
        return [f"{prefix}must be an object"]
    allowed_keys = {"units", "coordinates", "evaluation", "import", "export"}
    extra_keys = sorted(set(ic.keys()) - allowed_keys)
    if extra_keys:
        errs.append(f"{prefix}unexpected keys: {extra_keys}")
    space_present = [k for k in ("units", "coordinates", "evaluation") if k in ic]
    if 0 < len(space_present) < 3:
        errs.append(f"{prefix}expected units, coordinates, evaluation together (got {space_present})")
    elif len(space_present) == 3:
        errs.extend(validate_space_block(
            {"units": ic["units"], "coordinates": ic["coordinates"], "evaluation": ic["evaluation"]},
            prefix=prefix,
            closed=True,
        ))
    for direction in ("import", "export"):
        if direction not in ic:
            continue
        dobj = ic[direction]
        if not isinstance(dobj, dict):
            errs.append(f"{prefix}{direction} must be an object")
            continue
        extra_d = sorted(set(dobj.keys()) - {"source", "target"})
        if extra_d:
            errs.append(f"{prefix}{direction} unexpected keys (expected source and/or target): {extra_d}")
        for ep in ("source", "target"):
            if ep not in dobj:
                continue
            val = dobj[ep]
            if isinstance(val, str):
                if val not in ("unreal", "godot"):
                    errs.append(f"{prefix}{direction}.{ep} unknown space preset: {val!r}")
            elif isinstance(val, dict):
                errs.extend(validate_space_block(val, prefix=f"{prefix}{direction}.{ep}.", closed=True))
            else:
                errs.append(f"{prefix}{direction}.{ep} must be 'unreal', 'godot', or a complete space object")
    return errs


def resolve_interchange(ic: Any, *, default_space: dict[str, Any] | None = None) -> dict[str, Any]:
    """Resolve validated `interchange` into {project, import:{source,target}, export:{source,target}}."""
    errs = validate_interchange_block(ic)
    if errs:
        raise ValueError("; ".join(errs))
    assert isinstance(ic, dict)
    if "units" in ic:
        proj_space = {
            "units": copy.deepcopy(ic["units"]),
            "coordinates": copy.deepcopy(ic["coordinates"]),
            "evaluation": copy.deepcopy(ic["evaluation"]),
        }
    else:
        proj_space = copy.deepcopy(default_space if default_space is not None else SPACE_PRESETS["godot"])

    def _expand_ep(val: Any) -> dict[str, Any]:
        if isinstance(val, str):
            return copy.deepcopy(SPACE_PRESETS[val])
        return copy.deepcopy(val)

    out: dict[str, Any] = {"project": proj_space}
    for direction in ("import", "export"):
        dobj = ic.get(direction, {})
        src = _expand_ep(dobj["source"]) if "source" in dobj else copy.deepcopy(proj_space)
        dst = _expand_ep(dobj["target"]) if "target" in dobj else copy.deepcopy(proj_space)
        out[direction] = {"source": src, "target": dst}
    return out


def validate_behavior_root(doc: Any, *, strict_unreal_refs: bool = False) -> dict[str, Any]:
    """Validate unified v6 graph.behavior.json (exact 6 closed keys matching Unreal MotionDocument)."""
    errs: list[str] = []
    if not isinstance(doc, dict):
        return {"ok": False, "errors": ["Behavior root must be a JSON object"]}
    required = {"version", "kind", "id", "st", "bt", "interchange"}
    keys = set(doc.keys())
    missing = sorted(required - keys)
    extra = sorted(keys - required)
    if missing:
        errs.append(f"Behavior missing required keys: {missing}")
    if extra:
        errs.append(f"Behavior unexpected keys: {extra}")
    if type(doc.get("version")) is not int or doc.get("version") != BEHAVIOR_ROOT_VERSION:
        errs.append(f"Behavior: wrong version (expected int {BEHAVIOR_ROOT_VERSION}, got {doc.get('version')!r})")
    if doc.get("kind") != "Behavior":
        errs.append(f"Behavior: wrong kind (expected 'Behavior', got {doc.get('kind')!r})")
    bid = doc.get("id")
    if not isinstance(bid, str) or not bid.strip():
        errs.append("Behavior: id must be a non-empty string")
    elif strict_unreal_refs and (not _HEX32_RE.match(bid) or bid == "0" * 32):
        errs.append("Behavior: wrong graph ID (expected nonzero 32 lowercase hex)")
    st_ref = doc.get("st")
    if not isinstance(st_ref, str) or not st_ref.strip():
        errs.append("Behavior: invalid st reference")
    elif strict_unreal_refs and st_ref != "graph.st.json":
        errs.append("Behavior: invalid behavior references (st must be 'graph.st.json')")
    bt_ref = doc.get("bt")
    if bt_ref is not None and (not isinstance(bt_ref, str) or not bt_ref.strip()):
        errs.append("Behavior: bt must be null or non-empty string")
    elif strict_unreal_refs and bt_ref != "graph.bt.json":
        errs.append("Behavior: invalid behavior references (bt must be 'graph.bt.json')")
    if "interchange" in doc:
        errs.extend(validate_interchange_block(doc["interchange"]))
    return {"ok": len(errs) == 0, "errors": errs}


def resolve_space_spec(spec: str | dict[str, Any] | None, *, fallback: dict[str, Any] | None = None, root: Path | str | None = None) -> dict[str, Any]:
    """Resolve a preset name ('unreal'|'godot'|profile) or partial/full space dict into a validated space block."""
    if fallback is None:
        ps = load_project_settings(root)
        base = ps["settings"] if ps.get("ok") and isinstance(ps.get("settings"), dict) else DEFAULT_PROJECT_SETTINGS
        base_space = {
            "units": copy.deepcopy(base["units"]),
            "coordinates": copy.deepcopy(base["coordinates"]),
            "evaluation": copy.deepcopy(base["evaluation"]),
        }
    else:
        base_space = copy.deepcopy(fallback)

    if spec is None or spec == "":
        return base_space
    if isinstance(spec, str):
        key = spec.strip().lower()
        if key in SPACE_PRESETS:
            return copy.deepcopy(SPACE_PRESETS[key])
        if spec in PROFILES:
            return _profile_default_space(spec, float(base_space["evaluation"]["fps"]))
        raise ValueError(f"Unknown space preset or profile: {spec!r}")
    if not isinstance(spec, dict):
        raise ValueError("Space spec must be preset string or object")

    if isinstance(spec.get("preset"), str) and spec["preset"].strip():
        out = resolve_space_spec(spec["preset"], fallback=base_space, root=root)
    else:
        out = copy.deepcopy(base_space)
    for section in ("units", "coordinates", "evaluation"):
        if isinstance(spec.get(section), dict):
            out[section].update(copy.deepcopy(spec[section]))
    if out["units"].get("length") != "custom" and "metersPerUnit" in out["units"] and "metersPerUnit" not in (spec.get("units") or {}):
        out["units"].pop("metersPerUnit", None)
    errs = validate_space_block(out)
    if errs:
        raise ValueError("; ".join(errs))
    return out


def space_basis_matrix(src_space: dict[str, Any], dst_space: dict[str, Any]) -> tuple[list[list[int]], int, dict[str, tuple[int, int, int]], dict[str, tuple[int, int, int]]]:
    """Return (M, det(M), src_basis, dst_basis) where M = D * S^T maps src native axes to dst native axes."""
    sb = _space_basis(src_space)
    db = _space_basis(dst_space)
    sr, su, sf = sb["right"], sb["up"], sb["forward"]
    dr, du, df = db["right"], db["up"], db["forward"]
    m = [
        [dr[r] * sr[c] + du[r] * su[c] + df[r] * sf[c] for c in range(3)]
        for r in range(3)
    ]
    det = (
        m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1])
        - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0])
        + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
    )
    return m, int(det), sb, db


def _mat3_vec3(m: list[list[int]], v: list[float]) -> list[float]:
    return [
        m[0][0] * v[0] + m[0][1] * v[1] + m[0][2] * v[2],
        m[1][0] * v[0] + m[1][1] * v[1] + m[1][2] * v[2],
        m[2][0] * v[0] + m[2][1] * v[1] + m[2][2] * v[2],
    ]


def convert_length(value: float, src_space: dict[str, Any], dst_space: dict[str, Any]) -> int | float:
    if not _is_finite_number(value):
        raise ValueError(f"length must be finite number, got {value!r}")
    meters = float(value) * _meters_per_unit(src_space)
    return _clean_space_num(meters / _meters_per_unit(dst_space))


def convert_angle(value: float, src_space: dict[str, Any], dst_space: dict[str, Any]) -> int | float:
    if not _is_finite_number(value):
        raise ValueError(f"angle must be finite number, got {value!r}")
    sa = src_space["units"]["angle"]
    da = dst_space["units"]["angle"]
    if sa == da:
        return _clean_space_num(float(value))
    if sa == "radian" and da == "degree":
        return _clean_space_num(math.degrees(float(value)))
    return _clean_space_num(math.radians(float(value)))


def convert_time(value: float, src_space: dict[str, Any], dst_space: dict[str, Any]) -> int | float:
    if not _is_finite_number(value):
        raise ValueError(f"time must be finite number, got {value!r}")
    fv = float(value)
    st = src_space["units"]["time"]
    dt = dst_space["units"]["time"]
    if st == "frame":
        seconds = fv / float(src_space["evaluation"]["fps"])
    else:
        seconds = fv * float(VALID_TIME_UNITS[st])
    if dt == "frame":
        out = seconds * float(dst_space["evaluation"]["fps"])
    else:
        out = seconds / float(VALID_TIME_UNITS[dt])
    return _clean_space_num(out)


def convert_position(xyz: list[float] | tuple[float, ...], src_space: dict[str, Any], dst_space: dict[str, Any]) -> list[int | float]:
    if not isinstance(xyz, (list, tuple)) or len(xyz) != 3 or not all(_is_finite_number(c) for c in xyz):
        raise ValueError(f"position must be 3 finite numbers, got {xyz!r}")
    m, _, _, _ = space_basis_matrix(src_space, dst_space)
    scale = _meters_per_unit(src_space) / _meters_per_unit(dst_space)
    rot = _mat3_vec3(m, [float(xyz[0]), float(xyz[1]), float(xyz[2])])
    return [_clean_space_num(c * scale) for c in rot]


def convert_direction(xyz: list[float] | tuple[float, ...], src_space: dict[str, Any], dst_space: dict[str, Any]) -> list[int | float]:
    if not isinstance(xyz, (list, tuple)) or len(xyz) != 3 or not all(_is_finite_number(c) for c in xyz):
        raise ValueError(f"direction must be 3 finite numbers, got {xyz!r}")
    m, _, _, _ = space_basis_matrix(src_space, dst_space)
    rot = _mat3_vec3(m, [float(xyz[0]), float(xyz[1]), float(xyz[2])])
    return [_clean_space_num(c) for c in rot]


def convert_rotation(xyzw: list[float] | tuple[float, ...], src_space: dict[str, Any], dst_space: dict[str, Any]) -> list[int | float]:
    if not isinstance(xyzw, (list, tuple)) or len(xyzw) != 4 or not all(_is_finite_number(c) for c in xyzw):
        raise ValueError(f"rotation must be 4 finite xyzw numbers, got {xyzw!r}")
    q = [float(xyzw[0]), float(xyzw[1]), float(xyzw[2]), float(xyzw[3])]
    norm = math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
    if abs(norm - 1.0) >= 1e-5:
        raise ValueError(f"rotation must be a unit quaternion (|norm - 1| < 1e-5, got norm={norm})")
    m, det, _, _ = space_basis_matrix(src_space, dst_space)
    rot_xyz = _mat3_vec3(m, q[:3])
    return [_clean_space_num(det * rot_xyz[0]), _clean_space_num(det * rot_xyz[1]), _clean_space_num(det * rot_xyz[2]), _clean_space_num(q[3])]


def convert_space_values(
    kind_or_payload: str | dict[str, Any],
    value: Any = None,
    *,
    from_space: str | dict[str, Any] | None = None,
    to_space: str | dict[str, Any] | None = None,
    root: Path | str | None = None,
) -> dict[str, Any]:
    """Convert position/direction/rotation/length/angle/time values between spaces (PC motion_space parity)."""
    try:
        src = resolve_space_spec(from_space, root=root)
        dst = resolve_space_spec(to_space if to_space is not None else "unreal", root=root)
    except ValueError as exc:
        return make_envelope(ok=False, code="VALIDATION_FAILED", message=str(exc), diagnostics=[str(exc)], extra={"error_code": "VALIDATION_FAILED"})

    dispatch = {
        "position": convert_position,
        "direction": convert_direction,
        "rotation": convert_rotation,
        "length": convert_length,
        "angle": convert_angle,
        "time": convert_time,
    }
    conversions: list[dict[str, Any]] = []
    try:
        if isinstance(kind_or_payload, str):
            kind = kind_or_payload.strip().lower()
            if kind not in dispatch:
                return make_envelope(
                    ok=False, code="UNSUPPORTED_FEATURE",
                    message=f"Unsupported conversion kind {kind_or_payload!r}",
                    diagnostics=[f"Supported kinds: {', '.join(sorted(dispatch.keys()))}"],
                    extra={"error_code": "UNSUPPORTED_FEATURE"},
                )
            converted_val = dispatch[kind](value, src, dst)
            conversions.append({"kind": kind, "input": value, "output": converted_val})
            converted_out: Any = converted_val
        elif isinstance(kind_or_payload, dict):
            converted_dict: dict[str, Any] = {}
            for k, v in kind_or_payload.items():
                lk = str(k).strip().lower()
                if lk not in dispatch:
                    return make_envelope(
                        ok=False, code="UNSUPPORTED_FEATURE",
                        message=f"Unsupported conversion kind {k!r}",
                        extra={"error_code": "UNSUPPORTED_FEATURE"},
                    )
                res_v = dispatch[lk](v, src, dst)
                converted_dict[lk] = res_v
                conversions.append({"kind": lk, "input": v, "output": res_v})
            converted_out = converted_dict
        else:
            raise ValueError("kind_or_payload must be conversion kind string or dict")
    except ValueError as exc:
        return make_envelope(ok=False, code="VALIDATION_FAILED", message=str(exc), diagnostics=[str(exc)], extra={"error_code": "VALIDATION_FAILED"})

    m, det, sb, db = space_basis_matrix(src, dst)
    return make_envelope(
        ok=True,
        code="OK",
        message=f"converted {len(conversions)} value(s)",
        extra={
            "converted": converted_out,
            "conversions": conversions,
            "changed": src != dst,
            "source_space": src,
            "target_space": dst,
            "matrix": m,
            "determinant": det,
            "basis_vectors": {
                "source": {k: list(v) for k, v in sb.items()},
                "target": {k: list(v) for k, v in db.items()},
            },
        },
    )


def list_schemas(root: Path | str | None = None) -> dict[str, Any]:
    mroot = (Path(root) if root else default_motion_root()).resolve()
    sdir = mroot / "schemas"
    if not sdir.exists():
        return make_envelope(ok=True, code="OK", message="no schemas directory", project=mroot.name, extra={"schemas": []})
    names = sorted(p.name[:-len(".schema.json")] for p in sdir.glob("*.schema.json"))
    return make_envelope(
        ok=True,
        code="OK",
        message=f"{len(names)} schema(s) available",
        project=mroot.name,
        extra={"schemas": names, "files": [f"schemas/{n}.schema.json" for n in names]},
    )


def load_schema(name: str, root: Path | str | None = None) -> dict[str, Any]:
    mroot = (Path(root) if root else default_motion_root()).resolve()
    clean = str(name or "").strip().lower().replace(".schema.json", "").replace(".json", "")
    aliases = {
        "graph.behavior": "behavior",
        "behavior_root": "behavior",
        "project_settings": "behavior",
        "project-settings": "behavior",
        "settings": "behavior",
    }
    clean = aliases.get(clean, clean)
    fp = mroot / "schemas" / f"{clean}.schema.json"
    if not fp.exists():
        return make_envelope(
            ok=False, code="DOCUMENT_NOT_FOUND", message=f"Schema not found: {name}",
            project=mroot.name, document_id=clean,
            extra={"error_code": "DOCUMENT_NOT_FOUND"},
        )
    try:
        raw = fp.read_bytes()
    except OSError as exc:
        return make_envelope(
            ok=False, code="IO_ERROR", message=str(exc),
            project=mroot.name, document_id=clean,
            extra={"error_code": "IO_ERROR"},
        )
    vr = validate_raw_bytes(raw)
    if not vr["ok"]:
        return make_envelope(
            ok=False, code="VALIDATION_FAILED", message=str(vr.get("error", "invalid schema JSON")),
            project=mroot.name, document_id=clean,
            extra={"error_code": "VALIDATION_FAILED"},
        )
    return make_envelope(
        ok=True, code="OK", message=f"loaded schema '{clean}'",
        project=mroot.name, document_id=clean,
        extra={"schema_name": clean, "path": str(fp), "schema": vr["data"]},
    )


def behavior_root_path(root: Path | str | None = None, *, stem: str = "") -> Path:
    mroot = (Path(root) if root else default_motion_root()).resolve()
    clean = str(stem or "").strip().replace(".behavior.json", "").replace(".character.json", "").replace(".st.json", "").replace(".json", "")
    if clean:
        return mroot / "Content" / "Behaviors" / f"{clean}.behavior.json"
    return mroot / "Content" / "graph.behavior.json"


def _behavior_doc_for(interchange: dict[str, Any], *, stem: str = "", st_id: str = "") -> dict[str, Any]:
    clean = str(stem or "").strip()
    if clean:
        bid = st_id.strip() if st_id.strip() else f"st_{clean.lower()}"
        return {
            "version": BEHAVIOR_ROOT_VERSION,
            "kind": "Behavior",
            "id": bid,
            "st": f"StateMachines/{clean}.st.json",
            "bt": None,
            "interchange": copy.deepcopy(interchange),
        }
    return {
        "version": BEHAVIOR_ROOT_VERSION,
        "kind": "Behavior",
        "id": DEFAULT_BEHAVIOR_ROOT_ID,
        "st": "StateMachines",
        "bt": None,
        "interchange": copy.deepcopy(interchange),
    }


def _extract_behavior_root_default_space(root: Path) -> dict[str, Any]:
    fp = root / "Content" / "graph.behavior.json"
    if not fp.exists():
        return copy.deepcopy(SPACE_PRESETS["godot"])
    try:
        vr = validate_raw_bytes(fp.read_bytes())
        if vr["ok"] and isinstance(vr["data"], dict) and validate_behavior_root(vr["data"])["ok"]:
            return resolve_interchange(vr["data"]["interchange"], default_space=SPACE_PRESETS["godot"])["project"]
    except Exception:
        pass
    return copy.deepcopy(SPACE_PRESETS["godot"])


def load_behavior_root(root: Path | str | None = None, *, stem: str = "", default_preset: str = "godot") -> dict[str, Any]:
    """Load unified graph.behavior.json (root or per-character Content/Behaviors/<stem>.behavior.json)."""
    mroot = (Path(root) if root else default_motion_root()).resolve()
    fp = behavior_root_path(mroot, stem=stem)
    default_sp = _extract_behavior_root_default_space(mroot) if stem else copy.deepcopy(SPACE_PRESETS.get(default_preset, SPACE_PRESETS["godot"]))
    if not fp.exists():
        doc = _behavior_doc_for({} if stem else default_sp, stem=stem)
        resolved = resolve_interchange(doc["interchange"], default_space=default_sp)
        return {
            "ok": True,
            "code": "OK",
            "source": "inherited" if stem else "default",
            "exists": False,
            "path": str(fp),
            "revision": "",
            "behavior": doc,
            "interchange": copy.deepcopy(doc["interchange"]),
            "space": resolved,
            "errors": [],
        }
    try:
        raw = fp.read_bytes()
    except OSError as exc:
        return {
            "ok": False, "code": "IO_ERROR", "error_code": "IO_ERROR",
            "source": "file", "exists": True, "path": str(fp), "revision": "",
            "behavior": None, "interchange": None, "space": None, "errors": [str(exc)],
        }
    vr = validate_raw_bytes(raw)
    if not vr["ok"]:
        return {
            "ok": False, "code": "VALIDATION_FAILED", "error_code": "VALIDATION_FAILED",
            "source": "file", "exists": True, "path": str(fp), "revision": compute_sha256_bytes(raw)[:12],
            "behavior": None, "interchange": None, "space": None, "errors": [vr["error"]],
        }
    val = validate_behavior_root(vr["data"])
    if not val["ok"]:
        return {
            "ok": False, "code": "VALIDATION_FAILED", "error_code": "VALIDATION_FAILED",
            "source": "file", "exists": True, "path": str(fp), "revision": compute_sha256_bytes(raw)[:12],
            "behavior": vr["data"], "interchange": None, "space": None, "errors": val["errors"],
        }
    resolved = resolve_interchange(vr["data"]["interchange"], default_space=default_sp)
    return {
        "ok": True,
        "code": "OK",
        "source": "file",
        "exists": True,
        "path": str(fp),
        "revision": compute_sha256_bytes(raw)[:12],
        "behavior": vr["data"],
        "interchange": copy.deepcopy(vr["data"]["interchange"]),
        "space": resolved,
        "errors": [],
    }


def save_behavior_root(
    interchange_or_doc: dict[str, Any],
    root: Path | str | None = None,
    *,
    stem: str = "",
    st_id: str = "",
    dry_run: bool = True,
    expected_revision: str = "",
    expected_preview: str = "",
    expected_semantic_hash: str = "",
    semantic_hash: str = "",
) -> dict[str, Any]:
    """Validate and save unified v6 graph.behavior.json (preview-first; atomic on apply)."""
    mroot = (Path(root) if root else default_motion_root()).resolve()
    fp = behavior_root_path(mroot, stem=stem)
    if isinstance(interchange_or_doc, dict) and {"version", "kind", "id", "st", "bt", "interchange"} <= set(interchange_or_doc.keys()):
        doc = copy.deepcopy(interchange_or_doc)
    else:
        if not isinstance(interchange_or_doc, dict):
            return make_envelope(
                ok=False, code="VALIDATION_FAILED", message="interchange must be an object",
                project=mroot.name, document_id=stem or DEFAULT_BEHAVIOR_ROOT_ID,
                diagnostics=["interchange must be an object"], extra={"error_code": "VALIDATION_FAILED"},
            )
        cur = load_behavior_root(mroot, stem=stem)
        if cur.get("ok") and cur.get("exists") and isinstance(cur.get("behavior"), dict):
            doc = copy.deepcopy(cur["behavior"])
            doc["interchange"] = copy.deepcopy(interchange_or_doc)
        else:
            doc = _behavior_doc_for(interchange_or_doc, stem=stem, st_id=st_id)

    val = validate_behavior_root(doc)
    if not val["ok"]:
        return make_envelope(
            ok=False, code="VALIDATION_FAILED", message="; ".join(val["errors"]),
            project=mroot.name, document_id=stem or str(doc.get("id", "")),
            diagnostics=val["errors"], extra={"error_code": "VALIDATION_FAILED"},
        )

    default_sp = _extract_behavior_root_default_space(mroot) if stem else SPACE_PRESETS["godot"]
    resolved = resolve_interchange(doc["interchange"], default_space=default_sp)
    out_bytes = stringify_interchange(doc).encode("utf-8")
    res_hash = compute_sha256_bytes(out_bytes)
    res_rev = res_hash[:12]

    orig_bytes = fp.read_bytes() if fp.exists() else b""
    base_rev = compute_sha256_bytes(orig_bytes)[:12] if orig_bytes else (semantic_hash[:12] if semantic_hash else "none")
    changed = orig_bytes != out_bytes
    old_lines = orig_bytes.decode("utf-8", errors="replace").splitlines() if orig_bytes else []
    new_lines = out_bytes.decode("utf-8").splitlines()
    added = sum(1 for ln in difflib.unified_diff(old_lines, new_lines, lineterm="") if ln.startswith("+") and not ln.startswith("+++"))
    removed = sum(1 for ln in difflib.unified_diff(old_lines, new_lines, lineterm="") if ln.startswith("-") and not ln.startswith("---"))
    rel_path = str(fp.relative_to(mroot)).replace("\\", "/")
    diff = [{"stem": stem or "graph", "files": [{"path": rel_path, "lines_added": added, "lines_removed": removed}]}] if changed else []
    doc_id = stem or str(doc["id"])
    sem_out = semantic_hash
    preview_digest = compute_preview_digest(mroot.name, doc_id, base_rev, res_hash, diff)

    if expected_revision and expected_revision not in (base_rev, compute_sha256_bytes(orig_bytes) if orig_bytes else ""):
        return make_envelope(
            ok=False, code="SHA_CONFLICT",
            message=f"expected_revision mismatch ({expected_revision} != {base_rev})",
            project=mroot.name, document_id=doc_id, base_revision=base_rev, diff=diff,
            extra={"error_code": "SHA_CONFLICT", "applied": False, "changed": changed, "preview": preview_digest, "semantic_hash": sem_out, "result_hash": res_hash, "space": resolved},
        )
    if expected_semantic_hash and sem_out and expected_semantic_hash != sem_out:
        return make_envelope(
            ok=False, code="SHA_CONFLICT",
            message=f"expected_semantic_hash mismatch ({expected_semantic_hash} != {sem_out})",
            project=mroot.name, document_id=doc_id, base_revision=base_rev, diff=diff,
            extra={"error_code": "SHA_CONFLICT", "applied": False, "changed": changed, "preview": preview_digest, "semantic_hash": sem_out, "result_hash": res_hash, "space": resolved},
        )
    if expected_preview and expected_preview != preview_digest:
        return make_envelope(
            ok=False, code="REVISION_CONFLICT",
            message="expected_preview digest mismatch; run preview again before applying",
            project=mroot.name, document_id=doc_id, base_revision=base_rev, diff=diff,
            extra={"error_code": "REVISION_CONFLICT", "applied": False, "changed": changed, "preview": preview_digest, "semantic_hash": sem_out, "result_hash": res_hash, "space": resolved},
        )

    if dry_run:
        return make_envelope(
            ok=True, code="OK", message="behavior root dry-run preview ready",
            project=mroot.name, document_id=doc_id, base_revision=base_rev, result_revision=res_rev, diff=diff,
            extra={
                "dry_run": True, "applied": False, "changed": changed,
                "preview": preview_digest, "semantic_hash": sem_out, "result_hash": res_hash,
                "path": str(fp), "behavior": doc, "space": resolved, "saved_files": [],
            },
        )
    try:
        fp.parent.mkdir(parents=True, exist_ok=True)
        tmp = fp.with_name(f".{fp.name}.tmp.{os.getpid()}.{time.monotonic_ns()}")
        tmp.write_bytes(out_bytes)
        _atomic_replace(tmp, fp)
    except OSError as exc:
        return make_envelope(
            ok=False, code="IO_ERROR", message=str(exc),
            project=mroot.name, document_id=doc_id, base_revision=base_rev,
            diagnostics=[str(exc)], extra={"error_code": "IO_ERROR", "applied": False},
        )
    return make_envelope(
        ok=True, code="OK", message=f"behavior root saved ({rel_path})",
        project=mroot.name, document_id=doc_id, base_revision=base_rev, result_revision=res_rev, diff=diff,
        extra={
            "dry_run": False, "applied": True, "changed": changed,
            "preview": preview_digest, "semantic_hash": sem_out, "result_hash": res_hash,
            "path": str(fp), "behavior": doc, "space": resolved, "saved_files": [rel_path] if changed else [],
        },
    )


def validate_project_settings(doc: Any) -> dict[str, Any]:
    """Validate unified Behavior root (`graph.behavior.json`) or standalone space block."""
    if not isinstance(doc, dict):
        return {"ok": False, "errors": ["Behavior/settings must be JSON object"]}
    if doc.get("kind") == "Behavior" or {"version", "kind", "id", "st", "bt", "interchange"} & set(doc.keys()) == {"version", "kind", "id", "st", "bt", "interchange"}:
        return validate_behavior_root(doc)
    errs: list[str] = []
    if doc.get("format") != FORMAT_ID:
        errs.append(f"format must be {FORMAT_ID!r}")
    if doc.get("kind") != "ProjectSettings":
        errs.append("kind must be 'Behavior' or 'ProjectSettings'")
    if type(doc.get("version")) is not int or doc.get("version") != SCHEMA_VERSION:
        errs.append(f"version must be {SCHEMA_VERSION}")
    if not isinstance(doc.get("profile"), str) or not doc["profile"].strip():
        errs.append("profile must be non-empty string")
    errs.extend(validate_space_block(
        {"units": doc.get("units"), "coordinates": doc.get("coordinates"), "evaluation": doc.get("evaluation")},
        closed=True,
    ))
    return {"ok": len(errs) == 0, "errors": errs}


def load_project_settings(root: Path | str | None = None) -> dict[str, Any]:
    """Load project space from unified `Content/graph.behavior.json` (with compatible settings view)."""
    res = load_behavior_root(root)
    if not res["ok"]:
        return {
            "ok": False, "code": res.get("code", "VALIDATION_FAILED"),
            "error_code": res.get("error_code", res.get("code", "VALIDATION_FAILED")),
            "source": res["source"], "path": res["path"], "behavior": res["behavior"],
            "space": None, "settings": None, "errors": res["errors"],
        }
    proj_sp = res["space"]["project"]
    compat = {
        "format": FORMAT_ID,
        "kind": "Behavior",
        "version": BEHAVIOR_ROOT_VERSION,
        "profile": "godot.motionflow/1",
        "units": copy.deepcopy(proj_sp["units"]),
        "coordinates": copy.deepcopy(proj_sp["coordinates"]),
        "evaluation": copy.deepcopy(proj_sp["evaluation"]),
    }
    return {
        "ok": True, "code": "OK", "source": res["source"], "path": res["path"],
        "behavior": res["behavior"], "space": res["space"], "settings": compat, "errors": [],
    }


def save_project_settings(doc: dict[str, Any], root: Path | str | None = None, *, dry_run: bool = True) -> dict[str, Any]:
    """Save project space into unified `Content/graph.behavior.json`."""
    if isinstance(doc, dict) and doc.get("kind") == "Behavior":
        return save_behavior_root(doc, root, dry_run=dry_run)
    if isinstance(doc, dict) and all(k in doc for k in ("units", "coordinates", "evaluation")):
        ic = {"units": doc["units"], "coordinates": doc["coordinates"], "evaluation": doc["evaluation"]}
        return save_behavior_root(ic, root, dry_run=dry_run)
    return make_envelope(ok=False, code="VALIDATION_FAILED", message="expected Behavior root or {units, coordinates, evaluation}", extra={"error_code": "VALIDATION_FAILED"})


def _profile_default_space(profile_name: str, fallback_fps: float) -> dict[str, Any]:
    prof = PROFILES[profile_name]
    ev_fps = prof["evaluation"]["fps"]
    return {
        "units": copy.deepcopy(prof["units"]),
        "coordinates": copy.deepcopy(prof["coordinates"]),
        "evaluation": {"fps": fallback_fps if ev_fps is None else ev_fps},
    }


def resolve_conversion_plan(
    root: Path | str | None = None,
    *,
    direction: str = "export",
    profile: str = "",
    source_profile: str = "",
    target_space: dict[str, Any] | None = None,
    source_space: dict[str, Any] | None = None,
    loss_policy: str = "reject_unless_confirmed",
) -> dict[str, Any]:
    """Compute exact unit/axis/fps conversion plan from ProjectSettings + runtime target/source options."""
    if direction not in {"export", "import"}:
        return make_envelope(ok=False, code="VALIDATION_FAILED", message=f"direction must be 'export' or 'import', got {direction!r}")
    ps_res = load_project_settings(root)
    if not ps_res["ok"]:
        return make_envelope(ok=False, code="VALIDATION_FAILED", message="; ".join(ps_res["errors"]), diagnostics=ps_res["errors"])

    ps = ps_res["settings"]
    proj_space = {"units": ps["units"], "coordinates": ps["coordinates"], "evaluation": ps["evaluation"]}
    proj_fps = float(ps["evaluation"]["fps"])

    if direction == "export":
        src_prof = str(ps["profile"])
        src_space = source_space if source_space is not None else proj_space
        tgt_prof = profile or "motionflow.interchange/1"
        if target_space is not None:
            tgt_space = target_space
        elif tgt_prof in PROFILES:
            tgt_space = _profile_default_space(tgt_prof, proj_fps)
        else:
            return make_envelope(ok=False, code="UNSUPPORTED_FEATURE", message=f"Unknown export profile '{tgt_prof}'")
    else:
        tgt_prof = str(ps["profile"])
        tgt_space = target_space if target_space is not None else proj_space
        src_prof = source_profile or profile or "motionflow.interchange/1"
        if source_space is not None:
            src_space = source_space
        elif src_prof in PROFILES:
            src_space = _profile_default_space(src_prof, proj_fps)
        else:
            return make_envelope(ok=False, code="UNSUPPORTED_FEATURE", message=f"Unknown import profile '{src_prof}'")

    space_errs = validate_space_block(src_space, prefix="source.") + validate_space_block(tgt_space, prefix="target.")
    if space_errs:
        return make_envelope(ok=False, code="VALIDATION_FAILED", message="; ".join(space_errs), diagnostics=space_errs)

    len_scale = _meters_per_unit(src_space) / _meters_per_unit(tgt_space)
    ang_scale = VALID_ANGLE_UNITS[src_space["units"]["angle"]] / VALID_ANGLE_UNITS[tgt_space["units"]["angle"]]
    time_scale = _seconds_per_unit(src_space) / _seconds_per_unit(tgt_space)
    handedness_flip = src_space["coordinates"]["handedness"] != tgt_space["coordinates"]["handedness"]

    mat, det, sb, tb = space_basis_matrix(src_space, tgt_space)
    sr, su, sf = sb["right"], sb["up"], sb["forward"]
    tr, tu, tf = tb["right"], tb["up"], tb["forward"]

    src_fps = src_space["evaluation"]["fps"]
    tgt_fps = tgt_space["evaluation"]["fps"]
    diags: list[str] = []
    if src_fps != tgt_fps:
        diags.append(f"evaluation fps differs ({src_fps} -> {tgt_fps}); keyframes resampled via preserve_seconds")
    if handedness_flip:
        diags.append(f"coordinate handedness conversion ({src_space['coordinates']['handedness']} -> {tgt_space['coordinates']['handedness']})")

    return make_envelope(
        ok=True,
        code="OK",
        message=f"conversion plan ready ({direction}: {src_prof} -> {tgt_prof})",
        profile=tgt_prof if direction == "export" else src_prof,
        diagnostics=diags,
        extra={
            "direction": direction,
            "source_profile": src_prof,
            "target_profile": tgt_prof,
            "source_space": src_space,
            "target_space": tgt_space,
            "transforms": {
                "length_scale": round(len_scale, 9),
                "angle_scale": round(ang_scale, 9),
                "time_scale": round(time_scale, 9),
                "handedness_flip": handedness_flip,
                "matrix": mat,
                "determinant": det,
                "basis_vectors": {
                    "source": {"right": list(sr), "up": list(su), "forward": list(sf)},
                    "target": {"right": list(tr), "up": list(tu), "forward": list(tf)},
                },
                "source_fps": src_fps,
                "target_fps": tgt_fps,
                "loss_policy": loss_policy,
            },
        },
    )


def get_profile_capabilities(profile_name: str = "godot.motionflow/1") -> dict[str, Any]:
    if profile_name in PROFILES:
        return {"ok": True, **copy.deepcopy(PROFILES[profile_name])}
    return {
        "ok": False,
        "code": "UNSUPPORTED_FEATURE",
        "message": f"Unknown profile '{profile_name}'",
        "available_profiles": sorted(PROFILES.keys()),
    }


def make_envelope(
    *,
    ok: bool,
    code: str,
    message: str,
    project: str = "",
    document_id: str = "",
    profile: str = "godot.motionflow/1",
    base_revision: str = "",
    result_revision: str = "",
    diff: list[Any] | None = None,
    diagnostics: list[Any] | None = None,
    losses: list[Any] | None = None,
    extra: dict[str, Any] | None = None,
) -> dict[str, Any]:
    out: dict[str, Any] = {
        "ok": ok,
        "code": code,
        "message": message,
        "project": project,
        "document_id": document_id,
        "profile": profile,
        "base_revision": base_revision,
        "result_revision": result_revision,
        "diff": diff if diff is not None else [],
        "diagnostics": diagnostics if diagnostics is not None else [],
        "losses": losses if losses is not None else [],
    }
    if extra:
        out.update(extra)
    return out


# ---------------------------------------------------------------------------
# 2. Two-Tier Validators (Syntax / Semantics / D6=B GDScript Contract)
# ---------------------------------------------------------------------------

def validate_st(doc: Any, clips_available: dict[str, Any] | None = None) -> dict[str, Any]:
    syn: list[str] = []
    sem: list[str] = []
    warn: list[str] = []
    if not isinstance(doc, dict):
        return {"ok": False, "syntax_errors": ["root must be Object"], "semantic_errors": [], "warnings": []}
    if doc.get("format") != FORMAT_ID or doc.get("kind") != "ST":
        syn.append("format='MotionGraph' and kind='ST' required")
    if doc.get("version") != SCHEMA_VERSION:
        syn.append("version must equal 1")
    if not isinstance(doc.get("id"), str) or not doc["id"].strip():
        syn.append("missing document id")
    states = doc.get("states")
    trans = doc.get("transitions")
    order = doc.get("transitionOrder")
    if not isinstance(states, dict) or not states:
        syn.append("states must be non-empty Object")
    if not isinstance(trans, dict):
        syn.append("transitions must be Object")
    if not isinstance(order, list):
        syn.append("transitionOrder must be Array")

    if not syn:
        init_id = str(doc.get("initial", ""))
        if init_id not in states:
            sem.append(f"initial state '{init_id}' not found in states")
        seen_order: set[str] = set()
        for tid_v in order:
            tid = str(tid_v)
            if tid in seen_order:
                syn.append(f"duplicate id '{tid}' in transitionOrder")
            seen_order.add(tid)
            if tid not in trans:
                sem.append(f"transitionOrder references missing transition '{tid}'")
        for tid, t in trans.items():
            if tid not in seen_order:
                sem.append(f"transition '{tid}' missing from transitionOrder")
            if not isinstance(t, dict):
                syn.append(f"transition '{tid}' must be Object")
                continue
            f_s = str(t.get("from", ""))
            t_s = str(t.get("to", ""))
            if f_s != "*" and f_s not in states:
                sem.append(f"transition '{tid}' missing source state '{f_s}'")
            if t_s not in states:
                sem.append(f"transition '{tid}' missing target state '{t_s}'")
            prio = t.get("priority", 0)
            if isinstance(prio, bool) or not isinstance(prio, (int, float)) or float(prio) != math.floor(float(prio)):
                syn.append(f"transition '{tid}' priority must be integer")
        if clips_available:
            for sid, st in states.items():
                c = str(st.get("clip", ""))
                if c and c not in clips_available and "blend" not in st and "selector" not in st:
                    sem.append(f"state '{sid}' clip '{c}' not found in clips manifest")

        # Reachability info (non-blocking warning for authoring overview)
        if init_id in states:
            reach = {init_id}
            wild_targets = {str(t.get("to", "")) for t in trans.values() if isinstance(t, dict) and t.get("from") == "*" and not t.get("disabled")}
            reach |= {s for s in wild_targets if s in states}
            queue = list(reach)
            while queue:
                cur = queue.pop(0)
                for t in trans.values():
                    if isinstance(t, dict) and t.get("from") == cur and not t.get("disabled"):
                        nxt = str(t.get("to", ""))
                        if nxt in states and nxt not in reach:
                            reach.add(nxt)
                            queue.append(nxt)
            for sid in states:
                if sid not in reach:
                    warn.append(f"unreachable state '{sid}'")
    return {
        "ok": not syn and not sem,
        "syntax_errors": syn,
        "semantic_errors": sem,
        "warnings": warn,
    }


def validate_character(doc: Any, st_ids: set[str] | None = None, ragdoll_ids: set[str] | None = None) -> dict[str, Any]:
    syn: list[str] = []
    sem: list[str] = []
    if not isinstance(doc, dict):
        return {"ok": False, "syntax_errors": ["root must be Object"], "semantic_errors": []}
    if doc.get("format") != FORMAT_ID or doc.get("kind") != "Character":
        syn.append("format='MotionGraph' and kind='Character' required")
    if doc.get("version") != SCHEMA_VERSION:
        syn.append("version must equal 1")
    for req in ("id", "skeleton", "st"):
        v = doc.get(req, "")
        if not isinstance(v, str) or not v.strip():
            syn.append(f"missing required field '{req}'")
    if not syn:
        if st_ids is not None and str(doc.get("st", "")) not in st_ids:
            sem.append(f"referenced ST '{doc.get('st', '')}' not found")
        rag_ref = doc.get("ragdoll")
        if ragdoll_ids is not None and rag_ref is not None and str(rag_ref) != "" and str(rag_ref) not in ragdoll_ids:
            sem.append(f"referenced Ragdoll '{rag_ref}' not found")
    return {"ok": not syn and not sem, "syntax_errors": syn, "semantic_errors": sem}


_GDSCRIPT_FUNC_RE = re.compile(r"^\s*(?:static\s+)?func\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(", re.MULTILINE)
_GDSCRIPT_METHOD_CACHE: dict[Path, set[str]] = {}


def _resolve_res_path(root: Path, res_path: str) -> Path:
    clean = res_path.replace("\\", "/").strip()
    if clean.startswith("res://"):
        clean = clean[len("res://"):]
    return root / clean


def _parse_gdscript_methods(path: Path, _seen: set[Path] | None = None) -> set[str]:
    rpath = path.resolve()
    if _seen is None and rpath in _GDSCRIPT_METHOD_CACHE:
        return _GDSCRIPT_METHOD_CACHE[rpath]
    if _seen is None:
        _seen = set()
    if rpath in _seen or not rpath.exists():
        return set()
    _seen.add(rpath)
    txt = rpath.read_text(encoding="utf-8", errors="replace")
    methods = set(_GDSCRIPT_FUNC_RE.findall(txt))
    ext_m = re.search(r'^\s*extends\s+"(res://[^"]+\.gd)"', txt, re.MULTILINE)
    if ext_m:
        for parent in rpath.parents:
            rel_p = parent / ext_m.group(1)[len("res://"):]
            if rel_p.exists():
                methods |= _parse_gdscript_methods(rel_p, _seen)
                break
    if len(_seen) == 1:
        _GDSCRIPT_METHOD_CACHE[rpath] = methods
    return methods


def validate_script_contract(st_doc: dict[str, Any], script_path: str, root: Path, char_doc: dict[str, Any] | None = None) -> list[str]:
    errs: list[str] = []
    sp = (script_path or "").strip()
    if not sp and char_doc:
        sp = str(char_doc.get("script", ""))
    if not sp and isinstance(st_doc.get("script"), dict):
        sp = str(st_doc["script"].get("path", ""))
    if not sp:
        return errs
    fs_path = _resolve_res_path(root, sp)
    if not fs_path.exists():
        errs.append(f"script file missing: {sp}")
        return errs
    methods = _parse_gdscript_methods(fs_path)
    for sid, st in st_doc.get("states", {}).items():
        hooks = st.get("scriptHooks")
        if isinstance(hooks, dict):
            for hk, fn_name in hooks.items():
                if isinstance(fn_name, str) and fn_name and fn_name not in methods:
                    errs.append(f"state '{sid}' hook '{hk}' calls missing method '{fn_name}' on {sp}")
    if isinstance(st_doc.get("script"), dict):
        for hn in st_doc["script"].get("hooks", []) or []:
            if str(hn) not in methods:
                errs.append(f"required script hook '{hn}' missing on {sp}")
    return errs


# ---------------------------------------------------------------------------
# 3. RFC 6902 JSON Patch w/ Mandatory `test` & Order Array Protection
# ---------------------------------------------------------------------------

def _ptr_parts(path: str) -> list[str]:
    if not path or not path.startswith("/"):
        return []
    return [p.replace("~1", "/").replace("~0", "~") for p in path[1:].split("/")]


def apply_json_patch(doc: dict[str, Any], ops: list[dict[str, Any]], expected_sha: str = "") -> dict[str, Any]:
    if expected_sha and compute_semantic_hash(doc) != expected_sha:
        return {"ok": False, "error": "SHA-256 mismatch (document changed on disk)"}
    tested_paths: set[str] = set()
    work = copy.deepcopy(doc)
    for op_raw in ops:
        if not isinstance(op_raw, dict):
            return {"ok": False, "error": "patch op must be Object"}
        op = str(op_raw.get("op", ""))
        path = str(op_raw.get("path", ""))
        parts = _ptr_parts(path)
        if not parts:
            return {"ok": False, "error": f"invalid JSON pointer: {path}"}
        for seg in parts[:-1]:
            if seg in ("transitionOrder", "bodyOrder", "children"):
                return {"ok": False, "error": f"order array '{seg}' requires whole-array test+replace, index patch forbidden"}
        cur: Any = work
        ok_res = True
        for seg in parts[:-1]:
            if isinstance(cur, dict) and seg in cur:
                cur = cur[seg]
            elif isinstance(cur, list) and seg.isdigit() and 0 <= int(seg) < len(cur):
                cur = cur[int(seg)]
            else:
                ok_res = False
                break
        if not ok_res or not isinstance(cur, dict):
            return {"ok": False, "error": f"unresolvable path: {path}"}
        leaf = parts[-1]
        if op == "test":
            if leaf not in cur or json.dumps(cur[leaf], sort_keys=True) != json.dumps(op_raw.get("value"), sort_keys=True):
                return {"ok": False, "error": f"patch test precondition failed at {path}"}
            tested_paths.add(path)
        elif op == "replace":
            if path not in tested_paths:
                return {"ok": False, "error": f"replace requires preceding 'test' on {path}"}
            if leaf not in cur:
                return {"ok": False, "error": f"replace target missing at {path}"}
            cur[leaf] = copy.deepcopy(op_raw.get("value"))
        elif op == "add":
            cur[leaf] = copy.deepcopy(op_raw.get("value"))
        elif op == "remove":
            if path not in tested_paths:
                return {"ok": False, "error": f"remove requires preceding 'test' on {path}"}
            if leaf not in cur:
                return {"ok": False, "error": f"remove target missing at {path}"}
            del cur[leaf]
        else:
            return {"ok": False, "error": f"unsupported patch op: {op}"}
    return {"ok": True, "doc": work, "sha256": compute_semantic_hash(work)}


# ---------------------------------------------------------------------------
# 4. .locks/ Lease Manager (Exact Parity w/ addons/motion_studio/document_sync.gd)
# ---------------------------------------------------------------------------

def _sanitize_file_name(file_name: str) -> str:
    clean = file_name.strip().replace("\\", "/")
    if not clean or ".." in clean:
        return ""
    return clean.rsplit("/", 1)[-1]


class LockManager:
    def __init__(self, root: Path):
        self.root = root
        self.locks_dir = root / "Maps" / "History" / ".locks"

    @staticmethod
    def now_ms() -> int:
        return int(time.time() * 1000.0)

    def _lock_path(self, clean: str) -> Path:
        return self.locks_dir / f"{clean}.lock"

    def _seq_path(self, clean: str) -> Path:
        return self.locks_dir / f"{clean}.seq"

    def _req_path(self, clean: str) -> Path:
        return self.locks_dir / f"{clean}.req.json"

    def _read_seq(self, clean: str) -> int:
        sp = self._seq_path(clean)
        if not sp.exists():
            return 0
        try:
            return int(sp.read_text(encoding="utf-8").strip())
        except ValueError:
            return 0

    def _bump_seq(self, clean: str, min_prev: int = 0) -> int:
        self.locks_dir.mkdir(parents=True, exist_ok=True)
        nxt = max(self._read_seq(clean), min_prev) + 1
        self._atomic_write_text(self._seq_path(clean), str(nxt))
        return nxt

    @staticmethod
    def _atomic_write_text(path: Path, text: str) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_name(f".{path.name}.tmp.{os.getpid()}.{time.monotonic_ns()}")
        with open(tmp, "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        os.replace(tmp, path)

    @staticmethod
    def is_lock_expired(lock: dict[str, Any], ts: int) -> tuple[bool, str]:
        if not lock:
            return True, "empty"
        hb = int(lock.get("heartbeat_ms", 0))
        if hb > 0 and (ts - hb) > HEARTBEAT_TTL_MS:
            return True, "heartbeat_timeout"
        if bool(lock.get("idle_auto_release", False)):
            idle_ms = int(lock.get("idle_timeout_ms", 0))
            last_act = int(lock.get("last_activity_ms", lock.get("acquired_at_ms", 0)))
            if idle_ms > 0 and last_act > 0 and (ts - last_act) >= idle_ms:
                return True, "idle_timeout"
        return False, ""

    def get_lock_status(self, file_name: str, now_ms: int | None = None) -> dict[str, Any]:
        clean = _sanitize_file_name(file_name)
        ts = self.now_ms() if now_ms is None else now_ms
        if not clean:
            return {"locked": False, "file": "", "lock": {}}
        lp = self._lock_path(clean)
        if not lp.exists():
            return {"locked": False, "file": clean, "fencing_token": self._read_seq(clean), "expired": False, "lock": {}}
        try:
            lock = json.loads(lp.read_text(encoding="utf-8"))
        except Exception:
            lock = {}
        if not isinstance(lock, dict) or not lock:
            return {"locked": False, "file": clean, "fencing_token": self._read_seq(clean), "expired": False, "lock": {}}
        expired, reason = self.is_lock_expired(lock, ts)
        if expired:
            lp.unlink(missing_ok=True)
            self._req_path(clean).unlink(missing_ok=True)
            return {"locked": False, "file": clean, "expired": True, "release_reason": reason, "lock": {}}
        return {"locked": True, "file": clean, "fencing_token": int(lock.get("fencing_token", 0)), "expired": False, "lock": lock}

    def acquire_lease(self, file_name: str, owner_id: str, owner_name: str = "MotionCLI", force_steal: bool = False) -> dict[str, Any]:
        clean = _sanitize_file_name(file_name)
        if not clean or not owner_id:
            return {"ok": False, "error_code": "INVALID_ARGS"}
        ts = self.now_ms()
        st = self.get_lock_status(clean, ts)
        cur = st.get("lock", {})
        prev_tok = int(st.get("fencing_token", 0))
        if cur:
            cur_owner = str(cur.get("owner_id", ""))
            if cur_owner == owner_id:
                cur["last_activity_ms"] = ts
                cur["heartbeat_ms"] = ts
                self._atomic_write_text(self._lock_path(clean), json.dumps(cur, indent=2, ensure_ascii=False))
                return {"ok": True, "lock": cur, "fencing_token": int(cur.get("fencing_token", 1)), "stolen": False}
            if not force_steal:
                return {
                    "ok": False,
                    "error_code": "LOCKED_BY_STUDIO",
                    "file": clean,
                    "lock": cur,
                    "fencing_token": int(cur.get("fencing_token", 0)),
                }
            prev_tok = max(prev_tok, int(cur.get("fencing_token", 0)))
        tok = self._bump_seq(clean, prev_tok)
        lease = {
            "file": clean,
            "owner_id": owner_id,
            "owner_name": owner_name,
            "pid": os.getpid(),
            "fencing_token": tok,
            "acquired_at_ms": ts,
            "last_activity_ms": ts,
            "heartbeat_ms": ts,
            "idle_auto_release": True,
            "idle_timeout_sec": 300.0,
            "idle_timeout_ms": 300_000,
        }
        self._atomic_write_text(self._lock_path(clean), json.dumps(lease, indent=2, ensure_ascii=False))
        return {"ok": True, "lock": lease, "fencing_token": tok, "stolen": bool(cur)}

    def release_lease(self, file_name: str, owner_id: str) -> dict[str, Any]:
        clean = _sanitize_file_name(file_name)
        lp = self._lock_path(clean)
        if not lp.exists():
            return {"ok": True, "already_released": True}
        try:
            cur = json.loads(lp.read_text(encoding="utf-8"))
        except Exception:
            cur = {}
        if cur and owner_id and str(cur.get("owner_id", "")) != owner_id:
            return {"ok": False, "error_code": "NOT_OWNER", "lock": cur}
        lp.unlink(missing_ok=True)
        return {"ok": True, "released": True, "file": clean}

    def request_unlock(self, file_name: str, requester_id: str, requester_name: str, reason: str = "") -> dict[str, Any]:
        clean = _sanitize_file_name(file_name)
        ts = self.now_ms()
        st = self.get_lock_status(clean, ts)
        if not st.get("locked"):
            return {"ok": False, "error_code": "NOT_LOCKED"}
        req = {
            "request_id": f"req_{ts}_{os.getpid()}",
            "file": clean,
            "requester_id": requester_id,
            "requester_name": requester_name,
            "target_owner_id": str(st["lock"].get("owner_id", "")),
            "reason": reason or "CLI edit requested",
            "created_at_ms": ts,
        }
        self._atomic_write_text(self._req_path(clean), json.dumps(req, indent=2, ensure_ascii=False))
        return {"ok": True, "request": req}


# ---------------------------------------------------------------------------
# 5. M6=B Dual v3 + v6 History Synchronizer (v6 -> Maps/History/<Stem>.json)
# ---------------------------------------------------------------------------

def _default_style() -> dict[str, Any]:
    return {
        "label": "MotionStudio",
        "color": "65ffcf",
        "seconds": 1.6,
        "tips": {
            "rig": "가져온 물리 리그를 현재 캐릭터에 연결합니다.",
            "section": "프로젝트에 등록한 3D 장면을 배치합니다.",
            "graph": "상태와 전이를 편집합니다.",
            "event": "이벤트 전이를 요청합니다.",
            "floor": "충돌 가능한 평면을 추가합니다.",
            "lighting": "장면 조명을 추가합니다.",
            "character": "선택한 리그와 스킨을 배치합니다.",
            "bind": "선택한 클립을 동작에 연결합니다.",
            "camera": "추적 카메라를 추가합니다.",
            "speed": "달리기 속도를 변경합니다.",
            "save": "맵 저장 단계입니다. 재생 중에는 파일을 쓰지 않습니다.",
            "play": "시뮬레이션을 시작합니다.",
            "input": "캐릭터를 조작합니다.",
            "orbit": "카메라를 회전합니다.",
            "zoom": "카메라 거리를 바꿉니다.",
            "stop": "편집 위치로 돌아갑니다.",
        },
    }


def _step(tool: str, args: dict[str, Any]) -> dict[str, Any]:
    return {"tool": tool, "arguments": args, "source": "MCP", "delay": 0.0}


def sync_v6_to_v3_history(existing_v3: dict[str, Any] | None, char_doc: dict[str, Any], st_doc: dict[str, Any], layout_doc: dict[str, Any] | None) -> dict[str, Any]:
    """Rebuilds a deterministic v3 history document synchronized with v6 ST + Character + Layout."""
    base = copy.deepcopy(existing_v3) if isinstance(existing_v3, dict) else {"version": 3, "steps": [], "position": 0, "style": _default_style()}
    preamble: list[dict[str, Any]] = []
    for s in base.get("steps", []):
        tool = str(s.get("tool", ""))
        args = s.get("arguments", {}) if isinstance(s.get("arguments"), dict) else {}
        if tool == "map_graph" and args.get("op") == "clear":
            break
        if tool in ("map_floor", "map_lighting", "map_camera", "map_section", "map_character", "map_rig", "map_speed"):
            preamble.append(copy.deepcopy(s))

    if not preamble:
        asset = str(char_doc.get("asset", "Hero"))
        preamble = [
            _step("map_floor", {}),
            _step("map_lighting", {}),
            _step("map_camera", {}),
            _step("map_character", {"asset": asset}),
        ]
        if float(char_doc.get("runSpeed", -1.0) or -1.0) > 0.0:
            preamble.append(_step("map_speed", {"value": float(char_doc["runSpeed"])}))

    steps: list[dict[str, Any]] = list(preamble)
    steps.append(_step("map_graph", {"op": "clear"}))

    if isinstance(char_doc.get("controls"), dict) and isinstance(char_doc.get("settings"), dict):
        steps.append(_step("map_graph", {"op": "controls", "keys": char_doc["controls"], "settings": char_doc["settings"]}))
    if isinstance(char_doc.get("bones"), dict) and char_doc["bones"]:
        steps.append(_step("map_graph", {"op": "bones", "mapping": char_doc["bones"]}))

    # SM-level config
    sm_cfg: dict[str, Any] = {"op": "sm_config", "start_mode": str(st_doc.get("startMode", "default"))}
    if st_doc.get("syncVar"):
        sm_cfg["sync_var"] = str(st_doc["syncVar"])
    if st_doc.get("returnPrevEvent"):
        sm_cfg["return_prev_event"] = str(st_doc["returnPrevEvent"])
    if st_doc.get("randomTransEvent"):
        sm_cfg["random_trans_event"] = str(st_doc["randomTransEvent"])
    if st_doc.get("firstPerson"):
        sm_cfg["first_person"] = True
    if len(sm_cfg) > 2 or sm_cfg["start_mode"] != "default":
        steps.append(_step("map_graph", sm_cfg))

    sc_dict = st_doc.get("script") if isinstance(st_doc.get("script"), dict) else None
    sc_path = str(char_doc.get("script") or (sc_dict.get("path") if sc_dict else "") or "")
    if sc_path:
        steps.append(_step("map_graph", {"op": "script_config", "path": sc_path, "enabled": bool(sc_dict.get("enabled", True) if sc_dict else True)}))

    # Variables (inputs + varsDict defaults)
    vars_dict = st_doc.get("varsDict") if isinstance(st_doc.get("varsDict"), dict) else {}
    for vid, vtype in (st_doc.get("inputs") or {}).items():
        vtype_s = str(vtype)
        default_v = 0.0 if vtype_s == "float" else (0 if vtype_s == "int" else False)
        val = vars_dict.get(vid, default_v)
        steps.append(_step("map_graph", {"op": "variable", "id": vid, "name": vid, "type": vtype_s, "value": val}))

    # States & Bindings
    lay_nodes = (layout_doc or {}).get("nodes", {}) if isinstance(layout_doc, dict) else {}
    bindings = char_doc.get("bindings", {}) if isinstance(char_doc.get("bindings"), dict) else {}
    states = st_doc.get("states", {})
    for sid in sorted(states.keys()):
        st = states[sid]
        coord = lay_nodes.get(sid, {"x": 80.0, "y": 100.0})
        steps.append(_step("map_graph", {
            "op": "state", "id": sid, "name": str(st.get("name", sid)),
            "x": float(coord.get("x", 0.0)), "y": float(coord.get("y", 0.0)),
        }))
        pb = st.get("playback")
        if isinstance(pb, dict) and pb:
            pb_args = {"op": "playback", "id": sid, "loop": bool(pb.get("loop", True)), "speed": float(pb.get("speed", 0.0)), "launch": float(pb.get("launch", 0.0))}
            if "clip_speed" in pb:
                pb_args["clip_speed"] = float(pb["clip_speed"])
            if pb.get("speed_var"):
                pb_args["speed_var"] = str(pb["speed_var"])
            if pb.get("mirror"):
                pb_args["mirror"] = True
            steps.append(_step("map_graph", pb_args))
        phy = st.get("physics")
        if isinstance(phy, dict) and phy:
            phy_args = {"op": "physics", "id": sid, "mode": str(phy.get("mode", "motion")), "gravity": float(phy.get("gravity", 20.0)), "speed": float(phy.get("speed", 4.0)), "launch": float(phy.get("launch", 0.0))}
            for opt_k in ("ccd", "friction", "drive", "damping"):
                if opt_k in phy:
                    phy_args[opt_k] = phy[opt_k]
            steps.append(_step("map_graph", phy_args))
        if st.get("group") or st.get("behaviorRef"):
            sg = {"op": "state_group", "id": sid, "group": str(st.get("group", ""))}
            if st.get("behaviorRef"):
                sg["behavior_ref"] = str(st["behaviorRef"])
            steps.append(_step("map_graph", sg))
        if st.get("scriptHooks"):
            sh = {"op": "state_script", "id": sid}
            for hk, hv in st["scriptHooks"].items():
                sh[hk] = hv
            steps.append(_step("map_graph", sh))
        if st.get("onEnterSet") or st.get("onExitSet"):
            sa = {"op": "state_actions", "id": sid}
            if st.get("onEnterSet"):
                sa["on_enter_set"] = st["onEnterSet"]
            if st.get("onExitSet"):
                sa["on_exit_set"] = st["onExitSet"]
            steps.append(_step("map_graph", sa))
        if st.get("enterEvent") or st.get("exitEvent"):
            steps.append(_step("map_graph", {"op": "state_notify", "id": sid, "enter_event": str(st.get("enterEvent", "")), "exit_event": str(st.get("exitEvent", ""))}))
        if st.get("triggers"):
            steps.append(_step("map_graph", {"op": "triggers", "id": sid, "items": st["triggers"]}))
        if sid in bindings and isinstance(bindings[sid], str) and bindings[sid]:
            steps.append(_step("map_bind", {"slot": sid, "clip": bindings[sid]}))

    # Start state
    if st_doc.get("initial"):
        steps.append(_step("map_graph", {"op": "start", "id": str(st_doc["initial"])}))

    # Transitions in exact transitionOrder
    trans = st_doc.get("transitions", {})
    for tid in st_doc.get("transitionOrder", []):
        t = trans.get(tid)
        if not isinstance(t, dict):
            continue
        lk: dict[str, Any] = {
            "op": "link",
            "id": tid,
            "from": str(t.get("from", "")),
            "to": str(t.get("to", "")),
            "when": str(t.get("when", "always")),
            "priority": int(t.get("priority", 0)),
            "blend": _norm_number(float(t.get("blendMs", 150)) / 1000.0),
            "value": float(t.get("value", 0.0)),
        }
        if t.get("key") and lk["when"] == "event" and t["key"] in VALID_KEYS:
            lk["key"] = str(t["key"])
        if t.get("selfMode") and t["selfMode"] in SAFE_MODES:
            lk["self_mode"] = str(t["selfMode"])
        if t.get("triggerEnterMs"):
            lk["trigger_enter"] = _norm_number(float(t["triggerEnterMs"]) / 1000.0)
        if t.get("triggerExitMs"):
            lk["trigger_exit"] = _norm_number(float(t["triggerExitMs"]) / 1000.0)
        if t.get("eventName"):
            lk["event_name"] = str(t["eventName"])
        if t.get("transitionClip"):
            lk["transition_clip"] = str(t["transitionClip"])
        if t.get("allowSelf"):
            lk["allow_self"] = True
        steps.append(_step("map_graph", lk))

    return {
        "version": 3,
        "steps": steps,
        "position": len(steps),
        "style": base.get("style", _default_style()),
    }


# ---------------------------------------------------------------------------
# 6. Project Classification, Mermaid Export & Live TCP Notify
# ---------------------------------------------------------------------------

def classify_project(stem: str) -> str:
    if stem.startswith("AA_"):
        return "AnimatedAttachments"
    if stem.startswith("AB_"):
        return "AnimationBundles"
    if stem.startswith("AS_"):
        return "AnimationSets"
    if stem == "Hero" or stem.startswith("Hero_"):
        return "Hero"
    if stem.startswith("Layering_"):
        return "Layering"
    if stem == "Ninja" or stem.startswith("Ninja_"):
        return "Ninja"
    if stem.startswith("Orcs_"):
        return "Orcs"
    if stem.startswith("Retargeting_"):
        return "Retargeting"
    if stem.startswith("SiegeFiend_"):
        return "SiegeFiend"
    if stem == "Soldier" or stem.startswith("Soldier_"):
        return "Soldier"
    return "RallyOn"


def notify_studio_tcp(root: Path, method_name: str, args: dict[str, Any] | None = None) -> dict[str, Any]:
    key_file = root / ".local-assets" / "map-mcp.key"
    if not key_file.exists():
        return {"connected": False, "skipped": True}
    payload = {"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {"name": method_name, "arguments": args or {}}, "token": key_file.read_text(encoding="utf-8")}
    wire = json.dumps(payload, ensure_ascii=False).encode("utf-8") + b"\n"
    try:
        with socket.create_connection(("127.0.0.1", MCP_PORT), timeout=2.5) as sock:
            sock.sendall(wire)
            with sock.makefile("rb") as rep:
                raw = rep.readline(4 * 1024 * 1024)
                msg = json.loads(raw)
                return {"connected": True, "reply": json.loads(msg["result"]["content"][0]["text"])}
    except OSError as exc:
        return {"connected": False, "error": str(exc)}


# ---------------------------------------------------------------------------
# 7. High-Level MotionProject & CharacterHandle (Code Mode First-Class API)
# ---------------------------------------------------------------------------

class CharacterHandle:
    def __init__(self, project: "MotionProject", stem: str):
        self.project = project
        self.stem = stem
        self.char_path = project.root / "Content" / "Characters" / f"{stem}.character.json"
        self.st_path = project.root / "Content" / "StateMachines" / f"{stem}.st.json"
        self.layout_path = project.root / "Content" / "Layouts" / f"{stem}.layout.json"
        self.behavior_path = project.root / "Content" / "Behaviors" / f"{stem}.behavior.json"
        self.v3_path = project.root / "Maps" / "History" / f"{stem}.json"

        self.char_raw = self.char_path.read_bytes()
        self.st_raw = self.st_path.read_bytes()
        cr = validate_raw_bytes(self.char_raw)
        sr = validate_raw_bytes(self.st_raw)
        if not cr["ok"]:
            raise ValueError(f"{self.char_path.name}: {cr['error']}")
        if not sr["ok"]:
            raise ValueError(f"{self.st_path.name}: {sr['error']}")
        self.char_doc: dict[str, Any] = cr["data"]
        self.st_doc: dict[str, Any] = sr["data"]
        self._layout_doc: dict[str, Any] | None = None
        self._staged_interchange: dict[str, Any] | None = None
        self.dirty_st = False
        self.dirty_char = False
        self.dirty_layout = False
        self.dirty_behavior = False

    @property
    def layout_doc(self) -> dict[str, Any]:
        if self._layout_doc is None:
            if self.layout_path.exists():
                lr = validate_raw_bytes(self.layout_path.read_bytes())
                self._layout_doc = lr["data"] if lr["ok"] else {"format": FORMAT_ID, "kind": "Layout", "version": 1, "graphId": self.st_doc.get("id", ""), "nodes": {}}
            else:
                self._layout_doc = {"format": FORMAT_ID, "kind": "Layout", "version": 1, "graphId": self.st_doc.get("id", ""), "nodes": {}}
        return self._layout_doc

    @layout_doc.setter
    def layout_doc(self, value: dict[str, Any]) -> None:
        self._layout_doc = value

    @property
    def orig_st_sha(self) -> str:
        return compute_sha256_bytes(self.st_raw)

    @property
    def v3_raw(self) -> bytes:
        return self.v3_path.read_bytes() if self.v3_path.exists() else b""

    @property
    def project_name(self) -> str:
        return classify_project(self.stem)

    @property
    def asset(self) -> str:
        return str(self.char_doc.get("asset", ""))

    @property
    def states(self) -> dict[str, Any]:
        return self.st_doc.get("states", {})

    @property
    def transitions(self) -> dict[str, Any]:
        return self.st_doc.get("transitions", {})

    @property
    def transition_order(self) -> list[str]:
        return list(self.st_doc.get("transitionOrder", []))

    @property
    def semantic_hash(self) -> str:
        return compute_semantic_hash(self.st_doc)

    def has_state(self, state_id: str) -> bool:
        return state_id in self.st_doc.get("states", {})

    def add_state(self, state_id: str, clip: str = "", name: str = "", mode: str = "", x: float | None = None, y: float | None = None) -> "CharacterHandle":
        st_dict = self.st_doc.setdefault("states", {})
        if state_id in st_dict:
            raise ValueError(f"{self.stem}: state '{state_id}' already exists")
        node: dict[str, Any] = {"name": name or state_id}
        if clip:
            node["clip"] = clip
            self.char_doc.setdefault("bindings", {})[state_id] = clip
            self.dirty_char = True
        if mode:
            node["mode"] = mode
        st_dict[state_id] = node
        self.dirty_st = True
        if x is not None or y is not None:
            self.layout_doc.setdefault("nodes", {})[state_id] = {"x": float(x or 0.0), "y": float(y or 0.0)}
            self.dirty_layout = True
        elif state_id not in self.layout_doc.get("nodes", {}):
            self.layout_doc.setdefault("nodes", {})[state_id] = {"x": 240.0, "y": 120.0}
            self.dirty_layout = True
        return self

    def remove_state(self, state_id: str) -> "CharacterHandle":
        states = self.st_doc.get("states", {})
        if state_id not in states:
            raise ValueError(f"{self.stem}: state '{state_id}' not found")
        if self.st_doc.get("initial") == state_id:
            raise ValueError(f"{self.stem}: cannot remove initial state '{state_id}'")
        del states[state_id]
        to_del = [tid for tid, t in self.st_doc.get("transitions", {}).items() if t.get("from") == state_id or t.get("to") == state_id]
        for tid in to_del:
            del self.st_doc["transitions"][tid]
        self.st_doc["transitionOrder"] = [tid for tid in self.st_doc.get("transitionOrder", []) if tid not in to_del]
        if state_id in self.char_doc.get("bindings", {}):
            del self.char_doc["bindings"][state_id]
            self.dirty_char = True
        if state_id in self.layout_doc.get("nodes", {}):
            del self.layout_doc["nodes"][state_id]
            self.dirty_layout = True
        self.dirty_st = True
        return self

    def add_transition(self, from_state: str, to_state: str, *, edge_id: str = "", when: str = "always", event_name: str = "", priority: int = 10, blend_ms: int = 150, value: float = 0.0) -> str:
        tid = edge_id or f"{from_state}To{to_state}"
        idx = 2
        while tid in self.st_doc.get("transitions", {}):
            tid = f"{from_state}To{to_state}_{idx}"
            idx += 1
        t_obj: dict[str, Any] = {
            "from": from_state,
            "to": to_state,
            "when": when,
            "priority": int(priority),
            "blendMs": int(blend_ms),
        }
        if event_name:
            t_obj["eventName"] = event_name
        if abs(float(value)) > 1e-6:
            t_obj["value"] = float(value)
        self.st_doc.setdefault("transitions", {})[tid] = t_obj
        self.st_doc.setdefault("transitionOrder", []).append(tid)
        self.dirty_st = True
        return tid

    def remove_transition(self, edge_id: str) -> "CharacterHandle":
        trans = self.st_doc.get("transitions", {})
        if edge_id not in trans:
            raise ValueError(f"{self.stem}: transition '{edge_id}' not found")
        del trans[edge_id]
        self.st_doc["transitionOrder"] = [x for x in self.st_doc.get("transitionOrder", []) if x != edge_id]
        self.dirty_st = True
        return self

    def patch_st(self, ops: list[dict[str, Any]], expected_semantic_hash: str = "") -> dict[str, Any]:
        res = apply_json_patch(self.st_doc, ops, expected_semantic_hash or self.semantic_hash)
        if not res["ok"]:
            raise ValueError(res["error"])
        self.st_doc = res["doc"]
        self.dirty_st = True
        return res

    def validate(self, contract: bool = True, ragdoll_ids: set[str] | None = None) -> dict[str, Any]:
        vst = validate_st(self.st_doc)
        vc = validate_character(self.char_doc, {str(self.st_doc.get("id", ""))}, ragdoll_ids)
        sc_errs = validate_script_contract(self.st_doc, str(self.char_doc.get("script", "")), self.project.root, self.char_doc) if contract else []
        ok = vst["ok"] and vc["ok"] and not sc_errs
        return {
            "id": self.stem,
            "ok": ok,
            "syntax_errors": vst["syntax_errors"] + vc["syntax_errors"],
            "semantic_errors": vst["semantic_errors"] + vc["semantic_errors"],
            "contract_errors": sc_errs,
            "warnings": vst["warnings"],
        }

    def summary(self) -> dict[str, Any]:
        script = str(self.char_doc.get("script") or (self.st_doc.get("script", {}) if isinstance(self.st_doc.get("script"), dict) else {}).get("path", ""))
        lk_v6 = self.project.locks.get_lock_status(f"{self.stem}.character.json")
        lk_v3 = self.project.locks.get_lock_status(f"{self.stem}.json")
        return {
            "stem": self.stem,
            "id": self.char_doc.get("id", ""),
            "st_id": self.st_doc.get("id", ""),
            "project": self.project_name,
            "asset": self.asset,
            "initial": self.st_doc.get("initial", ""),
            "state_count": len(self.states),
            "transition_count": len(self.transitions),
            "states": sorted(self.states.keys()),
            "script": script,
            "semantic_hash": self.semantic_hash,
            "locked": bool(lk_v6.get("locked") or lk_v3.get("locked")),
        }

    def to_mermaid(self) -> str:
        lines = ["stateDiagram-v2"]
        init_id = str(self.st_doc.get("initial", ""))
        if init_id:
            lines.append(f"    [*] --> {init_id}")
        trans = self.transitions
        for tid in self.transition_order:
            t = trans.get(tid)
            if not isinstance(t, dict) or t.get("disabled"):
                continue
            f_s = "[*]" if t.get("from") == "*" else str(t.get("from", ""))
            t_s = str(t.get("to", ""))
            lbl = t.get("eventName") or t.get("when", "")
            lines.append(f"    {f_s} --> {t_s}: {tid} ({lbl}, p={t.get('priority', 0)})")
        return "\n".join(lines)

    def space(self) -> dict[str, Any]:
        """Resolve character behavior root `interchange` into {project, import, export}, inheriting Content/graph.behavior.json."""
        default_sp = self.project.space()["project"]
        if self._staged_interchange is not None:
            return resolve_interchange(self._staged_interchange, default_space=default_sp)
        br = load_behavior_root(self.project.root, stem=self.stem)
        if br["ok"] and isinstance(br.get("interchange"), dict):
            return resolve_interchange(br["interchange"], default_space=default_sp)
        return resolve_interchange({}, default_space=default_sp)

    def set_space(self, config: str | dict[str, Any]) -> dict[str, Any]:
        """Stage `Content/Behaviors/<stem>.behavior.json` interchange settings (leaves ST semantic_hash unchanged)."""
        cur = self.space()
        if isinstance(config, str):
            key = config.strip().lower()
            if key not in ("unreal", "godot"):
                return make_envelope(
                    ok=False, code="VALIDATION_FAILED", message=f"unknown space preset: {config!r}",
                    project=self.project.root.name, document_id=self.stem, diagnostics=[f"unknown space preset: {config!r}"],
                    extra={"error_code": "VALIDATION_FAILED", "changed": False},
                )
            ic: dict[str, Any] = copy.deepcopy(SPACE_PRESETS[key])
        elif isinstance(config, dict):
            ic = copy.deepcopy(config)
        else:
            return make_envelope(
                ok=False, code="VALIDATION_FAILED", message="space config must be object or preset string",
                project=self.project.root.name, document_id=self.stem, extra={"error_code": "VALIDATION_FAILED", "changed": False},
            )
        errs = validate_interchange_block(ic)
        if errs:
            return make_envelope(
                ok=False, code="VALIDATION_FAILED", message="; ".join(errs),
                project=self.project.root.name, document_id=self.stem, diagnostics=errs,
                extra={"error_code": "VALIDATION_FAILED", "changed": False},
            )
        resolved = resolve_interchange(ic, default_space=self.project.space()["project"])
        changed = resolved != cur or not self.behavior_path.exists()
        self._staged_interchange = ic
        self.dirty_behavior = True
        return make_envelope(
            ok=True, code="OK", message="character behavior space staged",
            project=self.project.root.name, document_id=self.stem, profile=self.project.profile,
            extra={"space": resolved, "changed": changed, "semantic_hash": self.semantic_hash},
        )

    def convert(
        self,
        direction_or_kind: str | dict[str, Any],
        value: Any = None,
        *,
        from_space: str | dict[str, Any] | None = None,
        to_space: str | dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        if isinstance(direction_or_kind, str) and direction_or_kind.strip().lower() in ("import", "export"):
            direction = direction_or_kind.strip().lower()
            if not isinstance(value, dict) or not value:
                return make_envelope(
                    ok=False, code="VALIDATION_FAILED", message="values must be a non-empty object for direction convert",
                    project=self.project.root.name, document_id=self.stem, extra={"error_code": "VALIDATION_FAILED"},
                )
            ep = self.space()[direction]
            res = convert_space_values(value, from_space=ep["source"], to_space=ep["target"], root=self.project.root)
            if res.get("ok"):
                self.project._conversions.append({"direction": direction, "document_id": self.stem, "converted": res["converted"]})
            return res
        res = convert_space_values(
            direction_or_kind,
            value,
            from_space=self.space()["project"] if from_space is None else from_space,
            to_space=to_space,
            root=self.project.root,
        )
        if res.get("ok"):
            self.project._conversions.append({"kind": str(direction_or_kind), "document_id": self.stem, "converted": res["converted"]})
        return res


def _atomic_replace(src: Path, dst: Path) -> None:
    """Atomic rename with brief retry against transient Windows Defender/indexer locks."""
    for attempt in range(5):
        try:
            os.replace(src, dst)
            return
        except PermissionError:
            if attempt >= 4:
                raise
            time.sleep(0.005 * (attempt + 1))


def _rollback_dir(root: Path) -> Path:
    return root / "Maps" / "History" / ".rollback"


def _safe_resolve_under_root(root: Path, rel_path: str) -> Path:
    root_res = root.resolve()
    cand = Path(rel_path)
    if cand.is_absolute() or ".." in cand.parts:
        raise ValueError(f"Path escapes root: {rel_path}")
    resolved = (root_res / cand).resolve()
    try:
        resolved.relative_to(root_res)
    except ValueError as exc:
        raise ValueError(f"Symlink/path escapes root: {rel_path}") from exc
    return resolved


def compute_preview_digest(
    project: str,
    document_id: str,
    base_revision: str,
    semantic_hash: str,
    diff: list[dict[str, Any]],
) -> str:
    payload = {
        "project": str(project),
        "document_id": str(document_id),
        "base_revision": str(base_revision),
        "semantic_hash": str(semantic_hash),
        "diff": diff,
    }
    return compute_sha256_bytes(stringify_canonical(payload).encode("utf-8"))


def recover_rollback(root: Path | str | None = None, name: str = "", *, apply: bool = False) -> dict[str, Any]:
    mroot = (Path(root) if root else default_motion_root()).resolve()
    rb_dir = _rollback_dir(mroot)
    clean_name = name.replace(".rollback.json", "").replace(".character.json", "").replace(".json", "").strip() if name else ""
    if not rb_dir.exists():
        return make_envelope(
            ok=True, code="OK", message="no pending rollback journals",
            project=mroot.name, document_id=clean_name, extra={"pending": [], "recovered": []},
        )
    if clean_name:
        target_files = [rb_dir / f"{clean_name}.rollback.json"] if (rb_dir / f"{clean_name}.rollback.json").exists() else []
    else:
        target_files = sorted(rb_dir.glob("*.rollback.json"))

    if not target_files:
        return make_envelope(
            ok=True, code="OK", message="no matching rollback journals",
            project=mroot.name, document_id=clean_name, extra={"pending": [], "recovered": []},
        )

    pending_info = [{"stem": fp.name[:-len(".rollback.json")], "journal": str(fp.relative_to(mroot)).replace("\\", "/")} for fp in target_files]
    if not apply:
        return make_envelope(
            ok=False, code="RECOVERY_REQUIRED",
            message=f"{len(pending_info)} incomplete rollback journal(s) found",
            project=mroot.name, document_id=",".join(p["stem"] for p in pending_info),
            extra={"error_code": "RECOVERY_REQUIRED", "pending": pending_info, "recovered": []},
        )

    recovered: list[dict[str, Any]] = []
    try:
        for jpath in target_files:
            raw_j = validate_raw_bytes(jpath.read_bytes())
            if not raw_j["ok"] or not isinstance(raw_j["data"], dict):
                raise ValueError(f"Corrupt rollback journal: {jpath.name}")
            jdata = raw_j["data"]
            entries = jdata.get("files", [])
            if not isinstance(entries, list):
                raise ValueError(f"Invalid journal entries in {jpath.name}")
            restored_files: list[str] = []
            for entry in entries:
                rel = str(entry.get("path", ""))
                target = _safe_resolve_under_root(mroot, rel)
                existed = bool(entry.get("existed", True))
                exp_sha = str(entry.get("sha256", ""))
                if not existed:
                    target.unlink(missing_ok=True)
                else:
                    raw_orig = base64.b64decode(str(entry.get("data_b64", "")).encode("ascii"))
                    if exp_sha and compute_sha256_bytes(raw_orig) != exp_sha:
                        raise ValueError(f"Journal SHA mismatch for {rel}")
                    target.parent.mkdir(parents=True, exist_ok=True)
                    tmp = target.with_name(f".{target.name}.recover.{os.getpid()}.{time.monotonic_ns()}")
                    with open(tmp, "wb") as f:
                        f.write(raw_orig)
                    _atomic_replace(tmp, target)
                    if compute_sha256_bytes(target.read_bytes()) != exp_sha:
                        raise ValueError(f"Post-restore SHA mismatch for {rel}")
                restored_files.append(rel)
            jpath.unlink(missing_ok=True)
            recovered.append({"stem": str(jdata.get("stem", jpath.stem)), "restored_files": restored_files})
    except Exception as exc:
        return make_envelope(
            ok=False, code="RECOVERY_REQUIRED", message=str(exc),
            project=mroot.name, document_id=clean_name,
            extra={"error_code": "RECOVERY_REQUIRED", "pending": pending_info, "recovered": recovered},
        )

    return make_envelope(
        ok=True, code="COMMIT_ROLLED_BACK",
        message=f"recovered {len(recovered)} rollback journal(s)",
        project=mroot.name, document_id=",".join(r["stem"] for r in recovered),
        extra={"pending": [], "recovered": recovered},
    )


def _is_valid_ref_str(val: Any) -> bool:
    return isinstance(val, str) and bool(val.strip()) and val.strip() != "*"


def _is_int32(val: Any) -> bool:
    return type(val) is int and -2147483648 <= val <= 2147483647


def check_exchange_file(path: Path | str) -> dict[str, Any]:
    fp = Path(path).resolve()
    if not fp.exists():
        return make_envelope(
            ok=False, code="DOCUMENT_NOT_FOUND", message=f"Exchange file not found: {fp}",
            extra={"error_code": "DOCUMENT_NOT_FOUND", "canonical": False},
        )
    try:
        raw_bytes = fp.read_bytes()
    except OSError as exc:
        return make_envelope(
            ok=False, code="IO_ERROR", message=str(exc),
            diagnostics=[str(exc)],
            extra={"error_code": "IO_ERROR", "canonical": False},
        )
    vr = validate_raw_bytes(raw_bytes, strict_lf=True)
    if not vr["ok"] or not isinstance(vr["data"], dict):
        err = vr.get("error", "Exchange document must be strict LF UTF-8 JSON object")
        return make_envelope(
            ok=False, code="VALIDATION_FAILED", message=err,
            diagnostics=[err], extra={"error_code": "VALIDATION_FAILED", "canonical": False},
        )
    doc = vr["data"]
    diags: list[str] = []
    unsupported_diags: list[str] = []
    if doc.get("format") != "MotionFlow":
        diags.append(f"format must be 'MotionFlow', got {doc.get('format')!r}")
    if type(doc.get("version")) is not int or doc.get("version") != 1:
        diags.append(f"version must be 1, got {doc.get('version')!r}")
    prof = str(doc.get("profile", ""))
    if prof not in PROFILES:
        diags.append(f"unknown profile {prof!r}")
    kind = str(doc.get("kind", ""))
    if kind == "BT":
        unsupported_diags.append("kind 'BT' is unsupported in MotionFlow interchange v1")
    elif kind not in {"ST", "Character", "Ragdoll", "Layout"}:
        diags.append(f"unsupported exchange kind {kind!r}")
    doc_id_raw = doc.get("id")
    doc_id = doc_id_raw.strip() if isinstance(doc_id_raw, str) else ""
    if not doc_id:
        diags.append("id must be a non-empty string")
    data = doc.get("data")
    if not isinstance(data, dict):
        diags.append("data must be a JSON object")
    else:
        if "bt" in data or "behaviorTree" in data:
            unsupported_diags.append("BT payloads (data.bt / data.behaviorTree) are unsupported in interchange v1")
        allow_wildcard = bool(PROFILES.get(prof, {}).get("supports_wildcard_transitions", False))
        if kind == "ST":
            states = data.get("states")
            trans = data.get("transitions")
            order = data.get("transitionOrder")
            if not isinstance(states, dict) or len(states) == 0:
                diags.append("ST data.states must be a non-empty object")
            if not isinstance(trans, dict):
                diags.append("ST data.transitions must be an object")
            if not isinstance(order, list):
                diags.append("ST data.transitionOrder must be an array")
            if isinstance(states, dict):
                init_raw = data.get("initial")
                if not isinstance(init_raw, str) or not init_raw.strip():
                    diags.append("ST data.initial must be a non-empty string")
                elif init_raw not in states:
                    diags.append(f"ST data.initial '{init_raw}' missing from states")
                for sid, st_obj in states.items():
                    if not isinstance(st_obj, dict):
                        diags.append(f"ST state '{sid}' must be an object")
                        continue
                    for forbidden in ("x", "y", "editorLayout"):
                        if forbidden in st_obj:
                            diags.append(f"ST state '{sid}' must not contain layout field '{forbidden}'")
                if isinstance(trans, dict):
                    for tid, tr in trans.items():
                        if not isinstance(tr, dict):
                            diags.append(f"transition '{tid}' must be an object")
                            continue
                        fr = tr.get("from")
                        to = tr.get("to")
                        if not isinstance(fr, str) or not fr.strip():
                            diags.append(f"transition '{tid}' missing valid 'from'")
                        elif fr == "*":
                            if not allow_wildcard:
                                unsupported_diags.append(f"wildcard transition from='*' ('{tid}') is unsupported in profile '{prof}'")
                        elif fr not in states:
                            diags.append(f"transition '{tid}' unknown from='{fr}'")
                        if not isinstance(to, str) or not to.strip():
                            diags.append(f"transition '{tid}' missing valid 'to'")
                        elif to == "*":
                            diags.append(f"transition '{tid}' target 'to' cannot be '*'")
                        elif to not in states:
                            diags.append(f"transition '{tid}' unknown to='{to}'")
                        if "priority" in tr and not _is_int32(tr["priority"]):
                            diags.append(f"transition '{tid}' priority must be int32, got {tr['priority']!r}")
                    if isinstance(order, list):
                        seen_ord: set[str] = set()
                        for tid in order:
                            if not isinstance(tid, str) or tid not in trans:
                                diags.append(f"transitionOrder references missing '{tid}'")
                            elif tid in seen_ord:
                                diags.append(f"transitionOrder contains duplicate '{tid}'")
                            if isinstance(tid, str):
                                seen_ord.add(tid)
                        for tid in trans:
                            if tid not in seen_ord:
                                diags.append(f"transition '{tid}' missing from transitionOrder")
        elif kind == "Ragdoll":
            for req_field in ("skeleton", "origin", "anchor"):
                if not _is_valid_ref_str(data.get(req_field)):
                    diags.append(f"Ragdoll data.{req_field} must be a non-empty non-wildcard string")
            bodies = data.get("bodies")
            body_order = data.get("bodyOrder")
            if not isinstance(bodies, dict):
                diags.append("Ragdoll data.bodies must be an object")
            if not isinstance(body_order, list):
                diags.append("Ragdoll data.bodyOrder must be an array")
            if isinstance(bodies, dict) and isinstance(body_order, list):
                seen_b: set[str] = set()
                for bid in body_order:
                    if not isinstance(bid, str) or bid not in bodies:
                        diags.append(f"Ragdoll bodyOrder references missing '{bid}'")
                    elif bid in seen_b:
                        diags.append(f"Ragdoll bodyOrder contains duplicate '{bid}'")
                    if isinstance(bid, str):
                        seen_b.add(bid)
                for bid in bodies:
                    if bid not in seen_b:
                        diags.append(f"Ragdoll body '{bid}' missing from bodyOrder")
        elif kind == "Character":
            for req_field in ("skeleton", "st"):
                if not _is_valid_ref_str(data.get(req_field)):
                    diags.append(f"Character data.{req_field} must be a non-empty non-wildcard string")
        elif kind == "Layout":
            gid = data.get("graphId")
            if not _is_valid_ref_str(gid):
                diags.append("Layout data.graphId must be a non-empty non-wildcard string")
            nodes = data.get("nodes")
            if not isinstance(nodes, dict):
                diags.append("Layout data.nodes must be an object")
            else:
                for nid, nobj in nodes.items():
                    if not isinstance(nobj, dict):
                        diags.append(f"Layout node '{nid}' must be an object")
                        continue
                    if not _is_finite_number(nobj.get("x")) or not _is_finite_number(nobj.get("y")):
                        diags.append(f"Layout node '{nid}' must have finite numeric x and y")

    canonical_bytes = stringify_interchange(doc).encode("utf-8")
    is_canonical = raw_bytes == canonical_bytes
    full_canon_hash = compute_sha256_bytes(canonical_bytes)
    ich_hash = compute_interchange_hash(doc)["hash"]
    sem_hash: str | None = None if kind == "Layout" else full_canon_hash

    if unsupported_diags:
        all_diags = unsupported_diags + diags
        return make_envelope(
            ok=False, code="UNSUPPORTED_FEATURE", message="; ".join(all_diags),
            document_id=doc_id, profile=prof or "motionflow.interchange/1",
            diagnostics=all_diags,
            extra={
                "error_code": "UNSUPPORTED_FEATURE",
                "canonical": is_canonical,
                "kind": kind,
                "semantic_hash": sem_hash,
                "interchange_hash": ich_hash,
                "result_hash": full_canon_hash,
            },
        )

    if diags:
        return make_envelope(
            ok=False, code="VALIDATION_FAILED", message="; ".join(diags),
            document_id=doc_id, profile=prof or "motionflow.interchange/1",
            diagnostics=diags,
            extra={
                "error_code": "VALIDATION_FAILED",
                "canonical": is_canonical,
                "kind": kind,
                "semantic_hash": sem_hash,
                "interchange_hash": ich_hash,
                "result_hash": full_canon_hash,
            },
        )
    return make_envelope(
        ok=True, code="OK",
        message="exchange document valid" + (" (canonical)" if is_canonical else " (non-canonical formatting)"),
        document_id=doc_id, profile=prof,
        result_revision=(sem_hash or full_canon_hash)[:12],
        extra={
            "canonical": is_canonical,
            "kind": kind,
            "semantic_hash": sem_hash,
            "interchange_hash": ich_hash,
            "result_hash": full_canon_hash,
        },
    )


class MotionProject:
    def __init__(self, root: Path | None = None, *, dry_run: bool = True, force_steal: bool = False, sync_v3: bool = True, owner_id: str = "", profile: str = "godot.motionflow/1", _force_dry_run: bool = False):
        self.root = (root or default_motion_root()).resolve()
        self.dry_run = True if _force_dry_run else dry_run
        self._force_dry_run = _force_dry_run
        self.force_steal = force_steal
        self.sync_v3 = sync_v3
        self.profile = profile
        self.owner_id = owner_id or f"cli_{os.getpid()}_{time.monotonic_ns() % 100000}"
        self.locks = LockManager(self.root)
        self._handles: dict[str, CharacterHandle] = {}
        self._ragdoll_ids: set[str] | None = None
        self._behavior_interchange_staged: dict[str, Any] | None = None
        self._behavior_dirty: bool = False
        self._conversions: list[dict[str, Any]] = []

    @classmethod
    def open(cls, root: Path | str | None = None, *, dry_run: bool = True, force_steal: bool = False, sync_v3: bool = True, profile: str = "godot.motionflow/1") -> "MotionProject":
        p = Path(root).resolve() if root else default_motion_root()
        return cls(p, dry_run=dry_run, force_steal=force_steal, sync_v3=sync_v3, profile=profile)

    def __enter__(self) -> "MotionProject":
        return self

    def __exit__(self, exc_type, exc, tb) -> None:
        return None

    def _get_ragdoll_ids(self) -> set[str]:
        if self._ragdoll_ids is not None:
            return self._ragdoll_ids
        out: set[str] = set()
        rdir = self.root / "Content" / "Ragdolls"
        if rdir.exists():
            for rp in sorted(rdir.glob("*.ragdoll.json")):
                res = validate_raw_bytes(rp.read_bytes())
                if res["ok"] and isinstance(res["data"], dict):
                    out.add(str(res["data"].get("id", "")))
        self._ragdoll_ids = out
        return out

    def list_stems(self, project: str | None = None) -> list[str]:
        cdir = self.root / "Content" / "Characters"
        if not cdir.exists():
            return []
        stems = sorted(p.name[:-len(".character.json")] for p in cdir.glob("*.character.json"))
        if project:
            stems = [s for s in stems if classify_project(s).lower() == project.lower()]
        return stems

    def get(self, stem_or_id: str) -> CharacterHandle:
        clean = stem_or_id.replace(".character.json", "").replace(".st.json", "").replace(".json", "")
        if clean in self._handles:
            return self._handles[clean]
        cand = self.root / "Content" / "Characters" / f"{clean}.character.json"
        if not cand.exists():
            # Allow matching by id (char_*)
            for stem in self.list_stems():
                h = self.get(stem)
                if h.char_doc.get("id") == stem_or_id or h.st_doc.get("id") == stem_or_id:
                    return h
            raise FileNotFoundError(f"Unknown MotionFlow character: {stem_or_id}")
        h = CharacterHandle(self, clean)
        self._handles[clean] = h
        return h

    def find(self, *, project: str | None = None, has_state: str | None = None, has_script: bool | None = None) -> list[CharacterHandle]:
        out: list[CharacterHandle] = []
        for stem in self.list_stems(project=project):
            h = self.get(stem)
            if has_state and not h.has_state(has_state):
                continue
            sc = str(h.char_doc.get("script", ""))
            if has_script is True and not sc:
                continue
            if has_script is False and sc:
                continue
            out.append(h)
        return out

    def list_characters(self, project: str | None = None) -> list[dict[str, Any]]:
        return [self.get(s).summary() for s in self.list_stems(project=project)]

    def behavior_root(self, stem: str = "") -> dict[str, Any]:
        return load_behavior_root(self.root, stem=stem)

    def project_settings(self) -> dict[str, Any]:
        return load_project_settings(self.root)

    def space(self) -> dict[str, Any]:
        """Resolve unified `Content/graph.behavior.json` interchange into {project, import, export}."""
        if self._behavior_interchange_staged is not None:
            return resolve_interchange(self._behavior_interchange_staged, default_space=SPACE_PRESETS["godot"])
        br = load_behavior_root(self.root)
        if br["ok"] and isinstance(br.get("space"), dict):
            return copy.deepcopy(br["space"])
        return resolve_interchange({}, default_space=SPACE_PRESETS["godot"])

    def set_space(self, config: str | dict[str, Any]) -> dict[str, Any]:
        """Stage unified `Content/graph.behavior.json` interchange settings (committed via commit/apply)."""
        cur = self.space()
        if isinstance(config, str):
            key = config.strip().lower()
            if key not in ("unreal", "godot"):
                return make_envelope(
                    ok=False, code="VALIDATION_FAILED", message=f"unknown space preset: {config!r}",
                    project=self.root.name, profile=self.profile, diagnostics=[f"unknown space preset: {config!r}"],
                    extra={"error_code": "VALIDATION_FAILED", "changed": False},
                )
            ic: dict[str, Any] = copy.deepcopy(SPACE_PRESETS[key])
        elif isinstance(config, dict):
            ic = copy.deepcopy(config)
        else:
            return make_envelope(
                ok=False, code="VALIDATION_FAILED", message="space config must be object or preset string",
                project=self.root.name, profile=self.profile, extra={"error_code": "VALIDATION_FAILED", "changed": False},
            )
        errs = validate_interchange_block(ic)
        if errs:
            return make_envelope(
                ok=False, code="VALIDATION_FAILED", message="; ".join(errs),
                project=self.root.name, profile=self.profile, diagnostics=errs,
                extra={"error_code": "VALIDATION_FAILED", "changed": False},
            )
        resolved = resolve_interchange(ic, default_space=SPACE_PRESETS["godot"])
        changed = resolved != cur
        self._behavior_interchange_staged = ic
        self._behavior_dirty = True
        return make_envelope(
            ok=True, code="OK", message="behavior root space staged",
            project=self.root.name, profile=self.profile,
            extra={"space": resolved, "changed": changed, "source": "graph.behavior.json"},
        )

    def convert(
        self,
        direction_or_kind: str | dict[str, Any],
        value: Any = None,
        *,
        from_space: str | dict[str, Any] | None = None,
        to_space: str | dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        if isinstance(direction_or_kind, str) and direction_or_kind.strip().lower() in ("import", "export"):
            direction = direction_or_kind.strip().lower()
            if not isinstance(value, dict) or not value:
                return make_envelope(
                    ok=False, code="VALIDATION_FAILED", message="values must be a non-empty object for direction convert",
                    project=self.root.name, profile=self.profile, extra={"error_code": "VALIDATION_FAILED"},
                )
            ep = self.space()[direction]
            res = convert_space_values(value, from_space=ep["source"], to_space=ep["target"], root=self.root)
            if res.get("ok"):
                self._conversions.append({"direction": direction, "converted": res["converted"]})
            return res
        res = convert_space_values(
            direction_or_kind,
            value,
            from_space=self.space()["project"] if from_space is None else from_space,
            to_space=to_space,
            root=self.root,
        )
        if res.get("ok"):
            self._conversions.append({"kind": str(direction_or_kind), "converted": res["converted"]})
        return res

    def conversion_plan(
        self,
        *,
        direction: str = "export",
        profile: str = "",
        source_profile: str = "",
        target_space: dict[str, Any] | None = None,
        source_space: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        return resolve_conversion_plan(
            self.root,
            direction=direction,
            profile=profile,
            source_profile=source_profile,
            target_space=target_space,
            source_space=source_space,
        )

    def validate_all(self, *, stems: list[str] | None = None, contract: bool = True) -> dict[str, Any]:
        t0 = time.perf_counter()
        target_stems = stems if stems is not None else self.list_stems()
        rag_ids = self._get_ragdoll_ids()
        errors: list[dict[str, Any]] = []
        warnings: list[dict[str, Any]] = []
        if stems is None:
            br_res = load_behavior_root(self.root)
            if br_res["source"] == "file" and not br_res["ok"]:
                errors.append({"id": "Content/graph.behavior.json", "ok": False, "syntax_errors": br_res["errors"], "semantic_errors": [], "contract_errors": []})
            bdir = self.root / "Content" / "Behaviors"
            if bdir.exists():
                for bfp in sorted(bdir.glob("*.behavior.json")):
                    bstem = bfp.name[:-len(".behavior.json")]
                    sub_br = load_behavior_root(self.root, stem=bstem)
                    if not sub_br["ok"]:
                        errors.append({"id": f"Content/Behaviors/{bfp.name}", "ok": False, "syntax_errors": sub_br["errors"], "semantic_errors": [], "contract_errors": []})
        for s in target_stems:
            try:
                h = self.get(s)
                res = h.validate(contract=contract, ragdoll_ids=rag_ids)
                if not res["ok"]:
                    errors.append(res)
                if res["warnings"]:
                    warnings.append({"id": s, "warnings": res["warnings"]})
            except Exception as exc:
                errors.append({"id": s, "ok": False, "syntax_errors": [str(exc)], "semantic_errors": [], "contract_errors": []})
        elapsed_ms = round((time.perf_counter() - t0) * 1000.0, 2)
        return {
            "ok": len(errors) == 0,
            "checked_count": len(target_stems),
            "error_count": len(errors),
            "warning_count": len(warnings),
            "elapsed_ms": elapsed_ms,
            "errors": errors,
            "warnings": warnings,
        }

    def _planned_writes(self) -> list[tuple[CharacterHandle, dict[Path, bytes]]]:
        planned: list[tuple[CharacterHandle, dict[Path, bytes]]] = []
        for h in self._handles.values():
            if not (h.dirty_st or h.dirty_char or h.dirty_layout or h.dirty_behavior):
                continue
            writes: dict[Path, bytes] = {}
            if h.dirty_st:
                new_st_bytes = stringify_canonical(h.st_doc).encode("utf-8")
                if new_st_bytes != h.st_raw:
                    writes[h.st_path] = new_st_bytes
            if h.dirty_char:
                writes[h.char_path] = stringify_canonical(h.char_doc).encode("utf-8")
            if h.dirty_layout:
                writes[h.layout_path] = stringify_canonical(h.layout_doc).encode("utf-8")
            if h.dirty_behavior and h._staged_interchange is not None:
                bdoc = _behavior_doc_for(h._staged_interchange, stem=h.stem, st_id=str(h.st_doc.get("id", "")))
                new_b_bytes = stringify_interchange(bdoc).encode("utf-8")
                orig_b_bytes = h.behavior_path.read_bytes() if h.behavior_path.exists() else b""
                if new_b_bytes != orig_b_bytes:
                    writes[h.behavior_path] = new_b_bytes
            # M6=B: Dual v3 + v6 synchronized update when ST or Character semantically changed
            if self.sync_v3 and (h.st_path in writes or h.char_path in writes):
                old_v3 = None
                if h.v3_raw:
                    vr = validate_raw_bytes(h.v3_raw)
                    if vr["ok"] and isinstance(vr["data"], dict):
                        old_v3 = vr["data"]
                synced_v3 = sync_v6_to_v3_history(old_v3, h.char_doc, h.st_doc, h.layout_doc)
                writes[h.v3_path] = (json.dumps(synced_v3, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
            if writes:
                planned.append((h, writes))
        return planned

    def diff_summary(self) -> list[dict[str, Any]]:
        out: list[dict[str, Any]] = []
        for h, writes in self._planned_writes():
            files: list[dict[str, Any]] = []
            for fp, new_b in writes.items():
                old_txt = fp.read_text(encoding="utf-8", errors="replace").splitlines() if fp.exists() else []
                new_txt = new_b.decode("utf-8").splitlines()
                added = sum(1 for ln in difflib.unified_diff(old_txt, new_txt, lineterm="") if ln.startswith("+") and not ln.startswith("+++"))
                removed = sum(1 for ln in difflib.unified_diff(old_txt, new_txt, lineterm="") if ln.startswith("-") and not ln.startswith("---"))
                files.append({"path": str(fp.relative_to(self.root)).replace("\\", "/"), "lines_added": added, "lines_removed": removed})
            out.append({
                "stem": h.stem,
                "st_hash_before": h.orig_st_sha[:12],
                "st_hash_after": h.semantic_hash[:12],
                "files": files,
            })
        return out

    def commit(
        self,
        *,
        dry_run: bool | None = None,
        notify_live: bool = True,
        expected_revision: str = "",
        expected_semantic_hash: str = "",
        expected_preview: str = "",
    ) -> dict[str, Any]:
        # Outer apply=False guard: inner calls to proj.commit(dry_run=False) cannot bypass dry-run
        is_dry = True if self._force_dry_run else (self.dry_run if dry_run is None else dry_run)
        planned = self._planned_writes()
        if not planned:
            if self._behavior_dirty and self._behavior_interchange_staged is not None:
                br_res = save_behavior_root(
                    self._behavior_interchange_staged,
                    self.root,
                    dry_run=is_dry,
                    expected_revision=expected_revision,
                    expected_preview=expected_preview,
                    expected_semantic_hash=expected_semantic_hash,
                )
                if not is_dry and br_res.get("ok"):
                    self._behavior_dirty = False
                return br_res
            return make_envelope(
                ok=True, code="OK", message="no changes", project=self.root.name, profile=self.profile,
                extra={
                    "dry_run": is_dry, "applied": False, "changed": False,
                    "preview": "", "semantic_hash": "", "result_hash": "",
                    "saved_files": [], "live_reload": {"skipped": True},
                },
            )

        diff = self.diff_summary()
        stems = [h.stem for h, _ in planned]
        doc_id = ",".join(stems)
        base_rev = planned[0][0].orig_st_sha[:12]
        sem_hash = planned[0][0].semantic_hash
        preview_digest = compute_preview_digest(self.root.name, doc_id, base_rev, sem_hash, diff)

        if expected_revision and expected_revision not in (planned[0][0].orig_st_sha, base_rev):
            return make_envelope(
                ok=False, code="REVISION_CONFLICT",
                message=f"expected_revision mismatch ({expected_revision} != {base_rev})",
                document_id=doc_id, profile=self.profile, base_revision=base_rev,
                diff=diff, extra={"error_code": "REVISION_CONFLICT", "applied": False, "preview": preview_digest, "semantic_hash": sem_hash},
            )

        if expected_semantic_hash:
            disk_vr = validate_raw_bytes(planned[0][0].st_path.read_bytes())
            disk_sem = compute_semantic_hash(disk_vr["data"]) if disk_vr.get("ok") else planned[0][0].orig_st_sha
            if expected_semantic_hash not in (disk_sem, planned[0][0].orig_st_sha):
                return make_envelope(
                    ok=False, code="SHA_CONFLICT",
                    message=f"expected_semantic_hash mismatch ({expected_semantic_hash} != {disk_sem})",
                    document_id=doc_id, profile=self.profile, base_revision=base_rev,
                    diff=diff, extra={"error_code": "SHA_CONFLICT", "applied": False, "preview": preview_digest, "semantic_hash": disk_sem},
                )

        if expected_preview and expected_preview != preview_digest:
            return make_envelope(
                ok=False, code="REVISION_CONFLICT",
                message="expected_preview digest mismatch; run preview again before applying",
                document_id=doc_id, profile=self.profile, base_revision=base_rev,
                diff=diff, extra={"error_code": "REVISION_CONFLICT", "applied": False, "preview": preview_digest, "semantic_hash": sem_hash},
            )

        # Pre-commit validation (D6=B contract enforced on modified characters)
        val = self.validate_all(stems=stems, contract=True)
        if not val["ok"]:
            return make_envelope(
                ok=False, code="VALIDATION_FAILED", message="schema or contract validation failed",
                document_id=doc_id, profile=self.profile, base_revision=base_rev,
                diff=diff, diagnostics=val.get("errors", []),
                extra={"error_code": "VALIDATION_FAILED", "validation": val, "applied": False, "preview": preview_digest, "semantic_hash": sem_hash},
            )

        # Reject write if an unrecovered .rollback journal exists for any target stem
        rb_dir = _rollback_dir(self.root)
        if not is_dry and rb_dir.exists():
            pending = [s for s in stems if (rb_dir / f"{s}.rollback.json").exists()]
            if pending:
                return make_envelope(
                    ok=False, code="RECOVERY_REQUIRED",
                    message=f"pending rollback journal exists for {pending}; run `recover --apply` first",
                    document_id=doc_id, profile=self.profile, base_revision=base_rev,
                    diff=diff, extra={"error_code": "RECOVERY_REQUIRED", "applied": False, "pending_recovery": pending, "preview": preview_digest, "semantic_hash": sem_hash},
                )

        # Check .locks/ for BOTH v6 (*.character.json) and v3 (*.json) names (M4=A + M6=B)
        acquired_locks: list[str] = []
        lock_errors: list[dict[str, Any]] = []
        for h, _ in planned:
            for lname in (f"{h.stem}.character.json", f"{h.stem}.json"):
                st = self.locks.get_lock_status(lname)
                if st.get("locked") and str(st["lock"].get("owner_id", "")) != self.owner_id and not self.force_steal:
                    lock_errors.append({
                        "error_code": "LOCKED_BY_STUDIO",
                        "file": lname,
                        "owner_name": st["lock"].get("owner_name", ""),
                        "owner_id": st["lock"].get("owner_id", ""),
                    })
        if lock_errors:
            return make_envelope(
                ok=False, code="LOCKED_BY_STUDIO", message="active Studio lock held by another owner",
                document_id=doc_id, profile=self.profile, base_revision=base_rev,
                diff=diff, diagnostics=lock_errors,
                extra={"error_code": "LOCKED_BY_STUDIO", "locks": lock_errors, "applied": False, "preview": preview_digest, "semantic_hash": sem_hash},
            )

        if is_dry:
            return make_envelope(
                ok=True, code="OK", message="dry-run preview ready",
                project=self.root.name, document_id=doc_id, profile=self.profile, base_revision=base_rev,
                result_revision=sem_hash[:12], diff=diff,
                extra={
                    "dry_run": True, "applied": False, "changed": True,
                    "preview": preview_digest, "semantic_hash": sem_hash, "result_hash": sem_hash,
                    "saved_files": [],
                },
            )

        backups: dict[Path, bytes | None] = {}
        saved_paths: list[str] = []
        journal_paths: list[Path] = []
        try:
            for h, _ in planned:
                for lname in (f"{h.stem}.character.json", f"{h.stem}.json"):
                    acq = self.locks.acquire_lease(lname, self.owner_id, "MotionFlow CLI", force_steal=self.force_steal)
                    if not acq.get("ok"):
                        raise RuntimeError(f"Lock acquire failed for {lname}: {acq}")
                    acquired_locks.append(lname)

            rb_dir.mkdir(parents=True, exist_ok=True)
            for h, writes in planned:
                j_entries: list[dict[str, Any]] = []
                for fp in writes:
                    rel = str(fp.relative_to(self.root)).replace("\\", "/")
                    _safe_resolve_under_root(self.root, rel)
                    orig_b = fp.read_bytes() if fp.exists() else None
                    backups[fp] = orig_b
                    j_entries.append({
                        "path": rel,
                        "existed": orig_b is not None,
                        "sha256": compute_sha256_bytes(orig_b) if orig_b is not None else "",
                        "data_b64": base64.b64encode(orig_b).decode("ascii") if orig_b is not None else "",
                    })
                jpath = rb_dir / f"{h.stem}.rollback.json"
                jtmp = jpath.with_name(f".{jpath.name}.tmp.{os.getpid()}.{time.monotonic_ns()}")
                with open(jtmp, "wb") as jf:
                    jf.write(stringify_canonical({"stem": h.stem, "base_revision": base_rev, "files": j_entries}).encode("utf-8"))
                _atomic_replace(jtmp, jpath)
                journal_paths.append(jpath)

            for _, writes in planned:
                for fp, data in writes.items():
                    fp.parent.mkdir(parents=True, exist_ok=True)
                    tmp = fp.with_name(f".{fp.name}.tmp.{os.getpid()}.{time.monotonic_ns()}")
                    with open(tmp, "wb") as f:
                        f.write(data)
                    _atomic_replace(tmp, fp)
                    saved_paths.append(str(fp.relative_to(self.root)).replace("\\", "/"))
            for jpath in journal_paths:
                jpath.unlink(missing_ok=True)
        except Exception as exc:
            restore_ok = True
            for fp, orig in backups.items():
                try:
                    if orig is None:
                        fp.unlink(missing_ok=True)
                        if fp.exists():
                            restore_ok = False
                    else:
                        fp.parent.mkdir(parents=True, exist_ok=True)
                        fp.write_bytes(orig)
                        if fp.read_bytes() != orig:
                            restore_ok = False
                except Exception:
                    restore_ok = False
            if restore_ok:
                for jpath in journal_paths:
                    jpath.unlink(missing_ok=True)
                err_code = "COMMIT_ROLLED_BACK"
            else:
                err_code = "RECOVERY_REQUIRED"
            return make_envelope(
                ok=False, code=err_code, message=str(exc),
                document_id=doc_id, profile=self.profile, base_revision=base_rev,
                diff=diff, extra={"error_code": err_code, "error": str(exc), "applied": False, "preview": preview_digest, "semantic_hash": sem_hash},
            )
        finally:
            for lname in acquired_locks:
                self.locks.release_lease(lname, self.owner_id)

        live_res: dict[str, Any] = {"skipped": True}
        if notify_live:
            live_res = notify_studio_tcp(self.root, "v6_reload", {})
        behavior_only = all(h.st_path not in writes and h.behavior_path in writes for h, writes in planned)
        if behavior_only:
            first_h, first_w = planned[0]
            res_rev = compute_sha256_bytes(first_w[first_h.behavior_path])[:12]
        else:
            res_rev = sem_hash[:12]
        for h, writes in planned:
            if h.st_path in writes:
                h.st_raw = writes[h.st_path]
            h.dirty_st = False
            h.dirty_char = False
            h.dirty_layout = False
            h.dirty_behavior = False
        if self._behavior_dirty and self._behavior_interchange_staged is not None:
            br_res = save_behavior_root(self._behavior_interchange_staged, self.root, dry_run=False)
            if br_res.get("ok"):
                self._behavior_dirty = False
                saved_paths.extend(br_res.get("saved_files", []))
        return make_envelope(
            ok=True, code="OK", message=f"committed {len(saved_paths)} files",
            project=self.root.name, document_id=doc_id, profile=self.profile, base_revision=base_rev,
            result_revision=res_rev, diff=diff,
            extra={
                "dry_run": False, "applied": True, "changed": True, "preview": preview_digest,
                "semantic_hash": sem_hash, "result_hash": sem_hash,
                "saved_files": saved_paths, "live_reload": live_res,
            },
        )


# ---------------------------------------------------------------------------
# 8. AST-Sandboxed Code Mode Executor (M1=A + M2=A)
# ---------------------------------------------------------------------------

_ALLOWED_IMPORTS = {"json", "math", "re"}
_FORBIDDEN_CALLS = {
    "open", "exec", "eval", "compile", "__import__", "globals", "locals",
    "vars", "dir", "getattr", "setattr", "delattr", "breakpoint", "input",
}
_SAFE_BUILTINS = {
    "len": len, "min": min, "max": max, "sum": sum, "sorted": sorted,
    "list": list, "dict": dict, "set": set, "tuple": tuple, "str": str,
    "int": int, "float": float, "bool": bool, "range": range,
    "enumerate": enumerate, "zip": zip, "any": any, "all": all,
    "print": print, "abs": abs, "round": round, "isinstance": isinstance,
    "Exception": Exception, "ValueError": ValueError, "AssertionError": AssertionError,
}


def _check_safe_ast(code: str) -> None:
    if len(code.encode("utf-8")) > MAX_CODE_BYTES:
        raise PermissionError(f"Code Mode sandbox rejected script > {MAX_CODE_BYTES} bytes")
    tree = ast.parse(code, mode="exec")
    node_count = 0
    for node in ast.walk(tree):
        node_count += 1
        if node_count > MAX_AST_NODES:
            raise PermissionError(f"Code Mode sandbox rejected AST > {MAX_AST_NODES} nodes")
        if isinstance(node, ast.Import):
            for alias in node.names:
                if alias.name.split(".")[0] not in _ALLOWED_IMPORTS:
                    raise PermissionError(f"Code Mode sandbox blocked import '{alias.name}'")
        elif isinstance(node, ast.ImportFrom):
            mod = (node.module or "").split(".")[0]
            if mod not in _ALLOWED_IMPORTS:
                raise PermissionError(f"Code Mode sandbox blocked import from '{node.module}'")
        elif isinstance(node, ast.Attribute):
            if node.attr.startswith("__"):
                raise PermissionError(f"Code Mode sandbox blocked dunder attribute '{node.attr}'")
        elif isinstance(node, ast.Name):
            if node.id.startswith("__"):
                raise PermissionError(f"Code Mode sandbox blocked dunder name '{node.id}'")
        elif isinstance(node, ast.Call):
            if isinstance(node.func, ast.Name) and node.func.id in _FORBIDDEN_CALLS:
                raise PermissionError(f"Code Mode sandbox blocked call '{node.func.id}()'")
        elif isinstance(node, ast.For):
            if isinstance(node.iter, (ast.List, ast.Tuple)) and len(node.iter.elts) > MAX_FOR_LIST_ITEMS:
                raise PermissionError(f"Code Mode sandbox rejected loop list > {MAX_FOR_LIST_ITEMS} items")


def _safe_import(name: str, globals=None, locals=None, fromlist=(), level=0):
    top = name.split(".")[0]
    if top not in _ALLOWED_IMPORTS:
        raise PermissionError(f"Code Mode sandbox blocked import '{name}'")
    return __import__(name, globals, locals, fromlist, level)


def eval_code_mode(
    code: str,
    root: Path | None = None,
    *,
    apply: bool = False,
    force_steal: bool = False,
    profile: str = "godot.motionflow/1",
    expected_revision: str = "",
    expected_semantic_hash: str = "",
    expected_preview: str = "",
) -> dict[str, Any]:
    if not isinstance(code, str) or not code.strip():
        return make_envelope(ok=False, code="VALIDATION_FAILED", message="code must be non-empty string", profile=profile)
    prof_info = get_profile_capabilities(profile)
    if not prof_info.get("ok"):
        return make_envelope(ok=False, code="UNSUPPORTED_FEATURE", message=str(prof_info.get("message", "Unknown profile")), profile=profile)
    try:
        _check_safe_ast(code)
    except (SyntaxError, PermissionError) as exc:
        return make_envelope(ok=False, code="SANDBOX_REJECTED", message=str(exc), profile=profile, extra={"error_code": "SANDBOX_REJECTED", "error": str(exc)})

    mroot = (root or default_motion_root()).resolve()
    proj = MotionProject(mroot, dry_run=(not apply), force_steal=force_steal, profile=profile, _force_dry_run=(not apply))
    safe_builtins = dict(_SAFE_BUILTINS)
    safe_builtins["__import__"] = _safe_import
    env: dict[str, Any] = {
        "__builtins__": safe_builtins,
        "proj": proj,
        "doc": proj,
        "result": None,
    }
    buf = io.StringIO()
    try:
        with contextlib.redirect_stdout(buf):
            exec(compile(code, "<motion_eval>", "exec"), env, env)
    except Exception as exc:
        return make_envelope(
            ok=False, code="SANDBOX_REJECTED", message=f"{type(exc).__name__}: {exc}",
            profile=profile, extra={"error_code": "EXEC_ERROR", "error": f"{type(exc).__name__}: {exc}", "stdout": buf.getvalue()},
        )

    commit_res = proj.commit(
        dry_run=(not apply),
        expected_revision=expected_revision,
        expected_semantic_hash=expected_semantic_hash,
        expected_preview=expected_preview,
    )
    return make_envelope(
        ok=bool(commit_res.get("ok", True)),
        code=str(commit_res.get("code", "OK")),
        message=str(commit_res.get("message", "")),
        document_id=str(commit_res.get("document_id", "")),
        profile=profile,
        base_revision=str(commit_res.get("base_revision", "")),
        result_revision=str(commit_res.get("result_revision", "")),
        diff=commit_res.get("diff", []),
        diagnostics=commit_res.get("diagnostics", []),
        losses=commit_res.get("losses", []),
        extra={
            "apply": bool(apply),
            "applied": bool(commit_res.get("applied", False)),
            "changed": bool(commit_res.get("changed", False)),
            "preview": str(commit_res.get("preview", "")),
            "semantic_hash": str(commit_res.get("semantic_hash", "")),
            "result_hash": str(commit_res.get("result_hash", commit_res.get("semantic_hash", ""))),
            "conversions": list(proj._conversions),
            "stdout": buf.getvalue(),
            "result": env.get("result"),
            "commit": commit_res,
        },
    )


def _get_process_rss_bytes(pid: int) -> int:
    if pid <= 0 or os.name != "nt":
        return 0
    try:
        import ctypes
        from ctypes import wintypes

        class _PMC(ctypes.Structure):
            _fields_ = [
                ("cb", wintypes.DWORD),
                ("PageFaultCount", wintypes.DWORD),
                ("PeakWorkingSetSize", ctypes.c_size_t),
                ("WorkingSetSize", ctypes.c_size_t),
                ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
                ("QuotaPagedPoolUsage", ctypes.c_size_t),
                ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
                ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
                ("PagefileUsage", ctypes.c_size_t),
                ("PeakPagefileUsage", ctypes.c_size_t),
            ]

        handle = ctypes.windll.kernel32.OpenProcess(0x0400 | 0x0010, False, int(pid))
        if not handle:
            return 0
        try:
            pmc = _PMC()
            pmc.cb = ctypes.sizeof(_PMC)
            if ctypes.windll.psapi.GetProcessMemoryInfo(handle, ctypes.byref(pmc), pmc.cb):
                return int(pmc.WorkingSetSize)
        finally:
            ctypes.windll.kernel32.CloseHandle(handle)
    except Exception:
        return 0
    return 0


class _PersistentEvalWorker:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._proc: subprocess.Popen[str] | None = None
        self._queue: queue.Queue[str | None] | None = None

    def _spawn_locked(self) -> None:
        self._kill_locked()
        proc = subprocess.Popen(
            [sys.executable, "-B", str(Path(__file__).resolve()), "--eval-worker-loop"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
            bufsize=1,
        )
        q: queue.Queue[str | None] = queue.Queue()

        def _reader() -> None:
            try:
                assert proc.stdout is not None
                for line in proc.stdout:
                    q.put(line)
            finally:
                q.put(None)

        t = threading.Thread(target=_reader, daemon=True)
        t.start()
        self._proc = proc
        self._queue = q

    def _kill_locked(self) -> None:
        if self._proc is not None:
            try:
                if self._proc.poll() is None:
                    self._proc.kill()
                    self._proc.wait(timeout=1.0)
            except Exception:
                pass
            for stream in (self._proc.stdin, self._proc.stdout, self._proc.stderr):
                try:
                    if stream is not None:
                        stream.close()
                except Exception:
                    pass
        self._proc = None
        self._queue = None

    def close(self) -> None:
        with self._lock:
            self._kill_locked()

    def request(
        self,
        payload: dict[str, Any],
        *,
        timeout_sec: float,
        max_output_bytes: int,
        max_memory_mb: int,
    ) -> dict[str, Any]:
        profile = str(payload.get("profile", "godot.motionflow/1"))
        with self._lock:
            if self._proc is None or self._proc.poll() is not None or self._queue is None:
                self._spawn_locked()
            assert self._proc is not None and self._proc.stdin is not None and self._queue is not None
            try:
                self._proc.stdin.write(json.dumps(payload, ensure_ascii=False) + "\n")
                self._proc.stdin.flush()
            except OSError:
                self._spawn_locked()
                assert self._proc is not None and self._proc.stdin is not None
                self._proc.stdin.write(json.dumps(payload, ensure_ascii=False) + "\n")
                self._proc.stdin.flush()

            try:
                line = self._queue.get(timeout=timeout_sec)
            except queue.Empty:
                self._kill_locked()
                return make_envelope(
                    ok=False, code="SANDBOX_REJECTED",
                    message=f"motion_eval exceeded {timeout_sec}s timeout and was terminated",
                    profile=profile, extra={"error_code": "SANDBOX_REJECTED", "error": f"timeout after {timeout_sec}s"},
                )

            if line is None:
                self._kill_locked()
                return make_envelope(
                    ok=False, code="SANDBOX_REJECTED",
                    message="eval worker exited unexpectedly",
                    profile=profile, extra={"error_code": "SANDBOX_REJECTED"},
                )

            if len(line.encode("utf-8", errors="replace")) > max_output_bytes:
                self._kill_locked()
                return make_envelope(
                    ok=False, code="SANDBOX_REJECTED",
                    message=f"motion_eval output exceeded {max_output_bytes} bytes limit",
                    profile=profile, extra={"error_code": "SANDBOX_REJECTED", "error": "output size limit exceeded"},
                )

            rss_bytes = _get_process_rss_bytes(self._proc.pid)
            if rss_bytes > max_memory_mb * 1024 * 1024:
                self._kill_locked()

            try:
                return json.loads(line)
            except ValueError as exc:
                self._kill_locked()
                return make_envelope(ok=False, code="SANDBOX_REJECTED", message=str(exc), profile=profile)


_PERSISTENT_WORKER = _PersistentEvalWorker()


def shutdown_eval_worker() -> None:
    _PERSISTENT_WORKER.close()


atexit.register(shutdown_eval_worker)


def eval_code_mode_isolated(
    code: str,
    root: Path | None = None,
    *,
    apply: bool = False,
    force_steal: bool = False,
    profile: str = "godot.motionflow/1",
    timeout_sec: float = DEFAULT_EVAL_TIMEOUT_SEC,
    max_output_bytes: int = MAX_OUTPUT_BYTES,
    max_memory_mb: int = DEFAULT_WORKER_MEMORY_MB,
    expected_revision: str = "",
    expected_semantic_hash: str = "",
    expected_preview: str = "",
) -> dict[str, Any]:
    """Persistent isolated worker + timeout + RSS + output-capped sandbox for MCP `motion_eval`."""
    if force_steal:
        return make_envelope(
            ok=False, code="UNSUPPORTED_FEATURE",
            message="force_steal=true is disabled in MCP v1",
            profile=profile, extra={"error_code": "UNSUPPORTED_FEATURE", "error": "force_steal=true is disabled in MCP v1"},
        )
    if not isinstance(code, str) or not code.strip():
        return make_envelope(ok=False, code="VALIDATION_FAILED", message="code must be non-empty string", profile=profile)
    prof_info = get_profile_capabilities(profile)
    if not prof_info.get("ok"):
        return make_envelope(ok=False, code="UNSUPPORTED_FEATURE", message=str(prof_info.get("message", "Unknown profile")), profile=profile)
    try:
        _check_safe_ast(code)
    except (SyntaxError, PermissionError) as exc:
        return make_envelope(ok=False, code="SANDBOX_REJECTED", message=str(exc), profile=profile, extra={"error_code": "SANDBOX_REJECTED", "error": str(exc)})

    mroot = (root or default_motion_root()).resolve()
    payload = {
        "code": code,
        "root": str(mroot),
        "apply": bool(apply),
        "force_steal": False,
        "profile": profile,
        "expected_revision": expected_revision,
        "expected_semantic_hash": expected_semantic_hash,
        "expected_preview": expected_preview,
    }
    return _PERSISTENT_WORKER.request(
        payload,
        timeout_sec=timeout_sec,
        max_output_bytes=max_output_bytes,
        max_memory_mb=max_memory_mb,
    )


if __name__ == "__main__":
    if "--eval-worker-loop" in sys.argv:
        for raw_line in sys.stdin:
            raw_line = raw_line.strip()
            if not raw_line:
                continue
            try:
                req_raw = json.loads(raw_line)
                out_res = eval_code_mode(
                    req_raw["code"],
                    Path(req_raw["root"]),
                    apply=bool(req_raw.get("apply", False)),
                    force_steal=bool(req_raw.get("force_steal", False)),
                    profile=str(req_raw.get("profile", "godot.motionflow/1")),
                    expected_revision=str(req_raw.get("expected_revision", "")),
                    expected_semantic_hash=str(req_raw.get("expected_semantic_hash", "")),
                    expected_preview=str(req_raw.get("expected_preview", "")),
                )
                out_res["worker_pid"] = os.getpid()
            except Exception as exc:
                out_res = make_envelope(ok=False, code="SANDBOX_REJECTED", message=f"worker error: {exc}")
                out_res["worker_pid"] = os.getpid()
            sys.stdout.write(json.dumps(out_res, ensure_ascii=False) + "\n")
            sys.stdout.flush()
    elif "--eval-worker" in sys.argv:
        req_raw = json.loads(sys.stdin.read())
        out_res = eval_code_mode(
            req_raw["code"],
            Path(req_raw["root"]),
            apply=bool(req_raw.get("apply", False)),
            force_steal=bool(req_raw.get("force_steal", False)),
            profile=str(req_raw.get("profile", "godot.motionflow/1")),
            expected_revision=str(req_raw.get("expected_revision", "")),
            expected_semantic_hash=str(req_raw.get("expected_semantic_hash", "")),
            expected_preview=str(req_raw.get("expected_preview", "")),
        )
        out_res["worker_pid"] = os.getpid()
        sys.stdout.write(json.dumps(out_res, ensure_ascii=False))
        sys.stdout.flush()
