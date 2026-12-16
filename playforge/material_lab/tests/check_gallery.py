"""Run after tests/gallery.gd. Fail for stale, blank, duplicate or unresponsive previews."""
import csv
import hashlib
from pathlib import Path
from PIL import Image, ImageChops

root = Path(__file__).resolve().parents[1]
log = root / "results/gallery.log"
out = root / "results/gallery"
with (root / "docs/material_lab/catalog.csv").open(encoding="utf-8-sig", newline="") as f:
    rows = list(csv.DictReader(f))
ids = [r["name"] for route in ("애드온", "샘플") for r in rows if r["route"] == route]
assert len(set(ids)) == len(ids) == 73
errors = []
seen = {}
for name in ids:
    a, b = (Image.open(out / (name + suffix + ".png")).convert("RGB") for suffix in ("", "_b"))
    bg = Image.new("RGB", a.size, a.getpixel((0, 0)))
    delta = ImageChops.difference(a, bg).convert("L")
    area = sum(delta.histogram()[10:]) / (a.width * a.height)
    if area < 0.01:
        errors.append((name, "blank", area))
    digest = hashlib.sha256(a.tobytes()).digest()
    if digest in seen:
        errors.append((name, "duplicate", seen[digest]))
    seen[digest] = name
    change = ImageChops.difference(a,b).convert("L")
    if sum(change.histogram()[2:]) < 35:
        errors.append((name, "unchanged"))
if log.exists():
    lines = log.read_text(encoding="utf-8-sig").splitlines()
    errors.extend(line for line in lines if "ERROR" in line or "WARNING" in line)
    if [line[7:] for line in lines if line.startswith("RENDER ")] != ids or "RENDER_COUNT 73" not in lines:
        errors.append("Incomplete render log or catalog mismatch")
print(f"{len(ids)} IDs, {len(seen)} unique images, {len(errors)} issues")
for problem in errors[:40]:
    print(problem)
raise SystemExit(bool(errors))
