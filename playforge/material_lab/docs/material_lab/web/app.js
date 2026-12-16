'use strict';
const $ = s => document.querySelector(s), all = s => [...document.querySelectorAll(s)];
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const states = ['미검토', '검토 중', '채택', '보류', '제외'];
const routes = ['샘플', '애드온', '엔진 검토', '보류', '관리 폴더'];
const categories = ['마스터 셰이더', '재질 함수·레이어', '캐릭터 아키타입', '파트·액세서리·비플레이어', '참조·보류'];
const priorities = ['P0', 'P1', 'P2', 'P3', '—'];
const mobiles = ['적합', '조건부', '부적합'];
const efforts = ['소', '중', '대'];
const kinds = {
  godot: 'Godot 4.7.2 Mobile 실시간 GPU PoC',
  gallery: 'UE 5.4 원본 내장 썸네일 갤러리',
  poc: '웹 PoC · 개념 시연',
  admin: 'UE 프로젝트 구조도'
};
const options = (vs, v) => vs.map(x => '<option ' + (x === v ? 'selected' : '') + '>' + esc(x) + '</option>').join('');
const fmt = x => Number(x).toLocaleString('ko-KR'), per = 12, narrow = matchMedia('(max-width:900px)');
const implementationFilters = ['전체', '적용 완료', '애드온', '샘플', '미적용'];
let items = [], selected, tab = '전체', implementationFilter = '전체', page = 0, sort = 'priority', dir = 1, dirty = false, busy = false, timer;
if (location.hash) history.replaceState(null, '', location.pathname);
const cache = new Map();
let live = { enabled: false, angle: 0, amount: 0.45, post: 1, hero: 0, busy: false, controller: null, seq: 0, auto: false, dragX: null };
let metricsTimer;

function toast(s) {
  clearTimeout(timer);
  $('#toast').textContent = s;
  $('#toast').hidden = false;
  timer = setTimeout(() => { $('#toast').hidden = true; }, 4000);
}
async function api(path, opts = {}) {
  const r = await fetch('/api/' + path, opts);
  if (!r.ok) throw Object.assign(new Error('HTTP ' + r.status), { code: r.status });
  return path.startsWith('image/') ? r.blob() : r.json();
}
function loadImages() {
  all('[data-img]').forEach(el => {
    const id = el.dataset.img;
    if (!cache.has(id)) cache.set(id, api('image/' + id).then(b => URL.createObjectURL(b)));
    cache.get(id).then(url => { el.src = url; }).catch(() => {
      cache.delete(id);
      el.alt = '이미지 재시도';
      el.onclick = () => loadImages();
    });
  });
}
function guard() {
  return !busy && (!dirty || confirm('저장하지 않은 검토 내용을 버리시겠습니까?'));
}
function mark() {
  dirty = true;
  $('#saving').textContent = '저장 전';
  $('#saving').className = 'dirty';
}
window.onbeforeunload = e => { if (dirty || busy) { e.preventDefault(); e.returnValue = ''; } };

async function reload() {
  if (!guard()) return;
  try {
    const data = await api('catalog');
    items = data.items;
    refreshMetrics();
    clearInterval(metricsTimer);
    metricsTimer = setInterval(refreshMetrics, 15000);
    $('main').hidden = false;
    $('#download').disabled = false;
    document.body.classList.toggle('readOnly', !!data.readOnly);
    $('#sync').textContent = data.readOnly ? '읽기 전용' : '서버 연결됨';
    $('#sync').className = 'ok';
    const content = items.filter(a => a.priority !== '—').length;
    const short = items.filter(a => ['P0', 'P1'].includes(a.priority)).length;
    const eng = items.filter(a => a.review.route === '엔진 검토').length;
    [
      ['분석 대상 ' + content, 0],
      ['우선 후보 P0~P1 ' + short, 1],
      ['엔진 검토 ' + eng, 2],
      ['전체 자료 ' + items.length, 3]
    ].forEach(([txt, i]) => { $('#scope').options[i].textContent = txt; });
    selected = items.find(a => a.id === selected?.id) || items.find(a => a.name === 'M_CharacterParent_2023') || items[0];
    dirty = false;
    render();
  } catch (e) {
    $('#sync').textContent = '연결 실패';
    $('#sync').className = '';
    toast('서버에 연결할 수 없습니다. 새로고침으로 다시 시도하세요.');
  }
}

function filtered(mode = implementationFilter) {
  const q = $('#q').value.trim().toLowerCase(), scope = $('#scope').value;
  const arr = items.filter(a => {
    const implementation = implementationOf(a);
    if (mode === '적용 완료' && !a.renders) return false;
    if (mode === '애드온' && implementation !== '애드온') return false;
    if (mode === '샘플' && implementation !== '샘플') return false;
    if (mode === '미적용' && implementation !== '미적용') return false;
    if (scope === 'content' && a.priority === '—') return false;
    if (scope === 'short' && !['P0', 'P1'].includes(a.priority)) return false;
    if (scope === 'engine' && a.review.route !== '엔진 검토') return false;
    if ($('#category').value && a.category !== $('#category').value) return false;
    if ($('#kind').value && a.preview !== $('#kind').value) return false;
    for (const k of ['priority', 'route', 'mobile', 'effort']) {
      if ($('#' + k).value && a.review[k] !== $('#' + k).value) return false;
    }
    return !q || [a.title, a.name, a.category, a.source, a.shading_models, a.engine_nodes, a.yebis_npr_link, a.decision, a.verify_task, a.examples, a.review.notes, a.ai.opinion, kinds[a.preview]].join(' ').toLowerCase().includes(q);
  });
  return arr.sort((a, b) => {
    if (sort === 'name') return dir * a.title.localeCompare(b.title);
    const pCmp = dir * (priorities.indexOf(a.review.priority) - priorities.indexOf(b.review.priority));
    if (pCmp !== 0) return pCmp;
    const gCmp = (b.godot_shot ? 1 : 0) - (a.godot_shot ? 1 : 0);
    if (gCmp !== 0) return gCmp;
    return a.title.localeCompare(b.title);
  });
}

function implementationLabel(a) {
  if (a.renders) return '적용 완료 · ' + a.route;
  if (a.godot_shot) return '미적용 · PoC만 있음';
  return implementationOf(a);
}

function implementationOf(a) {
  if (a.renders) return a.route === '애드온' || a.route === '샘플' ? a.route : '적용 완료';
  return a.route === '관리 폴더' ? '관리 제외' : '미적용';
}

function visible() {
  return filtered().filter(a => tab === '전체' || a.review.status === tab);
}
function tile(a) {
  return '<img class="tile" alt="' + esc(kinds[a.preview] || '') + '" data-img="' + a.id + '-sm">';
}

function render() {
  const arr = filtered(), rows = arr.filter(a => tab === '전체' || a.review.status === tab);
  const total = items.filter(a => a.priority !== '—');
  const done = total.filter(a => states.indexOf(a.review.status) >= 2).length;
  $('#bar').max = total.length;
  $('#bar').value = done;
  $('#progress').textContent = done + ' / ' + total.length;
  $('#tabs').innerHTML = ['전체', ...states].map(t =>
    '<button data-tab="' + t + '" class="' + (t === tab ? 'active' : '') + '">' + t + '<b>' + arr.filter(a => t === '전체' || a.review.status === t).length + '</b></button>'
  ).join('');
  const pool = filtered('전체').filter(a => tab === '전체' || a.review.status === tab);
  const implementationCounts = {
    '전체': pool.length,
    '적용 완료': pool.filter(a => a.renders).length,
    '애드온': pool.filter(a => a.renders && a.route === '애드온').length,
    '샘플': pool.filter(a => a.renders && a.route === '샘플').length,
    '미적용': pool.filter(a => implementationOf(a) === '미적용').length
  };
  $('#implementationFilters').innerHTML = implementationFilters.map(t =>
    '<button type="button" data-implementation="' + t + '" class="' + (t === implementationFilter ? 'active' : '') + '" aria-pressed="' + (t === implementationFilter) + '">' + t + '<b>' + fmt(implementationCounts[t]) + '</b></button>'
  ).join('');
  const pages = Math.max(1, Math.ceil(rows.length / per));
  page = Math.min(page, pages - 1);
  const slice = rows.slice(page * per, (page + 1) * per);
  if (!slice.includes(selected)) selected = slice[0];
  $('#count').textContent = rows.length + '건';
  $('#page').textContent = (page + 1) + ' / ' + pages;
  $('#prev').disabled = page === 0;
  $('#next').disabled = page + 1 >= pages;
  $('#rows').innerHTML = slice.map(a => {
    const rCls = a.review.route === '엔진 검토' ? 'routeText routeEngine' : 'routeText';
    const sub = [a.category, a.shading_models !== '—' ? a.shading_models.split(',')[0] : a.source, a.review.mobile, '규모 ' + a.review.effort].join(' · ');
    return '<button class="row entry ' + (a === selected ? 'selected' : '') + '" data-id="' + a.id + '">' +
      '<span class="asset">' + tile(a) + '<div><strong>' + esc(a.title) + '</strong><small>' + esc(sub) + '</small><em class="implementationTag' + (a.renders ? '' : ' pending') + '">' + esc(implementationLabel(a)) + '</em></div></span>' +
      '<span class="rank ' + a.review.priority + '">' + esc(a.review.priority) + '</span>' +
      '<span class="' + rCls + '">' + esc(a.review.route) + '</span>' +
      '<span class="badge s' + states.indexOf(a.review.status) + '">' + esc(a.review.status) + '</span></button>';
  }).join('') || '<div class="empty">조건에 맞는 에셋·셰이더가 없습니다.</div>';
  $('#sortName').textContent = '에셋 / 셰이더 ' + (sort === 'name' ? (dir > 0 ? '↑' : '↓') : '↕');
  $('#sortPriority').textContent = '우선순위 ' + (sort === 'priority' ? (dir > 0 ? '↑' : '↓') : '↕');
  detail();
  loadImages();
}

function openLivePoc(a) {
  const dialog = $('#preview'), canvas = $('#preview canvas'), ctx = canvas.getContext('2d');
  $('#preview img').hidden = true;
  canvas.hidden = false;
  dialog.showModal();
  function loop(t) {
    if (!dialog.open || canvas.hidden) return;
    window.drawPoc(ctx, a, t / 1000);
    requestAnimationFrame(loop);
  }
  requestAnimationFrame(loop);
}

function renderSwitcher(a) {
  if (!a.renders) return '';
  return '<div class="renderSwitch" role="group" aria-label="재질 캡처 비교">' +
    '<button data-level="45" aria-pressed="true">Godot 45%</button>' +
    '<button data-level="83" aria-pressed="false">Godot 83%</button>' +
    '<button data-level="" aria-pressed="false">기존 자료</button></div>';
}

function detail() {
  const a = selected, d = $('#detail');
  stopLive();
  dirty = false;
  if (!a) { d.innerHTML = ''; document.body.classList.remove('open'); return; }
  const r = a.review;
  const field = (k, n, vs) => '<label>' + n + '<select id="edit_' + k + '">' + options(vs, r[k]) + '</select></label>';
  const sizeStr = +a.MiB >= 1024 ? (a.MiB / 1024).toFixed(1) + ' GiB' : a.MiB + ' MiB';
  const hlslBadge = a.custom_hlsl === 'Yes' ? 'Custom HLSL' : '표준 그래프';
  d.innerHTML =
    '<div class="line"><span class="eyebrow">' + esc(a.category) + '　/　' + esc(a.yebis_npr_link) + '</span><button class="dismiss">닫기 ×</button></div>' +
    '<h2>' + esc(a.title) + '</h2>' +
    '<div class="raw">' + esc(a.name) + ' · UE ' + esc(a.ue) + ' · ' + esc(a.source) + (a.godot_shot ? ' · Godot ' + esc(a.godot_shot) : '') + '</div>' +
    '<div class="implementationSummary' + (a.renders ? '' : ' pending') + '">실제 구현　<strong>' + esc(implementationLabel(a)) + '</strong></div>' +
    renderSwitcher(a) +
    '<img alt="' + esc(a.title) + ' 미리보기" class="hero" tabindex="0" data-img="' + a.id + '">' +
    (a.renders ? livePanel() : a.route === '엔진 검토' ? '<section class="liveMetrics"><h3>엔진 대안 검증</h3><div id="engineMetrics"></div></section>' : '') +
    '<div class="pocRow"><p class="caption">' + esc(kinds[a.preview] || '캡처 준비 중') + ' · 클릭하여 확대</p>' +
    '<button id="playPoc">' + (a.preview === 'poc' ? '▷ 웹 PoC 실행' : '▷ 인터랙티브 개념 시연') + '</button></div>' +
    '<section class="assessment"><div class="line"><h3>AI 검토의견</h3><span>모바일 ' + esc(a.ai.mobile) + ' · 규모 ' + esc(a.ai.effort) + '</span></div>' +
    '<p>' + esc(a.ai.opinion) + '</p>' +
    '<small>Godot 4.7.2 Forward Mobile + YEBIS/NPR 연계 기준 분석 · 실기기 벤치마크 별도</small></section>' +
    '<div class="metrics">' +
      [['용량', sizeStr], ['UE 에셋', fmt(a.uasset)], ['셰이딩 모델', a.shading_models === '—' ? '표준/비렌더' : a.shading_models.split(',')[0]], ['그래프', hlslBadge]]
        .map(([k, v]) => '<div><small>' + k + '</small><b>' + esc(v) + '</b></div>').join('') +
    '</div>' +
    '<div class="brief"><h3>포팅 근거 및 검증 과제</h3><p>' + esc(a.decision) + '</p>' +
    '<p><strong>확인 과제　</strong>' + esc(a.verify_task) + '</p>' +
    '<details><summary>UE 노드·파일 구성 · 최초 제안 ' + esc(a.priority + ' / ' + a.route) + '</summary>' +
    '셰이딩 모델: ' + esc(a.shading_models) + '<br>' +
    '엔진 의존 노드: ' + esc(a.engine_nodes) + ' · Custom HLSL: ' + esc(a.custom_hlsl) + '<br>' +
    '대표 에셋: ' + esc(a.examples || '없음') + '<br>' +
    '분포: M ' + fmt(a.M) + ' · MI ' + fmt(a.MI) + ' · MF ' + fmt(a.MF) + ' · SK ' + fmt(a.SK) + ' · T ' + fmt(a.T) +
    '</details></div>' +
    '<div class="form"><div class="line"><h3>포팅 의사결정</h3><span id="saving">' + (r.updated ? '저장 ' + new Date(r.updated).toLocaleString('ko-KR') : '결정 기록 없음') + '</span></div>' +
    '<div class="chipbar">' + states.map((s, i) => '<button aria-pressed="' + (s === r.status) + '" class="s' + i + (s === r.status ? ' chosen' : '') + '">' + s + '</button>').join('') + '</div>' +
    '<div class="fields">' + field('route', '적용 방식', routes) + field('priority', '우선순위', priorities) + field('mobile', '모바일 적합성', mobiles) + field('effort', '구현 규모', efforts) + '</div>' +
    '<label class="notes">내 검토 메모 및 결정 사유<textarea id="notes" rows="2" maxlength="10000" placeholder="Godot 샘플/애드온/엔진 수정 결정 사유 및 확인 결과를 기록하세요.">' + esc(r.notes) + '</textarea></label></div>' +
    '<div class="actions"><button id="save">저장</button><button id="saveNext" class="primary">저장 후 다음 →</button></div>';
  if (document.body.classList.contains('readOnly')) {
    all('.form button,.form select,.form textarea,.actions button').forEach(el => { el.disabled = true; });
  }
  d.scrollTop = 0;
  d.querySelector('.dismiss').onclick = closeDetail;
  all('.chipbar button').forEach(b => b.onclick = () => {
    all('.chipbar button').forEach(c => { c.classList.toggle('chosen', b === c); c.setAttribute('aria-pressed', String(b === c)); });
    mark();
  });
  all('.form select,#notes').forEach(el => el.oninput = mark);
  $('#save').onclick = () => save(false);
  $('#saveNext').onclick = () => save(true);
  if ($('#playPoc')) $('#playPoc').onclick = () => openLivePoc(a);
  const hero = d.querySelector('.hero');
  if (a.renders) {
    const buttons = all('.renderSwitch button');
    const caption = d.querySelector('.caption');
    const original = caption.textContent;
    hero.removeAttribute('data-img');
    function show(button) {
      const level = button.dataset.level;
      buttons.forEach(b => b.setAttribute('aria-pressed', String(button === b)));
      hero.alt = a.title + (level ? ' Godot 조절값 ' + level + '%' : ' 기존 자료');
      caption.textContent = level ? 'Godot Mobile · 조절값 ' + level + '% · 클릭하여 확대' : original;
      hero.onerror = () => {
        if (level) { show(buttons[2]); toast('렌더 캡처를 불러오지 못해 기존 자료를 표시합니다.'); }
        else caption.textContent = '이미지를 불러올 수 없습니다.';
      };
      hero.src = level ? '/api/render/' + a.id + '/' + level : '/api/image/' + a.id;
    }
    buttons.forEach(button => button.onclick = () => show(button));
    show(buttons[0]);
  }
  if (a.renders) {
    bindLive(a);
    const compare = document.createElement('button');
    compare.type = 'button';
    compare.textContent = '기존 자료와 비교';
    compare.onclick = () => {
      d.querySelector('[data-level=""]').click();
      if (!live.enabled) $('#liveToggle').click();
    };
    d.querySelector('.liveControls').append(compare);
  }
  if (hero) {
    hero.onclick = () => { if (hero.src) { $('#preview canvas').hidden = true; $('#preview img').hidden = false; $('#preview img').src = hero.src; $('#preview').showModal(); } };
    hero.onkeydown = e => { if (e.key === 'Enter') hero.click(); };
  }
  if (a.renders || a.route === '엔진 검토') refreshMetrics();
}

function livePanel() {
  return '<section class="livePanel" aria-label="Godot 원격 실시간 3D 프리뷰">' +
    '<div class="line"><h3>Godot 원격 실시간 프리뷰</h3><button type="button" id="liveToggle" aria-pressed="false">프리뷰 켜기</button></div>' +
    '<p class="liveHint">실제 Godot 렌더 프레임 · 드래그하여 회전</p><img id="liveFrame" alt="Godot 원격 3D 프리뷰 대기 중" hidden draggable="false">' +
    '<div class="liveControls"><label>Amount <output id="liveAmountValue">45%</output><input id="liveAmount" type="range" min="0" max="100" value="45"></label>' +
    '<label>YEBIS <select id="livePost"><option value="0">Off</option><option value="1" selected>Split</option><option value="2">On</option></select></label>' +
    '<label class="heroChoice"><input id="liveHero" type="checkbox"> 스키닝 캐릭터 비교</label><label class="autoChoice"><input id="liveAuto" type="checkbox"> 자동 회전</label></div>' +
    '<p id="liveStatus" class="liveStatus" role="status">프리뷰를 켜면 실제 Godot 프레임을 요청합니다.</p>' +
    '<section class="liveMetrics"><div class="line"><h3>성능 측정</h3><span id="metricsUpdated">대기 중</span></div><p class="metricsDevice" id="metricsDevice"></p><div id="metricsValues"></div><p class="metricsDevice" id="metricsBaseline"></p><small>기본 모델 · 후처리 끔 · GPU 중앙값 · 프리뷰 전송 속도와 별도</small></section></section>';
}

function stopLive() {
  live.enabled = false; live.busy = false; live.seq++;
  const oldFrame = $('#liveFrame');
  if (oldFrame?.dataset.url) {
    URL.revokeObjectURL(oldFrame.dataset.url);
    delete oldFrame.dataset.url;
    oldFrame.hidden = true;
  }
  if (live.controller) live.controller.abort();
  live.controller = null;
}

function bindLive(a) {
  Object.assign(live, {angle:0, amount:0.45, post:1, hero:0, auto:false, dragX:null});
  const frame = $('#liveFrame'), status = $('#liveStatus');
  const start = () => { if (live.enabled || !selected || selected.id !== a.id) return; live.enabled = true; $('#liveToggle').textContent = '프리뷰 끄기'; $('#liveToggle').setAttribute('aria-pressed', 'true'); liveLoop(a, live.seq + 1); };
  $('#liveToggle').onclick = () => {
    if (live.enabled) { stopLive(); $('#liveToggle').textContent = '프리뷰 켜기'; $('#liveToggle').setAttribute('aria-pressed', 'false'); status.textContent = '프리뷰가 꺼졌습니다.'; }
    else start();
  };
  $('#liveAmount').oninput = e => { live.amount = Number(e.target.value) / 100; $('#liveAmountValue').value = e.target.value + '%'; };
  $('#livePost').onchange = e => { live.post = Number(e.target.value); };
  $('#liveHero').onchange = e => { live.hero = Number(e.target.checked); };
  $('#liveAuto').onchange = e => { live.auto = e.target.checked; };
  frame.onpointerdown = e => { live.dragX = e.clientX; frame.setPointerCapture(e.pointerId); };
  frame.onpointermove = e => { if (live.dragX === null || live.auto) return; const dx = e.clientX - live.dragX; live.dragX = e.clientX; live.angle = (live.angle + dx * 0.7 + 360) % 360; };
  frame.onpointerup = frame.onpointercancel = () => { live.dragX = null; };
}

async function liveLoop(a, seq) {
  const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
  live.seq = seq;
  while (live.enabled && seq === live.seq && selected?.id === a.id && !document.hidden) {
    if (live.auto) live.angle = (live.angle + 2) % 360;
    const controller = new AbortController(); live.controller = controller; live.busy = true;
    try {
      const query = new URLSearchParams({ angle: String(Math.round(live.angle)), amount: live.amount.toFixed(2), post: String(live.post), hero: String(live.hero) });
      const r = await fetch('/api/live/' + encodeURIComponent(a.id) + '?' + query, { signal: controller.signal });
      if (!r.ok) throw Object.assign(new Error('HTTP ' + r.status), { code: r.status });
      const blob = await r.blob();
      if (!live.enabled || seq !== live.seq || selected?.id !== a.id) break;
      const previous = $('#liveFrame').dataset.url;
      const url = URL.createObjectURL(blob); $('#liveFrame').src = url; $('#liveFrame').dataset.url = url; $('#liveFrame').hidden = false;
      if (previous) URL.revokeObjectURL(previous);
      $('#liveFrame').alt = 'Godot 실시간 프리뷰 · YEBIS ' + ['Off', 'Split', 'On'][live.post] + (live.hero ? ' · 스키닝 캐릭터' : ' · 원본');
      $('#liveStatus').textContent = 'Godot 실시간 프레임 · 회전 ' + Math.round(live.angle) + '° · ' + ['YEBIS Off', 'YEBIS Split', 'YEBIS On'][live.post];
    } catch (e) {
      if (e.name === 'AbortError') break;
      $('#liveStatus').textContent = e.code === 503 ? 'Godot 프리뷰를 사용할 수 없습니다 (503). 서버 연결 후 다시 켜세요.' : 'Godot 프리뷰 요청 실패 · 연결을 확인한 뒤 다시 켜세요.';
      live.enabled = false; $('#liveToggle').textContent = '프리뷰 켜기'; $('#liveToggle').setAttribute('aria-pressed', 'false'); break;
    } finally { live.busy = false; if (live.controller === controller) live.controller = null; }
    await pause(live.auto || live.dragX !== null ? 16 : 68);
  }
}

async function refreshMetrics() {
  try {
    const data = await api('metrics');
    if ($('#engineMetrics')) {
      const probe = data.engine?.[selected?.name];
      $('#engineMetrics').textContent = probe ? (probe.status === 'gpu_pass' ? 'GPU 비교 통과 · ' : '') + probe.summary : '검증 결과 대기 중';
    }
    if (!$('#metricsValues')) return;
    $('#metricsDevice').textContent = [data.device, data.instanced ? '일괄 렌더링 테스트' : '', data.resolution?.join(' × '), data.frames ? data.frames + '프레임' : ''].filter(Boolean).join(' · ') || '측정 대기 중';
    $('#metricsUpdated').textContent = data.updated ? new Date(data.updated).toLocaleString('ko-KR') : '미측정';
    const item = data.items?.[selected?.name] || {};
    const before = data.baseline?.[selected?.name];
    $('#metricsBaseline').textContent = before
      ? '기본 방식 · GPU ' + (before.gpu_ms == null ? '미지원' : Number(before.gpu_ms).toFixed(3) + ' ms') +
        ' · ' + fmt(before.fps) + ' FPS · 드로우콜 ' + fmt(before.draw_calls) + '회'
      : '동일 실행의 기본 측정값 없음';
    $('#metricsValues').innerHTML = [['GPU', item.gpu_ms == null ? '—' : Number(item.gpu_ms).toFixed(3) + ' ms'], ['측정 FPS', item.fps == null ? '—' : fmt(item.fps)], ['Draw calls', item.draw_calls == null ? '—' : fmt(item.draw_calls)], ['상태', item.status || '—']].map(([k,v]) => '<div><small>' + k + '</small><b>' + esc(v) + '</b></div>').join('');
  } catch { if ($('#metricsUpdated')) $('#metricsUpdated').textContent = '측정 정보 연결 실패'; }
}

document.addEventListener('visibilitychange', () => {
  if (document.hidden && live.enabled) { stopLive(); if ($('#liveToggle')) { $('#liveToggle').textContent = '프리뷰 켜기'; $('#liveToggle').setAttribute('aria-pressed', 'false'); $('#liveStatus').textContent = '탭이 비활성화되어 프리뷰 요청을 중단했습니다.'; } }
});

async function save(next) {
  if (!selected || busy) return;
  if (!selected.ai?.opinion?.trim()) { toast('AI 검토의견을 불러온 뒤 저장하세요.'); return; }
  const a = selected, arr = visible(), ix = arr.indexOf(a), after = arr[ix + 1];
  const r = { ...a.review, status: $('.chosen').textContent, notes: $('#notes').value };
  for (const k of ['priority', 'route', 'mobile', 'effort']) r[k] = $('#edit_' + k).value;
  if (r.status === '채택' && ['보류', '관리 폴더'].includes(r.route)) {
    toast('채택 시 적용 방식(샘플/애드온/엔진 검토)을 선택하세요.');
    $('#edit_route').focus();
    return;
  }
  busy = true;
  all('#detail button,#detail select,#notes').forEach(b => b.disabled = true);
  try {
    a.review = await api('review/' + a.id, { method: 'PUT', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(r) });
    dirty = false;
    selected = next && after ? after : a;
    const list = visible();
    if (!list.includes(selected)) selected = list[Math.min(ix, list.length - 1)];
    page = Math.max(0, Math.floor(list.indexOf(selected) / per));
    render();
    if (!next || !after) document.body.classList.remove('open');
    toast(a.title + ' · ' + r.status + ' 저장 완료');
  } catch (e) {
    toast(e.code === 409 ? '다른 기기에서 수정했습니다. 메모를 복사한 뒤 새로고침하세요.' : '저장 실패 · 연결과 입력값을 확인하세요.');
    all('#detail button,#detail select,#notes').forEach(b => b.disabled = false);
  } finally {
    busy = false;
  }
}

function closeDetail() {
  if (guard()) { document.body.classList.remove('open'); render(); }
}
$('#preview').onclose = () => { $('#preview canvas').hidden = true; $('#preview img').hidden = false; };
$('#closePreview').onclick = () => $('#preview').close();
$('#rows').onclick = e => {
  const b = e.target.closest('[data-id]');
  if (!b || !guard()) return;
  selected = items.find(a => a.id === b.dataset.id);
  if (narrow.matches) document.body.classList.add('open');
  render();
};
$('#tabs').onclick = e => {
  const b = e.target.closest('[data-tab]');
  if (b && guard()) { tab = b.dataset.tab; page = 0; render(); }
};
$('#implementationFilters').onclick = e => {
  const b = e.target.closest('[data-implementation]');
  if (b && guard()) { implementationFilter = b.dataset.implementation; page = 0; render(); }
};
let filters = {};
for (const [k, n, v] of [
  ['category', '분류', categories],
  ['route', '적용 방식', routes],
  ['priority', '우선순위', priorities],
  ['mobile', '모바일', mobiles],
  ['effort', '구현 규모', efforts]
]) {
  $('#' + k).innerHTML = '<option value="">' + n + '</option>' + options(v);
}
const controls = all('.tools select,#q');
function remember() { controls.forEach(c => filters[c.id] = c.value); }
remember();
controls.forEach(c => c.oninput = () => {
  if (!guard()) { c.value = filters[c.id]; return; }
  remember(); page = 0; render();
});
$('#reset').onclick = () => {
  if (!guard()) return;
  controls.forEach(c => c.value = c.id === 'scope' ? 'content' : '');
  remember(); page = 0; tab = '전체'; implementationFilter = '전체'; sort = 'priority'; dir = 1; render();
};
for (const k of ['name', 'priority']) {
  $(k === 'name' ? '#sortName' : '#sortPriority').onclick = () => {
    if (guard()) { dir = sort === k ? -dir : 1; sort = k; page = 0; render(); }
  };
}
for (const id of ['prev', 'next']) {
  $('#' + id).onclick = () => {
    if (guard()) { page += id === 'prev' ? -1 : 1; render(); $('.list').scrollIntoView(); }
  };
}
$('#refresh').onclick = reload;
$('#download').onclick = () => {
  if (!visible().length) { toast('내보낼 항목이 없습니다.'); return; }
  const rows = [
    ['ID', '제목', '분류', '출처', 'UE', '실제 구현', '최초 방식', '최초 우선순위', '셰이딩 모델', 'Custom HLSL', '엔진 노드', 'YEBIS/NPR 연계', '검토 근거', '확인 과제', '화면 출처', 'AI 모바일', 'AI 규모', 'AI 검토의견', '결정', '적용 방식', '우선순위', '모바일', '구현 규모', '결정 사유', '저장 시각'],
    ...visible().map(a => [
      a.name, a.title, a.category, a.source, a.ue, implementationLabel(a), a.route, a.priority, a.shading_models, a.custom_hlsl, a.engine_nodes,
      a.yebis_npr_link, a.decision, a.verify_task, kinds[a.preview], a.ai.mobile, a.ai.effort, a.ai.opinion,
      ...['status', 'route', 'priority', 'mobile', 'effort', 'notes', 'updated'].map(k => a.review[k])
    ])
  ];
  const csv = rows.map(r => r.map(v => '"' + String(v ?? '').replace(/^([\s]*[=+@-])/, "'$1").replaceAll('"', '""') + '"').join(',')).join('\r\n');
  const link = document.createElement('a');
  link.href = URL.createObjectURL(new Blob(['\uFEFF', csv], { type: 'text/csv;charset=utf-8' }));
  link.download = 'MaterialLab-review-' + (rows.length - 1) + '.csv';
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 5000);
};
document.onkeydown = e => {
  if (e.key === 'Escape' && !$('#preview').open && document.body.classList.contains('open')) closeDetail();
};
reload();
