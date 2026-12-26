const {chromium} = require("playwright-core");
const assert = require("node:assert/strict");

(async () => {
  const browser = await chromium.launch({channel:"chrome", headless:true,
    args:["--enable-gpu", "--use-angle=d3d11"]});
  try {
    const page = await browser.newPage({viewport:{width:390,height:844},hasTouch:true,isMobile:true});
    const errors = [];
    page.on("pageerror", e => errors.push(e.message));
    page.on("console", m => { if (/SCRIPT ERROR|ERROR:|cut-error/.test(m.text())) {
      errors.push(m.text().slice(0,200)); console.log(errors.at(-1));
    }});
    await page.addInitScript(() => window.addEventListener("message", e => {
      if (e.data?.type === "cut-state") window.lab = e.data;
      if (e.data?.type === "cut-error") console.error("cut-error", e.data.message);
    }));
    // Run with the Cutting Lab URL and ?role=eve.
    await page.goto(process.argv[2], {waitUntil:"domcontentloaded"});
    const wait = (fn,arg) => page.waitForFunction(fn,arg,{timeout:150000});

    await wait(() => window.lab?.role === "eve" && lab.soft_mask === 7 && lab.speed === 1 && lab.cloth_slomo === 0.75 && lab.gravity_dir === 0 && lab.gravity_scale === 1);
    assert.equal(await page.locator('#camera-mode-toggle').count(),0);
    const cdp=await page.context().newCDPSession(page);
    const touch=(type,x,y,d=65)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:type==='touchEnd'?[]:[{x:x-d,y,id:1},{x:x+d,y,id:2}]});
    const state=()=>page.evaluate(()=>[lab.turn,lab.yaw,lab.height,lab.span,lab.pitch]);
    const before=await state();console.log('before',before);
    await touch('touchStart',180,385);
    for(let i=1;i<=5;i++) await touch('touchMove',180+i*8,385);
    await page.waitForTimeout(800);
    const x=await state();console.log('x',x);
    for(let i=1;i<=5;i++) await touch('touchMove',220,385+8*i);
    await page.waitForTimeout(800);
    const y=await state();console.log('y',y);
    for(let i=1;i<=5;i++) await touch('touchMove',220,425,65+5*i);
    await touch('touchEnd');await page.waitForTimeout(900);
    const z=await state();console.log('pinch',z);
    await page.locator('#gizmo-view-mode').tap();
    await page.locator('#sim-graph-panel').waitFor({state:'visible',timeout:12000});
    assert.equal(await page.locator('#graph-tab, #standard-tab').count(),0);
    const standardSlider=page.locator('#standard-slider'), stretchSlider=page.locator('#stretch-slider');
    const standardValue=page.locator('#standard-value'), stretchValue=page.locator('#stretch-value');
    assert.equal(await standardSlider.getAttribute('type'),'range');
    assert.equal(await stretchSlider.getAttribute('type'),'range');
    const standardBox=await standardValue.boundingBox(), standardRangeBox=await standardSlider.boundingBox();
    const stretchBox=await stretchValue.boundingBox(), stretchRangeBox=await stretchSlider.boundingBox();
    const graphBox=await page.locator('[data-graph=base]').boundingBox();
    assert(Math.abs(standardRangeBox.y-stretchRangeBox.y)<1 && Math.abs(standardBox.y-stretchBox.y)<1);
    assert(standardBox.x+standardBox.width<=stretchRangeBox.x);
    for (const box of [standardBox,standardRangeBox,stretchBox,stretchRangeBox]) assert(box.y+box.height<=graphBox.y);
    await page.locator('[data-graph-part=tie]').tap();
    await wait(()=>lab.graph_part==='tie');
    const original=await page.evaluate(()=>lab.ez_graphs);
    assert(await page.evaluate(()=>lab.range_count>0 && lab.graph_overlay==='base'));
    const b=await page.locator('[data-graph-canvas=base]').boundingBox();
    await page.mouse.move(b.x+b.width*141.5/240,b.y+b.height*10/128);
    await page.mouse.down();await page.mouse.move(b.x+b.width*0.55,b.y+b.height*0.63,{steps:6});await page.mouse.up();
    await page.waitForTimeout(1000);
    console.log('curve',await page.evaluate(()=>lab.ez_graphs.tie.base));
    assert(await page.evaluate(()=>lab.ez_graphs.tie.base.points[1].y<0.6 && lab.ez_graphs.hair.base.points[1].y===0.999));
    await page.locator('[data-graph-pts="4"]').tap();
    await wait(()=>lab.ez_graphs.tie.base.points.length===4);
    await page.locator('#sim-graph-reset').tap();
    await wait(()=>!lab.graph_dirty);
    assert.deepEqual(await page.evaluate(()=>lab.ez_graphs),original);
    const value = page.locator('#standard-value');
    await value.fill('0.37');
    await value.press('Enter');
    await wait(()=>lab.graph_dirty && lab.ez_graphs.tie.standard===0.37);
    assert.deepEqual(await page.evaluate(()=>lab.ez_graphs.tie.base),original.tie.base);
    await stretchValue.fill('0.63');
    await stretchValue.press('Enter');
    await wait(()=>lab.graph_dirty && lab.ez_graphs.tie.stretch===0.63);
    assert.equal(await page.evaluate(()=>lab.ez_graphs.tie.standard),0.37);
    assert.deepEqual(await page.evaluate(()=>lab.ez_graphs.tie.base),original.tie.base);
    const ref=await page.locator('[data-graph-canvas=reference_pose]').boundingBox();
    assert.equal(await page.locator('[data-graph-range=reference_pose]').textContent(),'0cm–100cm');
    const middle = original.tie.reference_pose.points[1].y;
    await page.mouse.move(ref.x+ref.width*141.5/240,ref.y+ref.height*(10+104*middle)/128);
    await page.mouse.down();await page.mouse.move(ref.x+ref.width*141.5/240,ref.y+ref.height*36/128,{steps:4});await page.mouse.up();
    await wait(()=>lab.graph_dirty && lab.graph_overlay==='reference_pose');
    assert(await page.evaluate(()=>Math.abs(lab.ez_graphs.tie.reference_pose.points[1].y-0.25)<0.03));
    await page.locator('[data-graph=base] .sim-graph-title').tap();
    await wait(()=>lab.graph_overlay==='base' && lab.range_count>0);
    assert.equal(await page.evaluate(()=>lab.ez_graphs.tie.standard),0.37);
    await page.locator('#sim-graph-save').tap();
    await wait(()=>!lab.graph_dirty);
    assert(await page.evaluate(()=>JSON.parse(localStorage.getItem('cutting.graphs.v2.eve')).tie.reference_pose.points.length===3));
    assert(await page.evaluate(()=>JSON.parse(localStorage.getItem('cutting.graphs.v2.eve')).tie.standard===0.37));
    assert(await page.evaluate(()=>JSON.parse(localStorage.getItem('cutting.graphs.v2.eve')).tie.stretch===0.63));
    await page.locator('#sim-graph-close').tap();await page.locator('#sim-graph-reopen').tap();
    assert(Math.abs(x[0]-before[0])>20 && Math.abs(x[2]-before[2])<0.001);
    assert(Math.abs(y[0]-x[0])<0.01 && Math.abs(y[2]-x[2])>0.01);
    assert(z[3]<before[3] && z[1]===before[1] && z[4]===before[4]);
    console.log('PASS touch / graph');
    assert.equal(errors.length,0);
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
