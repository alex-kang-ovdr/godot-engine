// Render Material Lab PoC catalog preview JPEGs locally (960x540 + 160x90).
const fs = require('node:fs');
const path = require('node:path');
const cp = require('node:child_process');
const crypto = require('node:crypto');

const root = path.resolve(__dirname, '../../..');
const work = path.join(root, 'results/report_web');
const nprNodeModules = 'D:/Github/GoDotProjects-worktrees/Godot-Refactoring-NPR/playforge/yebis/results/npr_web/node_modules';
const { chromium } = require(require.resolve('playwright-core', { paths: [__dirname, work, nprNodeModules] }));

const out = path.join(work, 'previews');
fs.mkdirSync(out, { recursive: true });

const rows = JSON.parse(
  cp.execFileSync(
    'python',
    ['-X', 'utf8', '-c', 'from server import read_catalog; import json; print(json.dumps(read_catalog()))'],
    { cwd: __dirname, windowsHide: true, encoding: 'utf8', maxBuffer: 8e6 }
  )
);

const toDataUrl = file =>
  'data:image/' + (file.endsWith('.png') ? 'png' : 'jpeg') + ';base64,' + fs.readFileSync(file).toString('base64');

async function run() {
  const browser = await chromium.launch({
    executablePath: process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe',
    headless: true,
  });
  const manifest = {};
  const seen = new Set();
  try {
    const page = await browser.newPage({ viewport: { width: 960, height: 540 } });
    await page.setContent('<body style="margin:0"><canvas width="960" height="540" style="display:block"></canvas></body>');
    await page.addScriptTag({ path: path.join(__dirname, 'poc.js') });

    for (const a of rows) {
      const sourceDir = path.join(work, 'source', a.id);
      let sourceMap = {};
      if (fs.existsSync(path.join(sourceDir, 'sources.json'))) {
        sourceMap = JSON.parse(fs.readFileSync(path.join(sourceDir, 'sources.json'), 'utf8'));
      }
      const files = Object.keys(sourceMap)
        .filter(f => /^\d+\.(png|jpe?g)$/i.test(f))
        .filter(f => fs.existsSync(path.join(sourceDir, f)) && fs.statSync(path.join(sourceDir, f)).size < 4_000_000)
        .sort()
        .slice(0, 6)
        .map(f => ({ file: path.join(sourceDir, f), label: String(sourceMap[f] || f).replace(/\.uasset$/i, '') }));

      const godotShot = a.godot_shot && path.join(work, 'godot_shots', a.godot_shot + '.png');
      const hasGodot = Boolean(godotShot && fs.existsSync(godotShot));
      const type = hasGodot ? 'godot' : files.length ? 'gallery' : a.route === '관리 폴더' ? 'admin' : 'poc';
      const images = hasGodot
        ? [{ src: toDataUrl(godotShot), label: a.godot_shot }]
        : files.map(x => ({ src: toDataUrl(x.file), label: x.label }));

      const result = await page.evaluate(async ({ a, type, images }) => {
        const canvas = document.querySelector('canvas');
        const c = canvas.getContext('2d');
        canvas.width = 960;
        canvas.height = 540;

        const loaded = (await Promise.all(images.map(async item => {
          const im = new Image();
          im.src = item.src;
          try { await im.decode(); return { im, label: item.label }; } catch { return null; }
        }))).filter(Boolean);

        if (type === 'gallery') {
          const probe = document.createElement('canvas');
          probe.width = probe.height = 32;
          const g = probe.getContext('2d', { willReadFrequently: true });
          for (let i = loaded.length - 1; i >= 0; i--) {
            const image = loaded[i].im;
            g.clearRect(0, 0, 32, 32);
            g.drawImage(image, 0, 0, 32, 32);
            const v = g.getImageData(0, 0, 32, 32).data;
            let bright = 0, dark = 0;
            for (let j = 0; j < v.length; j += 4) {
              if (v[j + 3] < 70) continue;
              if (Math.max(v[j], v[j + 1], v[j + 2]) > 75) bright++;
              if (Math.min(v[j], v[j + 1], v[j + 2]) < 190) dark++;
            }
            if (bright < 30 || dark < 30 || Math.max(image.width / image.height, image.height / image.width) > 4.5) {
              loaded.splice(i, 1);
            }
          }
          if (!loaded.length) type = 'poc';
        }

        const bg = c.createLinearGradient(0, 0, 960, 540);
        bg.addColorStop(0, '#0c1c2e');
        bg.addColorStop(1, '#142c37');
        c.fillStyle = bg;
        c.fillRect(0, 0, 960, 540);

        function box(x, y, w, h, r, fill, stroke = null) {
          c.beginPath();
          c.roundRect(x, y, w, h, r);
          c.fillStyle = fill;
          c.fill();
          if (stroke) { c.strokeStyle = stroke; c.lineWidth = 1; c.stroke(); }
        }
        function text(str, x, y, size, col, weight = 600, max = 880) {
          c.fillStyle = col;
          c.font = `${weight} ${size}px "Malgun Gothic", sans-serif`;
          c.fillText(str, x, y, max);
        }

        if (type === 'godot') {
          c.drawImage(loaded[0].im, 0, 0, 960, 540);
        } else if (type === 'gallery') {
          text(`UNREAL ENGINE 5.4   /   ${a.category}   /   ${a.route}`, 40, 42, 15, '#72dbc6', 700);
          text(a.title, 40, 82, 28, '#ffffff', 700, 880);
          const cols = loaded.length < 4 ? loaded.length : 3;
          const nrows = Math.ceil(loaded.length / cols);
          const w = 880 / cols, h = 392 / nrows;
          loaded.forEach((entry, i) => {
            const x = 40 + (i % cols) * w;
            const y = 104 + Math.floor(i / cols) * h;
            box(x + 4, y + 4, w - 8, h - 8, 12, '#091522', '#1f4158');
            const im = entry.im;
            const padH = h - 34;
            const scale = Math.min((w - 22) / im.width, padH / im.height);
            c.drawImage(im, x + (w - im.width * scale) / 2, y + 8 + (padH - im.height * scale) / 2, im.width * scale, im.height * scale);
            text(entry.label, x + 12, y + h - 12, 12, '#a8c6d4', 600, w - 24);
          });
          const hlslText = a.custom_hlsl === 'Yes' ? 'Custom HLSL' : 'Standard Graph';
          text(`UE ${a.ue}  ·  ${a.uasset} uassets  ·  ${a.shading_models}  ·  ${hlslText}  ·  ${a.yebis_npr_link}`, 40, 520, 14, '#9ec4d4', 600, 880);
        } else if (type === 'admin') {
          text('UE 5.4   /   CONTENT STRUCTURE META', 48, 60, 16, '#80decb', 700);
          text(a.title, 48, 114, 34, '#ffffff', 700, 860);
          const nodes = ['External Actors', 'Collections / Dev', 'Catalog Exclusion'];
          nodes.forEach((n, i) => {
            const x = 48 + 305 * i;
            box(x, 195, 245, 148, 16, ['#224e72', '#196f67', '#534f8c'][i], '#78d8cb');
            text('0' + (i + 1), x + 20, 232, 16, '#b7e7ee', 700);
            text(n, x + 20, 295, 22, '#ffffff', 700, 205);
            if (i < 2) text('→', x + 258, 278, 30, '#ffffff', 700);
          });
          text(`UE ${a.ue}   /   ${a.uasset} assets   /   ${a.MiB} MiB`, 48, 466, 20, '#b2d1df', 600);
        } else {
          c.save();
          window.drawPoc(c, a, 1.4 + parseInt(a.id.slice(0, 4), 16) / 65535);
          c.restore();
          c.setTransform(1, 0, 0, 1, 0, 0);
          c.globalAlpha = 1;
          c.globalCompositeOperation = 'source-over';
          const badgeTitle = `웹 PoC · ${a.title} (${a.name})`;
          const bw = Math.min(920, 100 + badgeTitle.length * 13);
          box(20, 474, bw, 46, 10, 'rgba(8, 19, 30, 0.86)', 'rgba(85, 220, 198, 0.45)');
          text(badgeTitle, 36, 504, 18, '#ffffff', 600, bw - 32);
        }

        const pixels = c.getImageData(0, 0, 960, 460).data;
        const colors = new Set();
        for (let i = 0; i < pixels.length; i += 256) {
          colors.add((pixels[i] << 16) | (pixels[i + 1] << 8) | pixels[i + 2]);
        }
        const small = document.createElement('canvas');
        small.width = 160;
        small.height = 90;
        small.getContext('2d').drawImage(canvas, 0, 0, 160, 90);
        return { type, count: loaded.length, colors: colors.size, small: small.toDataURL('image/jpeg', 0.86).split(',')[1] };
      }, { a, type, images });

      if (result.colors < 8) throw new Error(`Low visual detail for ${a.name}: ${result.colors}`);
      const buffer = await page.screenshot({ type: 'jpeg', quality: 89 });
      const hash = crypto.createHash('sha256').update(buffer).digest('hex');
      if (seen.has(hash)) throw new Error(`Duplicate screenshot hash detected: ${a.name}`);
      seen.add(hash);
      fs.writeFileSync(path.join(out, a.id + '.jpg'), buffer);
      fs.writeFileSync(path.join(out, a.id + '-sm.jpg'), Buffer.from(result.small, 'base64'));
      manifest[a.id] = { type: result.type, count: result.count, hash };
    }

    fs.writeFileSync(path.join(out, 'manifest.json'), JSON.stringify(manifest, null, 2));
    const counts = Object.values(manifest).reduce((acc, m) => {
      acc[m.type] = (acc[m.type] || 0) + 1;
      return acc;
    }, {});
    console.log('Captured', seen.size, counts);
  } finally {
    await browser.close();
  }
}

run().catch(e => {
  console.error(e);
  process.exitCode = 1;
});
