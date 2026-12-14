/**
 * MotionStudio History JSON Codec (1:1 compatible with Godot MapHistory / MotionGraph v3 schema)
 * Parses Maps/History/*.json into rich graph/bindings/rig/script structures and serializes edits
 * back to atomic History JSON documents with SHA-256 verification.
 */

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

export const VAR_OPS = ['var_eq', 'var_neq', 'var_gt', 'var_gte', 'var_lt', 'var_lte'];
export const SCRIPT_HOOKS = ['on_activate', 'on_pre_update', 'on_generate', 'on_handle_event', 'on_deactivate'];

export function computeSha256(textOrBuf) {
  return crypto.createHash('sha256').update(textOrBuf).digest('hex');
}

export function atomicWriteUtf8(absPath, text) {
  const dir = path.dirname(absPath);
  if (dir) fs.mkdirSync(dir, { recursive: true });
  const tmp = `${absPath}.tmp.${process.pid}.${process.hrtime.bigint()}`;
  fs.writeFileSync(tmp, text, 'utf-8');
  const backoffs = [10, 20, 40, 80];
  let lastErr = null;
  for (let i = 0; i <= backoffs.length; i++) {
    try {
      fs.renameSync(tmp, absPath);
      return true;
    } catch (err) {
      lastErr = err;
      if (i < backoffs.length && (err.code === 'EPERM' || err.code === 'EBUSY' || err.code === 'EACCES')) {
        const end = Date.now() + backoffs[i];
        while (Date.now() < end) { /* brief sync backoff for Windows lock release */ }
      } else {
        break;
      }
    }
  }
  try { if (fs.existsSync(tmp)) fs.unlinkSync(tmp); } catch { /* ignore */ }
  throw lastErr || new Error('atomicWriteUtf8 failed');
}

export function createInitialGraph() {
  return {
    version: 1,
    revision: 0,
    start: '',
    start_mode: 'default',
    sync_var: '',
    return_prev_event: '',
    random_trans_event: '',
    nodes: {},
    edges: {},
    variables: {},
    rig: null,
    script: null,
    controls: null,
    settings: null,
    bones: null,
  };
}

function inferVarType(v) {
  if (typeof v === 'boolean') return 'bool';
  if (typeof v === 'number' && Number.isInteger(v)) return 'int';
  return 'float';
}

export function parseHistoryDocument(rawDoc, fallbackFile = '') {
  const graph = createInitialGraph();
  const bindings = {};
  const meta = {
    version: Number(rawDoc?.version || 3),
    characterAsset: '',
    runSpeed: 6.0,
    theme: rawDoc?.theme || null,
    stepCount: Array.isArray(rawDoc?.steps) ? rawDoc.steps.length : 0,
  };

  const steps = Array.isArray(rawDoc?.steps) ? rawDoc.steps : [];
  for (const step of steps) {
    if (!step || typeof step !== 'object') continue;
    const tool = String(step.tool || '');
    const a = step.arguments || {};

    if (tool === 'map_character' && a.asset) {
      meta.characterAsset = String(a.asset);
    } else if (tool === 'map_speed' && a.value !== undefined) {
      meta.runSpeed = Number(a.value) || 6.0;
    } else if (tool === 'map_bind' && a.slot && a.clip) {
      bindings[String(a.slot)] = String(a.clip);
    } else if (tool === 'map_graph') {
      const op = String(a.op || '');
      const id = String(a.id || '');
      switch (op) {
        case 'clear': {
          graph.nodes = {};
          graph.edges = {};
          graph.variables = {};
          graph.start = '';
          graph.rig = null;
          graph.script = null;
          graph.start_mode = 'default';
          graph.sync_var = '';
          graph.return_prev_event = '';
          graph.random_trans_event = '';
          break;
        }
        case 'state':
        case 'add': {
          if (!id) break;
          const prev = graph.nodes[id] || {};
          graph.nodes[id] = {
            ...prev,
            id,
            name: String(a.name || prev.name || id),
            x: Number.isFinite(Number(a.x)) ? Number(a.x) : (Array.isArray(a.pos) ? Number(a.pos[0]) : 0),
            y: Number.isFinite(Number(a.y)) ? Number(a.y) : (Array.isArray(a.pos) ? Number(a.pos[1]) : 0),
          };
          if (!graph.start) graph.start = id;
          break;
        }
        case 'move': {
          if (id && graph.nodes[id]) {
            graph.nodes[id].x = Number(a.x ?? graph.nodes[id].x ?? 0);
            graph.nodes[id].y = Number(a.y ?? graph.nodes[id].y ?? 0);
          }
          break;
        }
        case 'start': {
          if (id && graph.nodes[id]) graph.start = id;
          break;
        }
        case 'remove': {
          if (id) {
            delete graph.nodes[id];
            for (const eid of Object.keys(graph.edges)) {
              if (graph.edges[eid].from === id || graph.edges[eid].to === id) delete graph.edges[eid];
            }
            if (graph.start === id) graph.start = Object.keys(graph.nodes)[0] || '';
          }
          break;
        }
        case 'playback': {
          if (id && graph.nodes[id]) {
            const pb = {
              loop: Boolean(a.loop),
              speed: Number(a.speed ?? -1),
              launch: Number(a.launch ?? 0),
            };
            if (a.clip_speed !== undefined) pb.clip_speed = Number(a.clip_speed);
            if (a.speed_var) pb.speed_var = String(a.speed_var);
            if (a.mirror) pb.mirror = true;
            graph.nodes[id].playback = pb;
          }
          break;
        }
        case 'physics': {
          if (id && graph.nodes[id]) {
            const ph = {
              mode: String(a.mode || 'motion'),
              speed: Number(a.speed ?? 0),
              launch: Number(a.launch ?? 0),
              gravity: Number(a.gravity ?? 9.8),
            };
            for (const fk of ['friction', 'drive', 'damping', 'ccd']) {
              if (a[fk] !== undefined) ph[fk] = a[fk];
            }
            graph.nodes[id].physics = ph;
          }
          break;
        }
        case 'state_group': {
          if (id && graph.nodes[id]) {
            const g = String(a.group || '').trim();
            if (g) graph.nodes[id].group = g;
            else delete graph.nodes[id].group;
          }
          break;
        }
        case 'blend': {
          if (id && graph.nodes[id]) {
            if (a.mode === 'off') {
              delete graph.nodes[id].blend;
            } else {
              const brec = { mode: String(a.mode || 'speed'), clips: Array.isArray(a.clips) ? [...a.clips] : [] };
              if (brec.mode === 'var_1d' || brec.mode === 'var_2d') {
                if (a.param_x) brec.param_x = String(a.param_x);
                if (a.param_y) brec.param_y = String(a.param_y);
                if (a.min_x !== undefined) brec.min_x = Number(a.min_x);
                if (a.max_x !== undefined) brec.max_x = Number(a.max_x);
                if (a.min_y !== undefined) brec.min_y = Number(a.min_y);
                if (a.max_y !== undefined) brec.max_y = Number(a.max_y);
              }
              graph.nodes[id].blend = brec;
            }
          }
          break;
        }
        case 'selector': {
          if (id && graph.nodes[id]) {
            if (!Array.isArray(a.clips) || a.clips.length === 0) {
              delete graph.nodes[id].selector;
            } else {
              graph.nodes[id].selector = { var_id: String(a.var_id || ''), clips: [...a.clips] };
            }
          }
          break;
        }
        case 'layer': {
          if (id && graph.nodes[id]) {
            const wvar = String(a.weight_var || '').trim();
            if (Number(a.weight || 0) === 0 && !wvar) {
              delete graph.nodes[id].layer;
            } else {
              const lrec = {
                clip: String(a.clip || ''),
                bone: String(a.bone || ''),
                weight: Number(a.weight ?? 0),
                additive: Boolean(a.additive),
              };
              if (wvar) lrec.weight_var = wvar;
              graph.nodes[id].layer = lrec;
            }
          }
          break;
        }
        case 'state_actions': {
          if (id && graph.nodes[id]) {
            if (a.on_enter_set && Object.keys(a.on_enter_set).length) graph.nodes[id].on_enter_set = { ...a.on_enter_set };
            else delete graph.nodes[id].on_enter_set;
            if (a.on_exit_set && Object.keys(a.on_exit_set).length) graph.nodes[id].on_exit_set = { ...a.on_exit_set };
            else delete graph.nodes[id].on_exit_set;
          }
          break;
        }
        case 'state_notify': {
          if (id && graph.nodes[id]) {
            if (a.enter_event) graph.nodes[id].enter_event = String(a.enter_event);
            else delete graph.nodes[id].enter_event;
            if (a.exit_event) graph.nodes[id].exit_event = String(a.exit_event);
            else delete graph.nodes[id].exit_event;
          }
          break;
        }
        case 'triggers': {
          if (id && graph.nodes[id]) {
            if (Array.isArray(a.items) && a.items.length) graph.nodes[id].triggers = a.items.map((t) => ({ ...t }));
            else delete graph.nodes[id].triggers;
          }
          break;
        }
        case 'state_script': {
          if (id && graph.nodes[id]) {
            const srec = {};
            for (const hk of SCRIPT_HOOKS) {
              if (a[hk]) srec[hk] = String(a[hk]);
            }
            if (Object.keys(srec).length) graph.nodes[id].script = srec;
            else delete graph.nodes[id].script;
          }
          break;
        }
        case 'state_note': {
          if (id && graph.nodes[id]) {
            const note = String(a.note || '').trim();
            if (note) graph.nodes[id].note = note;
            else delete graph.nodes[id].note;
          }
          break;
        }
        case 'variable': {
          if (!id) break;
          const vtype = String(a.type || inferVarType(a.value ?? false));
          const vrec = {
            id,
            name: String(a.name || id).trim(),
            type: vtype,
            value: vtype === 'bool' ? Boolean(a.value) : (vtype === 'int' ? Math.round(Number(a.value) || 0) : Number(a.value) || 0),
          };
          if (a.min !== undefined) vrec.min = Number(a.min);
          if (a.max !== undefined) vrec.max = Number(a.max);
          graph.variables[id] = vrec;
          break;
        }
        case 'erase_flag': {
          if (id) delete graph.variables[id];
          break;
        }
        case 'sm_config': {
          graph.start_mode = String(a.start_mode || 'default');
          if (a.sync_var !== undefined) graph.sync_var = String(a.sync_var);
          if (a.return_prev_event !== undefined) graph.return_prev_event = String(a.return_prev_event);
          if (a.random_trans_event !== undefined) graph.random_trans_event = String(a.random_trans_event);
          break;
        }
        case 'script_config': {
          const spath = String(a.path || '').trim();
          if (!spath) graph.script = null;
          else graph.script = { path: spath, enabled: a.enabled !== false };
          break;
        }
        case 'rig': {
          const r = { ...a };
          delete r.op;
          graph.rig = r;
          break;
        }
        case 'controls': {
          graph.controls = a.keys ? { ...a.keys } : null;
          graph.settings = a.settings ? { ...a.settings } : null;
          break;
        }
        case 'bones': {
          graph.bones = a.mapping ? { ...a.mapping } : null;
          break;
        }
        case 'link': {
          if (!id) break;
          const edge = {
            id,
            from: String(a.from || '*'),
            to: String(a.to || ''),
            when: String(a.when || 'event'),
            priority: Math.round(Number(a.priority || 0)),
            blend: Number(a.blend ?? 0.15),
            value: Number(a.value ?? 0),
          };
          if (a.key) edge.key = String(a.key);
          for (const opt of ['disabled', 'delay_state_change', 'uninterruptible', 'abut_end', 'allow_self']) {
            if (a[opt]) edge[opt] = true;
          }
          if (a.self_mode && a.self_mode !== 'continue') edge.self_mode = String(a.self_mode);
          if (Number(a.trigger_enter || 0) > 0) edge.trigger_enter = Number(a.trigger_enter);
          if (Number(a.trigger_exit || 0) > 0) edge.trigger_exit = Number(a.trigger_exit);
          if (String(a.event_name || '').trim()) edge.event_name = String(a.event_name).trim();
          if (String(a.note || '').trim()) edge.note = String(a.note).trim();
          graph.edges[id] = edge;
          break;
        }
        case 'unlink': {
          if (id) delete graph.edges[id];
          break;
        }
      }
      graph.revision++;
    }
  }

  // Infer character asset if not explicitly set via map_character
  if (!meta.characterAsset && fallbackFile) {
    const base = path.basename(fallbackFile, '.json');
    if (base) meta.characterAsset = base;
  }

  return { graph, bindings, meta };
}

export function serializeGraphToHistoryDocument(existingRaw, graph, bindings = {}, metaOverrides = {}) {
  const existingSteps = Array.isArray(existingRaw?.steps) ? existingRaw.steps : [];
  const preamble = [];
  for (const s of existingSteps) {
    if (!s || typeof s !== 'object') continue;
    if (['map_floor', 'map_lighting', 'map_camera', 'map_character', 'map_speed'].includes(s.tool)) {
      preamble.push(s);
    }
  }
  if (!preamble.some((s) => s.tool === 'map_character') && metaOverrides.characterAsset) {
    preamble.push({
      tool: 'map_character',
      arguments: { asset: String(metaOverrides.characterAsset) },
      source: 'MCP',
      delay: 0.0,
    });
  }

  const outSteps = [...preamble];
  const pushGraph = (args) => outSteps.push({ tool: 'map_graph', arguments: args, source: 'MCP', delay: 0.0 });
  pushGraph({ op: 'clear' });

  for (const [vid, v] of Object.entries(graph.variables || {})) {
    const vtype = v.type || inferVarType(v.value);
    const args = {
      op: 'variable',
      id: vid,
      name: String(v.name || vid),
      type: vtype,
      value: vtype === 'bool' ? Boolean(v.value) : (vtype === 'int' ? Math.round(Number(v.value) || 0) : Number(v.value) || 0),
    };
    if (v.min !== undefined) args.min = Number(v.min);
    if (v.max !== undefined) args.max = Number(v.max);
    pushGraph(args);
  }

  if (graph.start_mode || graph.sync_var || graph.return_prev_event || graph.random_trans_event) {
    const smArgs = { op: 'sm_config', start_mode: graph.start_mode || 'default' };
    if (graph.sync_var) smArgs.sync_var = graph.sync_var;
    if (graph.return_prev_event) smArgs.return_prev_event = graph.return_prev_event;
    if (graph.random_trans_event) smArgs.random_trans_event = graph.random_trans_event;
    pushGraph(smArgs);
  }
  if (graph.script?.path) {
    pushGraph({ op: 'script_config', path: graph.script.path, enabled: graph.script.enabled !== false });
  }
  if (graph.rig) {
    pushGraph({ op: 'rig', ...graph.rig });
  }
  if (graph.controls && graph.settings) {
    pushGraph({ op: 'controls', keys: graph.controls, settings: graph.settings });
  }
  if (graph.bones) {
    pushGraph({ op: 'bones', mapping: graph.bones });
  }

  const nodeIds = Object.keys(graph.nodes || {});
  for (const nid of nodeIds) {
    const nd = graph.nodes[nid];
    pushGraph({
      op: 'state',
      id: nid,
      name: String(nd.name || nid),
      x: Number(nd.x ?? 0),
      y: Number(nd.y ?? 0),
    });
    if (nd.group) pushGraph({ op: 'state_group', id: nid, group: String(nd.group) });
    if (nd.playback) pushGraph({ op: 'playback', id: nid, ...nd.playback });
    if (nd.physics) pushGraph({ op: 'physics', id: nid, ...nd.physics });
    if (nd.on_enter_set || nd.on_exit_set) {
      pushGraph({
        op: 'state_actions',
        id: nid,
        ...(nd.on_enter_set ? { on_enter_set: nd.on_enter_set } : {}),
        ...(nd.on_exit_set ? { on_exit_set: nd.on_exit_set } : {}),
      });
    }
    if (nd.enter_event || nd.exit_event) {
      pushGraph({
        op: 'state_notify',
        id: nid,
        enter_event: nd.enter_event || '',
        exit_event: nd.exit_event || '',
      });
    }
    if (Array.isArray(nd.triggers) && nd.triggers.length) {
      pushGraph({ op: 'triggers', id: nid, items: nd.triggers });
    }
    if (nd.script && Object.keys(nd.script).length) {
      pushGraph({ op: 'state_script', id: nid, ...nd.script });
    }
    const clip = bindings[nid] || nd.clip || '';
    if (clip) {
      outSteps.push({ tool: 'map_bind', arguments: { slot: nid, clip: String(clip) }, source: 'MCP', delay: 0.0 });
    }
  }

  // Blend / selector / layer reference other states, so emit after all states exist
  for (const nid of nodeIds) {
    const nd = graph.nodes[nid];
    if (nd.blend) pushGraph({ op: 'blend', id: nid, ...nd.blend });
    if (nd.selector) pushGraph({ op: 'selector', id: nid, ...nd.selector });
    if (nd.layer) pushGraph({ op: 'layer', id: nid, ...nd.layer });
  }

  for (const [eid, e] of Object.entries(graph.edges || {})) {
    const linkArgs = {
      op: 'link',
      id: eid,
      from: String(e.from || '*'),
      to: String(e.to || ''),
      when: String(e.when || 'event'),
      priority: Math.round(Number(e.priority || 0)),
      blend: Number(e.blend ?? 0.15),
      value: Number(e.value ?? 0),
    };
    if (e.key) linkArgs.key = String(e.key);
    for (const opt of ['disabled', 'delay_state_change', 'uninterruptible', 'abut_end', 'allow_self']) {
      if (e[opt]) linkArgs[opt] = true;
    }
    if (e.self_mode && e.self_mode !== 'continue') linkArgs.self_mode = e.self_mode;
    if (Number(e.trigger_enter || 0) > 0) linkArgs.trigger_enter = Number(e.trigger_enter);
    if (Number(e.trigger_exit || 0) > 0) linkArgs.trigger_exit = Number(e.trigger_exit);
    if (e.event_name) linkArgs.event_name = String(e.event_name);
    pushGraph(linkArgs);
  }

  if (graph.start && graph.nodes?.[graph.start]) {
    pushGraph({ op: 'start', id: graph.start });
  }

  const doc = {
    version: Number(existingRaw?.version || 3),
    steps: outSteps,
    cursor: outSteps.length,
    ...(existingRaw?.theme ? { theme: existingRaw.theme } : {}),
  };
  return doc;
}

export function loadHistoryFile(motionStudioRoot, fileName) {
  const clean = path.basename(String(fileName || '').trim());
  if (!clean || clean.includes('..') || !clean.endsWith('.json')) {
    return { ok: false, error: 'INVALID_FILENAME' };
  }
  const full = path.join(motionStudioRoot, 'Maps', 'History', clean);
  if (!fs.existsSync(full)) {
    return { ok: false, error: 'NOT_FOUND', file: clean };
  }
  const rawText = fs.readFileSync(full, 'utf-8');
  const rawObj = JSON.parse(rawText);
  const sha256 = computeSha256(rawText);
  const parsed = parseHistoryDocument(rawObj, clean);
  return {
    ok: true,
    file: clean,
    absPath: full,
    sha256,
    raw: rawObj,
    ...parsed,
  };
}

export function listCharacters(motionStudioRoot) {
  const histDir = path.join(motionStudioRoot, 'Maps', 'History');
  const assetsDir = path.join(motionStudioRoot, '.local-assets');
  const charsDir = path.join(motionStudioRoot, 'characters');
  const files = fs.existsSync(histDir)
    ? fs.readdirSync(histDir).filter((f) => f.endsWith('.json') && !f.includes('.conflict.')).sort()
    : [];

  return files.map((file) => {
    const id = path.basename(file, '.json');
    const loaded = loadHistoryFile(motionStudioRoot, file);
    const charName = loaded.ok && loaded.meta?.characterAsset ? loaded.meta.characterAsset : id;
    const glbPath = path.join(assetsDir, charName, 'rig.glb');
    const hasGlb = fs.existsSync(glbPath);
    const glbBytes = hasGlb ? fs.statSync(glbPath).size : 0;
    const physPath = path.join(charsDir, charName, 'physics.json');
    return {
      id: charName,
      historyFile: file,
      hasGlb,
      glbBytes,
      assetUrl: hasGlb ? `/api/asset?character=${encodeURIComponent(charName)}&file=rig.glb` : null,
      hasPhysics: fs.existsSync(physPath),
      stateCount: loaded.ok ? Object.keys(loaded.graph.nodes || {}).length : 0,
      edgeCount: loaded.ok ? Object.keys(loaded.graph.edges || {}).length : 0,
      varCount: loaded.ok ? Object.keys(loaded.graph.variables || {}).length : 0,
    };
  });
}
