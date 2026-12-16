#!/usr/bin/env python3
"""Three-way evidence sheets + guide images.

Inputs (all local, produced by kps_pipeline.py):
  .local-assets/evidence/original/<ex>_fNNN.png        UE 5.6 official sample, per-example camera
  .local-assets/evidence/studio/<ex>_fNNN.png          Godot reconstruction, same camera/frame
  .local-assets/evidence/motionstudio/<case>_*.png     MotionStudio app (UGC flow) shots
  .local-assets/ugc_kit/kit.json                       case -> example mapping
Outputs:
  .local-assets/evidence/sheets/<case>.png             원본 | 스튜디오 | 모션 스튜디오 (+ settings strip)
  .local-assets/evidence/EVIDENCE.md                   index of every shot
  docs/images/*.jpg                                    downscaled JPEGs referenced by docs/UGC_KawaiiPhysics_Guide.md
"""
from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

SAMPLE = Path(__file__).resolve().parents[1]
EV = SAMPLE / ".local-assets" / "evidence"
KIT = SAMPLE / ".local-assets" / "ugc_kit" / "kit.json"
DOC_IMG = SAMPLE / "docs" / "images"
FRAME = 120
FONT = "C:/Windows/Fonts/malgunbd.ttf"


def font(size: int) -> ImageFont.FreeTypeFont:
    try:
        return ImageFont.truetype(FONT, size)
    except OSError:
        return ImageFont.load_default()


def fit(img: Image.Image, h: int) -> Image.Image:
    return img.resize((round(img.width * h / img.height), h), Image.LANCZOS)


def label(img: Image.Image, text: str, sub: str = "") -> Image.Image:
    bar = 54 if sub else 36
    out = Image.new("RGB", (img.width, img.height + bar), (13, 21, 33))
    out.paste(img, (0, bar))
    d = ImageDraw.Draw(out)
    d.text((12, 6), text, fill=(240, 244, 250), font=font(20))
    if sub:
        d.text((12, 31), sub, fill=(150, 170, 195), font=font(14))
    return out


def hcat(imgs: list[Image.Image], gap: int = 8) -> Image.Image:
    w = sum(i.width for i in imgs) + gap * (len(imgs) - 1)
    h = max(i.height for i in imgs)
    out = Image.new("RGB", (w, h), (5, 9, 15))
    x = 0
    for i in imgs:
        out.paste(i, (x, 0))
        x += i.width + gap
    return out


def vcat(imgs: list[Image.Image], gap: int = 8) -> Image.Image:
    w = max(i.width for i in imgs)
    h = sum(i.height for i in imgs) + gap * (len(imgs) - 1)
    out = Image.new("RGB", (w, h), (5, 9, 15))
    y = 0
    for i in imgs:
        out.paste(i, (0, y))
        y += i.height + gap
    return out


def save_jpg(img: Image.Image, name: str, max_w: int = 1400) -> str:
    DOC_IMG.mkdir(parents=True, exist_ok=True)
    if img.width > max_w:
        img = img.resize((max_w, round(img.height * max_w / img.width)), Image.LANCZOS)
    p = DOC_IMG / name
    img.convert("RGB").save(p, "JPEG", quality=86, optimize=True)
    return p.name


def main() -> None:
    kit = json.loads(KIT.read_text(encoding="utf-8"))
    metrics = json.loads((EV / "metrics.json").read_text(encoding="utf-8")) if (EV / "metrics.json").exists() else {}
    sheets = EV / "sheets"
    sheets.mkdir(parents=True, exist_ok=True)
    rows = []
    H = 420
    for c in kit["cases"]:
        case, ex = c["case"], c["example"]
        shot = f"{ex}_f{FRAME:03d}"
        orig = Image.open(EV / "original" / f"{shot}.png").convert("RGB")
        stud = Image.open(EV / "studio" / f"{shot}.png").convert("RGB")
        ms_dir = EV / "motionstudio"
        msv = Image.open(ms_dir / f"{case}_viewport.png").convert("RGB")
        top = hcat([
            label(fit(orig, H), "원본 · UE 5.6 공식 샘플", f"{ex} · CAM_{ex} · frame {FRAME}"),
            label(fit(stud, H), "스튜디오 · Godot 재구성", f"same camera / frame · MAE {metrics.get(shot, {}).get('mae', 0):.3f}"),
            label(fit(msv, H), "모션 스튜디오 · UGC 흐름", f"{c['mesh']}.glb + kawaii_modifiers.json"),
        ])
        settings = [Image.open(ms_dir / f"{case}_{k}.png").convert("RGB") for k in ("settings", "settings_xpbd")]
        extras = [Image.open(ms_dir / f"{case}_{k}.png").convert("RGB") for k in ("colliders", "xray", "heatmap")]
        bottom = hcat([
            label(fit(settings[0], 520), "설정 · KawaiiPhysics 탭"),
            label(fit(settings[1], 520), "설정 · XPBD / Sibling Net"),
            label(fit(extras[0], 520), "Kawaii Colliders 오버레이"),
            label(fit(extras[1], 520), "X-Ray Bones"),
            label(fit(extras[2], 520), "Skinning Heatmap"),
        ])
        sheet = vcat([top, bottom])
        sheet.save(sheets / f"{case}.png", optimize=True)
        # guide images
        save_jpg(hcat([fit(orig, H), fit(stud, H), fit(msv, H)]), f"{case}_3way.jpg", 1600)
        save_jpg(Image.open(ms_dir / f"{case}_app.png"), f"{case}_app.jpg", 1600)
        save_jpg(settings[0], f"{case}_settings.jpg", 520)
        save_jpg(settings[1], f"{case}_settings_xpbd.jpg", 520)
        save_jpg(extras[0], f"{case}_colliders.jpg", 900)
        save_jpg(extras[1], f"{case}_xray.jpg", 900)
        save_jpg(extras[2], f"{case}_heatmap.jpg", 900)
        rows.append((case, ex, shot, c))
        print(f"KPS_SHEET {case} -> sheets/{case}.png")

    lines = [
        "# Evidence index (KawaiiPhysics official sample v1.21.0)",
        "",
        "| 구분 | 의미 | 위치 |",
        "| --- | --- | --- |",
        "| 원본 | UE 5.6 PIE, 공식 맵 예제별 카메라 `CAM_<id>` (1600x900, 60fps 고정, frame 60/120) | `original/<id>_fNNN.png` |",
        "| 스튜디오 | Godot 재구성 (같은 카메라·해상도·시뮬레이션 프레임) | `studio/<id>_fNNN.png`, 2x2 비교 `compare/` |",
        "| 모션 스튜디오 | MotionStudio 앱에서 UGC 흐름(GLB 가져오기 → 배치 → KawaiiPhysics JSON)으로 같은 캐릭터·설정 실행 | `motionstudio/<case>_*.png` |",
        "",
        "## 3-way sheets",
        "",
        "| case | example | sheet | MAE (studio vs 원본) |",
        "| --- | --- | --- | --- |",
    ]
    for case, ex, shot, c in rows:
        lines.append(f"| {case} | {ex} | `sheets/{case}.png` | {metrics.get(shot, {}).get('mae', float('nan')):.3f} |")
    lines += ["", "## All examples (원본 vs 스튜디오)", "", "| shot | MAE | large-diff ratio |", "| --- | --- | --- |"]
    for shot, m in sorted(metrics.items(), key=lambda kv: [int(x) if x.isdigit() else x for x in kv[0].replace("_f", "-").split("-")]):
        lines.append(f"| {shot} | {m.get('mae', 0):.3f} | {m.get('large_diff_ratio', 0):.3f} |")
    (EV / "EVIDENCE.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"KPS_SHEETS_DONE cases={len(rows)}")


if __name__ == "__main__":
    main()
