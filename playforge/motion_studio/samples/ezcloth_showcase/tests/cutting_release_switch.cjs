// Run against a frozen local build. Verify a rendered switch AND a subsequent command.
const {chromium}=require('playwright-core');
const assert=require('node:assert/strict');
const base=process.argv[2]||'http://127.0.0.1:18946/';
const start=Date.now();
const log=(...args)=>console.log(((Date.now()-start)/1000).toFixed(1),...args);
(async()=>{
 const browser=await chromium.launch({channel:'chrome',headless:true,args:['--enable-gpu','--use-angle=d3d11']});
 try {
  const page=await browser.newPage({viewport:{width:390,height:844},hasTouch:true});
  const errors=[];
  page.on('pageerror',e=>{log('EXCEPTION',e.message);errors.push(e.message)});
  page.on('console',m=>{
   if(m.text().includes('18931/live'))return;
   if(m.type()==='error'||m.text().includes('SCRIPT ERROR'))errors.push(m.text());
   log(m.type(),m.text().slice(0,250));
  });
  const simulate=process.argv.includes('--stall');
  await page.addInitScript(stall=>{
   if(window!==top)return;
   window.addEventListener('message',e=>{
    if(e.origin!==location.origin)return;
    const d=e.data;
    if(d?.type==='cut-preparing')console.log('preparing',window.preparations=(window.preparations||0)+1);
    if(stall && window.preparations===1 && d?.type==='cut-state' && d.role==='shogun'){
      e.stopImmediatePropagation();
      return;
    }
    if(d?.type==='cut-error')console.error('cut-error',d.message);
    if(d?.type!=='cut-state')return;
    const key=[d.role,d.busy,d.tool,d.clip,d.links].join('/');
    if(key!==window.key)console.log('state',key);
    window.key=key;
    window.last=d;
   });
  },simulate);
  await page.goto(base,{waitUntil:'domcontentloaded'});
  assert.equal(await page.locator('#tech-docs-btn,#tech-docs-modal,#chest38-btn').count(),0);
  const ready=role=>page.waitForFunction(r=>window.last?.role===r&&!last.busy&&document.querySelector('#startup').hidden,role,{timeout:simulate?240000:150000});
  const click=cmd=>page.locator('[data-cmd="'+cmd+'"]').click({timeout:10000});
  const first=new URL(base).searchParams.get('role')||'tachy';
  await ready(first);
  for(const role of first==='shogun'?['eve','shogun']:['shogun',first,'shogun']){
   await page.locator('#actor-btn').click();
   await click(role);
   await ready(role);
   await click('hair');
   await page.waitForFunction(()=>last.tool==='hair',null,{timeout:18000});
   await click('suit');
   await page.waitForFunction(()=>last.tool==='suit',null,{timeout:18000});
   log('PASS',role,'tool roundtrip');
  }
  assert.equal(await page.evaluate(()=>window.preparations),simulate?2:1);
  assert.deepEqual(errors,[]);
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
