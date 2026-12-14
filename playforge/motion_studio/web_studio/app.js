import { MotionFSM, TypedPoseRingBuffer, validateGraph, findInGraph, extractReviews, coerceVarValue } from '/modules/motion_fsm.js';
import { MotionTransportClient, hashInstanceId } from '/modules/transport_ws.js';
import { SharedViewport3DManager } from '/modules/viewport_3d.js';
import { GraphCanvasEditor } from '/modules/graph_canvas.js';
import { TimelineCanvasPanel, HAT_COLORS } from '/modules/timeline_canvas.js';

(() => {
  'use strict';

  const studioClientId = `web_${Math.random().toString(36).slice(2, 8)}`;
  const studioClientName = `Web Studio (${Math.random().toString(36).slice(2, 6)})`;

  const state = {
    serverData: null,
    characters: [],
    files: [],
    viewMode: 'single', // 'single' | 'split'
    layoutPreset: 'Default',
    activeSlotId: 'slot-1',
    selectedFile: 'Hero.json',
    pendingBannerReq: null,
    diagnostics: { errors: [], warnings: [] },
    lastViewMode: '',
    lastSlotCount: 0,
  };

  const slotsMap = new Map(); // slotId -> SlotRuntime
  const sharedCanvas = document.getElementById('shared-webgl-canvas');
  const slotsContainer = document.getElementById('slots-container');
  const viewport3d = new SharedViewport3DManager(sharedCanvas, slotsContainer);
  slotsContainer?.addEventListener('scroll', () => viewport3d.markAllDirty(), { passive: true });
  window.addEventListener('resize', () => viewport3d.markAllDirty());

  const transport = new MotionTransportClient({
    onState: handleServerState,
    onBinaryPose: handleBinaryPose,
    onEvent: handleServerEvent,
    onStatusChange: updateTransportBadge,
  });

  function setStatus(msg) {
    const el = document.getElementById('status-msg');
    if (el) el.textContent = msg;
  }

  function updateTransportBadge(info) {
    const badge = document.getElementById('transport-badge');
    if (!badge) return;
    const mode = info?.mode || transport.mode || 'WS';
    const rate = info?.throttled ? '5Hz (백그라운드)' : `30Hz${info?.kbps ? ` · ${info.kbps} KB/s` : ''}`;
    badge.className = `badge ${info?.throttled ? 'warn' : 'ok'}`;
    badge.textContent = `${mode} Bin2 · ${rate}`;
  }

  function createSlotRuntime(slotMeta) {
    const rt = {
      id: slotMeta.id,
      label: slotMeta.label || slotMeta.id,
      characterFile: slotMeta.characterFile || (slotMeta.id === 'slot-2' ? 'Soldier.json' : 'Hero.json'),
      characterAsset: 'Hero',
      docSha256: '',
      dirty: false,
      graph: slotMeta.graph || { start: 'Idle', nodes: {}, edges: {}, variables: {} },
      bindings: {},
      fsm: new MotionFSM(slotMeta.graph, {}),
      ring: new TypedPoseRingBuffer(1800, 128),
      playing: true,
      recording: false,
      movieLoaded: false,
      movieCursor: 0,
      playbackSpeed: 1.0,
      loopPlayback: true,
      activeTab: 'graph', // graph | scratchpad | events | variables | timeline | active | internal | reviews | diagnostics
      selectedItem: null, // { kind: 'node'|'edge', id }
      snapshot: null,
      userEvents: [],
      logs: [],
      pieConnected: false,
      pieInstanceId: '',
      pieInstanceHash: 0,
      pieHost: '127.0.0.1',
      piePort: 0,
      pieFps: 0,
      pieBones: [],
      pieBoneParents: [],
      piePoseBuffer: new Float32Array(256 * 3),
      piePoseCount: 0,
      piePoseSeq: 0,
      hasPiePose: false,
      lastUseLivePose: false,
      liveModeFlipCount: 0,
      lastPieFrame: null,
      lastFrameSummary: null,
      docLoadNonce: 0,
      lastHeadSig: '',
      lastGraphRev: -1,
      dom: null,
      graphEditor: null,
      timelinePanel: null,
    };
    slotsMap.set(rt.id, rt);
    return rt;
  }

  async function loadCharacterDocForSlot(rt, fileName, resetFsm = true, forceManual = false) {
    if (rt.pieConnected && !forceManual) return;
    const nonce = ++rt.docLoadNonce;
    rt.characterFile = fileName;
    try {
      const doc = await transport.getJson(`/api/doc?file=${encodeURIComponent(fileName)}`);
      if (nonce !== rt.docLoadNonce || (rt.pieConnected && !forceManual)) return;
      if (!doc.ok) {
        setStatus(`문서 로드 실패: ${fileName}`);
        return;
      }
      rt.graph = doc.graph;
      rt.bindings = doc.bindings || {};
      rt.docSha256 = doc.sha256 || '';
      rt.dirty = false;
      rt.characterAsset = doc.character?.id || doc.meta?.characterAsset || fileName.replace(/\.json$/i, '');
      rt.fsm.setGraph(rt.graph, rt.bindings);
      if (resetFsm) rt.fsm.reset();

      const sc = await viewport3d.ensureCharacterAsset(rt.id, rt.characterAsset, doc.character?.assetUrl || null);
      if (nonce !== rt.docLoadNonce || (rt.pieConnected && !forceManual)) return;
      if (sc?.clipDurations?.size) {
        rt.fsm.setClipDurations(sc.clipDurations);
      }
      if (!rt.pieConnected && sc) {
        const clipName = rt.bindings[rt.fsm.state] || rt.fsm.state;
        sc.playClip(clipName, 0.0, true, rt.playbackSpeed);
        sc.markDirty();
      }
      rt.graphEditor?.setData({
        graph: rt.graph,
        bindings: rt.bindings,
        activeState: rt.fsm.state,
        lastWinner: rt.fsm.lastWinner,
      });
      rt.graphEditor?.zoomExtents(false);

      if (rt.id === state.activeSlotId) {
        state.selectedFile = fileName;
        renderLockBar(state.serverData);
      }
      renderSlotHead(rt);
      renderSlotDynamic(rt);
      setStatus(`${rt.label}: ${fileName} (${Object.keys(rt.graph.nodes || {}).length} states · ${sc?.bones?.length || 0} bones)`);
    } catch (err) {
      setStatus(`문서 로드 오류: ${err.message}`);
    }
  }

  function ensureSlotDom(rt) {
    if (rt.dom && rt.dom.card.isConnected) return rt.dom;

    const card = document.createElement('article');
    card.className = 'slot-card';
    card.dataset.slotCard = rt.id;

    card.innerHTML = `
      <div class="slot-head">
        <span class="slot-title" data-el="title"></span>
        <select class="slot-select sm" data-el="charSelect" title="캐릭터 / Behavior 문서 선택"></select>
        <select class="slot-select" data-el="pieSelect" title="연결할 PIE 인스턴스 선택"></select>
        <button type="button" class="btn sm" data-el="autoBtn" title="자동 PIE Attach 토글">Auto</button>
        <button type="button" class="btn sm" data-el="detachBtn" hidden>Detach</button>
        <span class="slot-state-badge" data-el="stateBadge">Idle</span>
      </div>

      <div class="viewport-wrap" tabindex="0" data-vp-slot="${rt.id}">
        <div class="viewport-stage" data-el="stage"></div>
        <canvas class="viewport-hud-2d" data-el="hud2d"></canvas>
        <div class="viewport-hud">
          <span class="hud-chip offline" data-el="hudLeft">STANDALONE WebGL2</span>
          <span class="hud-chip offline" data-el="hudRight">0 bones</span>
        </div>
        <div class="viewport-overlay-bar">
          <div>
            <button type="button" class="ov-pill on" data-ov="mesh">Mesh</button>
            <button type="button" class="ov-pill on" data-ov="skel">Skel</button>
            <button type="button" class="ov-pill on" data-ov="joints">Joints</button>
            <button type="button" class="ov-pill" data-ov="names">Names</button>
            <button type="button" class="ov-pill" data-ov="frames">Frames</button>
            <button type="button" class="ov-pill on" data-ov="tripod">Tripod</button>
            <button type="button" class="ov-pill on" data-ov="bbox">BBox</button>
          </div>
          <div>
            <button type="button" class="ov-pill" data-cam-act="track" title="카메라 트래킹 (T)">Track (T)</button>
            <button type="button" class="ov-pill" data-cam-act="fit" title="AABB 맞춤 (Y)">Fit (Y)</button>
          </div>
        </div>
      </div>

      <div class="panel-tabs" data-el="panelTabs">
        <button type="button" class="panel-tab active" data-tab="graph">Graph / Flow</button>
        <button type="button" class="panel-tab" data-tab="scratchpad">Scratchpad</button>
        <button type="button" class="panel-tab" data-tab="events">Events</button>
        <button type="button" class="panel-tab" data-tab="variables">Variables</button>
        <button type="button" class="panel-tab" data-tab="timeline">Timeline</button>
        <button type="button" class="panel-tab" data-tab="active">Active Nodes</button>
        <button type="button" class="panel-tab" data-tab="internal">Internal State</button>
        <button type="button" class="panel-tab" data-tab="reviews">Reviews</button>
        <button type="button" class="panel-tab" data-tab="diagnostics">Diagnostics</button>
      </div>

      <div class="panel-body" data-el="panelBody">
        <div data-pane="graph" style="height:100%;display:flex;flex-direction:column;">
          <div class="graph-toolbar">
            <div class="btn-group">
              <button type="button" class="btn sm active" data-gact="mode-graph">Graph (G)</button>
              <button type="button" class="btn sm" data-gact="mode-flow">Flow (F)</button>
              <button type="button" class="btn sm" data-gact="organize">Organize</button>
              <button type="button" class="btn sm" data-gact="fit">Fit (Shift+Z)</button>
              <button type="button" class="btn sm" data-gact="undo">Undo</button>
              <button type="button" class="btn sm" data-gact="redo">Redo</button>
            </div>
            <span class="muted" style="font-size:10.5px">Shift+클릭: 이벤트 발화 · Ctrl+우클릭: 상태 생성 · 핸들 드래그: 전이</span>
          </div>
          <div class="graph-canvas-wrap">
            <canvas class="graph-canvas" data-el="graphCanvas"></canvas>
          </div>
        </div>

        <div data-pane="timeline" hidden style="height:100%;display:flex;flex-direction:column;">
          <div class="timeline-bar">
            <div class="btn-group">
              <button type="button" class="btn sm accent" data-tact="play">⏸ Pause (Space)</button>
              <button type="button" class="btn sm" data-tact="reset">⏮ Reset (Ctrl+Space)</button>
              <button type="button" class="btn sm" data-tact="record">● Record (Shift+Space)</button>
              <button type="button" class="btn sm" data-tact="prev">[</button>
              <button type="button" class="btn sm" data-tact="next">]</button>
              <select class="slot-select sm" data-tact="speed">
                <option value="0.25">0.25x</option>
                <option value="0.5">0.5x</option>
                <option value="1" selected>1.0x</option>
                <option value="1.5">1.5x</option>
                <option value="2">2.0x</option>
              </select>
              <button type="button" class="btn sm" data-tact="export">⬇ Export Take</button>
            </div>
            <span class="muted" data-el="timelineMeta" style="font-family:var(--mono);font-size:10.5px">LIVE · 0f</span>
          </div>
          <div class="filter-strip" data-el="timelineFilters">
            <label class="filter-chip"><input type="checkbox" checked data-tflt="sm" /><span class="filter-swatch" style="background:${HAT_COLORS.sm}"></span>SM</label>
            <label class="filter-chip"><input type="checkbox" checked data-tflt="state" /><span class="filter-swatch" style="background:${HAT_COLORS.state}"></span>State</label>
            <label class="filter-chip"><input type="checkbox" checked data-tflt="clip" /><span class="filter-swatch" style="background:${HAT_COLORS.clip}"></span>Clip</label>
            <label class="filter-chip"><input type="checkbox" checked data-tflt="transition" /><span class="filter-swatch" style="background:${HAT_COLORS.transition}"></span>Transition</label>
          </div>
          <div class="timeline-canvas-wrap">
            <canvas class="timeline-canvas" data-el="timelineCanvas"></canvas>
            <div class="timeline-tooltip" data-el="timelineTooltip" hidden></div>
          </div>
        </div>

        <div data-pane="dynamic"></div>
      </div>
    `;

    const els = {};
    card.querySelectorAll('[data-el]').forEach((node) => { els[node.dataset.el] = node; });
    els.paneGraph = card.querySelector('[data-pane="graph"]');
    els.paneTimeline = card.querySelector('[data-pane="timeline"]');
    els.paneDynamic = card.querySelector('[data-pane="dynamic"]');
    els.vpWrap = card.querySelector('.viewport-wrap');
    els.card = card;
    rt.dom = els;

    viewport3d.attachDOM(rt.id, els.stage, els.hud2d);

    rt.graphEditor = new GraphCanvasEditor(els.graphCanvas, {
      onSelect: (sel) => {
        rt.selectedItem = sel;
        if (rt.activeTab === 'scratchpad') renderSlotDynamic(rt);
      },
      onRaiseEvent: (evName, targetStateId) => {
        triggerSlotEvent(rt, evName, targetStateId);
      },
      onEditGraph: (nextGraph) => {
        rt.graph = nextGraph;
        rt.dirty = true;
        rt.fsm.setGraph(rt.graph, rt.bindings);
        renderSlotHead(rt);
      },
      onDoubleClick: (sel) => {
        rt.selectedItem = sel;
        switchSlotTab(rt, 'scratchpad');
      },
    });

    rt.timelinePanel = new TimelineCanvasPanel(els.timelineCanvas, els.timelineTooltip, {
      onScrub: (idx) => {
        rt.playing = false;
        rt.movieCursor = idx;
        if (rt.ring.count > 0) {
          const f = rt.ring.getFrame(idx);
          if (f) {
            rt.lastFrameSummary = f;
            const sc = viewport3d.getOrCreateScene(rt.id);
            const hasLocalRig = sc.bones.length > 0 && !rt.pieConnected;
            if (hasLocalRig && f.clip) {
              sc.seekClipTime(f.clip, f.state_time || 0, true);
            }
            sc.syncOverlaysAndPose({
              paused: true,
              stateName: f.state,
              movieFrame: !hasLocalRig && f.global_pose ? f : null,
            });
            rt.graphEditor?.setData({ graph: rt.graph, bindings: rt.bindings, activeState: f.state, lastWinner: f.winner });
            renderSlotDynamic(rt);
          }
        }
        updateTimelineToolbar(rt);
      },
    });

    bindSlotDomEvents(rt);
    slotsContainer.appendChild(card);
    return els;
  }

  function bindSlotDomEvents(rt) {
    const els = rt.dom;

    // Character select
    els.charSelect.addEventListener('change', (e) => {
      loadCharacterDocForSlot(rt, e.target.value, true, true);
    });

    // PIE instance select
    els.pieSelect.addEventListener('change', async (e) => {
      const val = e.target.value;
      if (!val) {
        await transport.postJson('/api/slot/detach', { slotId: rt.id });
      } else {
        const [host, port, id] = val.split('|');
        await transport.postJson('/api/slot/attach', { slotId: rt.id, host, port: Number(port), instanceId: id });
      }
      transport.pollNow();
    });

    els.autoBtn.addEventListener('click', async () => {
      const cur = els.autoBtn.classList.contains('active');
      await transport.postJson('/api/slot/auto', { slotId: rt.id, enabled: !cur });
      transport.pollNow();
    });

    els.detachBtn.addEventListener('click', async () => {
      await transport.postJson('/api/slot/detach', { slotId: rt.id });
      transport.pollNow();
    });

    // Viewport 3D Camera Drag & Overlays
    let vpDrag = null;
    els.vpWrap.addEventListener('contextmenu', (e) => e.preventDefault());
    els.vpWrap.addEventListener('pointerdown', (e) => {
      if (e.target.closest('button')) return;
      state.activeSlotId = rt.id;
      els.vpWrap.focus();
      const mode = e.button === 1 ? 'pan' : (e.button === 2 ? 'dolly' : 'orbit');
      vpDrag = { mode, x: e.clientX, y: e.clientY };
      els.vpWrap.setPointerCapture(e.pointerId);
    });
    els.vpWrap.addEventListener('pointermove', (e) => {
      if (!vpDrag) return;
      const dx = e.clientX - vpDrag.x;
      const dy = e.clientY - vpDrag.y;
      vpDrag.x = e.clientX;
      vpDrag.y = e.clientY;
      const sc = viewport3d.getOrCreateScene(rt.id);
      if (vpDrag.mode === 'orbit') {
        sc.cam.yaw -= dx * 0.008;
        sc.cam.pitch = Math.max(-1.1, Math.min(1.25, sc.cam.pitch + dy * 0.007));
      } else if (vpDrag.mode === 'pan') {
        const scale = sc.cam.dist * 0.0018;
        const rightX = Math.cos(sc.cam.yaw);
        const rightZ = -Math.sin(sc.cam.yaw);
        sc.cam.target.x -= dx * scale * rightX;
        sc.cam.target.z -= dx * scale * rightZ;
        sc.cam.target.y += dy * scale;
      } else if (vpDrag.mode === 'dolly') {
        sc.cam.dist = Math.max(0.4, Math.min(25, sc.cam.dist * Math.exp(dy * 0.006)));
      }
      sc.markDirty();
    });
    els.vpWrap.addEventListener('pointerup', () => { vpDrag = null; });
    els.vpWrap.addEventListener('wheel', (e) => {
      e.preventDefault();
      const sc = viewport3d.getOrCreateScene(rt.id);
      sc.cam.dist = Math.max(0.4, Math.min(25, sc.cam.dist * (e.deltaY > 0 ? 1.12 : 0.89)));
      sc.markDirty();
    }, { passive: false });

    els.vpWrap.querySelectorAll('[data-ov]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const key = btn.dataset.ov;
        const sc = viewport3d.getOrCreateScene(rt.id);
        sc.overlays[key] = !sc.overlays[key];
        btn.classList.toggle('on', sc.overlays[key]);
        sc.markDirty();
      });
    });
    els.vpWrap.querySelector('[data-cam-act="track"]')?.addEventListener('click', (e) => {
      const sc = viewport3d.getOrCreateScene(rt.id);
      sc.cam.tracking = !sc.cam.tracking;
      e.currentTarget.classList.toggle('on', sc.cam.tracking);
      sc.markDirty();
    });
    els.vpWrap.querySelector('[data-cam-act="fit"]')?.addEventListener('click', () => {
      const sc = viewport3d.getOrCreateScene(rt.id);
      sc.zoomToAabb();
      sc.markDirty();
    });

    // Panel Tabs
    els.panelTabs.addEventListener('click', (e) => {
      const btn = e.target.closest('[data-tab]');
      if (!btn) return;
      state.activeSlotId = rt.id;
      switchSlotTab(rt, btn.dataset.tab);
    });

    // Graph toolbar actions
    els.paneGraph.addEventListener('click', (e) => {
      const btn = e.target.closest('[data-gact]');
      if (!btn) return;
      const act = btn.dataset.gact;
      if (act === 'mode-graph') {
        rt.graphEditor.setMode('graph');
        els.paneGraph.querySelector('[data-gact="mode-graph"]').classList.add('active');
        els.paneGraph.querySelector('[data-gact="mode-flow"]').classList.remove('active');
      } else if (act === 'mode-flow') {
        rt.graphEditor.setMode('flow');
        els.paneGraph.querySelector('[data-gact="mode-flow"]').classList.add('active');
        els.paneGraph.querySelector('[data-gact="mode-graph"]').classList.remove('active');
      } else if (act === 'organize') {
        rt.graphEditor.organizeLayout();
      } else if (act === 'fit') {
        rt.graphEditor.zoomExtents(false);
      } else if (act === 'undo') {
        rt.graphEditor.undo();
      } else if (act === 'redo') {
        rt.graphEditor.redo();
      }
    });

    // Timeline toolbar actions
    els.paneTimeline.addEventListener('click', (e) => {
      const btn = e.target.closest('[data-tact]');
      if (!btn) return;
      const act = btn.dataset.tact;
      if (act === 'play') togglePlayPause(rt);
      else if (act === 'reset') resetSimulation(rt);
      else if (act === 'record') toggleRecordMovie(rt);
      else if (act === 'prev') stepFrame(rt, -1);
      else if (act === 'next') stepFrame(rt, 1);
      else if (act === 'export') exportTakeJson(rt);
    });
    els.paneTimeline.querySelector('[data-tact="speed"]')?.addEventListener('change', (e) => {
      rt.playbackSpeed = Number(e.target.value) || 1.0;
    });
    els.timelineFilters.addEventListener('change', (e) => {
      const cb = e.target.closest('[data-tflt]');
      if (cb) rt.timelinePanel.setFilter(cb.dataset.tflt, cb.checked);
    });
  }

  function switchSlotTab(rt, tabName) {
    rt.activeTab = tabName;
    const els = rt.dom;
    els.panelTabs.querySelectorAll('.panel-tab').forEach((b) => {
      b.classList.toggle('active', b.dataset.tab === tabName);
    });
    els.paneGraph.hidden = tabName !== 'graph';
    els.paneTimeline.hidden = tabName !== 'timeline';
    els.paneDynamic.hidden = tabName === 'graph' || tabName === 'timeline';

    if (tabName === 'graph') {
      els.paneGraph.style.display = 'flex';
      requestAnimationFrame(() => rt.graphEditor.render());
    } else if (tabName === 'timeline') {
      els.paneTimeline.style.display = 'flex';
      requestAnimationFrame(() => {
        const frames = rt.pieConnected ? (rt.pieTimelineFrames || []) : rt.ring.getSummarySlice(240);
        const evs = rt.pieConnected ? (rt.pieUserEvents || []) : rt.userEvents;
        rt.timelinePanel.setData({
          frames,
          userEvents: evs,
          cursorIndex: rt.movieLoaded ? rt.movieCursor : Math.max(0, frames.length - 1),
        });
      });
    } else {
      renderSlotDynamic(rt);
    }
  }

  async function triggerSlotEvent(rt, eventName, targetStateId = '') {
    if (!eventName) return;
    rt.userEvents.push({ frame: Math.max(0, rt.ring.count - 1), name: eventName });
    if (rt.userEvents.length > 60) rt.userEvents.shift();

    if (rt.pieConnected) {
      const sent = transport.sendWsCommand({ cmd: 'raise_event', slotId: rt.id, event: eventName });
      if (!sent) await transport.postJson('/api/event', { slotId: rt.id, event: eventName });
      setStatus(`PIE 이벤트 발송 (${rt.id}): ${eventName}`);
    } else {
      const prev = rt.fsm.state;
      rt.fsm.raiseEvent(eventName);
      rt.fsm.step(1 / 60);
      if (rt.fsm.state === prev && targetStateId && rt.graph?.nodes?.[targetStateId]) {
        rt.fsm.raiseEvent(`Play${targetStateId}`);
        rt.fsm.step(1 / 60);
      }
      const sc = viewport3d.getOrCreateScene(rt.id);
      const clipName = rt.bindings[rt.fsm.state] || rt.fsm.state;
      sc.playClip(clipName, rt.fsm.lastBlend || 0.15, true, rt.playbackSpeed);
      setStatus(`Standalone 전이 (${rt.id}): ${prev} → ${rt.fsm.state} (${eventName})`);
    }
    rt.graphEditor?.setData({ graph: rt.graph, bindings: rt.bindings, activeState: rt.fsm.state, lastWinner: rt.fsm.lastWinner });
    renderSlotHead(rt);
    if (rt.activeTab !== 'graph' && rt.activeTab !== 'timeline') renderSlotDynamic(rt);
  }

  async function setSlotVariable(rt, varId, value, type) {
    const coerced = coerceVarValue(value, type);
    if (rt.pieConnected) {
      await transport.postJson('/api/variable', { slotId: rt.id, id: varId, value: coerced, type });
    } else {
      rt.fsm.setVariable(varId, coerced);
      if (rt.graph.variables?.[varId]) rt.graph.variables[varId].value = coerced;
    }
    setStatus(`변수 변경 (${rt.id}): ${varId} = ${coerced}`);
  }

  function togglePlayPause(rt) {
    if (rt.movieLoaded) {
      rt.playing = !rt.playing;
    } else {
      rt.playing = !rt.playing;
    }
    updateTimelineToolbar(rt);
    setStatus(`${rt.label}: ${rt.playing ? '재생 중' : '일시정지'}`);
  }

  function resetSimulation(rt) {
    rt.movieLoaded = false;
    rt.recording = false;
    rt.playing = true;
    rt.fsm.reset();
    rt.ring.clear();
    rt.userEvents = [];
    const sc = viewport3d.getOrCreateScene(rt.id);
    sc.playClip(rt.bindings[rt.fsm.state] || rt.fsm.state, 0, true, rt.playbackSpeed);
    updateTimelineToolbar(rt);
    renderSlotHead(rt);
    setStatus(`${rt.label}: 루트 상태머신 리셋 (${rt.fsm.state})`);
  }

  async function toggleRecordMovie(rt) {
    if (rt.pieConnected) {
      await transport.postJson('/api/record', { slotId: rt.id });
      transport.pollNow();
      return;
    }
    if (rt.movieLoaded) {
      rt.movieLoaded = false;
      rt.playing = true;
      rt.ring.clear();
      setStatus(`${rt.label}: Movie 해제 → Live 복귀`);
    } else if (!rt.recording) {
      rt.ring.clear();
      rt.userEvents = [];
      rt.recording = true;
      rt.playing = true;
      setStatus(`${rt.label}: 녹화 시작 (최대 1,800프레임 TypedArray 링버퍼)`);
    } else {
      rt.recording = false;
      if (rt.ring.count > 0) {
        rt.movieLoaded = true;
        rt.playing = false;
        rt.movieCursor = rt.ring.count - 1;
        setStatus(`${rt.label}: Movie 모드 (${rt.ring.count}프레임 녹화 완료 — 타임라인 스크럽 가능)`);
      } else {
        setStatus(`${rt.label}: 녹화 중지 (0프레임)`);
      }
    }
    updateTimelineToolbar(rt);
  }

  function stepFrame(rt, delta) {
    if (!rt.ring.count) return;
    rt.playing = false;
    rt.movieCursor = Math.max(0, Math.min(rt.ring.count - 1, rt.movieCursor + delta));
    const f = rt.ring.getFrame(rt.movieCursor);
    if (f) {
      rt.lastFrameSummary = f;
      const sc = viewport3d.getOrCreateScene(rt.id);
      sc.syncOverlaysAndPose({ paused: true, stateName: f.state, movieFrame: f.global_pose ? f : null });
      rt.timelinePanel.setData({ frames: rt.ring.getSummarySlice(240), userEvents: rt.userEvents, cursorIndex: rt.movieCursor });
    }
    updateTimelineToolbar(rt);
  }

  function exportTakeJson(rt) {
    const take = rt.ring.toTakeJSON(rt.characterAsset);
    const blob = new Blob([JSON.stringify(take, null, 2)], { type: 'application/json' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `${rt.characterAsset}_Take_${take.frames.length}f.msw.json`;
    a.click();
    setStatus(`Take JSON 내보내기: ${take.frames.length}프레임`);
  }

  function updateTimelineToolbar(rt) {
    if (!rt.dom) return;
    const playBtn = rt.dom.paneTimeline.querySelector('[data-tact="play"]');
    const recBtn = rt.dom.paneTimeline.querySelector('[data-tact="record"]');
    const metaEl = rt.dom.timelineMeta;
    if (playBtn) playBtn.textContent = rt.playing ? '⏸ Pause (Space)' : '▶ Play (Space)';
    if (recBtn) {
      recBtn.textContent = rt.movieLoaded ? '■ Unload Movie' : (rt.recording ? '■ Stop → Movie' : '● Record (Shift+Space)');
      recBtn.className = `btn sm ${rt.recording ? 'rec-on' : (rt.movieLoaded ? 'active' : '')}`;
    }
    if (metaEl) {
      const modeTxt = rt.movieLoaded ? 'MOVIE' : (rt.recording ? 'REC' : 'LIVE');
      const cnt = rt.pieConnected ? (rt.pieTimelineFrames || []).length : rt.ring.count;
      metaEl.textContent = `${modeTxt} · ${cnt}f (cursor ${rt.movieCursor})`;
    }
  }

  function renderSlotHead(rt) {
    const els = rt.dom;
    if (!els) return;

    // Populate character options once
    if (state.characters.length && els.charSelect.options.length !== state.characters.length) {
      els.charSelect.innerHTML = state.characters
        .map((c) => `<option value="${c.historyFile}" ${c.historyFile === rt.characterFile ? 'selected' : ''}>${c.id} (${c.stateCount}s)</option>`)
        .join('');
    } else if (els.charSelect.value !== rt.characterFile) {
      els.charSelect.value = rt.characterFile;
    }

    const activeState = rt.pieConnected ? (rt.lastPieFrame?.state || rt.pieInstanceId) : (rt.fsm.state || 'Idle');
    const sc = viewport3d.getOrCreateScene(rt.id);
    const boneCount = rt.pieConnected ? rt.pieBones.length : sc.bones.length;
    const stateCount = Object.keys(rt.graph.nodes || {}).length;
    const headSig = `${rt.label}|${rt.dirty ? 1 : 0}|${rt.pieConnected ? 1 : 0}|${rt.pieInstanceId}|${activeState}|${boneCount}|${rt.pieFps}|${stateCount}|${rt.characterAsset}`;
    if (rt.lastHeadSig === headSig) return;
    rt.lastHeadSig = headSig;

    els.title.textContent = `${rt.label}${rt.dirty ? ' *' : ''}`;
    els.stateBadge.textContent = activeState;
    els.stateBadge.className = `slot-state-badge ${rt.pieConnected ? 'live' : ''}`;
    els.card.className = `slot-card ${rt.pieConnected ? 'live' : ''}`;

    els.hudLeft.className = `hud-chip ${rt.pieConnected ? '' : 'offline'}`;
    els.hudLeft.textContent = rt.pieConnected
      ? `PIE·LIVE · ${rt.pieInstanceId} · ${activeState}`
      : `STANDALONE WebGL2 · ${rt.characterAsset} · ${activeState}`;
    els.hudRight.className = `hud-chip ${rt.pieConnected ? '' : 'offline'}`;
    els.hudRight.textContent = rt.pieConnected
      ? `${boneCount} bones · ${rt.pieFps}Hz`
      : `${boneCount} bones · ${stateCount} states`;
  }

  function renderSlotDynamic(rt) {
    const container = rt.dom?.paneDynamic;
    if (!container || rt.activeTab === 'graph' || rt.activeTab === 'timeline') return;
    const frame = rt.pieConnected ? (rt.lastPieFrame || {}) : (rt.lastFrameSummary || rt.fsm.getFrameSummary());
    const activeState = frame.state || rt.fsm.state || '';

    if (rt.activeTab === 'scratchpad') {
      const sel = rt.selectedItem;
      if (sel?.kind === 'edge' && rt.graph.edges?.[sel.id]) {
        const e = rt.graph.edges[sel.id];
        container.innerHTML = `
          <div class="graph-toolbar">
            <strong>Transition: ${sel.id} (${e.from} → ${e.to})</strong>
            <button type="button" class="btn sm accent" id="sp-apply-${rt.id}">적용</button>
          </div>
          <div class="scratchpad-grid">
            <div class="field-box"><label>When Condition</label><input class="text-input" id="sp-when" value="${e.when || 'event'}" /></div>
            <div class="field-box"><label>Event Name</label><input class="text-input" id="sp-evname" value="${e.event_name || ''}" /></div>
            <div class="field-box"><label>Priority / Blend(s)</label><div class="btn-group"><input type="number" class="var-num" id="sp-prio" value="${e.priority ?? 0}" /><input type="number" step="0.05" class="var-num" id="sp-blend" value="${e.blend ?? 0.15}" /></div></div>
            <div class="field-box"><label>Value / Interval(s)</label><div class="btn-group"><input type="number" step="0.1" class="var-num" id="sp-val" value="${e.value ?? 0}" /><input type="number" step="0.05" class="var-num" id="sp-te" value="${e.trigger_enter ?? 0}" /></div></div>
            <div class="field-box"><label>HAS Flags</label>
              <label><input type="checkbox" id="sp-dis" ${e.disabled ? 'checked' : ''}/> disabled</label>
              <label><input type="checkbox" id="sp-unint" ${e.uninterruptible ? 'checked' : ''}/> uninterruptible</label>
              <label><input type="checkbox" id="sp-delay" ${e.delay_state_change ? 'checked' : ''}/> delay_state_change</label>
              <label><input type="checkbox" id="sp-self" ${e.allow_self ? 'checked' : ''}/> allow_self</label>
            </div>
            <div class="field-box"><label>Note (#hashtag)</label><input class="text-input" id="sp-note" value="${e.note || ''}" placeholder="#todo #blend" /></div>
          </div>
        `;
        container.querySelector(`#sp-apply-${rt.id}`)?.addEventListener('click', () => {
          rt.graphEditor.pushUndoSnapshot();
          e.when = container.querySelector('#sp-when').value.trim() || 'event';
          e.event_name = container.querySelector('#sp-evname').value.trim();
          e.priority = Math.round(Number(container.querySelector('#sp-prio').value) || 0);
          e.blend = Number(container.querySelector('#sp-blend').value) || 0.15;
          e.value = Number(container.querySelector('#sp-val').value) || 0;
          e.trigger_enter = Number(container.querySelector('#sp-te').value) || 0;
          e.disabled = container.querySelector('#sp-dis').checked;
          e.uninterruptible = container.querySelector('#sp-unint').checked;
          e.delay_state_change = container.querySelector('#sp-delay').checked;
          e.allow_self = container.querySelector('#sp-self').checked;
          e.note = container.querySelector('#sp-note').value.trim();
          rt.dirty = true;
          rt.graph.revision = (rt.graph.revision || 0) + 1;
          rt.graphEditor.render();
          renderSlotHead(rt);
          setStatus(`전이 ${sel.id} 수정됨`);
        });
      } else {
        const sid = (sel?.kind === 'node' && rt.graph.nodes?.[sel.id]) ? sel.id : (rt.graph.nodes?.[activeState] ? activeState : Object.keys(rt.graph.nodes || {})[0]);
        const nd = rt.graph.nodes?.[sid];
        if (!nd) {
          container.innerHTML = '<div class="muted">편집할 상태 또는 전이를 Graph View에서 선택하세요.</div>';
          return;
        }
        container.innerHTML = `
          <div class="graph-toolbar">
            <strong>State: ${sid}</strong>
            <div class="btn-group">
              <button type="button" class="btn sm" id="sp-set-start-${rt.id}">Start로 지정</button>
              <button type="button" class="btn sm accent" id="sp-apply-${rt.id}">적용</button>
            </div>
          </div>
          <div class="scratchpad-grid">
            <div class="field-box"><label>Display Name</label><input class="text-input" id="sp-name" value="${nd.name || sid}" /></div>
            <div class="field-box"><label>Sub-SM Group</label><input class="text-input" id="sp-group" value="${nd.group || ''}" placeholder="Locomotion / Combat..." /></div>
            <div class="field-box"><label>Bound Clip</label><input class="text-input" id="sp-clip" value="${rt.bindings[sid] || sid}" /></div>
            <div class="field-box"><label>Loop / Clip Speed</label><div class="btn-group"><label><input type="checkbox" id="sp-loop" ${nd.playback?.loop !== false ? 'checked' : ''}/> Loop</label><input type="number" step="0.05" class="var-num" id="sp-cspd" value="${nd.playback?.clip_speed ?? 1.0}" /></div></div>
            <div class="field-box"><label>Notify Enter / Exit Event</label><div class="btn-group"><input class="text-input" id="sp-ent" value="${nd.enter_event || ''}" placeholder="EnterEvent" /><input class="text-input" id="sp-ext" value="${nd.exit_event || ''}" placeholder="ExitEvent" /></div></div>
            <div class="field-box"><label>Review Note (#hashtag)</label><input class="text-input" id="sp-note" value="${nd.note || ''}" placeholder="#polish #todo" /></div>
          </div>
        `;
        container.querySelector(`#sp-set-start-${rt.id}`)?.addEventListener('click', () => {
          rt.graphEditor.pushUndoSnapshot();
          rt.graph.start = sid;
          rt.dirty = true;
          rt.graphEditor.render();
          renderSlotHead(rt);
        });
        container.querySelector(`#sp-apply-${rt.id}`)?.addEventListener('click', () => {
          rt.graphEditor.pushUndoSnapshot();
          nd.name = container.querySelector('#sp-name').value.trim() || sid;
          const grp = container.querySelector('#sp-group').value.trim();
          if (grp) nd.group = grp; else delete nd.group;
          rt.bindings[sid] = container.querySelector('#sp-clip').value.trim() || sid;
          nd.playback = { ...(nd.playback || { speed: -1, launch: 0 }), loop: container.querySelector('#sp-loop').checked, clip_speed: Number(container.querySelector('#sp-cspd').value) || 1.0 };
          nd.enter_event = container.querySelector('#sp-ent').value.trim();
          nd.exit_event = container.querySelector('#sp-ext').value.trim();
          nd.note = container.querySelector('#sp-note').value.trim();
          rt.dirty = true;
          rt.graph.revision = (rt.graph.revision || 0) + 1;
          rt.graphEditor.render();
          renderSlotHead(rt);
          setStatus(`상태 ${sid} 수정됨`);
        });
      }
      return;
    }

    if (rt.activeTab === 'events') {
      const evMap = new Map();
      for (const [eid, e] of Object.entries(rt.graph.edges || {})) {
        const name = e.event_name || (e.when === 'event' ? eid : '');
        if (name && !evMap.has(name)) evMap.set(name, { id: name, from: e.from, to: e.to });
      }
      if (rt.graph.return_prev_event) evMap.set(rt.graph.return_prev_event, { id: rt.graph.return_prev_event, from: '*', to: '(Prev)' });
      const chips = Array.from(evMap.values()).map((e) =>
        `<button type="button" class="event-chip ${e.to === activeState ? 'active-state' : ''}" data-fire-ev="${e.id}" data-target="${e.to}" title="${e.from} → ${e.to}">${e.id}</button>`
      ).join('');
      container.innerHTML = `
        <div class="event-send-row">
          <input class="text-input" id="custom-ev-${rt.id}" placeholder="커스텀 이벤트 또는 상태명 (예: Jump, PlayAttack, ReturnPrev)" />
          <button type="button" class="btn sm accent" id="custom-ev-btn-${rt.id}">Raise</button>
        </div>
        <div class="event-grid">${chips || '<span class="muted">발송 가능한 이벤트 없음</span>'}</div>
      `;
      container.querySelectorAll('[data-fire-ev]').forEach((b) => {
        b.addEventListener('click', () => triggerSlotEvent(rt, b.dataset.fireEv, b.dataset.target));
      });
      container.querySelector(`#custom-ev-btn-${rt.id}`)?.addEventListener('click', () => {
        const val = container.querySelector(`#custom-ev-${rt.id}`)?.value?.trim();
        if (val) triggerSlotEvent(rt, val);
      });
      return;
    }

    if (rt.activeTab === 'variables') {
      const vars = rt.graph.variables || {};
      const liveVars = rt.pieConnected ? (rt.lastPieFrame?.variables || {}) : rt.fsm.variables;
      const rows = Object.entries(vars).map(([vid, def]) => {
        const val = (vid in liveVars) ? liveVars[vid] : def.value;
        const vtype = def.type || (typeof val === 'boolean' ? 'bool' : (Number.isInteger(val) ? 'int' : 'float'));
        let ctrl = '';
        if (vtype === 'bool') {
          ctrl = `<label style="display:flex;align-items:center;gap:5px;cursor:pointer">
            <input type="checkbox" data-var-id="${vid}" data-var-type="bool" ${val ? 'checked' : ''} />
            <span class="var-type">${val ? 'true' : 'false'}</span>
          </label>`;
        } else if (vtype === 'int') {
          ctrl = `<input type="number" step="1" class="var-num" data-var-id="${vid}" data-var-type="int" value="${Number(val || 0)}" />`;
        } else {
          const min = def.min ?? -10;
          const max = def.max ?? Math.max(10, Math.ceil(Number(val || 0) * 2));
          ctrl = `
            <input type="range" class="var-slider" min="${min}" max="${max}" step="0.05" data-var-id="${vid}" data-var-type="float" value="${Number(val || 0)}" />
            <input type="number" step="0.1" class="var-num" data-var-id="${vid}" data-var-type="float" value="${Number(Number(val || 0).toFixed(2))}" />
          `;
        }
        return `<div class="var-row"><div class="var-meta"><div class="var-name">${def.name || vid}</div><div class="var-type">${vid} · ${vtype}</div></div><div class="var-ctrl">${ctrl}</div></div>`;
      }).join('');

      container.innerHTML = `
        <div class="var-add-row">
          <input class="text-input" id="new-var-id-${rt.id}" placeholder="새 변수 ID" />
          <select class="slot-select sm" id="new-var-type-${rt.id}"><option value="float">float</option><option value="int">int</option><option value="bool">bool</option></select>
          <input class="var-num" id="new-var-val-${rt.id}" value="1.0" />
          <button type="button" class="btn sm accent" id="add-var-btn-${rt.id}">+ Add</button>
        </div>
        <div class="var-list">${rows || '<span class="muted">정의된 변수가 없습니다.</span>'}</div>
      `;
      container.querySelectorAll('[data-var-id]').forEach((inp) => {
        inp.addEventListener('change', (e) => {
          const id = e.target.dataset.varId;
          const t = e.target.dataset.varType;
          const v = t === 'bool' ? e.target.checked : Number(e.target.value);
          setSlotVariable(rt, id, v, t);
          renderSlotDynamic(rt);
        });
      });
      container.querySelector(`#add-var-btn-${rt.id}`)?.addEventListener('click', () => {
        const id = container.querySelector(`#new-var-id-${rt.id}`).value.trim();
        const type = container.querySelector(`#new-var-type-${rt.id}`).value;
        const raw = container.querySelector(`#new-var-val-${rt.id}`).value;
        if (!id) return;
        const val = type === 'bool' ? (raw === 'true' || raw === '1') : coerceVarValue(raw, type);
        rt.graph.variables = rt.graph.variables || {};
        rt.graph.variables[id] = { id, name: id, type, value: val };
        rt.fsm.setVariable(id, val);
        rt.dirty = true;
        renderSlotDynamic(rt);
      });
      return;
    }

    if (rt.activeTab === 'active') {
      const nd = rt.graph.nodes?.[activeState] || {};
      const clipName = rt.bindings[activeState] || frame.clip || activeState;
      const items = [
        { type: 'StateMachine', name: rt.characterAsset, weight: '1.00', color: HAT_COLORS.sm },
        { type: 'State', name: activeState || '—', weight: '1.00', color: HAT_COLORS.state },
        ...(nd.blend ? [{ type: `Blend (${nd.blend.mode})`, name: (nd.blend.clips || []).join(', '), weight: '1.00', color: HAT_COLORS.blend }] : []),
        ...(nd.layer ? [{ type: 'Layer', name: `${nd.layer.clip} @ ${nd.layer.bone}`, weight: Number(nd.layer.weight).toFixed(2), color: HAT_COLORS.blend }] : []),
        { type: 'Clip', name: clipName, weight: '1.00', color: HAT_COLORS.clip },
        ...(rt.graph.rig ? [{ type: 'PoseModifier', name: `TwoBoneIK (${rt.graph.rig.left}/${rt.graph.rig.right})`, weight: Number(rt.graph.rig.weight || 0.85).toFixed(2), color: HAT_COLORS.mod }] : []),
      ];
      container.innerHTML = `<div class="active-tree">${items.map((it) => `
        <div class="active-node-row" style="border-left-color:${it.color}">
          <span><span class="hat-pill" style="background:${it.color}">${it.type}</span> ${it.name}</span>
          <span class="muted">w=${it.weight}</span>
        </div>
      `).join('')}</div>`;
      return;
    }

    if (rt.activeTab === 'internal') {
      const snap = rt.snapshot;
      const sc = viewport3d.getOrCreateScene(rt.id);
      container.innerHTML = `
        <div class="graph-toolbar">
          <div class="btn-group">
            <button type="button" class="btn sm accent" id="btn-snap-${rt.id}">Snapshot</button>
            <button type="button" class="btn sm ${snap ? 'active' : ''}" id="btn-rest-${rt.id}" ${snap ? '' : 'disabled'}>Restore ${snap ? `(${snap.state})` : ''}</button>
          </div>
          <span class="muted" style="font-size:10.5px">HAS Internal State</span>
        </div>
        <table class="kv-table">
          <tr><td>Source Mode</td><td>${rt.pieConnected ? `PIE LIVE · ${rt.pieInstanceId} (${rt.pieHost}:${rt.piePort})` : `Standalone WebGL2 (${rt.characterFile})`}</td></tr>
          <tr><td>Active State</td><td style="color:var(--emerald);font-weight:700">${activeState || '—'}</td></tr>
          <tr><td>Previous State</td><td>${frame.previous_state || '—'}</td></tr>
          <tr><td>Bound Clip / GLB</td><td>${frame.clip || '—'} / ${sc.activeClipName || 'Procedural'} (${Number(frame.state_time || 0).toFixed(2)}s)</td></tr>
          <tr><td>Winner Transition</td><td>${frame.winner || '—'}</td></tr>
          <tr><td>Tick / Revision</td><td>${frame.tick || 0} / rev.${rt.graph.revision || 0}</td></tr>
        </table>
        <div class="log-box">${(rt.logs || []).join('\n') || 'Standalone WebGL2 + HAS FSM 정상 구동 중'}</div>
      `;
      container.querySelector(`#btn-snap-${rt.id}`)?.addEventListener('click', async () => {
        if (rt.pieConnected) {
          await transport.postJson('/api/snapshot', { slotId: rt.id });
        } else {
          rt.snapshot = rt.fsm.getInternalState();
          setStatus(`Snapshot 캡처 완료: ${rt.snapshot.state} @ ${rt.snapshot.state_time.toFixed(2)}s`);
          renderSlotDynamic(rt);
        }
      });
      container.querySelector(`#btn-rest-${rt.id}`)?.addEventListener('click', async () => {
        if (rt.pieConnected) {
          await transport.postJson('/api/restore', { slotId: rt.id });
        } else if (rt.snapshot) {
          rt.fsm.restoreInternalState(rt.snapshot);
          const sc2 = viewport3d.getOrCreateScene(rt.id);
          sc2.playClip(rt.bindings[rt.fsm.state] || rt.fsm.state, 0.05, true, rt.playbackSpeed);
          rt.graphEditor?.setData({ graph: rt.graph, bindings: rt.bindings, activeState: rt.fsm.state, lastWinner: rt.fsm.lastWinner });
          renderSlotHead(rt);
          renderSlotDynamic(rt);
          setStatus(`Snapshot 복원됨: ${rt.fsm.state}`);
        }
      });
      return;
    }

    if (rt.activeTab === 'reviews') {
      const revs = extractReviews(rt.graph);
      container.innerHTML = revs.length
        ? revs.map((r) => `<div class="diag-item" data-jump="${r.target}"><span><span class="badge ok">${r.tag}</span> <b>${r.target}</b> · ${r.text}</span><button class="btn sm">이동</button></div>`).join('')
        : '<div class="muted">노드/전이 Note에 #todo, #polish 같은 해시태그를 추가하면 여기에 자동 수집됩니다.</div>';
      container.querySelectorAll('[data-jump]').forEach((el) => {
        el.addEventListener('click', () => {
          switchSlotTab(rt, 'graph');
          rt.graphEditor.focusNode(el.dataset.jump);
        });
      });
      return;
    }

    if (rt.activeTab === 'diagnostics') {
      const sc = viewport3d.getOrCreateScene(rt.id);
      const res = validateGraph(rt.graph, new Set(sc.clipNames), rt.bindings);
      state.diagnostics = res;
      const errHtml = res.errors.map((e) => `<div class="diag-item err"><span>❌ <b>${e.code}</b>: ${e.message}</span></div>`).join('');
      const warnHtml = res.warnings.map((w) => `<div class="diag-item warn"><span>⚠ <b>${w.code}</b>: ${w.message}</span>${w.target ? `<button class="btn sm" data-jump="${w.target}">포커스</button>` : ''}</div>`).join('');
      container.innerHTML = `
        <div class="graph-toolbar">
          <strong>Rebuild 진단: Errors ${res.errors.length} / Warnings ${res.warnings.length}</strong>
          <button type="button" class="btn sm accent" id="recheck-${rt.id}">재검사 (Ctrl+E)</button>
        </div>
        ${errHtml || warnHtml ? (errHtml + warnHtml) : '<div class="diag-item">✅ 모든 상태·전이·클립 바인딩이 정상입니다.</div>'}
      `;
      container.querySelector(`#recheck-${rt.id}`)?.addEventListener('click', () => renderSlotDynamic(rt));
      container.querySelectorAll('[data-jump]').forEach((b) => {
        b.addEventListener('click', () => {
          switchSlotTab(rt, 'graph');
          rt.graphEditor.focusNode(b.dataset.jump);
        });
      });
    }
  }

  function handleBinaryPose(poseFrame) {
    for (const rt of slotsMap.values()) {
      if (!rt.pieConnected) continue;
      if (rt.pieInstanceHash && poseFrame.instanceHash && rt.pieInstanceHash !== poseFrame.instanceHash) continue;
      if (poseFrame.global_pose && poseFrame.global_pose.length >= 3) {
        const len = Math.min(rt.piePoseBuffer.length, poseFrame.global_pose.length);
        rt.piePoseBuffer.set(poseFrame.global_pose.subarray(0, len));
        rt.piePoseCount = Math.floor(len / 3);
        rt.hasPiePose = true;
        rt.piePoseSeq++;
      }
      rt.lastPieFrame = {
        ...(rt.lastPieFrame || {}),
        tick: poseFrame.tick,
        state: poseFrame.state,
        position: [...poseFrame.position],
        yaw: poseFrame.yaw,
      };
    }
  }

  function handleServerEvent(evType, d) {
    if (evType === 'lock_auto_released') {
      setStatus(`유휴 자동 잠금 해제 (${d.file}): ${d.previous_owner_name || d.previous_owner_id}`);
      transport.pollNow();
    } else if (evType === 'lock_stolen') {
      setStatus(`잠금 강제 탈취 알림 (${d.file}): ${d.new_owner_name} (token=${d.fencing_token})`);
      transport.pollNow();
    } else if (evType === 'doc_saved') {
      setStatus(`문서 저장 완료: ${d.file} (steps=${d.steps})`);
    }
  }

  function handleServerState(data) {
    if (!data) return;
    state.serverData = data;
    if (Array.isArray(data.characters)) state.characters = data.characters;
    if (Array.isArray(data.files) && data.files.length) state.files = data.files;

    const serverSlots = data.slots || [];
    for (const sm of serverSlots) {
      let rt = slotsMap.get(sm.id);
      if (!rt) {
        rt = createSlotRuntime(sm);
        ensureSlotDom(rt);
        if (!sm.connected) {
          loadCharacterDocForSlot(rt, rt.characterFile, true);
        } else if (sm.graph?.nodes && Object.keys(sm.graph.nodes).length > 0) {
          rt.graph = sm.graph;
          rt.bindings = sm.bindings || rt.bindings;
          rt.graphEditor?.setData({ graph: rt.graph, bindings: rt.bindings, activeState: sm.lastFrame?.state || rt.graph.start, lastWinner: sm.lastFrame?.winner || '' });
          rt.graphEditor?.zoomExtents(false);
        }
      }
      const wasConnected = rt.pieConnected;
      const prevInstance = rt.pieInstanceId;
      rt.pieConnected = Boolean(sm.connected);
      rt.pieInstanceId = sm.subscribedId || '';
      rt.pieInstanceHash = sm.instanceHash || (rt.pieInstanceId ? hashInstanceId(rt.pieInstanceId) : 0);
      rt.pieHost = sm.host || '127.0.0.1';
      rt.piePort = sm.port || 0;
      rt.pieFps = sm.fps || 0;
      if (Array.isArray(sm.bones)) rt.pieBones = sm.bones;
      if (Array.isArray(sm.boneParents)) rt.pieBoneParents = sm.boneParents;
      rt.recording = rt.pieConnected ? Boolean(sm.recording) : rt.recording;
      rt.movieLoaded = rt.pieConnected ? Boolean(sm.movieLoaded) : rt.movieLoaded;
      if (rt.pieConnected && Array.isArray(sm.timelineFrames)) rt.pieTimelineFrames = sm.timelineFrames;
      if (rt.pieConnected && Array.isArray(sm.userEvents)) rt.pieUserEvents = sm.userEvents;

      // Sync PIE graph when newly connected or switched instance so Graph View reflects live actor
      if (rt.pieConnected && (!wasConnected || prevInstance !== rt.pieInstanceId)) {
        rt.docLoadNonce++;
        rt.hasPiePose = false;
        rt.piePoseCount = 0;
        rt.piePoseSeq++;
        const sc = viewport3d.getOrCreateScene(rt.id);
        sc._framedLiveMode = false;
        sc.markDirty();
        if (sm.graph?.nodes && Object.keys(sm.graph.nodes).length > 0) {
          rt.graph = sm.graph;
          rt.bindings = sm.bindings || rt.bindings;
          rt.graphEditor?.setData({ graph: rt.graph, bindings: rt.bindings, activeState: sm.lastFrame?.state || rt.graph.start, lastWinner: sm.lastFrame?.winner || '' });
          rt.graphEditor?.zoomExtents(false);
        }
      } else if (!rt.pieConnected && wasConnected) {
        rt.hasPiePose = false;
        rt.piePoseCount = 0;
        rt.piePoseSeq++;
        rt.lastPieFrame = null;
        loadCharacterDocForSlot(rt, rt.characterFile, true);
      }

      if (sm.lastFrame) {
        // Never overwrite per-slot Binary v2 piePoseBuffer with compact SSE summary missing global_pose
        if (rt.pieConnected && Array.isArray(sm.lastFrame.global_pose) && sm.lastFrame.global_pose.length >= 3 && !rt.hasPiePose) {
          const len = Math.min(rt.piePoseBuffer.length, sm.lastFrame.global_pose.length);
          for (let i = 0; i < len; i++) rt.piePoseBuffer[i] = Number(sm.lastFrame.global_pose[i]) || 0;
          rt.piePoseCount = Math.floor(len / 3);
          rt.hasPiePose = true;
          rt.piePoseSeq++;
        }
        const { global_pose: _gp, pose: _lp, ...metaOnly } = sm.lastFrame;
        rt.lastPieFrame = { ...(rt.lastPieFrame || {}), ...metaOnly };
      }
      if (sm.logs) rt.logs = sm.logs;

      if (rt.dom) {
        const opts = ['<option value="">PIE: (Standalone WebGL2)</option>'];
        for (const it of (data.instances || [])) {
          const val = `${it.host}|${it.port}|${it.id}`;
          const sel = sm.connected && sm.port === it.port && sm.subscribedId === it.id ? 'selected' : '';
          opts.push(`<option value="${val}" ${sel}>${it.id} (${it.state || '—'}) @:${it.port}</option>`);
        }
        const sig = opts.join('');
        if (rt.dom.pieSelect.dataset.sig !== sig) {
          rt.dom.pieSelect.innerHTML = sig;
          rt.dom.pieSelect.dataset.sig = sig;
        }
        rt.dom.autoBtn.className = `btn sm ${sm.autoAttach ? 'active' : ''}`;
        rt.dom.autoBtn.textContent = sm.autoAttach ? 'Auto ✓' : 'Auto';
        rt.dom.detachBtn.hidden = !sm.connected;
      }
      renderSlotHead(rt);
    }

    // Remove closed slots
    const validIds = new Set(serverSlots.map((s) => s.id));
    for (const id of Array.from(slotsMap.keys())) {
      if (!validIds.has(id)) {
        const rt = slotsMap.get(id);
        rt.dom?.card.remove();
        viewport3d.removeScene(id);
        slotsMap.delete(id);
      }
    }

    if (serverSlots.length && !slotsMap.has(state.activeSlotId)) {
      state.activeSlotId = serverSlots[0].id;
    }

    // Visibility per mode
    const nextClass = `slots-container ${state.viewMode === 'split' ? 'mode-split' : 'mode-single'}`;
    if (slotsContainer.className !== nextClass) slotsContainer.className = nextClass;
    for (const rt of slotsMap.values()) {
      ensureSlotDom(rt);
      const shouldHide = state.viewMode === 'single' && rt.id !== state.activeSlotId;
      if (rt.dom.card.hidden !== shouldHide) {
        rt.dom.card.hidden = shouldHide;
        viewport3d.markAllDirty();
      }
    }
    if (state.lastViewMode !== state.viewMode || state.lastSlotCount !== slotsMap.size) {
      state.lastViewMode = state.viewMode;
      state.lastSlotCount = slotsMap.size;
      viewport3d.markAllDirty();
    }

    // Topbar PIE pill
    const pill = document.getElementById('global-pie-pill');
    const pillLabel = document.getElementById('global-pie-label');
    const instCount = (data.instances || []).length;
    const liveSlots = serverSlots.filter((s) => s.connected).length;
    if (instCount > 0 || liveSlots > 0) {
      pill.className = 'pie-pill online';
      pillLabel.textContent = `PIE LIVE · ${instCount} inst / ${liveSlots} linked`;
    } else {
      pill.className = 'pie-pill offline';
      pillLabel.textContent = 'STANDALONE WebGL2 (PIE 대기)';
    }

    // Slot Tabs Bar
    const tabsBar = document.getElementById('slot-tabs-bar');
    const tabsSig = `${state.viewMode}|${state.activeSlotId}|${serverSlots.map((s) => {
      const rt = slotsMap.get(s.id);
      const subLbl = s.connected ? ` · ${s.subscribedId}` : ` · ${rt?.characterAsset || 'Hero'}`;
      return `${s.id}:${s.label}:${s.connected ? 1 : 0}:${subLbl}`;
    }).join(',')}`;
    if (tabsBar && tabsBar.dataset.sig !== tabsSig) {
      tabsBar.dataset.sig = tabsSig;
      tabsBar.innerHTML = serverSlots.map((s) => {
        const act = state.viewMode === 'single' && s.id === state.activeSlotId ? 'active' : '';
        const rt = slotsMap.get(s.id);
        const subLbl = s.connected ? ` · ${s.subscribedId}` : ` · ${rt?.characterAsset || 'Hero'}`;
        const closeBtn = serverSlots.length > 1 ? `<span class="tab-close" data-remove-slot="${s.id}" title="슬롯 닫기">✕</span>` : '';
        return `<button type="button" class="slot-tab ${act} ${s.connected ? 'live' : ''}" data-select-slot="${s.id}"><span class="tab-dot"></span><span>${s.label}${subLbl}</span>${closeBtn}</button>`;
      }).join('');
    }

    renderLockBar(data);
    renderQaDrawer(data);
  }

  function renderQaDrawer(data) {
    const qaBadge = document.getElementById('qa-summary-badge');
    const qaStatus = document.getElementById('qa-status-text');
    const qaConsole = document.getElementById('qa-console');
    if (data.testRun?.running) {
      qaBadge.className = 'badge warn';
      qaBadge.textContent = 'Running...';
      qaStatus.textContent = '회귀 스위트 실행 중...';
      qaConsole.hidden = false;
      qaConsole.textContent = data.testRun.output || '';
    } else if (data.testRun?.summary) {
      const s = data.testRun.summary;
      const ms = (s.suites || []).filter((x) => String(x.suite || '').startsWith('motion_studio_'));
      const passed = ms.filter((x) => x.status === 'PASS').length;
      const total = ms.length || (s.suites || []).length;
      const ok = ms.length ? passed === ms.length : Boolean(s.passed);
      qaBadge.className = `badge ${ok ? 'ok' : 'warn'}`;
      qaBadge.textContent = `${passed}/${total} PASS`;
      qaStatus.textContent = `최근 검증: ${s.timestamp || '완료'}`;
    }
    const strip = document.getElementById('evidence-strip');
    if (strip && Array.isArray(data.evidence)) {
      const evList = data.evidence;
      if (strip.dataset.count !== String(evList.length)) {
        strip.dataset.count = String(evList.length);
        strip.innerHTML = evList.map((ev) => `
          <div class="evidence-card" data-ev-url="${ev.url}" data-ev-title="${ev.title}">
            <img src="${ev.url}" alt="${ev.title}" loading="lazy" />
            <div class="cap">${ev.title}</div>
          </div>
        `).join('');
      }
    }
  }

  function renderLockBar(data) {
    if (!data) return;
    const files = (Array.isArray(data.files) && data.files.length ? data.files : state.files) || ['Hero.json', 'RallyPlayer.json'];
    if (!files.includes(state.selectedFile) && files.length) state.selectedFile = files[0];
    const fileSel = document.getElementById('lock-file-select');
    if (fileSel && fileSel.options.length !== files.length) {
      fileSel.innerHTML = files.map((f) => `<option value="${f}" ${f === state.selectedFile ? 'selected' : ''}>${f}</option>`).join('');
    } else if (fileSel && fileSel.value !== state.selectedFile) {
      fileSel.value = state.selectedFile;
    }

    const summary = (data.locks || []).find((l) => l.file === state.selectedFile) || { locked: false, lock: null, pendingRequest: null };
    const lock = summary.lock;
    const isLocked = Boolean(summary.locked && lock);
    const isMine = isLocked && lock.owner_id === studioClientId;

    const pill = document.getElementById('lock-status-pill');
    if (pill) {
      if (isMine) {
        let remTxt = '';
        if (summary.idle_remaining_ms >= 0) {
          const s = Math.ceil(summary.idle_remaining_ms / 1000);
          remTxt = ` · ${String(Math.floor(s / 60)).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`;
        }
        pill.className = 'badge ok';
        pill.textContent = `🔒 WRITER (token=${lock.fencing_token})${remTxt}`;
      } else if (isLocked) {
        pill.className = 'badge warn';
        pill.textContent = `🔒 RO · ${lock.owner_name || lock.owner_id}`;
      } else {
        pill.className = 'badge';
        pill.textContent = '🔓 UNLOCKED';
      }
    }

    document.getElementById('btn-lock-acquire').hidden = isLocked;
    document.getElementById('btn-lock-extend').hidden = !isMine;
    document.getElementById('btn-lock-release').hidden = !isMine;
    document.getElementById('btn-lock-request').hidden = !isLocked || isMine;
    document.getElementById('btn-lock-steal').hidden = !isLocked || isMine;

    const banner = document.getElementById('collab-lock-banner');
    const bannerMsg = document.getElementById('collab-banner-msg');
    if (banner && bannerMsg) {
      if (isMine && summary.pendingRequest) {
        state.pendingBannerReq = summary.pendingRequest;
        bannerMsg.textContent = `${summary.pendingRequest.requester_name}님이 '${state.selectedFile}' 잠금 해제를 요청했습니다.`;
        banner.hidden = false;
      } else if (state.pendingBannerReq && (!isMine || !summary.pendingRequest)) {
        state.pendingBannerReq = null;
        banner.hidden = true;
      }
    }
    updateTransportBadge({ mode: transport.mode, throttled: transport.throttled, kbps: transport.kbps });
  }

  async function saveActiveDocument() {
    const rt = slotsMap.get(state.activeSlotId) || slotsMap.values().next().value;
    if (!rt) return;
    const summary = (state.serverData?.locks || []).find((l) => l.file === rt.characterFile);
    const fencingToken = summary?.lock?.owner_id === studioClientId ? summary.lock.fencing_token : undefined;
    const out = await transport.postJson('/api/doc/save', {
      file: rt.characterFile,
      graph: rt.graph,
      bindings: rt.bindings,
      ownerId: studioClientId,
      fencingToken,
      expectedSha256: rt.docSha256 || undefined,
    });
    if (out.ok) {
      rt.dirty = false;
      rt.docSha256 = out.sha256;
      renderSlotHead(rt);
      setStatus(`저장 성공 (${rt.characterFile}): sha256=${out.sha256.slice(0, 10)}...`);
    } else {
      setStatus(`저장 차단 (${out.error_code}): 잠금을 획득하거나 문서를 새로고침하세요.`);
    }
    transport.pollNow();
  }

  // Global Topbar & Modal Handlers
  document.getElementById('layout-preset-select')?.addEventListener('change', (e) => {
    state.layoutPreset = e.target.value;
    document.getElementById('app').dataset.layout = state.layoutPreset;
    const active = slotsMap.get(state.activeSlotId);
    if (active) {
      if (state.layoutPreset === 'Movie') switchSlotTab(active, 'timeline');
      else if (state.layoutPreset === 'Graph Editing') switchSlotTab(active, 'graph');
      else if (state.layoutPreset === 'Debug') switchSlotTab(active, 'internal');
    }
    requestAnimationFrame(() => {
      viewport3d.markAllDirty();
      for (const rt of slotsMap.values()) {
        rt.graphEditor?.render();
        rt.timelinePanel?.render();
      }
    });
  });

  document.getElementById('btn-mode-tabs')?.addEventListener('click', () => {
    state.viewMode = 'single';
    document.getElementById('btn-mode-tabs').classList.add('active');
    document.getElementById('btn-mode-split').classList.remove('active');
    handleServerState(state.serverData);
  });

  document.getElementById('btn-mode-split')?.addEventListener('click', () => {
    state.viewMode = 'split';
    document.getElementById('btn-mode-split').classList.add('active');
    document.getElementById('btn-mode-tabs').classList.remove('active');
    handleServerState(state.serverData);
  });

  document.getElementById('btn-add-slot')?.addEventListener('click', async () => {
    const res = await transport.postJson('/api/slot/create', { characterFile: 'Ninja.json' });
    if (res.slot?.id) state.activeSlotId = res.slot.id;
    await transport.pollNow();
  });

  document.getElementById('btn-save-doc')?.addEventListener('click', saveActiveDocument);
  document.getElementById('btn-rebuild-graph')?.addEventListener('click', () => {
    const rt = slotsMap.get(state.activeSlotId);
    if (rt) switchSlotTab(rt, 'diagnostics');
  });
  document.getElementById('btn-find-graph')?.addEventListener('click', () => {
    document.getElementById('find-modal').hidden = false;
    document.getElementById('find-query-input').focus();
  });
  document.getElementById('btn-shortcuts')?.addEventListener('click', () => {
    document.getElementById('shortcuts-modal').hidden = false;
  });

  document.getElementById('shortcuts-close')?.addEventListener('click', () => { document.getElementById('shortcuts-modal').hidden = true; });
  document.getElementById('find-close')?.addEventListener('click', () => { document.getElementById('find-modal').hidden = true; });
  document.getElementById('find-run-btn')?.addEventListener('click', runFind);
  document.getElementById('find-query-input')?.addEventListener('input', runFind);

  function runFind() {
    const rt = slotsMap.get(state.activeSlotId);
    const list = document.getElementById('find-results-list');
    if (!rt || !list) return;
    const q = document.getElementById('find-query-input').value;
    const hits = findInGraph(rt.graph, q);
    list.innerHTML = hits.length
      ? hits.map((h) => `<div class="diag-item" data-find-kind="${h.kind}" data-find-id="${h.id}"><span><span class="badge ok">${h.kind}</span> <b>${h.label}</b> · <span class="muted">${h.sub}</span></span><button class="btn sm">선택</button></div>`).join('')
      : '<div class="muted">검색 결과 없음</div>';
    list.querySelectorAll('[data-find-id]').forEach((row) => {
      row.addEventListener('click', () => {
        document.getElementById('find-modal').hidden = true;
        if (row.dataset.findKind === 'State') {
          switchSlotTab(rt, 'graph');
          rt.graphEditor.focusNode(row.dataset.findId);
        } else if (row.dataset.findKind === 'Variable') {
          switchSlotTab(rt, 'variables');
        }
      });
    });
  }

  // Slot tabs bar & launch buttons & evidence lightbox
  document.getElementById('slot-tabs-bar')?.addEventListener('click', async (e) => {
    const rem = e.target.closest('[data-remove-slot]');
    if (rem) {
      e.stopPropagation();
      await transport.postJson('/api/slot/remove', { slotId: rem.dataset.removeSlot });
      await transport.pollNow();
      return;
    }
    const sel = e.target.closest('[data-select-slot]');
    if (sel) {
      state.activeSlotId = sel.dataset.selectSlot;
      const rt = slotsMap.get(state.activeSlotId);
      if (rt) {
        state.selectedFile = rt.characterFile;
      }
      handleServerState(state.serverData);
    }
  });

  document.querySelectorAll('[data-launch]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const action = btn.dataset.launch;
      const out = await transport.postJson('/api/launch', { action });
      setStatus(out.ok ? `실행 시작: ${out.label || action}` : `실행 실패: ${out.error}`);
      transport.pollNow();
    });
  });

  document.getElementById('qa-drawer-toggle')?.addEventListener('click', () => {
    document.getElementById('qa-drawer').classList.toggle('collapsed');
  });
  document.getElementById('btn-run-tests-2')?.addEventListener('click', async () => {
    await transport.postJson('/api/launch', { action: 'run_tests' });
    transport.pollNow();
  });
  document.getElementById('evidence-strip')?.addEventListener('click', (e) => {
    const card = e.target.closest('.evidence-card');
    if (!card) return;
    document.getElementById('lightbox-img').src = card.dataset.evUrl;
    document.getElementById('lightbox-title').textContent = card.dataset.evTitle;
    document.getElementById('lightbox').hidden = false;
  });
  document.getElementById('lightbox-close')?.addEventListener('click', () => { document.getElementById('lightbox').hidden = true; });

  // Collab Lock Buttons
  document.getElementById('lock-file-select')?.addEventListener('change', (e) => {
    state.selectedFile = e.target.value;
    renderLockBar(state.serverData);
  });
  document.getElementById('btn-lock-acquire')?.addEventListener('click', async () => {
    const idleVal = Number(document.getElementById('idle-timeout-select')?.value || 300);
    const out = await transport.postJson('/api/locks/acquire', {
      file: state.selectedFile,
      ownerId: studioClientId,
      ownerName: studioClientName,
      idleAutoRelease: idleVal > 0,
      idleTimeoutSec: idleVal,
    });
    setStatus(out.ok ? `잠금 획득: ${state.selectedFile} (token=${out.fencing_token})` : `잠금 획득 실패: ${out.error_code}`);
    transport.notifyCrossTabLockSync();
    await transport.pollNow();
  });
  document.getElementById('btn-lock-extend')?.addEventListener('click', async () => {
    const out = await transport.postJson('/api/locks/touch', { file: state.selectedFile, ownerId: studioClientId });
    setStatus(out.ok ? `잠금 연장됨: ${state.selectedFile}` : `연장 실패: ${out.error_code}`);
    await transport.pollNow();
  });
  document.getElementById('btn-lock-release')?.addEventListener('click', async () => {
    await transport.postJson('/api/locks/release', { file: state.selectedFile, ownerId: studioClientId, reason: 'manual' });
    setStatus(`잠금 해제됨: ${state.selectedFile}`);
    transport.notifyCrossTabLockSync();
    await transport.pollNow();
  });
  document.getElementById('btn-lock-request')?.addEventListener('click', async () => {
    const out = await transport.postJson('/api/locks/request-release', {
      file: state.selectedFile, requesterId: studioClientId, requesterName: studioClientName, reason: '웹 스튜디오 편집 권한 요청',
    });
    setStatus(out.ok ? `해제 요청 전송됨: ${state.selectedFile}` : `요청 실패: ${out.error_code}`);
    await transport.pollNow();
  });
  document.getElementById('btn-lock-steal')?.addEventListener('click', async () => {
    const idleVal = Number(document.getElementById('idle-timeout-select')?.value || 300);
    const out = await transport.postJson('/api/locks/force-steal', {
      file: state.selectedFile, ownerId: studioClientId, ownerName: studioClientName, idleAutoRelease: idleVal > 0, idleTimeoutSec: idleVal,
    });
    setStatus(out.ok ? `강제 탈취 완료: ${state.selectedFile} (token=${out.fencing_token})` : `탈취 실패: ${out.error_code}`);
    transport.notifyCrossTabLockSync();
    await transport.pollNow();
  });
  document.getElementById('idle-timeout-select')?.addEventListener('change', async (e) => {
    const sec = Number(e.target.value || 0);
    await transport.postJson('/api/locks/config', { file: state.selectedFile, ownerId: studioClientId, idleAutoRelease: sec > 0, idleTimeoutSec: sec });
    await transport.pollNow();
  });
  document.getElementById('btn-banner-accept')?.addEventListener('click', async () => {
    const req = state.pendingBannerReq;
    await transport.postJson('/api/locks/respond-release', {
      file: state.selectedFile, requestId: req?.request_id || '', ownerId: studioClientId, accepted: true, nextOwnerName: req?.requester_name,
    });
    document.getElementById('collab-lock-banner').hidden = true;
    state.pendingBannerReq = null;
    await transport.pollNow();
  });
  document.getElementById('btn-banner-decline')?.addEventListener('click', async () => {
    const req = state.pendingBannerReq;
    await transport.postJson('/api/locks/respond-release', {
      file: state.selectedFile, requestId: req?.request_id || '', ownerId: studioClientId, accepted: false,
    });
    document.getElementById('collab-lock-banner').hidden = true;
    state.pendingBannerReq = null;
    await transport.pollNow();
  });

  // HAT 2015.1 Global Keyboard Shortcuts
  window.addEventListener('keydown', (e) => {
    const tag = (document.activeElement?.tagName || '').toLowerCase();
    const typing = tag === 'input' || tag === 'textarea' || tag === 'select';
    const rt = slotsMap.get(state.activeSlotId);

    if (e.key === 'F1') {
      e.preventDefault();
      document.getElementById('shortcuts-modal').hidden = !document.getElementById('shortcuts-modal').hidden;
      return;
    }
    if (e.key === 'Escape') {
      document.getElementById('shortcuts-modal').hidden = true;
      document.getElementById('find-modal').hidden = true;
      document.getElementById('lightbox').hidden = true;
      return;
    }
    if (e.ctrlKey && e.key.toLowerCase() === 's') { e.preventDefault(); saveActiveDocument(); return; }
    if (e.ctrlKey && e.key.toLowerCase() === 'e') { e.preventDefault(); if (rt) switchSlotTab(rt, 'diagnostics'); return; }
    if (e.ctrlKey && e.key.toLowerCase() === 'f') { e.preventDefault(); document.getElementById('find-modal').hidden = false; document.getElementById('find-query-input').focus(); return; }
    if (typing || !rt) return;

    if (e.ctrlKey && e.key.toLowerCase() === 'z') { e.preventDefault(); rt.graphEditor.undo(); return; }
    if (e.ctrlKey && e.key.toLowerCase() === 'y') { e.preventDefault(); rt.graphEditor.redo(); return; }
    if (e.key === 'Delete') { e.preventDefault(); rt.graphEditor.deleteSelected(); return; }

    if (e.key === ' ') {
      e.preventDefault();
      if (e.shiftKey) toggleRecordMovie(rt);
      else if (e.ctrlKey) resetSimulation(rt);
      else togglePlayPause(rt);
      return;
    }
    if (e.key === '[') { e.preventDefault(); stepFrame(rt, e.ctrlKey ? -9999 : -1); return; }
    if (e.key === ']') { e.preventDefault(); stepFrame(rt, e.ctrlKey ? 9999 : 1); return; }

    const k = e.key.toLowerCase();
    if (k === 'g') { switchSlotTab(rt, 'graph'); rt.graphEditor.setMode('graph'); return; }
    if (k === 'f') { switchSlotTab(rt, 'graph'); rt.graphEditor.setMode('flow'); return; }
    if (e.shiftKey && k === 'z') { rt.graphEditor.zoomExtents(e.ctrlKey); return; }

    // 3D Viewport WASDQZ / T / Y
    const sc = viewport3d.getOrCreateScene(rt.id);
    if (k === 't') { sc.cam.tracking = !sc.cam.tracking; sc.markDirty(); return; }
    if (k === 'y') { sc.zoomToAabb(); sc.markDirty(); return; }
    const step = 0.16;
    if (k === 'w') { sc.cam.dist = Math.max(0.4, sc.cam.dist - step); sc.markDirty(); }
    else if (k === 's') { sc.cam.dist = Math.min(25, sc.cam.dist + step); sc.markDirty(); }
    else if (k === 'a') { sc.cam.target.x -= step * Math.cos(sc.cam.yaw); sc.markDirty(); }
    else if (k === 'd') { sc.cam.target.x += step * Math.cos(sc.cam.yaw); sc.markDirty(); }
    else if (k === 'q') { sc.cam.target.y += step; sc.markDirty(); }
    else if (k === 'z') { sc.cam.target.y -= step; sc.markDirty(); }
  });

  // Main 60Hz Shared WebGL2 + Standalone FSM Animation Loop
  let lastTs = performance.now();
  let uiAccum = 0;
  let rafCount = 0;
  let drawCount = 0;
  let fpsStart = performance.now();
  let currentRenderFps = 60;
  let currentRafFps = 60;

  function frameLoop(now) {
    const rawDt = Math.min(0.05, Math.max(0.001, (now - lastTs) / 1000));
    lastTs = now;
    rafCount++;
    if (now - fpsStart >= 1000) {
      const elapsed = now - fpsStart;
      currentRenderFps = Math.round((drawCount * 1000) / elapsed);
      currentRafFps = Math.round((rafCount * 1000) / elapsed);
      drawCount = 0;
      rafCount = 0;
      fpsStart = now;
    }

    const visibleIds = [];
    let anyDirty = false;
    for (const rt of slotsMap.values()) {
      if (state.viewMode === 'single' && rt.id !== state.activeSlotId) continue;
      visibleIds.push(rt.id);

      const sc = viewport3d.getOrCreateScene(rt.id);
      if (!rt.pieConnected) {
        if (rt.movieLoaded && rt.playing && rt.ring.count > 0) {
          rt.movieCursor = (rt.movieCursor + 1) % rt.ring.count;
          const mf = rt.ring.getFrame(rt.movieCursor);
          if (mf) {
            rt.lastFrameSummary = mf;
            if (sc.bones.length > 0 && mf.clip) sc.seekClipTime(mf.clip, mf.state_time || 0, true);
            if (sc.syncOverlaysAndPose({ paused: true, stateName: mf.state, movieFrame: sc.bones.length === 0 && mf.global_pose ? mf : null })) anyDirty = true;
          }
        } else if (rt.movieLoaded) {
          const mf = rt.ring.getFrame(rt.movieCursor);
          if (sc.bones.length > 0 && mf?.clip) sc.seekClipTime(mf.clip, mf.state_time || 0, true);
          if (sc.syncOverlaysAndPose({ paused: true, stateName: mf?.state || rt.fsm.state, movieFrame: sc.bones.length === 0 && mf?.global_pose ? mf : null })) anyDirty = true;
        } else {
          const dt = rt.playing ? rawDt * rt.playbackSpeed : 0;
          if (dt > 0) {
            const prevState = rt.fsm.state;
            const summary = rt.fsm.step(dt);
            if (summary) {
              rt.lastFrameSummary = summary;
              if (summary.state !== prevState) {
                const clipName = rt.bindings[summary.state] || summary.state;
                const nd = rt.graph.nodes?.[summary.state];
                sc.playClip(clipName, summary.blend || 0.15, nd?.playback?.loop !== false, rt.playbackSpeed);
              }
            }
          }
          if (sc.syncOverlaysAndPose({ paused: !rt.playing, dt, stateName: rt.fsm.state })) anyDirty = true;
          if (rt.playing && rt.lastFrameSummary) {
            const flatPose = sc.getFlatPoseSlice();
            rt.ring.pushFrame({
              ...rt.lastFrameSummary,
              global_pose: flatPose,
            });
            if (rt.recording && rt.ring.count >= 1800) {
              rt.recording = false;
              rt.movieLoaded = true;
              rt.playing = false;
              rt.movieCursor = rt.ring.count - 1;
              updateTimelineToolbar(rt);
            }
          }
        }
      } else {
        const livePose = rt.hasPiePose && rt.piePoseCount > 0
          ? { global_pose: rt.piePoseBuffer.subarray(0, rt.piePoseCount * 3) }
          : null;
        if (sc.syncOverlaysAndPose({
          paused: false,
          forceLiveMode: true,
          poseSeq: rt.piePoseSeq,
          stateName: rt.lastPieFrame?.state || '',
          livePose,
          liveBones: rt.pieBones,
          liveParents: rt.pieBoneParents,
        })) anyDirty = true;
      }
      if (rt.pieConnected && rt.hasPiePose && sc.useLivePose !== rt.lastUseLivePose) {
        if (rt.lastUseLivePose) rt.liveModeFlipCount++;
        rt.lastUseLivePose = sc.useLivePose;
      } else if (!rt.pieConnected) {
        rt.lastUseLivePose = false;
      }
    }

    if (viewport3d.renderVisibleSlots(visibleIds, anyDirty)) drawCount++;

    uiAccum += rawDt;
    if (uiAccum >= 0.12) {
      uiAccum = 0;
      for (const rt of slotsMap.values()) {
        if (state.viewMode === 'single' && rt.id !== state.activeSlotId) continue;
        renderSlotHead(rt);
        if (rt.activeTab === 'graph') {
          const actState = rt.pieConnected ? rt.lastPieFrame?.state : (rt.movieLoaded ? rt.lastFrameSummary?.state : rt.fsm.state);
          const win = rt.pieConnected ? rt.lastPieFrame?.winner : rt.fsm.lastWinner;
          if (rt.graphEditor.activeState !== actState) {
            rt.graphEditor.setData({ graph: rt.graph, bindings: rt.bindings, activeState: actState, lastWinner: win });
          }
        } else if (rt.activeTab === 'timeline') {
          const frames = rt.pieConnected ? (rt.pieTimelineFrames || []) : rt.ring.getSummarySlice(240);
          const evs = rt.pieConnected ? (rt.pieUserEvents || []) : rt.userEvents;
          rt.timelinePanel.setData({
            frames,
            userEvents: evs,
            cursorIndex: rt.movieLoaded ? rt.movieCursor : Math.max(0, frames.length - 1),
          });
          updateTimelineToolbar(rt);
        } else if (rt.activeTab === 'internal' || rt.activeTab === 'active') {
          renderSlotDynamic(rt);
        }
      }
    }

    requestAnimationFrame(frameLoop);
  }

  // Expose diagnostic hook for automated Playwright & GPU verification
  window.__motionStudioDebug = {
    get webglContextCount() { return viewport3d.webglContextCount; },
    get wsConnected() { return transport.wsConnected; },
    get transportMode() { return transport.mode; },
    get fps() { return currentRenderFps; },
    get rafFps() { return currentRafFps; },
    get viewMode() { return state.viewMode; },
    get layoutPreset() { return state.layoutPreset; },
    get activeSlotId() { return state.activeSlotId; },
    get slots() {
      const out = [];
      for (const rt of slotsMap.values()) {
        const sc = viewport3d.getOrCreateScene(rt.id);
        out.push({
          id: rt.id,
          characterFile: rt.characterFile,
          loadedCharacter: sc.loadedCharacter,
          boneCount: rt.pieConnected ? rt.pieBones.length : sc.bones.length,
          stateCount: Object.keys(rt.graph.nodes || {}).length,
          activeState: rt.pieConnected ? rt.lastPieFrame?.state : rt.fsm.state,
          pieConnected: rt.pieConnected,
          pieInstanceId: rt.pieInstanceId,
          useLivePose: sc.useLivePose,
          hasPiePose: rt.hasPiePose,
          liveModeFlipCount: rt.liveModeFlipCount,
          poseBounds: sc.lastBounds,
          ringCount: rt.ring.count,
          movieLoaded: rt.movieLoaded,
          recording: rt.recording,
          activeTab: rt.activeTab,
          graphMode: rt.graphEditor?.mode,
        });
      }
      return out;
    },
    selectCharacter: (slotId, fileName) => {
      const rt = slotsMap.get(slotId || state.activeSlotId);
      return rt ? loadCharacterDocForSlot(rt, fileName, true, true) : null;
    },
    switchTab: (slotId, tab) => {
      const rt = slotsMap.get(slotId || state.activeSlotId);
      if (rt) switchSlotTab(rt, tab);
    },
    setGraphMode: (slotId, mode) => {
      const rt = slotsMap.get(slotId || state.activeSlotId);
      if (rt) rt.graphEditor.setMode(mode);
    },
    toggleRecord: (slotId) => {
      const rt = slotsMap.get(slotId || state.activeSlotId);
      if (rt) toggleRecordMovie(rt);
    },
    scrubTo: (slotId, idx) => {
      const rt = slotsMap.get(slotId || state.activeSlotId);
      if (rt) {
        rt.movieCursor = Math.max(0, Math.min(rt.ring.count - 1, idx));
        rt.timelinePanel.onScrub?.(rt.movieCursor);
      }
    },
  };

  transport.start();
  requestAnimationFrame(frameLoop);
})();
