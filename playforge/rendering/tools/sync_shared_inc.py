#!/usr/bin/env python3
"""Verify or synchronize shared small .gdshaderinc files across standalone PlayForge Material addons."""
from __future__ import annotations

import argparse
import hashlib
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAPPINGS = {
    "_shared_src/npr_common.gdshaderinc": [
        "addons/playforge_material_npr/shaders/common.gdshaderinc",
        "addons/playforge_material_fortlab/shaders/npr_common.gdshaderinc",
    ],
}


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--check", action="store_true", help="Verify target hashes match canonical source.")
    group.add_argument("--sync", action="store_true", help="Copy canonical source to all targets.")
    parser.add_argument("--strict", action="store_true", help="Fail if any mapped target file is missing.")
    args = parser.parse_args()

    errors = 0
    checked = 0
    for src_rel, targets in MAPPINGS.items():
        src = ROOT / src_rel
        if not src.is_file():
            print(f"MISSING SOURCE: {src_rel}", file=sys.stderr)
            errors += 1
            continue
        src_hash = sha256_file(src)
        for tgt_rel in targets:
            tgt = ROOT / tgt_rel
            if args.sync:
                tgt.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src, tgt)
                print(f"SYNCED {src_rel} -> {tgt_rel} ({src_hash[:12]})")
                checked += 1
                continue
            if not tgt.is_file():
                if args.strict:
                    print(f"MISSING TARGET: {tgt_rel}", file=sys.stderr)
                    errors += 1
                else:
                    print(f"SKIP MISSING: {tgt_rel}")
                continue
            tgt_hash = sha256_file(tgt)
            checked += 1
            if tgt_hash != src_hash:
                print(f"DRIFT: {tgt_rel} ({tgt_hash[:12]}) != {src_rel} ({src_hash[:12]})", file=sys.stderr)
                errors += 1
            else:
                print(f"OK {tgt_rel} ({tgt_hash[:12]})")

    if errors:
        print(f"FAILED: {errors} error(s)", file=sys.stderr)
        return 1
    print(f"SHARED_INC_OK checked={checked}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
