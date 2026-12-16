/* Standalone interactive PoC canvas visualizer for PlayForge Material Lab catalog.
 * API: window.drawPoc(ctx, item, tSeconds) on a 960x540 canvas.
 */
(() => {
  'use strict';
  const W = 960, H = 540;
  const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
  const hash = s => {
    let h = 2166136261;
    const str = String(s || '');
    for (let i = 0; i < str.length; i++) h = Math.imul(h ^ str.charCodeAt(i), 16777619);
    return h >>> 0;
  };
  const rand = seed => {
    let x = seed >>> 0;
    return () => {
      x += 0x6D2B79F5;
      let z = x;
      z = Math.imul(z ^ (z >>> 15), z | 1);
      z ^= z + Math.imul(z ^ (z >>> 7), z | 61);
      return ((z ^ (z >>> 14)) >>> 0) / 4294967296;
    };
  };
  const rr = (c, x, y, w, h, r, fill, stroke = null, lw = 1.5) => {
    c.beginPath();
    c.roundRect(x, y, w, h, r);
    if (fill) { c.fillStyle = fill; c.fill(); }
    if (stroke) { c.strokeStyle = stroke; c.lineWidth = lw; c.stroke(); }
  };
  const ellipse = (c, x, y, rx, ry, fill, stroke = null, lw = 1.5) => {
    c.beginPath();
    c.ellipse(x, y, rx, ry, 0, 0, Math.PI * 2);
    if (fill) { c.fillStyle = fill; c.fill(); }
    if (stroke) { c.strokeStyle = stroke; c.lineWidth = lw; c.stroke(); }
  };
  const grad = (c, x0, y0, x1, y1, stops) => {
    const g = c.createLinearGradient(x0, y0, x1, y1);
    for (const [p, col] of stops) g.addColorStop(p, col);
    return g;
  };
  function backdrop(c, seed, t, c0, c1, c2) {
    c.fillStyle = grad(c, 0, 0, 0, H, [[0, c0], [0.6, c1], [1, c2]]);
    c.fillRect(0, 0, W, H);
    c.save();
    c.globalAlpha = 0.09;
    c.strokeStyle = '#7ce6d8';
    c.lineWidth = 1;
    for (let x = 30; x < W; x += 48) { c.beginPath(); c.moveTo(x, 0); c.lineTo(x, H); c.stroke(); }
    for (let y = 30; y < H; y += 48) { c.beginPath(); c.moveTo(0, y); c.lineTo(W, y); c.stroke(); }
    c.restore();
    const r = rand(seed);
    for (let i = 0; i < 45; i++) {
      ellipse(c, r() * W, r() * 380, 1 + r() * 1.4, 1 + r() * 1.4, `rgba(170,245,235,${0.08 + r() * 0.2})`);
    }
    const gx = 180 + ((t * 36) % 600);
    const rg = c.createRadialGradient(gx, 110, 8, gx, 110, 220);
    rg.addColorStop(0, 'rgba(65,230,200,0.12)');
    rg.addColorStop(1, 'rgba(65,230,200,0)');
    c.fillStyle = rg;
    c.fillRect(0, 0, W, H);
  }
  function drawBustSilhouette(c, cx, cy, scale, fill, stroke, lw = 2.5) {
    c.save();
    c.translate(cx, cy);
    c.scale(scale, scale);
    c.beginPath();
    c.moveTo(-95, 130);
    c.quadraticCurveTo(-110, 40, -68, 12);
    c.quadraticCurveTo(-34, -4, -22, -16);
    c.lineTo(-20, -35);
    c.bezierCurveTo(-52, -45, -56, -122, 0, -126);
    c.bezierCurveTo(56, -122, 52, -45, 20, -35);
    c.lineTo(22, -16);
    c.quadraticCurveTo(34, -4, 68, 12);
    c.quadraticCurveTo(110, 40, 95, 130);
    c.closePath();
    if (fill) { c.fillStyle = fill; c.fill(); }
    if (stroke) { c.strokeStyle = stroke; c.lineWidth = lw; c.stroke(); }
    c.restore();
  }
  function drawAnime(c, s, t) {
    backdrop(c, s, t, '#141d34', '#223254', '#0f1829');
    const r = rand(s), hue = Math.floor(r() * 360);
    const colLit = `hsl(${hue},78%,72%)`, colMid = `hsl(${hue},55%,48%)`, colDeep = `hsl(${(hue + 28) % 360},48%,26%)`;
    const lx = Math.sin(t * 0.9) * 90;
    for (let k = 0; k < 3; k++) {
      const x = 225 + k * 255, y = 265, rad = 96;
      ellipse(c, x, y, rad + 5, rad + 5, '#0b101e');
      c.save(); c.beginPath(); c.arc(x, y, rad, 0, Math.PI * 2); c.clip();
      c.fillStyle = colDeep; c.fillRect(x - rad, y - rad, rad * 2, rad * 2);
      ellipse(c, x - 18 + lx * 0.35, y - 16, rad * 0.92, rad * 0.92, colMid);
      ellipse(c, x - 34 + lx * 0.55, y - 34, rad * 0.65, rad * 0.62, colLit);
      // Stylized anisotropic specular crescent
      c.beginPath();
      c.ellipse(x - 16 + lx * 0.45, y - 34, 48, 12, -0.35, 0, Math.PI * 2);
      c.fillStyle = 'rgba(255,250,235,0.88)';
      c.fill();
      c.restore();
      ellipse(c, x, y, rad, rad, null, k === 1 ? '#57e3c9' : '#121828', 4);
    }
    // 4-tone ramp strip
    [colDeep, colMid, colLit, '#fff6e4'].forEach((sw, i) => {
      rr(c, 225 + i * 130, 412, 114, 24, 6, sw, '#d9f0ec', 1);
    });
  }
  function drawOutline(c, s, t) {
    backdrop(c, s, t, '#102235', '#1b3b52', '#0b1824');
    const pulse = 5 + Math.sin(t * 1.8) * 2.5;
    drawBustSilhouette(c, 320, 315, 1.32, '#080e16', '#56f0d0', pulse + 5);
    drawBustSilhouette(c, 320, 315, 1.28, '#e8eef5', '#0b101b', 3);
    drawBustSilhouette(c, 650, 290, 0.96, '#274463', '#6ca4df', 4);
    drawBustSilhouette(c, 650, 290, 0.94, '#b8cae0', '#2b4770', 2);
    // Width gauge bar
    rr(c, 160, 438, 640, 12, 6, '#102130', '#3d6b80', 1);
    rr(c, 160, 438, clamp(260 + pulse * 35, 80, 640), 12, 6, '#2cd8bd');
  }
  function drawMToon(c, s, t) {
    backdrop(c, s, t, '#181c38', '#2c315a', '#11162a');
    const hue = (hash(String(s)) % 360);
    const rg = c.createRadialGradient(450, 220, 15, 480, 260, 185);
    rg.addColorStop(0, '#ffffff');
    rg.addColorStop(0.28, `hsl(${hue},72%,74%)`);
    rg.addColorStop(0.68, `hsl(${(hue + 20) % 360},55%,44%)`);
    rg.addColorStop(1, '#12182d');
    drawBustSilhouette(c, 480, 310, 1.36, rg, '#6de5ff', 3.5);
    // MatCap probe sphere on side
    const mx = 740, my = 225, mr = 72;
    const mg = c.createRadialGradient(mx - 22, my - 26, 6, mx, my, mr);
    mg.addColorStop(0, '#fff9ef');
    mg.addColorStop(0.45, `hsl(${hue},82%,64%)`);
    mg.addColorStop(0.85, '#192a4c');
    mg.addColorStop(1, '#6ef2ff');
    ellipse(c, mx, my, mr, mr, mg, '#88f3ff', 2);
    // Rim highlight arc
    c.beginPath();
    c.arc(mx, my, mr - 6, -0.8 + Math.sin(t) * 0.2, 0.9 + Math.sin(t) * 0.2);
    c.strokeStyle = 'rgba(255,255,255,0.85)';
    c.lineWidth = 4;
    c.stroke();
  }
  function drawEye(c, s, t) {
    backdrop(c, s, t, '#0b1828', '#152c44', '#08111c');
    const gx = Math.sin(t * 1.1) * 10, gy = Math.cos(t * 0.7) * 5;
    for (const [idx, cx] of [[0, 315], [1, 645]]) {
      const hue = idx === 0 ? 196 : 36;
      ellipse(c, cx, 260, 128, 128, '#f0eff4', '#2e4e68', 3);
      c.save();
      c.beginPath(); c.arc(cx + gx, 260 + gy, 72, 0, Math.PI * 2); c.clip();
      const ig = c.createRadialGradient(cx + gx, 260 + gy, 16, cx + gx, 260 + gy, 72);
      ig.addColorStop(0, `hsl(${hue},90%,72%)`);
      ig.addColorStop(0.7, `hsl(${hue + 14},75%,38%)`);
      ig.addColorStop(1, '#07111e');
      ellipse(c, cx + gx, 260 + gy, 72, 72, ig);
      for (let a = 0; a < 36; a++) {
        const ang = (a / 36) * Math.PI * 2;
        c.beginPath();
        c.moveTo(cx + gx + Math.cos(ang) * 24, 260 + gy + Math.sin(ang) * 24);
        c.lineTo(cx + gx + Math.cos(ang) * 66, 260 + gy + Math.sin(ang) * 66);
        c.strokeStyle = 'rgba(255,255,255,0.22)';
        c.lineWidth = 1.5;
        c.stroke();
      }
      ellipse(c, cx + gx, 260 + gy, 24, 24, '#05080d');
      c.restore();
      ellipse(c, cx + gx - 22, 260 + gy - 26, 13, 9, 'rgba(255,255,255,0.92)');
    }
  }
  function drawHair(c, s, t) {
    backdrop(c, s, t, '#181422', '#2b2034', '#0e111d');
    const shift = Math.sin(t * 1.1) * 18;
    for (let i = 0; i < 11; i++) {
      const x = 190 + i * 58;
      const g = grad(c, x, 85, x, 430, [
        [0, '#2b1614'], [0.35 + shift * 0.002, '#693424'],
        [0.44 + shift * 0.002, '#ffe9d4'], [0.54 + shift * 0.002, '#9e4c30'],
        [0.64 + shift * 0.002, '#ef965d'], [1, '#241212']
      ]);
      rr(c, x - 24, 92 + (i % 3) * 14, 48, 320, 24, g, 'rgba(255,215,180,0.28)', 1);
    }
  }
  function drawSkin(c, s, t) {
    backdrop(c, s, t, '#1c1522', '#2d1f2e', '#11131e');
    const lx = Math.sin(t * 0.8) * 35;
    // Left SSS sphere
    const lg = c.createRadialGradient(270 + lx, 220, 12, 315, 255, 135);
    lg.addColorStop(0, '#ffd4be');
    lg.addColorStop(0.45, '#e89074');
    lg.addColorStop(0.72, '#c83424');
    lg.addColorStop(1, '#34131c');
    ellipse(c, 315, 260, 122, 122, lg, '#ff8e72', 2);
    // Right Lambert sphere
    const rg = c.createRadialGradient(600 + lx, 220, 12, 645, 255, 135);
    rg.addColorStop(0, '#ffd4be');
    rg.addColorStop(0.48, '#b57b65');
    rg.addColorStop(0.75, '#4c3836');
    rg.addColorStop(1, '#1a161a');
    ellipse(c, 645, 260, 122, 122, rg, '#7f8c9a', 2);
  }
  function drawRim(c, s, t) {
    backdrop(c, s, t, '#0c1c30', '#16354c', '#091522');
    const pulse = 0.7 + 0.3 * Math.sin(t * 2);
    drawBustSilhouette(c, 480, 315, 1.35, '#19324b', `rgba(70,235,255,${pulse})`, 8);
    drawBustSilhouette(c, 480, 315, 1.32, '#224568', '#ffffff', 2);
    // Directional light azimuth ring
    const ang = t * 0.9;
    ellipse(c, 480 + Math.cos(ang) * 210, 240 + Math.sin(ang) * 120, 14, 14, '#7bf7ff', '#ffffff', 2);
  }
  function drawThinFilm(c, s, t) {
    backdrop(c, s, t, '#101830', '#1d2d4e', '#0a1222');
    for (let k = 0; k < 3; k++) {
      const cx = 230 + k * 250, cy = 260, rad = 98;
      const g = c.createRadialGradient(cx - 28, cy - 32, 6, cx, cy, rad);
      const off = (t * 45 + k * 90 + (s % 120)) % 360;
      g.addColorStop(0, '#ffffff');
      g.addColorStop(0.28, `hsl(${off},88%,65%)`);
      g.addColorStop(0.65, `hsl(${(off + 110) % 360},85%,52%)`);
      g.addColorStop(1, `hsl(${(off + 220) % 360},90%,48%)`);
      ellipse(c, cx, cy, rad, rad, g, 'rgba(200,245,255,0.65)', 2);
    }
  }
  function drawGalaxy(c, s, t) {
    backdrop(c, s, t, '#09091f', '#1c1240', '#060918');
    c.save();
    drawBustSilhouette(c, 480, 320, 1.4, null, '#8c6eff', 3);
    c.clip();
    const g = c.createRadialGradient(480 + Math.sin(t * 0.5) * 30, 230, 10, 480, 260, 210);
    g.addColorStop(0, '#5ad6ff');
    g.addColorStop(0.45, '#7228c8');
    g.addColorStop(1, '#090720');
    c.fillStyle = g;
    c.fillRect(280, 80, 400, 380);
    const r = rand(s + 9);
    for (let i = 0; i < 160; i++) {
      const sx = 320 + ((r() * 320 + t * (8 + (i % 5) * 4)) % 320);
      const sy = 100 + r() * 340;
      ellipse(c, sx, sy, 0.8 + r() * 2, 0.8 + r() * 2, '#fff9ec');
    }
    c.restore();
  }
  function drawDerez(c, s, t) {
    backdrop(c, s, t, '#0a1526', '#10293e', '#060e1a');
    const wipeY = 230 + Math.sin(t * 1.4) * 35;
    c.save();
    c.beginPath(); c.rect(0, wipeY, W, H - wipeY); c.clip();
    drawBustSilhouette(c, 480, 315, 1.35, '#1d324c', '#35e4ff', 2.5);
    c.restore();
    // Voxel grid & floating cyan cubes above wipeY
    const r = rand(s + 3);
    for (let i = 0; i < 42; i++) {
      const bx = 370 + r() * 220;
      const by = wipeY - r() * 140 - ((t * 25 + i * 7) % 45);
      const sz = 6 + r() * 12;
      rr(c, bx, by, sz, sz, 2, i % 3 === 0 ? '#8ef7ff' : 'rgba(32,220,255,0.45)', '#b6ffff', 1);
    }
    c.fillStyle = 'rgba(42,240,255,0.85)';
    c.fillRect(320, wipeY - 2, 320, 4);
  }
  function drawCloth(c, s, t) {
    backdrop(c, s, t, '#1a1220', '#2b1b2d', '#110d18');
    const cols = 12, rows = 14, x0 = 330, y0 = 96, cw = 26, ch = 24;
    for (let r = 0; r < rows; r++) {
      const w = Math.pow(r / rows, 1.4);
      for (let col = 0; col < cols; col++) {
        const dx = Math.sin(r * 0.4 - t * 3.1 + col * 0.35) * 26 * w;
        const dy = Math.cos(col * 0.45 - t * 2.4 + r * 0.3) * 7 * w;
        const x = x0 + col * cw + dx, y = y0 + r * ch + dy;
        const isTrim = r >= rows - 2 || col === 0 || col === cols - 1;
        rr(c, x, y, cw - 2, ch - 2, 3, isTrim ? '#dfa842' : (r % 2 ? '#982032' : '#b2293e'), 'rgba(255,190,190,0.2)', 1);
      }
    }
  }
  function drawGMap(c, s, t) {
    backdrop(c, s, t, '#112232', '#193545', '#0c1824');
    const palettes = [
      ['#27b89c', '#f2b84b', '#36588c', '#e65864'],
      ['#568ef2', '#e86898', '#2fd4a8', '#2c365e'],
      ['#f28e4b', '#4ac4d8', '#6a58c8', '#eedc68']
    ][hash(String(s)) % 3];
    const active = Math.floor(t * 0.9) % 4;
    palettes.forEach((col, i) => {
      rr(c, 130, 115 + i * 74, 150, 52, 10, col, i === active ? '#ffffff' : 'rgba(255,255,255,0.2)', i === active ? 3 : 1);
    });
    drawBustSilhouette(c, 600, 315, 1.32, palettes[active], '#e6f5f2', 3);
  }
  function drawElemental(c, s, t) {
    backdrop(c, s, t, '#181426', '#281d38', '#0f1220');
    const elems = [['#ff6e30', '#ffbe48'], ['#36c8ff', '#aef2ff'], ['#8c64ff', '#6cf6ff']];
    elems.forEach(([c0, c1], k) => {
      const cx = 230 + k * 250, cy = 285;
      drawBustSilhouette(c, cx, cy, 0.85, '#1d263b', c0, 4);
      for (let i = 0; i < 12; i++) {
        const ang = (i / 12) * Math.PI * 2 + t * (1 + k * 0.3);
        ellipse(c, cx + Math.cos(ang) * 86, cy - 35 + Math.sin(ang) * 104, 4, 4, c1);
      }
    });
  }
  function drawCharacter(c, s, t) {
    backdrop(c, s, t, '#102238', '#1b3a54', '#0b1828');
    const r = rand(s), h = Math.floor(r() * 360);
    const g = grad(c, 340, 140, 620, 440, [[0, `hsl(${h},62%,62%)`], [1, `hsl(${(h + 40) % 360},52%,30%)`]]);
    drawBustSilhouette(c, 480, 315, 1.35, g, '#54e8cf', 3);
    // S-map / M-map layer chips
    ['Base + S-Map', 'Skin SSS (M-Map)', 'Fresnel Rim', 'Emissive Pulse'].forEach((lbl, i) => {
      const x = 115 + i * 190, y = 415;
      rr(c, x, y, 165, 34, 8, 'rgba(13,34,52,0.88)', '#3bb8a8', 1.5);
      c.fillStyle = '#cbeee8'; c.font = '600 13px "Malgun Gothic",sans-serif';
      c.fillText(lbl, x + 16, y + 22);
    });
  }
  function drawAdmin(c, s, t) {
    backdrop(c, s, t, '#0f2336', '#173848', '#0a1824');
    const nodes = ['Source Content', 'UE Material Audit', 'Godot PoC / Addon'];
    nodes.forEach((n, i) => {
      const x = 75 + i * 290, y = 195 + Math.sin(t * 1.4 + i) * 5;
      rr(c, x, y, 225, 130, 16, ['#224e72', '#176e66', '#4c5492'][i], '#78ddd0', 1.5);
      c.fillStyle = '#c4f2ec'; c.font = '700 14px system-ui'; c.fillText('0' + (i + 1), x + 20, y + 36);
      c.fillStyle = '#ffffff'; c.font = '700 20px "Malgun Gothic",sans-serif'; c.fillText(n, x + 20, y + 84);
    });
  }

  const DISPATCH = {
    anime: drawAnime, outline: drawOutline, mtoon: drawMToon, eye: drawEye,
    hair: drawHair, skin: drawSkin, rim: drawRim, thinfilm: drawThinFilm,
    galaxy: drawGalaxy, derez: drawDerez, cloth: drawCloth, gmap: drawGMap,
    elemental: drawElemental, character: drawCharacter, admin: drawAdmin,
  };

  window.drawPoc = (ctx, item, tSeconds = 1.4) => {
    const seed = hash((item && (item.id || item.name)) || 'material');
    const kind = (item && item.poc_kind) || 'character';
    const draw = DISPATCH[kind] || drawCharacter;
    ctx.save();
    draw(ctx, seed, tSeconds || 0);
    ctx.restore();
  };
})();
