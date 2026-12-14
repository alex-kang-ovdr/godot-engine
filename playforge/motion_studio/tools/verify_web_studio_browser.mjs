#!/usr/bin/env node
/**
 * Real GPU Chromium WebGL2 Verification + 4-Shot Evidence Gallery Generator
 * Launches web_studio/server.mjs, opens in Playwright Chromium with WebGL2 enabled,
 * asserts 0 pageerror/console.error, verifies 1 shared WebGL context across Dual Split,
 * verifies GLB skinned meshes (Hero 85b, Soldier 114b, Ninja 69b), Flow View, Collab Lock,
 * Record->Movie timeline scrub, and outputs PNG screenshots + evidence/index.html.
 */

import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { startServer } from '../web_studio/server.mjs';

const require = createRequire('D:/Github/GoDotProjects-worktrees/PlayHub-Platform/forge/package.json');
const { chromium } = require('playwright');

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const MOTION_ROOT = path.resolve(__dirname, '..');
const EVIDENCE_DIR = path.join(MOTION_ROOT, 'test-results', 'MotionStudio-WebJS', 'evidence');

fs.mkdirSync(EVIDENCE_DIR, { recursive: true });

function sampleCanvasNonUniform(page, selector) {
  return page.evaluate((sel) => {
    const cvs = document.querySelector(sel);
    const stage = document.querySelector('.viewport-stage');
    if (!cvs) return { ok: false, reason: 'missing canvas' };
    if (sel === '#shared-webgl-canvas') {
      const gl = cvs.getContext('webgl2') || cvs.getContext('webgl');
      if (!gl) return { ok: false, reason: 'no webgl context' };
      const w = cvs.width, h = cvs.height;
      const r = stage ? stage.getBoundingClientRect() : { left: 0, top: 150, right: w, bottom: 520 };
      const glLeft = Math.max(0, Math.floor(r.left));
      const glRight = Math.min(w - 1, Math.floor(r.right));
      const glBottom = Math.max(0, Math.floor(h - r.bottom));
      const glTop = Math.min(h - 1, Math.floor(h - r.top));
      const px = new Uint8Array(4);
      let nonBg = 0;
      let maxSample = [0, 0, 0, 0];
      for (let fy = 0.2; fy <= 0.8; fy += 0.1) {
        for (let fx = 0.25; fx <= 0.75; fx += 0.05) {
          const x = Math.floor(glLeft + (glRight - glLeft) * fx);
          const y = Math.floor(glBottom + (glTop - glBottom) * fy);
          gl.readPixels(x, y, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
          if (px[0] + px[1] + px[2] > maxSample[0] + maxSample[1] + maxSample[2]) maxSample = [px[0], px[1], px[2], px[3]];
          if (px[0] > 28 || px[1] > 35 || px[2] > 48) nonBg++;
        }
      }
      return { ok: nonBg > 0, nonBg, maxSample, rect: { glLeft, glRight, glBottom, glTop }, width: w, height: h };
    }
    return { ok: cvs.width > 0 && cvs.height > 0, width: cvs.width, height: cvs.height };
  }, selector);
}

const { server, port } = await startServer({ port: 0, host: '127.0.0.1', motionStudioRoot: MOTION_ROOT });
const baseUrl = `http://127.0.0.1:${port}/`;

let browser;
const consoleErrors = [];
const pageErrors = [];
const report = {
  timestamp: new Date().toISOString(),
  url: baseUrl,
  checks: {},
  screenshots: [],
};

const chromePath = [
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
].find((p) => fs.existsSync(p));

try {
  browser = await chromium.launch({
    ...(chromePath ? { executablePath: chromePath } : {}),
    headless: true,
    args: [
      '--enable-webgl',
      '--ignore-gpu-blocklist',
      '--use-gl=angle',
      '--use-angle=d3d11',
    ],
  });
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
  const page = await context.newPage();

  page.on('console', (msg) => {
    if (msg.type() === 'error') consoleErrors.push(msg.text());
  });
  page.on('pageerror', (err) => {
    pageErrors.push(err.message);
  });

  await page.goto(baseUrl, { waitUntil: 'networkidle' });

  // Wait for Hero GLB (85 bones) + WebSocket connect, then detach any running PIE so Shots 1-4 test Standalone GLB 3D meshes deterministically
  await page.waitForFunction(() => {
    const d = window.__motionStudioDebug;
    return d && d.wsConnected && d.slots.length >= 2 && d.slots[0].boneCount >= 80;
  }, { timeout: 25000 });
  const hadPie = await page.evaluate(async () => {
    const st = await (await fetch('/api/state')).json();
    await fetch('/api/slot/detach', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ slotId: 'slot-1' }) });
    await fetch('/api/slot/detach', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ slotId: 'slot-2' }) });
    return (st.instances || []).length > 0;
  });
  await page.waitForTimeout(700);

  const dbg1 = await page.evaluate(() => ({
    webglContextCount: window.__motionStudioDebug.webglContextCount,
    wsConnected: window.__motionStudioDebug.wsConnected,
    transportMode: window.__motionStudioDebug.transportMode,
    slot0: window.__motionStudioDebug.slots[0],
  }));
  assert.equal(dbg1.webglContextCount, 1);
  assert.equal(dbg1.wsConnected, true);
  assert.equal(dbg1.slot0.loadedCharacter, 'Hero');
  assert.equal(dbg1.slot0.boneCount, 85);
  assert.equal(dbg1.slot0.stateCount, 33);

  // Also check WebGL pixels are drawn
  const glCheck = await sampleCanvasNonUniform(page, '#shared-webgl-canvas');
  assert.equal(glCheck.ok, true, `Shared WebGL2 canvas must render 3D character pixels: ${JSON.stringify(glCheck)}`);
  report.checks.heroDefault = { ...dbg1, glCheck };

  const shot1 = '01-hero-default-layout.png';
  await page.screenshot({ path: path.join(EVIDENCE_DIR, shot1) });
  report.screenshots.push({ file: shot1, title: 'Hero 85본 WebGL2 3D + HAT Default Layout (33 States / WS Bin2)' });

  // Shot 2: Dual Split with Soldier (114 bones) + Ninja (69 bones) sharing 1 WebGL context
  await page.click('#btn-mode-split');
  await page.evaluate(async () => {
    await window.__motionStudioDebug.selectCharacter('slot-1', 'Soldier.json');
    await window.__motionStudioDebug.selectCharacter('slot-2', 'Ninja.json');
  });
  await page.waitForFunction(() => {
    const s = window.__motionStudioDebug.slots;
    return s[0]?.loadedCharacter === 'Soldier' && s[0]?.boneCount >= 110 && s[1]?.loadedCharacter === 'Ninja' && s[1]?.boneCount >= 65;
  }, { timeout: 25000 });
  await page.waitForTimeout(700);

  const dbg2 = await page.evaluate(() => ({
    webglContextCount: window.__motionStudioDebug.webglContextCount,
    viewMode: window.__motionStudioDebug.viewMode,
    slots: window.__motionStudioDebug.slots,
  }));
  assert.equal(dbg2.webglContextCount, 1, 'Dual Split must use exactly 1 shared WebGL context');
  assert.equal(dbg2.viewMode, 'split');
  report.checks.dualSplit = dbg2;

  const shot2 = '02-dual-split-soldier-ninja.png';
  await page.screenshot({ path: path.join(EVIDENCE_DIR, shot2) });
  report.screenshots.push({ file: shot2, title: 'Dual Split: Soldier (114본) + Ninja (69본) · 단일 WebGL 컨텍스트 공유' });

  // Shot 3: Single mode Hero, Flow View (F), Scratchpad + Collab Lock WRITER + Rebuild
  await page.click('#btn-mode-tabs');
  await page.evaluate(async () => {
    await window.__motionStudioDebug.selectCharacter('slot-1', 'Hero.json');
    window.__motionStudioDebug.setGraphMode('slot-1', 'flow');
  });
  await page.click('#btn-lock-acquire');
  await page.waitForFunction(() => document.getElementById('lock-status-pill')?.textContent?.includes('WRITER'), { timeout: 5000 });
  await page.waitForTimeout(500);

  const shot3 = '03-flow-view-collab-writer.png';
  await page.screenshot({ path: path.join(EVIDENCE_DIR, shot3) });
  report.screenshots.push({ file: shot3, title: 'Flow View (F) 계층 트리 + Collab Lock WRITER (Fencing Token)' });

  // Shot 4: Movie Layout + Record -> Stop -> Movie Mode + Timeline Scrub
  await page.selectOption('#layout-preset-select', 'Movie');
  await page.evaluate(() => window.__motionStudioDebug.toggleRecord('slot-1'));
  await page.waitForTimeout(900);
  await page.evaluate(() => window.__motionStudioDebug.toggleRecord('slot-1'));
  await page.waitForTimeout(250);
  await page.evaluate(() => {
    const s = window.__motionStudioDebug.slots[0];
    window.__motionStudioDebug.scrubTo('slot-1', Math.floor((s.ringCount || 10) / 2));
  });
  await page.waitForTimeout(350);

  const dbg4 = await page.evaluate(() => window.__motionStudioDebug.slots[0]);
  assert.equal(dbg4.movieLoaded, true, 'Record -> Stop must enter Movie Mode');
  assert.ok(dbg4.ringCount >= 10, `Expected >=10 recorded frames, got ${dbg4.ringCount}`);
  report.checks.movieScrub = dbg4;

  const shot4 = '04-movie-timeline-scrub.png';
  await page.screenshot({ path: path.join(EVIDENCE_DIR, shot4) });
  report.screenshots.push({ file: shot4, title: 'Movie 레이아웃 + HAT 클립 흐름 타임라인 녹화 및 프레임 스크럽' });

  if (hadPie) {
    await page.selectOption('#layout-preset-select', 'Default');
    await page.evaluate(async () => {
      await fetch('/api/slot/auto', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ slotId: 'slot-1', enabled: true }) });
    });
    await page.waitForTimeout(1200);
    const shot5 = '05-pie-live-link-ws-bin2.png';
    await page.screenshot({ path: path.join(EVIDENCE_DIR, shot5) });
    report.screenshots.push({ file: shot5, title: '실행 중 PIE Live Link WebSocket Binary v2 (30Hz) 실시간 연동' });
  }

  assert.equal(pageErrors.length, 0, `Page errors detected: ${pageErrors.join('; ')}`);
  assert.equal(consoleErrors.length, 0, `Console errors detected: ${consoleErrors.join('; ')}`);
  report.consoleErrors = consoleErrors;
  report.pageErrors = pageErrors;
  report.status = 'BROWSER_GPU_VERIFY_PASS';

  const galleryHtml = `<!doctype html>
<html lang="ko">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>MotionStudio WebJS · WebGL2 GPU 증거 갤러리</title>
  <style>
    body{margin:0;padding:20px;background:#0b111a;color:#e4eef9;font:14px/1.5 "Segoe UI","Pretendard",sans-serif}
    h1{margin:0 0 6px;font-size:20px;color:#5ff5c8}
    .meta{color:#8ea7c4;font-size:12.5px;margin-bottom:18px}
    .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(460px,1fr));gap:16px}
    .card{background:#121b28;border:1px solid #263952;border-radius:8px;overflow:hidden}
    .card img{width:100%;display:block;border-bottom:1px solid #263952}
    .card .cap{padding:10px 12px;font-weight:600;font-size:13px}
    pre{background:#080d14;border:1px solid #263952;border-radius:8px;padding:12px;overflow:auto;font-size:12px;color:#bfe4ff}
  </style>
</head>
<body>
  <h1>Forge Motion Studio WebJS · WebGL2 실검증 증거 갤러리</h1>
  <div class="meta">검증 시각: ${report.timestamp} · WebGL 컨텍스트 수: 1 (공유 Scissor) · Console/Page Error: 0건 · 상태: ${report.status}</div>
  <div class="grid">
    ${report.screenshots.map((s) => `<div class="card"><a href="${s.file}" target="_blank"><img src="${s.file}" alt="${s.title}" /></a><div class="cap">${s.title}</div></div>`).join('\n    ')}
  </div>
  <h2>실측 JSON 리포트</h2>
  <pre>${JSON.stringify(report, null, 2)}</pre>
</body>
</html>`;
  fs.writeFileSync(path.join(EVIDENCE_DIR, 'index.html'), galleryHtml, 'utf-8');
  fs.writeFileSync(path.join(EVIDENCE_DIR, 'report.json'), JSON.stringify(report, null, 2), 'utf-8');
  console.log(JSON.stringify(report, null, 2));
} finally {
  if (browser) await browser.close();
  await new Promise((r) => server.close(r));
}
