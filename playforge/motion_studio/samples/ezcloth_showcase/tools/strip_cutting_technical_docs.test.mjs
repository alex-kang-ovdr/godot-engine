import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {stripDevOnly} from './strip_dev_only.mjs';
import {stripCuttingTechnicalDocs} from './strip_cutting_technical_docs.mjs';

test('fixed release preserves the actor selector and loading images without guides', () => {
  const source = readFileSync(new URL('../demo/cutting_mobile/index.html', import.meta.url),'utf8');
  assert.match(source, /id="tech-docs-btn"/);
  const html = stripCuttingTechnicalDocs(stripDevOnly(source,'index.html'));
  assert.doesNotMatch(html, /tech-docs|docs-btn|data-doc|\.\/docs\/|기술 설명/);
  assert.match(html, /class="header-btn" id="actor-btn"/);
  assert.match(html, /\.header-btn \{/);
  assert.match(html, /assets\/loading-shogun\.jpg/);
});
