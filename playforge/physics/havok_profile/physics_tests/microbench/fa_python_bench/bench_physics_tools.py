#!/usr/bin/env python3
"""Deterministic Python tooling workload mirroring repo CSV aggregation & Godot PCK v2 packing.

Used with Fast Anything V4 (scan / context / plan / resources / optimize) to locate bottlenecks
in PlayForge physics reporting and cooker scripts while guaranteeing bit-identical SHA256 output.
"""
import csv
import hashlib
import math
import os
import struct
import sys

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
_FALLBACK_PT = r"D:\Github\GoDotProjects-worktrees\Godot-Refactoring-Physics\playforge\physics\havok_profile\physics_tests"
_FALLBACK_GD = r"D:\Github\GoDotProjects-worktrees\Godot-Refactoring-Physics\playforge\physics\godot_physicstest\scripts"
DATA_DIR = os.path.join(SCRIPT_DIR, "data")
RESULTS_DIR = os.environ.get("PF_RESULTS_DIR", os.path.join(DATA_DIR, "results") if os.path.isdir(os.path.join(DATA_DIR, "results")) else os.path.join(_FALLBACK_PT, "results"))
GODOT_SCRIPTS_DIR = os.environ.get("PF_GD_SCRIPTS_DIR", os.path.join(DATA_DIR, "gd_scripts") if os.path.isdir(os.path.join(DATA_DIR, "gd_scripts")) else _FALLBACK_GD)


def load_csv_rows(path):
    rows = []
    with open(path, newline="", encoding="utf-8-sig") as f:
        reader = csv.DictReader(f)
        for row in reader:
            rows.append(dict(row))
    return rows


def aggregate_speedups(r1, r4, rab):
    """Compute per-category geometric-mean speedups & top regressions across benchmark CSVs."""
    # Deliberately straightforward nested-lookup implementation (realistic reporting script baseline)
    categories = sorted(set(row["category"] for row in r1))
    summary = {}
    for cat in categories:
        cat_ratios_1t = []
        cat_ratios_4t = []
        for row in r1:
            if row["category"] != cat or row["engine"] != "jolt-forge":
                continue
            demo_idx = row["demo_idx"]
            forge_1t = float(row["mean_ms"])
            havok_matches = [h for h in r1 if h["demo_idx"] == demo_idx and h["engine"] == "havok2025"]
            if havok_matches and forge_1t > 0.0:
                cat_ratios_1t.append(float(havok_matches[0]["mean_ms"]) / forge_1t)
        for row in r4:
            if row["category"] != cat or row["engine"] != "jolt-forge":
                continue
            demo_idx = row["demo_idx"]
            forge_4t = float(row["mean_ms"])
            havok_matches = [h for h in r4 if h["demo_idx"] == demo_idx and h["engine"] == "havok2025"]
            if havok_matches and forge_4t > 0.0:
                cat_ratios_4t.append(float(havok_matches[0]["mean_ms"]) / forge_4t)
        gm1 = math.exp(sum(math.log(x) for x in cat_ratios_1t) / len(cat_ratios_1t)) if cat_ratios_1t else 0.0
        gm4 = math.exp(sum(math.log(x) for x in cat_ratios_4t) / len(cat_ratios_4t)) if cat_ratios_4t else 0.0
        summary[cat] = (round(gm1, 6), round(gm4, 6), len(cat_ratios_1t), len(cat_ratios_4t))

    ablation_deltas = []
    for row in rab:
        if row["engine"] == "jolt-forge-stage6":
            demo_idx = row["demo_idx"]
            threads = row["threads"]
            base_matches = [b for b in rab if b["demo_idx"] == demo_idx and b["threads"] == threads and b["engine"] == "jolt-forge-stage3"]
            if base_matches:
                s3 = float(base_matches[0]["mean_ms"])
                s6 = float(row["mean_ms"])
                if s6 > 0.0:
                    ablation_deltas.append(round(s3 / s6, 6))
    return summary, ablation_deltas


def pack_pck_digest(scripts_dir):
    """Mirror pack_pck.py PCK v2 entry table + MD5 + 32B alignment in memory."""
    names = sorted(n for n in os.listdir(scripts_dir) if n.endswith(".gd"))
    h = hashlib.sha256()
    entries = []
    for name in names:
        full = os.path.join(scripts_dir, name)
        with open(full, "rb") as f:
            data = f.read()
        rel = "scripts/" + name
        path_bytes = rel.encode("utf-8")
        pad = (4 - (len(path_bytes) % 4)) % 4
        path_padded = path_bytes + (b"\x00" * pad)
        md5 = hashlib.md5(data).digest()
        entries.append((path_padded, data, md5))

    total_bytes = 0
    for path_padded, data, md5 in entries:
        h.update(struct.pack("<I", len(path_padded)))
        h.update(path_padded)
        h.update(struct.pack("<QQ", total_bytes, len(data)))
        h.update(md5)
        h.update(data)
        rem = (32 - (len(data) % 32)) % 32
        if rem:
            h.update(b"\x00" * rem)
        total_bytes += len(data) + rem
    return h.hexdigest(), len(entries), total_bytes


def main():
    r1 = load_csv_rows(os.path.join(RESULTS_DIR, "1t_pcore", "summary.csv"))
    r4 = load_csv_rows(os.path.join(RESULTS_DIR, "4t_4pcore", "summary.csv"))
    rab = load_csv_rows(os.path.join(RESULTS_DIR, "ablation", "summary.csv"))

    # Repeat aggregation to produce stable measurable workload (~0.6-1.2s)
    last_summary = None
    last_ab = None
    for _ in range(80):
        last_summary, last_ab = aggregate_speedups(r1, r4, rab)

    # Repeat PCK v2 digesting
    pck_hex = ""
    pck_count = 0
    pck_bytes = 0
    for _ in range(40):
        pck_hex, pck_count, pck_bytes = pack_pck_digest(GODOT_SCRIPTS_DIR)

    digest = hashlib.sha256()
    for cat in sorted(last_summary):
        digest.update(f"{cat}:{last_summary[cat]}|".encode("utf-8"))
    for v in last_ab:
        digest.update(f"{v:.6f},".encode("utf-8"))
    digest.update(pck_hex.encode("utf-8"))
    print(f"cats={len(last_summary)} ab={len(last_ab)} pck_files={pck_count} pck_bytes={pck_bytes} sha256={digest.hexdigest()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
