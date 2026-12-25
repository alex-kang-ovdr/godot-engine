const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');

const source = fs.readFileSync(path.join(__dirname, '../demo/cutting_mobile/bridge.js'), 'utf8');

function harness() {
  const listeners = new Map();
  const messages = [];
  const canvas = { tagName: 'CANVAS', setPointerCapture() {} };
  const context = {
    parent: { postMessage: message => messages.push(message) },
    location: { origin: 'http://test' },
    innerWidth: 1000,
    innerHeight: 500,
    window: {},
    document: { querySelector: () => canvas, getElementById: () => null },
    fetch: () => Promise.resolve({ ok: false }),
    console,
    MutationObserver: class {},
    WebAssembly: {},
    WebGL2RenderingContext: function() {},
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    }
  };
  vm.runInNewContext(source, context, { filename: 'bridge.js' });
  function fire(type, props) {
    const event = { type, target: canvas, preventDefault() {}, ...props };
    for (const listener of listeners.get(type) || []) listener(event);
  }
  const drain = () => JSON.parse(context.window.CutBridge.drain());
  const setTool = tool => context.window.CutBridge.state(JSON.stringify({ tool }));
  return { fire, drain, setTool };
}

function down(id, x, y, pointerType = 'touch') {
  return { pointerId: id, pointerType, clientX: x, clientY: y, button: 0, buttons: 1 };
}
function move(id, x, y, pointerType = 'touch', buttons = 1) {
  return { pointerId: id, pointerType, clientX: x, clientY: y, button: 0, buttons, movementX: 0, movementY: 0 };
}
const events = h => h.drain().map(event => event.map(value => typeof value === 'number' ? Number(value.toFixed(6)) : value));

{
  const h = harness();
  h.setTool('pull');
  h.fire('pointerdown', down(1, 100, 100));
  assert.deepEqual(events(h), [['down', 0.1, 0.2]], 'pull touch down stays at its original point');
  h.fire('pointermove', move(1, 300, 200));
  assert.deepEqual(events(h), [['move', 0.2, 0.3]], 'pull touch move uses midpoint of down and current');
  h.fire('pointerup', move(1, 500, 400));
  assert.deepEqual(events(h), [['up', 0.3, 0.5]], 'pull touch up uses midpoint of down and current');
}

{
  const h = harness();
  h.setTool('pull');
  h.fire('pointerdown', down(2, 100, 100, 'mouse'));
  h.fire('pointermove', move(2, 300, 200, 'mouse'));
  h.fire('pointerup', move(2, 500, 300, 'mouse'));
  assert.deepEqual(events(h), [['down', 0.1, 0.2], ['move', 0.3, 0.4], ['up', 0.5, 0.6]], 'pull mouse coordinates remain unchanged');
}

{
  const h = harness();
  h.setTool('suit');
  h.fire('pointerdown', down(3, 100, 100));
  h.fire('pointermove', move(3, 300, 200));
  h.fire('pointerup', move(3, 500, 300));
  assert.deepEqual(events(h), [['down', 0.1, 0.2], ['move', 0.3, 0.4], ['up', 0.5, 0.6]], 'suit touch coordinates remain unchanged');
}

{
  const h = harness();
  h.setTool('pull');
  h.fire('pointerdown', down(4, 100, 100));
  h.fire('pointerdown', down(5, 300, 100));
  h.fire('pointermove', move(5, 400, 100));
  h.fire('pointerup', move(5, 400, 100));
  h.fire('pointerup', move(4, 100, 100));
  assert.deepEqual(events(h), [['down', 0.1, 0.2], ['cancel'], ['orbit', 0.05, 0, 0.666667], ['sync']], 'multi touch still cancels and orbits');
}

console.log('PASS pull pointer bridge');
