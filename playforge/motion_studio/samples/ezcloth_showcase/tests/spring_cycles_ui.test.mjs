import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import vm from 'node:vm';

test('spring cycle buttons send Off, x1, x2, x3 as iteration values for all five springs', () => {
  const html = readFileSync(new URL('../demo/cutting_mobile/index.html', import.meta.url), 'utf8');
  assert.doesNotMatch(html, /iteration-controls|data-passes/);
  for (const key of ['standard','stretch','volume','ref','bend'])
    assert.match(html, new RegExp(`data-spring-cycle="${key}"`));
  assert.match(html, /\.spring-field\.wind-field\s*\{\s*grid-column:1\s*\/\s*-1/);

  const start = html.indexOf('const restPosToggle =');
  const end = html.indexOf('const minToggle =', start);
  assert.ok(start >= 0 && end > start, 'spring cycle controller block exists');
  const buttons = ['standard','stretch','volume','ref','bend'].map(key => ({
    dataset:{springCycle:key},
    attributes:{'aria-valuenow':key === 'volume' ? '0' : '1'},
    addEventListener(type,fn) { this[type] = fn; },
    setAttribute(key,value) { this.attributes[key] = value; },
    getAttribute(key) { return this.attributes[key] ?? null; },
    querySelector() { return this.count ??= {textContent:''}; },
  }));
  const restPosToggle = {addEventListener(){},setAttribute(){}};
  const fields = new Map();
  const part = {
    standard_iterations:1, stretch_iterations:1, volume_iterations:0,
    ref_iterations:1, bend_iterations:1, volume_enabled:false,
  };
  const sent = [];
  const state = vm.createContext({
    simGraphPanel:{querySelectorAll:()=>buttons}, restPosToggle,
    graphData:{tie:part}, graphPart:'tie', activePartKey:()=> 'tie',
    find:id=>id === '#rest-pos-toggle' ? restPosToggle : fields.get(id) ?? (fields.set(id,{}),fields.get(id)),
    sendValue:(...args)=>sent.push(args),
  });
  vm.runInContext(html.slice(start,end),state);

  for (let i=0;i<5;i++) buttons[0].click({stopPropagation(){}});
  assert.deepEqual(sent.map(([command,payload])=>[command,payload.value]),[
    ['ez_standard_iterations_set',2], ['ez_standard_iterations_set',3],
    ['ez_standard_iterations_set',0], ['ez_standard_iterations_set',1],
    ['ez_standard_iterations_set',2],
  ]);
  assert.equal(part.standard_enabled,true);
  assert.equal(part.standard_iterations,2);
  assert.equal(buttons[0].count.textContent,'x2');
  assert.equal(buttons[0].attributes['aria-pressed'],'true');
  assert.equal(fields.get('#standard-slider').disabled,false);

  buttons[2].click({stopPropagation(){}});
  assert.equal(sent.at(-1)[0],'ez_volume_iterations_set');
  assert.equal(sent.at(-1)[1].part,'tie');
  assert.equal(sent.at(-1)[1].value,1);
  assert.equal(part.volume_enabled,true);

  buttons[0].click({stopPropagation(){}});
  buttons[0].click({stopPropagation(){}});
  assert.equal(sent.at(-1)[0],'ez_standard_iterations_set');
  assert.equal(sent.at(-1)[1].value,0);
  assert.equal(part.standard_enabled,false);
  assert.equal(buttons[0].attributes['aria-pressed'],'false');
  assert.equal(buttons[0].count.textContent,'Off');
  assert.equal(fields.get('#standard-slider').disabled,true);
});

test('engine graph state reads iteration counts for every cycle button', () => {
  const html = readFileSync(new URL('../demo/cutting_mobile/index.html', import.meta.url), 'utf8');
  const fields = ['standard','stretch','volume','ref','bend'];
  for (const key of fields)
    assert.match(html, new RegExp(`${key}_iterations:\\s*Number\\(ezGraphs\\[pid\\]\\.${key}_iterations \\?\\? 1\\)`));
});
