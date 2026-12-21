"""A/B bench of the turret demo: per-turret GDScript (track) vs ST batching (st).

Runs the demo off-screen (no focus, no console window) once per (mode, count) and prints a
table from the JSON each run writes to test-results/.

  python tools/bench.py [--counts 2500,5000] [--modes track,st] [--secs 7] [--extra --no-shadows]
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]
DEFAULT_GODOT = PROJECT.parents[1] / "engine" / "Godot_v4.8-stable_win64_console.exe"
OVERRIDE = """[display]
window/size/no_focus=true
window/size/initial_position_type=0
window/size/initial_position=Vector2i(-32000, -32000)
"""


def run(godot: Path, mode: str, count: int, secs: float, extra: list[str]) -> dict:
    rel = f"test-results/bench_{mode}_{count}.json"
    out = PROJECT / rel
    out.unlink(missing_ok=True)
    flags = 0x08000000 if os.name == "nt" else 0  # CREATE_NO_WINDOW
    subprocess.run([str(godot), "--path", str(PROJECT), "--resolution", "1600x900", "--",
                    f"--count={count}", f"--mode={mode}", f"--bench={secs}", f"--out=res://{rel}", *extra],
                   check=True, capture_output=True, creationflags=flags, timeout=600)
    return json.loads(out.read_text())


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--godot", type=Path, default=DEFAULT_GODOT)
    ap.add_argument("--counts", default="2500,5000")
    ap.add_argument("--modes", default="track,st")
    ap.add_argument("--secs", type=float, default=7.0)
    ap.add_argument("--extra", nargs=argparse.REMAINDER, default=[], help="more demo args, e.g. --no-shadows")
    args = ap.parse_args()
    override = PROJECT / "override.cfg"
    override.write_text(OVERRIDE)
    rows = []
    try:
        for count in [int(c) for c in args.counts.split(",")]:
            for mode in args.modes.split(","):
                rows.append(run(args.godot, mode, count, args.secs, args.extra))
    finally:
        override.unlink(missing_ok=True)
    print(f"{'count':>6} {'mode':>6} {'fps':>6} {'frame':>7} {'p95':>7} {'logic':>7} {'st':>7} {'upload':>7} {'draws':>6}")
    for r in rows:
        print(f"{r['count']:>6} {r['mode']:>6} {r['avg_fps']:>6.1f} {r['avg_frame_ms']:>7.2f} {r['p95_frame_ms']:>7.2f} "
              f"{r['avg_logic_ms']:>7.3f} {r.get('avg_st_advance_ms', 0):>7.3f} {r['avg_upload_ms']:>7.3f} {r['avg_draw_calls']:>6.0f}")
    print(f"gpu: {rows[0]['gpu']}  assets: {rows[0]['assets']}  shadows: {rows[0]['shadows']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
