(() => {
  const NS = "http://www.w3.org/2000/svg";
  const COLORS = ["#74d9c8", "#f2b86f", "#8fb8ff", "#e79ab9", "#c0adff", "#a9d87c", "#ff947b", "#76c9e8"];
  const TOOL_NAMES = { suit: "옷감", cloth: "옷감", fabric: "옷감", hair: "커팅", pull: "당기기", press: "누르기", water: "물 뿌리기" };
  const TOOL_GLYPHS = {
    suit: "M5 18 18 5m-10 0 7 7M5 5l3 3m8 8 3 3",
    cloth: "M5 18 18 5m-10 0 7 7M5 5l3 3m8 8 3 3",
    fabric: "M5 18 18 5m-10 0 7 7M5 5l3 3m8 8 3 3",
    press: "M12 3v13m-5-5 5 5 5-5M4 20h16",
    pull: "M12 20V4m-5 5 5-5 5 5M4 20h16",
    water: "M12 2Q5 11 5 15a7 7 0 0 0 14 0Q19 11 12 2Z",
    hair: "M5 5v14M9 5v14M13 5v14M17 5v14M4 8h14M4 12h14M4 16h14"
  };

  const svg = (className, viewBox) => {
    const node = document.createElementNS(NS, "svg");
    node.setAttribute("viewBox", viewBox);
    node.setAttribute("aria-hidden", "true");
    if (className) node.setAttribute("class", className);
    return node;
  };

  const path = (d) => {
    const node = document.createElementNS(NS, "path");
    node.setAttribute("d", d);
    return node;
  };

  const toolKind = (tool) => {
    const key = String(tool ?? "").toLowerCase();
    if (key === "suit" || key === "cloth" || key === "fabric") return "suit";
    if (["hair","press","pull","water"].includes(key)) return key;
    return "other";
  };

  const peerColor = (id) => {
    const text = String(id ?? "");
    let hash = 2166136261;
    for (let i = 0; i < text.length; i++) hash = Math.imul(hash ^ text.charCodeAt(i), 16777619);
    return COLORS[(hash >>> 0) % COLORS.length];
  };

  window.createCuttingOverlay = () => {
    const root = document.createElement("div");
    root.className = "cut-live-overlay";
    root.setAttribute("aria-hidden", "true");

    const style = document.createElement("style");
    style.textContent = `
      .cut-live-overlay { position:fixed; inset:0; z-index:2147483000; pointer-events:none; overflow:hidden; color:#eef3f7; font:600 12px/1.2 system-ui,"Apple SD Gothic Neo","Malgun Gothic",sans-serif; }
      .cut-live-peer[hidden], .cut-live-toast[hidden] { display:none; }
      .cut-live-toast { position:fixed; top:calc(104px + env(safe-area-inset-top, 0px)); left:50%; transform:translateX(-50%); max-width:calc(100vw - 28px); padding:7px 11px; border:1px solid #f1bd7a55; border-radius:999px; background:#171a20ed; color:#f4d1a2; box-shadow:0 4px 14px #0004; white-space:nowrap; }
      .cut-live-strokes { position:fixed; inset:0; width:100vw; height:100vh; overflow:visible; }
      .cut-live-stroke { fill:none; stroke-linecap:round; stroke-linejoin:round; stroke-width:3; opacity:.82; vector-effect:non-scaling-stroke; transition:opacity .65s ease; }
      .cut-live-stroke.is-fading { opacity:0; }
      .cut-live-peer { position:fixed; left:0; top:0; display:flex; align-items:flex-start; color:var(--cut-live-peer); filter:drop-shadow(0 2px 4px #0008); will-change:left,top,opacity; transition:opacity .35s ease; }
      .cut-live-peer.is-fading { opacity:0; }
      .cut-live-cursor { width:23px; height:27px; overflow:visible; flex:none; }
      .cut-live-cursor path { fill:#101720; stroke:currentColor; stroke-width:1.8; stroke-linejoin:round; }
      .cut-live-label { position:absolute; top:5px; left:26px; display:flex; align-items:center; gap:4px; padding:3px 6px 3px 5px; border:1px solid color-mix(in srgb, currentColor 42%, transparent); border-radius:7px; background:#101720eF; color:currentColor; font-size:10px; line-height:1.1; white-space:nowrap; }
      .cut-live-label > svg { width:11px; height:11px; fill:none; stroke:currentColor; stroke-width:1.7; stroke-linecap:round; stroke-linejoin:round; }
      .cut-live-label > span { color:#edf2f6; }
      @media (max-width:760px) { .cut-live-toast { top:calc(86px + env(safe-area-inset-top, 0px)); } }
      @media (prefers-reduced-motion:reduce) { .cut-live-peer,.cut-live-stroke { transition:none; } }
    `;

    const toast = document.createElement("div");
    toast.className = "cut-live-toast";
    toast.hidden = true;

    const strokes = svg("cut-live-strokes", "0 0 1 1");
    strokes.setAttribute("preserveAspectRatio", "none");
    const peersLayer = document.createElement("div");
    peersLayer.className = "cut-live-peers";

    root.append(style, toast, strokes, peersLayer);
    document.body.appendChild(root);

    const peers = new Map();
    const paths = new Map();
    let toastTimer = 0;
    let disposed = false;

    const clearTimer = (entry, key) => {
      if (entry[key]) clearTimeout(entry[key]);
      entry[key] = 0;
    };

    const makePeer = (id, tool) => {
      const color = peerColor(id);
      const node = document.createElement("div");
      node.className = "cut-live-peer";
      node.style.setProperty("--cut-live-peer", color);
      node.style.color = color;

      const cursor = svg("cut-live-cursor", "0 0 24 28");
      cursor.append(path("M3 2 20 15l-7.2.7-3.1 7.1Z"));
      const label = document.createElement("div");
      label.className = "cut-live-label";
      const toolIcon = svg("", "0 0 24 24");
      toolIcon.append(path(TOOL_GLYPHS[tool] || "M5 5h14v14H5zM8 9h8M8 13h8M8 17h5"));
      const name = document.createElement("span");
      name.textContent = TOOL_NAMES[tool] || "조작";
      label.append(toolIcon, name);
      node.append(cursor, label);
      peersLayer.appendChild(node);

      const entry = { node, label, tool, dragging: false, x: 0, y: 0, hideTimer: 0 };
      peers.set(String(id), entry);
      return entry;
    };

    const positionPeer = (entry, x, y) => {
      entry.x = x;
      entry.y = y;
      entry.node.style.left = `${x * 100}vw`;
      entry.node.style.top = `${y * 100}vh`;
      entry.label.style.left = x > 0.7 ? "auto" : "";
      entry.label.style.right = x > 0.7 ? "26px" : "";
      entry.node.classList.remove("is-fading");
    };

    const drawPath = (entry) => {
      const points = entry.points;
      if (!points || points.length < 2) return;
      const w = Math.max(1, window.innerWidth);
      const h = Math.max(1, window.innerHeight);
      strokes.setAttribute("viewBox", `0 0 ${w} ${h}`);
      const d = points.map((p, i) => `${i ? "L" : "M"}${(p.x * w).toFixed(1)} ${(p.y * h).toFixed(1)}`).join(" ");
      entry.path.setAttribute("d", d);
    };

    const beginStroke = (id, tool, x, y) => {
      const existing = paths.get(id);
      if (existing) {
        clearTimer(existing, "removeTimer");
        existing.path.remove();
      }
      const line = document.createElementNS(NS, "path");
      line.setAttribute("class", "cut-live-stroke");
      line.setAttribute("stroke", peerColor(id));
      strokes.appendChild(line);
      const entry = { path: line, points: [{ x, y }], tool, removeTimer: 0 };
      paths.set(id, entry);
      return entry;
    };

    const addPoint = (entry, x, y) => {
      const previous = entry.points[entry.points.length - 1];
      if (previous && Math.hypot((x - previous.x) * window.innerWidth, (y - previous.y) * window.innerHeight) < 2) return;
      entry.points.push({ x, y });
      if (entry.points.length > 360) entry.points.splice(1, 1);
      drawPath(entry);
    };

    const endStroke = (id) => {
      const stroke = paths.get(id);
      if (!stroke) return;
      stroke.path.classList.add("is-fading");
      clearTimer(stroke, "removeTimer");
      stroke.removeTimer = setTimeout(() => {
        stroke.path.remove();
        if (paths.get(id) === stroke) paths.delete(id);
      }, 2600);
    };

    const expirePeer = (id, entry, delay = 2800) => {
      clearTimer(entry, "hideTimer");
      entry.hideTimer = setTimeout(() => {
        if (peers.get(id) !== entry || entry.dragging) return;
        entry.node.classList.add("is-fading");
        entry.hideTimer = setTimeout(() => {
          if (peers.get(id) === entry && !entry.dragging) {
            entry.node.remove();
            peers.delete(id);
          }
        }, 380);
      }, delay);
    };

    const resize = () => {
      strokes.setAttribute("viewBox", `0 0 ${Math.max(1, window.innerWidth)} ${Math.max(1, window.innerHeight)}`);
      for (const entry of paths.values()) drawPath(entry);
    };
    window.addEventListener("resize", resize, { passive: true });

    return {
      presence(total, count) {
        if (disposed) return;
        parent.postMessage({type:'cut-presence',total,count,offline:false},location.origin);
      },

      offline() {
        if (!disposed) parent.postMessage({type:'cut-presence',offline:true},location.origin);
      },

      pointer(id, tool, phase, x, y) {
        if (disposed) return;
        const key = String(id);
        const px = Math.max(0, Math.min(1, Number(x) || 0));
        const py = Math.max(0, Math.min(1, Number(y) || 0));
        const kind = toolKind(tool);
        let entry = peers.get(key);
        if (!entry) entry = makePeer(key, kind);
        if (entry.tool !== kind) {
          entry.tool = kind;
          const name = entry.label.querySelector("span");
          const icon = entry.label.querySelector("svg path");
          name.textContent = TOOL_NAMES[kind] || "조작";
          icon.setAttribute("d", TOOL_GLYPHS[kind] || "M5 5h14v14H5zM8 9h8M8 13h8M8 17h5");
        }
        positionPeer(entry, px, py);
        clearTimer(entry, "hideTimer");

        const event = String(phase ?? "").toLowerCase();
        const starts = event === "down" || event === "start" || event === "begin";
        const ends = event === "up" || event === "end" || event === "finish" || event === "cancel";
        if (starts) {
          entry.dragging = kind !== "other";
          if (kind === "suit" || kind === "hair") beginStroke(key, kind, px, py);
        } else if (entry.dragging && event === "move") {
          const stroke = paths.get(key);
          if (stroke) addPoint(stroke, px, py);
        }
        if (ends) {
          if (event === "up" && paths.has(key)) addPoint(paths.get(key), px, py);
          entry.dragging = false;
          endStroke(key);
          expirePeer(key, entry);
        } else if (!entry.dragging) {
          expirePeer(key, entry);
        }
      },

      remove(id) {
        const key = String(id);
        const entry = peers.get(key);
        if (entry) {
          clearTimer(entry, "hideTimer");
          entry.node.remove();
          peers.delete(key);
        }
        const stroke = paths.get(key);
        if (stroke) {
          clearTimer(stroke, "removeTimer");
          stroke.path.remove();
          paths.delete(key);
        }
      },

      reset() {
        if (disposed) return;
        for (const [key] of peers) this.remove(key);
        for (const [key] of paths) this.remove(key);
        clearTimeout(toastTimer);
        toastTimer = 0;
        toast.hidden = true;
      },

      busy(tool) {
        if (disposed) return;
        const kind = toolKind(tool);
        const name = TOOL_NAMES[kind] || "도구";
        toast.textContent = `${name} 사용 중`;
        toast.hidden = false;
        clearTimeout(toastTimer);
        toastTimer = setTimeout(() => {
          toast.hidden = true;
          toastTimer = 0;
        }, 1800);
      },

      destroy() {
        if (disposed) return;
        this.reset();
        disposed = true;
        window.removeEventListener("resize", resize);
        root.remove();
      }
    };
  };
})();
