"""Bounded localhost bridge to the Godot viewport. No commands or paths come from clients."""
import json
from pathlib import Path
import math
import socket
import struct
import threading
from urllib.parse import parse_qs

_slots = threading.BoundedSemaphore(3)


def _read(stream, size):
    data = stream.read(size)
    if len(data) != size:
        raise OSError("short frame")
    return data


def frame(name, query):
    args = parse_qs(query, strict_parsing=True, max_num_fields=4)
    if set(args) != {"angle", "amount", "hero", "post"}:
        raise ValueError("missing controls")
    angle, amount = float(args["angle"][0]), float(args["amount"][0])
    post, hero = int(args["post"][0]), int(args["hero"][0])
    if not math.isfinite(angle) or not 0 <= amount <= 1 or post not in (0,1,2) or hero not in (0,1):
        raise ValueError("invalid controls")
    request = dict(id=name, angle=angle % 360, amount=amount, post=post, hero=bool(hero))
    if not _slots.acquire(blocking=False):
        raise OSError("renderer busy")
    try:
        with socket.create_connection(("127.0.0.1", 18768), timeout=4) as sock:
            sock.sendall(json.dumps(request).encode() + b"\n")
            with sock.makefile("rb") as stream:
                size, = struct.unpack("<I", _read(stream, 4))
                if not 4 <= size <= 2_000_000:
                    raise OSError("invalid frame size")
                data = _read(stream, size)
                if not data.startswith(b"\xff\xd8") or not data.endswith(b"\xff\xd9"):
                    raise OSError("invalid JPEG")
                return data
    finally:
        _slots.release()


def metrics(root):
    def read(name):
        try:
            value = json.loads((root / name).read_text(encoding="utf-8-sig"))
            return value if isinstance(value, dict) else {}
        except (OSError, ValueError):
            return {}
    def paired(before, after):
        return (
            bool(after.get("run_id"))
            and all(before.get(k) == after.get(k) for k in ("run_id", "device", "resolution", "frames"))
            and before.get("instanced") is False and after.get("instanced") is True
            and isinstance(before.get("items"), dict) and isinstance(after.get("items"), dict)
            and len(after["items"]) == 73 and before["items"].keys() == after["items"].keys()
        )

    baseline = read("baseline.json")
    report = read("performance.json")
    device = read("android-optimized.json")
    original = read("android-baseline.json")
    if str(device.get("device", "")).startswith("Android") and paired(original, device):
        baseline, report = original, device
    if paired(baseline, report):
        report["baseline"] = baseline["items"]
    report["engine"] = read("engine_candidates.json")
    if not report["engine"]:
        report["engine"] = json.loads(Path(__file__).resolve().parents[1].joinpath("engine_candidates.json").read_text(encoding="utf-8"))
    report.setdefault("items", {})
    return report
