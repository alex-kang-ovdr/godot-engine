import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

// Keep input assets outside version control. Rebuild from the same UE exports as prepare-models.
const base = fileURLToPath(new URL('../../../local/kawaii-map/', import.meta.url));
const assets = resolve(process.env.KAWAII_ASSETS || 'D:/Github/GoDotProjects-worktrees/Godot-Refactoring-MotionStudio/playforge/motion_studio/samples/kawaii_official/.local-assets');
const demo = resolve(process.env.KAWAII_DEMO || 'D:/Git_OVDR/Master-Mono/sandbox-game/KawaiiDemo');
const read = path => JSON.parse(readFileSync(path, 'utf8'));
const source = read(join(assets, '../data/kps_scene.json'));
mkdirSync(base, {recursive: true});
copyFileSync(join(assets, 'ue_export/characters/S_Chain.glb'), join(base, 'Chain.bytes'));
copyFileSync(join(assets, 'ugc_kit/03_skirt_bone_constraint/SKM_Skirt.glb'), join(base, 'Skirt.bytes'));
const stages = [];
let group = 'OVDR · Motion Studio';
function add(title, hint, items, sourceId = '') {
  const reference = source.examples.find(e => e.id === sourceId);
  if (sourceId && !reference) throw Error('Missing UE example ' + sourceId);
  stages.push({ group, title, hint, items, sourceId, sourceTitle: reference?.title || '' });
}
function item(model, label, profile, options = {}) {
  return { model, label, profile: structuredClone(profile), ...options };
}
function examples(id, model) {
  return source.characters.filter(c => c.example === id && c.glb === model)
    .sort((a,b) => a.track[0][3] - b.track[0][3]);
}
const chain = examples('1-2', 'S_Chain')[0].modifiers;
const hair = examples('1-2', 'GrayChan')[0].modifiers;
const skirt = examples('4-5', 'SKM_Skirt')[0].modifiers;
const sync = examples('4-8', 'SKM_Skirt').find(c => c.modifiers.modifiers[0].syncBones.length).modifiers;
const kano = read(join(assets,'ugc_kit/05_full_setup_kano/kawaii_modifiers.json'));
function variant(model, label, sourceProfile, overrides = {}, options = {}) {
  const slot = item(model, label, sourceProfile, options);
  for (const m of slot.profile.modifiers) {
    Object.assign(m, overrides);
    m.name = m.rootBone;
  }
  return slot;
}
const C = (label, settings, options) => variant('Chain',label,chain,settings,options);
const G = (label, settings, options) => variant('GrayChan',label,hair,settings,options);
const S = (label, settings, options) => variant('Skirt',label,skirt,settings,options);
const K = (label, settings, options) => variant('Kano',label,kano,settings,options);
const ovdr = ['01_BoneChain','02_PhysicsSettings','03_Collision','04_Forces'].map(name =>
  read(join(demo,'MotionGraphs/Kawaii_' + name,'graph.modifiers.json')));
add('01–04 · OVDR 체인 전시', '같은 움직임에 원본 Motion Studio 그래프 네 개를 적용합니다.',
  ovdr.map((p,i) => item('Chain',['01 Basic','02 Physics','03 Collision','04 Forces'][i],p,{debug:i===2})));
add('01 · 루트 이동 패턴', '같은 체인에 이동, 원운동, 회전, 순간이동, 정지를 적용합니다.',
  ['Sway','Circle','Rotate','Teleport','Still'].map(drive => item('Chain',drive,ovdr[0],{drive})));
group = '기본 물리';
add('1.1 · 본 물리 적용', '애니메이션 입력 자세, 부분 적용, 전체 적용을 비교합니다.',
  [0,0.5,1].flatMap(alpha => [C('Chain '+alpha,{alpha}),G('Gray '+alpha,{alpha})]),'1-1');
const settings = [
  ['2.1 · 감쇠','damping',[0,0.2,0.5,0.8],'진동이 잦아드는 속도를 비교합니다.'],
  ['2.2 · 강성','stiffness',[0.01,0.02,0.05,0.1],'본이 입력 자세로 돌아오는 힘을 비교합니다.'],
  ['2.3 · 월드 이동 감쇠','worldDampingLocation',[0,0.5,0.8,1],'루트가 좌우로 움직일 때 남는 관성을 비교합니다.'],
  ['2.4 · 월드 회전 감쇠','worldDampingRotation',[0,0.5,0.8,1],'회전할 때 월드 자세를 유지하는 정도를 비교합니다.'],
  ['2.5 · 각도 제한','limitAngle',[0,15,30,60],'0은 각도 제한을 끕니다. 제한각 표시를 켜서 비교하세요.'],
  ['2.6 · 더미 본 길이','dummyBoneLength',[0,15,30,60],'끝 본 뒤에 늘어나는 가상 구간의 길이입니다. 단위는 cm입니다.'],
  ['2.7 · 순간이동 거리','teleportDistanceThreshold',[50,300],'1.5초마다 120cm를 옮깁니다. 임계값이 50cm일 때만 초기화합니다.','Teleport'],
  ['2.8 · 회전 초기화','teleportRotationThreshold',[0,1,10],'−45°와 +45° 사이를 0.4초 동안 회전합니다. 0은 초기화를 끕니다.','Rotate'],
  ['2.10 · 이동 배율','skelCompMoveScale',[0,0.5,1,5],'컴포넌트 이동이 체인에 전달되는 비율입니다.'],
];
for (const [i,[title,key,values,hint,pattern]] of settings.entries()) {
  const drive = pattern || (i === 3 ? 'Spin' : 'Sway');
  const options = {drive, bones:i===5, angles:i===4};
  const items = values.flatMap(value => {
    const patch = { [key]:value };
    if (i===3) patch.teleportRotationThreshold = 0;
    if (i===6 || i===7) patch.resetAfterTeleport = true;
    return [C('Chain '+value,patch,options),G('Gray '+value,patch,options)];
  });
  add(title,hint,items,'1-'+(i+2));
  if (i===7) add('2.9 · 워밍업','시작 자세에서 30회 미리 계산한 결과를 비교합니다. 처음으로 버튼으로 반복하세요.',
    [0,30].map(n => C(n?'ON · 30':'OFF',{warmUpFrames:n, simpleExternalForce:{x:65,y:0,z:0}},{drive:'Still'})),'4-3');
}
add('2.11 · 길이별 감쇠','균일한 감쇠와 뿌리에서 끝으로 증가하는 감쇠를 비교합니다.',
  [C('Uniform',{damping:0.65}), C('Curve',{damping:0.65,dampingByLength:[0.05,0.3,1]})],'1-11');
add('2.12 · 느린 재생','달리기 클립을 0.25배속으로 재생하며 물리 시간 배율을 비교합니다.',
  [1,0.25].map(timeScale=>G('Physics '+timeScale,{timeScale},{rate:0.25})));
group = '충돌';
const limits = examples('2-1','S_Chain');
add('3.1 · 충돌체 형상','구, 캡슐, 상자, 평면에 닿을 때 체인이 밀려나는 방향을 비교합니다.',
  limits.map(c=>variant('Chain',c.modifiers.modifiers[0].limits[0].type,c.modifiers,{}, {debug:true})),'2-1');
add('3.2 · 월드 충돌','고정된 바닥을 Kawaii 평면으로 재구성했습니다. 체인이 내려갈 때 비교하세요.',
  [false,true].map(floor=>C(floor?'Floor':'OFF',{limits:floor?[{type:'Planar',drivingBone:'',offsetLocation:{x:0,y:0,z:-90}}]:[]},{drive:'Lift',floor,debug:floor})),'2-2');
add('3.3 · 충돌 데이터','기본 체인과 보조 충돌체, 전체 충돌체를 비교하는 재구성 예제입니다.',
  examples('2-3','GrayChan').map((c,i)=>variant('GrayChan',['None','Capsules','Full'][i],c.modifiers,
    {limits:c.modifiers.modifiers[0].limits.filter(l=>i===2 || (i===1 && l.type==='Capsule'))},{debug:true})),'2-3');
const cylinder = limits.find(c=>c.modifiers.modifiers[0].limits[0].type==='Capsule').modifiers;
add('3.4 · Tapered Capsule','같은 길이에서 한쪽 끝의 반경을 65%로 줄입니다.',
  [false,true].map(t=>variant('Chain',t?'Tapered':'Capsule',cylinder,
    {limits:cylinder.modifiers[0].limits.map(l=>t?{...l,type:'TaperedCapsule',radius0:l.radius,radius1:l.radius*0.65}:l)},{debug:true})));
group = '외력과 중력';
add('4.1 · 외력 방향','동일한 힘을 왼쪽, 아래, 오른쪽으로 가합니다.',
  [-1,0,1].map(x=>C(['Left','Down','Right'][x+1],{simpleExternalForce:{x:x*80,y:0,z:x?0:-80}},{drive:'Still',forces:true})),'3-1');
const forces = [
  ['4.2 · 바람','일정한 바람과 방향이 바뀌는 바람입니다. 천 대신 Kawaii 본으로 비교합니다.',['Wind','Noise']],
  ['4.3 · 외력 종류','기본 힘, 중력, 주기 곡선과 바람을 비교합니다.',['Basic','Gravity','Curve','Wind','Filter']],
  ['4.4 · 외력 기준 공간','회전하는 캐릭터에서 컴포넌트, 월드, 머리 본의 방향을 사용합니다.',['Component','World','Bone']],
  ['4.5 · 외력 옵션','지속 입력과 반복 입력, 길이별 감쇠를 비교합니다.',['Basic','Interval','Falloff']],
  ['4.6 · 애니메이션 알림','달리기 위상에 맞춰 단발, 지속, 왼쪽 필터를 재구성했습니다.',['Off','Notify','State','Left only']],
  ['4.7 · 외력 이벤트','위치에 반응하는 영역과 시간에 반응하는 구간을 비교합니다.',['Off','Volume','Sequence']],
  ['4.8 · 사용자 외력','기본 상태와 회오리처럼 방향이 도는 외력을 비교합니다.',['Off','Vortex']],
  ['4.9 · 중력','무중력, 표준 중력, 두 배 중력과 역방향 중력입니다.',['Zero','Gravity','Double','Reverse']],
];
for(const [i,[title,hint,effects]] of forces.entries()) {
  add(title,hint,effects.map(effect=>(i===0?C:G)(effect,effect==='Falloff'?{dampingByLength:[0,1],damping:0.8}:{},
    {effect,drive:i===2?'Turn':i===5?'Sway':'Still',forces:true})),'3-'+(i+2));
}
group = '치마와 본 제약';
add('5.1 · 본 제약','기본 상태, 이웃 본 연결, 제약 구간 세분화를 비교합니다.',
  [S('OFF',{boneConstraints:[]}),S('ON',{}, {links:true}),S('+ Subdivision',{boneConstraintSubdivisionCount:2},{links:true})],'4-5');
add('5.2 · 제약 데이터','같은 입력에 연결 수를 단계별로 늘립니다.',
  [0,6,12].map(n=>S(n+' links',{boneConstraints:skirt.modifiers[0].boneConstraints.slice(0,n)},{links:true})));
add('5.3 · 제약 강도','제약의 재질별 유연성을 비교합니다.',
  ['Concrete','Leather','Rubber'].map(material=>S(material,{boneConstraintCompliance:material},{links:true})));
add('5.4 · 본 동기화','다리 동작을 치마에 전달하는 설정과 끈 상태를 비교합니다.',
  [variant('Skirt','OFF',sync,{syncBones:[]}),variant('Skirt','Sync',sync,{}, {links:true}),
   item('Kano','Kano Sync',read(join(assets,'ugc_kit/04_sync_bone/kawaii_modifiers.json')),{links:true})],'4-8');
const combination = structuredClone(skirt);
combination.modifiers[0].syncBones = sync.modifiers[0].syncBones;
combination.modifiers[0].boneConstraintSubdivisionCount = 2;
add('5.5 · 치마 복합 물리','충돌 단독과 본 제약, 동기화, 세분화를 함께 적용한 구성을 비교합니다.',
  [S('Collision',{boneConstraints:[]},{debug:true}),variant('Skirt','Combined',combination,{}, {links:true,debug:true})]);
group = '애니메이션 제어';
add('6.1 · 시퀀서','연속 재생과 일정 구간을 멈추는 시간 제어를 비교합니다.',
  [G('Run'),G('Timeline',{}, {effect:'Timeline'})],'4-1');
add('6.2 · 템플릿 재정의','같은 입력에서 기본 강성과 개별 강성 재정의를 비교합니다.',
  [G('Default'),G('Override',{stiffness:0.32})],'4-4');
add('6.3 · 물리 영향도','고정된 적용 비율과 시간에 따른 블렌딩을 비교합니다.',
  [G('Fixed'),G('Blend',{}, {effect:'Blend'})],'4-6');
add('6.4 · 알파 구간','고정 적용, 구간별 전환과 곡선 전환을 비교합니다.',
  [G('Default'),G('Constant',{}, {effect:'Constant'}),G('Curve',{}, {effect:'Blend'})],'4-7');
add('6.5 · 공유 충돌','왼쪽 본 위치를 오른쪽 체인의 구 충돌체로 전달하는 재구성 예제입니다.',
  [C('Source',{}, {bones:true}),C('Receiver',{limits:[{type:'Sphere',drivingBone:'',radius:32,offsetLocation:{x:0,y:0,z:-70}}]},{effect:'Shared',debug:true}),
   C('No sharing')],'4-9');
add('6.6 · 본 세분화','같은 체인에 가상 구간을 추가합니다.',
  [0,2].map(n=>C(n?'ON':'OFF',{boneSubdivisionCount:n},{bones:true})),'4-10');
add('6.7 · 물리 리셋','주기적으로 초기화할 때의 차이를 비교합니다.',
  [C('Continuous'),C('Reset',{}, {effect:'Reset'})]);
add('6.8 · 동적 강성','달리면서 고정 강성과 주기적으로 변하는 강성을 비교합니다.',
  [G('Fixed'),G('Dynamic',{}, {effect:'Dynamic'})],'4-2');
group = '캐릭터 종합';
add('07 · Kano 전체 설정','동일한 달리기에서 헤어, 장식, 치마 체인을 순서대로 추가합니다.',
  [1,2,7].map((count,i)=>item('Kano',['Hair','Accessories','Full'][i],{...kano,modifiers:kano.modifiers.slice(0,count)})),'9-1');
const missing = source.examples.filter(e=>!stages.some(s=>s.sourceId===e.id));
if (missing.length) throw Error('Unmapped examples: '+missing.map(e=>e.id));
writeFileSync(join(base,'gallery.json'),JSON.stringify(stages));
console.log('PASS',stages.length,'comparison stages,',stages.reduce((n,s)=>n+s.items.length,0),'subjects,',source.examples.length,'UE topics');
