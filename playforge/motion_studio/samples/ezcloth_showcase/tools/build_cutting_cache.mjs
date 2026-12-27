import { createHash } from 'node:crypto';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const root = process.argv[2];
const digest = bytes => createHash('sha256').update(bytes).digest('hex');
const versions = {};
for (const path of ['index.js', 'index.wasm', 'index.side.wasm', 'index.pck',
  'ezcloth.wasm', 'ezcloth_sheet.wasm', '../assets/eve.glb', '../assets/tachy.glb',
  '../assets/shogun.pck']) {
  const file = join(root, 'engine', path);
  if (existsSync(file)) versions[path] = digest(readFileSync(file));
}
const worker = readFileSync(new URL('../demo/cutting_mobile/cache-worker.js', import.meta.url), 'utf8')
  .replace('/* CUT_VERSIONS */ {}', JSON.stringify(versions));
writeFileSync(join(root, 'engine', 'cache-worker.js'), worker);
const page = join(root, 'index.html');
const html = readFileSync(page, 'utf8');
if (!html.includes('cache-worker.js?v=')) throw Error('Cache bootstrap missing');
writeFileSync(page, html.replace(/cache-worker\.js\?v=[a-z0-9]+/, 'cache-worker.js?v=' + digest(worker).slice(0,20)));
