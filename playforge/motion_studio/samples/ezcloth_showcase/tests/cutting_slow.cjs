// Same 1.8 s stroke before and after progressive cutting. The baseline keeps
// its canvas static while dragging. Measure browser and submission gaps apart.
const {chromium}=require('playwright-core');
const assert=require('node:assert/strict');
(async()=>{
  const baseline=process.argv.includes('--baseline');
  const b=await chromium.launch({channel:'chrome',headless:true,args:['--enable-gpu','--use-angle=d3d11','--force_high_performance_gpu','--ignore-gpu-blocklist']});
  try {
    const page=await b.newPage({viewport:{width:390,height:680},deviceScaleFactor:2.5,hasTouch:true,isMobile:true});
    const errors=[];
    page.on('pageerror',e=>errors.push(e.message));
    page.on('console',m=>{if(/SCRIPT ERROR|ERROR:|cut-error/.test(m.text())){errors.push(m.text().slice(0,200));if(errors.length<=3)console.error(errors.at(-1));}});
    await page.addInitScript(()=>{if(window===top)addEventListener('message',e=>{
      if(e.origin!==location.origin||e.data?.type!=='cut-state')return;
      window.lab=e.data;
      if(window.recording && lab.links<lab.total && !window.firstHit)window.firstHit=Date.now();
    });});
    const url=new URL(process.argv[2]);url.searchParams.set('role','tachy');
    await page.goto(url.href,{waitUntil:'domcontentloaded'});
    await page.waitForFunction(()=>window.lab?.role==='tachy'&&!lab.busy,null,{timeout:240000});
    await page.locator('[data-cmd="hair"]').first().tap();
    await page.waitForFunction(()=>lab.tool==='hair');
    const engine=page.locator('#engine'), frame=await(await engine.elementHandle()).contentFrame();
    const box=await engine.boundingBox(),cdp=await page.context().newCDPSession(page);
    await frame.evaluate(()=>{
      window.stats={raf:[],draw:[],segments:[],finish:[],fast:[]};
      const submit=CutBridge.cutSubmitted, blade=CutBridge.bladeRelease;
      CutBridge.cutSubmitted=function(){stats.draw.push(Date.now());return submit.call(this);};
      CutBridge.bladeRelease=function(...args){const t=blade.apply(this,args);stats.fast.push(t);return t;};
      if(CutBridge.slowSegment){
        const segment=CutBridge.slowSegment;
        CutBridge.slowSegment=function(...args){stats.segments.push([Date.now(),...args]);return segment.apply(this,args);};
      }
      const state=CutBridge.state;
      CutBridge.state=function(json){const s=JSON.parse(json);if(s.links<s.total)stats.finish.push([Date.now(),s.links]);return state.call(this,json);};
      requestAnimationFrame(function tick(){stats.raf.push(Date.now());requestAnimationFrame(tick);});
    });
    const touch=(type,t)=>cdp.send('Input.dispatchTouchEvent',{type,touchPoints:t==null?[]:[{id:1,x:box.x+box.width*(.12+.79*t),y:box.y+box.height*(.38-.02*t)}]});
    for(let trial=0;trial<3;trial++){
      await page.waitForTimeout(1800);
      await page.evaluate(()=>{window.recording=true;window.firstHit=0;});
      await frame.evaluate(()=>Object.values(stats).forEach(a=>a.length=0));
      const down=Date.now();
      await touch('touchStart',0);
      for(let i=1;i<=36;i++){
        await page.waitForTimeout(Math.max(0,down+50*i-Date.now()));
        await touch('touchMove',i/36);
      }
      const up=Date.now();
      await touch('touchEnd');
      await page.waitForFunction(()=>window.firstHit>0,null,{timeout:20000});
      const first=await page.evaluate(()=>firstHit);
      await page.waitForTimeout(1600);
      const s=await frame.evaluate(()=>stats);
      function gaps(times){
        const a=times.slice(1).map((v,i)=>v-times[i]).sort((x,y)=>x-y);
        return [a.length,a[Math.floor(a.length*.95)],a.at(-1),a.filter(x=>x>50).length];
      }
      const changes=s.finish.filter((x,i)=>!i||x[1]!==s.finish[i-1][1]);
      console.log(JSON.stringify({trial,gesture:up-down,first:first-down,tail:Math.max(0,changes.at(-1)[0]-up),links:changes.map(([t,n])=>[t-down,n]),segments:s.segments.map(([t,...a])=>[t-down,...a]),fast:s.fast,drag:gaps(s.raf.filter(t=>t<up)),release:gaps(s.raf.filter(t=>t>=up)),draw:gaps(s.draw.filter(t=>t<up)),errors}));
      assert.deepEqual(errors,[]);
      if(!baseline) {
        assert(s.segments.length>=3 && !s.fast.some(Boolean));
        assert(s.draw.filter(t=>t<up).length>=3);
        for(let i=1;i<s.segments.length;i++)assert.deepEqual(s.segments[i].slice(1,3),s.segments[i-1].slice(3,5));
      }
      await page.evaluate(()=>window.recording=false);
      await page.waitForFunction(()=>lab.links===lab.total,null,{timeout:30000});
      await page.waitForTimeout(5000);
    }
  }finally{await b.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
