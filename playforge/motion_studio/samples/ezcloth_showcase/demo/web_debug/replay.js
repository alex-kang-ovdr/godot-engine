"use strict";
const el = id => document.getElementById(id);
const player = el("player");
const character = el("character");
const clips = Array.from(el("clips").children);
const query = new URLSearchParams(location.search);
if (Array.from(character.options).some(o => o.value === query.get("id"))) character.value = query.get("id");
let clip = ["0","1","2"].includes(query.get("clip")) ? Number(query.get("clip")) : 0;
const live = query.get("mode") !== "recorded";
// The mobile entry redirect preserves URL fragments.
const capeView = live && location.hash === "#cape";
const shogunView = live && location.hash === "#shogun";
if (shogunView) character.value = "countess_shogun";
let mapping = capeView || shogunView || query.get("mapping") === "bone" ? "bone" : "surface";
let showBones = capeView || query.get("bones") === "1";
let armorSegments = query.get("segments") === "2" ? 2 : 4;
let showColliders = query.get("colliders") === "1";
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
function isShogun() {
  return live && character.value === "countess_shogun";
}
function updateArmorControls() {
  const visible = isShogun();
  el("armor-controls").hidden = !visible;
  for (const button of el("armor-segments").children) {
    const selected = Number(button.dataset.segments) === armorSegments;
    button.classList.toggle("active", selected);
    button.setAttribute("aria-pressed", String(selected));
  }

}
function updateUrl() {
  const url = new URL(location.href);
  if (capeView || shogunView) url.hash = "";
  url.searchParams.set("id", character.value);
  url.searchParams.set("clip", String(clip));
  if (live) url.searchParams.delete("mode");
  else url.searchParams.set("mode", "recorded");
  if (mapping === "bone") url.searchParams.set("mapping", "bone");
  else url.searchParams.delete("mapping");
  if (showBones) url.searchParams.set("bones", "1");
  else url.searchParams.delete("bones");
  if (isShogun()) url.searchParams.set("segments", String(armorSegments));
  else url.searchParams.delete("segments");
  if (showColliders) url.searchParams.set("colliders", "1");
  else url.searchParams.delete("colliders");
  url.searchParams.delete("radius");
  history.replaceState(null, "", url);
}
let ready = false;
let running = true;
let alpha = true;
let wire = false;
function send(type, params = {}) {
  if (ready) player.contentWindow.postMessage({type: "gd_cmd", cmd: {type, ...params}}, location.origin);
}
const { WIND_SLIDERS, WIND_PRESETS, buildSliderGroup } = MotionTuning;
const windState = {...WIND_PRESETS.calm};
let active = null;
let pending = 0;
let panelOpen = true;
const initialRadius = Number(query.get("radius"));
const radiusApplied = new Set();
let inputs;
let syncWindUI = () => {};
let syncToolbar;
const profileStore = MotionTuning.paragonProfiles(profile => {
  active = profile;
  if (profile) renderProfile(profile);
  else el("tuning-status").textContent = "준비 중";
});
inputs = buildSliderGroup("ez-sliders", MotionTuning.PARAGON_SLIDERS, (key, value) => {
  if (active) { profileStore.update({[key]: value}); change(true); }
});
({syncWindUI} = MotionTuning.mountWind(windState, () => {
  if (active) { profileStore.update({}, windState); change(); }
}));
syncToolbar = MotionTuning.toolbar((key, value) => {
  if (key === "gravity_scale") {
    if (active) { profileStore.update({[key]: value}); change(); }
    return;
  }
  if (key === "bone_mapping") mapping = value ? "bone" : "surface";
  if (key === "debug_bones") showBones = value;
  if (key === "debug_colliders") showColliders = value;
  if (key === "debug_sim_mesh") wire = value;
  sendViews();
  updateUrl();
});
function sendViews() {
  syncToolbar({bone_mapping:mapping === "bone", debug_bones:showBones, debug_sim_mesh:wire, debug_colliders:showColliders});
  send("mapping", {value:mapping, show_bones:showBones});
  send("colliders", {value:showColliders});
  send("wire", {value:wire});
}
function sendTuning() {
  clearTimeout(pending);
  const profile = profileStore.current();
  if (!profile || profile.id !== character.value) return;
  const params = {...profile.params};
  for (const [key] of WIND_SLIDERS) params["wind_" + key] = profile.wind[key];
  send("tuning", {id: profile.id, params});
}
function change(debounce = false) {
  clearTimeout(pending);
  if (debounce) pending = setTimeout(sendTuning, 65);
  else sendTuning();
}
function renderProfile(profile) {
  for (const [key, {inp,val,dec}] of Object.entries(inputs)) {
    inp.value = profile.params[key];
    val.textContent = Number(inp.value).toFixed(dec);
  }
  syncToolbar(profile.params);
  el("chk-ez-enabled").checked = profile.params.enabled;
  Object.assign(windState, profile.wind);
  syncWindUI();
}
function bindTuning(state) {
  if (!state.tuning_defaults) return;
  const result = profileStore.bind(state);
  const profile = profileStore.current();
  if (!profile || profile.id !== state.model) return;
  el("tuning").inert = false;
  el("physics-toolbar").inert = false;
  const finish = loaded => {
    if (!loaded || loaded.id !== character.value) return;
    if (loaded.id === query.get("id") && initialRadius > 0 && !radiusApplied.has(loaded.id)) {
      radiusApplied.add(loaded.id);
      profileStore.update({radius_scale: Math.max(0.8, Math.min(1.2, initialRadius / 100))});
    }
    sendTuning();
  };
  if (result && typeof result.then === "function") result.then(finish);
  else if (result) finish(result);
}
el("chk-ez-enabled").onchange = e => {
  if (active) {profileStore.update({enabled:e.target.checked}); change();}
};
el("btn-tuning-save").onclick = () => profileStore.save();
el("btn-tuning-load").onclick = () => profileStore.load().then(sendTuning);
el("btn-tuning-reset").onclick = () => {
  if (profileStore.reset()) sendTuning();
};
for (const btn of el("tuning-tabs").children) btn.onclick = () => {
  for (const item of el("tuning-tabs").children) {
    item.classList.toggle("active",item === btn);
    el("pane-" + item.dataset.pane).hidden = item !== btn;
  }
};
el("tuning-toggle").onclick = () => {
  panelOpen = !panelOpen;
  el("tuning-toggle").setAttribute("aria-expanded", String(panelOpen));
  el("tuning").hidden = !panelOpen;
};
function forces() {
  const wind = Number(el("wind").value);
  const gravity = Number(el("ten-gravity").value);
  el("wind-val").textContent = wind.toFixed(1) + " m/s²";
  el("gravity-val").textContent = gravity.toFixed(2) + "×";
  if (live && character.value.startsWith("ten_")) send("force", {wind,gravity});
}
function sendArmor() {
  if (isShogun()) send("armor", {
    segments: armorSegments
  });
}
el("wind").oninput = el("ten-gravity").oninput = forces;
el("restore").onclick = () => {
  el("wind").value = 0;
  el("ten-gravity").value = 1;
  forces();
  send("restart");
};
function load() {
  const paragon = live && !character.value.startsWith("ten_");
  if (profileStore.current()?.id !== character.value) {
    clearTimeout(pending);
    profileStore.clear();
    el("tuning").inert = true;
    el("physics-toolbar").inert = true;
    el("tuning-status").textContent = "준비 중";
  }
  el("physics-toolbar").hidden = el("tuning-toggle").hidden = el("map-time").hidden = !paragon;
  el("tuning").hidden = !paragon || !panelOpen;
  el("forces").hidden = !live || paragon;
  updateArmorControls();
  clips.forEach((btn, i) => {
    btn.classList.toggle("active", i === clip);
    btn.setAttribute("aria-pressed", String(i === clip));
  });
  el("loading").hidden = false;
  el("loading").textContent = ready ? (live ? "솔버와 캐릭터 준비 중…" : "재생 데이터 로드 중…") : "Godot 구동 중…";
  el("time").textContent = "—";
  el("count").textContent = character.selectedOptions[0].text;
  const ten = character.value.startsWith("ten_");
  el("material").textContent = ten ? "이 캐릭터는 기본 색상으로 표시됩니다." :
    (character.value === "gideon_default" ? "파라곤 스튜디오 · 공용 재질" : "파라곤 스튜디오 · UE5 PBR");
  clips.forEach((btn, i) => { btn.textContent = ten ? ["달리기","킥","점프"][i] : "동작 " + (i + 1); });
  updateUrl();
  if (paragon) sendViews();
  else forces();
  sendArmor();
  send("load", {id: character.value, clip});
}
clips.forEach((btn, i) => btn.onclick = () => { clip = i; load(); });
character.onchange = load;
for (const button of el("armor-segments").children) button.onclick = () => {
  armorSegments = Number(button.dataset.segments);
  updateArmorControls();
  updateUrl();
  sendArmor();
};
el("seek").oninput = () => send("seek", {frame: Number(el("seek").value)});
el("play").onclick = () => { running = !running; send("play", {value: running}); };
el("speed").onchange = () => send("speed", {value: Number(el("speed").value)});
el("reset").onclick = () => send("reset");
el("alpha").onclick = () => { alpha = !alpha; send("alpha", {value: alpha}); };
el("in").onclick = () => send("set_camera", {zoom_factor: 0.8});
el("out").onclick = () => send("set_camera", {zoom_factor: 1.25});
window.addEventListener("message", event => {
  if (event.origin !== location.origin || event.source !== player.contentWindow || event.data?.type !== "gd_state") return;
  const state = event.data.state;
  if (!ready) {
    ready = true;
    load();
    send("alpha",{value:alpha});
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
  if (state.labels?.length === clips.length) clips.forEach((btn, i) => {
    if (btn.textContent !== state.labels[i]) btn.textContent = state.labels[i];
  });
  el("loading").hidden = !state.seeking;
  if (state.seeking) el("loading").textContent = "선택한 프레임까지 계산 중…";
  running = state.playing;
  el("play").textContent = running ? "일시정지" : "재생";
  el("seek").max = state.count - 1;
  if (!state.seeking && !el("seek").matches(":active")) el("seek").value = state.frame;
  el("frame").textContent = (state.frame + 1) + " / " + state.count;
  el("time").textContent = state.us > 0 ? state.us.toFixed(2) + " µs" : live ? (state.us < 0 ? "측정 중" : "타이머 해상도 미만") : "초기화";
  if (live) el("steps").textContent = state.steps.toLocaleString() + " 스텝";
  if (live && !character.value.startsWith("ten_")) {
    bindTuning(state);
    const mapUs = Number(state.map_us);
    const bones = Number(state.bone_count);
    const mapLabel = mapUs > 0 ? "매핑 " + mapUs.toFixed(2) + " µs" : mapUs < 0 ? "매핑 측정 중" : "매핑 타이머 해상도 미만";
    el("map-time").textContent = mapLabel + (bones > 0 ? " · " + (isShogun() ? "허리 천 " : bones === 20 ? "삼지창 " : "Y자 ") + bones + "본" : "");
  }
  if (isShogun()) {
    el("armor-profile-bones").textContent = "충돌체 " + state.collider_count + "개";
  }
  el("count").textContent = "주 메시 " + state.particles + " 입자";
  el("alpha").disabled = !state.cards;
  el("alpha").textContent = !state.cards ? "반투명 미지원" : state.alpha ? "반투명 ON" : "반투명 OFF";
  el("alpha").setAttribute("aria-pressed", String(state.alpha && !!state.cards));
});
load();
player.src = engine.href;
