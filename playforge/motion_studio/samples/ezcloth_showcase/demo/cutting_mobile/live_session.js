// Frozen Cutting Lab only. The simulation owns hit testing, the relay owns leases.
window.createCuttingSession = function(enqueue) {
  const local = ['localhost','127.0.0.1'].includes(location.hostname);
  const url = local ? 'ws://127.0.0.1:18931/live' :
    'wss://ezcloth-cutting-live-88778617121.us-west1.run.app/live';
  const tools = new Set(['suit','hair','press','pull','water']);
  const held = new Map();
  let socket, ui, view, role, joined=false, paused=false, active, retry, delay=600;
  let peers=new Set(), lastMove=0, lastHover=0;
  const send = msg => socket.send(JSON.stringify(msg));
  const dispatch = m => enqueue(['peer',m.id,m.phase,m.tool,m.x,m.y,m.view]);
  function reset() {
    for(const m of held.values()) dispatch({...m,phase:'cancel'});
    held.clear();
    peers.clear();
    joined=false;
    active=null;
    ui?.reset();
    ui?.offline();
  }
  // Project the cursor onto the actor's central plane. Actual collisions use
  // the sender's full orthographic ray in live_input.gd.
  function project(m) {
    const [aspect,yaw,pitch,height,span,turn]=m.view;
    const delta=yaw-turn-view[1]+view[5];
    const x=(m.x-.5)*aspect*span, y=(.5-m.y)*span;
    const z=-Math.sin(pitch)*y;
    const horizontal=Math.cos(delta)*x+Math.sin(delta)*z;
    const vertical=(height-view[3]+Math.cos(pitch)*y)*Math.cos(view[2])
      -Math.sin(view[2])*(Math.cos(delta)*z-Math.sin(delta)*x);
    return [.5+horizontal/(view[0]*view[4]),.5-vertical/view[4]];
  }
  function receive(m) {
    if(m.type==='reject' && active?.tool===m.tool) {
      active=null;
      enqueue(['cancel']);
      ui.busy(m.tool);
      return;
    }
    if(m.role!==role) return;
    if(m.type==='presence') {
      joined=true;
      delay=600;
      const next=new Set(m.peers.filter(id=>id!==m.id));
      for(const id of peers) if(!next.has(id)) ui.remove(id);
      peers=next;
      ui.presence(m.total,m.count);
      return;
    }
    if(m.type!=='input'||!peers.has(m.id)||!tools.has(m.tool))return;
    ui.pointer(m.id,m.tool,m.phase,...project(m));
    if(m.phase==='hover')return;
    if(m.phase==='down')held.set(m.id,m);
    if(m.phase==='up'||m.phase==='cancel')held.delete(m.id);
    if(m.phase!=='move'||m.tool==='pull'||m.tool==='press')dispatch(m);
  }
  function connect() {
    if(!role||paused||socket)return;
    clearTimeout(retry);
    const ws=socket=new WebSocket(url);
    ws.onopen=()=>{if(ws===socket)send({type:'join',role})};
    ws.onmessage=e=>{if(ws===socket)receive(JSON.parse(e.data))};
    ws.onclose=()=>{
      if(ws!==socket)return;
      socket=null;
      reset();
      retry=setTimeout(connect,delay+Math.random()*400);
      delay=Math.min(delay*2,15000);
    };
  }
  function stop() {
    clearTimeout(retry);
    const ws=socket;
    socket=null;
    ws?.close();
    reset();
  }
  addEventListener('pagehide',()=>{paused=true;stop()});
  addEventListener('pageshow',()=>{paused=false;connect()});
  setInterval(()=>{
    if(active && socket?.readyState===1 && performance.now()-lastMove>1500)
      send({...active,phase:'move'});
  },2000);
  function gesture(phase,tool,x,y,camera) {
    if(!joined||socket?.readyState!==1||!tools.has(tool))return;
    if(phase!=='hover'&&phase!=='down'&&!active)return;
    const clamp=v=>Math.max(-1,Math.min(2,v));
    const msg={type:'input',phase,tool,x:clamp(x),y:clamp(y),view:camera};
    if(phase==='cancel'){send({...active,phase});active=null;return}
    if(phase!=='hover'){
      active=phase==='up'?null:msg;
      const now=performance.now();
      if(phase==='move' && now-lastMove<33)return;
      lastMove=now;
    }
    send(msg);
  }
  return {
    occupied(tool) {
      if(!['press','pull','water'].includes(tool))return false;
      for(const m of held.values())if(m.tool===tool){ui.busy(tool);return true}
      return false;
    },
    state(s) {
      ui ||= window.createCuttingOverlay();
      view=s.live_view;
      const next=s.busy?null:s.role;
      if(next===role)return;
      stop();
      role=next;
      connect();
    },
    hover(tool,x,y) {
      const now=performance.now();
      if(active||now-lastHover<80)return;
      lastHover=now;
      gesture('hover',tool,x,y,view);
    },
    gesture
  };
};
