"""Inventory local Fab metadata only. Never import code or copy marketplace objects."""
import argparse
import csv
import json
import os
import zipfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
parser = argparse.ArgumentParser()
parser.add_argument('--fab', type=Path, default=Path('F:/FabSamples'))
args = parser.parse_args()
packs = args.fab / 'AssetPacks'
content = args.fab / 'MarketplaceSamples/Content'
out = ROOT / 'docs/npr'
out.mkdir(parents=True, exist_ok=True)
rows = []
# Exact content folder names, deliberately independent of vendor cache IDs.
choices = {
    'CiciToonCharacterShaderPak': ('P0','애드온','얼굴 SDF·헤어·그림자색·재질 슬롯을 분리하고 로컬 모델로 회전광 확인'),
    'Colorama': ('P0','애드온','16³ PNG를 YEBIS LUT로 변환하고 중립색·축 순서 검사'),
    'Cartoon_Owl_Animated_3D_Model': ('P0','샘플','깃털 실루엣과 역외피 외곽선을 거리별로 비교'),
    'Advanced_Char_Lighting': ('P0','샘플','Warm·Cold·Simple 조명 비교, 주광원 한 개부터 계측'),
    'AdvancedCelShader': ('P1','애드온','Anime·CleanComic·Watercolour 프리셋을 재질·톤·선으로 분리해 재설계'),
    'CartoonWaterShader': ('P1','애드온','깊이 없이 동작하는 물결·포말을 먼저 구현'),
    'StylizedMaterials': ('P1','애드온','재질 갤러리에서 알베도·노멀·거칠기 슬롯 표준화'),
    'AmplifyLUTPack': ('P1','애드온','색공간과 스트립 크기를 확인하고 LUT 로더 확장'),
    'AdvancedMasterMaterial': ('P2','애드온','기능별 재질 프리셋으로 분해한 뒤 셰이더 변형 수 측정'),
    'AdvancedBeardSystem': ('P2','애드온','헤어 카드 알파 컷과 두 번째 광택 로브 비용 검토'),
    'TS_PostProcess': ('P1','엔진 검토','CustomDepth 없는 해칭과 마스크 버전 비교 후 선택 마스크 필요성 판정'),
    'Chameleon': ('P1','엔진 검토','DepthOnlyMasking·CustomDepthHighlighter에 대응할 가림 마스크 비용 비교'),
    'Frosted_Glass': ('P2','엔진 검토','화면 복사와 저해상도 굴절의 대역폭 실측 후 복사 공유 필요성 판단'),
    'HandPaintedEnvironment': ('P1','샘플','손그림 배경과 캐릭터의 명도 분리'),
    'StylizedModularChar': ('P1','샘플','모듈형 헤어·의상 경계와 가림 확인'),
    'ModularRPGHeroesPolyart': ('P1','샘플','분리 메시의 외곽선 이음새와 스키닝 시험'),
    'CartoonFairyKingdom': ('P1','샘플','근경 소품 3종으로 색보정 및 원근감 비교'),
    'Cartoon_house': ('P1','샘플','캐릭터와 건물의 외곽선 굵기 비교'),
    '_StylizedLowPolyEnvironment': ('P1','샘플','평면 노멀과 거리별 색상 비교'),
    'Water_Material_2': ('P2','샘플','포말·반사 계산량 비교'),
}
skip = {'__ExternalActors__','__ExternalObjects__','Developers','Collections','StarterContent'}
raw = {'.glb','.gltf','.fbx','.png','.tga','.jpg','.exr','.hdr','.cube','.obj','.wav','.ogg'}
def version(file):
    try:
        return json.loads(file.read_text(encoding='utf-8-sig')).get('EngineAssociation','')
    except (OSError,ValueError):
        return ''

def inventory(kind, path, name, project, files, aliases=''):
    totals = Counter()
    size = 0
    hints = []
    for filename, length in files:
        p = Path(filename)
        ext = p.suffix.lower()
        totals[ext] += 1
        size += length
        if ext == '.uasset' and p.stem.lower().startswith(('sk_', 'sm_', 't_', 'mf_', 'm_', 'mi_', 'bp_', 'a_')):
            totals[p.stem.split('_')[0].lower()] += 1
        if ext in raw:
            totals['raw'] += 1
        if ext in raw or ext == '.umap':
            if len(hints) < 3:
                hints.append(p.name)
    priority, route, task = choices.get(name, ('P3','보류','NPR 직접 연관성 또는 소스 변환 경로 추가 확인'))
    if kind == 'descriptor':
        priority,route,task = '—','설명 파일','같은 이름의 하위 프로젝트가 없음. 콘텐츠 확보 여부 확인 전까지 후보에서 제외'
    elif name in skip:
        priority,route,task = '—','관리 폴더','독립 팩 집계 제외'
    elif name.startswith('Cartoon_') and 'Animated' in name and name not in choices:
        priority,route,task = 'P2','샘플','Owl 검증 후 다른 골격·동물 실루엣으로 확대'
    rows.append(dict(priority=priority,route=route,name=name,source=kind,path=path,project=project.stem if project else '',ue=version(project) if project else '5.4',alias=aliases,
        MiB=round(size/1048576,2),uasset=totals['.uasset'],umap=totals['.umap'],raw=totals['raw'],SK=totals['sk'],SM=totals['sm'],T=totals['t'],M=totals['m']+totals['mi']+totals['mf'],BP=totals['bp'],A=totals['a'],examples=' | '.join(hints),decision=task))

def walk(path):
    for parent,dirs,files in os.walk(path):
        dirs.sort()
        for fn in sorted(files):
            file = Path(parent)/fn
            if not file.is_symlink():
                yield file, file.stat().st_size

descriptors = {p.name.lower():p for p in packs.glob('*.uproject')}
for folder in sorted(p for p in packs.iterdir() if p.is_dir()):
    base = folder/'Content'
    project = next(folder.glob('*.uproject'),None)
    alias = descriptors.pop(project.name.lower(),None) if project else None
    names = sorted(p.name for p in base.iterdir() if p.is_dir() and p.name not in skip) if base.exists() else []
    name = next((n for n in names if n in choices), ' + '.join(names) or folder.name)
    inventory('AssetPacks',folder,name,project,walk(base),str(alias or ''))
for folder in sorted(p for p in content.iterdir() if p.is_dir()):
    inventory('MarketplaceSamples',folder,folder.name,content.parent/'MarketplaceSamples.uproject',walk(folder))
archive = args.fab/'CiciToonCharacterShader/CiciToonCharacterShader.zip'
with zipfile.ZipFile(archive) as z:
    inventory('zip',archive,'CiciToonCharacterShaderPak',None,((i.filename,i.file_size) for i in z.infolist() if i.filename.startswith('Content/CiciToonCharacterShaderPak/') and not i.is_dir()))
for project in descriptors.values():
    inventory('descriptor',project,project.stem,project,[])
rows.sort(key=lambda r:(r['priority'],r['route'],r['name'].lower()))
with (out/'catalog.csv').open('w',encoding='utf-8-sig',newline='') as f:
    writer = csv.DictWriter(f,fieldnames=rows[0].keys())
    writer.writeheader()
    writer.writerows(rows)
counts = Counter(r['route'] for r in rows)
summary = ['# Fab 로컬 에셋 카탈로그','', '2026-12-15 조사 · [전체 CSV](catalog.csv) · [선정 기준과 구현 상태](PORTING.md)','',
    ' · '.join(f'{key} {v}건' for key,v in counts.items()),'',
    'AssetPacks는 하위 프로젝트의 Content 단위, MarketplaceSamples는 Content 직속 폴더 단위로 집계했다. ZIP은 CiciToonCharacterShaderPak만 포함한다. 동일 이름의 루트 uproject는 alias로 기록했다. 폴더 수는 구매 상품 수와 다를 수 있다.',
    '', 'SK·SM·T·M·BP·A는 파일명 접두사 추정치다. raw는 이미지·모델·오디오 등 교환 형식의 파일 수이며 텍스처 원본 유무를 보장하지 않는다. 엔진 검토는 성능 비교 대상으로 한정한다.','',
    '| 우선 | 경로 | 자료 | UE 파일 | 교환 파일 | 검토 목적 |','|---|---|---|---:|---:|---|']
for r in rows:
    if r['priority'] in ['—','P3']:
        continue
    summary.append('| {priority} | {route} | [{name}]({url}) | {uasset} | {raw} | {decision} |'.format(url=r['path'].as_uri(),**r))
(out/'CATALOG.md').write_text('\n'.join(summary)+'\n',encoding='utf-8')
print(len(rows),counts,Counter(r['source'] for r in rows),sum(r['uasset'] for r in rows))

