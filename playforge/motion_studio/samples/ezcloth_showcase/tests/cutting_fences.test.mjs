import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import vm from 'node:vm';

const source = readFileSync(new URL('../demo/cutting_mobile/bridge.js', import.meta.url), 'utf8');

test('GPU fences bound outstanding draws and recover after a slow frame', () => {
  const pending = new Set();
  let now = 0;
  const gl = {
    TIMEOUT_EXPIRED: 1,
    fenceSync() {
      const fence = {ready:false};
      pending.add(fence);
      return fence;
    },
    clientWaitSync(fence, flags, timeout) {
      assert.equal(timeout, 0);
      return fence.ready ? 2 : this.TIMEOUT_EXPIRED;
    },
    deleteSync(fence) { assert(pending.delete(fence)); }
  };
  const window = {};
  vm.runInNewContext(source, {
    window, document:{getElementById:()=>({getContext:()=>gl})},
    performance:{now:()=>now}, location:{search:'?role=shogun'},
    addEventListener(){}, URLSearchParams, AbortController,
    setTimeout(){}, clearTimeout(){}, fetch:async()=>({ok:false})
  });
  const bridge = window.CutBridge;
  bridge.cutSubmitted();
  assert.equal(bridge.cutPending(false),true);
  for (let i=0; i<4; i++) {
    now += 16;
    for (const fence of pending) fence.ready = true;
    assert.equal(bridge.cutPending(false),false);
    bridge.cutSubmitted();
  }
  now += 16;
  assert.equal(bridge.cutPending(false),false);
  bridge.cutSubmitted();
  assert.equal(pending.size,2);
  assert.equal(bridge.cutPending(false),true);
  bridge.cutSubmitted();
  assert.equal(pending.size,2);
  now += 40;
  assert.equal(bridge.cutPending(false),true);
  assert.equal(bridge.cutPending(true),false);
  assert.equal(pending.size,0);
  bridge.cutSubmitted();
  assert.equal(bridge.cutPending(false),true);
  now += 501;
  assert.equal(bridge.cutPending(false),false);
  assert.equal(pending.size,0);
});
