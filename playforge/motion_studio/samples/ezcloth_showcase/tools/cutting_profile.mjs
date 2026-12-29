import { randomUUID } from 'node:crypto';
import { readFileSync, writeFileSync, renameSync, unlinkSync } from 'node:fs';
import { dirname, join } from 'node:path';

const MAX_BODY_BYTES = 64 * 1024;
const ROLES = ['eve', 'tachy', 'shogun'];
const PARTS = {
  eve: new Set(['hair', 'fringe', 'tie', 'chest']),
  tachy: new Set(['hair', 'chest']),
  shogun: new Set(['hair', 'armor', 'tassel', 'chest']),
};
const CURVES = new Set(['base', 'reference_pose', 'bend']);
const PARAMS = new Set(['standard_iterations','volume_iterations','stretch_iterations','bend_iterations','ref_iterations','wind_scale', 'fixed_pct', 'fixed_cm', 'standard', 'stretch', 'volume', 'volume_enabled', 'standard_enabled', 'stretch_enabled', 'ref_enabled', 'use_rest_pos', 'reference_mode', 'bend_enabled', 'bend_angle', 'min_normal', 'min_cm']);

function isObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function finiteIn(value, min, max) {
  return typeof value === 'number' && Number.isFinite(value) && value >= min && value <= max;
}

function validCurve(curve) {
  if (!isObject(curve) || !Array.isArray(curve.points) || curve.points.length < 3 || curve.points.length > 5) return false;
  if (Object.keys(curve).some(key => !['points', 'y_min', 'y_max'].includes(key))) return false;
  if (Object.hasOwn(curve, 'y_min') && !finiteIn(curve.y_min, 0, 1)) return false;
  if (Object.hasOwn(curve, 'y_max') && !finiteIn(curve.y_max, 0, 1)) return false;
  if (curve.y_min !== undefined && curve.y_max !== undefined && curve.y_min > curve.y_max) return false;
  let previous = -1;
  for (const point of curve.points) {
    if (!isObject(point) || Object.keys(point).some(key => !['x', 'y'].includes(key)) || Object.keys(point).length !== 2 || !finiteIn(point.x, 0, 1) || !finiteIn(point.y, 0, 1) || point.x - previous < 0.029) return false;
    previous = point.x;
  }
  return curve.points[0].x === 0 && curve.points.at(-1).x === 1;
}

const boneLimits = { stiffness:1, damping:1, alpha:1, angle:180, sync:2, soft_mm:33 };
function validPart(part, id) {
  if (!isObject(part) || ('fixed_cm' in part && 'fixed_pct' in part)) return false;
  for (const [key, value] of Object.entries(part)) {
    if (key === 'bone') {
      if (id !== 'chest' || !isObject(value) || !Object.entries(value).every(([k,v]) =>
          k === 'enabled' ? typeof v === 'boolean' : Object.hasOwn(boneLimits,k) && finiteIn(v,0,boneLimits[k]))) return false;
    } else if (key === 'contact') {
      if (!isObject(value)) return false;
      const {depth, radius, use, useDepth} = value;
      if (useDepth !== undefined && (depth === undefined || !Array.isArray(useDepth) || useDepth.length !== 4 ||
          useDepth[0] !== 0 || useDepth[3] !== 1 || !useDepth.every((t,i) => finiteIn(t,0,1) && (!i || t > useDepth[i-1])))) return false;
      const count = depth === undefined ? 4 : depth?.length;
      if (Object.keys(value).length !== (depth === undefined ? 2 : useDepth === undefined ? 3 : 4)) return false;
      if (depth !== undefined && (!Array.isArray(depth) || count < 2 || count > 512 ||
          !depth.every((t,i) => finiteIn(t,0,1) && (!i || t > depth[i-1])))) return false;
      if (!Array.isArray(radius) || radius.length !== count || !radius.every(v => finiteIn(v,0,5))) return false;
      if (!Array.isArray(use) || use.length !== (useDepth === undefined ? count : 4) || !use.every(v => v === 0 || v === 1)) return false;
    } else if (key === 'colliders') {
      if (!isObject(value) || Object.keys(value).some(k => !['bone','cloth','vcp','layout'].includes(k))) return false;
      if (!Object.entries(value).every(([k,ids]) => k === "layout" ? ids === 2 : Array.isArray(ids) && ids.every(v => Number.isInteger(v) && v >= 0) && new Set(ids).size === ids.length)) return false;
    } else if (key === 'virtual_collision_mode') {
      if (!Number.isInteger(value) || !finiteIn(value, -1, 2)) return false;
    } else if (PARAMS.has(key)) {
      if (key === 'use_rest_pos') {
        if (id !== 'chest' || typeof value !== 'boolean') return false;
      } else if (key === 'reference_mode') {
        if (id !== 'chest' || !['rest', 'skinned'].includes(value)) return false;
      } else if (key.endsWith('_iterations')) {
        if (!Number.isInteger(value) || !finiteIn(value,1,3)) return false;
      } else if (key === 'wind_scale') {
        if (!finiteIn(value, 0, 2)) return false;
      } else if (key === 'fixed_cm') {
        if (!finiteIn(value, 0, 1000)) return false;
      } else if (key === 'fixed_pct') {
        if (!finiteIn(value, 0, 100)) return false;
      } else if (key === 'standard' || key === 'stretch' || key === 'volume') {
        if (!finiteIn(value, 0, 1)) return false;
      } else if (key === 'bend_angle') {
        if (!finiteIn(value, 1, 180)) return false;
      } else if (key === 'min_normal' || key === 'bend_enabled' || key === 'standard_enabled' || key === 'stretch_enabled' || key === 'ref_enabled' || key === 'volume_enabled') {
        if (typeof value !== 'boolean') return false;
      } else if (!finiteIn(value, 0, 10)) return false;
    } else if (CURVES.has(key)) {
      if (!validCurve(value)) return false;
    } else {
      return false;
    }
  }
  return true;
}

function validGraphs(graphs) {
  if (!isObject(graphs)) return false;
  for (const [role, parts] of Object.entries(graphs)) {
    if (!ROLES.includes(role) || !isObject(parts)) return false;
    for (const [part, data] of Object.entries(parts)) {
      if (!PARTS[role].has(part) || !validPart(data, part)) return false;
    }
  }
  return true;
}

function validWalk(walk) {
  const ranges = [[0, 2], [0.5, 2], [0.5, 2]];
  const validValues = values => Array.isArray(values) && values.length === 9 &&
    values.every((value, index) => finiteIn(value, ...ranges[index % 3]));

  // Keep the original walk schema intact for existing saved profiles.
  if (isObject(walk) && Object.hasOwn(walk, 'enabled')) {
    if (Object.keys(walk).some(k => !['enabled', 'values', 'parts'].includes(k)) ||
        typeof walk.enabled !== 'boolean' || !validValues(walk.values)) return false;
    return !Object.hasOwn(walk, 'parts') || [1, 2, 3].includes(walk.parts);
  }

  if (!isObject(walk) || Object.keys(walk).length !== 3 ||
      Object.keys(walk).some(k => !['parts', 'hip', 'thigh'].includes(k)) ||
      !Number.isInteger(walk.parts) || !finiteIn(walk.parts, 0, 3)) return false;

  const validSegment = segment => isObject(segment) && Object.keys(segment).length === 3 &&
    Object.keys(segment).every(k => ['values', 'offset', 'range'].includes(k)) &&
    validValues(segment.values) && Array.isArray(segment.offset) && segment.offset.length === 3 &&
    segment.offset.every(value => finiteIn(value, -10, 10)) && finiteIn(segment.range, 0.5, 1.5);
  return validSegment(walk.hip) && validSegment(walk.thigh);
}

function validProfile(profile) {
  if (!isObject(profile)) return false;
  for (const key of Object.keys(profile)) if (!['walk', 'graphs'].includes(key)) return false;
  if (Object.hasOwn(profile, 'walk') && !validWalk(profile.walk)) return false;
  if (Object.hasOwn(profile, 'graphs') && !validGraphs(profile.graphs)) return false;
  return true;
}

function clone(value) {
  return JSON.parse(JSON.stringify(value));
}

export function readProfile(file) {
  let source;
  try {
    source = readFileSync(file, 'utf8');
  } catch (error) {
    if (error?.code === 'ENOENT') return {};
    throw error;
  }
  let parsed;
  try { parsed = JSON.parse(source); } catch { throw new Error('Malformed cutting profile JSON'); }
  // The former two selectors allowed 1..8. Upgrade on read without rewriting the file.
  if (isObject(parsed?.graphs)) for (const parts of Object.values(parsed.graphs)) {
    if (!isObject(parts)) continue;
    for (const part of Object.values(parts)) {
      if (!isObject(part)) continue;
      for (const key of ['standard_iterations','volume_iterations']) {
        if (Number.isInteger(part[key]) && finiteIn(part[key],4,8)) part[key] = 3;
      }
    }
  }
  if (!validProfile(parsed)) throw new Error('Invalid cutting profile data');
  return parsed;
}

function mergeProfile(current, body) {
  const merged = clone(current);
  if (Object.hasOwn(body, 'walk')) merged.walk = clone(body.walk);
  if (Object.hasOwn(body, 'graphs')) {
    merged.graphs ??= {};
    const { role, graphs } = body;
    merged.graphs[role] ??= {};
    for (const [part, data] of Object.entries(graphs)) merged.graphs[role][part] = clone(data);
  }
  return merged;
}

function writeAtomic(file, value) {
  const temporary = join(dirname(file), `.${process.pid}-${randomUUID()}.tmp`);
  try {
    writeFileSync(temporary, `${JSON.stringify(value, null, 2)}\n`, { flag: 'wx' });
    renameSync(temporary, file);
  } catch (error) {
    try { unlinkSync(temporary); } catch {}
    throw error;
  }
}

function send(res, status, value) {
  const payload = `${JSON.stringify(value)}\n`;
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(payload),
    'cache-control': 'no-store',
  });
  res.end(payload);
}

function sameOrigin(req) {
  const origin = req.headers.origin;
  const host = req.headers.host;
  if (typeof origin !== 'string' || typeof host !== 'string') return false;
  try {
    const parsed = new URL(origin);
    const protocol = req.socket?.encrypted ? 'https:' : 'http:';
    const forwardedProto = String(req.headers['x-forwarded-proto'] ?? '').split(',')[0].trim().toLowerCase();
    const cloudflareHttps = protocol === 'http:' && forwardedProto === 'https' && parsed.protocol === 'https:' &&
      /\.trycloudflare\.com$/i.test(parsed.hostname) && parsed.host.toLowerCase() === host.toLowerCase();
    return parsed.origin === origin && parsed.host.toLowerCase() === host.toLowerCase() && (parsed.protocol === protocol || cloudflareHttps);
  } catch {
    return false;
  }
}

export function handleProfile(req, res, file) {
  let pathname;
  try { pathname = new URL(req.url, 'http://localhost').pathname; } catch { return false; }
  if (pathname !== '/api/cutting-profile') return false;

  if (req.method === 'GET') {
    try { send(res, 200, readProfile(file)); }
    catch { send(res, 500, { error: 'invalid_profile_file' }); }
    return true;
  }
  if (req.method !== 'POST') {
    res.setHeader('allow', 'GET, POST');
    send(res, 405, { error: 'method_not_allowed' });
    return true;
  }
  if (!sameOrigin(req)) {
    send(res, 403, { error: 'same_origin_required' });
    return true;
  }
  if (!/^application\/json(?:\s*;\s*charset\s*=\s*(?:utf-8|utf8))?\s*$/i.test(String(req.headers['content-type'] ?? ''))) {
    send(res, 415, { error: 'application_json_required' });
    return true;
  }
  const declared = Number(req.headers['content-length']);
  if (Number.isFinite(declared) && declared > MAX_BODY_BYTES) {
    send(res, 413, { error: 'body_too_large' });
    req.resume();
    return true;
  }

  let size = 0;
  const chunks = [];
  let done = false;
  const fail = (status, error) => {
    if (done) return;
    done = true;
    send(res, status, { error });
    req.resume();
  };
  req.on('data', chunk => {
    if (done) return;
    size += chunk.length;
    if (size > MAX_BODY_BYTES) return fail(413, 'body_too_large');
    chunks.push(chunk);
  });
  req.on('error', () => fail(400, 'invalid_request'));
  req.on('end', () => {
    if (done) return;
    done = true;
    let body;
    try { body = JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { return send(res, 400, { error: 'invalid_json' }); }
    const isWalk = isObject(body) && Object.keys(body).length === 1 && Object.hasOwn(body, 'walk') && validWalk(body.walk);
    const isGraphs = isObject(body) && Object.keys(body).length === 2 && Object.hasOwn(body, 'role') && Object.hasOwn(body, 'graphs') && ROLES.includes(body.role) && validGraphs({ [body.role]: body.graphs });
    if (!isWalk && !isGraphs) return send(res, 400, { error: 'invalid_profile' });
    try {
      const merged = mergeProfile(readProfile(file), body);
      writeAtomic(file, merged);
      send(res, 200, merged);
    } catch (error) {
      if (error?.message === 'Malformed cutting profile JSON' || error?.message === 'Invalid cutting profile data') {
        return send(res, 500, { error: 'invalid_profile_file' });
      }
      send(res, 500, { error: 'profile_write_failed' });
    }
  });
  return true;
}
