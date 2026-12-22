"""Package optimized WebP showcase + Paragon matrix assets, thumbnail, and JSON reports for /Experiments/godot-material-mmd/."""
import argparse
import json
from pathlib import Path

from PIL import Image


def save_webp(src: Path, dst: Path, size: tuple[int, int], quality: int = 86):
    dst.parent.mkdir(parents=True, exist_ok=True)
    im = Image.open(src).convert("RGB")
    if im.size != size:
        im = im.resize(size, Image.LANCZOS)
    im.save(dst, format="WEBP", quality=quality, method=4)


def make_thumbnail(out_root: Path, dst_path: Path):
    canvas = Image.new("RGB", (960, 540), (14, 17, 23))
    chars = ["hayakawa", "kiana_hof", "furina", "firefly", "ellen_campus", "bronya", "kiana", "mei", "theresa", "himeko"]
    tw, th = 192, 270
    for idx, slug in enumerate(chars):
        p = out_root / "godot_pass3" / f"{slug}_face.png"
        if not p.is_file():
            continue
        im = Image.open(p).convert("RGB")
        w, h = im.size
        crop_w = int(h * (tw / th))
        x0 = max(0, (w - crop_w) // 2)
        im = im.crop((x0, 0, x0 + crop_w, h)).resize((tw, th), Image.LANCZOS)
        col = idx % 5
        row = idx // 5
        canvas.paste(im, (col * tw, row * th))
    canvas.save(dst_path, format="PNG", optimize=True)


def export_matrix_webps(cap_root: Path, matrix_root: Path, characters: list[dict], portrait_sz: tuple[int, int], face_sz: tuple[int, int], quality: int) -> int:
    # Build exact list of matrix subdirs matching captures/ layout
    subdirs = [
        "blender/raw/albedo",
        "godot_after/raw/albedo",
        "godot_before/raw/albedo",
        "godot_before/raw/k1_s1/lighting",
        "godot_before/raw/k1_s1/detail",
        "godot_before/raw/k1_s1/lit",
    ]
    for side in ("blender", "godot_after"):
        for combo in ("k1_s1", "k1_s0", "k0_s1", "k0_s0"):
            for mode in ("lighting", "detail", "lit"):
                subdirs.append(f"{side}/raw/{combo}/{mode}")
        for mode in ("lighting", "detail", "lit"):
            subdirs.append(f"{side}/agx/k1_s1/{mode}")
    if (cap_root / "godot_face_toon").is_dir():
        subdirs.append("godot_face_toon/raw/albedo")
        for mode in ("lighting", "detail", "lit"):
            subdirs.append(f"godot_face_toon/raw/k1_s1/{mode}")

    count = 0
    for sub in subdirs:
        src_dir = cap_root / sub
        dst_dir = matrix_root / sub
        for c in characters:
            slug = c["slug"]
            for view in ("front", "face", "back"):
                sp = src_dir / f"{slug}_{view}.png"
                if not sp.is_file():
                    raise FileNotFoundError(f"Missing matrix capture: {sp}")
                sz = face_sz if view == "face" else portrait_sz
                save_webp(sp, dst_dir / f"{slug}_{view}.webp", sz, quality=quality)
                count += 1
    return count


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=r"D:\Github\output\godot-material-mmd")
    ap.add_argument("--exp-dir", default=r"D:\Github\GoDotProjects-worktrees\Godot-Material-MMD\hub\web\user\Experiments\godot-material-mmd")
    args = ap.parse_args()

    out_root = Path(args.root)
    exp_dir = Path(args.exp_dir)
    cap_root = out_root / "captures"
    spec = json.loads((out_root / "shot_spec.json").read_text(encoding="utf-8"))
    parity = json.loads((out_root / "parity_report.json").read_text(encoding="utf-8"))
    metrics_path = cap_root / "metrics.json"
    metrics = json.loads(metrics_path.read_text(encoding="utf-8"))

    # 1) Legacy 120 showcase WebPs (keeps contract tests and 3-way assets intact)
    shots_count = 0
    for c in spec["characters"]:
        slug = c["slug"]
        for view in ("front", "face", "back"):
            sz = (600, 600) if view == "face" else (600, 800)
            mapping = [
                (out_root / "blender_ref" / f"{slug}_{view}.png", exp_dir / "shots" / "blender" / f"{slug}_{view}.webp"),
                (out_root / "godot_pass1" / f"{slug}_{view}.png", exp_dir / "shots" / "godot_pass1" / f"{slug}_{view}.webp"),
                (out_root / "godot_pass3" / f"{slug}_{view}.png", exp_dir / "shots" / "godot_final" / f"{slug}_{view}.webp"),
                (out_root / "diff" / "pass3" / f"{slug}_{view}_diff.png", exp_dir / "shots" / "diff" / f"{slug}_{view}.webp"),
            ]
            for src, dst in mapping:
                if not src.is_file():
                    raise FileNotFoundError(f"Missing image: {src}")
                save_webp(src, dst, sz, quality=86)
                shots_count += 1

    # 2) Paragon matrix WebPs with automatic size budget check (<= 18 MB)
    matrix_root = exp_dir / "shots" / "matrix"
    matrix_count = export_matrix_webps(cap_root, matrix_root, spec["characters"], (450, 600), (450, 450), 80)

    # 3) Contact sheet + hero 4-mode sheets
    sheet_src = out_root / "pass3_vs_blender.png"
    if sheet_src.is_file():
        im = Image.open(sheet_src).convert("RGB")
        if im.width > 1600:
            im = im.resize((1600, int(im.height * (1600 / im.width))), Image.LANCZOS)
        (exp_dir / "shots").mkdir(parents=True, exist_ok=True)
        im.save(exp_dir / "shots" / "contact_pass3_vs_blender.webp", format="WEBP", quality=84)

    for hero_name in ("cmp_furina_face_4modes", "cmp_hayakawa_face_4modes"):
        hp = cap_root / "sheets" / f"{hero_name}.png"
        if hp.is_file():
            im = Image.open(hp).convert("RGB")
            if im.width > 1200:
                im = im.resize((1200, int(im.height * (1200 / im.width))), Image.LANCZOS)
            im.save(exp_dir / "shots" / f"{hero_name}.webp", format="WEBP", quality=82)

    make_thumbnail(out_root, exp_dir / "thumbnail.png")

    # 4) Write data/metrics.json, data/parity-report.json, data/marmoset-slots.json
    data_dir = exp_dir / "data"
    data_dir.mkdir(parents=True, exist_ok=True)
    (data_dir / "metrics.json").write_text(json.dumps(metrics, indent=2, ensure_ascii=False), encoding="utf-8")

    chars_public = metrics["characters"]
    public_report = {
        "schemaVersion": 1,
        "generatedAt": "2026-12-22",
        "branch": "Godot-Material-MMD",
        "blenderVersion": spec.get("blender_version", "4.3.2"),
        "godotVersion": "4.7.2",
        "renderer": "Vulkan Forward+ (MSAA 4X, 4096 Shadow Atlas)",
        "marmosetStatus": metrics["marmosetStatus"],
        "upstreamFixes": metrics["upstreamFixes"],
        "characters": chars_public,
        "passes": parity["passes"],
    }
    (data_dir / "parity-report.json").write_text(json.dumps(public_report, indent=2, ensure_ascii=False), encoding="utf-8")

    slots = []
    for c in chars_public:
        for view in ("front", "face", "back"):
            slots.append({
                "slug": c["slug"],
                "view": view,
                "expectedPathWebp": f"shots/marmoset/{c['slug']}_{view}.webp",
                "expectedPathPng": f"shots/marmoset/{c['slug']}_{view}.png",
                "status": "pending_toolbag",
                "width": c["shots"][view]["width"],
                "height": c["shots"][view]["height"],
                "fovVDeg": c["shots"][view]["fov_v_deg"],
                "camPos": c["shots"][view]["cam_pos"],
                "camTarget": c["shots"][view]["cam_target"],
            })
    marmoset_manifest = {
        "schemaVersion": 1,
        "status": "pending_toolbag",
        "populatedCount": 0,
        "totalSlots": len(slots),
        "reason": "Marmoset Toolbag not installed on G16-7630 or alexkang-work; AlexKang PC unreachable.",
        "slots": slots,
    }
    (data_dir / "marmoset-slots.json").write_text(json.dumps(marmoset_manifest, indent=2, ensure_ascii=False), encoding="utf-8")

    total_bytes = sum(p.stat().st_size for p in exp_dir.rglob("*") if p.is_file())
    total_mb = total_bytes / (1024 * 1024)
    if total_mb > 18.0:
        print(f"BUDGET_RETRY total_mb={total_mb:.2f} > 18.0, re-encoding matrix to 384px q=76...")
        export_matrix_webps(cap_root, matrix_root, spec["characters"], (384, 512), (384, 384), 76)
        total_bytes = sum(p.stat().st_size for p in exp_dir.rglob("*") if p.is_file())
        total_mb = total_bytes / (1024 * 1024)

    print(f"PUBLISHED_EXPERIMENT_ASSETS showcase={shots_count} matrix={matrix_count} slots={len(slots)} total_mb={total_mb:.2f}")


if __name__ == "__main__":
    main()
