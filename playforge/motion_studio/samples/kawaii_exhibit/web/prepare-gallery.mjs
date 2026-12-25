import { copyFileSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const local = fileURLToPath(new URL('../../../local/', import.meta.url));
const base = join(local, 'kawaii-map');
const assets = resolve(process.env.KAWAII_ASSETS || 'D:/Github/GoDotProjects-worktrees/Godot-Refactoring-MotionStudio/playforge/motion_studio/samples/kawaii_official/.local-assets');
const demo = resolve(process.env.KAWAII_DEMO || join(local, 'ovdr-source/data/KawaiiDemo'));
const read = path => JSON.parse(readFileSync(path, 'utf8').replace(/^\uFEFF/, ''));
mkdirSync(base, {recursive:true});
copyFileSync(join(assets, 'ue_export/characters/S_Chain.glb'), join(base, 'Chain.bytes'));

// Read only the literal C.Views table. Never run Lua from an imported archive.
function parseViews(source) {
  const match = source.match(/C\.Views\s*=\s*(\{[\s\S]*\})\s*return C\s*$/);
  if (!match) throw Error('Missing KawaiiDemo C.Views');
  const lexer = /\s*("(?:\\.|[^"\\])*"|-?\d+(?:\.\d+)?|\w+|[{},=])/y;
  const tokens = [];
  while (lexer.lastIndex < match[1].length) {
    const pos = lexer.lastIndex;
    const t = lexer.exec(match[1]);
    if (!t) throw Error('Unsupported token at ' + pos);
    tokens.push(t[1]);
  }
  let i = 0;
  function value() {
    const t = tokens[i++];
    if (t !== '{') return JSON.parse(t);
    const keyed = tokens[i+1] === '=';
    const entries = keyed ? Object.create(null) : [];
    while (tokens[i] !== '}') {
      if (keyed) {
        const key = tokens[i++];
        if (tokens[i++] !== '=') throw Error('Expected field assignment');
        entries[key] = value();
      } else entries.push(value());
      if (tokens[i] === ',') i++;
      else if (tokens[i] !== '}') throw Error('Malformed table near token ' + i);
    }
    i++;
    return entries;
  }
  const views = value();
  if (i !== tokens.length || views.length !== 63) throw Error('Unexpected KawaiiDemo view table');
  return views;
}

const groups = ['','01 · 본 구성','02 · 물리 설정','03 · 충돌','04 · 외력과 중력','05 · 본 제약과 동기화','06 · 애니메이션 제어','07 · Kano'];
const models = {S_Chain:'Chain', GrayChan:'GrayChan', SKM_Skirt:'SkirtFinal', test_kano1:'Kano'};
const clips = {ThirdPersonIdle:'Idle',ThirdPersonRun:'Run',kano_run_cycle_for_UE:'Run',A_CheckSkirt:'CheckSkirt'};
const graphs = new Map();
const graphDir = join(demo, 'MotionGraphs');
for (const name of readdirSync(graphDir)) {
  const folder = join(graphDir,name);
  const profile = read(join(folder,'graph.modifiers.json'));
  const machine = read(join(folder,'graph.st.json'));
  if (profile.version !== 6 || profile.id !== machine.id) throw Error('Invalid graph ' + name);
  const state = machine.states[machine.initial];
  const clip = state?.clip?.split('/').pop().split('.')[0];
  if (clip && !clips[clip]) throw Error('Unmapped clip ' + clip);
  graphs.set(name, {profile, clip:clips[clip] || '', rate:state?.rate ?? 1});
}
const views = parseViews(readFileSync(join(demo,'Lua/KawaiiDemoConfig.lua'),'utf8'));
const stages = views.map(({id, title, desc, topic, items, ...camera}) => {
  const parts = items.filter(it=>it.kind === 'Part');
  const signs = parts.filter(p=>p.text).sort((a,b)=>a.p[1]-b.p[1]);
  const ordered = items.filter(it=>it.kind === 'PoseableMesh').sort((a,b)=>a.p[1]-b.p[1] || a.p[0]-b.p[0]);
  const rigs = ordered.map(({asset,graph,...rig}) => {
    const model = models[asset.split('.').pop()];
    if (!model || (graph && !graphs.has(graph))) throw Error('Unknown asset or graph ' + rig.name);
    const marker = signs.find(p=>Math.abs(p.p[1]-rig.p[1]) < 1);
    const label = (marker?.text || rig.name).replace(/\s+/g,' ') + (ordered.length > signs.length && marker ? ' · '+model : '');
    return {...rig, model, label, graph:graph||'', ...graphs.get(graph)};
  });
  const number = topic + '.' + Number(id.slice(-2));
  return {id, ...camera, group:groups[topic], title:number+' · '+title,
    description:desc, hint:signs.map(p=>p.text.replace(/\s+/g,' ')).join('  /  ') || title, parts, items:rigs};
});
const count = field => stages.reduce((n,s)=>n+s[field].length,0);
if (graphs.size!==119 || count('items')!==129 || count('parts')!==195) throw Error('Incomplete OVDR-18256 data');
console.log('PASS',stages.length,'views',count('items'),'rigs',count('parts'),'parts',graphs.size,'graphs');
writeFileSync(join(base,'gallery.json'),JSON.stringify(stages));
