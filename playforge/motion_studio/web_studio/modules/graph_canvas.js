/**
 * High-Performance Canvas2D Graph View (G) & Flow View (F) Editor (Zero SVG DOM Thrashing)
 *
 * HAT 2015.1 Parity Controls:
 * - G / F: Switch between StateMachine Graph View & Hierarchical Flow View
 * - LMB Click / Drag Node: Select & Move (with Undo/Redo snapshot)
 * - Drag Node Right Handle -> Target Node: Create new Transition Edge
 * - LMB Drag Empty Space: Marquee Multi-Select Lasso
 * - Shift+LMB on State/Transition: Raise Event live (Play<State> or Edge event)
 * - Ctrl+RMB on Empty Space: Create Empty State at Cursor
 * - MMB Drag (or Space+LMB Drag): Pan Canvas
 * - Wheel / RMB Drag: Zoom at Cursor
 * - Shift+Z: Zoom Extents All / Ctrl+Shift+Z: Zoom Selected
 * - Delete: Remove Selected Node/Edge
 * - Double-Click: Focus Scratchpad Inspector
 */

const GROUP_PALETTE = {
  Locomotion: { fill: '#16314c', border: '#4f9ae6', badge: '#7dc3ff' },
  Jump: { fill: '#2c254a', border: '#9c78f5', badge: '#c5b0ff' },
  Parkour: { fill: '#3a2716', border: '#e59a4b', badge: '#ffc985' },
  Cover: { fill: '#19372e', border: '#4bd7af', badge: '#8af0cf' },
  WeaponLayer: { fill: '#3d1d2d', border: '#e35d8c', badge: '#ffa3c3' },
  Combat: { fill: '#3d1d2d', border: '#e35d8c', badge: '#ffa3c3' },
  Ragdoll: { fill: '#3b1e1e', border: '#ef5f6a', badge: '#ff9aa2' },
  Default: { fill: '#172538', border: '#3e5d84', badge: '#9cb7d8' },
};

const NODE_W = 134;
const NODE_H = 44;

export class GraphCanvasEditor {
  constructor(canvasEl, { onSelect, onRaiseEvent, onEditGraph, onDoubleClick } = {}) {
    this.canvas = canvasEl;
    this.ctx = canvasEl.getContext('2d');
    this.onSelect = onSelect;
    this.onRaiseEvent = onRaiseEvent;
    this.onEditGraph = onEditGraph;
    this.onDoubleClick = onDoubleClick;

    this.mode = 'graph'; // 'graph' | 'flow'
    this.graph = null;
    this.bindings = {};
    this.activeState = '';
    this.lastWinner = '';
    this.selectedNodes = new Set();
    this.selectedEdge = '';
    this.flowRoot = '';

    this.panX = 40;
    this.panY = 40;
    this.zoom = 1.0;

    this._drag = null;
    this._hoverNode = '';
    this._hoverHandle = '';
    this._hoverEdge = '';
    this._flowHitBoxes = [];
    this._needsAutoFit = true;

    this._undoStack = [];
    this._redoStack = [];
    this._bindEvents();
  }

  setData({ graph, bindings, activeState, lastWinner }) {
    const graphChanged = this.graph !== graph;
    this.graph = graph;
    if (bindings) this.bindings = bindings;
    this.activeState = activeState || '';
    this.lastWinner = lastWinner || '';
    if (graphChanged && this._needsAutoFit) {
      this.zoomExtents(false);
      this._needsAutoFit = false;
    }
    this.render();
  }

  setMode(mode) {
    this.mode = mode === 'flow' ? 'flow' : 'graph';
    if (this.mode === 'flow') {
      this.panX = 32;
      this.panY = 32;
      this.zoom = 1.0;
    } else {
      this.zoomExtents(false);
    }
    this.render();
  }

  pushUndoSnapshot() {
    if (!this.graph) return;
    this._undoStack.push(JSON.stringify(this.graph));
    if (this._undoStack.length > 40) this._undoStack.shift();
    this._redoStack = [];
  }

  undo() {
    if (!this._undoStack.length || !this.graph) return false;
    this._redoStack.push(JSON.stringify(this.graph));
    const prev = JSON.parse(this._undoStack.pop());
    this.graph = prev;
    this.onEditGraph?.(prev, 'undo');
    this.render();
    return true;
  }

  redo() {
    if (!this._redoStack.length || !this.graph) return false;
    this._undoStack.push(JSON.stringify(this.graph));
    const next = JSON.parse(this._redoStack.pop());
    this.graph = next;
    this.onEditGraph?.(next, 'redo');
    this.render();
    return true;
  }

  organizeLayout() {
    if (!this.graph?.nodes) return;
    this.pushUndoSnapshot();
    const groups = new Map();
    for (const [id, nd] of Object.entries(this.graph.nodes)) {
      const g = nd.group || 'Root';
      if (!groups.has(g)) groups.set(g, []);
      groups.get(g).push([id, nd]);
    }
    let gy = 60;
    for (const [, list] of groups.entries()) {
      const cols = Math.min(4, Math.max(2, Math.ceil(Math.sqrt(list.length))));
      list.forEach(([id, nd], idx) => {
        const col = idx % cols;
        const row = Math.floor(idx / cols);
        nd.x = 60 + col * 190;
        nd.y = gy + row * 92;
      });
      gy += Math.ceil(list.length / cols) * 92 + 54;
    }
    this.graph.revision = (this.graph.revision || 0) + 1;
    this.onEditGraph?.(this.graph, 'organize');
    this.zoomExtents(false);
    this.render();
  }

  zoomExtents(selectedOnly = false) {
    const nodes = Object.entries(this.graph?.nodes || {});
    if (!nodes.length) return;
    const rect = this.canvas.getBoundingClientRect();
    const w = Math.max(240, rect.width || 600);
    const h = Math.max(180, rect.height || 300);

    let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
    for (const [id, nd] of nodes) {
      if (selectedOnly && this.selectedNodes.size > 0 && !this.selectedNodes.has(id)) continue;
      const x = Number(nd.x ?? 0);
      const y = Number(nd.y ?? 0);
      minX = Math.min(minX, x);
      maxX = Math.max(maxX, x + NODE_W);
      minY = Math.min(minY, y);
      maxY = Math.max(maxY, y + NODE_H);
    }
    if (!Number.isFinite(minX)) return;
    const pad = 44;
    const spanX = Math.max(120, maxX - minX);
    const spanY = Math.max(80, maxY - minY);
    this.zoom = Math.max(0.28, Math.min(1.6, Math.min((w - pad * 2) / spanX, (h - pad * 2) / spanY)));
    this.panX = (w - spanX * this.zoom) * 0.5 - minX * this.zoom;
    this.panY = (h - spanY * this.zoom) * 0.5 - minY * this.zoom;
    this.render();
  }

  focusNode(nodeId) {
    const nd = this.graph?.nodes?.[nodeId];
    if (!nd) return;
    this.selectedNodes = new Set([nodeId]);
    this.selectedEdge = '';
    const rect = this.canvas.getBoundingClientRect();
    const w = rect.width || 600;
    const h = rect.height || 300;
    this.panX = w * 0.5 - (Number(nd.x || 0) + NODE_W * 0.5) * this.zoom;
    this.panY = h * 0.5 - (Number(nd.y || 0) + NODE_H * 0.5) * this.zoom;
    this.render();
  }

  deleteSelected() {
    if (!this.graph) return false;
    if (this.selectedEdge && this.graph.edges?.[this.selectedEdge]) {
      this.pushUndoSnapshot();
      delete this.graph.edges[this.selectedEdge];
      this.selectedEdge = '';
      this.graph.revision = (this.graph.revision || 0) + 1;
      this.onEditGraph?.(this.graph, 'delete_edge');
      this.render();
      return true;
    }
    if (this.selectedNodes.size > 0) {
      this.pushUndoSnapshot();
      for (const nid of this.selectedNodes) {
        delete this.graph.nodes[nid];
        for (const [eid, e] of Object.entries(this.graph.edges || {})) {
          if (e.from === nid || e.to === nid) delete this.graph.edges[eid];
        }
        if (this.graph.start === nid) {
          this.graph.start = Object.keys(this.graph.nodes)[0] || '';
        }
      }
      this.selectedNodes.clear();
      this.graph.revision = (this.graph.revision || 0) + 1;
      this.onEditGraph?.(this.graph, 'delete_node');
      this.render();
      return true;
    }
    return false;
  }

  screenToWorld(sx, sy) {
    return {
      x: (sx - this.panX) / this.zoom,
      y: (sy - this.panY) / this.zoom,
    };
  }

  _hitTestNode(wx, wy) {
    for (const [id, nd] of Object.entries(this.graph?.nodes || {}).reverse()) {
      const x = Number(nd.x ?? 0);
      const y = Number(nd.y ?? 0);
      if (wx >= x && wx <= x + NODE_W && wy >= y && wy <= y + NODE_H) {
        const isHandle = wx >= x + NODE_W - 16;
        return { id, isHandle };
      }
    }
    return null;
  }

  _hitTestEdge(wx, wy) {
    const nodes = this.graph?.nodes || {};
    let best = '';
    let bestDist = 11 / this.zoom;
    for (const [eid, e] of Object.entries(this.graph?.edges || {})) {
      if (e.from === '*' || !nodes[e.from] || !nodes[e.to]) continue;
      const a = nodes[e.from];
      const b = nodes[e.to];
      const x1 = Number(a.x ?? 0) + NODE_W * 0.5;
      const y1 = Number(a.y ?? 0) + NODE_H * 0.5;
      const x2 = Number(b.x ?? 0) + NODE_W * 0.5;
      const y2 = Number(b.y ?? 0) + NODE_H * 0.5;
      const dx = x2 - x1;
      const dy = y2 - y1;
      const lenSq = dx * dx + dy * dy || 1;
      const t = Math.max(0, Math.min(1, ((wx - x1) * dx + (wy - y1) * dy) / lenSq));
      const d = Math.hypot(wx - (x1 + t * dx), wy - (y1 + t * dy));
      if (d < bestDist) {
        bestDist = d;
        best = eid;
      }
    }
    return best;
  }

  _bindEvents() {
    this.canvas.addEventListener('contextmenu', (e) => e.preventDefault());

    this.canvas.addEventListener('pointerdown', (e) => {
      const rect = this.canvas.getBoundingClientRect();
      const sx = e.clientX - rect.left;
      const sy = e.clientY - rect.top;
      const { x: wx, y: wy } = this.screenToWorld(sx, sy);

      // Middle mouse or Alt+LMB -> Pan
      if (e.button === 1 || (e.button === 0 && e.altKey)) {
        this._drag = { kind: 'pan', sx, sy, startPanX: this.panX, startPanY: this.panY };
        this.canvas.setPointerCapture(e.pointerId);
        return;
      }

      // Ctrl+RMB -> Create Empty State at cursor (HAT 2015.1 shortcut)
      if (e.button === 2 && e.ctrlKey && this.mode === 'graph' && this.graph?.nodes) {
        this.pushUndoSnapshot();
        let idx = Object.keys(this.graph.nodes).length + 1;
        let id = `State_${idx}`;
        while (this.graph.nodes[id]) id = `State_${++idx}`;
        this.graph.nodes[id] = { id, name: id, x: Math.round(wx - NODE_W * 0.5), y: Math.round(wy - NODE_H * 0.5) };
        this.selectedNodes = new Set([id]);
        this.selectedEdge = '';
        this.graph.revision = (this.graph.revision || 0) + 1;
        this.onEditGraph?.(this.graph, 'create_state');
        this.onSelect?.({ kind: 'node', id });
        this.render();
        return;
      }

      // RMB drag -> Zoom
      if (e.button === 2) {
        this._drag = { kind: 'zoom', sx, sy, anchorWx: wx, anchorWy: wy, startZoom: this.zoom };
        this.canvas.setPointerCapture(e.pointerId);
        return;
      }

      if (this.mode === 'flow') {
        const hit = this._flowHitBoxes.find((b) => wx >= b.x && wx <= b.x + b.w && wy >= b.y && wy <= b.y + b.h);
        if (hit) {
          this.selectedNodes = new Set([hit.id]);
          this.selectedEdge = '';
          if (e.shiftKey && hit.kind === 'state') this.onRaiseEvent?.(`Play${hit.id}`, hit.id);
          else this.onSelect?.({ kind: 'node', id: hit.id });
          this.render();
        }
        return;
      }

      const hitNode = this._hitTestNode(wx, wy);
      if (hitNode) {
        if (e.shiftKey) {
          this.onRaiseEvent?.(`Play${hitNode.id}`, hitNode.id);
          return;
        }
        if (hitNode.isHandle) {
          this._drag = { kind: 'create_edge', fromId: hitNode.id, wx, wy };
          this.canvas.setPointerCapture(e.pointerId);
          this.render();
          return;
        }
        if (e.ctrlKey) {
          if (this.selectedNodes.has(hitNode.id)) this.selectedNodes.delete(hitNode.id);
          else this.selectedNodes.add(hitNode.id);
        } else if (!this.selectedNodes.has(hitNode.id)) {
          this.selectedNodes = new Set([hitNode.id]);
        }
        this.selectedEdge = '';
        this.onSelect?.({ kind: 'node', id: hitNode.id });

        const origins = new Map();
        for (const nid of this.selectedNodes) {
          const nd = this.graph.nodes[nid];
          if (nd) origins.set(nid, { x: Number(nd.x ?? 0), y: Number(nd.y ?? 0) });
        }
        this._drag = { kind: 'move_nodes', startWx: wx, startWy: wy, origins, moved: false };
        this.canvas.setPointerCapture(e.pointerId);
        this.render();
        return;
      }

      const hitEdge = this._hitTestEdge(wx, wy);
      if (hitEdge) {
        const edge = this.graph.edges[hitEdge];
        if (e.shiftKey) {
          this.onRaiseEvent?.(edge.event_name || hitEdge, edge.to);
          return;
        }
        this.selectedEdge = hitEdge;
        this.selectedNodes.clear();
        this.onSelect?.({ kind: 'edge', id: hitEdge });
        this.render();
        return;
      }

      // Empty space -> Marquee select
      if (!e.ctrlKey) {
        this.selectedNodes.clear();
        this.selectedEdge = '';
      }
      this._drag = { kind: 'marquee', startWx: wx, startWy: wy, curWx: wx, curWy: wy };
      this.canvas.setPointerCapture(e.pointerId);
      this.render();
    });

    this.canvas.addEventListener('pointermove', (e) => {
      const rect = this.canvas.getBoundingClientRect();
      const sx = e.clientX - rect.left;
      const sy = e.clientY - rect.top;
      const { x: wx, y: wy } = this.screenToWorld(sx, sy);

      if (!this._drag) {
        if (this.mode === 'graph') {
          const hn = this._hitTestNode(wx, wy);
          const prevH = this._hoverNode;
          const prevHan = this._hoverHandle;
          this._hoverNode = hn ? hn.id : '';
          this._hoverHandle = hn?.isHandle ? hn.id : '';
          this._hoverEdge = hn ? '' : this._hitTestEdge(wx, wy);
          this.canvas.style.cursor = hn ? (hn.isHandle ? 'crosshair' : 'grab') : (this._hoverEdge ? 'pointer' : 'default');
          if (prevH !== this._hoverNode || prevHan !== this._hoverHandle) this.render();
        }
        return;
      }

      if (this._drag.kind === 'pan') {
        this.panX = this._drag.startPanX + (sx - this._drag.sx);
        this.panY = this._drag.startPanY + (sy - this._drag.sy);
        this.render();
      } else if (this._drag.kind === 'zoom') {
        const factor = Math.exp((sx - this._drag.sx + (this._drag.sy - sy)) * 0.005);
        this.zoom = Math.max(0.25, Math.min(2.4, this._drag.startZoom * factor));
        this.panX = sx - this._drag.anchorWx * this.zoom;
        this.panY = sy - this._drag.anchorWy * this.zoom;
        this.render();
      } else if (this._drag.kind === 'move_nodes') {
        const dx = wx - this._drag.startWx;
        const dy = wy - this._drag.startWy;
        if (!this._drag.moved && (Math.abs(dx) > 2 || Math.abs(dy) > 2)) {
          this.pushUndoSnapshot();
          this._drag.moved = true;
        }
        if (this._drag.moved) {
          for (const [nid, orig] of this._drag.origins.entries()) {
            if (this.graph.nodes[nid]) {
              this.graph.nodes[nid].x = Math.round(orig.x + dx);
              this.graph.nodes[nid].y = Math.round(orig.y + dy);
            }
          }
          this.render();
        }
      } else if (this._drag.kind === 'create_edge' || this._drag.kind === 'marquee') {
        this._drag.wx = wx;
        this._drag.wy = wy;
        this._drag.curWx = wx;
        this._drag.curWy = wy;
        this.render();
      }
    });

    this.canvas.addEventListener('pointerup', (e) => {
      if (!this._drag) return;
      const d = this._drag;
      this._drag = null;

      if (d.kind === 'move_nodes' && d.moved) {
        this.graph.revision = (this.graph.revision || 0) + 1;
        this.onEditGraph?.(this.graph, 'move_nodes');
      } else if (d.kind === 'create_edge') {
        const rect = this.canvas.getBoundingClientRect();
        const { x: wx, y: wy } = this.screenToWorld(e.clientX - rect.left, e.clientY - rect.top);
        const target = this._hitTestNode(wx, wy);
        if (target && target.id !== d.fromId && this.graph?.edges) {
          this.pushUndoSnapshot();
          let eid = `${d.fromId}_to_${target.id}`;
          let c = 1;
          while (this.graph.edges[eid]) eid = `${d.fromId}_to_${target.id}_${++c}`;
          this.graph.edges[eid] = {
            id: eid,
            from: d.fromId,
            to: target.id,
            when: 'event',
            event_name: `Play${target.id}`,
            priority: 0,
            blend: 0.15,
            value: 0,
          };
          this.selectedEdge = eid;
          this.selectedNodes.clear();
          this.graph.revision = (this.graph.revision || 0) + 1;
          this.onEditGraph?.(this.graph, 'create_edge');
          this.onSelect?.({ kind: 'edge', id: eid });
        }
      } else if (d.kind === 'marquee') {
        const minX = Math.min(d.startWx, d.curWx);
        const maxX = Math.max(d.startWx, d.curWx);
        const minY = Math.min(d.startWy, d.curWy);
        const maxY = Math.max(d.startWy, d.curWy);
        if (maxX - minX > 6 || maxY - minY > 6) {
          for (const [id, nd] of Object.entries(this.graph?.nodes || {})) {
            const nx = Number(nd.x ?? 0);
            const ny = Number(nd.y ?? 0);
            if (nx + NODE_W >= minX && nx <= maxX && ny + NODE_H >= minY && ny <= maxY) {
              this.selectedNodes.add(id);
            }
          }
        }
      }
      this.render();
    });

    this.canvas.addEventListener('dblclick', (e) => {
      const rect = this.canvas.getBoundingClientRect();
      const { x: wx, y: wy } = this.screenToWorld(e.clientX - rect.left, e.clientY - rect.top);
      const hn = this._hitTestNode(wx, wy);
      if (hn) {
        this.onSelect?.({ kind: 'node', id: hn.id });
        this.onDoubleClick?.({ kind: 'node', id: hn.id });
        return;
      }
      const he = this._hitTestEdge(wx, wy);
      if (he) {
        this.onSelect?.({ kind: 'edge', id: he });
        this.onDoubleClick?.({ kind: 'edge', id: he });
      }
    });

    this.canvas.addEventListener('wheel', (e) => {
      e.preventDefault();
      const rect = this.canvas.getBoundingClientRect();
      const sx = e.clientX - rect.left;
      const sy = e.clientY - rect.top;
      const { x: wx, y: wy } = this.screenToWorld(sx, sy);
      const factor = e.deltaY < 0 ? 1.12 : 0.89;
      this.zoom = Math.max(0.25, Math.min(2.4, this.zoom * factor));
      this.panX = sx - wx * this.zoom;
      this.panY = sy - wy * this.zoom;
      this.render();
    }, { passive: false });
  }

  render() {
    const canvas = this.canvas;
    if (!canvas || !canvas.isConnected) return;
    const rect = canvas.getBoundingClientRect();
    const w = Math.max(120, Math.floor(rect.width));
    const h = Math.max(100, Math.floor(rect.height));
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    if (canvas.width !== Math.floor(w * dpr) || canvas.height !== Math.floor(h * dpr)) {
      canvas.width = Math.floor(w * dpr);
      canvas.height = Math.floor(h * dpr);
    }

    const ctx = this.ctx;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.fillStyle = '#0b121e';
    ctx.fillRect(0, 0, w, h);

    // Subtle background dot/grid
    ctx.save();
    ctx.translate(this.panX, this.panY);
    ctx.scale(this.zoom, this.zoom);

    const gridStep = 40;
    const startX = Math.floor(-this.panX / this.zoom / gridStep) * gridStep;
    const startY = Math.floor(-this.panY / this.zoom / gridStep) * gridStep;
    const endX = startX + w / this.zoom + gridStep * 2;
    const endY = startY + h / this.zoom + gridStep * 2;
    ctx.strokeStyle = 'rgba(42, 68, 98, 0.22)';
    ctx.lineWidth = 1 / this.zoom;
    ctx.beginPath();
    for (let x = startX; x <= endX; x += gridStep) { ctx.moveTo(x, startY); ctx.lineTo(x, endY); }
    for (let y = startY; y <= endY; y += gridStep) { ctx.moveTo(startX, y); ctx.lineTo(endX, y); }
    ctx.stroke();

    if (this.mode === 'flow') {
      this._renderFlowView(ctx);
    } else {
      this._renderGraphView(ctx);
    }

    ctx.restore();
  }

  _renderGraphView(ctx) {
    const nodes = this.graph?.nodes || {};
    const edges = this.graph?.edges || {};
    const nodeEntries = Object.entries(nodes);
    if (!nodeEntries.length) return;

    // Edges first
    for (const [eid, e] of Object.entries(edges)) {
      if (e.from === '*' || !nodes[e.from] || !nodes[e.to]) continue;
      const a = nodes[e.from];
      const b = nodes[e.to];
      const x1 = Number(a.x ?? 0) + NODE_W * 0.5;
      const y1 = Number(a.y ?? 0) + NODE_H * 0.5;
      const x2 = Number(b.x ?? 0) + NODE_W * 0.5;
      const y2 = Number(b.y ?? 0) + NODE_H * 0.5;
      const isWin = this.lastWinner && eid === this.lastWinner;
      const isSel = eid === this.selectedEdge;
      const isDisabled = Boolean(e.disabled);

      ctx.strokeStyle = isWin ? '#fde578' : (isSel ? '#57dbff' : (isDisabled ? 'rgba(130, 145, 165, 0.3)' : 'rgba(116, 165, 224, 0.45)'));
      ctx.lineWidth = (isWin || isSel ? 2.4 : 1.3) / Math.max(0.5, this.zoom);
      if (isDisabled) ctx.setLineDash([4, 4]);
      else ctx.setLineDash([]);

      const mx = (x1 + x2) * 0.5;
      const my = (y1 + y2) * 0.5;
      const dx = x2 - x1;
      const dy = y2 - y1;
      const len = Math.hypot(dx, dy) || 1;
      const nx = -dy / len;
      const ny = dx / len;
      const cpx = mx + nx * 16;
      const cpy = my + ny * 16;

      ctx.beginPath();
      ctx.moveTo(x1, y1);
      ctx.quadraticCurveTo(cpx, cpy, x2, y2);
      ctx.stroke();
      ctx.setLineDash([]);

      // Arrowhead near target edge
      const ang = Math.atan2(y2 - cpy, x2 - cpx);
      const ax = x2 - Math.cos(ang) * 26;
      const ay = y2 - Math.sin(ang) * 18;
      ctx.fillStyle = ctx.strokeStyle;
      ctx.beginPath();
      ctx.moveTo(ax, ay);
      ctx.lineTo(ax - Math.cos(ang - 0.4) * 8, ay - Math.sin(ang - 0.4) * 8);
      ctx.lineTo(ax - Math.cos(ang + 0.4) * 8, ay - Math.sin(ang + 0.4) * 8);
      ctx.closePath();
      ctx.fill();
    }

    // Pending edge drag
    if (this._drag?.kind === 'create_edge' && nodes[this._drag.fromId]) {
      const a = nodes[this._drag.fromId];
      ctx.strokeStyle = '#4bd7af';
      ctx.lineWidth = 2;
      ctx.setLineDash([5, 4]);
      ctx.beginPath();
      ctx.moveTo(Number(a.x ?? 0) + NODE_W, Number(a.y ?? 0) + NODE_H * 0.5);
      ctx.lineTo(this._drag.wx, this._drag.wy);
      ctx.stroke();
      ctx.setLineDash([]);
    }

    // State nodes
    for (const [id, nd] of nodeEntries) {
      const x = Number(nd.x ?? 0);
      const y = Number(nd.y ?? 0);
      const isActive = id === this.activeState;
      const isStart = id === this.graph.start;
      const isSel = this.selectedNodes.has(id);
      const pal = GROUP_PALETTE[nd.group] || GROUP_PALETTE.Default;

      // Active glow
      if (isActive) {
        ctx.fillStyle = 'rgba(75, 215, 175, 0.22)';
        ctx.beginPath();
        ctx.roundRect(x - 4, y - 4, NODE_W + 8, NODE_H + 8, 9);
        ctx.fill();
      }

      ctx.fillStyle = isActive ? '#155444' : pal.fill;
      ctx.strokeStyle = isActive ? '#5ff5c8' : (isSel ? '#fde578' : (isStart ? '#57dbff' : pal.border));
      ctx.lineWidth = (isActive || isSel ? 2.2 : 1.3);
      ctx.beginPath();
      ctx.roundRect(x, y, NODE_W, NODE_H, 6);
      ctx.fill();
      ctx.stroke();

      // Group header strip
      ctx.fillStyle = pal.border;
      ctx.fillRect(x + 1, y + 6, 3, NODE_H - 12);

      // Node title
      ctx.fillStyle = isActive ? '#ecfff8' : '#e4eefb';
      ctx.font = '700 11px Consolas, monospace';
      const label = (nd.name || id).slice(0, 16);
      ctx.fillText(label, x + 10, y + 18);

      // Sub badge (group / blend / layer / wildcard)
      const tags = [];
      if (isStart) tags.push('START');
      if (nd.group) tags.push(nd.group);
      if (nd.blend) tags.push(`B:${nd.blend.mode}`);
      if (nd.layer) tags.push('L');
      const sub = tags.join(' · ').slice(0, 22) || (this.bindings[id] || 'Clip');
      ctx.fillStyle = isActive ? '#9cf5d8' : pal.badge;
      ctx.font = '600 9.5px "Segoe UI", sans-serif';
      ctx.fillText(sub, x + 10, y + 34);

      // Transition creation handle on right border
      const handleHot = this._hoverHandle === id || this._hoverNode === id;
      ctx.fillStyle = handleHot ? '#4bd7af' : 'rgba(130, 170, 215, 0.35)';
      ctx.beginPath();
      ctx.arc(x + NODE_W - 6, y + NODE_H * 0.5, 4, 0, Math.PI * 2);
      ctx.fill();
    }

    // Marquee box
    if (this._drag?.kind === 'marquee') {
      const mx = Math.min(this._drag.startWx, this._drag.curWx);
      const my = Math.min(this._drag.startWy, this._drag.curWy);
      const mw = Math.abs(this._drag.curWx - this._drag.startWx);
      const mh = Math.abs(this._drag.curWy - this._drag.startWy);
      ctx.fillStyle = 'rgba(87, 219, 255, 0.14)';
      ctx.strokeStyle = '#57dbff';
      ctx.lineWidth = 1;
      ctx.fillRect(mx, my, mw, mh);
      ctx.strokeRect(mx, my, mw, mh);
    }
  }

  _renderFlowView(ctx) {
    this._flowHitBoxes = [];
    const nodes = this.graph?.nodes || {};
    const rootId = this.flowRoot && nodes[this.flowRoot] ? this.flowRoot : (this.activeState && nodes[this.activeState] ? this.activeState : this.graph?.start);
    const nd = nodes[rootId];

    // Column 1: Root StateMachine (#C0EDC2)
    const smBox = { x: 20, y: 80, w: 150, h: 48, id: rootId || 'StateMachine', kind: 'sm' };
    this._drawFlowBox(ctx, smBox.x, smBox.y, smBox.w, smBox.h, '#c0edc2', '#0b1824', 'StateMachine', `Start: ${this.graph?.start || '—'}`);

    if (!nd) return;

    // Column 2: Active / Focused State (#C0EDC2)
    const stBox = { x: 220, y: 80, w: 164, h: 52, id: rootId, kind: 'state' };
    this._drawFlowLink(ctx, smBox.x + smBox.w, smBox.y + 24, stBox.x, stBox.y + 26);
    this._drawFlowBox(ctx, stBox.x, stBox.y, stBox.w, stBox.h, '#c0edc2', '#091520', nd.name || rootId, `Group: ${nd.group || 'Root'} · Active`);
    this._flowHitBoxes.push(stBox);

    // Column 3: Blend / Layer / Selector (#5FABE5) or direct Clip (#AECAE9)
    let curY = 30;
    const childSpecs = [];
    if (nd.blend) {
      childSpecs.push({ title: `Blend (${nd.blend.mode})`, sub: (nd.blend.clips || []).join(', '), color: '#5fabe5', children: nd.blend.clips || [] });
    }
    if (nd.selector) {
      childSpecs.push({ title: `Selector (${nd.selector.var_id})`, sub: (nd.selector.clips || []).join(', '), color: '#5fabe5', children: nd.selector.clips || [] });
    }
    if (nd.layer) {
      childSpecs.push({ title: `Layer (${nd.layer.bone})`, sub: `w=${nd.layer.weight}${nd.layer.additive ? ' Add' : ''}`, color: '#5fabe5', children: [nd.layer.clip] });
    }
    if (!childSpecs.length) {
      const clipName = this.bindings[rootId] || rootId;
      childSpecs.push({ title: 'Clip Generator', sub: clipName, color: '#aecae9', children: [] });
    }
    if (nd.script && Object.keys(nd.script).length) {
      childSpecs.push({ title: 'Script Hooks', sub: Object.keys(nd.script).join(', '), color: '#f0f078', children: [] });
    }
    if (this.graph?.rig) {
      childSpecs.push({ title: 'PoseModifier (IK)', sub: `${this.graph.rig.left}/${this.graph.rig.right}`, color: '#eec18f', children: [] });
    }

    for (const ch of childSpecs) {
      const bx = 435;
      const by = curY;
      this._drawFlowLink(ctx, stBox.x + stBox.w, stBox.y + 26, bx, by + 22);
      this._drawFlowBox(ctx, bx, by, 175, 44, ch.color, '#0a1420', ch.title, ch.sub.slice(0, 26));
      let subY = by;
      for (const leaf of ch.children) {
        if (!leaf) continue;
        const lx = 655;
        this._drawFlowLink(ctx, bx + 175, by + 22, lx, subY + 18);
        this._drawFlowBox(ctx, lx, subY, 150, 36, '#aecae9', '#0a1420', leaf, this.bindings[leaf] || 'Clip');
        this._flowHitBoxes.push({ x: lx, y: subY, w: 150, h: 36, id: leaf, kind: 'state' });
        subY += 46;
      }
      curY = Math.max(curY + 58, subY + 12);
    }
  }

  _drawFlowBox(ctx, x, y, w, h, bg, fg, title, sub) {
    ctx.fillStyle = bg;
    ctx.strokeStyle = '#ffffff44';
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, 5);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = fg;
    ctx.font = '700 11px Consolas, monospace';
    ctx.fillText(String(title).slice(0, 22), x + 8, y + 17);
    ctx.font = '600 9.5px "Segoe UI", sans-serif';
    ctx.fillText(String(sub).slice(0, 28), x + 8, y + 32);
  }

  _drawFlowLink(ctx, x1, y1, x2, y2) {
    const mx = (x1 + x2) * 0.5;
    ctx.strokeStyle = '#6da6df';
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(x1, y1);
    ctx.bezierCurveTo(mx, y1, mx, y2, x2, y2);
    ctx.stroke();
  }
}
