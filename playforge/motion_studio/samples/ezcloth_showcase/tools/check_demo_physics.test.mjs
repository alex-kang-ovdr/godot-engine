import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync, mkdirSync, writeFileSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {checkDemo} from './check_demo_physics.mjs';

test('showcase runtime matches reviewed inventory', () => assert.ok(checkDemo() > 0));
test('runtime edits, new scripts and removals block packaging', t => {
  const base = mkdtempSync(join(tmpdir(), 'cloth-review-'));
  t.after(() => rmSync(base, {recursive:true, force:true}));
  for (const dir of ['demo','scripts']) mkdirSync(join(base, dir));
  const key = 'scripts/pose.gd';
  const file = join(base, key);
  const src = 'func step():\n    pass\n';
  const expected = {[key]:createHash('sha256').update(src).digest('hex')};
  const run = () => checkDemo(base, expected);
  writeFileSync(file, src.replaceAll('\n','\r\n'));
  assert.equal(run(), 1);
  writeFileSync(file, src.replace('pass', 'a += b * dt'));
  assert.throws(run, /scripts\/pose.gd/);
  writeFileSync(file, src);
  writeFileSync(join(base,'demo','helper.gd'), src);
  assert.throws(run, /demo\/helper.gd/);
  rmSync(file);
  assert.throws(run, /Removed scripts\/pose.gd/);
});
