import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {stripCuttingTechnicalDocs} from '../tools/strip_cutting_technical_docs.mjs';
import {stripDevOnly} from '../tools/strip_dev_only.mjs';

test('release HTML strips technical description UI and handlers while source stays intact', () => {
  const source = readFileSync(new URL('../demo/cutting_mobile/index.html',import.meta.url),'utf8');
  assert.match(source,/id="tech-docs-btn"/);
  assert.match(source,/id="tech-docs-modal"/);
  const release = stripCuttingTechnicalDocs(stripDevOnly(source,'index.html'));
  assert.doesNotMatch(release,/tech-docs|data-doc|DOC_URLS|\.\/docs\//);
  assert.match(release,/url\("\.\/assets\/loading-tachy\.jpg"\)/);
  assert.match(release,/id="actor-btn"/);
  assert.match(release,/id="engine"/);
  for (const match of release.matchAll(/<script>([\s\S]*?)<\/script>/g)) new Function(match[1]);
});

test('release packaging and publishing omit docs artifacts and sync targets', () => {
  const freeze = readFileSync(new URL('../tools/freeze_cutting.mjs',import.meta.url),'utf8');
  const publish = readFileSync(new URL('../tools/publish_cutting_web.ps1',import.meta.url),'utf8');
  assert.match(freeze,/stripCuttingTechnicalDocs\(stripDevOnly\(html,'index\.html'\)\)/);
  assert.doesNotMatch(freeze,/path === 'docs\/img'|\['assets','docs','engine'\]/);
  assert.match(freeze,/loading-tachy\.jpg/);
  assert.match(publish,/foreach \(\$dir in 'engine','assets'\)/);
  assert.doesNotMatch(publish,/\$dir in [^\r\n]*'docs'/);
});
