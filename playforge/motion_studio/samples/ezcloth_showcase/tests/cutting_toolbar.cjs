const {chromium}=require('playwright-core');
const assert=require('node:assert/strict');
(async()=>{
  const browser=await chromium.launch({channel:'chrome',headless:true,args:['--use-angle=swiftshader','--enable-unsafe-swiftshader']});
  try {
    const page=await browser.newPage({viewport:{width:390,height:680},deviceScaleFactor:0.6});
    const errors=[];
    page.on('pageerror',e=>errors.push(e.message));
    page.on('console',m=>{if(/SCRIPT ERROR|ERROR:|cut-error/.test(m.text()))errors.push(m.text())});
    await page.addInitScript(()=>addEventListener('message',e=>{if(e.data?.type==='cut-state')window.lab=e.data}));
    await page.goto(process.argv[2]||'http://127.0.0.1:8936/?role=tachy',{waitUntil:'domcontentloaded'});
    let toolbar;
    for(const role of ['tachy','shogun','eve']){
      if(toolbar){
        await page.locator('#actor-btn').click();
        await page.locator('[data-cmd="'+role+'"]').click();
      }
      await page.waitForFunction(r=>window.lab?.role===r&&!lab.busy&&document.querySelector('#startup').hidden,role,{timeout:120000});
      const ids=await page.locator('#vp-top-gizmos > :visible').evaluateAll(a=>a.map(e=>e.id));
      toolbar??=ids;
      assert.deepEqual(ids,toolbar);
      assert.equal(await page.locator('#gizmo-lod').isDisabled(),role==='shogun');
      const box=await page.locator('#engine').boundingBox();
      const [turn,yaw]=await page.evaluate(()=>[lab.turn,lab.yaw]);
      await page.mouse.move(box.x+100,box.y+200);
      await page.mouse.down({button:'right'});
      await page.mouse.move(box.x+150,box.y+200,{steps:4});
      await page.mouse.up({button:'right'});
      await page.waitForFunction(t=>Math.abs(lab.turn-t)>10,turn,{timeout:6000});
      assert.equal(await page.evaluate(()=>lab.yaw),yaw);
      if(role==='shogun'){
        for(const mode of [1,3,2,0]){
          await page.locator('#gizmo-view-mode').click();
          await page.waitForFunction(m=>lab.view_mode===m&&lab.collider===(m===3),mode,{timeout:8000});
        }
      }
      console.log('PASS toolbar and right drag',role,ids.length);
    }
    assert.deepEqual(errors,[]);
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
