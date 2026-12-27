// node tools/test_chest38.cjs http://127.0.0.1:18938/
const {chromium}=require('playwright-core');
const assert=require('node:assert/strict');
(async()=>{
 const browser=await chromium.launch({channel:'chrome',headless:true,args:['--enable-unsafe-swiftshader','--use-angle=swiftshader']});
 try {
  const page=await browser.newPage({viewport:{width:390,height:844},isMobile:true,hasTouch:true});
  const errors=[];
  page.on('pageerror',e=>{errors.push(e.message);console.error(e.message)});
  page.on('console',m=>{if(/SHADER ERROR|SCRIPT ERROR|ERROR:|cut-error|Failed to load script/.test(m.text())){
    errors.push(m.text());console.error(m.text().slice(0,300));
  }});
  await page.addInitScript(()=>addEventListener('message',e=>{if(e.data?.type==='cut-state')window.lab=e.data}));
  await page.goto(process.argv[2]+'?role=eve',{waitUntil:'domcontentloaded'});
  await page.waitForFunction(()=>window.lab?.role==='eve'&&!lab.busy,null,{timeout:120000});
  console.log('eve ready');
  const ui=id=>page.locator('#chest38-'+id);
  const state=(key,value)=>page.waitForFunction(([k,v])=>window.lab?.chest38?.[k]===v,[key,value],{timeout:15000});
  await ui('btn').click();
  await state('active',true);
  await state('mode',4);
  assert.equal(await ui('mapping').inputValue(),'2');
  await state('mapping',2);
  await page.locator('#tech-docs-btn').click();
  const docs=page.frameLocator('#tech-docs-frame');
  await docs.locator('nav button').last().click();
  assert.match(await docs.locator('h2').innerText(),/렌더 정점/);
  await page.locator('#tech-docs-close').click();
  await ui('debug').selectOption('0');
  await state('debug',0);
  await ui('pulse').click();
  await page.waitForFunction(()=>window.lab.chest38.step_us>0);
  console.log(await page.evaluate(()=>lab.chest38));
  if(process.argv[3]) await page.screenshot({path:process.argv[3]});
  const stretch=ui('modes').getByText('Stretch',{exact:true});
  await stretch.click(); await state('mode',2);
  await stretch.click(); await state('mode',4);
  for(const [key,num] of [['stiffness',0.5],['slack',0.08]]){
   await ui(key).fill(String(num)); await ui(key).press('Enter'); await ui(key).blur();
   await state(key,num);
  }
  await ui('pause').click(); await state('paused',true);
  for(const id of [1,0]){await ui('mapping').selectOption(String(id)); await state('mapping',id)}
  await ui('btn').click(); await state('active',false);
  await ui('btn').click(); await state('active',true);
  await ui('btn').click(); await state('active',false);
  assert.deepEqual(errors,[]);
  console.log('PASS chest38 WebGL');
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
