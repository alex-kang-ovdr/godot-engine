import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '../../../..');
const MANIFEST_PATH = path.join(__dirname, '..', 'data', 'characters_manifest.json');
const EXP_DIR = path.join(REPO_ROOT, 'hub', 'web', 'user', 'Experiments', 'Godot-Material-MMD');
const OUT_SHOTS_DIR = path.join(EXP_DIR, 'shots', 'face_regions');
const OUT_JSON_PATH = path.join(EXP_DIR, 'data', 'face-regions-shots.json');

const GODOT_BASE = process.env.GODOT_RENDER_URL || 'http://127.0.0.1:18521';

const PALETTE = [
  { id: '01', rgb: [255, 0, 128], hex: '#ff0080', label: '우측(+X) 측면 · 귀' },
  { id: '02', rgb: [0, 0, 128], hex: '#000080', label: '좌측(-X) 측면 · 귀 · 콧대' },
  { id: '03', rgb: [128, 255, 128], hex: '#80ff80', label: '이마 · 상단 · 목 중앙 · 눈' },
  { id: '04', rgb: [128, 255, 255], hex: '#80ffff', label: '볼 · 하단 · 턱 · 쇄골' },
  { id: '05', rgb: [128, 128, 0], hex: '#808000', label: '눈썹 · 윗입술 · 턱밑 · 턱각' },
  { id: '06', rgb: [0, 0, 255], hex: '#0000ff', label: '좌측(-X) 목 · 어깨' },
  { id: '07', rgb: [255, 0, 255], hex: '#ff00ff', label: '우측(+X) 목 · 어깨' },
  { id: '08', rgb: [128, 128, 255], hex: '#8080ff', label: '아랫입술' },
  { id: '09', rgb: [128, 0, 128], hex: '#800080', label: '뒤통수 · 뒷목 상단' },
  { id: '10', rgb: [128, 0, 255], hex: '#8000ff', label: '뒷목 하단 · 목덜미' },
];

const DIRECTIONS = [
  {
    key: 'front',
    label: '정면 (0°)',
    shortLabel: '정면',
    charYawDeg: 0,
    keyYawDeg: -30,
    keyPitchDeg: 10,
    desc: '이마(03)·볼(04)·콧대(02)·입술(05/08)·턱밑(05) 정면 경계',
  },
  {
    key: 'side_a',
    label: '측면 A (+X · -60°)',
    shortLabel: '측면 A',
    charYawDeg: -60,
    keyYawDeg: 25,
    keyPitchDeg: 5,
    desc: '우측 측면(01)·귀·턱선 쐐기(05)·볼 전환',
  },
  {
    key: 'side_b',
    label: '측면 B (-X · +60°)',
    shortLabel: '측면 B',
    charYawDeg: 60,
    keyYawDeg: -35,
    keyPitchDeg: 5,
    desc: '좌측 측면(02)·콧대 음영·귀·볼 전환',
  },
  {
    key: 'back',
    label: '후면 (+Y · 180°)',
    shortLabel: '후면',
    charYawDeg: 180,
    keyYawDeg: 145,
    keyPitchDeg: 5,
    desc: '뒤통수(09)·뒷목 하단(10)·어깨(06/07)',
  },
];

const LAYER_QS = {
  asis: 'style=0&preset=0&mode=lit&key=1&sky=1&agx=0&ft_preset=0&ft_nmode=0&ft_nblend=0&ft_skin=0&ft_smooth=0&ft_pitch=0&ft_mouth=0&ft_sss=0&ft_fshw=1&ft_omask=0&diag=0',
  tobe: 'style=0&preset=0&mode=lit&key=1&sky=1&agx=0&ft_preset=1&ft_nmode=5&ft_nblend=0.78&ft_skin=1&ft_smooth=1&ft_soft=0.15&ft_pitch=0.60&ft_mouth=0.10&ft_sss=0.14&ft_fshw=0.85&ft_omask=1&diag=0',
  zones: 'style=0&preset=0&mode=lit&key=1&sky=1&agx=0&ft_preset=0&diag=7',
};

async function fetchShot(url, outPath) {
  const res = await fetch(url, { signal: AbortSignal.timeout(25000) });
  if (!res.ok) {
    throw new Error(`HTTP ${res.status} for ${url}`);
  }
  const ms = Number(res.headers.get('x-render-ms') || 0);
  const buf = Buffer.from(await res.arrayBuffer());
  if (buf.length < 1000) {
    throw new Error(`Suspiciously small WebP (${buf.length}B) for ${url}`);
  }
  fs.writeFileSync(outPath, buf);
  return { bytes: buf.length, renderMs: ms };
}

async function main() {
  const healthRes = await fetch(`${GODOT_BASE}/health`, { signal: AbortSignal.timeout(5000) });
  if (!healthRes.ok) throw new Error(`Godot daemon unhealthy: HTTP ${healthRes.status}`);
  const health = await healthRes.json();
  if (!health.ok) throw new Error(`Godot health not ok: ${JSON.stringify(health)}`);

  fs.mkdirSync(OUT_SHOTS_DIR, { recursive: true });
  fs.mkdirSync(path.dirname(OUT_JSON_PATH), { recursive: true });

  const manifest = JSON.parse(fs.readFileSync(MANIFEST_PATH, 'utf8'));
  const characters = manifest.characters || [];
  const tStart = Date.now();
  const outChars = {};
  let totalFiles = 0;

  for (const ch of characters) {
    const slug = ch.slug;
    outChars[slug] = {
      displayName: ch.display_name || slug,
      collection: ch.collection || '',
      directions: {},
    };
    const chStart = Date.now();
    for (const dir of DIRECTIONS) {
      const dirEntry = {
        asis: `shots/face_regions/${slug}_${dir.key}_asis.webp`,
        tobe: `shots/face_regions/${slug}_${dir.key}_tobe.webp`,
        zones: `shots/face_regions/${slug}_${dir.key}_zones.webp`,
        stats: {},
      };
      for (const layer of ['zones', 'asis', 'tobe']) {
        const extra = layer === 'zones'
          ? `char_yaw_deg=${dir.charYawDeg}`
          : `char_yaw_deg=${dir.charYawDeg}&key_yaw_deg=${dir.keyYawDeg}&key_pitch_deg=${dir.keyPitchDeg}`;
        const url = `${GODOT_BASE}/render?slug=${encodeURIComponent(slug)}&view=face&${LAYER_QS[layer]}&${extra}&fmt=webp&q=0.90`;
        const outPath = path.join(OUT_SHOTS_DIR, `${slug}_${dir.key}_${layer}.webp`);
        const info = await fetchShot(url, outPath);
        dirEntry.stats[layer] = info;
        totalFiles++;
      }
      outChars[slug].directions[dir.key] = dirEntry;
    }
    console.log(`CAPTURED ${slug} (12 webps, ${Date.now() - chStart}ms)`);
  }

  const payload = {
    schemaVersion: 1,
    generatedAt: new Date().toISOString(),
    renderer: health.engine || 'godot-4.7.2-vulkan',
    view: 'face',
    width: 900,
    height: 900,
    format: 'webp',
    quality: 0.9,
    shotCount: totalFiles,
    asisParams: LAYER_QS.asis,
    tobeParams: LAYER_QS.tobe,
    zonesParams: LAYER_QS.zones,
    palette: PALETTE,
    directions: DIRECTIONS,
    characters: outChars,
  };
  fs.writeFileSync(OUT_JSON_PATH, JSON.stringify(payload, null, 2) + '\n', 'utf8');
  console.log(`DONE total=${totalFiles} webps in ${((Date.now() - tStart) / 1000).toFixed(1)}s -> ${OUT_JSON_PATH}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
