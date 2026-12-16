// Headless integration check against running local servers and the GPU worker.
const assert = require('node:assert/strict');
const path = require('node:path');
const { chromium } = require(require.resolve('playwright-core', { paths: [
  __dirname, path.resolve(__dirname, '../../../results/report_web'),
  'D:/Github/GoDotProjects-worktrees/Godot-Refactoring-NPR/playforge/yebis/results/npr_web/node_modules'
]}));

async function test(browser, mobile) {
  const page = await browser.newPage({viewport: mobile ? {width:390,height:844} : {width:1440,height:960}});
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.setDefaultTimeout(8500);
  await page.goto('http://127.0.0.1:' + (mobile ? 18767 : 18766));
  await page.locator('[data-implementation="적용 완료"]').click();
  assert.equal(await page.locator('#count').innerText(), '73건');
  await page.locator('.entry').first().click();
  await page.locator('#liveHero').check();
  await page.locator('#livePost').selectOption('2');
  const frame = page.waitForResponse(r => r.url().includes('/api/live/') && r.url().includes('hero=1'));
  await page.locator('#liveToggle').click();
  assert.equal((await frame).status(),200);
  await page.waitForFunction(() => document.querySelector('#liveFrame')?.naturalWidth === 640);
  assert((await page.locator('#metricsValues').innerText()).includes('측정 완료'));
  assert((await page.locator('#metricsBaseline').innerText()).includes('드로우콜'));
  await page.locator('#liveAuto').check();
  await page.waitForFunction(() => !document.querySelector('#liveStatus').textContent.includes('회전 0°'));
  assert(await page.locator('#detail').evaluate(el => el.scrollWidth <= el.clientWidth + 1));
  await page.locator('#liveToggle').click();
  assert(await page.locator('#liveFrame').isHidden());
  if (mobile) await page.locator('.dismiss').click();
  await page.locator('#reset').click();
  await page.locator('#q').fill('Stencil_ID_Definitions');
  await page.locator('.entry').first().click();
  await page.waitForFunction(() => document.querySelector('#engineMetrics')?.innerText.includes('GPU 비교 통과'));
  assert.deepEqual(errors, []);
  await page.close();
  console.log(mobile ? 'MOBILE_LAYOUT_OK' : 'DESKTOP_OK');
}

(async () => {
  const browser = await chromium.launch({headless:true, executablePath:process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe'});
  try { for (const mobile of [false,true]) await test(browser,mobile); }
  finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
