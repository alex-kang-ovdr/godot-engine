"""Extract embedded, original JPEG/PNG thumbnail bytes from local Fab UAssets."""
import csv
import hashlib
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CATALOG = ROOT / "docs/npr/catalog.csv"
OUT = ROOT / "results/npr_web/source"
PNG = b"\x89PNG\r\n\x1a\n"


def images(blob):
    """Yield probable complete image payloads without decoding or re-encoding."""
    pos = 0
    while True:
        j = blob.find(b"\xff\xd8\xff", pos)
        if j < 0:
            break
        end = blob.find(b"\xff\xd9", j + 3)
        if end >= 0 and end + 2 - j >= 8192:
            yield blob[j:end + 2], ".jpg"
        pos = j + 3
    pos = 0
    while True:
        j = blob.find(PNG, pos)
        if j < 0:
            break
        end = blob.find(b"IEND\xaeB`\x82", j + 8)
        if end >= 0 and end + 8 - j >= 8192:
            yield blob[j:end + 8], ".png"
        pos = j + 8


def rank(path):
    name = path.stem.lower()
    bad = ("icon", "button", "cursor", "logo", "thumb", "thumbnail", "preview", "brush", "lut", "mask", "noise", "debug")
    if any(x in name for x in bad):
        return -100
    score = 10
    if name.startswith(("sm_", "sk_", "skt_", "m_", "mi_", "mf_")):
        score += 30
    if any(x in name for x in ("demo", "showcase", "overview", "presentation", "level", "environment", "character", "hero", "material")):
        score += 12
    if name.startswith(("t_", "tex_")):
        score -= 15
    return score


def main():
    counts = {"packs": 0, "with_previews": 0, "images": 0, "scanned": 0}
    with CATALOG.open(encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))
    for row in rows:
        if row["priority"] in ("P0", "—") or row["source"] not in ("AssetPacks", "MarketplaceSamples"):
            continue
        root = Path(row["path"])
        content = root / "Content" if row["source"] == "AssetPacks" else root
        if not content.is_dir():
            continue
        key = hashlib.sha256((row["source"] + "\0" + row["path"]).encode("utf-8")).hexdigest()[:24]
        # Walk deterministically and sample at most 50 UAssets from each pack.
        files = []
        for parent, dirs, names in os.walk(content):
            dirs.sort()
            for name in sorted(names):
                if name.lower().endswith(".uasset"):
                    files.append(Path(parent) / name)
                    if len(files) == 50:
                        break
            if len(files) == 50:
                break
        files.sort(key=lambda p: (-rank(p), str(p).lower()))
        counts["packs"] += 1
        counts["scanned"] += len(files)
        found = []
        seen = set()
        for asset in files:
            try:
                blob = asset.read_bytes()
            except OSError:
                continue
            for payload, ext in images(blob):
                digest = hashlib.sha256(payload).digest()
                if digest in seen:
                    continue
                seen.add(digest)
                # Prefer larger, more detailed embedded thumbnails; retain source bytes unchanged.
                found.append((len(payload), asset, payload, ext))
        found.sort(key=lambda v: (-v[0], str(v[1]).lower()))
        chosen = found[:6]
        if not chosen:
            print(f"no thumbnail: {row['name']}", flush=True)
            continue
        dest = OUT / key
        dest.mkdir(parents=True, exist_ok=True)
        sources = {}
        for index, (_, asset, payload, ext) in enumerate(chosen):
            basename = f"{index}{ext}"
            (dest / basename).write_bytes(payload)
            sources[basename] = str(asset.relative_to(content)).replace("\\", "/")
        (dest / "sources.json").write_text(json.dumps(sources, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        counts["with_previews"] += 1
        counts["images"] += len(chosen)
        print(f"{row['name']}: {len(chosen)}", flush=True)
    print(json.dumps(counts, ensure_ascii=False))


if __name__ == "__main__":
    main()
