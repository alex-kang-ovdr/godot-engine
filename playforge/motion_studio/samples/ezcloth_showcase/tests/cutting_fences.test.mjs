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

test('only fast blade releases use a transient compositor streak', () => {
  const elements = new Set();
  const fx = {};
  let reduced = false;
  const window = {};
  vm.runInNewContext(source, {
    window, innerWidth:390, innerHeight:680, location:{search:'?role=shogun'},
    Element:{prototype:{animate(){}}}, matchMedia:()=>({matches:reduced}),
    document:{
      body:{appendChild:el=>elements.add(el)},
      createElement:()=>({style:{}, animate(frames,options) {
        assert.equal(options.duration,160);
        assert(frames.every(frame=>Object.keys(frame).every(k=>['opacity','transform','offset'].includes(k))));
        return fx;
      }, remove(){elements.delete(this);}})
    },
    addEventListener(){}, URLSearchParams, AbortController,
    setTimeout(){}, clearTimeout(){}, fetch:async()=>({ok:false})
  });
  const release = window.CutBridge.bladeRelease;
  assert.equal(release(.1,.4,.9,.4,1400),0);
  assert.equal(release(.1,.4,.25,.4,450),0);
  assert.equal(release(.1,.4,.11,.4,5),0);
  assert.equal(elements.size,0);
  assert.equal(release(.1,.4,.9,.4,220),160);
  assert.equal(elements.size,1);
  fx.onfinish();
  assert.equal(elements.size,0);
  assert.equal(release(.9,.4,.1,.4,300),160);
  fx.oncancel();
  assert.equal(elements.size,0);
  reduced=true;
  assert.equal(release(.1,.4,.9,.4,200),0);
});
