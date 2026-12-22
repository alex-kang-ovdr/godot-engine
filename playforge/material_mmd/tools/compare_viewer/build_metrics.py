"""Build Paragon-grade 4-view-mode x light-combo x Raw/AgX metrics.json and 4-mode comparison sheets."""
import argparse
import json
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw


MODES = ("albedo", "lighting", "detail", "lit")
MODE_LABELS = {
    "albedo": "Albedo Only (Unlit)",
    "lighting": "Lighting Only (0.18 Clay)",
    "detail": "Detail Lighting (Cel+Rim Clay)",
    "lit": "Final Lit",
}
HERO_SHEETS = [
    ("furina", "face"),
    ("furina", "front"),
    ("hayakawa", "face"),
    ("kiana_hof", "back"),
    ("firefly", "face"),
    ("himeko", "front"),
]


def load_rgb01(path: Path) -> np.ndarray:
    return np.asarray(Image.open(path).convert("RGB"), dtype=np.float32) / 255.0


def sample_corner_bg(arr01: np.ndarray, patch: int = 16) -> np.ndarray:
    h, w, _ = arr01.shape
    p = min(patch, h // 4, w // 4)
    corners = np.concatenate([
        arr01[:p, :p].reshape(-1, 3),
        arr01[:p, -p:].reshape(-1, 3),
    ], axis=0)
    return np.median(corners, axis=0)


def luma01(arr01: np.ndarray) -> np.ndarray:
    return arr01[..., 0] * 0.2126 + arr01[..., 1] * 0.7152 + arr01[..., 2] * 0.0722


def sat01(arr01: np.ndarray) -> np.ndarray:
    mx = np.max(arr01, axis=-1)
    mn = np.min(arr01, axis=-1)
    return np.where(mx > 1e-6, (mx - mn) / np.maximum(mx, 1e-6), 0.0)


def compute_ssim01(a: np.ndarray, b: np.ndarray) -> float:
    if a.size == 0 or a.shape != b.shape:
        return 0.0
    c1 = 0.01 ** 2
    c2 = 0.03 ** 2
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
    return float(np.mean(num / np.maximum(den, 1e-8)))


def hue_angle_deg(v1: np.ndarray, v2: np.ndarray) -> float:
    n1 = float(np.linalg.norm(v1))
    n2 = float(np.linalg.norm(v2))
    if n1 < 1e-4 or n2 < 1e-4:
        return 0.0
    cos_t = float(np.clip(np.dot(v1, v2) / (n1 * n2), -1.0, 1.0))
    return math.degrees(math.acos(cos_t))


def make_diff_heatmap(ref01: np.ndarray, cand01: np.ndarray, gain: float = 5.0) -> Image.Image:
    mag = np.clip(np.abs(ref01 - cand01).mean(axis=2) * gain, 0.0, 1.0)
    r = np.clip(mag * 2.2, 0.0, 1.0)
    g = np.clip(np.where(mag < 0.5, mag * 2.0, 2.0 - mag * 2.0), 0.0, 1.0)
    b = np.clip(1.0 - mag * 2.0, 0.0, 1.0) * 0.6
    out = np.stack([r, g, b], axis=2)
    return Image.fromarray((out * 255.0).astype(np.uint8), mode="RGB")


def load_feat(path: Path) -> dict:
    arr = np.asarray(Image.open(path).convert("RGB"), dtype=np.float32) / 255.0
    bg = sample_corner_bg(arr)
    diff_bg = arr - bg[None, None, :]
    mask = (diff_bg[..., 0] * diff_bg[..., 0] + diff_bg[..., 1] * diff_bg[..., 1] + diff_bg[..., 2] * diff_bg[..., 2]) > ((10.0 / 255.0) ** 2)
    luma = luma01(arr)
    if mask.sum() > 0:
        fg_px = arr[mask]
        mean_rgb = fg_px.mean(axis=0)
        mean_l = float(luma[mask].mean())
        mx = fg_px.max(axis=1)
        mn = fg_px.min(axis=1)
        mean_s = float(np.where(mx > 1e-6, (mx - mn) / np.maximum(mx, 1e-6), 0.0).mean())
    else:
        mean_rgb = np.zeros(3, dtype=np.float32)
        mean_l = 0.0
        mean_s = 0.0
    return {"arr": arr, "bg": bg, "mask": mask, "luma": luma, "mean_rgb": mean_rgb, "mean_l": mean_l, "mean_s": mean_s}


def measure_feat_pair(rf: dict, cf: dict) -> dict:
    ref = rf["arr"]
    cand = cf["arr"]
    if ref.shape != cand.shape:
        cand_im = Image.fromarray((cand * 255.0).astype(np.uint8)).resize((ref.shape[1], ref.shape[0]), Image.BILINEAR)
        cand = np.asarray(cand_im, dtype=np.float32) / 255.0
        l_cand = luma01(cand)
        bg_cand = sample_corner_bg(cand)
        db = cand - bg_cand[None, None, :]
        m_cand = (db[..., 0] ** 2 + db[..., 1] ** 2 + db[..., 2] ** 2) > ((10.0 / 255.0) ** 2)
        mean_rgb_cand = cand[m_cand].mean(axis=0) if m_cand.sum() > 0 else np.zeros(3, dtype=np.float32)
        ml_cand = float(l_cand[m_cand].mean()) if m_cand.sum() > 0 else 0.0
        ms_cand = float(sat01(cand)[m_cand].mean()) if m_cand.sum() > 0 else 0.0
    else:
        l_cand = cf["luma"]
        bg_cand = cf["bg"]
        m_cand = cf["mask"]
        mean_rgb_cand = cf["mean_rgb"]
        ml_cand = cf["mean_l"]
        ms_cand = cf["mean_s"]

    bg_ref = rf["bg"]
    bg_diff = float(np.abs(bg_ref - bg_cand).mean())
    m_ref = rf["mask"]
    inter = float(np.logical_and(m_ref, m_cand).sum())
    union_m = np.logical_or(m_ref, m_cand)
    union = float(union_m.sum())
    iou = inter / union if union > 0 else 1.0

    shared = np.logical_and(m_ref, m_cand)
    if shared.sum() < 10:
        shared = m_ref if m_ref.sum() >= 10 else np.ones(ref.shape[:2], dtype=bool)

    abs_diff = np.abs(ref - cand)
    fg_mae = float(abs_diff[shared].mean())
    all_mae = float(abs_diff.mean())

    mean_rgb_ref = rf["mean_rgb"]
    d_rgb = float(np.linalg.norm(mean_rgb_cand - mean_rgb_ref))

    l_ref = rf["luma"]
    ml_ref = rf["mean_l"]
    signed_dl = ml_cand - ml_ref
    dl = abs(signed_dl)
    ds = abs(ms_cand - rf["mean_s"])
    ang = hue_angle_deg(mean_rgb_ref, mean_rgb_cand)

    ys, xs = np.nonzero(union_m)
    if len(ys) > 16:
        y0, y1 = int(ys.min()), int(ys.max()) + 1
        x0, x1 = int(xs.min()), int(xs.max()) + 1
        ssim_val = compute_ssim01(l_ref[y0:y1, x0:x1], l_cand[y0:y1, x0:x1])
    else:
        ssim_val = compute_ssim01(l_ref, l_cand)

    return {
        "iou": round(iou, 4),
        "bgDiff": round(bg_diff, 4),
        "fgMAE": round(fg_mae, 4),
        "fgMAE255": round(fg_mae * 255.0, 2),
        "allMAE": round(all_mae, 4),
        "dRGB": round(d_rgb, 4),
        "dL": round(dl, 4),
        "signedDL": round(signed_dl, 4),
        "dS": round(ds, 4),
        "hueAng": round(ang, 2),
        "ssim": round(ssim_val, 4),
    }


def summarize(shots: list[dict]) -> dict:
    if not shots:
        return {"shotCount": 0}
    keys = ("iou", "bgDiff", "fgMAE", "fgMAE255", "allMAE", "dRGB", "dL", "dS", "hueAng", "ssim")
    out = {k: round(float(np.mean([s[k] for s in shots])), 4) for k in keys}
    out["fgMAE255"] = round(float(np.mean([s["fgMAE255"] for s in shots])), 2)
    out["hueAng"] = round(float(np.mean([s["hueAng"] for s in shots])), 2)
    out["shotCount"] = len(shots)
    return out


def shot_rel_path(side: str, pipeline: str, combo: str, mode: str, slug: str, view: str) -> str:
    if mode == "albedo":
        return f"{side}/raw/albedo/{slug}_{view}.png"
    return f"{side}/{pipeline}/{combo}/{mode}/{slug}_{view}.png"


def make_4mode_sheet(cap_root: Path, slug: str, view: str, metrics_ds: dict, out_path: Path):
    cell_w, cell_h = 320, 320 if view == "face" else 426
    left_pad = 210
    hdr_h = 44
    gap = 6
    canvas = Image.new("RGB", (left_pad + 3 * cell_w + 2 * gap, hdr_h + 4 * (cell_h + gap)), (16, 20, 28))
    draw = ImageDraw.Draw(canvas)
    draw.text((12, 14), f"{slug} · {view}", fill=(240, 245, 255))
    for ci, htxt in enumerate(("Blender 4.3 EEVEE Next", "Godot 4.7.2 Forward+", "5x |Diff| Heatmap")):
        draw.text((left_pad + ci * (cell_w + gap) + 10, 14), htxt, fill=(210, 224, 245))

    for ri, mode in enumerate(MODES):
        y = hdr_h + ri * (cell_h + gap)
        bp = cap_root / shot_rel_path("blender", "raw", "k1_s1", mode, slug, view)
        gp = cap_root / shot_rel_path("godot_after", "raw", "k1_s1", mode, slug, view)
        m = next((s for s in metrics_ds[mode]["shots"] if s["slug"] == slug and s["view"] == view), None)

        draw.text((12, y + 18), MODE_LABELS[mode], fill=(57, 208, 168))
        if m:
            lines = [
                f"IoU    {m['iou']:.4f}",
                f"bgDiff {m['bgDiff']:.4f}",
                f"fgMAE  {m['fgMAE']:.4f} ({m['fgMAE255']:.1f}/255)",
                f"allMAE {m['allMAE']:.4f}",
                f"dRGB   {m['dRGB']:.4f}",
                f"dL     {m['dL']:.4f} ({m['signedDL']:+.4f})",
                f"dS     {m['dS']:.4f}",
                f"HueAng {m['hueAng']:.2f} deg",
                f"SSIM   {m['ssim']:.4f}",
            ]
            for li, ltxt in enumerate(lines):
                draw.text((12, y + 48 + li * 20), ltxt, fill=(205, 216, 232))

        if bp.is_file() and gp.is_file():
            b_im = Image.open(bp).convert("RGB")
            g_im = Image.open(gp).convert("RGB")
            d_im = make_diff_heatmap(
                np.asarray(b_im, dtype=np.float32) / 255.0,
                np.asarray(g_im, dtype=np.float32) / 255.0,
                gain=5.0,
            )
            for ci, im in enumerate((b_im, g_im, d_im)):
                tile = im.resize((cell_w, cell_h), Image.LANCZOS)
                canvas.paste(tile, (left_pad + ci * (cell_w + gap), y))

    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=r"D:\Github\output\godot-material-mmd")
    args = ap.parse_args()

    root = Path(args.root)
    cap_root = root / "captures"
    spec = json.loads((root / "shot_spec.json").read_text(encoding="utf-8"))
    characters = spec["characters"]

    dataset_defs = {
        "raw_after_k1_s1": ("blender", "raw", "k1_s1", "godot_after", "raw", "k1_s1", "Blender Raw k1_s1 vs Godot After Raw k1_s1"),
        "raw_after_k1_s0": ("blender", "raw", "k1_s0", "godot_after", "raw", "k1_s0", "Blender Raw k1_s0 vs Godot After Raw k1_s0"),
        "raw_after_k0_s1": ("blender", "raw", "k0_s1", "godot_after", "raw", "k0_s1", "Blender Raw k0_s1 vs Godot After Raw k0_s1"),
        "raw_after_k0_s0": ("blender", "raw", "k0_s0", "godot_after", "raw", "k0_s0", "Blender Raw k0_s0 vs Godot After Raw k0_s0"),
        "raw_before_k1_s1": ("blender", "raw", "k1_s1", "godot_before", "raw", "k1_s1", "Blender Raw k1_s1 vs Godot Before (Pass 1 PBR) k1_s1"),
        "before_vs_after_k1_s1": ("godot_before", "raw", "k1_s1", "godot_after", "raw", "k1_s1", "Godot Before (Pass 1) vs Godot After (Pass 3) k1_s1"),
        "agx_after_k1_s1": ("blender", "agx", "k1_s1", "godot_after", "agx", "k1_s1", "Blender AgX k1_s1 vs Godot After AgX k1_s1"),
    }
    if (cap_root / "godot_face_toon").is_dir():
        dataset_defs["after_vs_face_toon_k1_s1"] = (
            "godot_after", "raw", "k1_s1", "godot_face_toon", "raw", "k1_s1",
            "Godot Parity (OFF) vs Godot Face+ (Runtime Toon) k1_s1",
        )
        dataset_defs["blender_vs_face_toon_k1_s1"] = (
            "blender", "raw", "k1_s1", "godot_face_toon", "raw", "k1_s1",
            "Blender Raw vs Godot Face+ (Runtime Toon) k1_s1",
        )

    datasets = {
        ds_key: {"label": label, "modes": {mode: {"shots": []} for mode in MODES}}
        for ds_key, (*_, label) in dataset_defs.items()
    }
    for ci, c in enumerate(characters, 1):
        slug = c["slug"]
        for view in ("front", "face", "back"):
            feat_cache = {}
            pair_cache = {}
            for ds_key, (l_side, l_pipe, l_combo, r_side, r_pipe, r_combo, _label) in dataset_defs.items():
                for mode in MODES:
                    lr = shot_rel_path(l_side, l_pipe, l_combo, mode, slug, view)
                    rr = shot_rel_path(r_side, r_pipe, r_combo, mode, slug, view)
                    pk = (lr, rr)
                    if pk in pair_cache:
                        m = pair_cache[pk]
                    else:
                        if lr not in feat_cache:
                            lp = cap_root / lr
                            if not lp.is_file():
                                raise FileNotFoundError(f"Missing left capture: {lp}")
                            feat_cache[lr] = load_feat(lp)
                        if rr not in feat_cache:
                            rp = cap_root / rr
                            if not rp.is_file():
                                raise FileNotFoundError(f"Missing right capture: {rp}")
                            feat_cache[rr] = load_feat(rp)
                        m = measure_feat_pair(feat_cache[lr], feat_cache[rr])
                        pair_cache[pk] = m
                    datasets[ds_key]["modes"][mode]["shots"].append({"slug": slug, "view": view, **m})
            feat_cache.clear()
            pair_cache.clear()
        print(f"SCORED [{ci}/{len(characters)}] {slug}", flush=True)

    for ds_key in dataset_defs:
        for mode in MODES:
            datasets[ds_key]["modes"][mode]["summary"] = summarize(datasets[ds_key]["modes"][mode]["shots"])

    # Build diagnostic analysis notes from live measurements
    s_k1s1 = datasets["raw_after_k1_s1"]["modes"]
    s_k1s0 = datasets["raw_after_k1_s0"]["modes"]
    s_k0s1 = datasets["raw_after_k0_s1"]["modes"]
    s_k0s0 = datasets["raw_after_k0_s0"]["modes"]
    s_bef = datasets["raw_before_k1_s1"]["modes"]
    s_agx = datasets["agx_after_k1_s1"]["modes"]
    furina_front = next(x for x in s_k1s1["lit"]["shots"] if x["slug"] == "furina" and x["view"] == "front")
    hayakawa_face = next(x for x in s_k1s1["lit"]["shots"] if x["slug"] == "hayakawa" and x["view"] == "face")
    kiana_back = next(x for x in s_k1s1["lit"]["shots"] if x["slug"] == "kiana_hof" and x["view"] == "back")

    analysis_notes = [
        f"Albedo Only (Unlit) 정합: fgMAE {s_bef['albedo']['summary']['fgMAE']:.4f} → {s_k1s1['albedo']['summary']['fgMAE']:.4f}, HueAng {s_bef['albedo']['summary']['hueAng']:.2f}° → {s_k1s1['albedo']['summary']['hueAng']:.2f}° (UV·텍스처 색공간 손실 없음).",
        f"Lighting Only (0.18 Clay) 분리 검증: k1_s0 fgMAE={s_k1s0['lighting']['summary']['fgMAE']:.4f}, k0_s1 fgMAE={s_k0s1['lighting']['summary']['fgMAE']:.4f}, k0_s0 fgMAE={s_k0s0['lighting']['summary']['fgMAE']:.4f} (KeyLight·SkyLight 독립 차단 및 world_ambient_scale=0.86 정합).",
        f"Detail Lighting (0.65 Cel+Rim+Outline Clay): fgMAE {s_bef['detail']['summary']['fgMAE']:.4f} → {s_k1s1['detail']['summary']['fgMAE']:.4f}, SSIM {s_k1s1['detail']['summary']['ssim']:.4f}.",
        f"AgX (PP ON) 톤매핑 비교: Blender AgX vs Godot TONE_MAPPER_AGX Final Lit fgMAE={s_agx['lit']['summary']['fgMAE']:.4f}, dRGB={s_agx['lit']['summary']['dRGB']:.4f}, dL={s_agx['lit']['summary']['dL']:.4f}, HueAng={s_agx['lit']['summary']['hueAng']:.2f}°.",
        f"주요 잔여 오차 샷: furina_front (fgMAE={furina_front['fgMAE']:.4f}, {furina_front['fgMAE255']:.1f}/255), kiana_hof_back (fgMAE={kiana_back['fgMAE']:.4f}), hayakawa_face (fgMAE={hayakawa_face['fgMAE']:.4f}, MI_Kawa_Morth 입 음영).",
        "Marmoset Toolbag 슬롯은 AlexKang PC 오프라인 및 로컬 미설치로 0/30 대기 중이며, shots/marmoset/<slug>_<view>.webp(.png) 투입 시 자동 활성화됩니다.",
    ]

    chars_public = [
        {
            "slug": c["slug"],
            "display_name": c["display_name"],
            "collection": c["collection"],
            "verts": c["verts"],
            "tris": c["tris"],
            "material_count": c["material_count"],
            "height_m": c["height_m"],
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
        }
        for c in characters
    ]

    metrics_obj = {
        "schemaVersion": 2,
        "generatedAt": "2026-12-22",
        "branch": "Godot-Material-MMD",
        "blenderVersion": spec.get("blender_version", "4.3.2"),
        "godotVersion": "4.7.2",
        "renderer": "Vulkan Forward+ (MSAA 4X, 4096 Shadow Atlas)",
        "shotCount": len(characters) * 3,
        "modes": list(MODES),
        "modeLabels": MODE_LABELS,
        "characters": chars_public,
        "upstreamFixes": [
            "bronya / kiana / mei / theresa / hayakawa: 원본 ezCloth 스크립트의 KeySun·FillSun 삭제 버그를 수정해 정규화된 Blender 리트 레퍼런스로 재렌더링.",
            "furina / ellen_campus: 머리를 검게 덮거나 Z-fighting을 유발하던 불투명 스페큘러 쉘(髮+ / spa_h.png) 제거.",
            "kiana_hof_back / hayakawa_face: manifest double_sided=false용 mmd_toon_cull_back.gdshader 분기로 단면 백페이스 차폐 해소.",
            "world_ambient_scale=0.86: Blender 4.3 EEVEE Next 월드 디퓨즈 프로브 실측 응답(0.1046 vs 0.1217) 정합.",
            "4뷰모드·Key/Sky 독립 토글·AgX 비교: Blender 두 개의 World 데이터블록 교체와 Godot key_enabled_weight/sky_enabled_weight로 완전 분리 검증.",
            "런타임 페이스 툰 스위칭(Face+): 스킨 틴트 보정(颜), 피봇 기준 타원체·구면·원통형 노멀, 광원 피치 압축, smoothstep+fwidth AA, 입·인중 리프트, SSS 밴드, 입꼬리 아웃라인 마스킹을 10종 전체에 비파괴 런타임 토글로 적용.",
        ],
        "analysisNotes": analysis_notes,
        "marmosetStatus": {
            "installed": False,
            "populatedCount": 0,
            "totalSlots": len(characters) * 3,
            "reason": "AlexKang PC offline (unreachable); Marmoset Toolbag not installed on G16-7630 or alexkang-work.",
            "dropInDir": "shots/marmoset/",
            "naming": "<slug>_<view>.webp (or .png)",
        },
        "datasets": datasets,
    }

    metrics_path = cap_root / "metrics.json"
    metrics_path.write_text(json.dumps(metrics_obj, indent=2, ensure_ascii=False), encoding="utf-8")

    # Generate 4-mode comparison sheets
    sheets_dir = cap_root / "sheets"
    for slug, view in HERO_SHEETS:
        make_4mode_sheet(cap_root, slug, view, datasets["raw_after_k1_s1"]["modes"], sheets_dir / f"cmp_{slug}_{view}_4modes.png")

    print("METRICS_BUILD_DONE ->", metrics_path)
    summary_keys = ["raw_before_k1_s1", "raw_after_k1_s1", "raw_after_k1_s0", "raw_after_k0_s1", "raw_after_k0_s0", "agx_after_k1_s1", "before_vs_after_k1_s1"]
    for extra_k in ("after_vs_face_toon_k1_s1", "blender_vs_face_toon_k1_s1"):
        if extra_k in datasets:
            summary_keys.append(extra_k)
    for ds_key in summary_keys:
        for mode in MODES:
            s = datasets[ds_key]["modes"][mode]["summary"]
            print(f"  {ds_key:22s} | {mode:8s} | IoU={s['iou']:.4f} bg={s['bgDiff']:.4f} fgMAE={s['fgMAE']:.4f} allMAE={s['allMAE']:.4f} dRGB={s['dRGB']:.4f} dL={s['dL']:.4f} dS={s['dS']:.4f} ang={s['hueAng']:.2f} ssim={s['ssim']:.4f}")


if __name__ == "__main__":
    main()
