(() => {
  const COL_LABELS = {
    cicitoon: "CiciToon",
    mihoyo_official: "miHoYo 공식",
    hi3_swimsuit: "HI3 수영복",
  };

  const state = {
    report: null,
    marmoset: null,
    collection: "all",
    slug: "furina",
    view: "face",
    mode: "3way",
    sortKey: "p3_mae",
    sortDir: "desc",
    marmosetCache: new Map(),
  };

  const $ = (sel) => document.querySelector(sel);
  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

  function getShotMetric(passName, slug, view) {
    const arr = state.report?.passes?.[passName]?.shots || [];
    return arr.find((x) => x.slug === slug && x.view === view) || null;
  }

  function getChar(slug) {
    return (state.report?.characters || []).find((c) => c.slug === slug) || null;
  }

  async function probeMarmosetSlot(slug, view) {
    const key = `${slug}_${view}`;
    if (state.marmosetCache.has(key)) return state.marmosetCache.get(key);
    const slot = (state.marmoset?.slots || []).find((s) => s.slug === slug && s.view === view);
    const candidates = [
      slot?.expectedPathWebp || `shots/marmoset/${slug}_${view}.webp`,
      slot?.expectedPathPng || `shots/marmoset/${slug}_${view}.png`,
    ];
    for (const url of candidates) {
      try {
        const res = await fetch(url, { method: "HEAD" });
        if (res.ok) {
          state.marmosetCache.set(key, url);
          return url;
        }
      } catch {
        // Offline/missing drop-in slot stays in placeholder mode.
      }
    }
    state.marmosetCache.set(key, null);
    return null;
  }

  function renderKpis() {
    const p1 = state.report.passes.pass1.summary;
    const p3 = state.report.passes.pass3.summary;
    const mPop = state.marmoset?.populatedCount || 0;
    const mTot = state.marmoset?.totalSlots || 30;
    const cards = [
      ["캐릭터 / 샷", `${state.report.characters.length}종 / ${p3.shot_count}샷`, "CiciToon 1 · miHoYo 4 · HI3 5", false],
      ["Foreground MAE", `${p3.mean_fg_mae.toFixed(2)}`, `Pass 1 ${p1.mean_fg_mae.toFixed(2)} → ${(p1.mean_fg_mae / Math.max(p3.mean_fg_mae, 0.01)).toFixed(1)}× 축소`, false],
      ["SSIM 구조 유사도", `${p3.mean_ssim.toFixed(4)}`, `Pass 1 ${p1.mean_ssim.toFixed(4)} → +${((p3.mean_ssim - p1.mean_ssim) * 100).toFixed(1)}%p`, false],
      ["Silhouette IoU", `${p3.mean_silhouette_iou.toFixed(4)}`, `Pass 1 ${p1.mean_silhouette_iou.toFixed(4)}`, false],
      ["Bg / Luma / RGB Δ", `${p3.mean_bg_rgb_delta.toFixed(2)} / ${p3.mean_abs_fg_luma_delta.toFixed(2)} / ${p3.mean_fg_mean_rgb_delta.toFixed(2)}`, `Pass 1 ${p1.mean_bg_rgb_delta.toFixed(1)} / ${p1.mean_abs_fg_luma_delta.toFixed(1)} / ${p1.mean_fg_mean_rgb_delta.toFixed(1)}`, false],
      ["Marmoset 슬롯", `${mPop} / ${mTot}`, mPop > 0 ? "실제 샷 활성" : "Drop-In 대기 (Toolbag 미설치)", mPop === 0],
    ];
    $("#kpi-grid").innerHTML = cards
      .map(
        ([label, val, sub, warn]) => `
        <div class="kpi-card">
          <div class="kpi-label">${esc(label)}</div>
          <div class="kpi-value">${esc(val)}</div>
          <div class="kpi-sub${warn ? " warn" : ""}">${esc(sub)}</div>
        </div>`
      )
      .join("");
  }

  function renderCharStrip() {
    const filtered = state.report.characters.filter(
      (c) => state.collection === "all" || c.collection === state.collection
    );
    if (!filtered.some((c) => c.slug === state.slug) && filtered.length) {
      state.slug = filtered[0].slug;
    }
    $("#char-strip").innerHTML = filtered
      .map((c) => {
        const m = getShotMetric("pass3", c.slug, state.view);
        return `<button type="button" class="char-btn${c.slug === state.slug ? " active" : ""}" data-slug="${esc(c.slug)}">
          ${esc(c.display_name)}
          <span class="tag">${m ? `MAE ${m.fg_mae.toFixed(1)}` : ""}</span>
        </button>`;
      })
      .join("");
    $("#char-strip").querySelectorAll(".char-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.slug = btn.dataset.slug;
        renderCharStrip();
        renderStage();
        renderTable();
      });
    });
  }

  function bindSwipe(wrap) {
    const overlay = wrap.querySelector(".swipe-overlay");
    const handle = wrap.querySelector(".swipe-handle");
    let dragging = false;
    const setPct = (clientX) => {
      const rect = wrap.getBoundingClientRect();
      const pct = Math.max(0, Math.min(100, ((clientX - rect.left) / rect.width) * 100));
      overlay.style.clipPath = `inset(0 ${100 - pct}% 0 0)`;
      handle.style.left = `${pct}%`;
    };
    wrap.addEventListener("pointerdown", (e) => {
      dragging = true;
      wrap.setPointerCapture(e.pointerId);
      setPct(e.clientX);
    });
    wrap.addEventListener("pointermove", (e) => {
      if (dragging) setPct(e.clientX);
    });
    const end = () => { dragging = false; };
    wrap.addEventListener("pointerup", end);
    wrap.addEventListener("pointercancel", end);
  }

  async function renderStage() {
    const ch = getChar(state.slug);
    if (!ch) return;
    const v = state.view;
    const shot = ch.shots[v];
    const bUrl = `shots/blender/${ch.slug}_${v}.webp`;
    const p1Url = `shots/godot_pass1/${ch.slug}_${v}.webp`;
    const p3Url = `shots/godot_final/${ch.slug}_${v}.webp`;
    const dUrl = `shots/diff/${ch.slug}_${v}.webp`;

    $("#stage-subtitle").textContent = `${ch.display_name} · ${v.toUpperCase()} (${shot.width}×${shot.height}, FOV ${shot.fov_v_deg.toFixed(1)}°) · ${ch.tris.toLocaleString()} tris`;

    const body = $("#stage-body");
    if (state.mode === "3way") {
      const mUrl = await probeMarmosetSlot(ch.slug, v);
      const marmosetContent = mUrl
        ? `<img src="${esc(mUrl)}" alt="Marmoset Toolbag ${esc(ch.slug)} ${esc(v)}" />`
        : `<div class="marmoset-placeholder">
            <strong>Marmoset 슬롯 대기 중</strong>
            <span>이미지 투입 시 자동 활성화됩니다.</span>
            <div class="spec-box">path: shots/marmoset/${esc(ch.slug)}_${esc(v)}.webp\nsize: ${shot.width}x${shot.height}\nfov_v: ${shot.fov_v_deg.toFixed(3)} deg\npos: [${shot.cam_pos.map((n) => n.toFixed(3)).join(", ")}]\ntgt: [${shot.cam_target.map((n) => n.toFixed(3)).join(", ")}]</div>
          </div>`;

      body.innerHTML = `<div class="grid-3way">
        <div class="shot-card">
          <header><span>Blender 4.3 EEVEE Next</span><span class="badge">기준 Ref</span></header>
          <img src="${esc(bUrl)}" alt="Blender ${esc(ch.slug)} ${esc(v)}" />
        </div>
        <div class="shot-card">
          <header><span>Marmoset Toolbag</span><span class="badge">${mUrl ? "Active" : "Drop-In Slot"}</span></header>
          ${marmosetContent}
        </div>
        <div class="shot-card">
          <header><span>Godot 4.7.2 MMD Toon</span><span class="badge">Pass 3 Final</span></header>
          <img src="${esc(p3Url)}" alt="Godot Pass 3 ${esc(ch.slug)} ${esc(v)}" />
        </div>
      </div>`;
    } else if (state.mode === "swipe-bg" || state.mode === "swipe-p13") {
      const leftUrl = state.mode === "swipe-bg" ? bUrl : p1Url;
      const rightUrl = p3Url;
      const leftLbl = state.mode === "swipe-bg" ? "Blender 4.3" : "Godot Pass 1";
      const rightLbl = "Godot Pass 3";
      body.innerHTML = `<div class="swipe-wrap" id="swipe-box">
        <img src="${esc(rightUrl)}" alt="${esc(rightLbl)}" />
        <div class="swipe-overlay"><img src="${esc(leftUrl)}" alt="${esc(leftLbl)}" /></div>
        <div class="swipe-handle"></div>
        <div class="swipe-labels"><span>${esc(leftLbl)}</span><span>${esc(rightLbl)}</span></div>
      </div>`;
      bindSwipe($("#swipe-box"));
    } else {
      body.innerHTML = `<div class="diff-grid">
        <div class="shot-card">
          <header><span>Blender 4.3</span><span class="badge">Ref</span></header>
          <img src="${esc(bUrl)}" alt="Blender ${esc(ch.slug)} ${esc(v)}" />
        </div>
        <div class="shot-card">
          <header><span>Godot Pass 3</span><span class="badge">Final</span></header>
          <img src="${esc(p3Url)}" alt="Godot ${esc(ch.slug)} ${esc(v)}" />
        </div>
        <div class="shot-card">
          <header><span>3× Amplified |Diff|</span><span class="badge">Heatmap</span></header>
          <img src="${esc(dUrl)}" alt="Diff heatmap ${esc(ch.slug)} ${esc(v)}" />
        </div>
      </div>`;
    }

    const m1 = getShotMetric("pass1", ch.slug, v);
    const m3 = getShotMetric("pass3", ch.slug, v);
    if (m1 && m3) {
      $("#shot-metrics-bar").innerHTML = [
        ["MAE", `${m1.fg_mae.toFixed(2)} → ${m3.fg_mae.toFixed(2)}`],
        ["SSIM", `${m1.ssim.toFixed(4)} → ${m3.ssim.toFixed(4)}`],
        ["IoU", `${m3.silhouette_iou.toFixed(4)}`],
        ["Bg Δ", `${m3.bg_rgb_delta.toFixed(2)}`],
        ["Luma Δ", `${m3.fg_luma_delta >= 0 ? "+" : ""}${m3.fg_luma_delta.toFixed(2)}`],
        ["RGB Δ", `${m3.fg_mean_rgb_delta.toFixed(2)}`],
      ]
        .map(([k, val]) => `<div class="metric-chip">${esc(k)}<b>${esc(val)}</b></div>`)
        .join("");
    }
  }

  function buildRows() {
    const p1List = state.report.passes.pass1.shots;
    const p3List = state.report.passes.pass3.shots;
    const rows = [];
    for (const m3 of p3List) {
      const m1 = p1List.find((x) => x.slug === m3.slug && x.view === m3.view);
      const ch = getChar(m3.slug);
      rows.push({
        slug: m3.slug,
        view: m3.view,
        label: `${m3.slug} · ${m3.view}`,
        collection: ch?.collection || "",
        p1_mae: m1 ? m1.fg_mae : 0,
        p3_mae: m3.fg_mae,
        mae_delta: (m1 ? m1.fg_mae : 0) - m3.fg_mae,
        p3_iou: m3.silhouette_iou,
        p3_luma: m3.fg_luma_delta,
        p3_rgb: m3.fg_mean_rgb_delta,
        p3_ssim: m3.ssim,
        tris: ch?.tris || 0,
      });
    }
    rows.sort((a, b) => {
      const k = state.sortKey;
      const av = k === "slug" ? a.label : k === "p3_luma" ? Math.abs(a[k]) : a[k];
      const bv = k === "slug" ? b.label : k === "p3_luma" ? Math.abs(b[k]) : b[k];
      const cmp = typeof av === "string" ? av.localeCompare(bv) : av - bv;
      return state.sortDir === "asc" ? cmp : -cmp;
    });
    return rows;
  }

  function renderTable() {
    const rows = buildRows();
    $("#metrics-tbody").innerHTML = rows
      .map(
        (r) => `<tr data-slug="${esc(r.slug)}" data-view="${esc(r.view)}" class="${r.slug === state.slug && r.view === state.view ? "selected" : ""}">
          <td><strong>${esc(r.slug)}</strong> · ${esc(r.view)}</td>
          <td><span class="col-badge">${esc(COL_LABELS[r.collection] || r.collection)}</span></td>
          <td>${r.p1_mae.toFixed(2)}</td>
          <td class="good">${r.p3_mae.toFixed(2)}</td>
          <td>-${r.mae_delta.toFixed(2)}</td>
          <td>${r.p3_iou.toFixed(4)}</td>
          <td>${r.p3_luma >= 0 ? "+" : ""}${r.p3_luma.toFixed(2)}</td>
          <td>${r.p3_rgb.toFixed(2)}</td>
          <td>${r.p3_ssim.toFixed(4)}</td>
          <td>${r.tris.toLocaleString()}</td>
        </tr>`
      )
      .join("");
    $("#metrics-tbody").querySelectorAll("tr").forEach((tr) => {
      tr.addEventListener("click", () => {
        state.slug = tr.dataset.slug;
        state.view = tr.dataset.view;
        $("#view-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.view === state.view));
        renderCharStrip();
        renderStage();
        renderTable();
        $("#stage-title").scrollIntoView({ behavior: "smooth", block: "start" });
      });
    });
  }

  function renderUpstreamFixes() {
    const fixes = state.report.upstreamFixes || [];
    $("#upstream-fixes").innerHTML = fixes.map((t) => `<li>${esc(t)}</li>`).join("");
  }

  function wireControls() {
    $("#mode-tabs").querySelectorAll("button").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.mode = btn.dataset.mode;
        $("#mode-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b === btn));
        renderStage();
      });
    });
    $("#collection-filters").querySelectorAll("button").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.collection = btn.dataset.col;
        $("#collection-filters").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b === btn));
        renderCharStrip();
        renderStage();
        renderTable();
      });
    });
    $("#view-tabs").querySelectorAll("button").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.view = btn.dataset.view;
        $("#view-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b === btn));
        renderCharStrip();
        renderStage();
        renderTable();
      });
    });
    document.querySelectorAll("#metrics-table th[data-sort]").forEach((th) => {
      th.addEventListener("click", () => {
        const key = th.dataset.sort;
        if (state.sortKey === key) state.sortDir = state.sortDir === "asc" ? "desc" : "asc";
        else { state.sortKey = key; state.sortDir = "desc"; }
        renderTable();
      });
    });
  }

  async function init() {
    const [reportRes, marmosetRes] = await Promise.all([
      fetch("data/parity-report.json"),
      fetch("data/marmoset-slots.json"),
    ]);
    state.report = await reportRes.json();
    state.marmoset = await marmosetRes.json();
    renderKpis();
    renderCharStrip();
    renderUpstreamFixes();
    wireControls();
    renderTable();
    await renderStage();
  }

  init().catch((err) => {
    $("#stage-body").innerHTML = `<div class="marmoset-placeholder"><strong>데이터 로드 오류</strong><span>${esc(err.message)}</span></div>`;
  });
})();
