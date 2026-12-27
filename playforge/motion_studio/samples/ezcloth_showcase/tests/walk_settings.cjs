const {chromium} = require("playwright-core");
const assert = require("node:assert/strict");

const defaults = [0.55, 1, 1, 0.45, 1, 1, 1, 1, 1];
const values = [0.8, 1.25, 1.5, 0.7, 0.75, 1.25, 1.4, 1.5, 0.8];
const closeArray = (actual, expected, message) => {
  assert.equal(actual.length, expected.length, message);
  actual.forEach((value, index) => assert(Math.abs(value - expected[index]) < 0.0001, `${message}: [${index}] ${value} != ${expected[index]}`));
};

(async () => {
  const browser = await chromium.launch({channel:"chrome", headless:true,
    args:["--enable-unsafe-swiftshader", "--use-angle=swiftshader"]});
  try {
    const page = await browser.newPage({viewport:{width:390,height:844},hasTouch:true,isMobile:true});
    const errors = [];
    page.on("pageerror", e => errors.push(e.message));
    page.on("console", m => { if (/SCRIPT ERROR|ERROR:|cut-error/.test(m.text())) errors.push(m.text().slice(0,200)); });
    await page.addInitScript(() => window.addEventListener("message", e => {
      if (e.data?.type === "cut-state") window.lab = e.data;
      if (e.data?.type === "cut-error") console.error("cut-error", e.data.message);
    }));
    const base = process.argv[2];
    assert(base, "usage: node tests/walk_settings.cjs <showcase-url>");
    const wait = (fn, arg) => page.waitForFunction(fn, arg, {timeout:120000});
    assert(new URL(base).hostname === '127.0.0.1', "use a disposable loopback server");
    const pack = await page.request.get(new URL('/engine/index.pck',base).href);
    assert(pack.ok(), "missing web export");
    const bytes = await pack.body();
    const fs = require('node:fs'), path = require('node:path');
    const shaders = path.join(__dirname,'../../../../rendering/addons/playforge_material_deform/shaders');
    const runtime = path.join(shaders, '../runtime');
    for (const file of ['suit_tear','shogun_tear'].map(name=>path.join(__dirname,'../scripts/'+name+'.gdshader'))
      .concat(fs.readdirSync(runtime).filter(name=>name.endsWith('.gd')).map(name=>path.join(runtime,name)))
      .concat(fs.readdirSync(shaders).filter(name=>name.endsWith('.gdshaderinc')).map(name=>path.join(shaders,name)))) {
      assert(bytes.includes(fs.readFileSync(file)), 'stale or missing shader in web export: '+path.basename(file));
    }
    const initial = await (await page.request.get(new URL('/api/cutting-profile',base).href)).json();
    assert.deepEqual(initial, {}, "test requires an empty temporary profile");
    await page.goto(base + "?role=eve", {waitUntil:"domcontentloaded"});
    await wait(() => window.lab?.role === "eve" && lab.contact_mode === "edge" && !lab.busy);

    const toggle = page.locator("#walk-secondary-toggle");
    const panel = page.locator("#walk-params-panel");
    const hip = page.locator("#walk-hip");
    const thigh = page.locator("#walk-thigh");
    await wait(() => Array.isArray(lab.walk_params) && lab.walk_params.length === 9);
    closeArray(await page.evaluate(() => lab.walk_params), defaults, "walk defaults");
    assert.equal(await toggle.count(),0);
    assert.equal(await hip.getAttribute("aria-pressed"), "false");
    assert.equal(await thigh.getAttribute("aria-pressed"), "false");
    await hip.tap();
    await wait(() => lab.walk_secondary_enabled && lab.clip === 3 && lab.walk_parts === 1);
    await panel.waitFor({state:"visible"});
    await thigh.tap();
    await wait(() => lab.walk_parts === 3);
    await hip.tap();
    await wait(() => lab.walk_parts === 2);
    await thigh.tap();
    await wait(() => lab.walk_parts === 0 && !lab.walk_secondary_enabled);
    await hip.tap();
    await wait(() => lab.walk_parts === 1);
    console.log("PASS independent toggles including both off");
    await page.setViewportSize({width:320,height:640});
    const actionRow = page.locator("#walk-params-actions");
    const actionRowBox = await actionRow.boundingBox();
    assert(actionRowBox && actionRowBox.x >= -1 && actionRowBox.x + actionRowBox.width <= 321,
      `single action row fits 320px: ${JSON.stringify(actionRowBox)}`);
    const actionBoxes = await actionRow.locator("button").evaluateAll(items => items.map(el => {
      const r = el.getBoundingClientRect(); return {x:r.x,right:r.right,y:r.y,bottom:r.bottom,width:r.width,height:r.height};
    }));
    assert.equal(actionBoxes.length, 5, "part toggles, save, reset, and fold controls are present");
    assert(actionBoxes.every(b => b.width > 0 && b.height > 0 && b.x >= actionRowBox.x - 1 && b.right <= actionRowBox.x + actionRowBox.width + 1 && Math.abs((b.y+b.height/2) - (actionBoxes[0].y+actionBoxes[0].height/2)) < 1),
      `all action controls fit one row at 320px: ${JSON.stringify(actionBoxes)}`);
    await page.setViewportSize({width:390,height:844});

    const inputs = page.locator("#walk-grid input[type=range]");
    assert.equal(await inputs.count(), 9, "three parameter groups with three ranges each");
    assert.deepEqual(await inputs.evaluateAll(items => items.map(el => Number(el.dataset.walkParam))), [0,1,2,3,4,5,6,7,8]);
    for (const [width, height] of [[320,640],[390,844],[844,390]]) {
      await page.setViewportSize({width,height});
      const box = await panel.boundingBox();
      assert(box && box.x >= -1 && box.y >= -1 && box.x + box.width <= width + 1 && box.y + box.height <= height + 1,
        `settings panel fits ${width}x${height}: ${JSON.stringify(box)}`);
      const regionBoxes = await page.locator('#walk-region input').evaluateAll(items=>items.map(el=>el.getBoundingClientRect().toJSON()));
      assert(regionBoxes.length === 3 && regionBoxes.every(b=>b.width>0 && b.x>=0 && b.right<=width+1 && b.y===regionBoxes[0].y));
      const boxes = await inputs.evaluateAll(items => items.map(el => {
        const r = el.getBoundingClientRect(); return {x:r.x,y:r.y,right:r.right,bottom:r.bottom,visible:r.width>0&&r.height>0};
      }));
      assert.equal(boxes.length, 9);
      assert(boxes.every(b => b.visible && b.x >= box.x - 1 && b.right <= box.x + box.width + 1 && b.y >= box.y - 1 && b.bottom <= box.y + box.height + 1),
        `all 3x3 controls fit ${width}x${height}`);
    }

    await page.setViewportSize({width:390,height:844});
    if (process.env.WALK_CAPTURE) await page.screenshot({path:process.env.WALK_CAPTURE});
    for (let i = 0; i < values.length; i++) {
      await inputs.nth(i).evaluate((el, value) => {
        el.value = String(value);
        el.dispatchEvent(new Event("input", {bubbles:true}));
        el.dispatchEvent(new Event("change", {bubbles:true}));
      }, values[i]);
      await wait(expected => Array.isArray(lab.walk_params) && Math.abs(lab.walk_params[expected.index] - expected.value) < 0.0001,
        {index:i,value:values[i]});
    }
    closeArray(await page.evaluate(() => lab.walk_params), values, "all nine values roundtrip");

    assert.equal(await page.locator("#walk-params-button").count(),0);
    const readSaved = () => page.evaluate(async () => (await (await fetch('./api/cutting-profile')).json()).walk);
    assert(!await readSaved(), "unsaved tuning leaked into deployment profile");
    const region = page.locator('#walk-region input[type=range]');
    assert.equal(await region.count(),3);
    await wait(()=>lab.walk_region_view===1);
    const edit = async (i,value) => {
      await region.nth(i).fill(String(value));

    };
    await edit(1,2); await edit(0,-3); await edit(2,18);
    await thigh.tap();
    await wait(() => lab.walk_parts === 3);
    assert.equal(await region.nth(2).inputValue(),'20');
    await inputs.first().fill('1.25');
    await edit(0,5); await edit(2,15);
    await wait(() => lab.walk_thigh_params[0] === 1.25);
    await page.locator('[data-walk-edit=hip]').tap();
    assert.equal(await region.nth(2).inputValue(),'18');
    assert.equal(await inputs.first().inputValue(),'0.8');
    await thigh.tap();
    await wait(() => lab.walk_parts === 1);
    await page.locator('#walk-save').tap();
    await wait(() => document.querySelector('#walk-save').textContent === '저장됨');
    const savedWalk = await readSaved();
    assert.deepEqual(savedWalk.hip,{values,offset:[2,-3,0],range:1.2});
    assert.deepEqual(savedWalk.thigh,{values:[1.25,...defaults.slice(1)],offset:[0,5,0],range:0.75});
    assert.equal(savedWalk.parts,1);
    console.log('PASS per-part save');
    await page.reload({waitUntil:"domcontentloaded"});
    await wait(v => window.lab?.role === "eve" && lab.walk_secondary_enabled && lab.walk_parts === 1 && lab.clip === 0 && lab.walk_params.every((n,i) => Math.abs(n-v[i]) < 0.0001), values);
    assert.equal(await hip.getAttribute("aria-pressed"), "true");
    assert.equal(await thigh.getAttribute("aria-pressed"), "false");
    await page.locator('#walk-params-close').tap();
    assert.equal(await region.nth(2).inputValue(),'18');
    await page.locator('[data-walk-edit=thigh]').tap();
    assert.equal(await region.nth(2).inputValue(),'15');
    assert.equal(await inputs.first().inputValue(),'1.25');
    await page.locator('#walk-params-reset').tap();
    await wait(() => lab.walk_thigh_params[0] === 0.55);
    closeArray(await page.evaluate(() => lab.walk_params),values,'reset affected other part');
    await page.locator('#walk-params-close').tap();
    for (let clip = 1; clip <= 3; clip++) {
      await page.locator('[data-cmd="motion"]').tap();
      await wait(n => lab.clip === n, clip);
    }
    assert.equal(await page.evaluate(() => lab.motion), "걷기", "motion cycle reaches the walk clip");

    await hip.tap();
    await wait(() => lab.walk_parts === 0 && !lab.walk_secondary_enabled);
    await page.locator('#walk-save').tap();
    await wait(() => document.querySelector('#walk-save').textContent === '저장됨');
    assert.equal((await readSaved()).parts,0);
    assert.deepEqual(errors, [], "no page or bridge errors");
    console.log("PASS walk settings: responsive 3x3 controls, persistence, walk clip, reset and toggle");
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
