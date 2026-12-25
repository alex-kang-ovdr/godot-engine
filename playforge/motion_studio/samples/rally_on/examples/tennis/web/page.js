'use strict';
const el = id => document.getElementById(id);
const controls = [...document.querySelectorAll('[data-cmd]')];
const tabs = [...document.querySelectorAll('[role=tab]')];
const canvas = el('game');
let command, messageTimer;
const phases = {READY:'서브 대기', TOSS:'서브', FLIGHT:'랠리', BREAK:'포인트 종료', MATCH:'경기 종료'};
function setIcon(id,icon,label){
  const b=document.querySelector('[data-cmd="'+id+'"]');
  b.querySelector('use').setAttribute('href','#'+icon);
  b.title=label;
  b.setAttribute('aria-label',label);
}
function notify(text){
  clearTimeout(messageTimer);
  el('notice').textContent=text;
  messageTimer=setTimeout(()=>el('notice').textContent='',3000);
}
function fail(text){
  el('loading').hidden=false;
  el('status').textContent=String(text);
  el('progress').hidden=true;
  el('retry').hidden=false;
  el('live').className='live wait';
  el('live').lastElementChild.textContent='실행 오류';
  controls.forEach(b=>b.disabled=true);
}
el('retry').onclick=()=>location.reload();
for(const tab of tabs){
  tab.onclick=e=>{
    for(const other of tabs){
      other.setAttribute('aria-selected',String(tab===other));
      el(other.getAttribute('aria-controls')).hidden=other!==tab;
    }
    if(command&&e.detail)canvas.focus({preventScroll:true});
  };
  tab.onkeydown=e=>{
    if(!['ArrowLeft','ArrowRight'].includes(e.key))return;
    e.preventDefault();
    const next=tabs[(tabs.indexOf(tab)+(e.key==='ArrowLeft'?tabs.length-1:1))%tabs.length];
    next.focus();next.click();
  };
}
const messages={point:'플레이어 득점',cpu:'CPU 득점',restart:'새 경기를 시작했습니다',step:'1틱 진행',serve:'내 서브로 전환',receive:'CPU 서브로 전환',second:'두 번째 서브',deuce:'듀스 40 – 40',matchpoint:'매치 포인트 40 – 30'};
for(const b of controls){
  b.disabled=true;
  b.onclick=()=>{
    if(!command)return;
    canvas.focus({preventScroll:true});
    command(b.dataset.cmd);
    if(messages[b.dataset.cmd])notify(messages[b.dataset.cmd]);
  };
}
el('full').onclick=async()=>{
  try{
    if(document.fullscreenElement)await document.exitFullscreen();
    else await el('stage').requestFullscreen();
    canvas.focus({preventScroll:true});
  }catch{notify('브라우저에서 전체 화면을 허용해 주세요.')}
};
canvas.oncontextmenu=e=>e.preventDefault();
canvas.addEventListener('pointerdown',()=>canvas.focus({preventScroll:true}));
let ball;
window.rallyOn={
  ballReady:false,
  simulate(...args){
    const count=ball.ball_path(...args);
    return new Uint8Array(ball.memory.buffer,ball.ball_buffer(),count*12);
  },
  fail,
  connectGame(fn){
    command=fn;
    controls.forEach(b=>b.disabled=false);
    el('loading').hidden=true;
    canvas.focus({preventScroll:true});
  },
  update(raw){
    const s=JSON.parse(raw);
    const replay=s.replay>=0;
    el('stage').dataset.replay=String(replay);
    el('playhead').textContent=replay?((s.replay+1)+' / '+s.frames+' 틱'):(s.frames?'재생 가능 · '+(s.frames/60).toFixed(1)+'초':'첫 서브 후 재생 가능');
    el('feedback').textContent=s.feedback||'선택하면 현재 포인트를 다시 시작합니다';
    el('difference').textContent=!s.nativeReady?'B 모듈 로드 실패':s.difference||'A/B 비교를 켜고 타격하세요';
    el('movement').textContent=s.movement.toFixed(2)+' m/s';
    const state=replay?'하이라이트':s.paused?'일시 정지':s.phase==='READY'&&s.second?'두 번째 서브':phases[s.phase];
    el('live').className='live '+(s.paused?'wait':'on');
    el('live').lastElementChild.textContent=s.paused?'일시 정지':'실행 중';
    el('phase').textContent=state+(s.phase==='MATCH'?'':' · '+(s.server?'CPU':'나')+' 서브');
    el('fps').textContent=s.fps+' FPS';
    el('states').textContent=s.player+' / '+s.cpu;
    el('ball').textContent=s.ball.map(n=>n.toFixed(2)).join(' / ');
    el('stats').textContent=s.speed+' km/h · '+s.rally;
    setIcon('pause',s.paused?'resume':'pause',s.paused?'계속하기 (P)':'일시 정지 (P)');
    setIcon('sound',s.sound?'volume':'mute',s.sound?'소리 끄기':'소리 켜기');
    for(const b of controls){
      const key=b.dataset.cmd;
      if(b.hasAttribute('aria-pressed'))b.setAttribute('aria-pressed',String(s[key]));
      const rate={slow:.5,normal:1,fast:2}[key];
      if(rate)b.classList.toggle('active',s.rate===rate);
      const camera=['baseline','low','top','impact'].includes(key);
      const skill=['power','slice','lob','smash'].includes(key);
      if(camera)b.classList.toggle('active',key===s.view);
      if(skill)b.classList.toggle('active',key===s.drill);
      if(['native','reference'].includes(key))b.classList.toggle('active',s.native===(key==='native'));
      b.disabled=replay?!camera&&!['step','pause','replay','live','restart'].includes(key):
        ((s.phase==='MATCH'&&(skill||['cpu','point','step','pause'].includes(key)))||
         (key==='replay'&&!s.frames)||(key==='live'&&!s.drill)||
         (!s.nativeReady&&['compare','native'].includes(key))||
         (!!s.drill&&['assist','auto'].includes(key)));
    }
  },
  testResult(raw){
    const checks=JSON.parse(raw);
    el('summary').textContent=checks.filter(x=>x[1]).length+' / '+checks.length+' 통과';
    el('results').hidden=false;
    el('results').replaceChildren(...checks.map(([name,ok])=>{
      const tag=document.createElement('span');
      tag.className=ok?'pass':'fail';
      tag.textContent=(ok?'✓ ':'× ')+name;
      return tag;
    }));
  }
};
async function launch(){
  if(location.protocol==='file:')throw new Error('Start.cmd를 실행하고 http://127.0.0.1:8741/ 에 접속하세요.');
  const missing=Engine.getMissingFeatures({threads:false});
  if(missing.length)throw new Error(missing.join(' · '));
  try{
    const module=await WebAssembly.instantiateStreaming(fetch('ball_simulator.wasm'));
    ball=module.instance.exports;
    window.rallyOn.ballReady=true;
  }catch(e){notify('BallSimulator 로드 실패 · 기본 물리 사용');console.warn(e)}
  const sizes=await Promise.all(['godot.wasm','godot.pck'].map(async name=>{
    const response=await fetch(name,{method:'HEAD'});
    return [name,Number(response.headers.get('Content-Length'))||0];
  }));
  const engine=new Engine({fileSizes:Object.fromEntries(sizes),canvas,executable:'godot',canvasResizePolicy:0,focusCanvas:true,

    onProgress:(done,total)=>{
      if(total>0){
        el('progress').value=100*done/total;
        el('status').textContent=done>=total?'경기장을 불러오는 중':'Godot 로딩 '+Math.floor(done/total*100)+'%';
      }
    },
    onExit:()=>fail('경기가 종료되었습니다.'),
    onPrintError:s=>{console.error(s);if(/SCRIPT ERROR|Failed to load|Parse Error/.test(s))fail(s);}
  });
  await engine.startGame();
}
launch().catch(fail);
