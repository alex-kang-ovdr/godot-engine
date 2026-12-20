"use strict";
const el = id => document.getElementById(id);
const player = el("player");
const character = el("character");
const clips = Array.from(el("clips").children);
const query = new URLSearchParams(location.search);
if (Array.from(character.options).some(o => o.value === query.get("id"))) character.value = query.get("id");
let clip = ["0","1","2"].includes(query.get("clip")) ? Number(query.get("clip")) : 0;
const live = query.get("mode") !== "recorded";
const engine = new URL(player.dataset.engine, location.origin);
engine.searchParams.set(live ? "live" : "replay", "1");
for (const id of ["live", "recorded"]) {
  const selected = (id === "live") === live;
  el(id).classList.toggle("active",selected);
  el(id).setAttribute("aria-pressed",String(selected));
  el(id).onclick = () => {
    if (selected) return;
    const url = new URL(location.href);
    url.searchParams.set("mode",id);
    location.assign(url);
  };
}
if (!live) {
  el("forces").hidden = true;
  el("source").textContent = "기록 재생 · 60 Hz";
  el("note").textContent = "Windows 캡처 시점의 물리 연산 시간입니다.";
  document.title = "Motion Studio · EzCloth 기록 재생";
}
let ready = false;
let running = true;
let alpha = true;
let wire = false;
function send(type, params = {}) {
  if (ready) player.contentWindow.postMessage({type: "gd_cmd", cmd: {type, ...params}}, location.origin);
}
function forces() {
  const wind = Number(el("wind").value);
  const gravity = Number(el("gravity").value);
  el("wind-val").textContent = wind.toFixed(1) + " m/s²";
  el("gravity-val").textContent = gravity.toFixed(2) + "×";
  if (live) send("force", {wind,gravity});
}
el("wind").oninput = el("gravity").oninput = forces;
el("restore").onclick = () => {
  el("wind").value = 0;
  el("gravity").value = 1;
  forces();
  send("restart");
};
function load() {
  clips.forEach((btn, i) => {
    btn.classList.toggle("active", i === clip);
    btn.setAttribute("aria-pressed", String(i === clip));
  });
  el("loading").hidden = false;
  el("loading").textContent = ready ? (live ? "솔버와 캐릭터 준비 중…" : "재생 데이터 로드 중…") : "Godot 구동 중…";
  el("time").textContent = "—";
  el("count").textContent = character.selectedOptions[0].text;
  const fallback = character.value.startsWith("ten_") || character.value === "gideon_default";
  el("material").textContent = fallback ? "이 캐릭터는 기본 색상으로 표시됩니다." : "";
  history.replaceState(null, "", "?id=" + character.value + "&clip=" + clip + (live ? "" : "&mode=recorded"));
  send("load", {id: character.value, clip});
}
clips.forEach((btn, i) => btn.onclick = () => { clip = i; load(); });
character.onchange = load;
el("seek").oninput = () => send("seek", {frame: Number(el("seek").value)});
el("play").onclick = () => { running = !running; send("play", {value: running}); };
el("speed").onchange = () => send("speed", {value: Number(el("speed").value)});
el("reset").onclick = () => send("reset");
el("alpha").onclick = () => { alpha = !alpha; send("alpha", {value: alpha}); };
el("wire").onclick = () => { wire = !wire; send("wire", {value: wire}); };
el("in").onclick = () => send("set_camera", {zoom_factor: 0.8});
el("out").onclick = () => send("set_camera", {zoom_factor: 1.25});
window.addEventListener("message", event => {
  if (event.origin !== location.origin || event.source !== player.contentWindow || event.data?.type !== "gd_state") return;
  const state = event.data.state;
  if (!ready) {
    ready = true;
    load();
    forces();
    send("alpha",{value:alpha});
    send("wire",{value:wire});
    send("play",{value:running});
    send("speed",{value:Number(el("speed").value)});
    return;
  }
  if (state.status === "error") {
    el("loading").textContent = state.error || "데이터를 불러올 수 없습니다. 캐릭터나 모션을 다시 선택하세요.";
    el("loading").hidden = false;
    return;
  }
  if (state.status !== "playing" || state.model !== character.value || (live && state.clip !== clip)) return;
  el("loading").hidden = !state.seeking;
  if (state.seeking) el("loading").textContent = "선택한 프레임까지 계산 중…";
  running = state.playing;
  el("play").textContent = running ? "일시정지" : "재생";
  el("seek").max = state.count - 1;
  if (!state.seeking && !el("seek").matches(":active")) el("seek").value = state.frame;
  el("frame").textContent = (state.frame + 1) + " / " + state.count;
  el("time").textContent = state.us > 0 ? state.us.toFixed(2) + " µs" : live ? (state.us < 0 ? "측정 중" : "타이머 해상도 미만") : "초기화";
  if (live) el("steps").textContent = state.steps.toLocaleString() + " 스텝";
  el("count").textContent = "주 메시 " + state.particles + " 입자";
  el("alpha").disabled = !state.cards;
  el("alpha").textContent = !state.cards ? "반투명 미지원" : state.alpha ? "반투명 ON" : "반투명 OFF";
  el("alpha").setAttribute("aria-pressed", String(state.alpha && !!state.cards));
  el("wire").setAttribute("aria-pressed", String(state.wire));
});
load();
player.src = engine.href;
