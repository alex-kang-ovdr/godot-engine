const {chromium} = require("playwright-core");
const assert = require("node:assert/strict");

(async () => {
  const browser = await chromium.launch({channel:"chrome", headless:true,
    args:["--enable-gpu", "--use-angle=d3d11"]});
  try {
    const page = await browser.newPage({viewport:{width:390,height:844},hasTouch:true,isMobile:true,serviceWorkers:"block"});
    const errors = [];
    page.on("pageerror", e=>errors.push(e.message));
    page.on("console", m => { if (/SCRIPT ERROR|ERROR:|cut-error/.test(m.text())) {
      errors.push(m.text().slice(0,200)); console.log(errors.at(-1));
    }});
    await page.addInitScript(() => window.addEventListener("message", e => {
      if (e.data?.type === "cut-state") window.lab = e.data;
      if (e.data?.type === "cut-error") console.error("cut-error", e.data.message);
    }));
    // Use a development Cutting Lab URL with ?role=shogun.
    await page.goto(process.argv[2], {waitUntil:"domcontentloaded"});
    const wait = (fn,arg) => page.waitForFunction(fn,arg,{timeout:150000});

    await page.waitForFunction(()=>window.lab?.role==='shogun'&&!lab.busy,null,{timeout:160000});
    console.log('ready');
    await page.locator('#ezcloth-btn').click();
    const parts=page.locator('.sim-graph-parts');
    await parts.selectOption('chest');
    await page.waitForFunction(()=>lab.graph_part==='chest');
    const shot = name=>process.argv[3] && page.screenshot({path:require('node:path').join(process.argv[3],name+'.png')});
    page.setDefaultTimeout(30000);
    await page.locator('#tab-layer').click();
    await page.waitForFunction(()=>lab.layered?.counts.length===12);
    const slider=async (id,v)=>page.locator('#'+id).evaluate((el,v)=>{el.value=v;el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}))},v);
    const panel=page.locator('#layer-panel');
    await shot('layer-default');
    assert.equal(await panel.evaluate(e=>e.scrollWidth<=e.clientWidth+1),true);
    assert.equal(await page.locator('[data-layer-sleep="true"]').getAttribute('aria-pressed'),'true');
    await page.locator('[data-layer-sleep="false"]').click();
    await wait(()=>lab.layered.sleep===false && lab.graph_metrics.active_particles===60);
    assert.equal(await page.locator('[data-layer-sleep="false"]').getAttribute('aria-pressed'),'true');
    await page.locator('[data-layer-sleep="true"]').click();
    await wait(()=>lab.layered.sleep===true && lab.graph_metrics.active_particles===0);
    assert.equal(await page.locator('[data-layer-sleep="true"]').getAttribute('aria-pressed'),'true');
    console.log('PASS layered press modes',await page.evaluate(()=>({sleep:lab.layered.sleep,active:lab.graph_metrics.active_particles})));
    await page.locator('[data-plate="1"]').click();
    await wait(()=>lab.layered.preview===2 && lab.graph_metrics.active_particles===lab.layered.counts[1]);
    const rev=await page.evaluate(()=>lab.layered.revision);
    await slider('layer-distance',1);
    await page.locator('#layer-build').click();
    await wait(()=>lab.layered.error.length>0);
    assert.equal(await page.evaluate(()=>lab.layered.revision),rev);
    await slider('layer-distance',110);
    await page.locator('#layer-build').click();
    await wait(r=>lab.layered.revision>r && lab.layered.preview===2,rev);
    await slider('layer-gap',4);
    await wait(()=>lab.layered.gap===4);
    await slider('layer-strength',0.35);
    await wait(()=>lab.layered.strength===0.35 && lab.layered.gap===4);
    await shot('layer-active');
    console.log('PASS mask, rebuild, rollback, tune',await page.evaluate(()=>lab.layered));
    await page.locator('#sim-graph-reset').click();
    await wait(()=>lab.layered.distance===100 && lab.layered.gap===3 && lab.layered.strength===0.18);
    await page.locator('#layer-all').click();
    await wait(()=>!lab.layered.preview && !lab.graph_metrics.fitting);
    await page.locator('#layer-fit').click();
    await wait(()=>lab.graph_metrics.fitting);
    await wait(()=>!lab.graph_metrics.fitting);
    await page.locator('#layer-all').click();
    await wait(()=>lab.graph_metrics.active_particles===60);
    await page.locator('#tab-bone').click();
    await slider('bone-alpha',0.65);
    await wait(()=>lab.bone_options.alpha===0.65);
    await shot('layer-bone');
    await page.locator('#bone-simulation').click();
    await wait(()=>!lab.bone_options.enabled);
    await page.locator('#sim-graph-reset').click();
    await wait(()=>lab.bone_options.enabled && lab.bone_options.alpha===1);
    console.log('PASS bone',await page.evaluate(()=>lab.bone_options));
    await page.locator('#gizmo-speed').click();
    await page.locator('[data-speed="0"]').click();
    await wait(()=>lab.speed===0);
    if(await page.locator('#speed-panel').isVisible())await page.locator('#gizmo-speed').click();
    const orig=await page.evaluate(()=>[lab.turn,lab.yaw]);
    await page.mouse.move(115,332);await page.mouse.down({button:'right'});await page.mouse.move(169,332,{steps:7});await page.mouse.up({button:'right'});
    await page.waitForFunction(o=>Math.abs(lab.turn-o[0])>5 && lab.yaw===o[1],orig,{timeout:10000});
    console.log('PASS paused rotation',orig,await page.evaluate(()=>[lab.turn,lab.yaw,lab.graph_metrics]));
    await page.locator('#tab-layer').click();
    await page.locator('#layer-all').click();
    await wait(()=>lab.graph_metrics.fitting);
    await page.locator('#gizmo-speed').click();await page.locator('[data-speed="1"]').click();
    await wait(()=>lab.speed===1 && !lab.graph_metrics.fitting);
    console.log('PASS layer UI',errors.length);
    assert.deepEqual(errors,[]);
  } finally {await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
