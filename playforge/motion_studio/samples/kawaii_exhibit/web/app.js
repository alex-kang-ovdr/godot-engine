'use strict';
const $ = id => document.getElementById(id);
const canvas = $('canvas');
const stage = $('stage');
const engine = new Engine({
  executable: 'kawaii', canvas, canvasResizePolicy: 0, focusCanvas: false,
  ensureCrossOriginIsolationHeaders: false, persistentPaths: [],
});
let ready = false, playing = true, fileName = '', pendingName = '', toastTimer;
let galleryState = null, deepLinkHandled = false;
function send(action, value, key) {
  if (ready) window.kawaiiCommand(JSON.stringify({ action, value, key }));
}
function notify(text) {
  $('toast').textContent = text;
  $('toast').hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { $('toast').hidden = true; }, 4500);
}
function fill(input) {
  const ratio = (Number(input.value) - Number(input.min)) / (Number(input.max) - Number(input.min));
  input.style.setProperty('--pct', (100 * ratio) + '%');
}
function range(key, label, min, max, step, unit = '') {
  const row = document.createElement('div');
  row.className = 'range';
  row.innerHTML = '<label for="' + key + '">' + label + '</label><input type="range" id="' + key + '"><output for="' + key + '"></output>';
  $(key === 'windX' ? 'wind' : 'ranges').append(row);
  const input = $(key);
  Object.assign(input, { min, max, step });
  const update = value => {
    input.value = value;
    fill(input);
    row.lastElementChild.value = Number(value).toFixed(step === 1 ? 0 : 2) + unit;
  };
  input.addEventListener('input', () => {
    update(input.value);
    send(key === 'windX' ? 'wind' : 'tune', Number(input.value), key);
  });
  return update;
}
const values = {
  damping: range('damping', '감쇠', 0, 1, 0.01),
  stiffness: range('stiffness', '강성', 0, 1, 0.01),
  limitAngle: range('limitAngle', '각도 제한', 0, 180, 1, '°'),
  radius: range('radius', '반경 (cm)', 0, 100, 0.01),
  timeScale: range('timeScale', '시간 배율', 0, 4, 0.05),
  alpha: range('alpha', '적용 비율', 0, 1, 0.01),
  wind: range('windX', '좌우 바람', -1, 1, 0.01),
};
for (const [id, title, color] of [
  ['bones', '본', '#3df0ff'], ['colliders', '충돌체', '#ff932e'], ['constraints', '제약', '#73fa74'],
  ['angles', '제한각', '#ffdf7e'], ['forces', '외력', '#fe6884'], ['reference', '입력 자세', '#b1bdca'],
]) {
  const label = document.createElement('label');
  label.style.setProperty('--key', color);
  label.innerHTML = '<input type="checkbox" id="' + id + '">' + title;
  $('layers').append(label);
}
for (const input of document.querySelectorAll('#layers input, #physics')) {
  input.onchange = () => send('toggle', input.checked, input.id);
}
$('gray').onclick = () => send('character', 0);
$('kano').onclick = () => send('character', 1);
$('compare').onchange = () => send('compare', $('compare').checked);
$('allTargets').onchange = () => send('compare', $('allTargets').checked);
$('target').onchange = () => send('target', Number($('target').value));
function setStageAddress(index) {
  const url = new URL(location.href);
  url.searchParams.set('stage', String(index));
  history.replaceState(null, '', url);
}
function chooseStage(index) {
  if (!galleryState?.list?.length) return;
  const next = (index + galleryState.list.length) % galleryState.list.length;
  send('gallery', next);
  setStageAddress(next);
}
$('gallery').onchange = () => chooseStage(Number($('gallery').value));
$('prevStage').onclick = () => chooseStage((galleryState?.index || 0) - 1);
$('nextStage').onclick = () => chooseStage((galleryState?.index || 0) + 1);
$('homeStage').onclick = () => chooseStage(0);
$('taper').onchange = () => {
  send('taper', $('taper').checked);
  if (!$('colliders').checked) $('colliders').click();
};
function setOptions(select, list, selected) {
  if (select.dataset.items !== JSON.stringify(list)) {
    select.replaceChildren(...list.map((label, i) => new Option(label, String(i))));
    select.dataset.items = JSON.stringify(list);
  }
  select.selectedIndex = selected;
}
window.kawaiiReceive = raw => {
  const state = JSON.parse(raw);
  if (!ready) {
    ready = true;
    $('loading').hidden = true;
    document.querySelector('main').inert = false;
    document.querySelector('header').inert = false;
  }
  playing = state.playing;
  $('live').textContent = state.target >= 0 ? '탐색 중' : playing ? '재생 중' : '정지';
  $('live').classList.toggle('paused', !playing);
  $('play').querySelector('use').setAttribute('href', playing ? '#i-pause' : '#i-play');
  $('play').setAttribute('aria-label', playing ? '일시정지' : '재생');
  $('fps').textContent = state.fps + ' FPS';
  if (state.values) {
    if (state.gallery) {
      galleryState = state.gallery;
      const list = galleryState.list || [];
      const select = $('gallery');
      const key = JSON.stringify(list.map(item => [item.group, item.title]));
      if (select.dataset.items !== key) {
        select.replaceChildren();
        let groupName = null, group = null;
        list.forEach((item, index) => {
          if (item.group !== groupName) {
            groupName = item.group || '전시';
            group = document.createElement('optgroup');
            group.label = groupName;
            select.append(group);
          }
          group.append(new Option(String(index + 1).padStart(2, '0') + ' · ' + item.title, String(index)));
        });
        select.dataset.items = key;
      }
      const stageIndex = Number(galleryState.index) || 0;
      select.value = String(stageIndex);
      $('stageNumber').textContent = String(stageIndex + 1).padStart(2, '0') + ' / ' + String(list.length).padStart(2, '0');
      $('stageHint').textContent = galleryState.hint || list[stageIndex]?.hint || '';
      $('prevStage').disabled = $('nextStage').disabled = list.length < 2;
      const active = stageIndex > 0;
      document.querySelector('.cast').hidden = active;
      document.querySelector('.target-row').hidden = !active;
      if (active) {
        const labels = galleryState.labels || [];
        setOptions($('target'), labels, Number(galleryState.selected) || 0);
        $('target').disabled = labels.length < 2;
        $('allTargets').checked = !!galleryState.compare;
        $('actor').textContent = labels[Number(galleryState.selected) || 0] || list[stageIndex]?.title || '전시';
      }
      if (!deepLinkHandled) {
        deepLinkHandled = true;
        const requested = Number(new URLSearchParams(location.search).get('stage'));
        if (Number.isInteger(requested) && requested >= 0 && requested < list.length && requested !== stageIndex) queueMicrotask(() => chooseStage(requested));
        else setStageAddress(stageIndex);
      }
    }
    $('seek').max = state.duration - 1;
    const custom = state.character === 2;
    if (custom && new URLSearchParams(location.search).get('stage') !== '0') setStageAddress(0);
    if (pendingName && custom) fileName = pendingName;
    pendingName = '';
    if (!(galleryState && galleryState.index > 0)) $('actor').textContent = ['GrayChan', 'Kano', fileName][state.character];
    $('gray').setAttribute('aria-pressed', String(state.character === 0));
    $('kano').setAttribute('aria-pressed', String(state.character === 1));
    $('compare').disabled = custom || !!(galleryState && galleryState.index > 0);
    $('compare').checked = !custom && state.paired;
    $('taper').disabled = state.taper < 0;
    $('taper').checked = state.taper === 1;
    $('stats').textContent = state.names.length + ' 체인 · ' + state.bones + ' 본';
    $('speed').value = String(state.speed);
    if (state.speed === 0.25 || state.speed === 0.5) $('speed').value = String(state.speed).slice(1);
    setOptions($('motion'), state.clips, state.motion);
    $('motion').disabled = state.clips.length < 2;
    const baseline = state.names.length === 0;
    setOptions($('chain'), baseline ? ['물리 미적용'] : state.names, state.chain);
    for (const element of document.querySelectorAll('#save,#reset,#physics,#chain,#ranges input,#windX,#layers input')) {
      element.disabled = baseline;
    }
    if (baseline) $('stats').textContent = '입력 자세';
    $('save').title = baseline ? '물리를 적용하지 않은 비교 대상입니다.' : '선택한 리그의 설정을 JSON으로 저장';
    for (const [key, value] of Object.entries(state.values)) values[key](value);
    for (const [key, value] of Object.entries(state.options)) $(key).checked = value;
  }
  $('seek').value = state.target >= 0 ? state.target : state.frame;
  fill($('seek'));
  $('frame').value = String(state.frame + 1).padStart(3, '0') + ' / ' + (Number($('seek').max) + 1);
};
window.kawaiiError = message => {
  if (!ready) return fail(message);
  pendingName = '';
  notify('모델을 열 수 없습니다. ' + message);
};
window.kawaiiSave = text => {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob([text], { type: 'application/json' }));
  a.download = 'kawaii_modifiers.json';
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 2000);
};
$('play').onclick = () => send('play', !playing);
for (const action of ['restart', 'step', 'reset', 'save']) $(action).onclick = () => send(action);
for (const key of ['speed', 'chain', 'motion']) $(key).onchange = () => send(key, Number($(key).value));
$('fit').onclick = () => send('camera');
$('full').onclick = () => {
  const expanded = $('viewer').classList.toggle('expanded');
  $('full').title = expanded ? '원래 크기' : '화면 확대';
  $('full').setAttribute('aria-label', $('full').title);
};
let seekHandle;
$('seek').oninput = () => {
  const frame = Number($('seek').value);
  cancelAnimationFrame(seekHandle);
  seekHandle = requestAnimationFrame(() => send('seek', frame));
};
window.addEventListener('keydown', event => {
  if (event.key === 'Escape' && $('viewer').classList.contains('expanded')) $('full').click();
  if (event.code === 'Space' && !event.repeat && [document.body, canvas].includes(event.target)) {
    event.preventDefault();
    $('play').click();
  }
});
$('open').onclick = () => {
  notify('GLB와 설정 JSON을 함께 선택하세요. 체인 정보가 포함된 GLB는 단독으로 열 수 있습니다.');
  $('files').click();
};
$('files').onchange = async event => {
  const files = [...event.target.files];
  event.target.value = '';
  const glb = files.find(f => /\.glb$/i.test(f.name));
  const json = files.find(f => /\.json$/i.test(f.name));
  if (!glb || files.length !== 1 + Number(!!json)) return notify('GLB 한 개와 선택 사항인 JSON 한 개만 열 수 있습니다.');
  if (glb.size > 64 * 1024 ** 2 || json?.size > 16 * 1024 ** 2) return notify('GLB는 64MB, JSON은 16MB까지 지원합니다.');
  try {
    engine.copyToFS('/tmp/model.glb', new Uint8Array(await glb.arrayBuffer()));
    if (json) engine.copyToFS('/tmp/profile.json', new Uint8Array(await json.arrayBuffer()));
    pendingName = glb.name;
    $('toast').hidden = true;
    send('load', !!json);
  } catch (error) { window.kawaiiError(error.message); }
};
const pointers = new Map();
let distance = 0;
canvas.onpointerdown = event => {
  canvas.setPointerCapture(event.pointerId);
  pointers.set(event.pointerId, [event.clientX, event.clientY]);
};
canvas.onpointermove = event => {
  const last = pointers.get(event.pointerId);
  if (!last) return;
  pointers.set(event.pointerId, [event.clientX, event.clientY]);
  if (pointers.size === 2) {
    const [a, b] = [...pointers.values()];
    const span = Math.hypot(a[0] - b[0], a[1] - b[1]);
    if (span && distance) send('zoom', span / distance);
    distance = span;
  } else send('orbit', [event.clientX - last[0], event.clientY - last[1]]);
};
canvas.onlostpointercapture = canvas.onpointercancel = canvas.onpointerup = e => {
  pointers.delete(e.pointerId);
  distance = 0;
};
canvas.onwheel = event => {
  event.preventDefault();
  send('zoom', Math.exp(-event.deltaY * 0.0014));
};
function resize() {
  const ratio = Math.min(1.75, window.devicePixelRatio || 1);
  canvas.width = Math.round(stage.clientWidth * ratio);
  canvas.height = Math.round(stage.clientHeight * ratio);
}
new ResizeObserver(resize).observe(stage);
resize();
document.querySelector('main').inert = true;
document.querySelector('header').inert = true;
function fail(message) {
  $('loading-text').textContent = message;
  $('progress').hidden = true;
}
if (!document.createElement('canvas').getContext('webgl2')) {
  fail('이 브라우저에서 WebGL 2를 사용할 수 없습니다. 하드웨어 가속 설정을 확인하세요.');
} else {
  engine.startGame({
    onProgress(current, total) {
      if (current > 0 && total > 0) {
        $('progress').max = total;
        $('progress').value = current;
      }
    },
  }).catch(error => fail('로드 실패 · ' + error.message));
  setTimeout(() => { if (!ready) fail('엔진 시작이 지연되고 있습니다. 연결을 확인하고 새로고침하세요.'); }, 45000);
}
