const { chromium }=require('playwright');
const assert=require('node:assert/strict');
const path=require('node:path');
const out=path.resolve(__dirname,'../../../test-results/tearing/mobile');
const url=process.argv[2]||'http://127.0.0.1:8794/';
(async()=>{
  const browser=await chromium.launch({channel:'chrome',headless:true,args:['--enable-gpu','--use-angle=d3d11']});
  try{
    const page=await browser.newPage({viewport:{width:390,height:844},deviceScaleFactor:1,hasTouch:true,isMobile:true});
    let errors=0;
    page.on('pageerror',e=>{console.error(e.message);errors++});
    const time=Date.now();
    page.on('console',m=>{console.log(((Date.now()-time)/1000).toFixed(2),m.type(),m.text().slice(0,320));if(m.type()==='error')errors++});
    page.on('response',r=>{if(!r.ok())console.log('HTTP',r.status(),r.url())});
    await page.addInitScript(()=>{
      window._sawSwitching=false;
      window._sawSwitchText='';
      window.addEventListener('message',e=>{
        if(e.data?.type==='cut-error')console.error('GODOT',e.data.message);
        if(e.data?.type==='cut-state'){window.lastState=e.data;console.log('STATE',JSON.stringify(e.data));}
      });
      document.addEventListener('DOMContentLoaded',()=>{
        const st=document.getElementById('startup');
        if(st){
          new MutationObserver(()=>{
            if(!st.hidden && st.classList.contains('switching')){
              window._sawSwitching=true;
              window._sawSwitchText=document.getElementById('status')?.textContent||'';
            }
          }).observe(st,{attributes:true,attributeFilter:['hidden','class']});
        }
      });
    });
    await page.goto(url,{waitUntil:'domcontentloaded',timeout:60000});
    async function shot(name){await page.waitForTimeout(380);await page.screenshot({path:path.join(out,name+'.png')})}
    try{await page.waitForFunction(()=>window.lastState && !window.lastState.busy || !document.querySelector('#retry')?.hidden,null,{timeout:120000});assert(await page.evaluate(()=>!!window.lastState))}
    catch(e){console.log(await page.locator('body').innerText());await shot('error');throw e}
    assert.equal(await page.evaluate(()=>window.lastState.role),'tachy');
    await shot('tachy');
    const cdp=await page.context().newCDPSession(page);
    const tap=async cmd=>page.locator('[data-cmd="'+cmd+'"]').first().tap();
    async function waitState(key,val){
      try{await page.waitForFunction(([key,val])=>!window.lastState.busy&&window.lastState[key]===val,[key,val],{timeout:150000})}
      catch(e){await shot('failed-'+key);throw e}
    }
    if (process.argv.includes('--hair-physics')) {
      const hair=page.locator('#hair-physics'), tie=page.locator('#tie-physics');
      for (const role of ['tachy','eve']) {
        if(role==='eve'){await tap(role);await waitState('role',role)}
        const before=await camSnap();
        assert(await hair.isVisible());
        assert.equal(await tie.isVisible(),role==='eve');
        assert.equal(await page.evaluate(()=>window.lastState.hairEz),true);
        assert((await hair.innerText()).includes('EzCloth 60Hz'));
        assert.equal(await hair.evaluate(el=>el.tagName),'SPAN');
        assert.equal(await page.evaluate(()=>window.lastState.hairEz),true);
        assert.equal(await page.evaluate(()=>window.lastState.tieEz),role==='eve');
        if(role==='eve'){
          assert((await tie.innerText()).includes('EzCloth 60Hz'));
          assert.equal(await tie.evaluate(el=>el.tagName),'SPAN');
          assert.equal(await page.evaluate(()=>window.lastState.hairEz),true);
        }
        assertCamSame(before,await camSnap(),'hair selection moved camera');
        await shot(role+'-hair60');
      }
      await tap('tachy');await waitState('role','tachy');
      assert.equal(await page.evaluate(()=>window.lastState.hairEz),true);
      assert.equal(errors,0);
      console.log('HAIR SWITCH OK');
      return;
    }
    if (process.argv.includes('--tie-physics')) {
      const control=page.locator('#tie-physics');
      assert(await control.isHidden());
      await tap('eve'); await waitState('role','eve');
      const before=await camSnap();
      assert.equal(await page.evaluate(()=>window.lastState.tieEz),true);
      assert((await control.innerText()).includes('EzCloth 60Hz'));
      assert.equal(await control.evaluate(el=>el.tagName),'SPAN');
      assertCamSame(before,await camSnap(),'tie status moved camera');
      await shot('tie-ez60');
      await tap('tachy'); await waitState('role','tachy');
      assert(await control.isHidden());
      assert.equal(errors,0);
      console.log('TIE SWITCH OK');
      return;
    }
    async function sendCmd(cmd,value){
      await page.evaluate(([cmd,value])=>{
        const f=document.getElementById('engine');
        f.contentWindow.postMessage(value===undefined?{type:'cut-command',cmd}:{type:'cut-command',cmd,value},location.origin);
      },[cmd,value]);
    }
    async function camSnap(){
      return page.evaluate(()=>{
        const s=window.lastState;
        return {yaw:Number(s.yaw.toFixed(2)),pitch:Number((s.pitch||0).toFixed(2)),height:Number((s.height||0).toFixed(3)),span:Number((s.span||0).toFixed(3)),fly:Boolean(s.fly)};
      });
    }
    function assertCamSame(a,b,msg){
      assert.deepEqual(b,a,msg+' before='+JSON.stringify(a)+' after='+JSON.stringify(b));
    }
    async function drag(ax,ay,bx,by,held) {
      const box=await page.locator('#engine').boundingBox();
      for(let i=0;i<=9;i++) {
        const x=box.x+box.width*(ax+(bx-ax)*i/9),y=box.y+box.height*(ay+(by-ay)*i/9);
        await cdp.send('Input.dispatchTouchEvent',{type:i===0?'touchStart':'touchMove',touchPoints:[{id:1,x,y}]});
        await page.waitForTimeout(45);
      }
      if(held)await held();
      await cdp.send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});
    }
    if(process.env.SHOGUN_TEAR_ONLY){
      await tap('shogun');await waitState('role','shogun');
      await page.locator('#gizmo-reset-btn').tap();
      await page.waitForFunction(()=>window.lastState.span>1.3);
      await tap('suit');await waitState('tool','suit');
      await drag(.238,.465,.465,.477);
      await waitState('cuts',1);
      assert.equal(await page.evaluate(()=>window.lastState.armor_hit),false);
      await shot('shogun-navel-live');
      await page.locator('#gizmo-reset-btn').tap();await waitState('cuts',0);
      assert.equal(errors,0);
      console.log('PASS SHOGUN TEAR',url);
      return;
    }
    if(process.env.WET_HAIR_ONLY){
      for(const [role,x,y] of [['tachy',.35,.35],['eve',.76,.32],['shogun',.66,.25]]){
        if(role!=='tachy'){await tap(role);await waitState('role',role)}
        await page.locator('#gizmo-reset-btn').tap();await waitState('tool','suit');
        await sendCmd('yaw',155);await page.waitForFunction(()=>window.lastState.yaw>145);
        await tap('water');await waitState('tool','water');
        await shot(role+'-hair-dry');
        // 바람에 움직이는 가닥을 따라 인접 지점을 다시 조준한다.
        let soaked=false;
        for(const dx of [0,-.065,.065,-.13,.13]){
          await drag(x+dx,y,x+dx,y,async()=>{
            await page.waitForTimeout(800);
            soaked=await page.evaluate(()=>window.lastState.hair_wet>=.85);
            if(soaked)await shot(role+'-hair-wet');
          });
          if(soaked)break;
        }
        assert(soaked,role+' hair did not saturate');
        await page.locator('#gizmo-reset-btn').tap();await waitState('hair_wet',0);
      }
      assert.equal(errors,0);
      console.log('PASS WET HAIR',url);
      return;
    }
    assert.equal(await page.evaluate(()=>window.lastState.idle),'tachy/P_Eve_Tachy_Idle');
    // 넥타이/앞머리 버튼 제거 및 통합 '커팅' 버튼 라벨 검증
    for(const selector of ['.guide','.viewpoint','[data-cmd=waist]','.stats','.actions','[data-cmd=pause]','[data-cmd=reset]','[data-cmd=camera]','[data-cmd=tie]','[data-cmd=fringe]'])
      assert.equal(await page.locator(selector).count(),0,selector+' should be absent');
    assert.equal((await page.locator('[data-cmd=hair]').innerText()).trim(),'커팅','hair button should be renamed to 커팅');
    const bar=page.locator('#vp-top-gizmos');
    assert(await bar.evaluate(el=>el.scrollWidth<=el.clientWidth+1),'toolbar overflow');
    assert(await page.locator('.tools').evaluate(el=>el.scrollWidth<=el.clientWidth+1),'tool row overflow');
    assert(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth+1),'mobile viewport horizontal overflow');
    assert.equal(await page.locator('#tech-docs-btn').isVisible(),true,'기술 설명 button should be visible');
    assert.equal(await page.locator('[data-cmd=motion]').isVisible(),true,'motion button should be visible for tachy');
    assert.equal(await page.locator('details.controls').count(),0);

    // 기술 설명 모달: 의상 찢기 · 재질 + 클로스 커팅 두 발표자료와 썸네일 로딩 검증
    await page.locator('#tech-docs-btn').tap();
    await page.waitForFunction(()=>!document.getElementById('tech-docs-modal').hidden);
    const docsFrame = page.frameLocator('#tech-docs-frame');
    await docsFrame.locator('.slide.active').waitFor({state:'visible',timeout:15000});
    await page.waitForTimeout(300);
    await shot('tech-docs-tearing');
    await docsFrame.locator('[data-slide="2"]').tap();
    await page.waitForFunction(()=>{
      const imgs=[...document.getElementById('tech-docs-frame').contentDocument.querySelectorAll('.slide.active img')];
      return imgs.length>=2 && imgs.every(im=>im.complete && im.naturalWidth>0);
    },null,{timeout:15000});
    await page.locator('[data-doc="cutting"]').tap();
    await page.waitForFunction(()=>document.getElementById('tech-docs-frame').getAttribute('src').includes('cutting.html'),null,{timeout:15000});
    await docsFrame.locator('.slide.active').waitFor({state:'visible',timeout:15000});
    await page.waitForTimeout(300);
    await shot('tech-docs-cutting');
    await docsFrame.locator('[data-slide="3"]').tap();
    await page.waitForFunction(()=>{
      const imgs=[...document.getElementById('tech-docs-frame').contentDocument.querySelectorAll('.slide.active img')];
      return imgs.length>=2 && imgs.every(im=>im.complete && im.naturalWidth>0);
    },null,{timeout:15000});
    await page.locator('#tech-docs-close').tap();
    await page.waitForFunction(()=>document.getElementById('tech-docs-modal').hidden);
    const water=page.getByRole('button',{name:'물 뿌리기'});
    assert(await water.isEnabled());

    // 메뉴 선택 시 카메라가 절대 바뀌지 않는지 검증
    const cInit=await camSnap();
    for(const tool of ['hair','pull','water','press','suit']){
      await tap(tool);await waitState('tool',tool);
      assertCamSame(cInit,await camSnap(),'camera moved on tool '+tool);
    }

    const dial=async (id,dx)=>{
      const box=await page.locator('#gizmo-'+id).boundingBox();
      const x=box.x+box.width/2, y=box.y+box.height/2;
      for(let i=0;i<=5;i++){
        await cdp.send('Input.dispatchTouchEvent',{type:i?'touchMove':'touchStart',touchPoints:[{id:1,x:x+dx*i/5,y}]});
        await page.waitForTimeout(55);
      }
      await cdp.send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});
    };
    await dial('char-yaw',70);await page.waitForFunction(()=>window.lastState.turn>25);
    await dial('light-yaw',45);await page.waitForFunction(()=>window.lastState.light>25);
    await dial('cam-yaw',40);await page.waitForFunction(()=>window.lastState.yaw>20);
    await dial('wind-yaw',-55);await page.waitForFunction(()=>window.lastState.wind[1]<-25);
    await dial('wind-strength',-35);await page.waitForFunction(()=>window.lastState.wind[0]<.8);
    await page.locator('#gizmo-backlight-icon').tap();await waitState('backlight',0);
    await shot('dials');
    await page.locator('#gizmo-reset-btn').tap();await waitState('backlight',1);
    await page.locator('#camera-mode-toggle span:last-child').tap(); await waitState('fly',true);
    await drag(.5,.5,.56,.51);await shot('fly');
    await page.locator('#camera-mode-toggle span:first-child').tap(); await waitState('fly',false);
    await page.locator('#gizmo-cam-yaw').tap();await page.waitForTimeout(450);
    await page.locator('#gizmo-char-yaw').tap();await waitState('spin',30);
    await page.waitForFunction(()=>window.lastState.turn>10);
    await shot('turntable');
    await page.locator('#gizmo-reset-btn').tap(); await waitState('spin',0);

    // 타키 & 이브 기본 도구(당기기/누르기/물 뿌리기/의상 찢기/통합 커팅) 검증
    for(const role of ['tachy','eve']){
      if(role==='eve'){
        const camBeforeSwitch=await camSnap();
        await page.evaluate(()=>{window._sawSwitching=false;window._sawSwitchText='';});
        await tap(role);
        await waitState('role',role);
        assert.equal(await page.evaluate(()=>window._sawSwitching),true,'eve switching loading overlay did not appear');
        assert.equal(await page.evaluate(()=>document.getElementById('startup').hidden),true,'loading overlay stayed visible after eve load');
        assertCamSame(camBeforeSwitch,await camSnap(),'camera moved on switching to eve');
      }
      await tap('suit');await waitState('tool','suit');
      await tap('pull');await waitState('tool','pull');
      const px=role==='eve'?.48:.58;
      await drag(px,.72,px+.08,.704,async()=>{await waitState('pulling',true);await shot(role+'-pull')});
      await waitState('pulling',false);
      assert.equal(await page.evaluate(()=>window.lastState.cuts),0);
      await tap('press');await waitState('tool','press');
      await drag(.58,.72,.45,.67,async()=>{
        await page.waitForFunction(()=>window.lastState.pressing && window.lastState.depth>.025);
        await shot(role+'-press');
      });
      await waitState('pressing',false);await waitState('depth',0);
      await tap('water');await waitState('tool','water');
      await drag(.51,.699,.84,.52,async()=>{await waitState('wet',1);await shot(role+'-spray')});
      await page.locator('#gizmo-reset-btn').tap();await waitState('wet',0);await waitState('tool','suit');
      await drag(.34,.67,.66,.764);
      await waitState('cuts',1);await shot(role+'-suit');
      await page.locator('#gizmo-reset-btn').tap();await waitState('cuts',0);

      // 통합 '커팅' 도구 검증: 메뉴 선택 후에도 카메라가 불변인지 확인
      const cBeforeCut=await camSnap();
      await tap('hair');await waitState('tool','hair');
      assertCamSame(cBeforeCut,await camSnap(),role+' camera moved on cut tool');

      if(role==='eve'){
        // 이브 넥타이 부분 절단(매달림) -> 완전 절단(넥타이 버튼 없이 통합 커팅 사용)
        await drag(.34,.53,.50,.53);
        await waitState('cuts',1);
        await page.waitForFunction(()=>window.lastState.hanging>=1,null,{timeout:15000});
        await shot('eve-tie-partial');
        await drag(.22,.53,.78,.53);
        await waitState('cuts',2);
        await shot('cut-tie');
        await page.locator('#gizmo-reset-btn').tap();await waitState('cuts',0);
        // 이브 헤어 커팅(명시적 카메라 회전 후 후면 커팅)
        await sendCmd('yaw',145);await page.waitForFunction(()=>window.lastState.yaw>135);
        await tap('hair');await waitState('tool','hair');await page.waitForTimeout(350);
        await drag(.12,.43,.91,.41);
        await page.waitForFunction(()=>window.lastState.links<window.lastState.total);
        await page.waitForTimeout(550);await shot('eve-cut');
        await page.locator('#gizmo-reset-btn').tap();await waitState('tool','suit');
      } else {
        // 타키 헤어 커팅(기본 정면 시점 y≈0.34~0.42)
        await page.waitForTimeout(500);
        await drag(.12,.38,.91,.36);
        await page.waitForFunction(()=>window.lastState.links<window.lastState.total);
        await page.waitForTimeout(550);await shot('tachy-cut');
        await page.locator('#gizmo-reset-btn').tap();await waitState('tool','suit');
      }
      // 이브·타키 모션과 표시 이름을 함께 확인한다.
      assert.equal(await page.locator('[data-cmd=motion]').isVisible(),true,role+' motion button should be visible');
      await tap('motion');await waitState('clip',1);
      await waitState('motion','팔 모으기');
      await page.waitForTimeout(2300);await shot(role+'-fold');
      await tap('motion');await waitState('clip',2);
      await waitState('motion','팔짱');
      await tap('motion');await waitState('clip',3);
      await waitState('motion','걷기');
      await page.waitForTimeout(350);await shot(role+'-walk');
      await tap('motion');await waitState('clip',4);
      await waitState('motion','공격');
      await page.waitForTimeout(350);await shot(role+'-attack');
      await tap('motion');await waitState('clip',0);
    }

    // 쇼군 전환: 로딩창 표시, 카메라 불변(단, 전신 확인 후 명시적 리셋/회전),
    // 갑옷 전용 흠집/찌그러짐, 당기기 차단, 허리천 부분 절단(매달림)+완전 절단, 헤어 커팅, 모션/충돌체 뷰
    await page.evaluate(()=>{window._sawSwitching=false;window._sawSwitchText='';});
    const shCamBefore=await camSnap();
    await tap('shogun');
    await waitState('role','shogun');
    assert.equal(await page.evaluate(()=>window._sawSwitching),true,'shogun switching loading overlay did not appear');
    assert.equal(await page.evaluate(()=>document.getElementById('startup').hidden),true,'loading overlay stayed visible after shogun load');
    assertCamSame(shCamBefore,await camSnap(),'camera moved on switching to shogun');
    assert.equal(await page.evaluate(()=>window.lastState.idle),'Idle_Relaxed');
    assert.equal(await page.evaluate(()=>window.lastState.layered_inv),0);
    assert(await page.locator('.actors').evaluate(el=>el.scrollWidth<=el.clientWidth+1),'shogun actors overflow');
    assert(await page.locator('.tools').evaluate(el=>{
      const buttons=[...el.querySelectorAll('button')].filter(b=>!b.hidden&&getComputedStyle(b).display!=='none');
      return buttons.length>0&&buttons.every(b=>Math.abs(b.getBoundingClientRect().top-buttons[0].getBoundingClientRect().top)<1);
    }),'shogun tools are not on one row');
    assert(await page.locator('.dock').evaluate(el=>el.getBoundingClientRect().height<=75),'shogun dock exceeds 75px');

    // 쇼군 기본 프레이밍 적용(리셋 버튼은 명시적으로 카메라를 홈으로 초기화)
    await page.locator('#gizmo-reset-btn').tap();
    await page.waitForFunction(()=>window.lastState.span>1.3);
    await tap('suit');await waitState('tool','suit');
    await shot('shogun-idle');

    // 쇼군 흉갑 갑옷 부위 흠집·찌그러짐 검증 + 당기기 차단
    await drag(.34,.39,.60,.40);
    await waitState('cuts',1);
    assert.equal(await page.evaluate(()=>window.lastState.armor_hit),true,'shogun chest armor hit not detected');
    await shot('shogun-armor');
    await tap('pull');await waitState('tool','pull');
    await drag(.46,.39,.46,.28);
    assert.equal(await page.evaluate(()=>window.lastState.grab),'','shogun armor should block pull');
    await page.locator('#gizmo-reset-btn').tap();await waitState('cuts',0);

    // 쇼군 복부 천 찢기
    await tap('suit');await waitState('tool','suit');
    await drag(.34,.45,.58,.47);
    await waitState('cuts',1);
    assert.equal(await page.evaluate(()=>window.lastState.armor_hit),false,'shogun midriff should tear as fabric');
    await shot('shogun-suit');
    await page.locator('#gizmo-reset-btn').tap();await waitState('cuts',0);

    // 쇼군 하반신 타이즈 찢기 -> 속살 피부 노출(armor_hit=false) 검증
    await drag(.44,.68,.55,.74);
    await waitState('cuts',1);
    assert.equal(await page.evaluate(()=>window.lastState.armor_hit),false,'shogun thigh tights should tear as fabric/skin');
    await shot('shogun-tights-tear');
    await page.locator('#gizmo-reset-btn').tap();await waitState('cuts',0);

    // 쇼군 하반신 가운데 갑옷 파트(loincloth_fr) 하단 -> 상단까지 반복 절단 검증
    await tap('hair');await waitState('tool','hair');await page.waitForTimeout(250);
    await drag(.22,.63,.54,.63);
    await page.waitForFunction(()=>window.lastState.links<window.lastState.total,null,{timeout:15000});
    const lcLinks1=await page.evaluate(()=>window.lastState.links);
    await page.waitForTimeout(350);await shot('shogun-loincloth-lower');
    await drag(.22,.545,.52,.545);
    await page.waitForFunction((prev)=>window.lastState.links<prev,lcLinks1,{timeout:15000});
    await page.waitForTimeout(450);await shot('shogun-loincloth-upper');
    // 가운데 갑옷 절단 직후 드러난 안쪽 골반/허벅지 타이즈 찢기 -> 속살 피부 노출(armor_hit=false) 검증
    await page.waitForTimeout(450);
    await tap('suit');await waitState('tool','suit');
    await drag(.40,.57,.56,.63);
    await waitState('cuts',1);
    assert.equal(await page.evaluate(()=>window.lastState.armor_hit),false,'shogun inner pelvic tights after armor cut should tear as skin');
    await shot('shogun-inner-tights-tear');
    await page.locator('#gizmo-reset-btn').tap();await waitState('cuts',0);
    await page.waitForFunction(()=>window.lastState.links===window.lastState.total,null,{timeout:15000});

    // 쇼군 모션 전환(대기->질주->공격->대기) 및 솔리드 충돌체 뷰
    await tap('motion');await waitState('clip',1);
    await page.waitForTimeout(400);await shot('shogun-sprint');
    await page.locator('#gizmo-collider-btn').tap();await waitState('collider',true);
    await page.waitForTimeout(350);await shot('shogun-collider');
    const colStats=await page.evaluate(()=>window.lastState.col_stats);
    console.log('SHOGUN_MOBILE_COL_STATS',JSON.stringify(colStats));
    assert(colStats && colStats.disabled>0 && colStats.active>0,'shogun collider stats missing');
    await page.locator('#gizmo-collider-btn').tap();await waitState('collider',false);
    await tap('motion');await waitState('clip',2);
    await tap('motion');await waitState('clip',0);

    // 쇼군 허리천 부분 절단(매달림) -> 2차 절단(완전 낙하) (명시적 측면 카메라 회전)
    await sendCmd('yaw',55);await page.waitForFunction(()=>window.lastState.yaw>48);
    await tap('hair');await waitState('tool','hair');await page.waitForTimeout(300);
    await drag(.34,.66,.51,.66);
    await page.waitForFunction(()=>window.lastState.links<window.lastState.total,null,{timeout:15000});
    await page.waitForTimeout(450);await shot('shogun-waist-partial');

    // 쇼군 후방 헤어 커팅(명시적 후면 카메라 회전)
    await page.locator('#gizmo-reset-btn').tap();await waitState('cuts',0);
    await sendCmd('yaw',155);await page.waitForFunction(()=>window.lastState.yaw>145);
    await tap('hair');await waitState('tool','hair');await page.waitForTimeout(350);
    await drag(.18,.26,.82,.25);
    await page.waitForFunction(()=>window.lastState.links<window.lastState.total,null,{timeout:15000});
    await page.waitForTimeout(550);await shot('shogun-hair');
    await page.locator('#gizmo-reset-btn').tap();await waitState('tool','suit');
    assert.equal(await page.evaluate(()=>window.lastState.links===window.lastState.total),true,'shogun reset failed');

    // 320px / 가로 844px 레이아웃 오버플로우 점검
    await page.setViewportSize({width:320,height:640});await page.waitForTimeout(200);
    assert(await page.locator('.actors').evaluate(el=>el.scrollWidth<=el.clientWidth+1),'320px actors overflow');
    assert(await page.locator('.tools').evaluate(el=>el.scrollWidth<=el.clientWidth+1),'320px tools overflow');
    await page.setViewportSize({width:844,height:390});await shot('landscape');
    console.log('PASS MOBILE',url);
    assert.equal(errors,0);
  }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
