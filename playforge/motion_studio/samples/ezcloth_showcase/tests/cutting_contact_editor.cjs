const {chromium} = require("playwright-core");
const assert = require("node:assert/strict");

(async () => {
  const browser = await chromium.launch({channel:"chrome", headless:true,
    args:["--use-angle=swiftshader","--enable-unsafe-swiftshader"]});
  try {
    const page = await browser.newPage({viewport:{width:390,height:844},hasTouch:true,isMobile:true});
    const errors = [];
    page.on("pageerror", e => (console.log(e.message),errors.push(e.message)));
    page.on("console", m => { if (/SCRIPT ERROR|ERROR:|cut-error/.test(m.text())) {
      errors.push(m.text().slice(0,200)); console.log(errors.at(-1));
    }});
    await page.addInitScript(() => window.addEventListener("message", e => {
      if (e.data?.type === "cut-state") window.lab = e.data;
      if (e.data?.type === "cut-error") console.error("cut-error", e.data.message);
    }));
    await page.goto(process.argv[2], {waitUntil:"domcontentloaded"});
    const wait = (fn,arg) => page.waitForFunction(fn,arg,{timeout:75000});


    await wait(()=>window.lab?.role==='eve' && !lab.busy);

    const tapId=id=>page.locator('#'+id).tap({timeout:10000});
    const checkMode=async (v,p)=>assert.deepEqual(await page.evaluate(()=>[lab.view_mode,lab.part_view,lab.graph_editing]),[v,p,true]);
    await tapId('ezcloth-btn');await wait(()=>lab.graph_editing && lab.ez_graphs?.chest);
    await checkMode(0,0);
    await page.selectOption('.sim-graph-parts','chest');await wait(()=>lab.graph_part==='chest');
    const current=()=>page.locator('#contact-graph-canvas');
    assert.deepEqual(await page.locator('#chest-tabs button:visible').allTextContents(),['Cloth 솔버','Cloth 충돌','Bone']);
    const passes=page.locator('[data-passes=standard]');
    await passes.selectOption('3');
    await wait(()=>lab.ez_graphs.chest.standard_iterations===3);
    await checkMode(0,0);
    await tapId('tab-contact');await wait(()=>lab.contact_graph.depth.length>4);
    await checkMode(0,0);
    await current().waitFor();
    assert(await page.locator('#standard-slider').isHidden());
    const box=await current().boundingBox();
    await page.touchscreen.tap(box.x+box.width*.88,box.y+box.height*.35);
    await wait(()=>lab.contact_graph.radius.at(-1)>2);
    await page.locator('[data-contact-kind=use]').tap();
    await page.touchscreen.tap(box.x+box.width*.88,box.y+box.height*.13);
    await wait(()=>lab.contact_graph.use.at(-1)===0);
    assert.equal(await page.evaluate(()=>lab.contact_graph.use.length),4);
    await page.mouse.move(box.x+box.width*142/360,box.y+box.height*.13);
    await page.mouse.down();
    await page.mouse.move(box.x+box.width*116/360,box.y+box.height*.13,{steps:4});
    await page.mouse.up();
    await wait(()=>lab.contact_graph.useDepth[1]<.27 && lab.contact_graph.use[1]===1);
    console.log('Curve',await page.evaluate(()=>[lab.contact_graph,lab.range_count]));
    await checkMode(0,0);
    await tapId('sim-graph-view');await wait(()=>lab.part_view===1);
    assert(await current().isVisible());
    await tapId('sim-graph-view');await wait(()=>lab.part_view===3);
    await tapId('tab-bone');await wait(()=>lab.contact_bone);
    await page.mouse.dblclick(300,425);
    await wait(()=>lab.contact_ids.length!==6);
    console.log('Bone double tap',await page.evaluate(()=>lab.contact_ids));
    await tapId('tab-contact');await wait(()=>!lab.contact_bone);assert.equal(await page.evaluate(()=>lab.contact_ids.length),6);
    await tapId('tab-cloth');await checkMode(1,3);
    assert(await page.locator('#standard-slider').isVisible());
    await page.selectOption('.sim-graph-parts','tie');await wait(()=>lab.graph_part==='tie' && lab.contact_graph.depth.length===13);
    await page.selectOption('.sim-graph-parts','fringe');await wait(()=>lab.graph_part==='fringe');
    assert(await page.locator('#tab-bone').isHidden());
    assert.equal(errors.length,0);
    console.log('PASS tabs, binary mask, radius, double tap, separate Bone and Cloth, restore');
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
