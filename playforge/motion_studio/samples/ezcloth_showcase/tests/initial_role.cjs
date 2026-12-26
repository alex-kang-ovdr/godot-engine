const {chromium} = require("playwright-core");
const assert = require("node:assert/strict");

(async () => {
  const browser = await chromium.launch({channel:"chrome", headless:true, args:["--enable-gpu"]});
  try {
    await Promise.all([["?role=eve","eve"], ["","tachy"]].map(async ([query,role]) => {
      const page = await browser.newPage({viewport:{width:390,height:844},hasTouch:true,isMobile:true});
      const assets = [];
      page.on("request", req => {
        const path = new URL(req.url()).pathname;
        if (/\/assets\/.*\.(glb|pck)$/.test(path)) assets.push(path.split("/").pop());
      });
      page.on("pageerror", e => console.error(e.message));
      await page.addInitScript(() => addEventListener("message", e => {
        if (e.data?.type === "cut-state" && !e.data.busy) window.firstRole ??= e.data.role;
      }));
      await page.goto(new URL(query,process.argv[2]).href,{waitUntil:"domcontentloaded"});
      assert.equal(await page.locator("#startup").getAttribute("data-role"),role);
      await page.waitForFunction(() => window.firstRole, null, {timeout:180000});
      assert.equal(await page.evaluate(() => window.firstRole),role);
      assert.deepEqual(assets,[role+".glb"]);
      assert.equal(await page.locator('[data-cmd="'+role+'"]').first().getAttribute("aria-pressed"),"true");
      assert(await page.locator("#startup").isHidden());
      console.log("PASS",role,assets);
      await page.close();
    }));
  } finally { await browser.close(); }
})().catch(err=>{console.error(err);process.exitCode=1});
