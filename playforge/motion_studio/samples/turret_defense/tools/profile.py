"""Profiling matrix for the turret demo: changes one factor at a time against a baseline and
reports where the frame goes (GPU render time, render CPU, logic, primitives, draw calls).

Runs off-screen (no focus, no console window). Writes test-results/profile_<set>.json and prints a
markdown table.

  python tools/profile.py [--set factors|opt] [--secs 6] [--only baseline,no_shadows] [--base "--count=5000 --mode=st --players=4"]
"""
from __future__ import annotations

import argparse
import json
import os
import shlex
import subprocess
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]
DEFAULT_GODOT = PROJECT.parents[1] / "engine" / "Godot_v4.8-stable_win64_console.exe"
OVERRIDE = """[display]
window/size/no_focus=true
window/size/initial_position_type=0
window/size/initial_position=Vector2i(-32000, -32000)
"""
BASE = "--count=5000 --mode=st --players=4 --chunk=0 --no-lod"  # P3 render path; OPT adds levers
RES = "1600x900"
# name, extra demo args, resolution, what it isolates
MATRIX = [
    ("baseline", [], RES, "5000 turrets, st, 4 players, after assets, shadows"),
    ("no_shadows", ["--no-shadows"], RES, "shadow map passes"),
    ("low_res", [], "800x450", "pixel cost (1/4 pixels)"),
    ("closeup", ["--closeup"], RES, "few turrets on screen: is anything culled?"),
    ("before_assets", ["--assets=before"], RES, "PBR textures vs plain Kepler materials"),
    ("placeholder", ["--assets=placeholder"], RES, "~10k -> few hundred triangles per turret"),
    ("no_combat", ["--no-combat"], RES, "gameplay CPU"),
    ("count_2500", ["--count=2500"], RES, "scaling with turret count"),
]
# P7 levers, same baseline
OPT = [
    ("baseline", [], RES, "one MultiMesh per kind"),
    ("chunk48", ["--chunk=48"], RES, "chunked MultiMesh 48 u"),
    ("chunk96", ["--chunk=96"], RES, "chunked MultiMesh 96 u"),
    ("lod", ["--lod"], RES, "mesh LODs, one MultiMesh per kind"),
    ("lod_chunk48", ["--lod", "--chunk=48"], RES, "LOD + chunks 48"),
    ("lod_chunk96", ["--lod", "--chunk=96"], RES, "LOD + chunks 96"),
    ("lod_chunk48_pssm2", ["--lod", "--chunk=48", "--shadow-mode=pssm2"], RES, "+ 2 shadow splits"),
    ("lod_chunk48_sd120", ["--lod", "--chunk=48", "--shadow-dist=120"], RES, "+ shadow distance 120"),
    ("closeup", ["--closeup"], RES, "closeup, unchunked"),
    ("closeup_lod_chunk48", ["--closeup", "--lod", "--chunk=48"], RES, "closeup, LOD + chunks 48"),
]

# OVDR optimized LOD meshes vs Kepler originals; base is replaced by DEFAULTS_BASE
DEFAULTS_BASE = "--count=5000 --mode=st --players=4"
ASSETS = [
    ("after_auto_lod", [], RES, "Kepler after GLB + Godot auto LOD, chunks 48 (P7 default)"),
    ("optimized_c48", ["--assets=optimized"], RES, "OVDR LOD0-2 GLBs, UE screen sizes, chunks 48"),
    ("optimized_c24", ["--assets=optimized", "--chunk=24"], RES, "OVDR LODs, chunks 24"),
    ("optimized_c0", ["--assets=optimized", "--chunk=0"], RES, "OVDR LODs, one MultiMesh per kind"),
    ("optimized_lod0", ["--assets=optimized", "--lod-threshold=0"], RES, "OVDR LOD0 only (LOD off)"),
    ("after_closeup", ["--closeup"], RES, "close-up, after + auto LOD"),
    ("optimized_closeup", ["--assets=optimized", "--closeup"], RES, "close-up, OVDR LODs"),
]


def run(godot: Path, name: str, args: list[str], res: str, secs: float) -> dict:
    rel = f"test-results/profile_{name}.json"
    out = PROJECT / rel
    out.unlink(missing_ok=True)
    flags = 0x08000000 if os.name == "nt" else 0  # CREATE_NO_WINDOW
    subprocess.run([str(godot), "--path", str(PROJECT), "--resolution", res, "--",
                    *args, f"--bench={secs}", f"--out=res://{rel}"],
                   check=True, capture_output=True, creationflags=flags, timeout=900)
    return json.loads(out.read_text())


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--godot", type=Path, default=DEFAULT_GODOT)
    ap.add_argument("--secs", type=float, default=6.0)
    ap.add_argument("--base", default=BASE)
    ap.add_argument("--only", default="")
    ap.add_argument("--set", default="factors", choices=["factors", "opt", "assets"])
    args = ap.parse_args()
    only = set(filter(None, args.only.split(",")))
    base = shlex.split(DEFAULTS_BASE if args.set == "assets" and args.base == BASE else args.base)
    override = PROJECT / "override.cfg"
    override.write_text(OVERRIDE)
    results = []
    try:
        for name, extra, res, why in {"opt": OPT, "assets": ASSETS}.get(args.set, MATRIX):
            if only and name not in only:
                continue
            # later args win in the demo's parser, so extras override the base
            r = run(args.godot, name, base + extra, res, args.secs)
            r["name"], r["why"] = name, why
            results.append(r)
            print(f"{name}: {r['avg_fps']:.1f} fps, gpu {r['avg_gpu_ms']:.2f} ms", flush=True)
    finally:
        override.unlink(missing_ok=True)
    (PROJECT / "test-results" / f"profile_{args.set}.json").write_text(json.dumps(results, indent=2))
    print()
    print("| config | isolates | FPS | frame ms | GPU ms | render CPU ms | logic ms | Mprims | draws | batches |")
    print("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|")
    for r in results:
        print(f"| {r['name']} | {r['why']} | {r['avg_fps']:.1f} | {r['avg_frame_ms']:.1f} | {r['avg_gpu_ms']:.1f} | "
              f"{r['avg_render_cpu_ms']:.2f} | {r['avg_logic_ms']:.2f} | {r['avg_primitives'] / 1e6:.1f} | {r['avg_draw_calls']:.0f} | {r.get('batches', '')} |")
    if results:
        print(f"\ngpu: {results[0]['gpu']}  engine: {results[0]['engine']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
