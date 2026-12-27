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
    assert.equal(await page.locator('#reference-mode-row,#reference-mode').count(),0);
    assert.equal(await page.locator('#ref-toggle').textContent(),'Dist');
    assert.equal(await page.locator('#ref-toggle').getAttribute('title'),'DistanceSpring');
    const rest=page.locator('[data-graph=base] #rest-pos-toggle');
    assert(await rest.isVisible());
    assert.equal(await rest.getAttribute('aria-pressed'),'false');
    await rest.tap();await wait(()=>lab.ez_graphs.chest.use_rest_pos===true && lab.ez_graphs.chest.ref_enabled);
    await checkMode(0,0);
    assert.equal(await rest.getAttribute('aria-pressed'),'true');
    await rest.tap();await wait(()=>lab.ez_graphs.chest.use_rest_pos===false);
    await tapId('ref-toggle');await wait(()=>lab.ez_graphs.chest.ref_enabled===false);
    await tapId('sim-graph-view');await wait(()=>lab.part_view===1);
    await tapId('ref-toggle');await wait(()=>lab.ez_graphs.chest.ref_enabled!==false);
    await tapId('sim-graph-view');await wait(()=>lab.part_view===3);
    await tapId('sim-graph-view');await wait(()=>lab.part_view===2);
    await tapId('sim-graph-view');await wait(()=>lab.part_view===0);
    assert.equal(await page.locator('#graph-bone-toggle,.bone-switch').count(),0);
    await page.locator('#tab-cloth[aria-selected="true"]').waitFor();
    await tapId('tab-bone');
    assert(await page.locator('#cloth-settings').isHidden());
    assert.equal(await page.locator('#bone-fields input:visible').count(),6);
    const before=await page.evaluate(()=>lab.bone_options.stiffness);
    const val=before===0.32?0.25:0.32;
    await page.locator('#bone-stiffness').fill(String(val));
    await wait(v=>Math.abs(lab.bone_options.stiffness-v)<0.0001,val);
    await checkMode(0,0);
    const clothBefore=await page.evaluate(()=>lab.ez_graphs.chest);
    for (const enabled of [false,true]) {
      await tapId('bone-simulation');
      await wait(on=>lab.bone_options.enabled===on,enabled);
      assert.equal(await page.locator('#bone-simulation').getAttribute('aria-pressed'),String(enabled));
      assert(await page.locator('#tab-bone[aria-selected=true]').isVisible());
      await tapId('tab-cloth');
      assert(await page.locator('#bone-simulation').isVisible());
      assert(await page.locator('#wind_scale-slider').isEnabled());
      await tapId('tab-bone');
      assert.equal(await page.locator('#bone-fields input:disabled').count(),enabled ? 0 : 6);
      assert(Math.abs(await page.evaluate(()=>lab.bone_options.stiffness)-val)<0.0001);
      assert.deepEqual(await page.evaluate(()=>lab.ez_graphs.chest),clothBefore);
      await checkMode(0,0);
    }
    await tapId('sim-graph-reset');
    await wait(v=>lab.bone_options.stiffness!==v,val);
    await tapId('tab-cloth');
    assert(await page.locator('#wind_scale-slider').isVisible());
    const w=page.locator('#wind_scale-value');
    await w.fill('0.65');await w.press('Enter');await wait(()=>lab.ez_graphs.chest.wind_scale===0.65);
    await checkMode(0,0);
    await tapId('sim-graph-view');await wait(()=>lab.part_view===1);
    await tapId('sim-graph-view');await wait(()=>lab.part_view===3);
    await page.selectOption('.sim-graph-parts','fringe');await wait(()=>lab.graph_part==='fringe');
    assert(await page.locator('#tab-bone').isHidden());
    assert(await page.locator('#bone-simulation').isHidden());
    await checkMode(1,3);
    await tapId('tab-cloth');await checkMode(1,3);
    await page.locator('[data-graph=bend]').first().focus();await page.keyboard.press('Enter');await wait(()=>lab.active_graph==='bend');
    await checkMode(1,3);
    await tapId('sim-graph-close');await wait(()=>!lab.graph_editing && lab.view_mode===0);
    for(const v of [1,3,2]){
      await tapId('gizmo-view-mode');await wait(v=>lab.view_mode===v,v);
      assert(await page.locator('#bone-panel').isHidden());
      await tapId('ezcloth-btn');await wait(()=>lab.graph_editing);
      await checkMode(v,0);
      await tapId('sim-graph-close');await wait(()=>!lab.graph_editing);
      assert.equal(await page.evaluate(()=>lab.view_mode),v);
    }
    console.log('PASS editor keeps normal, mesh, collider, bones and particle selection');
    assert.equal(errors.length,0);
    console.log('PASS dev Eve',await page.evaluate(()=>[lab.role,lab.view_mode,lab.chest_mode,lab.busy,document.documentElement.hasAttribute('data-fixed')]));
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
