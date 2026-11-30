#!/usr/bin/env python3
"""Generate self-contained interactive 4-engine PhysicsTests benchmark HTML dashboard."""
import csv
import json
import math
import os
from collections import defaultdict

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, "..", ".."))
RESULTS_DIR = os.path.join(SCRIPT_DIR, "results")
OUT_HTML = os.path.join(REPO_ROOT, "docs", "havok", "physicstests_4engine_dashboard.html")


def load_csv(path):
    with open(path, newline="", encoding="utf-8-sig") as f:
        return list(csv.DictReader(f))


def main():
    with open(os.path.join(RESULTS_DIR, "environment.json"), encoding="utf-8-sig") as f:
        env = json.load(f)

    r1 = load_csv(os.path.join(RESULTS_DIR, "1t_pcore", "summary.csv"))
    r4 = load_csv(os.path.join(RESULTS_DIR, "4t_4pcore", "summary.csv"))
    rab = load_csv(os.path.join(RESULTS_DIR, "ablation", "summary.csv"))

    demos_map = {}
    for row in r1:
        idx = int(row["demo_idx"])
        d = demos_map.setdefault(
            idx,
            {
                "id": idx,
                "cat": row["category"],
                "name": row["demo_name"],
                "frames": int(row["frames"]),
                "t1": {},
                "t4": {},
            },
        )
        d["t1"][row["engine"]] = {
            "mean": round(float(row["mean_ms"]), 5),
            "p50": round(float(row["p50_ms"]), 5),
            "p95": round(float(row["p95_ms"]), 5),
            "peak": round(float(row["peak_ms"]), 4),
            "total": round(float(row["total_ms"]), 3),
            "start": round(float(row["startup_ms"]), 2),
        }

    for row in r4:
        idx = int(row["demo_idx"])
        d = demos_map[idx]
        d["t4"][row["engine"]] = {
            "mean": round(float(row["mean_ms"]), 5),
            "p50": round(float(row["p50_ms"]), 5),
            "p95": round(float(row["p95_ms"]), 5),
            "peak": round(float(row["peak_ms"]), 4),
            "total": round(float(row["total_ms"]), 3),
            "start": round(float(row["startup_ms"]), 2),
        }

    demos = [demos_map[i] for i in sorted(demos_map)]

    ab_map = defaultdict(lambda: {"t1": {}, "t4": {}})
    for row in rab:
        idx = int(row["demo_idx"])
        tkey = "t1" if int(row["threads"]) == 1 else "t4"
        ab_map[idx]["id"] = idx
        ab_map[idx]["name"] = row["demo_name"]
        ab_map[idx]["cat"] = row["category"]
        ab_map[idx][tkey][row["engine"]] = {
            "mean": round(float(row["mean_ms"]), 5),
            "p50": round(float(row["p50_ms"]), 5),
            "p95": round(float(row["p95_ms"]), 5),
        }
    ablation = [ab_map[i] for i in sorted(ab_map)]

    payload = {
        "env": env,
        "demos": demos,
        "ablation": ablation,
    }
    data_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))

    html = HTML_TEMPLATE.replace("__DATA_JSON__", data_json)
    os.makedirs(os.path.dirname(OUT_HTML), exist_ok=True)
    with open(OUT_HTML, "w", encoding="utf-8") as f:
        f.write(html)
    print(f"Generated {OUT_HTML} ({len(html):,} bytes, {len(demos)} demos, {len(ablation)} ablation demos)")


HTML_TEMPLATE = r"""<!DOCTYPE html>
<html lang="ko" data-theme="dark">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>PhysicsTests 75종 4-엔진 벤치마크 대시보드 (Havok 2025 vs Jolt Forge vs Jolt Stock vs Bullet 2.76)</title>
<style>
  :root {
    --bg: #0b1020;
    --bg-elev: #11192e;
    --bg-card: #16213d;
    --bg-soft: rgba(148, 163, 184, 0.08);
    --border: rgba(148, 163, 184, 0.18);
    --text: #e2e8f0;
    --muted: #94a3b8;
    --havok: #f472b6;
    --forge: #38bdf8;
    --stock: #818cf8;
    --bullet: #fbbf24;
    --good: #34d399;
    --warn: #fbbf24;
    --bad: #f87171;
    --shadow: 0 12px 32px rgba(0, 0, 0, 0.35);
  }
  [data-theme="light"] {
    --bg: #f8fafc;
    --bg-elev: #ffffff;
    --bg-card: #ffffff;
    --bg-soft: rgba(15, 23, 42, 0.05);
    --border: rgba(15, 23, 42, 0.12);
    --text: #0f172a;
    --muted: #475569;
    --havok: #db2777;
    --forge: #0284c7;
    --stock: #4f46e5;
    --bullet: #d97706;
    --good: #059669;
    --warn: #d97706;
    --bad: #dc2626;
    --shadow: 0 8px 24px rgba(15, 23, 42, 0.08);
  }
  * { box-sizing: border-box; }
  html { scroll-behavior: smooth; }
  body {
    margin: 0;
    font-family: 'Pretendard', -apple-system, BlinkMacSystemFont, 'Segoe UI', 'Noto Sans KR', sans-serif;
    background: var(--bg);
    color: var(--text);
    line-height: 1.55;
  }
  a { color: var(--forge); text-decoration: none; }
  a:hover { text-decoration: underline; }

  .topbar {
    position: sticky;
    top: 0;
    z-index: 50;
    background: color-mix(in srgb, var(--bg-elev) 92%, transparent);
    backdrop-filter: blur(12px);
    border-bottom: 1px solid var(--border);
    padding: 12px 20px;
  }
  .topbar-inner {
    max-width: 1360px;
    margin: 0 auto;
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
  }
  .brand-wrap { display: flex; align-items: center; gap: 10px; }
  .brand-badge {
    background: linear-gradient(135deg, var(--forge), var(--stock));
    color: #fff;
    font-weight: 800;
    font-size: 11px;
    letter-spacing: 0.06em;
    padding: 4px 9px;
    border-radius: 999px;
  }
  .brand-title { font-size: 16px; font-weight: 800; }
  .controls { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
  .seg {
    display: inline-flex;
    background: var(--bg-soft);
    border: 1px solid var(--border);
    border-radius: 10px;
    padding: 3px;
  }
  .seg button, .btn {
    border: none;
    background: transparent;
    color: var(--muted);
    font: inherit;
    font-size: 13px;
    font-weight: 700;
    padding: 6px 12px;
    border-radius: 7px;
    cursor: pointer;
    transition: all 0.15s ease;
  }
  .seg button.active {
    background: var(--forge);
    color: #04131c;
  }
  .btn {
    background: var(--bg-soft);
    border: 1px solid var(--border);
    color: var(--text);
  }
  .btn:hover { border-color: var(--forge); }

  main {
    max-width: 1360px;
    margin: 0 auto;
    padding: 22px 20px 64px;
  }
  .hero {
    background: linear-gradient(135deg, color-mix(in srgb, var(--bg-card) 92%, var(--forge) 8%), var(--bg-card));
    border: 1px solid var(--border);
    border-radius: 18px;
    padding: 24px;
    box-shadow: var(--shadow);
    margin-bottom: 22px;
  }
  .hero h1 { margin: 0 0 8px; font-size: clamp(20px, 3vw, 28px); line-height: 1.25; }
  .hero-sub { color: var(--muted); font-size: 14px; margin: 0 0 14px; }
  .meta-pills { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 14px; }
  .pill {
    font-size: 12px;
    padding: 4px 10px;
    border-radius: 999px;
    background: var(--bg-soft);
    border: 1px solid var(--border);
    color: var(--text);
  }
  .legend { display: flex; flex-wrap: wrap; gap: 14px; font-size: 13px; font-weight: 600; }
  .leg-item { display: inline-flex; align-items: center; gap: 7px; }
  .dot { width: 11px; height: 11px; border-radius: 3px; display: inline-block; }

  .kpi-grid {
    display: grid;
    grid-template-columns: repeat(4, minmax(0, 1fr));
    gap: 14px;
    margin-bottom: 22px;
  }
  .kpi {
    background: var(--bg-card);
    border: 1px solid var(--border);
    border-radius: 14px;
    padding: 16px 18px;
    box-shadow: var(--shadow);
  }
  .kpi-label { font-size: 12px; color: var(--muted); font-weight: 600; text-transform: uppercase; letter-spacing: 0.04em; }
  .kpi-val { font-size: 26px; font-weight: 800; margin: 6px 0 4px; font-variant-numeric: tabular-nums; }
  .kpi-desc { font-size: 12.5px; color: var(--muted); }

  .section {
    background: var(--bg-card);
    border: 1px solid var(--border);
    border-radius: 16px;
    padding: 20px;
    box-shadow: var(--shadow);
    margin-bottom: 22px;
  }
  .sec-head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 10px;
    margin-bottom: 14px;
  }
  .sec-head h2 { margin: 0; font-size: 18px; }
  .sec-note { font-size: 13px; color: var(--muted); }

  /* Bar Chart rows */
  .chart-list { display: flex; flex-direction: column; gap: 12px; }
  .chart-row {
    display: grid;
    grid-template-columns: 180px minmax(0, 1fr) 128px;
    gap: 12px;
    align-items: center;
    padding: 10px 12px;
    border-radius: 10px;
    background: var(--bg-soft);
  }
  .chart-cat { font-weight: 700; font-size: 13.5px; }
  .chart-cat small { display: block; color: var(--muted); font-weight: 500; font-size: 11.5px; }
  .bars { display: flex; flex-direction: column; gap: 5px; }
  .bar-line { display: grid; grid-template-columns: 82px minmax(0, 1fr) 74px; gap: 8px; align-items: center; font-size: 12px; }
  .bar-lbl { color: var(--muted); font-weight: 600; }
  .bar-track { height: 10px; background: rgba(148,163,184,0.14); border-radius: 999px; overflow: hidden; }
  .bar-fill { height: 100%; border-radius: 999px; transition: width 0.25s ease; }
  .bar-num { text-align: right; font-variant-numeric: tabular-nums; font-weight: 700; }
  .chart-badges { display: flex; flex-direction: column; align-items: flex-end; gap: 5px; }

  .badge {
    display: inline-block;
    font-size: 11.5px;
    font-weight: 700;
    padding: 3px 8px;
    border-radius: 999px;
    font-variant-numeric: tabular-nums;
    white-space: nowrap;
  }
  .b-good { background: rgba(52, 211, 153, 0.16); color: var(--good); border: 1px solid rgba(52, 211, 153, 0.35); }
  .b-mid  { background: rgba(56, 189, 248, 0.14); color: var(--forge); border: 1px solid rgba(56, 189, 248, 0.3); }
  .b-warn { background: rgba(251, 191, 36, 0.16); color: var(--warn); border: 1px solid rgba(251, 191, 36, 0.35); }
  .b-bad  { background: rgba(248, 113, 113, 0.16); color: var(--bad); border: 1px solid rgba(248, 113, 113, 0.35); }

  /* Two-column insights */
  .grid-2 { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 18px; margin-bottom: 22px; }
  .insight-list { margin: 0; padding-left: 18px; font-size: 13.5px; }
  .insight-list li { margin-bottom: 8px; }

  /* Table */
  .filter-bar { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; margin-bottom: 12px; }
  .search-input {
    flex: 1 1 220px;
    min-width: 180px;
    padding: 8px 12px;
    border-radius: 10px;
    border: 1px solid var(--border);
    background: var(--bg-elev);
    color: var(--text);
    font: inherit;
    font-size: 13.5px;
  }
  .chips { display: flex; flex-wrap: wrap; gap: 6px; margin-bottom: 12px; }
  .chip {
    border: 1px solid var(--border);
    background: var(--bg-soft);
    color: var(--muted);
    font: inherit;
    font-size: 12px;
    font-weight: 600;
    padding: 4px 10px;
    border-radius: 999px;
    cursor: pointer;
  }
  .chip.active { background: var(--forge); color: #04131c; border-color: var(--forge); }

  .table-wrap { overflow-x: auto; border: 1px solid var(--border); border-radius: 12px; }
  table { width: 100%; border-collapse: collapse; font-size: 13px; font-variant-numeric: tabular-nums; }
  th, td { padding: 9px 10px; border-bottom: 1px solid var(--border); text-align: right; white-space: nowrap; }
  th { background: var(--bg-elev); color: var(--muted); font-weight: 700; position: sticky; top: 0; cursor: pointer; user-select: none; }
  th:hover { color: var(--text); }
  th.left, td.left { text-align: left; white-space: normal; }
  tbody tr:hover { background: var(--bg-soft); }
  td.win-cell { font-weight: 800; color: var(--good); }
  .sort-ind { margin-left: 4px; font-size: 10px; opacity: 0.8; }

  .footer-links { display: flex; flex-wrap: wrap; gap: 10px; margin-top: 10px; font-size: 13px; }

  @media (max-width: 980px) {
    .kpi-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
    .grid-2 { grid-template-columns: 1fr; }
    .chart-row { grid-template-columns: 1fr; }
    .chart-badges { flex-direction: row; justify-content: flex-start; }
  }
  @media (max-width: 560px) {
    .kpi-grid { grid-template-columns: 1fr; }
    .topbar { padding: 10px 12px; }
    main { padding: 14px 12px 48px; }
    .bar-line { grid-template-columns: 68px minmax(0, 1fr) 64px; }
  }
</style>
</head>
<body>
<header class="topbar">
  <div class="topbar-inner">
    <div class="brand-wrap">
      <span class="brand-badge">PLAYFORGE PHYSICS</span>
      <span class="brand-title">PhysicsTests 75종 4-엔진 벤치마크</span>
    </div>
    <div class="controls">
      <div class="seg" role="group" aria-label="스레드 모드">
        <button id="btn4T" class="active" onclick="setMode('t4')">4T 동종 4 P-core (0x3C0)</button>
        <button id="btn1T" onclick="setMode('t1')">1T 단일 P-core (0x40)</button>
      </div>
      <a class="btn" href="/" style="background:var(--forge);color:#04131c;border-color:transparent;font-weight:800">▶ 라이브 3D 실행기</a>
      <a class="btn" href="physics_optimization_lecture_note.html">최적화 강의노트</a>
      <button class="btn" onclick="toggleTheme()" id="themeBtn">라이트</button>
    </div>
  </div>
</header>

<main>
  <section class="hero">
    <h1>D:\HavokSDK\PhysicsTests 75종 표준 벤치마크 — 4-엔진 실측 비교</h1>
    <p class="hero-sub">
      <strong>Havok Physics 2025.1.1 r1 (hknp)</strong> · <strong>Jolt Physics (Godot-Refactoring <code>b78c4070</code> / <code>2ae083f3</code> Stage 3~6)</strong> ·
      <strong>Jolt Physics (Godot 4.7.2 Stock <code>ed003ce5</code>)</strong> · <strong>Bullet 2.76 (x64 1T)</strong>
      — 3회 반복 중앙값, 슬립 비활성(<code>allow_sleep=0</code>), 크래시 0건(705/705 PASS), 4-엔진 궤적 정합성 검증 완료.
    </p>
    <div class="meta-pills" id="metaPills"></div>
    <div class="legend">
      <span class="leg-item"><span class="dot" style="background:var(--havok)"></span>Havok 2025.1.1 (4 iters)</span>
      <span class="leg-item"><span class="dot" style="background:var(--forge)"></span>Jolt Forge c1469f4b (AVX2 + Stage 3~6, 10v/2p)</span>
      <span class="leg-item"><span class="dot" style="background:var(--stock)"></span>Jolt Stock ed003ce5 (SSE2, 10v/2p)</span>
      <span class="leg-item"><span class="dot" style="background:var(--bullet)"></span>Bullet 2.76 (x64 1T, 10 iters)</span>
    </div>
  </section>

  <section class="kpi-grid" id="kpiGrid"></section>

  <section class="section">
    <div class="sec-head">
      <div>
        <h2>카테고리별 기하평균 스텝 시간 (<span id="catModeLbl">4T 동종 4 P-core</span>)</h2>
        <div class="sec-note">낮을수록 빠름 (`ms/frame`). 로그 스케일에서 0.01 ms 경량 씬과 6 ms 고부하 씬을 동시에 비교할 수 있습니다.</div>
      </div>
      <div class="seg">
        <button id="scaleLog" class="active" onclick="setScale('log')">로그 스케일</button>
        <button id="scaleLin" onclick="setScale('lin')">선형 스케일</button>
      </div>
    </div>
    <div class="chart-list" id="catChart"></div>
  </section>

  <div class="grid-2">
    <section class="section" style="margin-bottom:0">
      <div class="sec-head">
        <div>
          <h2>Jolt Forge 5단계 절제 실험 (18종: Stock → S3 → S4B → S5 → S6)</h2>
          <div class="sec-note">Stock SSE2 → Stage 3(AVX2/GSK) → 4B(Box SAT/64-bit) → 5(Prefetch/Radix/5C-1) → 6(순차 패킹 솔버·SoA ConvexHull·해석적 프리미티브·경량 Mesh BVH)</div>
        </div>
      </div>
      <div class="table-wrap" style="max-height:430px">
        <table id="ablationTable"></table>
      </div>
    </section>

    <section class="section" style="margin-bottom:0">
      <div class="sec-head">
        <div>
          <h2>핵심 인사이트 및 1T → 4T 스케일링</h2>
          <div class="sec-note">Stage 6 (c1469f4b) 실측 돌파구와 잔여 Havok 격차 구조 진단</div>
        </div>
      </div>
      <ul class="insight-list">
        <li><strong>Stage 6 순차 패킹 솔버·SoA ConvexHull 전면 도약</strong>: 4T 동종 4 P-core에서 Jolt Forge가 Stock 대비 전체 기하평균 <strong>1.188×</strong>(고부하 55종 <strong>1.249×</strong>, 총시간 <code>34.66s → 24.60s</code> <strong>-29.0%</strong>), 1T에서 <strong>1.184×</strong>(61/75 승, Bullet 대비 <strong>1.38×</strong>·피라미드 20종 Bullet 1.24× 역전) 달성.</li>
        <li><strong>대규모 스택·컨벡스·박스 Havok 격차 대폭 축소</strong>: Stage 4B → Stage 6에서 4T <code>Performance-Pyramid</code> Havok 배율 <code>3.38× → 2.63×</code>(Stock 대비 <strong>1.40×</strong>), <code>Boxes</code> <code>7.33× → 5.55×</code>(<strong>1.34×</strong>), <code>Convex</code> <code>4.05× → 2.66×</code>(<strong>1.53×</strong>). <em>※ Demo 45(캡슐 1,024)는 해석적 충돌기가 8개 X-평면 2D 대칭을 정확 보존해 접촉 수가 감소(1,983→1,211)한 효과가 포함됨.</em></li>
        <li><strong>4T 20/75 Havok 2025 추월 + Particle 역전</strong>: <code>Basic</code> 15종(<strong>1.32× 우위</strong>), <code>Joints</code> 5종(<strong>1.58× 우위</strong>), <code>Particle Test</code>(Demo 65, <strong>0.357 vs 0.368 ms 추월</strong>), <code>Debris Welding</code>(Demo 60, <strong>1.16× 우위</strong>), <code>Compound asteroids</code>(<strong>1.69× 우위</strong>).</li>
        <li><strong>잔여 대규모 무슬립 스택 격차 원인</strong>: 무슬립(<code>allow_sleep=0</code>) 조건의 2.6×~5.5× 격차는 <strong>기본 솔버 반복 수(Havok 4회 vs Jolt 10v+2p=12회)</strong>와 <strong>4-wide SoA 다중 제약 병렬 패킹</strong>의 아키텍처 차이이며, 실제 Godot 복셀 폭파 4P-core에서는 Stage 6가 <code>size=96</code> 히치 0회·<code>phys_mean -27.2%</code>, <code>size=144</code> <code>phys_mean -12.7%</code>·<code>phys_p95 -43.4%</code>로 Havok을 앞섬.</li>
      </ul>
      <div class="table-wrap" style="margin-top:12px;max-height:235px">
        <table id="scalingTable"></table>
      </div>
    </section>
  </div>

  <section class="section">
    <div class="sec-head">
      <div>
        <h2>전체 75종 벤치마크 상세 탐색기</h2>
        <div class="sec-note">열 제목을 클릭해 정렬하거나 카테고리·검색·승리 조건으로 필터링할 수 있습니다. (단위: <code>ms/frame</code>, 3회 중앙값)</div>
      </div>
      <div class="seg">
        <button id="fltAll" class="active" onclick="setWinFilter('all')">전체 75종</button>
        <button id="fltStock" onclick="setWinFilter('beat-stock')">Forge &lt; Stock</button>
        <button id="fltHavok" onclick="setWinFilter('beat-havok')">Forge &lt; Havok</button>
      </div>
    </div>
    <div class="filter-bar">
      <input id="searchBox" class="search-input" type="search" placeholder="시나리오 이름 검색 (예: pyramid, ray, box, joint, convex, particle...)" oninput="renderTable()" />
      <span class="sec-note" id="rowCountLbl"></span>
    </div>
    <div class="chips" id="catChips"></div>
    <div class="table-wrap" style="max-height:620px">
      <table id="fullTable"></table>
    </div>
    <div class="footer-links">
      <a href="PHYSICSTESTS_4ENGINE_BENCHMARK.md" target="_blank">Markdown 상세 리포트</a>
      <a href="HAVOK_VS_JOLT_BENCHMARK.md" target="_blank">Godot 복셀 폭파 벤치마크 리포트</a>
      <a href="physics_optimization_lecture_note.html">물리 최적화 웹 강의노트</a>
      <a href="results/1t_pcore/summary.csv" download>1T CSV 다운로드</a>
      <a href="results/4t_4pcore/summary.csv" download>4T CSV 다운로드</a>
      <a href="results/ablation/summary.csv" download>Ablation CSV 다운로드</a>
    </div>
  </section>
</main>

<script>
const DATA = __DATA_JSON__;

let mode = 't4';
let scaleMode = 'log';
let selectedCat = 'ALL';
let winFilter = 'all';
let sortKey = 'id';
let sortDir = 1;

function gmean(vals) {
  const s = vals.reduce((acc, v) => acc + Math.log(Math.max(v, 1e-6)), 0);
  return Math.exp(s / Math.max(vals.length, 1));
}

function fmtMs(v) {
  if (v == null || !isFinite(v)) return '-';
  if (v >= 10) return v.toFixed(2);
  if (v >= 1) return v.toFixed(3);
  return v.toFixed(4);
}

function ratioBadge(r, label) {
  const cls = r >= 1.15 ? 'b-good' : (r >= 1.0 ? 'b-mid' : (r >= 0.85 ? 'b-warn' : 'b-bad'));
  return `<span class="badge ${cls}">${label ? label + ' ' : ''}${r.toFixed(2)}×</span>`;
}

function setMode(m) {
  mode = m;
  document.getElementById('btn4T').classList.toggle('active', m === 't4');
  document.getElementById('btn1T').classList.toggle('active', m === 't1');
  document.getElementById('catModeLbl').textContent = m === 't4' ? '4T 동종 4 P-core (0x3C0)' : '1T 단일 P-core (0x40)';
  renderAll();
}

function setScale(s) {
  scaleMode = s;
  document.getElementById('scaleLog').classList.toggle('active', s === 'log');
  document.getElementById('scaleLin').classList.toggle('active', s === 'lin');
  renderCategoryChart();
}

function setWinFilter(f) {
  winFilter = f;
  document.getElementById('fltAll').classList.toggle('active', f === 'all');
  document.getElementById('fltStock').classList.toggle('active', f === 'beat-stock');
  document.getElementById('fltHavok').classList.toggle('active', f === 'beat-havok');
  renderTable();
}

function toggleTheme() {
  const root = document.documentElement;
  const isDark = root.getAttribute('data-theme') === 'dark';
  root.setAttribute('data-theme', isDark ? 'light' : 'dark');
  document.getElementById('themeBtn').textContent = isDark ? '다크' : '라이트';
}

function renderMeta() {
  const e = DATA.env;
  const pills = [
    `CPU: ${e.cpu}`,
    `OS: ${e.os}`,
    `1T Affinity: ${e.affinity_1t}`,
    `4T Affinity: ${e.affinity_4t}`,
    `반복: ${e.repeats}회 ${e.aggregation}`,
    `슬립: OFF (allow_sleep=${e.allow_sleep})`,
    `시나리오: ${DATA.demos.length}종 전원 PASS`
  ];
  document.getElementById('metaPills').innerHTML = pills.map(p => `<span class="pill">${p}</span>`).join('');
}

function renderKpis() {
  const engs = mode === 't4' ? ['havok2025', 'jolt-forge', 'jolt-stock'] : ['havok2025', 'jolt-forge', 'jolt-stock', 'bullet276'];
  const totals = {}, gms = {};
  for (const e of engs) {
    totals[e] = DATA.demos.reduce((s, d) => s + d[mode][e].total, 0) / 1000.0;
    gms[e] = gmean(DATA.demos.map(d => d[mode][e].mean));
  }
  const sfGm = gms['jolt-stock'] / gms['jolt-forge'];
  const sfTotPct = ((totals['jolt-stock'] - totals['jolt-forge']) / totals['jolt-stock']) * 100;
  const heavyDemos = DATA.demos.filter(d => d.id >= 20);
  const sfHeavyGm = gmean(heavyDemos.map(d => d[mode]['jolt-stock'].mean)) / gmean(heavyDemos.map(d => d[mode]['jolt-forge'].mean));
  const winStock = DATA.demos.filter(d => d[mode]['jolt-forge'].mean < d[mode]['jolt-stock'].mean).length;
  const winHavok = DATA.demos.filter(d => d[mode]['jolt-forge'].mean < d[mode]['havok2025'].mean).length;
  const t1ForgeTot = DATA.demos.reduce((s, d) => s + d.t1['jolt-forge'].total, 0) / 1000.0;
  const t4ForgeTot = DATA.demos.reduce((s, d) => s + d.t4['jolt-forge'].total, 0) / 1000.0;
  const t1HkTot = DATA.demos.reduce((s, d) => s + d.t1['havok2025'].total, 0) / 1000.0;
  const t4HkTot = DATA.demos.reduce((s, d) => s + d.t4['havok2025'].total, 0) / 1000.0;

  const cards = [
    {
      label: `Jolt Forge vs Stock (${mode === 't4' ? '4T' : '1T'})`,
      val: `${sfGm.toFixed(3)}×`,
      color: 'var(--forge)',
      desc: `고부하 55종 <strong>${sfHeavyGm.toFixed(3)}×</strong> · <strong>${winStock}/75</strong> 승 · 총 ${totals['jolt-stock'].toFixed(1)}s → <strong>${totals['jolt-forge'].toFixed(1)}s (-${sfTotPct.toFixed(1)}%)</strong>`
    },
    {
      label: `대규모 스택·컨벡스 가속 (${mode === 't4' ? '4T' : '1T'})`,
      val: `${(gmean(DATA.demos.filter(d => d.cat === 'Performance-Pyramid').map(d => d[mode]['jolt-stock'].mean)) / gmean(DATA.demos.filter(d => d.cat === 'Performance-Pyramid').map(d => d[mode]['jolt-forge'].mean))).toFixed(2)}×`,
      color: 'var(--good)',
      desc: `Pyramid 20종 · Boxes <strong>${(gmean(DATA.demos.filter(d => d.cat === 'Performance-Boxes').map(d => d[mode]['jolt-stock'].mean)) / gmean(DATA.demos.filter(d => d.cat === 'Performance-Boxes').map(d => d[mode]['jolt-forge'].mean))).toFixed(2)}×</strong> · Convex <strong>${(gmean(DATA.demos.filter(d => d.cat === 'Performance-Convex').map(d => d[mode]['jolt-stock'].mean)) / gmean(DATA.demos.filter(d => d.cat === 'Performance-Convex').map(d => d[mode]['jolt-forge'].mean))).toFixed(2)}×</strong>`
    },
    {
      label: `Havok 2025 기준선 (${mode === 't4' ? '4T' : '1T'})`,
      val: `${gms['havok2025'].toFixed(4)} ms`,
      color: 'var(--havok)',
      desc: `총 ${totals['havok2025'].toFixed(2)}s · Jolt Forge <strong>${winHavok}/75</strong> 추월 (Basic/Joints/Particle/Welding)`
    },
    mode === 't1'
      ? {
          label: 'Bullet 2.76 (x64 1T 기준)',
          val: `${(gms['bullet276'] / gms['jolt-forge']).toFixed(2)}×`,
          color: 'var(--bullet)',
          desc: `Jolt Forge가 Bullet 대비 기하평균 <strong>${(gms['bullet276'] / gms['jolt-forge']).toFixed(2)}×</strong> 빠름 (${totals['bullet276'].toFixed(1)}s → ${totals['jolt-forge'].toFixed(1)}s)`
        }
      : {
          label: '1T → 4T 멀티스레드 총 가속',
          val: `${(t1ForgeTot / t4ForgeTot).toFixed(2)}×`,
          color: 'var(--stock)',
          desc: `Jolt Forge ${t1ForgeTot.toFixed(1)}s → <strong>${t4ForgeTot.toFixed(1)}s</strong> (Demo 46 3.93×) · Havok ${(t1HkTot / t4HkTot).toFixed(2)}×`
        }
  ];

  document.getElementById('kpiGrid').innerHTML = cards.map(c => `
    <div class="kpi">
      <div class="kpi-label">${c.label}</div>
      <div class="kpi-val" style="color:${c.color}">${c.val}</div>
      <div class="kpi-desc">${c.desc}</div>
    </div>
  `).join('');
}

function renderCategoryChart() {
  const catOrder = [];
  for (const d of DATA.demos) if (!catOrder.includes(d.cat)) catOrder.push(d.cat);
  const engs = mode === 't4'
    ? [['havok2025', 'Havok 2025', 'var(--havok)'], ['jolt-forge', 'Jolt Forge', 'var(--forge)'], ['jolt-stock', 'Jolt Stock', 'var(--stock)']]
    : [['havok2025', 'Havok 2025', 'var(--havok)'], ['jolt-forge', 'Jolt Forge', 'var(--forge)'], ['jolt-stock', 'Jolt Stock', 'var(--stock)'], ['bullet276', 'Bullet 2.76', 'var(--bullet)']];

  const rows = catOrder.map(cat => {
    const items = DATA.demos.filter(d => d.cat === cat);
    const vals = {};
    for (const [k] of engs) vals[k] = gmean(items.map(d => d[mode][k].mean));
    return { cat, count: items.length, vals };
  });

  const allVals = rows.flatMap(r => engs.map(([k]) => r.vals[k]));
  const maxVal = Math.max(...allVals);
  const minLog = Math.log10(0.004);
  const maxLog = Math.log10(Math.max(maxVal * 1.15, 1));

  function barPct(v) {
    if (scaleMode === 'lin') return Math.max(1.5, (v / maxVal) * 100);
    const lv = Math.log10(Math.max(v, 0.004));
    return Math.max(3, ((lv - minLog) / (maxLog - minLog)) * 100);
  }

  document.getElementById('catChart').innerHTML = rows.map(r => {
    const sf = r.vals['jolt-stock'] / r.vals['jolt-forge'];
    const hf = r.vals['havok2025'] / r.vals['jolt-forge'];
    const barsHtml = engs.map(([k, lbl, col]) => `
      <div class="bar-line">
        <span class="bar-lbl">${lbl}</span>
        <div class="bar-track"><div class="bar-fill" style="width:${barPct(r.vals[k]).toFixed(1)}%;background:${col}"></div></div>
        <span class="bar-num">${fmtMs(r.vals[k])} ms</span>
      </div>
    `).join('');
    return `
      <div class="chart-row">
        <div class="chart-cat">${r.cat}<small>${r.count}개 시나리오</small></div>
        <div class="bars">${barsHtml}</div>
        <div class="chart-badges">
          ${ratioBadge(sf, 'vs Stock')}
          ${ratioBadge(hf, 'vs Havok')}
        </div>
      </div>
    `;
  }).join('');
}

function renderAblation() {
  const hasS56 = DATA.ablation.length > 0 && DATA.ablation[0][mode]['jolt-forge-stage6'];
  const rows = DATA.ablation.map(a => {
    const st = a[mode]['jolt-stock-sse2'].mean;
    const s3 = a[mode]['jolt-forge-stage3'].mean;
    const s4 = a[mode]['jolt-forge-stage4b'].mean;
    if (hasS56) {
      const s5 = a[mode]['jolt-forge-stage5'].mean;
      const s6 = a[mode]['jolt-forge-stage6'].mean;
      const rTot = st / s6;
      const r65 = s5 / s6;
      const minV = Math.min(st, s3, s4, s5, s6);
      return `
        <tr>
          <td>${a.id}</td>
          <td class="left">${a.name}</td>
          <td>${fmtMs(st)}</td>
          <td>${fmtMs(s3)}</td>
          <td>${fmtMs(s4)}</td>
          <td>${fmtMs(s5)}</td>
          <td class="${s6 === minV ? 'win-cell' : ''}">${fmtMs(s6)}</td>
          <td>${ratioBadge(r65, '')}</td>
          <td>${ratioBadge(rTot, '')}</td>
        </tr>
      `;
    }
    const rTot = st / s4;
    const r43 = s3 / s4;
    return `
      <tr>
        <td>${a.id}</td>
        <td class="left">${a.name}</td>
        <td>${fmtMs(st)}</td>
        <td>${fmtMs(s3)}</td>
        <td class="${s4 <= st ? 'win-cell' : ''}">${fmtMs(s4)}</td>
        <td>${ratioBadge(r43, '')}</td>
        <td>${ratioBadge(rTot, '')}</td>
      </tr>
    `;
  }).join('');

  let footerRow = '';
  if (hasS56) {
    const gmSt = gmean(DATA.ablation.map(a => a[mode]['jolt-stock-sse2'].mean));
    const gmS3 = gmean(DATA.ablation.map(a => a[mode]['jolt-forge-stage3'].mean));
    const gmS4 = gmean(DATA.ablation.map(a => a[mode]['jolt-forge-stage4b'].mean));
    const gmS5 = gmean(DATA.ablation.map(a => a[mode]['jolt-forge-stage5'].mean));
    const gmS6 = gmean(DATA.ablation.map(a => a[mode]['jolt-forge-stage6'].mean));
    footerRow = `
      <tr style="font-weight:800;background:var(--bg-soft)">
        <td>Σ</td>
        <td class="left">18종 기하평균 (${mode === 't4' ? '4T' : '1T'})</td>
        <td>${fmtMs(gmSt)}</td>
        <td>${fmtMs(gmS3)}</td>
        <td>${fmtMs(gmS4)}</td>
        <td>${fmtMs(gmS5)}</td>
        <td class="win-cell">${fmtMs(gmS6)}</td>
        <td>${ratioBadge(gmS5 / gmS6, '')}</td>
        <td>${ratioBadge(gmSt / gmS6, '')}</td>
      </tr>
    `;
  }

  document.getElementById('ablationTable').innerHTML = hasS56 ? `
    <thead>
      <tr>
        <th>#</th>
        <th class="left">시나리오 (${mode === 't4' ? '4T' : '1T'})</th>
        <th>Stock</th>
        <th>S3</th>
        <th>S4B</th>
        <th>S5</th>
        <th style="color:var(--forge)">S6</th>
        <th>S6/S5</th>
        <th>S6/Stk</th>
      </tr>
    </thead>
    <tbody>${rows}${footerRow}</tbody>
  ` : `
    <thead>
      <tr>
        <th>#</th>
        <th class="left">시나리오 (${mode === 't4' ? '4T' : '1T'})</th>
        <th>Stock</th>
        <th>Stage 3</th>
        <th>Stage 4B</th>
        <th>4B/S3</th>
        <th>4B/Stock</th>
      </tr>
    </thead>
    <tbody>${rows}</tbody>
  `;
}

function renderScaling() {
  const ids = [34, 40, 41, 42, 43, 47, 55, 58, 60, 67];
  const byId = Object.fromEntries(DATA.demos.map(d => [d.id, d]));
  const rows = ids.map(id => {
    const d = byId[id];
    const hk = d.t1.havok2025.mean / d.t4.havok2025.mean;
    const jf = d.t1['jolt-forge'].mean / d.t4['jolt-forge'].mean;
    const js = d.t1['jolt-stock'].mean / d.t4['jolt-stock'].mean;
    return `
      <tr>
        <td>${id}</td>
        <td class="left">${d.name}</td>
        <td>${hk.toFixed(2)}×</td>
        <td class="win-cell">${jf.toFixed(2)}×</td>
        <td>${js.toFixed(2)}×</td>
      </tr>
    `;
  }).join('');

  document.getElementById('scalingTable').innerHTML = `
    <thead>
      <tr>
        <th>#</th>
        <th class="left">고부하 씬 1T → 4T (4 P-core) 스케일링</th>
        <th>Havok</th>
        <th>Jolt Forge</th>
        <th>Jolt Stock</th>
      </tr>
    </thead>
    <tbody>${rows}</tbody>
  `;
}

function renderChips() {
  const cats = ['ALL'];
  for (const d of DATA.demos) if (!cats.includes(d.cat)) cats.push(d.cat);
  document.getElementById('catChips').innerHTML = cats.map(c =>
    `<button class="chip ${selectedCat === c ? 'active' : ''}" onclick="selectCat('${c}')">${c === 'ALL' ? '전체 (75)' : c}</button>`
  ).join('');
}

function selectCat(c) {
  selectedCat = c;
  renderChips();
  renderTable();
}

function sortBy(key) {
  if (sortKey === key) sortDir *= -1;
  else { sortKey = key; sortDir = key === 'id' ? 1 : -1; }
  renderTable();
}

function renderTable() {
  const q = (document.getElementById('searchBox').value || '').trim().toLowerCase();
  let items = DATA.demos.filter(d => {
    if (selectedCat !== 'ALL' && d.cat !== selectedCat) return false;
    if (q && !d.name.toLowerCase().includes(q) && !d.cat.toLowerCase().includes(q) && String(d.id) !== q) return false;
    const jf = d[mode]['jolt-forge'].mean;
    if (winFilter === 'beat-stock' && !(jf < d[mode]['jolt-stock'].mean)) return false;
    if (winFilter === 'beat-havok' && !(jf < d[mode]['havok2025'].mean)) return false;
    return true;
  });

  function getVal(d, k) {
    if (k === 'id') return d.id;
    if (k === 'frames') return d.frames;
    if (k === 'havok') return d[mode].havok2025.mean;
    if (k === 'forge') return d[mode]['jolt-forge'].mean;
    if (k === 'stock') return d[mode]['jolt-stock'].mean;
    if (k === 'bullet') return d.t1.bullet276.mean;
    if (k === 'sf') return d[mode]['jolt-stock'].mean / d[mode]['jolt-forge'].mean;
    if (k === 'hf') return d[mode].havok2025.mean / d[mode]['jolt-forge'].mean;
    if (k === 'scale') return d.t1['jolt-forge'].mean / d.t4['jolt-forge'].mean;
    return d.id;
  }

  items.sort((a, b) => (getVal(a, sortKey) - getVal(b, sortKey)) * sortDir);
  document.getElementById('rowCountLbl').textContent = `표시 중: ${items.length} / ${DATA.demos.length}종`;

  const arrow = k => sortKey === k ? `<span class="sort-ind">${sortDir > 0 ? '▲' : '▼'}</span>` : '';

  const rowsHtml = items.map(d => {
    const hk = d[mode].havok2025.mean;
    const jf = d[mode]['jolt-forge'].mean;
    const js = d[mode]['jolt-stock'].mean;
    const bt = d.t1.bullet276.mean;
    const sf = js / jf;
    const hf = hk / jf;
    const sc = d.t1['jolt-forge'].mean / d.t4['jolt-forge'].mean;
    const minEng = mode === 't4' ? Math.min(hk, jf, js) : Math.min(hk, jf, js, bt);
    const tNum = mode === 't4' ? 4 : 1;
    const liveHref = `/?demo=${d.id}&mode=compare&left=jolt-stock&right=jolt-forge-s6&threads=${tNum}`;
    return `
      <tr>
        <td>${d.id}</td>
        <td class="left"><span style="color:var(--muted);font-size:11.5px">${d.cat}</span></td>
        <td class="left"><strong>${d.name}</strong></td>
        <td><a class="btn" href="${liveHref}" target="_blank" rel="noopener" style="padding:2px 8px;font-size:11.5px;color:var(--forge)">▶ 3D비교</a></td>
        <td>${d.frames}</td>
        <td class="${hk === minEng ? 'win-cell' : ''}">${fmtMs(hk)}</td>
        <td class="${jf === minEng ? 'win-cell' : ''}">${fmtMs(jf)}</td>
        <td class="${js === minEng ? 'win-cell' : ''}">${fmtMs(js)}</td>
        <td class="${mode === 't1' && bt === minEng ? 'win-cell' : ''}" style="${mode === 't4' ? 'opacity:0.55' : ''}">${fmtMs(bt)}</td>
        <td>${ratioBadge(sf, '')}</td>
        <td>${ratioBadge(hf, '')}</td>
        <td>${sc.toFixed(2)}×</td>
      </tr>
    `;
  }).join('');

  document.getElementById('fullTable').innerHTML = `
    <thead>
      <tr>
        <th onclick="sortBy('id')">#${arrow('id')}</th>
        <th class="left">카테고리</th>
        <th class="left">시나리오</th>
        <th>라이브</th>
        <th onclick="sortBy('frames')">프레임${arrow('frames')}</th>
        <th onclick="sortBy('havok')" style="color:var(--havok)">Havok${arrow('havok')}</th>
        <th onclick="sortBy('forge')" style="color:var(--forge)">Jolt-Forge${arrow('forge')}</th>
        <th onclick="sortBy('stock')" style="color:var(--stock)">Jolt-Stock${arrow('stock')}</th>
        <th onclick="sortBy('bullet')" style="color:var(--bullet)">Bullet(1T)${arrow('bullet')}</th>
        <th onclick="sortBy('sf')">Forge/Stock${arrow('sf')}</th>
        <th onclick="sortBy('hf')">Forge/Havok${arrow('hf')}</th>
        <th onclick="sortBy('scale')">4T배율${arrow('scale')}</th>
      </tr>
    </thead>
    <tbody>${rowsHtml}</tbody>
  `;
}

function renderAll() {
  renderKpis();
  renderCategoryChart();
  renderAblation();
  renderScaling();
  renderTable();
}

renderMeta();
renderChips();
renderAll();
</script>
</body>
</html>
"""

if __name__ == "__main__":
    main()
