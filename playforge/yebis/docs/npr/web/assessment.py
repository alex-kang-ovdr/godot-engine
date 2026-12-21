"""Editorial estimates for a first working Godot Mobile sample, independent of adoption."""
import json
from pathlib import Path

CANDIDATES = {
    'CiciToonCharacterShaderPak': ('조건부','대','얼굴 SDF와 헤어를 공통 재질로 채택하는 안을 추천합니다. 19개 슬롯을 그대로 쓰면 드로콜이 늘 수 있으므로 의상과 보조 패스를 줄인 뒤 중급 기기에서 근접 장면을 측정하세요.'),
    'Colorama': ('적합','소','112개 LUT를 변환한 경로를 재사용하세요. 선택한 LUT 한 장만 유지하고, 전환 시 베이크 지연과 피부색 변화를 비교하면 됩니다.'),
    'Cartoon_Owl_Animated_3D_Model': ('적합','소','정적 모델은 실루엣 검증 샘플로 채택할 가치가 높습니다. 깃털 경계에서 선이 끊기지 않는지 먼저 확인하고 애니메이션은 별도 범위로 잡으세요.'),
    'Advanced_Char_Lighting': ('적합','소','주광원 하나와 환경색 조합을 표준 비교 프리셋으로 권합니다. 조명 세트를 통째로 옮기면 비교 조건이 달라지므로 노출과 그림자 해상도를 고정하세요.'),
    '_StylizedLowPolyEnvironment': ('적합','중','건물과 나무를 한 구역만 가져와 거리별 명암 단계를 비교하세요. 원거리 소품은 인스턴싱하고 재질 수를 제한하면 군중 테스트 배경으로 쓰기 좋습니다.'),
    'Cartoon_house': ('조건부','중','건물 한 채를 선택해 외곽선 기준 장면으로 쓰세요. 재질·텍스처 종류가 많아 지붕과 벽의 색상 아틀라스를 합친 뒤 메모리를 비교해야 합니다.'),
    'CartoonFairyKingdom': ('조건부','대','전체 마을 포팅은 보류하고 나무·석재·지붕 세 가지를 먼저 선별하세요. 잎 카드의 겹침과 그림자가 모바일 프레임 시간에 미치는 영향을 따로 측정하세요.'),
    'HandPaintedEnvironment': ('적합','중','그려진 명암을 살린 배경 샘플로 추천합니다. 실시간 그림자와 이중으로 어두워지는 부분은 무조명 재질과 비교해 판단하세요.'),
    'ModularRPGHeroesPolyart': ('조건부','대','캐릭터 한 벌로 골격과 장비 결합부터 검증하세요. 부위가 분리되면 외곽선이 겹치므로 관절에서 선이 튀는지를 애니메이션 중에 확인하세요.'),
    'StylizedModularChar': ('조건부','대','여러 의상을 한 골격에 연결해 재질 자동 매핑을 검증하기 좋습니다. 머리와 상의 교체 시 관통, 실루엣 이음새, 추가 드로콜이 채택 기준입니다.'),
    'AdvancedCelShader': ('조건부','대','먼저 3단 램프와 잉크 색상만 공통 애드온에 적용하세요. 전 화면 해칭은 카메라 이동 시 떨림과 모바일 GPU 비용을 확인한 뒤 선택 기능으로 두세요.'),
    'AmplifyLUTPack': ('적합','중','기존 Colorama 변환기를 확장하는 편이 효율적입니다. 원본 스트립의 해상도와 RGB 축 방향을 확인한 뒤 중립 회색과 원색 패치로 오차를 측정하세요.'),
    'CartoonWaterShader': ('조건부','중','스크롤 노이즈와 두 단계 색상만으로 물결을 구현하는 안을 권합니다. 해안 포말은 깊이 복사 비용과 MSAA 호환성을 확인한 뒤 추가하세요.'),
    'StylizedMaterials': ('적합','중','돌·금속·천 샘플을 같은 구체에서 비교하고 공통 마스크 규칙을 정하세요. 재질별 컴파일 변형 수를 줄이면 갤러리와 캐릭터에 함께 쓸 수 있습니다.'),
    'Chameleon': ('조건부','대','엔진 변경은 보류하세요. 가려진 물체 강조에 한해 저해상도 마스크 뷰포트와 메시 외곽선을 비교하고, 대안이 예산을 넘을 때만 렌더러 수정을 검토하세요.'),
    'TS_PostProcess': ('조건부','대','해칭을 개별 재질에서 먼저 시험하세요. 화면 전체에 적용해야 할 때만 Chameleon과 동일한 마스크를 공유해 메모리·대역폭을 비교하는 안이 유리합니다.'),
    'Cartoon_Frog_Animated_3D_Model': ('적합','중','단일 개구리의 도약을 이용해 팔다리 외곽선이 빠르게 접힐 때의 끊김을 확인하세요. 스킨 가중치와 착지 포즈가 유지되면 동물 샘플로 확장할 수 있습니다.'),
    'Cartoon_Frogs_Animated_3D_Model': ('조건부','중','단일 개구리 팩과 중복되는 메시를 먼저 비교하세요. 같은 골격과 재질을 공유할 수 있을 때만 여러 색상 변형의 군중 테스트로 채택하세요.'),
    'Cartoon_Kangaroo_Animated_3D_Model': ('적합','중','꼬리와 뒷다리가 겹치는 자세로 역외피 외곽선을 검증하기 좋습니다. 점프 중 뼈 변형과 바닥 접촉 그림자를 확인하세요.'),
    'Cartoon_Squirrel_Animated_3D_Model': ('조건부','중','꼬리 윤곽이 핵심이므로 확대 장면과 원거리 장면에서 각각 가독성을 확인하세요. 반투명 털이 필요하면 알파 컷 대안부터 측정하세요.'),
    'Water_Material_2': ('조건부','중','CartoonWaterShader와 같은 수면에서 반사·포말만 교체해 비교하세요. 화면 텍스처를 추가로 복사해야 한다면 저사양 프리셋에서 제외하세요.'),
    'AdvancedBeardSystem': ('조건부','대','수염 카드 한 종류를 헤어 재질에 연결해 보는 수준을 권합니다. 얼굴 근접 시 알파 겹침과 역광에서의 깜빡임이 크면 단순 메시로 전환하세요.'),
    'AdvancedMasterMaterial': ('조건부','대','모든 기능을 한 셰이더로 합치면 조합 수가 커집니다. 공통 텍스처 슬롯만 표준화하고 피부·천·금속 프리셋의 컴파일 시간을 따로 측정하세요.'),
    'Frosted_Glass': ('조건부','대','유리마다 화면을 복사하는 방식은 보류하세요. 한 번 만든 축소 블러를 여러 패널에서 공유한 뒤 투명 물체 순서와 메모리 비용을 확인하세요.')
}
P3 = json.loads(Path(__file__).with_name("ai_p3.json").read_text(encoding="utf-8-sig"))
ADMIN = {
    '__ExternalActors__':'월드 파티션의 액터 데이터는 원본 맵과 묶어야 배치가 유지됩니다. 필요한 액터만 원본 레벨에서 내보내세요.',
    '__ExternalObjects__':'외부 객체는 독립적으로 재사용하기 어렵습니다. 참조하는 레벨과 의존성을 먼저 확인하고 단독 포팅은 제외하세요.',
    'Collections':'에디터 분류 정보는 런타임 렌더링과 무관합니다. 분류명만 카탈로그 태그로 활용하세요.',
    'Developers':'개발자 작업 폴더는 샘플의 필수 참조만 따로 확인하고 일괄 반입에서 제외하세요.'
}

def assess(item):
    name = item["name"]
    if item['source'] == 'descriptor':
        data = ('부적합','소',f'{name}은 프로젝트 설명 파일만 있어 현재 자료로는 모바일 샘플을 만들 수 없습니다. 원본 Content와 사용 플러그인을 확보한 뒤 다시 평가하세요. 규모는 자료 확인 작업 기준입니다.')
    elif name in ADMIN:
        data = ('부적합','소',ADMIN[name]+' 규모는 분류 작업 기준입니다.')
    else:
        data = CANDIDATES.get(name) or P3.get(item['source']+'|'+name)
        if not data:
            data = ('조건부','중',f'{name}의 대표 리소스를 하나만 변환해 Godot에서 원본 의존성과 모바일 메모리 사용량을 비교한 뒤 범위를 정하세요.')
    mobile, effort, opinion = data
    if opinion.startswith("무기 또는"):
        opinion = name + " · " + opinion
    if mobile not in ('적합','조건부','부적합') or effort not in ('소','중','대') or not opinion.strip():
        raise ValueError('Incomplete AI assessment for '+name)
    return dict(mobile=mobile,effort=effort,opinion=opinion)

