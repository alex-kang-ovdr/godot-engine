"""Quantitative Blender vs Godot parity measurement + diff heatmaps + contact sheets."""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont


def load_rgb(path: Path) -> np.ndarray:
    return np.asarray(Image.open(path).convert("RGB"), dtype=np.float32)


def sample_corner_bg(arr: np.ndarray, patch: int = 16) -> np.ndarray:
    """Use top-left and top-right corners to avoid character shoulders on face close-ups."""
    h, w, _ = arr.shape
    p = min(patch, h // 4, w // 4)
    corners = np.concatenate([
        arr[:p, :p].reshape(-1, 3),
        arr[:p, -p:].reshape(-1, 3),
    ], axis=0)
    return np.median(corners, axis=0)


def luma(arr: np.ndarray) -> np.ndarray:
    return arr[..., 0] * 0.2126 + arr[..., 1] * 0.7152 + arr[..., 2] * 0.0722


def compute_ssim_gray(a: np.ndarray, b: np.ndarray) -> float:
    """Global windowed SSIM approximation using 8x8 mean/var/cov."""
    if a.size == 0 or a.shape != b.shape:
        return 0.0
    c1 = (0.01 * 255.0) ** 2
    c2 = (0.03 * 255.0) ** 2
    h, w = a.shape
    bh, bw = max(1, h // 8), max(1, w // 8)
    hh, ww = bh * 8, bw * 8
    a_blk = a[:hh, :ww].reshape(bh, 8, bw, 8)
    b_blk = b[:hh, :ww].reshape(bh, 8, bw, 8)
    mu_a = a_blk.mean(axis=(1, 3))
    mu_b = b_blk.mean(axis=(1, 3))
    va = a_blk.var(axis=(1, 3))
    vb = b_blk.var(axis=(1, 3))
    cov = ((a_blk - mu_a[:, None, :, None]) * (b_blk - mu_b[:, None, :, None])).mean(axis=(1, 3))
    num = (2.0 * mu_a * mu_b + c1) * (2.0 * cov + c2)
    den = (mu_a ** 2 + mu_b ** 2 + c1) * (va + vb + c2)
    return float(np.mean(num / np.maximum(den, 1e-6)))


def foreground_mask(arr: np.ndarray, bg: np.ndarray, thresh: float = 10.0) -> np.ndarray:
    dist = np.linalg.norm(arr - bg[None, None, :], axis=2)
    return dist > thresh


def make_diff_heatmap(ref: np.ndarray, cand: np.ndarray, out_path: Path, gain: float = 3.0):
    diff = np.abs(ref - cand)
    mag = np.clip(diff.mean(axis=2) * gain, 0.0, 255.0)
    # Cool-to-hot RGB ramp
    t = mag / 255.0
    r = np.clip(t * 2.2, 0.0, 1.0)
    g = np.clip(np.where(t < 0.5, t * 2.0, 2.0 - t * 2.0), 0.0, 1.0)
    b = np.clip(1.0 - t * 2.0, 0.0, 1.0) * 0.6
    out = np.stack([r, g, b], axis=2)
    Image.fromarray((out * 255.0).astype(np.uint8), mode="RGB").save(out_path)


def measure_pair(ref_path: Path, cand_path: Path, diff_path: Path | None = None) -> dict:
    ref = load_rgb(ref_path)
    cand = load_rgb(cand_path)
    if ref.shape != cand.shape:
        cand = np.asarray(Image.fromarray(cand.astype(np.uint8)).resize((ref.shape[1], ref.shape[0]), Image.BILINEAR), dtype=np.float32)

    bg_ref = sample_corner_bg(ref)
    bg_cand = sample_corner_bg(cand)
    bg_rgb_delta = float(np.abs(bg_ref - bg_cand).mean())

    m_ref = foreground_mask(ref, bg_ref, 10.0)
    m_cand = foreground_mask(cand, bg_cand, 10.0)
    inter = float(np.logical_and(m_ref, m_cand).sum())
    union = float(np.logical_or(m_ref, m_cand).sum())
    iou = inter / union if union > 0 else 1.0

    # Shared foreground mask for color delta
    shared = np.logical_and(m_ref, m_cand)
    if shared.sum() < 10:
        shared = m_ref if m_ref.sum() >= 10 else np.ones(ref.shape[:2], dtype=bool)

    l_ref = luma(ref)
    l_cand = luma(cand)
    fg_luma_ref = float(l_ref[m_ref].mean()) if m_ref.sum() > 0 else 0.0
    fg_luma_cand = float(l_cand[m_cand].mean()) if m_cand.sum() > 0 else 0.0
    fg_luma_delta = fg_luma_cand - fg_luma_ref

    mean_rgb_ref = ref[m_ref].mean(axis=0) if m_ref.sum() > 0 else bg_ref
    mean_rgb_cand = cand[m_cand].mean(axis=0) if m_cand.sum() > 0 else bg_cand
    fg_mean_rgb_delta = float(np.abs(mean_rgb_ref - mean_rgb_cand).mean())
    fg_mae = float(np.abs(ref[shared] - cand[shared]).mean())

    # SSIM on union foreground bounding box
    ys, xs = np.where(np.logical_or(m_ref, m_cand))
    if len(ys) > 16:
        y0, y1 = int(ys.min()), int(ys.max()) + 1
        x0, x1 = int(xs.min()), int(xs.max()) + 1
        ssim_val = compute_ssim_gray(l_ref[y0:y1, x0:x1], l_cand[y0:y1, x0:x1])
    else:
        ssim_val = compute_ssim_gray(l_ref, l_cand)

    sh_ratio_ref = float((l_ref[m_ref] < 95.0).mean()) if m_ref.sum() > 0 else 0.0
    sh_ratio_cand = float((l_cand[m_cand] < 95.0).mean()) if m_cand.sum() > 0 else 0.0

    if diff_path is not None:
        make_diff_heatmap(ref, cand, diff_path, gain=3.0)

    return {
        "bg_rgb_blender": [round(float(x), 1) for x in bg_ref],
        "bg_rgb_godot": [round(float(x), 1) for x in bg_cand],
        "bg_rgb_delta": round(bg_rgb_delta, 2),
        "silhouette_iou": round(iou, 4),
        "fg_luma_blender": round(fg_luma_ref, 2),
        "fg_luma_godot": round(fg_luma_cand, 2),
        "fg_luma_delta": round(fg_luma_delta, 2),
        "fg_mean_rgb_delta": round(fg_mean_rgb_delta, 2),
        "fg_mae": round(fg_mae, 2),
        "ssim": round(ssim_val, 4),
        "shadow_ratio_blender": round(sh_ratio_ref, 4),
        "shadow_ratio_godot": round(sh_ratio_cand, 4),
    }


def make_contact_sheet(spec: dict, ref_dir: Path, cand_dir: Path, diff_dir: Path, pass_name: str, metrics_by_key: dict, out_path: Path):
    chars = spec["characters"]
    cell_w, cell_h = 210, 280
    hdr_h = 44
    cols = 6  # (B-front, G-front, D-front, B-face, G-face, D-face)
    canvas = Image.new("RGB", (cols * cell_w + 180, len(chars) * (cell_h + 6) + hdr_h), (22, 24, 30))
    draw = ImageDraw.Draw(canvas)
    headers = ["Blender Front", f"Godot {pass_name} F", "Diff F", "Blender Face", f"Godot {pass_name} Face", "Diff Face"]
    for ci, htxt in enumerate(headers):
        draw.text((184 + ci * cell_w + 8, 12), htxt, fill=(225, 232, 245))

    for ri, c in enumerate(chars):
        slug = c["slug"]
        y = hdr_h + ri * (cell_h + 6)
        mf = metrics_by_key.get(f"{slug}_front", {})
        mfa = metrics_by_key.get(f"{slug}_face", {})
        draw.text((8, y + 18), slug, fill=(255, 255, 255))
        draw.text((8, y + 40), f"F IoU={mf.get('silhouette_iou', 0):.3f}", fill=(170, 210, 255))
        draw.text((8, y + 58), f"F MAE={mf.get('fg_mae', 0):.1f}", fill=(170, 210, 255))
        draw.text((8, y + 76), f"F SSIM={mf.get('ssim', 0):.3f}", fill=(170, 210, 255))
        draw.text((8, y + 102), f"Fa IoU={mfa.get('silhouette_iou', 0):.3f}", fill=(255, 215, 160))
        draw.text((8, y + 120), f"Fa MAE={mfa.get('fg_mae', 0):.1f}", fill=(255, 215, 160))
        draw.text((8, y + 138), f"Fa SSIM={mfa.get('ssim', 0):.3f}", fill=(255, 215, 160))

        imgs = [
            ref_dir / f"{slug}_front.png",
            cand_dir / f"{slug}_front.png",
            diff_dir / f"{slug}_front_diff.png",
            ref_dir / f"{slug}_face.png",
            cand_dir / f"{slug}_face.png",
            diff_dir / f"{slug}_face_diff.png",
        ]
        for ci, ip in enumerate(imgs):
            if ip.is_file():
                im = Image.open(ip).convert("RGB")
                im.thumbnail((cell_w - 4, cell_h - 4), Image.LANCZOS)
                px = 180 + ci * cell_w + (cell_w - im.width) // 2
                py = y + (cell_h - im.height) // 2
                canvas.paste(im, (px, py))

    canvas.save(out_path)


def summarize(shots: list[dict]) -> dict:
    if not shots:
        return {}
    keys = ["bg_rgb_delta", "silhouette_iou", "fg_luma_delta", "fg_mean_rgb_delta", "fg_mae", "ssim"]
    out = {}
    for k in keys:
        vals = [abs(s[k]) if k == "fg_luma_delta" else s[k] for s in shots]
        out[f"mean_abs_{k}" if k == "fg_luma_delta" else f"mean_{k}"] = round(float(np.mean(vals)), 4)
    out["shot_count"] = len(shots)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=r"D:\Github\output\godot-material-mmd")
    ap.add_argument("--pass-name", required=True)
    ap.add_argument("--cand-dir", required=True)
    ap.add_argument("--report", default=None)
    args = ap.parse_args()

    root = Path(args.root)
    spec = json.loads((root / "shot_spec.json").read_text(encoding="utf-8"))
    ref_dir = root / "blender_ref"
    cand_dir = Path(args.cand_dir)
    diff_dir = root / "diff" / args.pass_name
    diff_dir.mkdir(parents=True, exist_ok=True)

    metrics_by_key = {}
    per_shot = []
    for c in spec["characters"]:
        slug = c["slug"]
        for view in ("front", "face", "back"):
            rp = ref_dir / f"{slug}_{view}.png"
            cp = cand_dir / f"{slug}_{view}.png"
            if not rp.is_file() or not cp.is_file():
                continue
            dp = diff_dir / f"{slug}_{view}_diff.png"
            m = measure_pair(rp, cp, dp)
            rec = {"slug": slug, "view": view, **m}
            per_shot.append(rec)
            metrics_by_key[f"{slug}_{view}"] = m

    summary = summarize(per_shot)
    sheet_path = root / f"{args.pass_name}_vs_blender.png"
    make_contact_sheet(spec, ref_dir, cand_dir, diff_dir, args.pass_name, metrics_by_key, sheet_path)

    report_path = Path(args.report) if args.report else (root / "parity_report.json")
    full = {}
    if report_path.is_file():
        full = json.loads(report_path.read_text(encoding="utf-8"))
    full.setdefault("passes", {})
    full["passes"][args.pass_name] = {
        "summary": summary,
        "shots": per_shot,
    }
    report_path.write_text(json.dumps(full, indent=2, ensure_ascii=False), encoding="utf-8")

    print(f"PARITY_{args.pass_name.upper()} {json.dumps(summary)}")
    # Print worst 5 shots by fg_mae
    worst = sorted(per_shot, key=lambda x: x["fg_mae"], reverse=True)[:5]
    for w in worst:
        print(f"  WORST {w['slug']}_{w['view']}: iou={w['silhouette_iou']} mae={w['fg_mae']} ssim={w['ssim']} luma_d={w['fg_luma_delta']} rgb_d={w['fg_mean_rgb_delta']}")


if __name__ == "__main__":
    main()
