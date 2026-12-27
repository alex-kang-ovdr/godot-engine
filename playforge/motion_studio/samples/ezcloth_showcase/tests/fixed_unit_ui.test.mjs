import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import vm from 'node:vm';

test('fixed-point title only switches display units until a range edit', () => {
  const html = readFileSync(new URL('../demo/cutting_mobile/index.html', import.meta.url), 'utf8');
  assert.match(html, /<button[^>]+id="fixed-unit"[^>]*>고정점 선택/);
  const code = html.slice(html.indexOf('const fixedUnitButton ='), html.indexOf('function syncSprings()'));
  const controls = new Map();
  function find(id) {
    if (!controls.has(id)) controls.set(id, {
      addEventListener(event, fn) { this[event] = fn; },
      matches() { return false; }, setAttribute() {}, querySelector() { return this.unit ??= {}; },
      get valueAsNumber() { return Number(this.value); },
    });
    return controls.get(id);
  }
  const sent = [];
  const state = vm.createContext({
    find, document:{}, graphPart:'tie', activePartKey:()=>state.graphPart,
    fixedUnit:'pct', fixedUnitRole:'eve', fixedUnitSelection:'',
    graphData:{tie:{fixed_pct:25,fixed_span_cm:24}}, sendValue:(...args)=>sent.push(args),
  });
  vm.runInContext(code+'\nsyncFixedRange();',state);
  const sync = html.slice(html.indexOf('function syncGraphStateFromEngine('), html.indexOf('function selectGraph('));
  Object.assign(state,{graphDrag:false, GRAPH_KEYS:[], sanitizeUiCurve:v=>v, simGraphPanel:{hidden:true}});
  vm.runInContext(sync,state);
  state.syncGraphStateFromEngine({hair:{fixed_cm:4,fixed_span_cm:26}},'base','hair','tachy');
  assert.equal(state.fixedUnit,'cm');
  state.syncGraphStateFromEngine({tie:{fixed_pct:25,fixed_span_cm:24}},'base','tie','eve');
  assert.equal(state.fixedUnit,'pct');
  vm.runInContext('syncFixedRange()',state);
  const button = find('#fixed-unit'), field = find('#fixed_pct-value');
  button.click();
  assert.equal(button.unit.textContent,'cm');
  assert.equal(field.value,'6');
  assert.equal(sent.length,0);
  assert.equal(state.graphData.tie.fixed_pct,25);
  assert.equal(state.graphData.tie.fixed_cm,null);
  field.value='3.5';
  field.change();
  assert.equal(sent[0][0],'ez_fixed_cm_set');
  assert.equal(sent[0][1].value,3.5);
  button.click();
  assert.equal(sent.length,1);
  assert.equal(state.graphData.tie.fixed_cm,3.5);
  field.value='0';
  field.change();
  assert.equal(sent[1][0],'ez_fixed_pct_set');
  assert.equal(state.graphData.tie.fixed_cm,null);
});
