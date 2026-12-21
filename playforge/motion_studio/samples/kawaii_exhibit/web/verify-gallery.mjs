import assert from 'node:assert/strict';
import { mkdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const { chromium } = createRequire(import.meta.url)(process.env.PLAYWRIGHT_PATH || 'playwright');
const output = fileURLToPath(new URL('../../../local/test-results/', import.meta.url));
const url = new URL(process.env.DEMO_URL || 'http://127.0.0.1:18486/');
url.searchParams.set('stage', '4');
mkdirSync(output, { recursive: true });

const browser = await chromium.launch({
  headless: true, executablePath: process.env.CHROME_BIN || undefined,
  args: ['--enable-unsafe-swiftshader', '--use-angle=swiftshader', '--no-first-run'],
});
try {
  const page = await browser.newPage({ viewport: { width: 1360, height: 940 } });
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', message => {
    if (message.type() === 'error' || /SCRIPT ERROR|ERROR:/.test(message.text())) errors.push(message.text());
  });
  await page.goto(url.href, { waitUntil: 'domcontentloaded' });
  await page.waitForFunction(() => document.querySelector('#loading').hidden &&
    document.querySelector('#gallery').options.length === 43 && document.querySelector('#stageNumber').textContent.startsWith('05'));
  assert.equal(await page.inputValue('#gallery'), '4');
  assert.equal(await page.isVisible('.cast'), false);
  assert.equal(await page.isVisible('.target-row'), true);
  const labels = await page.locator('#target option').allTextContents();
  assert.equal(labels.length, 8);
  assert.deepEqual(labels.slice(0, 4), ['Chain 0', 'Gray 0', 'Chain 0.2', 'Gray 0.2']);
  assert.ok(labels.includes('Chain 0.5'));
  assert.ok(labels.includes('Gray 0.5'));
  const allBefore = await page.isChecked('#allTargets');
  await page.locator('#allTargets').click();
  assert.equal(await page.isChecked('#allTargets'), !allBefore);
  await page.selectOption('#target', { label: 'Chain 0.2' });
  await page.locator('#damping').fill('0.37');
  await page.waitForFunction(() => Math.abs(Number(document.querySelector('#damping').value) - 0.37) < 0.001);
  assert.equal(await page.innerText('#actor'), 'Chain 0.2');
  assert.equal(new URL(page.url()).searchParams.get('stage'), '4');
  await page.check('#allTargets');
  await page.waitForTimeout(350);
  await page.screenshot({ path: fileURLToPath(new URL('../../../local/test-results/gallery-desktop.png', import.meta.url)), fullPage: true });

  async function selectStage(pattern) {
    const value = await page.locator('#gallery option').evaluateAll((options, source) => {
      const match = options.find(option => new RegExp(source, 'i').test(option.textContent));
      return match?.value ?? null;
    }, pattern);
    assert.notEqual(value, null, `Missing exhibit ${pattern}`);
    await page.selectOption('#gallery', value);
    await page.waitForFunction(selected => document.querySelector('#gallery').value === selected, value);
  }
  await selectStage('2\\.7');
  assert.equal(new URL(page.url()).searchParams.get('stage'), await page.inputValue('#gallery'));
  await page.click('#nextStage');
  await page.waitForTimeout(100);
  await page.click('#prevStage');
  await page.waitForTimeout(100);
  await selectStage('5\\.5.*치마');
  assert.match((await page.innerText('#stageHint')) + (await page.innerText('#actor')), /충돌/);
  await selectStage('6\\.8.*동적 강성');
  assert.match((await page.innerText('#stageHint')) + (await page.innerText('#actor')), /강성/);

  await page.setViewportSize({ width: 390, height: 844 });
  await page.waitForFunction(() => document.querySelector('#canvas').width === document.querySelector('#stage').clientWidth);
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 390);
  await page.screenshot({ path: fileURLToPath(new URL('../../../local/test-results/gallery-mobile.png', import.meta.url)), fullPage: true });
  await page.click('#homeStage');
  await page.waitForFunction(() => document.querySelector('#gallery').value === '0' && !document.querySelector('.cast').hidden);
  assert.equal(new URL(page.url()).searchParams.get('stage'), '0');
  assert.deepEqual(errors, []);
  console.log('PASS gallery deep link, 42 exhibits, eight damping targets, stage navigation, skirt/dynamic-stiffness exhibits, home, mobile layout');
} finally {
  await browser.close();
}
