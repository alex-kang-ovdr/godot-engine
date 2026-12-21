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
  assert.equal(await page.innerText('#actor'), 'GrayChan');
  assert.match(await page.innerText('#stats'), /4 체인 · 41 본/);
  assert.ok(await page.isChecked('#compare'));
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
  await page.selectOption('#motion', { label: 'Idle' });
  await page.selectOption('#chain', { label: 'Skirt' });
  await page.check('#taper');
  assert.ok(await page.isChecked('#colliders'));
  await page.selectOption('#speed', '.5');
  await page.locator('#damping').fill('0.42');
  await page.locator('#windX').fill('0.3');
  await page.click('#kano');
  assert.equal(await page.innerText('#actor'), 'Kano');
  assert.equal(await page.locator('#motion option:checked').innerText(), 'Run');
  assert.equal(await page.inputValue('#windX'), '0');
  assert.match(await page.innerText('#stats'), /4 체인/);
  console.log('PASS Kano', await page.innerText('#stats'));
  await page.uncheck('#compare');
  await page.selectOption('#chain', { label: 'BeltAndRibbons' });
  await page.locator('#damping').fill('0.31');
  await page.click('#gray');
  await page.check('#compare');
  await page.selectOption('#chain', { label: 'Skirt' });
  assert.equal(await page.inputValue('#damping'), '0.42');
  assert.ok(await page.isChecked('#taper'));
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
  const skirt = Object.values(profile.modifiers).find(m => m.name === 'Skirt');
  assert.equal(skirt.damping, 0.42);
  assert.equal(skirt.limits[0].type, 'TaperedCapsule');
  assert.ok(skirt.limits[0].radius0 > skirt.limits[0].radius1);
  await page.click('#reset');
  assert.equal(await page.inputValue('#damping'), '0.15');
  assert.ok(!await page.isChecked('#taper'));
  for (const id of overlays) await page.locator('#' + id).uncheck();
  if (files.length) {
    await page.locator('#files').setInputFiles(files);
    await page.waitForFunction(() => document.querySelector('#compare').disabled);
    console.log('PASS GLB + JSON', await page.innerText('#stats'));
    await page.click('#gray');
    assert.equal(await page.innerText('#actor'), 'GrayChan');
  }
  await page.setViewportSize({ width: 390, height: 844 });
  await layout(390);
  assert.deepEqual(errors, []);
  console.log('PASS WebGL playback, controls, overlays, JSON, desktop and mobile layouts');
} finally {
  await browser.close();
}
