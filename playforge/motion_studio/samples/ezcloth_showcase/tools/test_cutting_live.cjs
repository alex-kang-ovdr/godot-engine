const assert = require('node:assert/strict');
const { chromium } = require('playwright-core');

const baseUrl = process.argv[2];
if (!baseUrl) {
  console.error('Usage: node tools/test_cutting_live.cjs http://127.0.0.1:18932/');
  process.exit(2);
}

const parseFrame = payload => {
  if (typeof payload !== 'string') return null;
  try { return JSON.parse(payload); } catch { return null; }
};

function watchFrames(page) {
  const sent = [];
  const received = [];
  page.on('websocket', socket => {
    if (!socket.url().endsWith('/live')) return;
    socket.on('framesent', frame => {
      const message = parseFrame(frame.payload);
      if (message) sent.push(message);
    });
    socket.on('framereceived', frame => {
      const message = parseFrame(frame.payload);
      if (message) received.push(message);
    });
  });
  return { sent, received };
}

async function waitForInput(frames, tool, phase, timeout = 20000) {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    if (frames.some(message => message.type === 'input' && message.tool === tool && message.phase === phase)) return;
    await new Promise(resolve => setTimeout(resolve, 40));
  }
  assert.fail(`Timed out waiting for ${tool}:${phase}`);
}

async function waitForText(locator, expected, timeout = 10000) {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    if ((await locator.textContent())?.trim() === expected) return;
    await new Promise(resolve => setTimeout(resolve, 50));
  }
  assert.fail(`Timed out waiting for text: ${expected}`);
}

async function selectTool(page, tool) {
  const button = page.locator(`[data-cmd="${tool}"]`);
  await button.first().evaluate(el => el.click());
  await page.waitForFunction(name => window.lab?.tool === name, tool, { timeout: 20000 });
}

async function drag(page, canvas, from, to, onHold) {
  const box = await canvas.boundingBox();
  assert.ok(box, '3D canvas is visible');
  const sx = box.x + box.width * from[0];
  const sy = box.y + box.height * from[1];
  const ex = box.x + box.width * to[0];
  const ey = box.y + box.height * to[1];
  await page.mouse.move(sx, sy);
  await page.mouse.down();
  await page.mouse.move(ex, ey, { steps: 2 });
  if (onHold) await onHold();
  await page.mouse.up();
}

(async () => {
  const browser = await chromium.launch({
    channel: 'chrome',
    headless: true,
    args: ['--enable-unsafe-swiftshader', '--use-angle=swiftshader'],
  });
  const context = await browser.newContext({
    viewport: { width: 320, height: 600 },
    deviceScaleFactor: 1,
    isMobile: true,
    hasTouch: true,
  });
  const failures = [];
  const clients = [];
  try {
    for (const name of ['A', 'B']) {
      const page = await context.newPage();
      const frames = watchFrames(page);
      page.on('pageerror', error => failures.push(`${name}: ${error.message}`));
      page.on('console', message => {
        if (/SHADER ERROR|SCRIPT ERROR|ERROR:|cut-error/.test(message.text()))
          failures.push(`${name}: ${message.text().slice(0, 180)}`);
      });
      await page.addInitScript(() => {
        window.lab = null;
        addEventListener('message', event => {
          if (event.data?.type === 'cut-state') window.lab = event.data;
        });
      });
      const url = new URL(baseUrl);
      url.searchParams.set('role', 'eve');
      await page.goto(url.href, { waitUntil: 'domcontentloaded', timeout: 45000 });
      await page.waitForFunction(() => window.lab?.role === 'eve' && !window.lab.busy, null, { timeout: 120000 });
      await page.locator('.cut-live-status:not([hidden])').waitFor({ timeout: 15000 });
      clients.push({ page, frames });
    }

    const [a, b] = clients;
    const pageA = a.page;
    const pageB = b.page;
    const liveB = pageB.frameLocator('#engine');
    const status = pageB.locator('.cut-live-status');
    await waitForText(pageB.locator('.cut-live-main'), '2명 접속');
    assert.equal(await pageB.locator('.cut-live-role').textContent(), '같은 캐릭터 2명');
    assert.equal(await pageA.locator('html[data-fixed]').count(), 1, 'fixed mobile app is loaded');

    const actorButton = pageA.locator('#actor-btn');
    const actorPanel = pageA.locator('#actor-panel');
    await actorButton.click();
    await actorPanel.waitFor({ state: 'visible' });
    assert.equal(await actorButton.getAttribute('aria-expanded'), 'true');
    assert.equal(await actorPanel.locator('[data-cmd]').count(), 3, 'actor panel has three character choices');
    await pageA.keyboard.press('Escape');
    await actorPanel.waitFor({ state: 'hidden' });
    assert.equal(await actorButton.getAttribute('aria-expanded'), 'false');

    const canvasA = pageA.frameLocator('#engine').locator('canvas');
    await selectTool(pageA, 'suit');
    await canvasA.hover({ position: { x: 190, y: 250 } });
    await liveB.locator('.cut-live-peer').first().waitFor({ timeout: 20000 });
    await waitForInput(b.frames.received, 'suit', 'hover');
    // Record brief overlay changes in the iframe, even when GPU emulation stalls the test runner.
    const engine = await pageB.locator('#engine').elementHandle().then(handle => handle.contentFrame());
    await engine.locator('.cut-live-overlay').evaluate(node => {
      window.liveTrace = { strokes: 0, busy: false };
      const paths = new WeakSet();
      new MutationObserver(() => {
        for (const path of document.querySelectorAll('.cut-live-stroke[d]')) {
          if (!paths.has(path)) { paths.add(path); window.liveTrace.strokes++; }
        }
        if (document.querySelector('.cut-live-toast:not([hidden])')) window.liveTrace.busy = true;
      }).observe(node,{subtree:true,attributes:true,childList:true});
    });

    for (const tool of ['press', 'pull', 'water', 'suit', 'hair']) {
      await selectTool(pageA, tool);
      const box = await canvasA.boundingBox();
      assert.ok(box, '3D canvas is visible');
      await drag(pageA, canvasA, [0.39, 0.56], [0.61, 0.56], async () => {
        if (['press', 'pull', 'water'].includes(tool)) {
          await pageB.waitForFunction(t => t === 'press' ? lab.pressing : t === 'pull' ? lab.pulling : lab.wet > 0,
            tool, { timeout: 20000 });
        }
      });
      await waitForInput(a.frames.sent, tool, 'down');
      await waitForInput(a.frames.sent, tool, 'up');
      await waitForInput(b.frames.received, tool, 'up');
      console.log('Received', tool);
      if (tool === 'suit' || tool === 'hair') {
        // Horizontal SVG paths have a zero-height bounding box even with a visible stroke.
        await engine.waitForFunction(n => window.liveTrace.strokes >= n, tool === 'suit' ? 1 : 2, { timeout: 20000 });
      }
    }

    await pageB.waitForFunction(() => lab.cuts > 0 && lab.tool === 'suit', null, {timeout: 20000});
    a.frames.sent.length = 0;
    a.frames.received.length = 0;
    // A holds press while B uses suit; the independent tool remains available.
    await selectTool(pageA, 'press');
    await canvasA.hover({ position: { x: 185, y: 300 } });
    await pageA.mouse.down();
    await waitForInput(a.frames.sent, 'press', 'down');
    const canvasB = pageB.frameLocator('#engine').locator('canvas');
    await selectTool(pageB, 'suit');
    await drag(pageB, canvasB, [0.42, 0.50], [0.59, 0.54]);
    await waitForInput(b.frames.sent, 'suit', 'down');
    await waitForInput(a.frames.received, 'suit', 'down');
    await selectTool(pageB, 'press');
    const boxB = await canvasB.boundingBox();
    assert.ok(boxB, 'second 3D canvas is visible');
    await pageB.mouse.move(boxB.x + boxB.width * 0.5, boxB.y + boxB.height * 0.5);
    await pageB.mouse.down();

    await engine.waitForFunction(() => window.liveTrace.busy, null, {timeout: 20000});
    assert.ok(!a.frames.received.some(message => message.type === 'input' && message.tool === 'press' && message.phase === 'down'),
      'conflicting press is rejected without changing the holder');
    await pageB.mouse.up();
    await pageA.mouse.up();
    await waitForInput(a.frames.sent, 'press', 'up');

    await pageA.close();
    await waitForText(pageB.locator('.cut-live-main'), '1명 접속');
    assert.equal(await status.getAttribute('data-offline'), 'false');
    assert.deepEqual(failures, []);
    console.log('PASS two Eve clients: presence, hover, press, pull, water, suit, hair, conflict, disconnect');
  } finally {
    await context.close();
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
