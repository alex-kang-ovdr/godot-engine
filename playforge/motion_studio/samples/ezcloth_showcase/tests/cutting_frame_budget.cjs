// Measure browser responsiveness and Godot submissions separately. Run with
// node tests/cutting_frame_budget.cjs http://127.0.0.1:8936/ [--software] [--fast]
const {chromium} = require('playwright-core');
const assert = require('node:assert/strict');

(async () => {
  const fast = process.argv.includes('--fast');
  const soft = process.argv.includes('--software');
  const browser = await chromium.launch({channel:'chrome', headless:true, args:soft
    ? ['--use-angle=swiftshader','--enable-unsafe-swiftshader']
    : ['--enable-gpu','--use-angle=d3d11','--force_high_performance_gpu','--ignore-gpu-blocklist']});
  try {
    const page = await browser.newPage({viewport:{width:390,height:680}, deviceScaleFactor:soft?0.6:2.5,
      hasTouch:true,isMobile:true});
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    page.on('console', m => { if (/SCRIPT ERROR|ERROR:|cut-error/.test(m.text())) errors.push(m.text()); });
    await page.addInitScript(() => {
      if (window === top) addEventListener('message', e => {
        if (e.origin === location.origin && e.data?.type === 'cut-state') window.lab = e.data;
      });
    });
    const url = new URL(process.argv[2] || 'http://127.0.0.1:8936/');
    url.searchParams.set('role','tachy');
    await page.goto(url.href,{waitUntil:'domcontentloaded'});
    await page.waitForFunction(()=>window.lab?.role==='tachy' && !lab.busy,null,{timeout:180000});
    await page.locator('[data-cmd="hair"]').first().tap();
    await page.waitForFunction(()=>lab.tool==='hair');
    const engine = page.locator('#engine');
    const frame = await (await engine.elementHandle()).contentFrame();
    const box = await engine.boundingBox();
    const cdp = await page.context().newCDPSession(page);
    console.log(await frame.evaluate(() => {
      const gl = document.querySelector('canvas').getContext('webgl2');
      const ext = gl.getExtension('WEBGL_debug_renderer_info');
      const samples = window.samples = {browser:[],draw:[]};
      let phase = 'idle', last = performance.now(), draw = last;
      const blade = CutBridge.bladeRelease;
      if (blade) CutBridge.bladeRelease = function(...args) {
        const ms = blade.apply(this,args);
        window.bladeTiming = {gesture:args[4],effect:ms};
        return ms;
      };
      const submit = CutBridge.cutSubmitted;
      CutBridge.cutSubmitted = function() {
        const now = performance.now();
        if (phase !== 'drag') samples.draw.push([phase,now-draw]);
        draw = now;
        return submit.call(this);
      };
      window.mark = name => {
        // The blade intentionally holds a static pose. Measure first draw
        // latency from touchEnd, including the delay before Godot resumes.
        if (name === 'release') draw = performance.now();
        phase = name;
      };
      requestAnimationFrame(function tick(){
        const now = performance.now();
        samples.browser.push([phase,now-last]);
        last = now;
        requestAnimationFrame(tick);
      });
      return [gl.drawingBufferWidth,gl.drawingBufferHeight,ext && gl.getParameter(ext.UNMASKED_RENDERER_WEBGL)];
    }));
    const mark = name => frame.evaluate(k=>mark(k),name);
    await page.waitForTimeout(3800);
    await mark('drag');
    const steps = fast ? 3 : 9;
    for(let i=0;i<=steps;i++){
      const x=box.x+box.width*(.12+.79*i/steps),y=box.y+box.height*(.38-.02*i/steps);
      await cdp.send('Input.dispatchTouchEvent',{type:i?'touchMove':'touchStart',touchPoints:[{id:1,x,y}]});
      await page.waitForTimeout(fast ? 12 : 45);
    }
    await mark('release');
    const released=Date.now();
    await cdp.send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});
    await page.waitForFunction(()=>lab.links<lab.total);
    const elapsed=Date.now()-released;
    const timing=await frame.evaluate(()=>window.bladeTiming);
    console.log('blade',timing,'observed cut after ms',elapsed);
    if(fast) assert(timing?.effect>0,'fast release missed its effect');
    console.log('cut',await page.evaluate(()=>[lab.links,lab.total]));
    await mark('waiting');
    await page.waitForFunction(()=>lab.links===lab.total);
    await mark('repair');
    await page.waitForTimeout(8000);
    assert(await page.evaluate(()=>lab.links===lab.total));
    const results = await frame.evaluate(()=>samples);
    console.log('release draw intervals',results.draw.filter(([k])=>k==='release').map(([,dt])=>Math.round(dt)));
    let peak = 0;
    for(const [metric,rows] of Object.entries(results)){
      for(const phase of ['idle','drag','release','waiting','repair']){
        if(metric==='draw' && phase==='drag') continue;
        const a=rows.filter(([key])=>key===phase).map(([,dt])=>dt).sort((a,b)=>a-b);
        assert(a.length,metric+' missing '+phase);
        console.log(metric,phase,'count',a.length,'p95',a[Math.floor(.95*a.length)].toFixed(1),
          'max',a.at(-1).toFixed(1),'over50',a.filter(dt=>dt>50).length);
        peak=Math.max(peak,a.at(-1));
      }
    }
    assert.deepEqual(errors,[]);
    assert(peak<=50,'50 ms frame budget exceeded');
  } finally { await browser.close(); }
})().catch(e=>{console.error(e);process.exitCode=1;});
