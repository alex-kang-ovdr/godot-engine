'use strict';
const $=s=>document.querySelector(s), all=s=>[...document.querySelectorAll(s)]
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]))
const states=['미검토','검토 중','채택','보류','제외'], routes=['샘플','애드온','엔진 검토','보류','설명 파일','관리 폴더'], priorities=['P0','P1','P2','P3','—'], mobiles=['적합','조건부','부적합'], efforts=['소','중','대']
const kinds={godot:'Godot 실시간 렌더 캡처',gallery:'UE 원본 이미지 · 웹 갤러리',poc:'웹 PoC · 개념 예시',admin:'자료 구조도'}
const evidence={
 CiciToonCharacterShaderPak:['CiciToon Character Shader','cici','Godot 전신·얼굴 포팅','19개 재질 슬롯과 텍스처 16개를 추출했습니다. 얼굴 SDF와 헤어, 의상은 Godot 재질로 연결했습니다.','발광·투명도 입력 일부가 빠졌습니다. 머리카락 그림자와 애니메이션을 추가 검증하세요.'],
 Cartoon_Owl_Animated_3D_Model:['Cartoon Owl','owl','Godot 정적 모델 포팅','기본색과 GLB를 적용하고 앞뒤 실루엣을 확인했습니다.','비행·착지 애니메이션, 노멀 및 AO는 미적용입니다.'],
 Colorama:['Colorama','lut','Godot LUT 적용 예제','PNG 112개를 16³ LUT로 변환하고 각각 8개 색상 꼭짓점을 검사했습니다.','실제 장면과 원본 엔진의 색상 일치는 추가 비교가 필요합니다.'],
 Advanced_Char_Lighting:['Advanced Character Lighting','light','Godot 자체 구현','원본의 Warm·Cold·Simple 구성을 참고해 주광원과 환경색 조합 3종을 구현했습니다.','원본 레벨과 블루프린트는 미이식입니다. 역광의 얼굴 명암을 확인하세요.'],
 AdvancedCelShader:['Advanced Cel Shader','','자료 조사','Anime, Clean Comic, Watercolour 프리셋을 확인했습니다.','카메라 이동 중 선 떨림과 GPU p95를 비교하세요.'],
 Chameleon:['Chameleon','','엔진 변경 전 비교','DepthOnlyMasking 및 CustomDepthHighlighter가 있습니다.','외곽선과 별도 마스크 뷰포트의 차이를 실기기에서 비교하세요.'],
 TS_PostProcess:['TS Post Process','','엔진 변경 전 비교','CustomDepth 유무에 따른 해칭 변형이 있습니다.','개별 재질만으로 선택적 해칭이 가능한지 검증하세요.'],
 Frosted_Glass:['Frosted Glass','','엔진 변경 전 비교','화면 복사와 저해상도 블러 공유를 검토합니다.','모바일에서 중복 복사와 투명 렌더 순서 문제가 재현되는지 확인하세요.']
}
const title=a=>evidence[a.name]?.[0]||a.name.replaceAll('_',' ').trim()
const options=(vs,v)=>vs.map(x=>'<option '+(x===v?'selected':'')+'>'+esc(x)+'</option>').join('')
const fmt=x=>Number(x).toLocaleString('ko-KR'), per=10, narrow=matchMedia('(max-width:900px)')
let items=[],selected,tab='전체',page=0,sort='priority',dir=1,dirty=false,busy=false,timer
if(location.hash)history.replaceState(null,'',location.pathname)
const cache=new Map()
function toast(s){clearTimeout(timer);$('#toast').textContent=s;$('#toast').hidden=false;timer=setTimeout(()=>$('#toast').hidden=true,4000)}
async function api(path,opts={}){
 const r=await fetch('/api/'+path,opts)
 if(!r.ok)throw Object.assign(new Error('HTTP '+r.status),{code:r.status})
 return path.startsWith('image/')?r.blob():r.json()
}
function loadImages(){
 all('[data-img]').forEach(el=>{
  const id=el.dataset.img
  if(!cache.has(id))cache.set(id,api('image/'+id).then(b=>URL.createObjectURL(b)))
  cache.get(id).then(url=>el.src=url).catch(()=>{cache.delete(id);el.alt='이미지 재시도';el.onclick=()=>loadImages()})
 })
}
function guard(){return !busy&&(!dirty||confirm('저장하지 않은 검토 내용을 버리시겠습니까?'))}
function mark(){dirty=true;$('#saving').textContent='저장 전';$('#saving').className='dirty'}
window.onbeforeunload=e=>{if(dirty||busy){e.preventDefault();e.returnValue=''}}
async function reload(){
 if(!guard())return
 try{
  const data=await api('catalog')
  items=data.items
  $('main').hidden=false;$('#download').disabled=false
  $('#sync').textContent='서버 연결됨';$('#sync').className='ok'
  const content=items.filter(a=>a.priority!=='—').length
  ;[content,items.filter(a=>['P0','P1','P2'].includes(a.priority)).length,items.length,items.length-content].forEach((n,i)=>$('#scope').options[i].textContent=['콘텐츠','추천 후보','전체 자료','설명·관리'][i]+' '+n)
  selected=items.find(a=>a.id===selected?.id)||items.find(a=>a.name==='CiciToonCharacterShaderPak')
  dirty=false;render()
 }catch(e){$('#sync').textContent='연결 실패';$('#sync').className='';toast('서버에 연결할 수 없습니다. 새로고침으로 다시 시도하세요.')}
}
function filtered(){
 const q=$('#q').value.trim().toLowerCase(),scope=$('#scope').value
 const arr=items.filter(a=>{
  if(scope==='short'&&!['P0','P1','P2'].includes(a.priority)||scope==='content'&&a.priority==='—'||scope==='meta'&&a.priority!=='—')return false
  if($('#kind').value&&a.preview!==$('#kind').value)return false
  for(const k of ['priority','route','mobile','effort'])if($('#'+k).value&&a.review[k]!==$('#'+k).value)return false
  return !q||[title(a),a.name,a.project,a.source,a.examples,a.decision,a.review.notes,a.ai.opinion,kinds[a.preview],...(evidence[a.name]||[])].join(' ').toLowerCase().includes(q)
 })
 const rank=a=>['CiciToonCharacterShaderPak','Cartoon_Owl_Animated_3D_Model','Colorama','Advanced_Char_Lighting'].indexOf(a.name)
 return arr.sort((a,b)=>sort==='name'?dir*title(a).localeCompare(title(b)):dir*(priorities.indexOf(a.review.priority)-priorities.indexOf(b.review.priority))||(rank(a)<0?9:rank(a))-(rank(b)<0?9:rank(b))||title(a).localeCompare(title(b)))
}
function visible(){return filtered().filter(a=>tab==='전체'||a.review.status===tab)}
function tile(a){
 return '<img class="tile" alt="'+esc(kinds[a.preview])+'" data-img="'+a.id+'-sm">'
}
function render(){
 const arr=filtered(),rows=arr.filter(a=>tab==='전체'||a.review.status===tab)
 const total=items.filter(a=>a.priority!=='—'),done=total.filter(a=>states.indexOf(a.review.status)>=2).length
 $('#bar').max=total.length;$('#bar').value=done;$('#progress').textContent=done+' / '+total.length
 $('#tabs').innerHTML=['전체',...states].map(t=>'<button data-tab="'+t+'" class="'+(t===tab?'active':'')+'">'+t+'<b>'+arr.filter(a=>t==='전체'||a.review.status===t).length+'</b></button>').join('')
 const pages=Math.max(1,Math.ceil(rows.length/per));page=Math.min(page,pages-1)
 const slice=rows.slice(page*per,(page+1)*per)
 if(!slice.includes(selected))selected=slice[0]
 $('#count').textContent=rows.length+'건';$('#page').textContent=(page+1)+' / '+pages;$('#prev').disabled=page===0;$('#next').disabled=page+1>=pages
 $('#rows').innerHTML=slice.map(a=>'<button class="row entry '+(a===selected?'selected':'')+'" data-id="'+a.id+'"><span class="asset">'+tile(a)+'<div><strong>'+esc(title(a))+'</strong><small>'+esc(a.source==='zip'?'CiciToon ZIP':a.source)+' · '+(a.ue?'UE '+esc(a.ue):'버전 미상')+' · '+esc(a.review.mobile)+' · 규모 '+esc(a.review.effort)+'</small></div></span><span class="rank '+a.review.priority+'">'+a.review.priority+'</span><span class="routeText">'+esc(a.review.route)+'</span><span class="badge s'+states.indexOf(a.review.status)+'">'+esc(a.review.status)+'</span></button>').join('')||'<div class="empty">조건에 맞는 에셋이 없습니다.</div>'
 $('#sortName').textContent='에셋 '+(sort==='name'?(dir>0?'↑':'↓'):'↕')
 $('#sortPriority').textContent='우선순위 '+(sort==='priority'?(dir>0?'↑':'↓'):'↕')
 detail();loadImages()
}
function detail(){
 const a=selected, d=$('#detail');dirty=false
 if(!a){d.innerHTML='';document.body.classList.remove('open');return}
 const r=a.review,ev=evidence[a.name], tag=ev?.[2]||'파일 구성 검토'
 const field=(k,n,vs)=>'<label>'+n+'<select id="edit_'+k+'">'+options(vs,r[k])+'</select></label>'
 d.innerHTML='<div class="line"><span class="eyebrow">기술 검토　/　'+esc(tag)+'</span><button class="dismiss">닫기 ×</button></div><h2>'+esc(title(a))+'</h2><div class="raw">'+esc(a.name)+' · '+esc(a.ue?'UE '+a.ue:'버전 미상')+'</div>'+
 '<img alt="'+esc(title(a))+' 미리보기" class="hero" tabindex="0" data-img="'+a.id+'"><p class="caption">'+esc(kinds[a.preview]||'캡처 준비 중')+' · 클릭하여 확대</p>'+(a.preview==='poc'?'<button id="playPoc">▷ 웹 PoC 실행</button><p class="caption">분류에 따른 합성 예제입니다. 원본 에셋과 소리는 사용하지 않습니다.</p>':'')+
 '<section class="assessment"><div class="line"><h3>AI 검토의견</h3><span>모바일 '+esc(a.ai.mobile)+' · 규모 '+esc(a.ai.effort)+'</span></div><p>'+esc(a.ai.opinion)+'</p><small>'+(a.priority==='—'?'현재 자료의 사용 가능성과 자료 확인 작업 기준':'첫 Godot 모바일 샘플 기준 추정 · 실기기 검증 별도')+'</small></section>'+
 '<div class="metrics">'+[['용량',+a.MiB>=1024?(a.MiB/1024).toFixed(1)+' GiB':fmt(a.MiB)+' MiB'],['UE 에셋',fmt(a.uasset)],['맵',fmt(a.umap)],['교환 파일',fmt(a.raw)]].map(([k,v])=>'<div><small>'+k+'</small><b>'+v+'</b></div>').join('')+'</div>'+
 '<div class="brief"><h3>검토 근거</h3><p>'+esc(ev?.[3]||a.decision)+'</p><p><strong>확인 과제　</strong>'+esc(ev?.[4]||(a.route==='엔진 검토'?'애드온 대안과 실기기 GPU 비용을 먼저 비교하세요.':'원본 의존성, 모바일 성능과 사용 조건을 확인하세요.'))+'</p><details><summary>자료 구성 · 최초 제안 '+esc(a.priority+' / '+a.route)+'</summary>'+esc(a.decision)+'<br>'+esc(a.project)+' · '+esc(a.examples||'파일 예시 없음')+'<br>파일명 기준 추정　SK '+fmt(a.SK)+' · SM '+fmt(a.SM)+' · T '+fmt(a.T)+' · M '+fmt(a.M)+' · BP '+fmt(a.BP)+' · A '+fmt(a.A)+'</details></div>'+
 '<div class="form"><div class="line"><h3>채택 결정</h3><span id="saving">'+(r.updated?'저장 '+new Date(r.updated).toLocaleString('ko-KR'):'결정 기록 없음')+'</span></div><div class="chipbar">'+states.map((s,i)=>'<button aria-pressed="'+(s===r.status)+'" class="s'+i+(s===r.status?' chosen':'')+'">'+s+'</button>').join('')+'</div><div class="fields">'+field('route','적용 방식',routes)+field('priority','우선순위',priorities)+field('mobile','모바일 적합성',mobiles)+field('effort','구현 규모',efforts)+'</div><label class="notes">내 검토 메모 및 결정 사유<textarea id="notes" rows="2" maxlength="10000" placeholder="검증 근거, 제약, 채택 조건 등을 기록하세요.">'+esc(r.notes)+'</textarea></label></div><div class="actions"><button id="save">저장</button><button id="saveNext" class="primary">저장 후 다음 →</button></div>'
 d.scrollTop=0
 d.querySelector('.dismiss').onclick=closeDetail
 all('.chipbar button').forEach(b=>b.onclick=()=>{all('.chipbar button').forEach(c=>{c.classList.toggle('chosen',b===c);c.setAttribute('aria-pressed',String(b===c))});mark()})
 all('.form select,#notes').forEach(el=>el.oninput=mark)
 $('#save').onclick=()=>save(false);$('#saveNext').onclick=()=>save(true)
 if($('#playPoc'))$('#playPoc').onclick=()=>{
  const dialog=$('#preview'),canvas=$('#preview canvas'),ctx=canvas.getContext('2d')
  $('#preview img').hidden=true;canvas.hidden=false;dialog.showModal()
  function loop(t){if(!dialog.open||canvas.hidden)return;window.drawPoc(ctx,a,t/1000);requestAnimationFrame(loop)}
  requestAnimationFrame(loop)
 }
 const hero=d.querySelector('.hero')
 if(hero){hero.onclick=()=>{if(hero.src){$('#preview img').src=hero.src;$('#preview').showModal()}};hero.onkeydown=e=>{if(e.key==='Enter')hero.click()}}
}
async function save(next){
 if(!selected||busy)return
 if(!selected.ai?.opinion?.trim()){toast('AI 검토의견을 불러온 뒤 저장하세요.');return}
 const a=selected,arr=visible(),ix=arr.indexOf(a),after=arr[ix+1],r={...a.review,status:$('.chosen').textContent,notes:$('#notes').value}
 for(const k of ['priority','route','mobile','effort'])r[k]=$('#edit_'+k).value
 if(r.status==='채택'&&['보류','설명 파일','관리 폴더'].includes(r.route)){toast('채택할 적용 방식을 선택하세요.');$('#edit_route').focus();return}
 busy=true;all('#detail button,#detail select,#notes').forEach(b=>b.disabled=true)
 try{
  a.review=await api('review/'+a.id,{method:'PUT',headers:{'Content-Type':'application/json'},body:JSON.stringify(r)})
  dirty=false;selected=next&&after?after:a
  const list=visible();if(!list.includes(selected))selected=list[Math.min(ix,list.length-1)]
  page=Math.max(0,Math.floor(list.indexOf(selected)/per));render()
  if(!next||!after)document.body.classList.remove('open')
  toast(title(a)+' · '+r.status+' 저장 완료')
 }catch(e){toast(e.code===409?'다른 기기에서 수정했습니다. 메모를 복사한 뒤 새로고침하세요.':'저장 실패 · 연결과 입력값을 확인하세요.');all('#detail button,#detail select,#notes').forEach(b=>b.disabled=false)}
 finally{busy=false}
}
function closeDetail(){if(guard()){document.body.classList.remove('open');render()}}
$('#preview').onclose=()=>{$('#preview canvas').hidden=true;$('#preview img').hidden=false}
$('#closePreview').onclick=()=>$('#preview').close()
$('#rows').onclick=e=>{const b=e.target.closest('[data-id]');if(!b||!guard())return;selected=items.find(a=>a.id===b.dataset.id);if(narrow.matches)document.body.classList.add('open');render()}
$('#tabs').onclick=e=>{const b=e.target.closest('[data-tab]');if(b&&guard()){tab=b.dataset.tab;page=0;render()}}
let filters={}
for(const [k,n,v] of [['route','적용 방식',routes],['priority','우선순위',priorities],['mobile','모바일',mobiles],['effort','구현 규모',efforts]])$('#'+k).innerHTML='<option value="">'+n+'</option>'+options(v)
const controls=all('.tools select,#q')
function remember(){controls.forEach(c=>filters[c.id]=c.value)}
remember()
controls.forEach(c=>c.oninput=()=>{if(!guard()){c.value=filters[c.id];return}remember();page=0;render()})
$('#reset').onclick=()=>{if(!guard())return;controls.forEach(c=>c.value=c.id==='scope'?'content':'');remember();page=0;tab='전체';sort='priority';dir=1;render()}
for(const k of ['name','priority'])$(k==='name'?'#sortName':'#sortPriority').onclick=()=>{if(guard()){dir=sort===k?-dir:1;sort=k;page=0;render()}}
for(const id of ['prev','next'])$('#'+id).onclick=()=>{if(guard()){page+=id==='prev'?-1:1;render();$('.list').scrollIntoView()}}
$('#refresh').onclick=reload
$('#download').onclick=()=>{
 if(!visible().length){toast('내보낼 항목이 없습니다.');return}
 const rows=[['에셋','출처','UE','최초 제안','최초 우선순위','검토 과제','이미지 구분','AI 모바일','AI 규모','AI 검토의견','결정','적용 방식','우선순위','모바일','구현 규모','결정 사유','저장 시각'],...visible().map(a=>[a.name,a.source,a.ue,a.route,a.priority,a.decision,kinds[a.preview],a.ai.mobile,a.ai.effort,a.ai.opinion,...['status','route','priority','mobile','effort','notes','updated'].map(k=>a.review[k])])]
 const csv=rows.map(r=>r.map(v=>'"'+String(v).replace(/^([\s]*[=+@-])/,"'$1").replaceAll('"','""')+'"').join(',')).join('\r\n')
 const link=document.createElement('a');link.href=URL.createObjectURL(new Blob(['\uFEFF',csv],{type:'text/csv;charset=utf-8'}));link.download='NPR-review-'+(rows.length-1)+'.csv';link.click();setTimeout(()=>URL.revokeObjectURL(link.href),5000)
}
document.onkeydown=e=>{if(e.key==='Escape'&&!$('#preview').open&&document.body.classList.contains('open'))closeDetail()}
reload()

