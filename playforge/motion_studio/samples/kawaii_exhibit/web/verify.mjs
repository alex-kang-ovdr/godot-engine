import assert from 'node:assert/strict';
import { mkdirSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const { chromium } = createRequire(import.meta.url)(process.env.PLAYWRIGHT_PATH || 'playwright');
const output = fileURLToPath(new URL('../../../local/test-results/', import.meta.url));
const url = new URL(process.env.DEMO_URL || 'http://127.0.0.1:18486/');
const files = process.argv.slice(2);
if (files.length) {
  assert.equal(files.length, 2, 'Expected a GLB and a profile JSON');
  assert.equal(url.hostname, '127.0.0.1', 'Use local files only on the local server');
}
mkdirSync(output, { recursive: true });
const browser = await chromium.launch({
  headless: true, executablePath: process.env.CHROME_BIN || undefined,
  args: ['--enable-unsafe-swiftshader', '--use-angle=swiftshader', '--no-first-run'],
});
try {
  const page = await browser.newPage({ viewport: { width: 1360, height: 940 }, acceptDownloads: true });
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', message => {
    if (message.type() === 'error' || /SCRIPT ERROR|ERROR:/.test(message.text())) errors.push(message.text());
  });
  await page.goto(url.href, { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(() => document.querySelector('#loading').hidden &&
    Number(document.querySelector('#seek').value) > 0, null, { timeout: 60000 });
  assert.match(await page.innerText('#stats'), /2 체인 · 44 본/);
  async function layout(width) {
    await page.waitForFunction(() => document.querySelector('#canvas').width === document.querySelector('#stage').clientWidth);
    const panel = await page.locator('.panel').boundingBox();
    const viewer = await page.locator('#viewer').boundingBox();
    assert.ok(viewer.y + viewer.height <= panel.y);
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), width);
    await page.screenshot({ path: join(output, 'kawaii-web-' + width + '.png'), fullPage: true });
  }
  await layout(1360);
  await page.click('#play');
  await page.waitForFunction(() => document.querySelector('#live').textContent === '정지');
  const frame = Number(await page.inputValue('#seek'));
  await page.click('#step');
  assert.equal(Number(await page.inputValue('#seek')), (frame + 1) % 240);
  await page.selectOption('#chain', '1');
  await page.selectOption('#motion', '1');
  await page.selectOption('#speed', '.5');
  await page.locator('#damping').fill('0.42');
  await page.locator('#windX').fill('0.3');
  const overlays = ['colliders', 'constraints', 'bones', 'angles', 'forces', 'reference'];
  for (const id of overlays) await page.locator('#' + id).check();
  for (const enabled of [false, true]) {
    await page.click('.power');
    assert.equal(await page.isChecked('#physics'), enabled);
  }
  await page.locator('#seek').fill('92');
  await page.waitForFunction(() => document.querySelector('#frame').value.startsWith('093') &&
    document.querySelector('#live').textContent === '정지');
  assert.equal(await page.inputValue('#windX'), '0.3');
  const download = page.waitForEvent('download');
  await page.click('#save');
  const profile = JSON.parse(readFileSync(await (await download).path(), 'utf8'));
  assert.equal(profile.modifiers[1].damping, 0.42);
  assert.equal(profile.modifiers[1].limits[0].type, 'TaperedCapsule');
  await page.click('#reset');
  assert.equal(await page.inputValue('#damping'), '0.1');
  for (const id of overlays) await page.locator('#' + id).uncheck();
  if (files.length) {
    await page.locator('#files').setInputFiles(files);
    await page.waitForSelector('#example:visible');
    console.log('PASS GLB + JSON', await page.innerText('#stats'));
    await page.click('#example');
    assert.equal(await page.innerText('#actor'), 'Miu');
  }
  await page.setViewportSize({ width: 390, height: 844 });
  await layout(390);
  assert.deepEqual(errors, []);
  console.log('PASS WebGL playback, controls, overlays, JSON, desktop and mobile layouts');
} finally {
  await browser.close();
}
