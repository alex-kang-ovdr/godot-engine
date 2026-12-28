const {chromium} = require('playwright');
const assert = require('node:assert/strict');

(async () => {
  const url = new URL(process.argv[2] || 'http://127.0.0.1:8794/');
  url.searchParams.set('role', 'tachy');
  const browser = await chromium.launch({channel:'chrome', headless:true,
    args:['--use-angle=swiftshader', '--enable-unsafe-swiftshader']});
  try {
    const page = await browser.newPage({viewport:{width:390,height:680},
      deviceScaleFactor:0.6, hasTouch:true, isMobile:true});
    const downloads = [];
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    page.context().on('request', request => {
      if (request.serviceWorker()) downloads.push(new URL(request.url()).pathname.split('/').pop());
    });
    await page.addInitScript(() => window.addEventListener('message', event => {
      if (event.origin === location.origin && event.data?.type === 'cut-state') window.lab = event.data;
    }));
    const ready = role => page.waitForFunction(r => window.lab?.role === r && !lab.busy,
      role, {timeout:150000});
    await page.goto(url.href, {waitUntil:'domcontentloaded'});
    await ready('tachy');
    assert(downloads.includes('index.side.wasm') && downloads.includes('tachy.glb'));
    downloads.length = 0;
    await page.reload({waitUntil:'domcontentloaded'});
    await ready('tachy');
    assert.deepEqual(downloads, [], 'engine and initial character should be cached');
    const models = new Map([['tachy', await page.evaluate(() => lab.model_id)]]);
    await page.evaluate(() => {
      const overlay = document.querySelector('#startup');
      window.loadingScreens = 0;
      new MutationObserver(() => {
        if (!overlay.hidden) window.loadingScreens++;
      }).observe(overlay, {attributes:true, attributeFilter:['hidden']});
    });
    const assets = [];
    page.on('request', request => {
      if (new URL(request.url()).pathname.includes('/assets/')) assets.push(request.url());
    });
    for (const [role, expected] of [['eve',['eve.glb']], ['tachy',[]], ['shogun',['shogun.pck']],
                                    ['eve',[]], ['shogun',[]]]) {
      downloads.length = assets.length = 0;
      await page.evaluate(() => { window.loadingScreens = 0; });
      const start = Date.now();
      await page.locator('#actor-btn').tap();
      await page.locator('[data-cmd="' + role + '"]').first().tap();
      await ready(role);
      assert.deepEqual(downloads, expected, role);
      const [id, screens] = await page.evaluate(() => [lab.model_id, window.loadingScreens]);
      assert(id, 'missing model identity');
      if (models.has(role)) {
        assert.equal(id, models.get(role), role + ' rebuilt its model');
        assert.equal(screens, 0, role + ' reopened the loading overlay');
        assert.deepEqual(assets, [], role + ' read the model again');
      }
      console.log(role, models.has(role) ? 'resume' : 'install', Date.now()-start, 'ms');
      models.set(role, id);
    }
    assert.deepEqual(errors, []);
    console.log('PASS mobile cache reload and character switches');
  } finally {
    await browser.close();
  }
})().catch(error => { console.error(error); process.exitCode = 1; });
