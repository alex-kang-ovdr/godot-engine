// Verify that input stays live while the mobile blade holds a static pose.
const {chromium} = require('playwright-core');
const assert = require('node:assert/strict');

(async () => {
  const browser = await chromium.launch({channel:'chrome', headless:true,
    args:['--use-angle=swiftshader', '--enable-unsafe-swiftshader']});
  try {
    const page = await browser.newPage({viewport:{width:390,height:680},
      deviceScaleFactor:0.6, hasTouch:true, isMobile:true});
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    page.on('console', m => { if (/SCRIPT ERROR|ERROR:|cut-error/.test(m.text())) errors.push(m.text()); });
    await page.addInitScript(() => {
      if (window === parent) {
        addEventListener('message', e => { if (e.data?.type === 'cut-state') window.lab = e.data; });
        return;
      }
      window.draws = 0;
      window.readbacks = 0;
      const gl2 = WebGL2RenderingContext.prototype, read = gl2.getBufferSubData;
      gl2.getBufferSubData = function(...args) { window.readbacks++; return read.apply(this,args); };
      for (const name of ['drawElements', 'drawElementsInstanced']) {
        const gl = WebGL2RenderingContext.prototype, draw = gl[name];
        gl[name] = function(...args) { window.draws++; return draw.apply(this,args); };
      }
    });
    await page.goto(process.argv[2] || 'http://127.0.0.1:8794/');
    await page.waitForFunction(() => window.lab?.role === 'tachy' && !lab.busy, null, {timeout:90000});
    await page.locator('[data-cmd="hair"]').first().tap();
    await page.waitForFunction(() => lab.tool === 'hair');
    const frame = await (await page.locator('#engine').elementHandle()).contentFrame();
    const box = await page.locator('#engine').boundingBox();
    const cdp = await page.context().newCDPSession(page);
    await frame.evaluate(() => {
      window.moves = 0;
      const drain = CutBridge.drain;
      CutBridge.drain = () => {
        const commands = drain();
        if (JSON.parse(commands).some(e => e[0] === 'move')) window.moves++;
        return commands;
      };
    });
    const dispatch = (type,x) => cdp.send('Input.dispatchTouchEvent', {type,
      touchPoints:x == null ? [] : [{id:1,x:box.x+box.width*x,y:box.y+box.height*0.38}]});
    for (const end of ['touchCancel','touchEnd']) {
      const before = await frame.evaluate(() => moves);
      await dispatch('touchStart',0.12);
      await dispatch('touchMove',0.32);
      await frame.waitForFunction(n => moves > n, before);
      const held = await frame.evaluate(() => draws);
      assert.ok(held > 0, 'Expected indexed WebGL draws before the drag');
      await dispatch('touchMove',0.91);
      await frame.waitForFunction(n => moves > n+1, before);
      await page.waitForTimeout(300);
      assert.equal(await frame.evaluate(() => draws), held, 'Static pose was redrawn during blade movement');
      const beforeRead = await frame.evaluate(() => readbacks);
      await dispatch(end);
      await frame.waitForFunction(n => draws > n, held);
      if (end === 'touchCancel') assert.ok(await page.evaluate(() => lab.links === lab.total));
      else await page.waitForFunction(() => lab.links < lab.total, null, {timeout:60000});
      assert.equal(await frame.evaluate(() => readbacks), beforeRead, 'WebGL buffer readback during cut');
    }
    assert.deepEqual(errors, []);
    console.log('PASS mobile blade draw, cancellation and release');
  } finally { await browser.close(); }
})().catch(e => { console.error(e); process.exitCode = 1; });
