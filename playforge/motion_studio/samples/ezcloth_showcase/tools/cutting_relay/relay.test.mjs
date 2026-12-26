import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { WebSocket } from 'ws';
import { createRelay } from './server.mjs';

const origin = 'https://playhub-dev-2611.web.app';
const join = role => ({ type: 'join', role });
const input = (tool, phase, x = 0.5) => ({
  type: 'input', tool, phase, x, y: 0.25, view: [1, 0, 0.1, 1, 1.5, 0],
});

async function room(t, options) {
  const relay = createRelay(options);
  relay.server.listen(0, '127.0.0.1');
  await once(relay.server, 'listening');
  t.after(relay.close);
  const host = '127.0.0.1:' + relay.server.address().port;
  const open = (opts = {}, path = '/live') => new WebSocket('ws://' + host + path, { origin, ...opts });
  async function connect(role, opts) {
    const ws = open(opts);
    const messages = on(ws, 'message');
    await once(ws, 'open');
    const client = {
      ws,
      send: msg => ws.send(JSON.stringify(msg)),
      next: async () => JSON.parse((await messages.next()).value[0].toString()),
    };
    if (role) {
      client.send(join(role));
      client.initial = await client.next();
      client.id = client.initial.id;
      assert.match(client.id, /^[\w-]{8}$/);
    }
    return client;
  }
  return { host, open, connect };
}

const verify = (name, fn) => test(name, { timeout: 5000 }, fn);

verify('health route, exact origin, strict path, room capacity and local opt-in', async t => {
  const { host, open, connect } = await room(t, { maxClients: 1 });
  const response = await fetch('http://' + host + '/healthz');
  assert.equal(response.status, 200);
  assert.equal(await response.text(), 'ok\n');
  assert.equal((await fetch('http://' + host + '/')).status, 404);
  async function rejected(ws, status) {
    const [error] = await once(ws, 'error');
    assert.match(error.message, new RegExp('response: ' + status));
  }
  for (const invalid of [undefined, 'null', origin + '.example.com', origin + '/', 'http://localhost:8080']) {
    await rejected(open({ origin: invalid }), 403);
  }
  await rejected(open({}, '/live?role=eve'), 404);
  await connect('eve');
  await rejected(open(), 503);
  const local = await room(t, { allowLocal: true });
  for (const name of ['localhost', '127.0.0.1']) {
    await local.connect('eve', { origin: 'http://' + name + ':18530' });
  }
  await rejected(local.open({ origin: 'http://127.0.0.1:65536' }), 403);
  await rejected(local.open({ origin: 'http://localhost.example:1000' }), 403);
});

verify('presence includes self, totals span roles, input stays in role and never echoes', async t => {
  const { connect } = await room(t);
  const a = await connect('eve');
  assert.deepEqual(a.initial, { type: 'presence', id: a.id, total: 1, count: 1, role: 'eve', peers: [a.id] });
  const b = await connect('eve');
  const c = await connect('tachy');
  assert.notEqual(a.id, b.id);
  assert.deepEqual(await a.next(), { ...a.initial, total: 2, count: 2, peers: [a.id, b.id] });
  assert.equal((await a.next()).total, 3);
  assert.equal((await b.next()).total, 3);
  assert.deepEqual(c.initial, { type: 'presence', id: c.id, total: 3, count: 1, role: 'tachy', peers: [c.id] });
  const hover = { ...input('hair', 'hover', -1), y: 2, view: [0.2, -9999, 9999, -10, 0.01, 0] };
  a.send(hover);
  assert.deepEqual(await b.next(), { ...hover, id: a.id, role: 'eve' });
  b.send(join('shogun'));
  assert.equal((await a.next()).type, 'presence');
  assert.equal((await c.next()).type, 'presence');
  assert.equal((await b.next()).role, 'shogun');
  b.ws.close();
  assert.equal((await a.next()).total, 2);
});

verify('exclusive tools reject only matching role and tool, while suit and hair run in parallel', async t => {
  const { connect } = await room(t);
  const a = await connect('shogun');
  const b = await connect('shogun');
  await a.next();
  const c = await connect('eve');
  await a.next();
  await b.next();
  for (const tool of ['press', 'pull', 'water']) {
    a.send(input(tool, 'down'));
    assert.equal((await b.next()).phase, 'down');
    b.send(input(tool, 'down'));
    assert.deepEqual(await b.next(), { type: 'reject', tool });
    b.send(input(tool, 'move'));
    b.send(input(tool, 'up'));
    c.send(input(tool, 'down'));
  }
  const d = await connect('eve');
  await c.next();
  await a.next();
  await b.next();
  for (const tool of ['press', 'pull', 'water']) {
    c.send(input(tool, 'move'));
    assert.equal((await d.next()).id, c.id);
  }
  for (const tool of ['suit', 'hair']) {
    a.send(input(tool, 'down'));
    b.send(input(tool, 'down'));
    assert.deepEqual(await a.next(), { ...input(tool, 'down'), id: b.id, role: 'shogun' });
    assert.deepEqual(await b.next(), { ...input(tool, 'down'), id: a.id, role: 'shogun' });
  }
  for (const tool of ['press', 'pull', 'water']) {
    a.send(input(tool, 'up'));
    assert.equal((await b.next()).phase, 'up');
    b.send(input(tool, 'down'));
    assert.equal((await a.next()).tool, tool);
    b.send(input(tool, 'cancel'));
    assert.equal((await a.next()).phase, 'cancel');
  }
});

verify('rejoin and disconnect cancel active tools before the presence change', async t => {
  const { connect } = await room(t);
  const a = await connect('eve');
  const b = await connect('eve');
  await a.next();
  for (const tool of ['press', 'suit']) {
    a.send(input(tool, 'down'));
    await b.next();
  }
  a.send(join('tachy'));
  for (const tool of ['press', 'suit']) {
    assert.deepEqual(await b.next(), { ...input(tool, 'cancel'), id: a.id, role: 'eve' });
  }
  assert.equal((await b.next()).count, 1);
  assert.equal((await a.next()).role, 'tachy');
  a.send(join('eve'));
  await b.next();
  await a.next();
  b.send(input('press', 'down'));
  assert.equal((await a.next()).id, b.id);
  b.ws.terminate();
  assert.equal((await a.next()).phase, 'cancel');
  assert.equal((await a.next()).total, 1);
});

verify('moves renew a lease and expiry cancels at the last position', async t => {
  const { connect } = await room(t, { leaseMs: 300 });
  const a = await connect('tachy');
  const b = await connect('tachy');
  await a.next();
  a.send(input('pull', 'down'));
  await b.next();
  await delay(180);
  a.send(input('pull', 'move', 0.9));
  assert.equal((await b.next()).phase, 'move');
  await delay(160);
  b.send(input('pull', 'down'));
  assert.equal((await b.next()).type, 'reject');
  assert.deepEqual(await b.next(), { ...input('pull', 'cancel', 0.9), id: a.id, role: 'tachy' });
  b.send(input('pull', 'down'));
  assert.equal((await a.next()).id, b.id);
});

verify('invalid roles, spoofed fields, out-of-range coordinates and malformed packets fail closed', async t => {
  const { connect } = await room(t);
  const good = input('press', 'down');
  const invalid = [join('other'), { ...join('eve'), id: 'spoof' }, null, [], {},
    { ...good, id: 'fake' }, { ...good, role: 'tachy' }, { ...good, phase: 'start' },
    { ...good, tool: 'tie' }, { ...good, x: '1' }, { ...good, y: -1.1 }, { ...good, x: 2.01 },
    { ...good, view: [1, 0] }, { ...good, view: null }];
  for (const [i, value] of [6.1, 10000, -10000, 11, 0, null].entries()) {
    invalid.push({ ...good, view: good.view.with(i, value) });
  }
  for (const msg of invalid) {
    const client = await connect('eve');
    client.send(msg);
    assert.equal((await once(client.ws, 'close'))[0], 1008, JSON.stringify(msg));
  }
  for (const [data, code] of [[JSON.stringify(good), 1008], ['{', 1007], [Buffer.from('a'), 1003], ['x'.repeat(1025), 1009]]) {
    const client = await connect();
    client.ws.send(data);
    assert.equal((await once(client.ws, 'close'))[0], code);
  }
});

verify('heartbeat drops unresponsive clients and unjoined sockets expire', async t => {
  const { connect } = await room(t, { heartbeatMs: 70, joinMs: 60 });
  const a = await connect('eve');
  const b = await connect('eve', { autoPong: false });
  await a.next();
  const idle = await connect();
  assert.equal((await once(idle.ws, 'close'))[0], 1006);
  assert.equal((await a.next()).total, 1);
  assert.notEqual(b.ws.readyState, WebSocket.OPEN);
});

verify('bursts of joins and pointer messages are bounded', async t => {
  const { connect } = await room(t);
  for (const msg of [join('eve'), input('hair', 'hover')]) {
    const client = await connect('eve');
    const closed = once(client.ws, 'close');
    for (let i = 0; i < 300; i++) client.send(msg);
    assert.equal((await closed)[0], 1006);
  }
});
