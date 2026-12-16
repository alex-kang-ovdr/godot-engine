#!/usr/bin/env python3
"""docs/UGC_KawaiiPhysics_Guide.md -> docs/UGC_KawaiiPhysics_Guide.pdf (A4).

Markdown is rendered to a print-styled HTML (docs/UGC_KawaiiPhysics_Guide.html, images stay relative) and printed
with headless Edge/Chrome. The browser runs hidden (no console window, no focus change).
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

import markdown

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from run_hidden import run_hidden  # noqa: E402

DOCS = HERE.parent / "docs"
SRC = DOCS / "UGC_KawaiiPhysics_Guide.md"
HTML = DOCS / "UGC_KawaiiPhysics_Guide.html"
PDF = DOCS / "UGC_KawaiiPhysics_Guide.pdf"
BROWSERS = [
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
]
CSS = """
@page { size: A4; margin: 14mm 13mm 16mm 13mm; }
html { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
body { font-family: 'Malgun Gothic', 'Apple SD Gothic Neo', 'Noto Sans KR', sans-serif; font-size: 10pt; line-height: 1.55;
       color: #1c2733; }
h1 { font-size: 21pt; color: #0d1521; border-bottom: 3px solid #1f6b63; padding-bottom: 6px; margin-top: 0; }
h2 { font-size: 15pt; color: #0d1521; border-bottom: 1px solid #c9d4e0; padding-bottom: 3px; margin-top: 22px; break-after: avoid; }
h3 { font-size: 12pt; color: #1f6b63; margin-top: 18px; break-after: avoid; }
p, li { orphans: 3; widows: 3; }
table { border-collapse: collapse; width: 100%; margin: 8px 0 12px; font-size: 8.8pt; break-inside: auto; }
tr { break-inside: avoid; }
th, td { border: 1px solid #c9d4e0; padding: 4px 6px; vertical-align: top; }
th { background: #eaf0f6; text-align: left; }
code { font-family: Consolas, 'D2Coding', monospace; font-size: 8.6pt; background: #f1f4f8; padding: 0 3px; border-radius: 3px; }
pre { background: #0d1521; color: #e6edf5; padding: 8px 10px; border-radius: 5px; font-size: 8pt; line-height: 1.4;
      white-space: pre-wrap; break-inside: avoid; }
pre code { background: none; color: inherit; padding: 0; }
blockquote { margin: 10px 0; padding: 8px 12px; background: #fff6e8; border-left: 4px solid #fb923c; break-inside: avoid; }
img { max-width: 100%; height: auto; border-radius: 4px; break-inside: avoid; }
td img { max-height: 115mm; display: block; margin: 0 auto; }
p > img { display: block; margin: 6px auto; }
hr { border: none; border-top: 1px solid #dde5ee; margin: 18px 0; }
.foot { color: #7a8794; font-size: 8pt; margin-top: 24px; }
"""


def main() -> int:
    md = SRC.read_text(encoding="utf-8")
    body = markdown.markdown(md, extensions=["tables", "fenced_code", "sane_lists"])
    body = body.replace("<li>[ ] ", "<li>&#9744; ").replace("<li>[x] ", "<li>&#9745; ")
    html = f"<!DOCTYPE html><html lang='ko'><head><meta charset='utf-8'><title>MotionStudio KawaiiPhysics UGC 제작 가이드</title>" \
           f"<style>{CSS}</style></head><body>{body}</body></html>"
    HTML.write_text(html, encoding="utf-8")
    browser = next((b for b in BROWSERS if os.path.exists(b)), None)
    if browser is None:
        print("KPS_PDF_FAIL no Edge/Chrome found")
        return 1
    if PDF.exists():
        PDF.unlink()
    profile = HERE.parent / ".local-assets" / "pdf_browser_profile"
    cmd = [browser, "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
           f"--user-data-dir={profile}", "--no-pdf-header-footer", f"--print-to-pdf={PDF}", HTML.as_uri()]
    log = HERE.parent / ".local-assets" / "logs" / "guide_pdf.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    rc = run_hidden(cmd, str(log), 180)
    ok = PDF.exists() and PDF.stat().st_size > 0
    print(f"KPS_PDF_{'OK' if ok else 'FAIL'} rc={rc} -> {PDF} ({PDF.stat().st_size // 1024 if ok else 0} KB)")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
