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
    await wait(() => window.lab?.role === "tachy" && lab.soft_mask === 7 && lab.speed === 1 && lab.roll === 0);
    const roll = page.locator("#gizmo-char-roll");
    assert.equal(await roll.evaluate(e => e.nextElementSibling.id), "gizmo-char-yaw");
    await roll.tap();
    await wait(() => lab.roll_spin === 45 && Math.abs(lab.roll) > 0);
    await roll.tap();
    await wait(() => lab.roll_spin === 0);
    await roll.press("Home");
    await wait(() => lab.roll === 0);
    await roll.press("ArrowRight");
    await wait(() => lab.roll === 15);
    console.log("PASS roll");
    await page.locator("#gizmo-speed").tap();
    await page.locator('[data-speed="0.5"]').tap();
    await wait(() => lab.speed === 0.5);
    await page.locator("#gizmo-reset-btn").tap();
    await wait(() => lab.speed === 1 && lab.roll === 0);
    console.log("PASS speed and reset");
    for (const role of ["tachy", "eve"]) {
      if (role === "eve") await tap("eve");
      await wait(r => lab.role === r && !lab.busy && lab.soft_mask === 7, role);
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