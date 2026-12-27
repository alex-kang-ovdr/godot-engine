// Package a read-only experiment without editor controls or storage access.
import {cpSync, readFileSync, writeFileSync, existsSync, readdirSync} from 'node:fs';
import {resolve, join, relative, sep} from 'node:path';
import {stripDevOnly} from './strip_dev_only.mjs';
import {stripCuttingTechnicalDocs} from './strip_cutting_technical_docs.mjs';
import {readProfile} from './cutting_profile.mjs';
import {checkDemo} from './check_demo_physics.mjs';

checkDemo();

const [source, settings, destination = source + '-experiment'] = process.argv.slice(2);
if (!source || !settings || resolve(source) === resolve(destination)) throw Error('Expected editor directory, saved profile and separate output directory');
if (existsSync(join(destination,'docs'))) throw Error('Stale docs in release directory. Choose a clean destination.');
if (!existsSync(settings)) throw Error('Save the tuning profile before publishing.');
const profile = readProfile(settings);
if (!profile.walk || !profile.graphs || !Object.keys(profile.graphs).length)
  throw Error('Save walking settings and at least one character graph before publishing.');
// A stale stage can contain the controller uniforms without the vertex deformation.
const suitShader = stripDevOnly(readFileSync(new URL('../scripts/suit_tear.gdshader', import.meta.url),'utf8'),'suit_tear.gdshader');
const pack = readFileSync(join(source,'engine/index.pck'));
const entry = stripDevOnly(readFileSync(new URL('../demo/cutting_mobile/main.gd',import.meta.url),'utf8'),'main.gd');
if (!pack.includes(Buffer.from(entry)) || ['DEV_ONLY_', 'graph_open', 'walk_settings', 'soft_toggle', 'saveGraphs'].some(key=>pack.includes(key)))
  throw Error('Expected a stripped Godot package. Rebuild with -Experiment.');
if (!pack.includes(suitShader))
  throw Error('Rebuild the Cutting Lab PCK with the current suit shader before publishing.');
const shogunShader = readFileSync(new URL('../scripts/shogun_tear.gdshader', import.meta.url));
if (!pack.includes(shogunShader)) throw Error('Rebuild the Cutting Lab PCK with the current Shogun shader.');
const deformRoot = new URL('../../../../rendering/addons/playforge_material_deform/', import.meta.url);
for (const [folder,extension] of [['shaders','.gdshaderinc'],['runtime','.gd']]) {
  const dir = new URL(folder+'/',deformRoot);
  const files = readdirSync(dir).filter(name=>name.endsWith(extension));
  if (!files.length) throw Error('Missing Deform '+folder);
  for (const name of files) {
    if (!pack.includes(readFileSync(new URL(name,dir)))) throw Error('Stale Deform package: '+name);
  }
}
const html = readFileSync(join(source, 'index.html'), 'utf8');
const bridge = readFileSync(join(source, 'engine/bridge.js'), 'utf8');
if (!html.includes('<html lang="ko">') || !bridge.includes('const fixedProfile = null;'))
  throw Error('Expected editable Cutting Lab template');
const releaseHTML = stripCuttingTechnicalDocs(stripDevOnly(html,'index.html'))
  .replace('<html lang="ko">','<html lang="ko" data-fixed>');
const live = ['live_overlay.js','live_session.js'].map(file =>
  readFileSync(new URL('../demo/cutting_mobile/'+file,import.meta.url),'utf8')).join('\n');
const releaseBridge = live+'\n'+stripDevOnly(bridge,'bridge.js').replace('const fixedProfile = null;', () => 'const fixedProfile = '+JSON.stringify(profile)+';');
new Function(releaseBridge);
for (const match of releaseHTML.matchAll(/<script>([\s\S]*?)<\/script>/g)) new Function(match[1]);
// Keep stale exports, backup scripts and local profiles out of uploads.
const allowed = /^(?:assets\/(?:eve\.glb|tachy\.glb|shogun\.pck)|engine\/(?:cache-worker\.js|ezcloth(?:_sheet)?\.wasm|index(?:\.side|\.audio(?:\.position)?\.worklet)?\.(?:wasm|png|pck|js|html)))$/;
for (const item of ['assets','engine']) cpSync(join(source,item),join(destination,item),{
  recursive:true, filter:file=>{
    const path = relative(source,file).split(sep).join('/');
    return path === item || allowed.test(path);
  }
});
for (const name of ['loading-tachy.jpg','loading-eve.jpg','loading-shogun.jpg']) {
  const image = join(source,'docs','img',name);
  if (!existsSync(image)) throw Error('Missing startup image: '+name);
  cpSync(image,join(destination,'assets',name));
}
writeFileSync(join(destination,'index.html'),releaseHTML);
writeFileSync(join(destination,'engine/bridge.js'),releaseBridge);
console.log('Frozen experiment',resolve(destination),'saved graphs:',Object.keys(profile.graphs).join(', '));
