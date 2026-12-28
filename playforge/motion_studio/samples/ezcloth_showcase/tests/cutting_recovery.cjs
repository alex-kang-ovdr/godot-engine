// Simulate an unresponsive engine frame without waiting through real network timeouts.
const {chromium} = require('playwright-core');
const assert = require('node:assert/strict');
(async()=>{
  const browser = await chromium.launch({channel:'chrome',headless:true,
    args:['--use-angle=swiftshader','--enable-unsafe-swiftshader']});
  try {
    const page=await browser.newPage({viewport:{width:390,height:680},deviceScaleFactor:0.6,hasTouch:true,isMobile:true});
    const errors=[], frames=[];
    page.on('pageerror',e=>errors.push(e.message));
    await page.addInitScript(()=>{
      if(window!==parent)return;
      const later=window.setTimeout;
      window.setTimeout=(f,t,...args)=>later(f,t===45000 && !window.manual ? 3500 : t,...args);
      addEventListener('message',e=>{if(e.data?.type==='cut-state')window.lab=e.data;});
    });
    await page.route('**/engine/index.html?*',route=>{
      frames.push(new URL(route.request().url()));
      if(frames.length<=2)return route.fulfill({contentType:'text/html',body:'<html></html>'});
      return route.continue();
    });
    const url=new URL(process.argv[2]||'http://127.0.0.1:8936/');
    url.searchParams.set('role','eve');
    await page.goto(url.href,{waitUntil:'domcontentloaded'});
    await page.locator('#retry').waitFor({state:'visible',timeout:16000});
    assert.equal(frames.length,2);
    assert(frames[1].searchParams.has('retry'));
    assert.match(await page.locator('#status').textContent(),/응답이 없습니다/);
    await page.evaluate(()=>window.manual=true);
    await page.locator('#retry').tap();
    await page.waitForFunction(()=>window.lab?.role==='eve'&&!lab.busy,null,{timeout:90000});
    assert.equal(frames.length,3);
    assert(frames.every(f=>f.searchParams.get('role')==='eve'));
    assert.deepEqual(errors,[]);
    console.log('PASS single retry, bounded failure and manual Eve recovery');
  }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1});
