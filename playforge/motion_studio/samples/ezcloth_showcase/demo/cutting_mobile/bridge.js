(() => {
  const send = data => parent.postMessage(data, location.origin);
  // Replaced at packaging time. A fixed build never reads editor storage.
  const fixedProfile = null;
  let profile = fixedProfile || {};
  // DEV_ONLY_BEGIN
  let contactModeKey = "", contactStart, lastTap;
  const profileAbort = new AbortController();
  const profileTimer = setTimeout(() => profileAbort.abort(), 8000);
  const profileReady = fetch('../api/cutting-profile', {cache:'no-store',signal:profileAbort.signal})
    .then(r => r.ok ? r.json() : {}).catch(() => ({})).finally(() => clearTimeout(profileTimer));
  // DEV_ONLY_END
  const queue = [], pointers = new Map();
  function persistedGraphs(graphs) {
    if (!graphs || typeof graphs !== 'object' || Array.isArray(graphs)) return {};
    for (const part of Object.values(graphs)) {
      if (part && typeof part === 'object' && !Array.isArray(part)) delete part.fixed_span_cm;
    }
    return graphs;
  }
  // Overlap the first character transfer with the WebAssembly bootstrap.
  const requestedRole = new URLSearchParams(location.search).get('role');
  const initialRole = ['eve','tachy','shogun'].includes(requestedRole) ? requestedRole : 'tachy';
  let first = initialRole === 'shogun' ? null : fetch('../assets/' + initialRole + '.glb').then(r=>r.ok?r.arrayBuffer():null).catch(()=>null);
  let buffer, busy = false, tool = '', touchStart = null;
  function enqueue(cmd) {
    if (busy) return;
    if (cmd[0] === 'down' && live?.occupied(tool)) return;
    if (cmd[0] === 'move' && queue.at(-1)?.[0] === 'move') queue.pop();
    queue.push(cmd);
  }
  const live = fixedProfile && window.createCuttingSession(enqueue);
  function fail(message) { send({type:'cut-error', message}); }
  let cutGL;
  const draws = [];
  let fastFrames = 0;
  let bladeStart = 0, guide, guideTime = -Infinity;
  window.CutBridge = {
    // A single compositor line tracks the current chord between mesh updates.
    bladeGuide(x,y,u,v) {
      const now=performance.now();
      if(now-guideTime<1000/30)return;
      const dx=(u-x)*innerWidth,dy=(v-y)*innerHeight;
      if(!guide){
        guide=document.createElement('div');
        guide.style.cssText='position:fixed;left:0;top:0;width:1px;height:2px;background:#a6fff1;opacity:.86;pointer-events:none;z-index:4;transform-origin:left center';
        document.body.appendChild(guide);
      }
      guide.style.transform='translate('+(x*innerWidth)+'px,'+(y*innerHeight-1)+'px) rotate('+Math.atan2(dy,dx)+'rad) scaleX('+Math.hypot(dx,dy)+')';
      guideTime=now;
    },
    clearBlade() { guide?.remove(); guide=null; guideTime=-Infinity; },
    slowSegment() { this.clearBlade(); },
    // Use browser event time, even if several samples drain on the same tick.
    bladeRelease(x, y, u, v, elapsed) {
      const dx=(u-x)*innerWidth, dy=(v-y)*innerHeight;
      const length=Math.hypot(dx,dy);
      if (!(elapsed >= 0 && elapsed <= 700 && length >= 24 &&
            length >= Math.min(innerWidth,innerHeight)*elapsed/1000)) return 0;
      const duration=160;
      if (matchMedia('(prefers-reduced-motion: reduce)').matches || !Element.prototype.animate) return 0;
      const blade=document.createElement('div');
      blade.style.cssText='position:fixed;pointer-events:none;z-index:4;height:2px;transform-origin:left center;'+
        'background:linear-gradient(90deg,transparent,#75e8de 24%,white 80%,transparent);box-shadow:0 0 6px #74fce3;'+
        'left:'+(x*innerWidth)+'px;top:'+(y*innerHeight-1)+'px;width:'+length+'px';
      const angle='rotate('+Math.atan2(dy,dx)+'rad) ';
      document.body.appendChild(blade);
      const fx=blade.animate([
        {transform:angle+'scaleX(.12)',opacity:.65},
        {transform:angle+'scaleX(1)',opacity:1,offset:.32},
        {transform:angle+'scaleX(1)',opacity:0}
      ],{duration,easing:'ease-out'});
      fx.onfinish=fx.oncancel=()=>blade.remove();
      return duration;
    },
    // Track only this canvas. Allow a second in-flight frame after sustained
    // timely completions, never an unbounded queue behind a slow upload.
    cutSubmitted() {
      cutGL ||= document.getElementById('canvas')?.getContext('webgl2');
      if (!cutGL || draws.length >= 2) return;
      const fence = cutGL.fenceSync(cutGL.SYNC_GPU_COMMANDS_COMPLETE, 0);
      if (fence) draws.push({fence, submitted:performance.now()});
    },
    cutPending(cancel) {
      if (!draws.length) return false;
      const now = performance.now();
      while (draws.length) {
        const {fence, submitted} = draws[0];
        const age = now - submitted;
        if (!cancel && age < 500 &&
            cutGL.clientWaitSync(fence, 0, 0) === cutGL.TIMEOUT_EXPIRED) {
          if (draws.length === 1 && fastFrames >= 4 && age < 35) return false;
          fastFrames = 0;
          return true;
        }
        cutGL.deleteSync(fence);
        draws.shift();
        if (!cancel) fastFrames = age < 35 ? Math.min(fastFrames + 1, 4) : 0;
      }
      return false;
    },
    initialRole,
    gesture(phase, name, x, y, view) { live?.gesture(phase,name,x,y,JSON.parse(view)); },
    get locked() {return fixedProfile !== null},
    loadWalk() {return JSON.stringify(profile.walk || null)},
    loadGraphs(role) {
      // DEV_ONLY_BEGIN
      if (fixedProfile || profile.graphs?.[role]) return JSON.stringify(profile.graphs?.[role] || {});
      try {
        const current=localStorage.getItem('cutting.graphs.v3.'+role);
        if(current) return JSON.stringify(persistedGraphs(JSON.parse(current)));
        // v2 normalized Ref.Pos against 100 cm. Preserve the original record.
        const previous=localStorage.getItem('cutting.graphs.v2.'+role);
        if(previous) {
          const parts=JSON.parse(previous);
          for(const part of Object.values(parts)) {
            for(const point of part.reference_pose?.points || []) point.y=Math.min(1,point.y*10);
          }
          return JSON.stringify(persistedGraphs(parts));
        }
        // v1 used relative inverse radii and 1 meant a spring multiplier, not a pin.
        // Only bend curves have identical semantics. Keep the old record untouched.
        const old=JSON.parse(localStorage.getItem('cutting.graphs.v1.'+role) || '{}');
        return JSON.stringify(persistedGraphs(Object.fromEntries(Object.entries(old).filter(([,p])=>p?.bend).map(([id,p])=>[id,{bend:p.bend}]))));
      }
      catch { return '{}'; }
      // DEV_ONLY_END
      return JSON.stringify(profile.graphs?.[role] || {});
    },
    // DEV_ONLY_BEGIN
    async saveGraphs(role,json,revision) {
      if (fixedProfile) return;
      let ok=false;
      try {
        const graphs = persistedGraphs(JSON.parse(json));
        const stored = JSON.stringify(graphs);
        const res = await fetch('../api/cutting-profile', {method:'POST',
          headers:{'Content-Type':'application/json'}, body:JSON.stringify({role,graphs})});
        if (!res.ok) throw Error('save');
        const saved = await res.json();
        if (!saved.graphs?.[role]) throw Error('invalid save');
        profile.graphs = saved.graphs;
        try { localStorage.setItem('cutting.graphs.v3.'+role,stored); } catch {}
        ok=true;
        enqueue(['graph_saved',role,revision]);
      } catch {}
      send({type:'graph-saved',role,ok});
    },
    // DEV_ONLY_END
    contactMode: new URLSearchParams(location.search).get('contact') || '',
    fail,
    preparing() { send({type:'cut-preparing'}); },
    state(json) {
      const state = JSON.parse(json);
      tool = state.tool;
      // DEV_ONLY_BEGIN
      const modeKey = state.graph_editing && state.part_view === 3 ?
        [state.role,state.graph_part,state.contact_bone].join('/') : '';
      if (modeKey !== contactModeKey) { lastTap = contactStart = null; contactModeKey = modeKey; }
      // DEV_ONLY_END
      live?.state(state);
      send({type:'cut-state', ...state});
    },
    get ready() {return Boolean(buffer)},
    get events() {return queue.length > 0},
    drain: () => JSON.stringify(queue.splice(0)),
    take() {const data=buffer;buffer=null;busy=false;return data},
    async request(role) {
      if (busy || !['eve','tachy','shogun'].includes(role)) return;
      busy = true;
      queue.length = 0;
      pointers.clear();
      try {
        send({type:'cut-loading',progress:0.05});
        let body=role===initialRole?await first:null;
        first=null;
        // 쇼군은 Cloud Run MIME 화이트리스트 호환을 위해 단일 shogun.pck로 전송하고 GDPC 매직을 검증한다.
        const assetName = role === 'shogun' ? 'shogun.pck' : role + '.glb';
        if(!body) {
          const res = await fetch('../assets/'+assetName);
          if (!res.ok) throw Error('asset '+res.status);
          // 다운로드 진행률을 스트리밍으로 보고해 캐릭터 전환 로딩 창에 실시간 %를 표시한다.
          const totalLen = Number(res.headers.get('content-length')) || 0;
          if (res.body?.getReader && totalLen > 0 && totalLen <= 67108864 && !res.headers.get("content-encoding")) {
            const reader = res.body.getReader();
            const bytes = new Uint8Array(totalLen);
            let percent = 5;
            let received = 0;
            while (true) {
              const { done, value } = await reader.read();
              if (done) break;
              bytes.set(value, received);
              received += value.byteLength;
              const next = 5 + Math.floor(90 * received / totalLen);
              if (next > percent) {
                percent = next;
                send({type:'cut-loading', progress:percent/100});
              }
            }
            if (received !== totalLen) throw Error('incomplete asset');
            body = bytes.buffer;
          } else {
            body = await res.arrayBuffer();
          }
        }
        const magic = new DataView(body).getUint32(0,true);
        if (role === 'shogun' ? magic !== 0x43504447 : magic !== 0x46546c67) throw Error('invalid '+assetName);
        send({type:'cut-loading',progress:1});
        // DEV_ONLY_BEGIN
        profile=await profileReady;
        // DEV_ONLY_END
        // Present the preparation state before synchronous model import.
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
        buffer=new Uint8Array(body);
      } catch(e) { console.error(e); fail('캐릭터를 불러올 수 없습니다. 연결을 확인해 주세요.') }
    }
  };
  const actions = ['eve','tachy','shogun','suit','hair','cut','pull','water','press','camera','fringe','tie','home','full','motion','view_mode','lod'];
  // DEV_ONLY_BEGIN
  actions.push('graph_open','graph_close','graph_view','armor_preview','layer_fit');
  // DEV_ONLY_END
  addEventListener('message', e => {
    if(e.origin!==location.origin || e.source!==parent || e.data?.type!=='cut-command') return;
    const {cmd,value}=e.data;
    // DEV_ONLY_BEGIN
    if(cmd==='chest38' && value && typeof value==='object' && !Array.isArray(value)) {
      enqueue([cmd,value]);
      return;
    }
    if(cmd==='contact_tab' && ['cloth','bone','contact','leave'].includes(value)) { enqueue([cmd,value]); return; }
    if(cmd==='contact_graph' && value && typeof value==='object') {
      if(queue.at(-1)?.[0]===cmd) queue.pop();
      enqueue([cmd,value]);
      return;
    }
    if(['layer_build','layer_tune','layer_preview','layer_reset','layer_mode'].includes(cmd) && value && typeof value==='object' && !Array.isArray(value)) {
      if(cmd==='layer_tune' && queue.at(-1)?.[0]===cmd) queue.pop();
      enqueue([cmd,value]);
      return;
    }
    if(cmd==='bone_tune' && value && typeof value==='object') {
      const last=queue.at(-1);
      if(last?.[0]===cmd && Object.keys(value).length && Object.keys(last[1]).length)
        Object.assign(last[1],value);
      else enqueue([cmd,value]);
      return;
    }
    if(cmd==='ez_curve_save') enqueue([cmd]);
    if(['ez_standard_iterations_set','ez_volume_iterations_set','ez_stretch_iterations_set','ez_bend_iterations_set','ez_ref_iterations_set','ez_curve_select','ez_curve_set','ez_curve_reset','ez_wind_scale_set','ez_fixed_pct_set','ez_fixed_cm_set','ez_standard_set','ez_stretch_set','ez_min_normal_set','ez_min_cm_set','ez_bend_angle_set','ez_virtual_collision_mode_set','ez_ref_enabled_set','ez_use_rest_pos_set','ez_standard_enabled_set','ez_stretch_enabled_set','ez_bend_enabled_set','ez_volume_enabled_set','ez_volume_set'].includes(cmd) && value && typeof value==='object') {
      const last=queue.at(-1);
      if(cmd==='ez_curve_set' && last?.[0]===cmd && last[1].part===value.part && last[1].graph===value.graph) queue.pop();
      enqueue([cmd,value]);
      return;
    }
    if(cmd==='walk_settings' && value && typeof value==='object') {
      if(queue.at(-1)?.[0]===cmd) queue.pop();
      enqueue([cmd,value]);
    }
    if(cmd==='soft_mask' && Number.isInteger(value) && value>=0 && value<=7) enqueue([cmd,value]);
    if(cmd==='soft_toggle' && [1,2,4].includes(value)) enqueue([cmd,value]);
    if(cmd==='walk_region_view' && Array.isArray(value) && [0,1,2].includes(value[0]) && Number.isFinite(value[1])) enqueue([cmd,...value]);
    if(cmd==='walk_preview') enqueue([cmd]);
    // DEV_ONLY_END
    if(cmd==='wind_params' && Array.isArray(value) && value.length===5 && value.every(Number.isFinite)) {
      if(queue.at(-1)?.[0]===cmd) queue.pop();
      enqueue([cmd,value]);
    }
    if(actions.includes(cmd)) enqueue([cmd]);
    if(['gravity_dir','gravity_scale','speed','cloth_slomo','turn','spin','yaw','light','azimuth','strength','backlight'].includes(cmd) && Number.isFinite(value)) enqueue([cmd,value]);
  });
  const pair = () => {
    const [a,b] = pointers.values();
    const ax=a[0]*innerWidth, ay=a[1]*innerHeight, bx=b[0]*innerWidth, by=b[1]*innerHeight;
    return [(a[0]+b[0])*0.5,(a[1]+b[1])*0.5,Math.hypot(ax-bx,ay-by)];
  };
  const pos = e => [e.clientX/innerWidth,e.clientY/innerHeight];
  // Use the original contact for every sample, including the release.
  // Leave raw pointer positions intact for two-finger camera gestures.
  const dragPos = e => {
    const p = pos(e);
    return touchStart ? [(p[0]+touchStart[0])/2,(p[1]+touchStart[1])/2] : p;
  };
  let multi=false;
  addEventListener('pointerdown',e=>{
    if(busy||e.target.tagName!=='CANVAS')return;
    e.preventDefault();
    e.target.setPointerCapture(e.pointerId);
    if(e.button===2){pointers.set(e.pointerId,pos(e));multi=true;enqueue(['cancel']);return;}
    pointers.set(e.pointerId,pos(e));
    multi=pointers.size>1;
    // DEV_ONLY_BEGIN
    if(contactModeKey) {
      if(multi) { lastTap=contactStart=null; enqueue(['cancel']); }
      else contactStart={x:e.clientX,y:e.clientY,t:e.timeStamp};
      return;
    }
    // DEV_ONLY_END
    bladeStart=e.timeStamp;
    touchStart = !multi && tool==='pull' && e.pointerType==='touch' ? pos(e) : null;
    enqueue(multi?['cancel']:['down',...pos(e)]);
  },true);
  addEventListener('pointermove',e=>{
    if(!pointers.has(e.pointerId)){
      if(e.target.tagName==='CANVAS')live?.hover(tool,...pos(e));
      return;
    }
    e.preventDefault();
    if (e.buttons === 2) {
      const prev = pointers.get(e.pointerId), next = pos(e);
      pointers.set(e.pointerId, next);
      enqueue(['orbit', next[0]-prev[0], next[1]-prev[1], 1]);
      return;
    }
    const old=pointers.size===2?pair():null;
    pointers.set(e.pointerId,pos(e));
    // DEV_ONLY_BEGIN
    if(contactModeKey && !multi) {
      if(contactStart && Math.hypot(e.clientX-contactStart.x,e.clientY-contactStart.y)>12)
        lastTap=contactStart=null;
      return;
    }
    // DEV_ONLY_END
    if(old) {
      const current=pair();
      enqueue(['orbit',current[0]-old[0],current[1]-old[1],Math.max(0.6,Math.min(1.6,old[2]/Math.max(1,current[2])))]);
    } else if(!multi) {
      const cmd=['move',...dragPos(e)];
      if(tool==='hair'||tool==='suit') cmd.push(e.timeStamp-bladeStart);
      enqueue(cmd);
    }
  },true);
  function finish(e){
    if(!pointers.delete(e.pointerId))return;
    // DEV_ONLY_BEGIN
    if(contactModeKey && !multi) {
      const now=e.timeStamp;
      if(e.type==='pointerup' && contactStart && now-contactStart.t<400 &&
          Math.hypot(e.clientX-contactStart.x,e.clientY-contactStart.y)<=12) {
        if(lastTap && now-lastTap.t<=380 && Math.hypot(e.clientX-lastTap.x,e.clientY-lastTap.y)<24) {
          enqueue(['contact_toggle',...pos(e)]);
          lastTap=null;
        } else lastTap={x:e.clientX,y:e.clientY,t:now};
      } else lastTap=null;
      contactStart=null;
      return;
    }
    // DEV_ONLY_END
    if(!multi) {
      const cmd=e.type==='pointerup'?['up',...dragPos(e)]:['cancel'];
      if(cmd[0]==='up' && tool==='hair') cmd.push(e.timeStamp-bladeStart);
      enqueue(cmd);
    }
    if(!pointers.size){touchStart=null;if(multi)enqueue(['sync']);multi=false;}
  }
  for(const type of ['pointerup','pointercancel','lostpointercapture']) addEventListener(type,finish,true);
  addEventListener('blur',()=>{pointers.clear();enqueue(['cancel'])});
  addEventListener('wheel',e=>{e.preventDefault();enqueue(['orbit',0,0,Math.exp(Math.sign(e.deltaY)*0.10)])},{passive:false});
  addEventListener('error',e=>{if(e.message)fail('3D 실행 오류 · '+e.message.slice(0,90))});
  addEventListener('DOMContentLoaded',()=>{
    const c=document.querySelector('canvas');
    c.style.touchAction='none';
    c.addEventListener('contextmenu',e=>e.preventDefault());
    c.addEventListener('touchmove',e=>e.preventDefault(),{passive:false});
    c.addEventListener('webglcontextlost',()=>fail('그래픽 연결이 끊겼습니다. 다시 시도해 주세요.'));
    if (!window.WebAssembly || !window.WebGL2RenderingContext) fail('WebGL 2 및 WebAssembly 지원 브라우저가 필요합니다.');
    const notice=document.getElementById('status-notice');
    if(notice)new MutationObserver(()=>{if(notice.textContent.trim())fail('3D 엔진 초기화 실패 · '+notice.textContent.slice(0,100))}).observe(notice,{childList:true});
    const p=document.querySelector('progress');
    if(p)new MutationObserver(()=>send({type:'cut-loading',progress:0.7*(p.value/p.max||0)})).observe(p,{attributes:true});
  });
})();
