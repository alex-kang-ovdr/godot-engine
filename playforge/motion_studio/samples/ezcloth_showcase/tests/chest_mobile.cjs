const {chromium} = require("playwright-core");
const assert = require("node:assert/strict");

(async () => {
  const browser = await chromium.launch({channel:"chrome", headless:true,
    args:["--enable-unsafe-swiftshader", "--use-angle=swiftshader"]});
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
    await page.goto(process.argv[2], {waitUntil:"domcontentloaded"});
    const wait = (fn,arg) => page.waitForFunction(fn,arg,{timeout:120000});
    const tap = name => page.locator('[data-cmd="' + name + '"]').first().tap();
    await wait(() => window.lab?.role === "tachy" && lab.soft_mask === 7 && lab.speed === 1 && lab.cloth_slomo === 0.75 && lab.gravity_dir === 0 && lab.gravity_scale === 1);
    async function checkPanel(id) {
      const toolbar = await page.locator("#vp-top-gizmos").boundingBox();
      const panel = page.locator(id);
      const box = await panel.boundingBox();
      assert(Math.abs(box.y - toolbar.y - toolbar.height - 3) <= 1, id);
      assert(await panel.locator("button").evaluateAll(items => items.every(b => b.offsetHeight === 32)), id);
    }
    const gravity = page.locator("#gizmo-gravity");
    assert.equal(await gravity.innerText(), "G");
    assert.equal(await gravity.evaluate(e => e.nextElementSibling.id), "gizmo-view-mode");
    await gravity.tap();
    await checkPanel("#gravity-panel");
    await page.locator('[data-gravity-dir="1"]').tap();
    await wait(() => lab.gravity_dir === 1);
    for (const [dir, label] of [[4, "앞 (+Z)"], [5, "뒤 (−Z)"]]) {
      const button = page.locator('[data-gravity-dir="' + dir + '"]');
      assert.equal(await button.innerText(), label);
      await button.tap();
      await wait(d => lab.gravity_dir === d, dir);
    }
    const scale = page.locator("#gravity-scale");
    await scale.press("End");
    await wait(() => lab.gravity_scale === 2);
    await scale.press("Home");
    await wait(() => lab.gravity_scale === 0);
    assert.equal(await page.locator("#gravity-reset").count(), 0);
    await page.locator('[data-gravity-dir="0"]').tap();
    await scale.fill("1");
    await wait(() => lab.gravity_dir === 0 && lab.gravity_scale === 1);
    await gravity.tap();
    console.log("PASS gravity");
    const view = page.locator("#gizmo-view-mode");
    assert.equal(await view.evaluate(e => e.nextElementSibling.id), "gizmo-constraint-mode");
    for (const [mode,label] of [[1,"심메시"],[2,"본"],[3,"충돌체"],[4,"전체"],[0,"기본"]]) {
      await view.tap();
      await wait(m => lab.view_mode === m, mode);
      assert.equal(await view.getAttribute("title"), "보기 모드: " + label);
    }
    console.log("PASS view cycle");
    const constraint = page.locator("#gizmo-constraint-mode");
    assert.equal(await constraint.evaluate(e => e.nextElementSibling.id), "gizmo-lod");
    for (const [mode, label] of [[1,"디스턴스"],[2,"미니멈 노멀"],[3,"스트레치 스프링"],[4,"밴드 스프링"],[0,"끔"]]) {
      await constraint.tap();
      await wait(m => lab.constraint_mode === m, mode);
      assert.equal(await constraint.getAttribute("title"), "제약 시각화: " + label);
      assert.equal(await constraint.getAttribute("aria-label"), "제약 시각화: " + label + " · 탭하여 전환");
      assert.equal(await constraint.getAttribute("aria-pressed"), String(mode !== 0));
    }
    console.log("PASS constraint visualization cycle");
    const wind = page.locator('button[aria-controls="wind-panel"]');
    assert.equal(await wind.count(), 1);
    await wind.tap();
    assert.equal(await wind.getAttribute("aria-expanded"), "true");
    await checkPanel("#wind-panel");
    await page.locator('[data-az="-90"]').tap();
    await wait(() => lab.wind[1] === -90);
    await page.locator('[data-breeze="3"]').tap();
    await wait(() => lab.wind[0] === 2.5 && lab.wind[1] === -90 && lab.wind[4] === 6);
    await page.locator("#wind-power").press("End");
    await wait(() => lab.wind[0] === 3);
    await page.locator("#wind-gust").press("End");
    await wait(() => lab.wind[3] === 1.5);
    await page.locator("#wind-period").press("End");
    await wait(() => Math.abs(2 * Math.PI / lab.wind[4] - 12.5) < 0.001);
    await page.keyboard.press("Escape");
    assert.equal(await wind.getAttribute("aria-expanded"), "false");
    await wind.tap();
    await page.locator('[data-breeze="0"]').tap();
    await wait(() => lab.wind[0] === 0);
    await wind.tap();
    assert(await page.locator("#wind-panel").isHidden());
    console.log("PASS single wind button, presets, power, gust and period");
    await page.locator("#gizmo-speed").tap();
    await checkPanel("#speed-panel");
    await wait(() => lab.speed === 1 && lab.cloth_slomo === 0.75);
    await page.locator('[data-speed="0.75"]').tap();
    await wait(() => lab.speed === 0.75);
    await page.locator('[data-cloth-slomo="0.5"]').tap();
    await wait(() => lab.cloth_slomo === 0.5);
    await page.locator('[data-speed="1"]').tap();
    await wait(() => lab.speed === 1 && lab.cloth_slomo === 0.5);
    await page.locator('[data-cloth-slomo="1"]').tap();
    await wait(() => lab.cloth_slomo === 1);
    await page.locator("#gizmo-reset-btn").tap();
    await wait(() => lab.speed === 1 && lab.gravity_dir === 0 && lab.gravity_scale === 1);
    await wait(() => lab.wind[0] === 1 && lab.wind[1] === 0 && lab.wind[4] === 4.2);
    console.log("PASS independent global and cloth slomo presets and reset");
    for (const role of ["tachy", "eve"]) {
      if (role === "eve") await tap("eve");
      await wait(r => lab.role === r && !lab.busy && lab.soft_mask === 7, role);
      const lod = page.locator("#gizmo-lod");
      const full = await page.evaluate(() => lab.model_triangles);
      let previous = full;
      for (const level of [1,2,0]) {
        await lod.tap();
        await wait(i => lab.lod === i && lab.chest_particles === [112,60,24][i],level);
        const count = await page.evaluate(() => lab.model_triangles);
        assert(level ? count < previous : count === full);
        assert.equal(await lod.innerText(),String(level));
        console.log("PASS LOD",role,level,count);
        previous = count;
      }
      await tap("motion");
      await wait(() => lab.clip === 1);
      await tap("motion");
      await wait(() => lab.clip === 2);
      for (const mask of [0, 7]) {
        await page.locator('[data-soft="0"]').tap();
        await wait(m => lab.soft_mask === m && lab.chest_frame?.n > 0, mask);
        assert.equal(await page.evaluate(() => lab.soft_stats.regions), mask ? 2 : 0);
      }
      console.log("PASS",role,"folded arms and soft body");
    }
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1));
    assert.equal(errors.length,0,errors.join("\n"));
    console.log("PASS CHEST_WEB");
  } finally { await browser.close(); }
})().catch(err=>{console.error(err);process.exitCode=1});
