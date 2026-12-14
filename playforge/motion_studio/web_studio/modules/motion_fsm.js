/**
 * Pure JS HAS 2015.1 State Machine Runtime, Graph Validator/Search/Reviews, & Zero-GC TypedPoseRingBuffer.
 * Matches runtime/motion_graph.gd evaluation semantics:
 * - Priority + Wildcard (*) tie-break (explicit state-to-state beats '*' on equal priority)
 * - Typed variables (bool/int/float) + var_eq/var_neq/var_gt/var_gte/var_lt/var_lte
 * - Transition flags (disabled, delay_state_change, uninterruptible, abut_end, allow_self, self_mode)
 * - Trigger intervals [trigger_enter, trigger_exit] + event_name conjunction
 * - State enter/exit notify events, on_enter_set/on_exit_set, clip triggers[], return_prev_event, random_trans_event
 * - Internal state getInternalState() / restoreInternalState()
 */

const VAR_OPS = new Set(['var_eq', 'var_neq', 'var_gt', 'var_gte', 'var_lt', 'var_lte']);

function evalVarOp(op, actual, expected) {
  if (actual === undefined || actual === null) return false;
  const v = typeof actual === 'boolean' ? (actual ? 1.0 : 0.0) : Number(actual);
  const exp = Number(expected || 0);
  if (!Number.isFinite(v)) return false;
  switch (op) {
    case 'var_eq': return Math.abs(v - exp) < 0.0001;
    case 'var_neq': return Math.abs(v - exp) >= 0.0001;
    case 'var_gt': return v > exp;
    case 'var_gte': return v >= exp;
    case 'var_lt': return v < exp;
    case 'var_lte': return v <= exp;
    default: return false;
  }
}

export function coerceVarValue(value, type = 'float') {
  if (type === 'bool') return Boolean(value);
  if (type === 'int') return Math.round(Number(value) || 0);
  return Number(value) || 0.0;
}

export function evaluateGraph(doc, current, facts = {}, traceOut = null) {
  let best = null;
  let bestIsWild = true;
  const stateTime = Number(facts.__state_time || 0);
  const activeEvent = String(facts.event || '');
  const isRandomEv = activeEvent !== '' && (activeEvent === '__RANDOM_TRANS__' || activeEvent === String(doc.random_trans_event || ''));
  const randomCandidates = [];

  for (const [id, e] of Object.entries(doc.edges || {})) {
    if (e.disabled) continue;
    if (e.from !== '*' && e.from !== current) continue;
    if (e.to === current && !e.allow_self) continue;

    const tEnter = Number(e.trigger_enter || 0);
    const tExit = Number(e.trigger_exit || 0);
    let inInterval = true;
    if (tEnter > 0 && stateTime < tEnter) inInterval = false;
    if (tExit > 0 && stateTime > tExit) inInterval = false;

    const when = String(e.when || 'event');
    const colonIdx = when.indexOf(':');
    const pref = colonIdx >= 0 ? when.slice(0, colonIdx) : when;
    const argId = colonIdx >= 0 ? when.slice(colonIdx + 1) : '';
    let actual = facts[when];
    let passed = false;

    if (when === 'speed_above') {
      passed = actual !== undefined && actual !== null && Number(actual) > Number(e.value || 0);
    } else if (when === 'event') {
      const evMatch = activeEvent !== '' && (
        activeEvent === id ||
        (e.event_name && activeEvent === String(e.event_name)) ||
        activeEvent === `Play${e.to}` ||
        (e.key && facts[`key:${e.key}`])
      );
      passed = evMatch || isRandomEv;
      if (passed) actual = activeEvent || id;
    } else if (VAR_OPS.has(pref)) {
      actual = facts[`var:${argId}`] ?? facts[`flag:${argId}`];
      passed = evalVarOp(pref, actual, e.value);
    } else if (pref === 'flag' || pref === 'sensor') {
      actual = facts[`${pref}:${argId}`] ?? facts[`var:${argId}`];
      passed = Boolean(actual);
    } else {
      passed = actual === true;
    }

    if (when !== 'event' && e.event_name && !isRandomEv) {
      if (activeEvent !== String(e.event_name) && activeEvent !== id) {
        passed = false;
      }
    }
    if (!inInterval) passed = false;

    if (Array.isArray(traceOut)) {
      traceOut.push({
        id,
        condition: when,
        actual,
        expected: (when === 'speed_above' || VAR_OPS.has(pref)) ? Number(e.value || 0) : (when === 'event' ? id : true),
        passed,
        priority: Number(e.priority || 0),
        target: e.to,
      });
    }

    if (passed) {
      const cand = {
        id,
        to: e.to,
        priority: Math.round(Number(e.priority || 0)),
        blend: Number(e.blend ?? 0.15),
        delay_state_change: Boolean(e.delay_state_change),
        uninterruptible: Boolean(e.uninterruptible),
        abut_end: Boolean(e.abut_end),
        self_mode: String(e.self_mode || 'continue'),
        allow_self: Boolean(e.allow_self),
      };
      if (isRandomEv) randomCandidates.push(cand);
      const isWild = e.from === '*';
      if (!best || cand.priority > best.priority || (cand.priority === best.priority && bestIsWild && !isWild)) {
        best = cand;
        bestIsWild = isWild;
      }
    }
  }

  if (isRandomEv && randomCandidates.length > 0) {
    return randomCandidates[Math.floor(Math.random() * randomCandidates.length)];
  }
  return best;
}

export class MotionFSM {
  constructor(graph = null, bindings = {}) {
    this.graph = graph || { start: 'Idle', start_mode: 'default', nodes: {}, edges: {}, variables: {}, revision: 0 };
    this.bindings = { ...bindings };
    this.variables = {};
    this.state = '';
    this.previousState = '';
    this.stateTime = 0;
    this.clipLen = 1.0;
    this.tick = 0;
    this.lastWinner = '';
    this.lastBlend = 0.15;
    this.lastEvent = '';
    this.emittedEvents = [];
    this.transitionRemaining = 0;
    this.activeTransition = null;
    this.delayedChoice = null;
    this.firedAcyclic = new Set();
    this.prevClipTime = 0;
    this.pendingEvent = '';
    this.clipDurations = new Map();
    this.reset();
  }

  setGraph(graph, bindings = null) {
    this.graph = graph || { start: '', nodes: {}, edges: {}, variables: {}, revision: 0 };
    if (bindings) this.bindings = { ...bindings };
    this._syncVariablesFromGraph();
    if (!this.graph.nodes?.[this.state]) {
      this.reset();
    }
  }

  setClipDurations(mapOrObj) {
    this.clipDurations.clear();
    if (mapOrObj instanceof Map) {
      for (const [k, v] of mapOrObj.entries()) this.clipDurations.set(k, v);
    } else if (mapOrObj && typeof mapOrObj === 'object') {
      for (const [k, v] of Object.entries(mapOrObj)) this.clipDurations.set(k, Number(v) || 1.0);
    }
    this._updateClipLen();
  }

  _syncVariablesFromGraph() {
    const defs = this.graph?.variables || {};
    for (const [id, def] of Object.entries(defs)) {
      if (!(id in this.variables)) {
        this.variables[id] = coerceVarValue(def.value, def.type || 'float');
      }
    }
  }

  _chooseStartState() {
    const ids = Object.keys(this.graph?.nodes || {});
    if (!ids.length) return '';
    const mode = String(this.graph.start_mode || 'default');
    if (mode === 'random') return ids[Math.floor(Math.random() * ids.length)];
    if (mode === 'sync' && this.graph.sync_var && (this.graph.sync_var in this.variables)) {
      const idx = Math.round(Number(this.variables[this.graph.sync_var]) || 0);
      if (idx >= 0 && idx < ids.length) return ids[idx];
    }
    return (this.graph.start && this.graph.nodes[this.graph.start]) ? this.graph.start : ids[0];
  }

  _updateClipLen() {
    const clipName = this.bindings[this.state] || this.state;
    this.clipLen = this.clipDurations.get(clipName) || this.clipDurations.get(this.state) || 1.0;
  }

  reset() {
    this.variables = {};
    const defs = this.graph?.variables || {};
    for (const [id, def] of Object.entries(defs)) {
      this.variables[id] = coerceVarValue(def.value, def.type || 'float');
    }
    this.state = this._chooseStartState();
    this.previousState = '';
    this.stateTime = 0;
    this.tick = 0;
    this.lastWinner = '';
    this.lastEvent = '';
    this.emittedEvents = [];
    this.transitionRemaining = 0;
    this.activeTransition = null;
    this.delayedChoice = null;
    this.firedAcyclic.clear();
    this.prevClipTime = 0;
    this.pendingEvent = '';
    this._updateClipLen();
    this._applyEnterActions(this.state);
  }

  setVariable(id, val) {
    const def = this.graph?.variables?.[id];
    const vtype = def?.type || (typeof val === 'boolean' ? 'bool' : (Number.isInteger(val) ? 'int' : 'float'));
    let next = coerceVarValue(val, vtype);
    if (vtype !== 'bool') {
      if (def?.min !== undefined) next = Math.max(Number(def.min), next);
      if (def?.max !== undefined) next = Math.min(Number(def.max), next);
    }
    this.variables[id] = next;
    return true;
  }

  raiseEvent(eventName) {
    if (!eventName) return false;
    this.pendingEvent = String(eventName);
    this.lastEvent = this.pendingEvent;
    return true;
  }

  _applyEnterActions(sid) {
    const nd = this.graph?.nodes?.[sid];
    if (!nd) return;
    if (nd.on_enter_set) {
      for (const [k, v] of Object.entries(nd.on_enter_set)) this.setVariable(k, v);
    }
    if (nd.enter_event) this.emittedEvents.push(String(nd.enter_event));
  }

  _applyExitActions(sid) {
    const nd = this.graph?.nodes?.[sid];
    if (!nd) return;
    if (nd.on_exit_set) {
      for (const [k, v] of Object.entries(nd.on_exit_set)) this.setVariable(k, v);
    }
    if (nd.exit_event) this.emittedEvents.push(String(nd.exit_event));
  }

  _commitTransition(choice) {
    if (!choice || !this.graph?.nodes?.[choice.to]) return false;
    const prev = this.state;
    const isSelf = choice.to === prev;
    if (!isSelf) {
      this._applyExitActions(prev);
      this.previousState = prev;
    }
    this.state = choice.to;
    if (!isSelf || choice.self_mode !== 'continue') {
      this.stateTime = 0;
      this.prevClipTime = 0;
      this.firedAcyclic.clear();
    }
    this.lastWinner = choice.id;
    this.lastBlend = Number(choice.blend ?? 0.15);
    this.transitionRemaining = this.lastBlend;
    this.activeTransition = choice;
    this._updateClipLen();
    if (!isSelf) this._applyEnterActions(this.state);
    return true;
  }

  step(dt = 1 / 60) {
    if (!this.state || !this.graph?.nodes?.[this.state]) return null;
    this.tick++;
    this.emittedEvents = [];
    this.stateTime += dt;
    if (this.transitionRemaining > 0) {
      this.transitionRemaining = Math.max(0, this.transitionRemaining - dt);
      if (this.transitionRemaining === 0) this.activeTransition = null;
    }

    const nd = this.graph.nodes[this.state] || {};
    const loop = nd.playback ? nd.playback.loop !== false : true;
    const clipLen = Math.max(0.05, this.clipLen);
    const localPos = loop ? (this.stateTime % clipLen) : Math.min(this.stateTime, clipLen);
    const finished = !loop && this.stateTime >= clipLen - 0.02;

    // Evaluate clip triggers
    if (Array.isArray(nd.triggers)) {
      for (let idx = 0; idx < nd.triggers.length; idx++) {
        const tr = nd.triggers[idx];
        const tTime = tr.relative_to_end ? Math.max(0, clipLen - Number(tr.time || 0)) : Number(tr.time || 0);
        const key = `${this.state}:${idx}`;
        if (tr.acyclic && this.firedAcyclic.has(key)) continue;
        const wrapped = localPos < this.prevClipTime;
        const crossed = wrapped
          ? (this.prevClipTime <= tTime || localPos >= tTime)
          : (this.prevClipTime < tTime && localPos >= tTime);
        if (crossed && tr.event) {
          this.emittedEvents.push(String(tr.event));
          if (tr.acyclic) this.firedAcyclic.add(key);
        }
      }
    }
    this.prevClipTime = localPos;

    // Return to previous state event
    const ev = this.pendingEvent;
    this.pendingEvent = '';
    if (ev && this.graph.return_prev_event && ev === this.graph.return_prev_event && this.previousState && this.graph.nodes[this.previousState]) {
      this._commitTransition({ id: ev, to: this.previousState, blend: 0.18, priority: 999 });
      return this.getFrameSummary(ev);
    }

    // Build facts
    const spd = Number(this.variables.WalkSpeed ?? this.variables.Speed ?? 0);
    const facts = {
      __state_time: this.stateTime,
      event: ev,
      always: true,
      finished,
      grounded: true,
      airborne: false,
      idle: spd < 0.2,
      walking: spd >= 0.2 && spd < 3.2,
      running: spd >= 3.2,
      jumping: false,
      landed: false,
      speed_above: spd,
    };
    for (const [k, v] of Object.entries(this.variables)) {
      facts[`var:${k}`] = v;
      facts[`flag:${k}`] = Boolean(v);
    }

    // Delayed transition commit
    if (this.delayedChoice && this.transitionRemaining <= 0) {
      const dc = this.delayedChoice;
      this.delayedChoice = null;
      this._commitTransition(dc);
      return this.getFrameSummary(ev);
    }

    // Uninterruptible guard
    if (this.activeTransition?.uninterruptible && this.transitionRemaining > 0) {
      return this.getFrameSummary(ev);
    }

    const choice = evaluateGraph(this.graph, this.state, facts);
    if (choice) {
      if (choice.delay_state_change && this.transitionRemaining > 0) {
        this.delayedChoice = choice;
      } else {
        this._commitTransition(choice);
      }
    } else if (ev && ev.startsWith('Play') && this.graph.nodes[ev.slice(4)]) {
      // Direct Play<State> helper click from Graph canvas
      this._commitTransition({ id: ev, to: ev.slice(4), blend: 0.18, priority: 0 });
    } else if (ev && this.graph.nodes[ev]) {
      this._commitTransition({ id: `Direct:${ev}`, to: ev, blend: 0.18, priority: 0 });
    }

    return this.getFrameSummary(ev);
  }

  getFrameSummary(ev = '') {
    return {
      tick: this.tick,
      state: this.state,
      previous_state: this.previousState,
      clip: this.bindings[this.state] || this.state,
      state_time: this.stateTime,
      clip_len: this.clipLen,
      winner: this.lastWinner,
      blend: this.lastBlend,
      event: ev,
      emitted_events: [...this.emittedEvents],
      variables: { ...this.variables },
      revision: Number(this.graph?.revision || 0),
    };
  }

  getInternalState() {
    return {
      state: this.state,
      previous_state: this.previousState,
      state_time: this.stateTime,
      tick: this.tick,
      variables: { ...this.variables },
      transition_remaining: this.transitionRemaining,
      last_winner: this.lastWinner,
      fired_acyclic: Array.from(this.firedAcyclic),
    };
  }

  restoreInternalState(snap) {
    if (!snap || !snap.state || !this.graph?.nodes?.[snap.state]) return false;
    this.state = String(snap.state);
    this.previousState = String(snap.previous_state || '');
    this.stateTime = Number(snap.state_time || 0);
    this.tick = Number(snap.tick || this.tick);
    if (snap.variables && typeof snap.variables === 'object') {
      this.variables = { ...snap.variables };
    }
    this.transitionRemaining = Number(snap.transition_remaining || 0);
    this.lastWinner = String(snap.last_winner || '');
    this.firedAcyclic = new Set(Array.isArray(snap.fired_acyclic) ? snap.fired_acyclic : []);
    this._updateClipLen();
    return true;
  }
}

export function validateGraph(graph, availableClips = null, bindings = {}) {
  const errors = [];
  const warnings = [];
  const nodes = graph?.nodes || {};
  const edges = graph?.edges || {};
  const nodeIds = Object.keys(nodes);
  if (!nodeIds.length) {
    errors.push({ code: 'EMPTY_GRAPH', message: '상태 노드가 0개입니다.', target: '' });
    return { errors, warnings };
  }
  if (!graph.start || !nodes[graph.start]) {
    errors.push({ code: 'MISSING_START', message: `시작 상태 '${graph.start || '(없음)'}'가 존재하지 않습니다.`, target: graph.start || '' });
  }

  // Reachability BFS (matching motion_graph.gd::unreachable)
  const seen = new Set();
  const queue = [];
  if (graph.start && nodes[graph.start]) { seen.add(graph.start); queue.push(graph.start); }
  queue.push('*');
  while (queue.length) {
    const cur = queue.pop();
    const nd = nodes[cur];
    if (nd) {
      const refs = [
        ...(nd.blend?.clips || []),
        ...(nd.selector?.clips || []),
        ...(nd.layer?.clip ? [nd.layer.clip] : []),
      ];
      for (const r of refs) {
        if (nodes[r] && !seen.has(r)) { seen.add(r); queue.push(r); }
      }
    }
    for (const e of Object.values(edges)) {
      if (e.disabled) continue;
      if (e.from === cur && nodes[e.to] && !seen.has(e.to)) {
        seen.add(e.to);
        queue.push(e.to);
      }
    }
  }
  for (const nid of nodeIds) {
    if (!seen.has(nid)) {
      warnings.push({ code: 'UNREACHABLE_STATE', message: `도달 불가능한 상태: ${nid}`, target: nid });
    }
    const clipName = bindings[nid] || nid;
    if (availableClips && availableClips.size > 0 && !availableClips.has(clipName) && !nodes[nid].blend && !nodes[nid].selector) {
      warnings.push({ code: 'UNBOUND_CLIP', message: `GLB 클립 미매칭: ${nid} -> ${clipName}`, target: nid });
    }
  }

  for (const [eid, e] of Object.entries(edges)) {
    if (e.from !== '*' && !nodes[e.from]) {
      errors.push({ code: 'INVALID_FROM', message: `전이 ${eid}의 출발 상태 '${e.from}' 없음`, target: eid });
    }
    if (!nodes[e.to]) {
      errors.push({ code: 'INVALID_TO', message: `전이 ${eid}의 도착 상태 '${e.to}' 없음`, target: eid });
    }
  }
  return { errors, warnings };
}

export function findInGraph(graph, query) {
  const q = String(query || '').trim().toLowerCase();
  if (!q) return [];
  const results = [];
  for (const [id, nd] of Object.entries(graph?.nodes || {})) {
    const text = `${id} ${nd.name || ''} ${nd.group || ''} ${nd.note || ''}`.toLowerCase();
    if (text.includes(q)) results.push({ kind: 'State', id, label: nd.name || id, sub: nd.group || 'Root' });
  }
  for (const [id, e] of Object.entries(graph?.edges || {})) {
    const text = `${id} ${e.from} ${e.to} ${e.when || ''} ${e.event_name || ''} ${e.note || ''}`.toLowerCase();
    if (text.includes(q)) results.push({ kind: 'Transition', id, label: `${e.from} → ${e.to}`, sub: `${e.when}${e.event_name ? ` (${e.event_name})` : ''}` });
  }
  for (const [id, v] of Object.entries(graph?.variables || {})) {
    const text = `${id} ${v.name || ''} ${v.type || ''}`.toLowerCase();
    if (text.includes(q)) results.push({ kind: 'Variable', id, label: v.name || id, sub: `${v.type}=${v.value}` });
  }
  return results;
}

export function extractReviews(graph) {
  const items = [];
  const re = /#([a-zA-Z0-9_\-가-힣]+)/g;
  for (const [id, nd] of Object.entries(graph?.nodes || {})) {
    const src = `${nd.note || ''} ${nd.name || ''}`;
    let m;
    while ((m = re.exec(src)) !== null) {
      items.push({ kind: 'State', target: id, tag: `#${m[1]}`, text: nd.note || nd.name || id });
    }
  }
  for (const [id, e] of Object.entries(graph?.edges || {})) {
    const src = `${e.note || ''}`;
    let m;
    while ((m = re.exec(src)) !== null) {
      items.push({ kind: 'Transition', target: id, tag: `#${m[1]}`, text: e.note || `${e.from} -> ${e.to}` });
    }
  }
  return items;
}

/**
 * Zero-GC Float32Array Ring Buffer for up to 1,800 frames of 3D skeleton poses + compact timeline metadata.
 */
export class TypedPoseRingBuffer {
  constructor(capacity = 1800, maxBones = 128) {
    this.capacity = Math.max(4, capacity);
    this.maxBones = Math.max(1, maxBones);
    this.stride = this.maxBones * 3; // global xyz per bone
    this.poseBuffer = new Float32Array(this.capacity * this.stride);
    this.boneCounts = new Uint16Array(this.capacity);
    this.ticks = new Uint32Array(this.capacity);
    this.stateTimes = new Float32Array(this.capacity);
    this.clipLens = new Float32Array(this.capacity);
    this.positions = new Float32Array(this.capacity * 3);
    this.yaws = new Float32Array(this.capacity);
    this.meta = new Array(this.capacity);
    this.head = 0;
    this.count = 0;
  }

  clear() {
    this.head = 0;
    this.count = 0;
    this.meta.fill(undefined);
  }

  pushFrame(frame) {
    const idx = (this.head + this.count) % this.capacity;
    if (this.count < this.capacity) {
      this.count++;
    } else {
      this.head = (this.head + 1) % this.capacity;
    }

    this.ticks[idx] = Number(frame.tick || this.count) >>> 0;
    this.stateTimes[idx] = Number(frame.state_time || 0);
    this.clipLens[idx] = Number(frame.clip_len || 1.0);
    const pos = frame.position || [0, 0, 0];
    this.positions[idx * 3] = Number(pos[0]) || 0;
    this.positions[idx * 3 + 1] = Number(pos[1]) || 0;
    this.positions[idx * 3 + 2] = Number(pos[2]) || 0;
    this.yaws[idx] = Number(frame.yaw || 0);

    const gp = frame.global_pose;
    const baseOff = idx * this.stride;
    if (gp && gp.length >= 3) {
      const bc = Math.min(this.maxBones, Math.floor(gp.length / 3));
      this.boneCounts[idx] = bc;
      const len = bc * 3;
      for (let i = 0; i < len; i++) this.poseBuffer[baseOff + i] = gp[i];
    } else {
      this.boneCounts[idx] = 0;
    }

    this.meta[idx] = {
      state: String(frame.state || ''),
      clip: String(frame.clip || frame.state || ''),
      winner: String(frame.winner || ''),
      event: String(frame.event || ''),
      emitted_events: Array.isArray(frame.emitted_events) ? [...frame.emitted_events] : [],
      blend: Number(frame.blend || 0),
    };
    return this.count - 1;
  }

  getFrame(logicalIdx) {
    if (logicalIdx < 0 || logicalIdx >= this.count) return null;
    const idx = (this.head + logicalIdx) % this.capacity;
    const m = this.meta[idx] || {};
    const bc = this.boneCounts[idx];
    const baseOff = idx * this.stride;
    const globalPose = bc > 0 ? this.poseBuffer.subarray(baseOff, baseOff + bc * 3) : null;
    return {
      index: logicalIdx,
      tick: this.ticks[idx],
      state: m.state || '',
      clip: m.clip || '',
      state_time: this.stateTimes[idx],
      clip_len: this.clipLens[idx],
      winner: m.winner || '',
      event: m.event || '',
      emitted_events: m.emitted_events || [],
      blend: m.blend || 0,
      position: [this.positions[idx * 3], this.positions[idx * 3 + 1], this.positions[idx * 3 + 2]],
      yaw: this.yaws[idx],
      boneCount: bc,
      global_pose: globalPose,
    };
  }

  getSummarySlice(maxCount = 240) {
    const start = Math.max(0, this.count - maxCount);
    const out = [];
    for (let i = start; i < this.count; i++) {
      const idx = (this.head + i) % this.capacity;
      const m = this.meta[idx] || {};
      out.push({
        index: i,
        tick: this.ticks[idx],
        state: m.state || '',
        clip: m.clip || '',
        state_time: this.stateTimes[idx],
        clip_len: this.clipLens[idx],
        winner: m.winner || '',
        event: m.event || '',
        emitted_events: m.emitted_events || [],
      });
    }
    return out;
  }

  toTakeJSON(characterName = 'Hero') {
    const frames = [];
    for (let i = 0; i < this.count; i++) {
      const f = this.getFrame(i);
      frames.push({
        tick: f.tick,
        state: f.state,
        clip: f.clip,
        state_time: Number(f.state_time.toFixed(4)),
        clip_len: Number(f.clip_len.toFixed(4)),
        winner: f.winner,
        event: f.event,
        position: f.position,
        yaw: f.yaw,
        global_pose: f.global_pose ? Array.from(f.global_pose, (n) => Number(n.toFixed(4))) : [],
      });
    }
    return { format: 'motion_studio_web_take_v1', character: characterName, frames };
  }

  fromTakeJSON(obj) {
    if (!obj || !Array.isArray(obj.frames)) return false;
    this.clear();
    for (const f of obj.frames) this.pushFrame(f);
    return true;
  }
}
