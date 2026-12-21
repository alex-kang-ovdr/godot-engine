import assert from 'node:assert/strict';
import { mkdirSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const { chromium } = createRequire(import.meta.url)(process.env.PLAYWRIGHT_PATH || 'playwright');
const output = fileURLToPath(new URL('../../../local/test-results/', import.meta.url));
const gallery = JSON.parse(readFileSync(new URL('../../../local/kawaii-map/gallery.json', import.meta.url), 'utf8'));
const url = new URL(process.env.DEMO_URL || 'http://127.0.0.1:18486/');
url.searchParams.set('stage', '6'); // 2.1 Damping, after the home entry.
mkdirSync(output, { recursive: true });

assert.equal(gallery.length, 63, 'gallery.json exhibit count');
const exhibitById = new Map(gallery.map((entry, index) => [entry.id, { entry, stage: index + 1 }]));
for (const id of ['KPS_03_03', 'KPS_05_05', 'KPS_06_08', 'KPS_07_01']) {
  assert.ok(exhibitById.has(id), `gallery.json is missing ${id}`);
}

const browser = await chromium.launch({
  headless: true, executablePath: process.env.CHROME_BIN || undefined,
  args: ['--enable-unsafe-swiftshader', '--use-angle=swiftshader', '--no-first-run'],
});
try {
  const page = await browser.newPage({ viewport: { width: 1360, height: 940 } });
  page.setDefaultTimeout(90_000);
  page.setDefaultNavigationTimeout(90_000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', message => {
    if (message.type() === 'error' || /SCRIPT ERROR|ERROR:/.test(message.text())) errors.push(message.text());
  });
  await page.goto(url.href, { waitUntil: 'domcontentloaded', timeout: 90_000 });
  await page.waitForFunction(() => document.querySelector('#loading').hidden &&
    document.querySelector('#gallery').options.length === 64 &&
    document.querySelector('#stageNumber').textContent.trim() === '07 / 64', null, { timeout: 90_000 });

  const damping = gallery[5];
  assert.equal(damping.id, 'KPS_02_01');
  assert.equal(await page.inputValue('#gallery'), '6');
  assert.equal(await page.textContent('#stageHint'), damping.hint);
  assert.equal(await page.isVisible('.cast'), false);
  assert.equal(await page.isVisible('.target-row'), true);
  const dampingLabels = damping.items.map(item => item.label);
  assert.equal(dampingLabels.length, 3);
  const dampingTargetLabels = await page.locator('#target option').allTextContents();
  assert.deepEqual(dampingTargetLabels, dampingLabels);
  assert.equal(await page.innerText('#actor'), dampingLabels[0]);
  await page.selectOption('#target', '2');
  await page.waitForFunction(label => document.querySelector('#actor').textContent === label, dampingLabels[2], { timeout: 90_000 });
  assert.equal(new URL(page.url()).searchParams.get('stage'), '6');
  await page.uncheck('#allTargets');
  await page.locator('#damping').fill('0.37');
  assert.equal(await page.inputValue('#damping'), '0.37');
  await page.click('#reset');
  assert.equal(await page.inputValue('#damping'), '0.5');
  await page.check('#allTargets');
  await page.screenshot({ path: fileURLToPath(new URL('../../../local/test-results/gallery-damping-desktop.png', import.meta.url)), fullPage: true });

  async function selectExhibit(id) {
    const { entry, stage } = exhibitById.get(id);
    await page.selectOption('#gallery', String(stage));
    await page.waitForFunction(({ value, number }) => document.querySelector('#gallery').value === value &&
      document.querySelector('#stageNumber').textContent.trim() === number,
    { value: String(stage), number: `${String(stage + 1).padStart(2, '0')} / 64` }, { timeout: 90_000 });
    assert.equal(new URL(page.url()).searchParams.get('stage'), String(stage));
    assert.equal(await page.textContent('#stageHint'), entry.hint);
    const expectedLabels = entry.items.map(item => item.label);
    assert.deepEqual(await page.locator('#target option').allTextContents(), expectedLabels);
    assert.equal(await page.innerText('#actor'), expectedLabels[0]);
    if (expectedLabels.length > 1) {
      const lastIndex = expectedLabels.length - 1;
      await page.selectOption('#target', String(lastIndex));
      await page.waitForFunction(label => document.querySelector('#actor').textContent === label, expectedLabels[lastIndex], { timeout: 90_000 });
      await page.selectOption('#target', '0');
      await page.waitForFunction(label => document.querySelector('#actor').textContent === label, expectedLabels[0], { timeout: 90_000 });
    }
    console.log(`PASS ${id} stage=${stage} title=${entry.title} labels=${JSON.stringify(expectedLabels)}`);
    return { entry, stage };
  }

  await selectExhibit('KPS_03_03');
  const skirt = await selectExhibit('KPS_05_05');
  assert.match(skirt.entry.title, /^5\.5/);
  const dynamic = await selectExhibit('KPS_06_08');
  assert.match(dynamic.entry.title, /^6\.8/);
  const full = await selectExhibit('KPS_07_01');
  assert.match(full.entry.title, /^7\.1/);

  await page.selectOption('#gallery', String(dynamic.stage));
  await page.waitForFunction(value => document.querySelector('#gallery').value === value, String(dynamic.stage), { timeout: 90_000 });
  await page.setViewportSize({ width: 390, height: 844 });
  await page.waitForFunction(() => document.querySelector('#canvas').width === document.querySelector('#stage').clientWidth, null, { timeout: 90_000 });
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 390);
  await page.screenshot({ path: fileURLToPath(new URL('../../../local/test-results/gallery-6_8-mobile.png', import.meta.url)), fullPage: true });

  await page.click('#homeStage');
  await page.waitForFunction(() => document.querySelector('#gallery').value === '0' && !document.querySelector('.cast').hidden,
    null, { timeout: 90_000 });
  assert.equal(new URL(page.url()).searchParams.get('stage'), '0');
  assert.deepEqual(errors, []);
  console.log(`PASS gallery deep link, ${gallery.length} exhibits + home, Damping targets, ids/labels, 3.3/5.5/6.8/7.1, home and mobile`);
} finally {
  await browser.close();
}
