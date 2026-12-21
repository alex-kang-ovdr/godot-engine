"""Package optimized WebP showcase comparison shots, thumbnail, and JSON reports for /Experiments/godot-material-mmd/."""
import argparse
import json
from pathlib import Path

from PIL import Image


def save_webp(src: Path, dst: Path, size: tuple[int, int], quality: int = 88):
    dst.parent.mkdir(parents=True, exist_ok=True)
    im = Image.open(src).convert("RGB")
    if im.size != size:
        im = im.resize(size, Image.LANCZOS)
    im.save(dst, format="WEBP", quality=quality, method=4)


def make_thumbnail(out_root: Path, dst_path: Path):
    # Clean 960x540 5x2 showcase collage of Pass 3 Godot Final Front/Face portraits
    canvas = Image.new("RGB", (960, 540), (14, 17, 23))
    chars = ["hayakawa", "kiana_hof", "furina", "firefly", "ellen_campus", "bronya", "kiana", "mei", "theresa", "himeko"]
    tw, th = 192, 270
    for idx, slug in enumerate(chars):
        p = out_root / "godot_pass3" / f"{slug}_face.png"
        if not p.is_file():
            continue
        im = Image.open(p).convert("RGB")
        # Crop square to portrait ratio (192:270 -> center crop 640x900)
        w, h = im.size
        crop_w = int(h * (tw / th))
        x0 = max(0, (w - crop_w) // 2)
        im = im.crop((x0, 0, x0 + crop_w, h)).resize((tw, th), Image.LANCZOS)
        col = idx % 5
        row = idx // 5
        canvas.paste(im, (col * tw, row * th))
    canvas.save(dst_path, format="PNG", optimize=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=r"D:\Github\output\godot-material-mmd")
    ap.add_argument("--exp-dir", default=r"D:\Github\GoDotProjects-worktrees\Godot-Material-MMD\hub\web\user\Experiments\godot-material-mmd")
    args = ap.parse_args()

    out_root = Path(args.root)
    exp_dir = Path(args.exp_dir)
    spec = json.loads((out_root / "shot_spec.json").read_text(encoding="utf-8"))
    parity = json.loads((out_root / "parity_report.json").read_text(encoding="utf-8"))

    # Copy optimized showcase images (120 WebPs)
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
                save_webp(src, dst, sz, quality=88)
                shots_count += 1

    # Also copy Pass 3 contact sheet as WebP for quick overview
    sheet_src = out_root / "pass3_vs_blender.png"
    if sheet_src.is_file():
        im = Image.open(sheet_src).convert("RGB")
        if im.width > 1600:
            new_h = int(im.height * (1600 / im.width))
            im = im.resize((1600, new_h), Image.LANCZOS)
        (exp_dir / "shots").mkdir(parents=True, exist_ok=True)
        im.save(exp_dir / "shots" / "contact_pass3_vs_blender.webp", format="WEBP", quality=86)

    make_thumbnail(out_root, exp_dir / "thumbnail.png")

    # Write sanitized data/parity-report.json
    data_dir = exp_dir / "data"
    data_dir.mkdir(parents=True, exist_ok=True)
    chars_public = []
    for c in spec["characters"]:
        chars_public.append({
            "slug": c["slug"],
            "display_name": c["display_name"],
            "collection": c["collection"],
            "verts": c["verts"],
            "tris": c["tris"],
            "material_count": c["material_count"],
            "height_m": c["height_m"],
            "lighting": c["lighting"],
            "shader_defaults": c["shader_defaults"],
            "shots": {
                v: {
                    "width": c["shots"][v]["width"],
                    "height": c["shots"][v]["height"],
                    "lens_mm": c["shots"][v]["lens_mm"],
                    "fov_v_deg": c["shots"][v]["fov_v_deg"],
                    "cam_pos": c["shots"][v]["cam_pos"],
                    "cam_target": c["shots"][v]["cam_target"],
                }
                for v in ("front", "face", "back")
            },
        })

    public_report = {
        "schemaVersion": 1,
        "generatedAt": "2026-12-22",
        "branch": "Godot-Material-MMD",
        "blenderVersion": spec.get("blender_version", "4.3.2"),
        "godotVersion": "4.7.2",
        "renderer": "Vulkan Forward+ (MSAA 4X, 4096 Shadow Atlas)",
        "marmosetStatus": {
            "installed": False,
            "reason": "AlexKang PC offline (unreachable); Marmoset Toolbag not installed on G16-7630 or alexkang-work.",
            "dropInDir": "shots/marmoset/",
            "naming": "<slug>_<view>.webp (or .png)",
        },
        "upstreamFixes": [
            "bronya / kiana / mei / theresa / hayakawa: original ezCloth-chat Blender scripts deleted KeySun & FillSun during import cleanup; re-rendered canonical lit references from staged GLBs.",
            "furina / ellen_campus: skipped opaque sphere-map specular overlay shells (髮+ using spa_h.png) that turned hair solid black / Z-fought.",
            "kiana_hof_back / hayakawa_face: added mmd_toon_cull_back.gdshader honoring manifest double_sided=false so single-sided inner cape & morph backfaces no longer occlude outer surfaces.",
            "world_ambient_scale=0.86: matched Blender 4.3 EEVEE Next measured world diffuse probe response (0.1046 vs analytical 0.1217).",
        ],
        "characters": chars_public,
        "passes": parity["passes"],
    }
    (data_dir / "parity-report.json").write_text(json.dumps(public_report, indent=2, ensure_ascii=False), encoding="utf-8")

    # Write data/marmoset-slots.json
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
    print(f"PUBLISHED_EXPERIMENT_ASSETS images={shots_count} slots={len(slots)} total_mb={total_bytes / (1024 * 1024):.2f}")


if __name__ == "__main__":
    main()
