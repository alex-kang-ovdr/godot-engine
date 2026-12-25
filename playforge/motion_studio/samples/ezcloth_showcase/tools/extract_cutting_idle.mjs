import { readFile, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const source = resolve(process.argv[2] ?? `${root}/local/nm/fighter_motions.json`);
const output = resolve(process.argv[3] ?? `${root}/local/cutting_idle.json`);
// 이브·타키·쇼군 공통 3종 모션(대기/질주/공격) 구성을 위해 fighter_motions.json에서 6개 클립을 추출한다.
const keys = [
  'eve/Eve_Sword_Beta_Idle',
  'eve/Proto_Lockon_Walk_Forward',
  'eve/P_Eve_Sword_Normal_LightAttack1_Connect1_Rfront',
  'tachy/P_Eve_Tachy_Idle',
  'tachy/P_Eve_Tachy_Battle_Walk',
  'tachy/P_Eve_Tachy_Normal_LightAttack3',
];
const data = JSON.parse(await readFile(source, 'utf8'));
const clips = {};
for (const key of keys) {
  const clip = data.clips?.[key];
  if (!clip || clip.character !== key.split('/')[0] || !clip.frames?.length) {
    throw new Error(`Missing or invalid source clip: ${key} (${source})`);
  }
  // 비루프 공격 클립도 쇼케이스에서 연속 재생되도록 loop=true로 저장한다.
  clips[key] = { ...clip, loop: true };
}
const extracted = {
  schemaVersion: 1,
  source: data.source ?? source,
  clipOrder: keys,
  clips,
};
await writeFile(output, JSON.stringify(extracted), 'utf8');
console.log(`Extracted ${keys.length} motion clips -> ${output}`);
