/**
 * HAT 2015.1 Clip Flow Timeline Canvas (hkTimelineCanvas + hkPanZoomCanvas parity)
 *
 * Official HAT HEX colors:
 * - State Machine: #C0EDC2
 * - Clip: #AECAE9
 * - Blend / Layer: #5FABE5
 * - Modifier: #EEC18F
 * - Transition: #F0F0F0
 * - Script / Generator: #F0F078
 * - User Raised Events lane: #B0BAC4
 * - Yellow Cursor: #FDE578 (dragging: #FDE500)
 */

export const HAT_COLORS = {
  sm: '#c0edc2',
  state: '#c0edc2',
  clip: '#aecae9',
  blend: '#5fabe5',
  modifier: '#eec18f',
  transition: '#f0f0f0',
  script: '#f0f078',
  eventsBg: '#b0bac4',
};

export class TimelineCanvasPanel {
  constructor(canvasEl, tooltipEl, { onScrub } = {}) {
    this.canvas = canvasEl;
    this.tooltipEl = tooltipEl;
    this.ctx = canvasEl.getContext('2d');
    this.onScrub = onScrub;

    this.frames = [];
    this.userEvents = [];
    this.cursorIndex = -1;
    this.filters = new Set(['sm', 'state', 'clip', 'blend', 'transition', 'modifier', 'script']);
    this.panX = 0;
    this.zoomX = 1.0;
    this._dragging = null;
    this._spanHits = [];
    this._bindEvents();
  }

  setData({ frames = [], userEvents = [], cursorIndex = -1 }) {
    this.frames = frames;
    this.userEvents = userEvents;
    this.cursorIndex = cursorIndex >= 0 ? cursorIndex : Math.max(0, frames.length - 1);
    this.render();
  }

  setFilter(key, enabled) {
    if (enabled) this.filters.add(key);
    else this.filters.delete(key);
    this.render();
  }

  zoomExtents() {
    this.panX = 0;
    this.zoomX = 1.0;
    this.render();
  }

  _frameFromClientX(clientX) {
    const rect = this.canvas.getBoundingClientRect();
    const x = clientX - rect.left;
    const labelW = 96;
    const trackW = Math.max(40, rect.width - labelW - 10);
    const total = Math.max(1, this.frames.length);
    const pxPerFrame = (trackW / Math.max(24, total)) * this.zoomX;
    const rel = Math.round((x - labelW - this.panX) / pxPerFrame);
    return Math.max(0, Math.min(Math.max(0, total - 1), rel));
  }

  _bindEvents() {
    this.canvas.addEventListener('contextmenu', (e) => e.preventDefault());

    this.canvas.addEventListener('pointerdown', (e) => {
      if (e.button === 1) {
        this._dragging = { kind: 'pan', x: e.clientX, startPanX: this.panX };
        this.canvas.setPointerCapture(e.pointerId);
        return;
      }
      if (e.button === 0 && this.frames.length > 0) {
        this._dragging = { kind: 'scrub' };
        this.canvas.setPointerCapture(e.pointerId);
        const idx = this._frameFromClientX(e.clientX);
        this.cursorIndex = idx;
        this.onScrub?.(idx);
        this.render();
      }
    });

    this.canvas.addEventListener('pointermove', (e) => {
      const rect = this.canvas.getBoundingClientRect();
      const sx = e.clientX - rect.left;
      const sy = e.clientY - rect.top;

      if (this._dragging?.kind === 'pan') {
        this.panX = this._dragging.startPanX + (e.clientX - this._dragging.x);
        this.render();
        return;
      }
      if (this._dragging?.kind === 'scrub') {
        const idx = this._frameFromClientX(e.clientX);
        if (idx !== this.cursorIndex) {
          this.cursorIndex = idx;
          this.onScrub?.(idx);
          this.render();
        }
        return;
      }

      if (this.tooltipEl) {
        const hit = this._spanHits.find((h) => sx >= h.x && sx <= h.x + h.w && sy >= h.y && sy <= h.y + h.h);
        if (hit) {
          this.tooltipEl.hidden = false;
          this.tooltipEl.textContent = `${hit.name} | ${hit.type} | F${hit.start}–F${hit.end} (${hit.end - hit.start}f)`;
        } else {
          this.tooltipEl.hidden = true;
        }
      }
    });

    this.canvas.addEventListener('pointerup', () => {
      const wasScrub = this._dragging?.kind === 'scrub';
      this._dragging = null;
      if (wasScrub) this.render();
    });

    this.canvas.addEventListener('wheel', (e) => {
      e.preventDefault();
      this.zoomX = Math.max(0.5, Math.min(8.0, this.zoomX * (e.deltaY < 0 ? 1.15 : 0.87)));
      this.render();
    }, { passive: false });
  }

  render() {
    const canvas = this.canvas;
    if (!canvas || !canvas.isConnected) return;
    const rect = canvas.getBoundingClientRect();
    const w = Math.max(180, Math.floor(rect.width));
    const h = Math.max(120, Math.floor(rect.height));
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    if (canvas.width !== Math.floor(w * dpr) || canvas.height !== Math.floor(h * dpr)) {
      canvas.width = Math.floor(w * dpr);
      canvas.height = Math.floor(h * dpr);
    }

    const ctx = this.ctx;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.fillStyle = '#0b111b';
    ctx.fillRect(0, 0, w, h);

    const frames = this.frames || [];
    const total = Math.max(1, frames.length);
    const labelW = 96;
    const trackW = Math.max(40, w - labelW - 10);
    const pxPerFrame = (trackW / Math.max(24, total)) * this.zoomX;
    this._spanHits = [];

    // User Raised Events Header Track (#B0BAC4 subtle accent)
    ctx.fillStyle = '#152032';
    ctx.fillRect(0, 0, w, 30);
    ctx.fillStyle = '#b0bac4';
    ctx.fillRect(labelW, 2, trackW, 24);
    ctx.fillStyle = '#0f1724';
    ctx.font = '700 10px Consolas, monospace';
    ctx.fillStyle = '#8fa9c7';
    ctx.fillText('User Events', 6, 19);

    ctx.save();
    ctx.beginPath();
    ctx.rect(labelW, 0, trackW, h);
    ctx.clip();

    for (const ev of this.userEvents || []) {
      const x = labelW + this.panX + Math.max(0, ev.frame) * pxPerFrame;
      ctx.fillStyle = '#d96b14';
      ctx.beginPath();
      ctx.moveTo(x, 8); ctx.lineTo(x + 5, 14); ctx.lineTo(x, 20); ctx.lineTo(x - 5, 14);
      ctx.closePath(); ctx.fill();
      ctx.fillStyle = '#0b131f';
      ctx.font = '700 9.5px Consolas, monospace';
      ctx.fillText(ev.name, x + 7, 17);
    }
    ctx.restore();

    if (!frames.length) {
      ctx.fillStyle = '#6f87a4';
      ctx.font = '600 11px "Segoe UI", sans-serif';
      ctx.fillText('재생(Space) 또는 녹화(Shift+Space) 시 클립 흐름 바가 기록됩니다.', labelW, 74);
      return;
    }

    const pushSpan = (arr, text, i) => {
      if (!text) return;
      const last = arr[arr.length - 1];
      if (last && last.text === text && last.end === i) last.end = i + 1;
      else arr.push({ start: i, end: i + 1, text });
    };

    const rowDefs = [];
    if (this.filters.has('sm')) {
      rowDefs.push({ key: 'sm', label: 'Root SM', type: 'State Machine', color: HAT_COLORS.sm, spans: [{ start: 0, end: frames.length, text: 'BehaviorGraph' }] });
    }
    if (this.filters.has('state')) {
      const spans = [];
      frames.forEach((f, i) => pushSpan(spans, f.state, i));
      rowDefs.push({ key: 'state', label: 'Active State', type: 'State', color: HAT_COLORS.state, spans });
    }
    if (this.filters.has('clip')) {
      const spans = [];
      frames.forEach((f, i) => pushSpan(spans, f.clip || f.state, i));
      rowDefs.push({ key: 'clip', label: 'Bound Clip', type: 'Clip', color: HAT_COLORS.clip, spans });
    }
    if (this.filters.has('transition')) {
      const spans = [];
      frames.forEach((f, i) => { if (f.winner) pushSpan(spans, f.winner, i); });
      rowDefs.push({ key: 'transition', label: 'Transition', type: 'Transition', color: HAT_COLORS.transition, spans });
    }

    const rowH = 24;
    rowDefs.forEach((r, ri) => {
      const y = 34 + ri * rowH;
      ctx.fillStyle = ri % 2 === 0 ? '#0e1623' : '#111b2a';
      ctx.fillRect(0, y, w, rowH - 2);
      ctx.fillStyle = '#9bb5d3';
      ctx.font = '600 10px "Segoe UI", sans-serif';
      ctx.fillText(r.label, 6, y + 15);

      ctx.save();
      ctx.beginPath();
      ctx.rect(labelW, y, trackW, rowH);
      ctx.clip();

      for (const sp of r.spans) {
        const x = labelW + this.panX + sp.start * pxPerFrame;
        const bw = Math.max(4, (sp.end - sp.start) * pxPerFrame - 1);
        ctx.fillStyle = r.color;
        ctx.fillRect(x, y + 3, bw, rowH - 8);
        this._spanHits.push({ x, y: y + 3, w: bw, h: rowH - 8, name: sp.text, type: r.type, start: sp.start, end: sp.end });
        if (bw > 24) {
          ctx.fillStyle = '#0c141f';
          ctx.font = '700 9.5px Consolas, monospace';
          ctx.fillText(sp.text.slice(0, Math.floor(bw / 6.2)), x + 4, y + 14);
        }
      }
      ctx.restore();
    });

    // Yellow HAT Cursor
    const curX = labelW + this.panX + Math.max(0, Math.min(frames.length - 1, this.cursorIndex)) * pxPerFrame;
    if (curX >= labelW && curX <= w) {
      ctx.strokeStyle = this._dragging?.kind === 'scrub' ? '#fde500' : '#fde578';
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(curX, 0);
      ctx.lineTo(curX, h);
      ctx.stroke();
    }
  }
}
