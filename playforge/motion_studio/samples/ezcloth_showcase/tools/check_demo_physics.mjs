// No approval switch or baseline writer. Review changes outside the build.
import {createHash} from 'node:crypto';
import {readFileSync, readdirSync} from 'node:fs';
import {join} from 'node:path';
import {fileURLToPath, pathToFileURL} from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const approved = JSON.parse(readFileSync(new URL('./demo_physics_baseline.json', import.meta.url), 'utf8'));

export function checkDemo(base = root, expected = approved) {
  const pending = new Set(Object.keys(expected));
  const issues = [];
  function visit(dir) {
    for (const entry of readdirSync(join(base, dir), {withFileTypes:true})) {
      const key = dir + '/' + entry.name;
      if (entry.isSymbolicLink()) throw Error('Unreviewed link ' + key);
      if (entry.isDirectory()) { visit(key); continue; }
      if (!/\.(gd|gdshader|gdshaderinc|tscn|tres|[cm]?js)$/i.test(key)
          && key !== 'demo/cutting_mobile/index.html') continue;
      const text = readFileSync(join(base, key), 'utf8').replace(/\r\n/g, '\n');
      const hash = createHash('sha256').update(text).digest('hex');
      if (expected[key] !== hash) issues.push(key + ' ' + hash);
      pending.delete(key);
    }
  }
  visit('demo');
  visit('scripts');
  for (const key of pending) issues.push('Removed ' + key);
  if (issues.length) throw Error('Demo runtime changed. Review the diff. Custom physics requires prior user approval. See AGENTS.md.\n' + issues.join('\n'));
  return Object.keys(expected).length;
}

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url)
  console.log('Demo runtime baseline OK', checkDemo());
