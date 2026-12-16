"""Dedicated AI technical review estimates for every MaterialLab catalog unit."""
from __future__ import annotations

ALLOWED_MOBILE = ("적합", "조건부", "부적합")
ALLOWED_EFFORT = ("소", "중", "대")

# Exact 1:1 assessments per unit name (mobile, effort, opinion)
ASSESSMENTS: dict[str, tuple[str, str, str]] = {
    # === 1. 마스터 셰이더 (22) ===
    "M_CharacterParent_2023": (
        "조건부", "대",
        "CharacterParent_2023은 S-Map/M-Map 기반 멀티레이어 셰이딩(MSM_FromMaterialExpression + Skin SubsurfaceProfile)을 통합합니다. Godot Forward Mobile에서는 동적 셰이딩 모델 분기 대신 피부·갑옷·직물용 정적 `.gdshader` 프리셋 3종으로 분리하고, Godot NPR Custom Light() + YEBIS ACES 톤맵으로 통합하는 애드온 구성을 권장합니다."
    ),
    "M_Character_Legacy_MASTER": (
        "조건부", "대",
        "표준 캐릭터 마스터 그래프(141KB)는 광범위한 기능 스위치를 포함해 모바일 셰이더 배리언트가 급증할 수 있습니다. 핵심 S/M 마스크 규격만 추출해 `playforge_npr` 공용 `.gdshaderinc`로 재작성하고 불필요한 스위치를 컴파일 타임에서 제거해야 합니다."
    ),
    "M_MASTER_AnimeShading": (
        "적합", "중",
        "4단/2단 셀 램프·비등방성 하이라이트·TOD 밝기 억제를 결합한 애니메이션 전용 마스터 셰이더입니다. Custom HLSL 스카이 라이트 참조는 Godot DirectionalLight3D 및 YEBIS Auto Exposure 스케일과 연동해 애드온으로 이식하기 적합하며 Forward Mobile에서 높은 가성비를 보입니다."
    ),
    "M_AnimeOutline": (
        "적합", "소",
        "모바일 전용 MF_ToonOutline_Mobile을 포함한 역외피(Inverted Hull) 외곽선 마스터입니다. 클립 공간 픽셀 두께 보정과 거리별 색상 감쇠를 기존 `playforge_npr/outline.gdshader`에 병합하면 엔진 수정 없이 즉시 적용할 수 있습니다."
    ),
    "VRM4U_MToon": (
        "적합", "중",
        "VRM4U MToon은 Shade Shift, Toony, View-Space MatCap, Rim Light 및 근접 FOV 왜곡 보정을 제공합니다. 12개 Custom HLSL 노드는 GLSL ES3 호환 수식으로 단순화 가능하므로 애니메이션 캐릭터 공용 애드온 프리셋으로 채택 가치가 높습니다."
    ),
    "Eye_System": (
        "적합", "중",
        "코니아 시차 굴절(ML_EyeRefraction Custom HLSL), 동공·홍채 방사형 섬유, 림발 링, 습윤 클리어코트를 구현한 눈동자 시스템입니다. Godot fragment() 내 뷰 벡터 탄젠트 투영만으로 텍스처 1~2장 수준에서 재현되어 모바일에서도 고품질 클로즈업을 낼 수 있습니다."
    ),
    "MFC_EyeShader_MSM_Eye": (
        "조건부", "중",
        "UE 전용 `MSM_Eye` 셰이딩 모델과 `TangentOutput`·`PreSkinnedNormal`에 의존합니다. Godot 엔진에 별도 MSM_Eye 모델을 추가하기보다 Eye_System 기반 Custom `light()` 홍채 내부 산란 근사로 먼저 비용과 화질을 대조하는 엔진 검토를 권합니다."
    ),
    "M_Hair_2021_HairLightingModel": (
        "조건부", "대",
        "UE `MSM_Hair`(Marschner 다중 산란) 및 `PreSkinnedNormal`을 사용하는 헤어 마스터입니다. 모바일에서는 Kajiya-Kay 이중 로브(`ml_hair_aniso.gdshader`) 애드온으로 충분히 재현되나, PC/콘솔 하이엔드 머리카락 품질이 필요할 때만 엔진 셰이딩 모델 확장을 검토하세요."
    ),
    "M_Character_Hair_MASTER": (
        "조건부", "중",
        "캐릭터 공용 헤어 카드 마스터(47KB)로 카드 알파 경계와 다중 로브 반사를 처리합니다. 모바일에서는 Alpha Scissor + Alpha Hash 전환 시 MSAA 4x 계단 현상과 오버드로우를 실측한 뒤 애드온 헤어 프리셋으로 편입해야 합니다."
    ),
    "Character_SubsurfaceProfile": (
        "조건부", "대",
        "UE `MSM_SubsurfaceProfile` 피부 산란 프로파일 군(HeroSkin/MistMonster/EyeInner)입니다. Godot Forward Mobile은 Screen-Space SSS를 기본 제공하지 않으므로 모바일은 Pre-Integrated Skin LUT 애드온(`ml_skin_sss.gdshader`)을 쓰고, 데스크톱 SSS 엔진 패치 필요성을 별도 검토하세요."
    ),
    "CharacterDeRezShader": (
        "적합", "소",
        "캐릭터 스폰·탈락 시 큐브 복셀 경계와 청록색 스캔라인으로 소멸되는 홀로그램 셰이더입니다. Alpha Scissor 디더와 Procedural 3D 격자 해시만으로 1패스 구현되며 YEBIS Bloom과 결합 시 시각 효과가 뛰어나 샘플 채택을 권합니다."
    ),
    "M_MED_Glass_Master": (
        "조건부", "중",
        "바이저·크리스탈·얼음 코어용 반투명 유리 마스터군입니다. 매 재질마다 화면을 복사하는 SCREEN_TEXTURE 굴절은 모바일 타일 GPU 대역폭을 크게 소모하므로 프레넬+환경 큐브맵 근사 프리셋과 굴절 모드를 선택 가능하게 분리해야 합니다."
    ),
    "SceneColor_Blur": (
        "부적합", "대",
        "Custom HLSL로 `SceneTexture(SceneColor)`를 재질 내부에서 다중 탭 샘플링하는 고비용 셰이더입니다. 모바일에서는 재질별 화면 복사 대신 YEBIS 포스트프로세스의 기생성 다운샘플 블러 버퍼를 전역 텍스처로 노출하는 엔진/컴포지터 연계가 필수입니다."
    ),
    "Common_Mouth_Eyes_Legacy": (
        "적합", "소",
        "초기 표준 구강(`MSM_SubsurfaceProfile`) 및 코니아(`MSM_PreintegratedSkin`) 공용 에셋입니다. 복잡도가 낮아 기본 휴머노이드 캐릭터 템플릿의 입안·치아·혀 표준 머티리얼 샘플로 바로 활용할 수 있습니다."
    ),
    "M_Mannequin_Diffraction": (
        "적합", "소",
        "UE5 마네킹(`Manny`/`Quinn`)의 ML_BaseColorFallOff 및 회절 곡선 마스터입니다. PBR과 스타일라이즈드 중간 톤을 측정하는 캘리브레이션 기준 씬으로 가치가 높으며 Godot 표준 머티리얼 벤치마크 샘플로 적합합니다."
    ),
    "M_Chracter_Mud_Decal": (
        "조건부", "중",
        "캐릭터 표면 오염·진흙 누적 데칼 셰이더입니다. 스킨드 메시 위 실시간 Decal 프로젝션은 모바일 드로콜이 늘어나므로 캐릭터 마스터의 버텍스 컬러/UV 마스크 기반 진흙 레이어 파라미터로 통합하는 샘플 검증이 필요합니다."
    ),
    "ReactivityExample_System": (
        "적합", "소",
        "킬/음악 반응형 펄스 마스크를 블루프린트 파라미터로 제어하는 예제입니다. Godot `global uniform` 또는 `instance uniform`과 YEBIS Emissive Bloom을 연동하면 추가 셰이더 패스 없이 반응형 스킨 샘플을 구현할 수 있습니다."
    ),
    "Enemy_Elemental_Modifiers": (
        "적합", "중",
        "화염·빙결·번개 상태이상 머티리얼 어트리뷰트 오버레이 시스템입니다. Godot Material의 `next_pass` 슬롯에 경량 속성 프레넬/스크롤 셰이더를 동적으로 붙이는 구조로 이식하면 적·아군 공용 버프 연출 샘플로 즉시 재사용할 수 있습니다."
    ),
    "GlobalMaterialParameters_Bus": (
        "적합", "소",
        "태양광 방향·노출·시간·바람 세기를 전역 공유하는 UE MPC 에셋입니다. Godot `RenderingServer.global_shader_parameter_set()`과 YEBIS 환경 동기화 매니저를 묶는 코어 애드온 버스로 P0 최우선 구현이 적합합니다."
    ),
    "Stencil_ID_Definitions": (
        "부적합", "대",
        "캐릭터·외곽선·선택적 포스트 필터를 구분하기 위한 CustomStencil ID 테이블입니다. Godot Forward Mobile은 CustomStencil 버퍼를 기본 노출하지 않으므로 저해상도 마스크 SubViewport 우회안과 엔진 스텐실 패치 비용을 비교하는 엔진 검토가 필요합니다."
    ),
    "PhysicalRimlight_Rig": (
        "적합", "소",
        "라이트 방향과 연동해 물리 림라이트 벡터를 구동하는 컴포넌트입니다. 복잡한 액터 스크립트 대신 `GlobalMaterialParameters_Bus`의 주광원 벡터를 직접 참조하는 림라이트 프리셋 샘플로 간단히 대체할 수 있습니다."
    ),
    "CharacterShader_LegacyOnly": (
        "부적합", "소",
        "엔진 내에서도 사용 중단(Do_Not_Use_LegacyOnly) 표시된 구형 캐릭터 셰이더와 축소 테스트 그래프입니다. M_CharacterParent_2023 및 Anime_Master가 상위 호환을 제공하므로 포팅 대상에서 보류합니다."
    ),

    # === 2. 재질 함수·레이어 (28) ===
    "MF_Anisotropic_TechArt": (
        "적합", "소",
        "브러시드 메탈 및 합성 직물용 비등방성 하이라이트 함수입니다. 탄젠트/바이탄젠트 기반 Ward·GGX 근사 수식 몇 줄로 구현 가능해 `playforge_material_lab` `.gdshaderinc` 애드온의 핵심 빌딩 블록으로 적합합니다."
    ),
    "MF_ClearCoat_TechArt": (
        "적합", "소",
        "도색 갑옷·라텍스·유광 파츠용 `MSM_ClearCoat` 함수입니다. Godot 4.7 Spatial Shader의 내장 `CLEARCOAT`·`CLEARCOAT_ROUGHNESS` 출력에 직접 매핑되므로 에나멜/아머 재질 샘플 및 프리셋으로 즉시 활용할 수 있습니다."
    ),
    "MF_ClothFuzz_TechArt": (
        "적합", "소",
        "직물 가장자리에 벨벳 광택을 더하는 `MSM_Cloth` Fuzz 함수입니다. 스침각(`1 - N·V`) 기반 벨벳 림 항을 `light()`에 추가하면 텍스처 조회 없이도 천/모직 질감이 살아나 모바일 P0 애드온 필수 기능으로 적합합니다."
    ),
    "MF_ThinFilm_TechArt": (
        "적합", "소",
        "시야각에 따라 무지개 빛깔이 변하는 박막 간섭 함수(Anime Toon 변형 포함)입니다. 3채널 코사인 위상 간섭 식으로 LUT 텍스처 없이 1패스 연산이 가능하므로 슈퍼레벨·홀로그램 의상 공용 애드온 함수로 최적입니다."
    ),
    "MF_MetalLUT_TechArt": (
        "적합", "소",
        "아티스트가 그린 1D 곡선으로 금속 스페큘러 색조를 제어하는 함수입니다. 기존 `playforge_npr` 및 Colorama/Amplify LUT 로더 파이프라인에 1D 금속 스페큘러 램프를 추가하면 툰/반실사 금속 모두에 공용으로 쓰입니다."
    ),
    "MF_Silk_TechArt": (
        "적합", "소",
        "실크·새틴 의상의 이중 비등방 하이라이트 함수입니다. `MF_Anisotropic_TechArt`와 동일한 탄젠트 공간 코어 함수를 공유하고 거칠기·색상 변조 파라미터만 분리해 직물 애드온 프리셋으로 통합하는 것이 효율적입니다."
    ),
    "MF_Gem_TechArt": (
        "조건부", "중",
        "보석 내부 패싯 시차 및 분산 광택 함수입니다. 다층 시차 루프는 모바일 ALU 부하가 커질 수 있으므로 1회 시차 오프셋 + YEBIS Star Glare 조합으로 경량화한 보석 액세서리 샘플로 검토하세요."
    ),
    "MF_Subsurface_TechArt": (
        "적합", "소",
        "유기물·플라스틱·액세서리용 범용 서브서피스 투과 함수입니다. Wrapped Diffuse와 역광 두께 근사를 합쳐 10ALU 이내로 구현 가능하므로 비피부 반투명 파츠 공용 애드온 함수로 채택하기 좋습니다."
    ),
    "MF_AdvancedEmissive_TechArt": (
        "적합", "소",
        "노출 적응(EyeAdaptation) 역보정 및 펄스·스크롤 마스크가 결합된 이미시브 제어 함수입니다. YEBIS Histogram Auto Exposure의 현재 EV 값을 전역 유니폼으로 전달받아 어두운 씬에서도 발광 가독성을 일정하게 유지하는 애드온으로 적합합니다."
    ),
    "MF_Core_QualitySwitch": (
        "적합", "소",
        "품질 티어별로 고비용 노드를 비활성화하는 스위치 함수입니다. Godot 4.7 Mobile / GLES3 렌더러 분기 및 YEBIS Adaptive Quality 단계(`Low`/`Medium`/`High`)와 연동하는 셰이더 LOD 애드온 규칙으로 유용합니다."
    ),
    "Character_Rim_Suite": (
        "조건부", "중",
        "8종의 림라이트 함수 중 `Char_RimPreSkin`과 `MF_Character_Parent_2023_Rim`이 `PreSkinnedPosition`/`LocalBounds`에 의존합니다. 바인드포즈 좌표를 정점 UV2/Color에 베이크하는 파이프라인과 엔진 스키닝 전 정점 varying 노출 중 선택을 위해 엔진 검토가 필요합니다."
    ),
    "Base_CharacterGMapColor": (
        "적합", "소",
        "4채널 마스크와 1D 그라디언트 룩업 텍스처로 캐릭터 컬러 스와치를 실시간 조립하는 핵심 함수입니다. 에셋 용량을 크게 줄여 주는 핵심 구조이므로 2D 팔레트 스트립 기반 애드온 셰이더 모듈로 P0 우선 이식을 권장합니다."
    ),
    "MF_Base_Customization_Primary": (
        "조건부", "중",
        "32개 함수를 포함한 거대 커스터마이징 라이브러리(Primary 1MB)입니다. 전체를 포팅하면 컴파일 시간이 길어지므로 `MF_Blend4`, `MF_Base_Customization_Triplanar`, `MF_WrapEmissive` 등 핵심 6종만 선별해 애드온으로 정리하세요."
    ),
    "DitherTemporalAA_Core": (
        "조건부", "중",
        "Custom HLSL 디더 매트릭스와 TAA 누적으로 반투명 대신 계단 없는 페이드를 구현하는 함수입니다. Godot Forward Mobile은 TAA가 비활성인 경우가 많아 Bayer 4x4 디더(`ALPHA_HASH`)의 시각적 노이즈 수용 여부를 확인하는 엔진 검토가 필요합니다."
    ),
    "Core_HideElementsWithVertexColor": (
        "적합", "소",
        "파츠 장착 시 모자·장비 아래 메쉬를 정점 컬러 마스크로 숨기는 함수입니다. Godot `vertex()`에서 숨김 채널이 임계값 이상이면 `VERTEX = vec3(0.0/0.0)` 또는 스케일 0으로 축소해 드로콜 추가 없이 모듈러 파츠를 구현할 수 있습니다."
    ),
    "MF_FPMeshCameraOffset": (
        "조건부", "중",
        "`Custom HLSL`·`PreSkinnedBounds`를 이용해 1인칭/근접 카메라 클리핑을 방지하고 뷰-클립 공간 변환을 조작하는 함수입니다. Godot `POSITION` 클립 깊이 스케일링으로 대체 가능하지만 스키닝 바운즈 연동 필요성을 엔진 검토로 확인해야 합니다."
    ),
    "MF_VertexColorFaces_Flipbook": (
        "적합", "소",
        "정점 컬러 영역을 키로 삼아 9/11/16컷 입모양·표정 아틀라스를 전환하는 함수입니다. 본(Bone) 추가 없이 풍부한 툰 표정을 낼 수 있어 `M_MASTER_AnimeShading`과 묶어 캐릭터 표정 샘플로 만들기 좋습니다."
    ),
    "MF_S22ChromeCharacters": (
        "적합", "소",
        "고광택 액체 크롬 변신 효과로 노멀 미세 파동과 고대비 환경 반사를 결합합니다. Godot Forward Mobile에서는 동적 ReflectionProbe + 합성 소프트박스 하이라이트(`ml_superlevel_fx.gdshader`)로 1패스 구현이 가능합니다."
    ),
    "MF_HitGlow_Fringe": (
        "적합", "소",
        "피격 플래시·팀 외곽선·프린지 효과를 묶은 전투 피드백 함수군입니다. Godot `instance uniform float hit_flash` 하나만으로 드로콜/머티리얼 복제 없이 모든 캐릭터에 피격 연출을 적용하는 샘플로 적합합니다."
    ),
    "CharacterSkinFX_Suite": (
        "조건부", "중",
        "CharacterParent_2023의 PreFX/PostFX/Emissive/TextureInputs 및 애니메이션 바이저 스테이지입니다. 모듈별 입출력 인터페이스가 잘 나뉘어 있어 Godot `.gdshaderinc` 3단 스테이지 규격 애드온으로 재정립하기 좋습니다."
    ),
    "MF_ClothSimWPO_v2": (
        "적합", "소",
        "물리 본 없이 노이즈·영역 마스크 기반 `vertex()` 오프셋으로 망토와 옷자락을 흔드는 함수입니다. 다수 NPC가 등장하는 모바일 환경에서 물리 시뮬레이션 대비 CPU 부하가 0이므로 P0 애드온으로 채택하고 `Godot-Refactoring-Cloth`와 비교하세요."
    ),
    "VT_ClothSimWPO_RVT": (
        "부적합", "대",
        "단일 에셋이 14.7MB에 달하는 버텍스 애니메이션 캐시 텍스처 기반 WPO입니다. 모바일 VRAM 점유가 과도하고 Godot Mobile의 RVT/대용량 VAT 압축 제약이 크므로 절차적 `MF_ClothSimWPO_v2`로 대체하고 보류합니다."
    ),
    "MF_SquashStretch_WPO": (
        "조건부", "중",
        "Custom HLSL 기반 정점 스쿼시·스트레치·리듬 바운스 및 스키닝 회전 보정(`RotateVector_FromSkinning`) 함수입니다. 본 애니메이션 위에 비선형 탄성을 얹는 효과적인 기법이므로 3D 정점 변형+법선 재계산 샘플로 검증하세요."
    ),
    "Superlevel_Galaxy": (
        "적합", "소",
        "바운딩 중심 투영으로 안정화된 `SCREEN_UV` 위에서 다층 은하수와 별빛 패럴랙스를 그리는 스킨 함수입니다. 텍스처 1~2장 + 절차적 별빛 해시만으로 모바일 60fps가 가능하며 YEBIS 스타 글레어와 궁합이 뛰어난 P0 샘플입니다."
    ),
    "SuperPrisma_AnodizedRainbow": (
        "적합", "소",
        "아노다이징 무지개 코팅·기본 고무·박막 금속이 조합된 슈퍼레벨 팩입니다. `MF_ThinFilm_TechArt`의 파라미터 프리셋만 바꾸어 구현 가능하므로 재질 갤러리 및 변형 스킨 샘플로 추천합니다."
    ),
    "Superlevel_DigitalCamo": (
        "적합", "소",
        "디지털 위장 타일링 마스크와 이미시브 엣지가 결합된 전술 슈퍼레벨 세트입니다. 기존 PBR 텍스처 세트에 2채널 마스크만 얹어 변형 스킨을 양산하는 경량 커스터마이징 샘플로 적합합니다."
    ),
    "Ravenesque_MaterialPack": (
        "적합", "소",
        "회화풍 브러시 카모·실크·고무·박막 금속 4종 조합입니다. 손그림 스타일(Painterly) 배경과 캐릭터 톤을 맞출 때 유용해 `HandPaintedEnvironment` 샘플과 연계해 검토할 가치가 있습니다."
    ),
    "Anime_CurveAtlas_TOD": (
        "적합", "중",
        "UE `CurveAtlasRowParameter`를 사용해 4단/2단 툰 곡선·이방성 곡선·TOD 역LUT를 단일 아틀라스에서 행 단위로 샘플링합니다. Godot에서 다중행 2D Strip LUT로 변환하면 `playforge_npr`과 YEBIS 컬러 파이프라인의 공용 애드온 허브가 됩니다."
    ),

    # === 3. 캐릭터 아키타입 (31) ===
    "F_MED_Lexa": (
        "조건부", "대",
        "초기 대표 애니메이션 캐릭터로 전용 Toon Lines, AnimeEyes, CartoonTest 등 24종 머티리얼이 포함됩니다. 파츠별 셰이더 분리가 많아 모바일 드로콜 최적화(머티리얼 슬롯 병합) 설계를 검증하는 애드온 기준 아키타입으로 최적입니다."
    ),
    "F_MED_Dazzle": (
        "적합", "중",
        "코믹 하프톤 망점(`T_HalfTone_ToonSquiggle`)과 오버레이 외곽선을 결합한 카툰 스킨입니다. 2D 스크린/UV 망점 패턴과 역외피 아웃라인 조합이 모바일에서도 가벼워 코믹 스타일 샘플 포팅 1순위 후보입니다."
    ),
    "F_MED_IndieBucket": (
        "적합", "중",
        "동일 스킨 내 Superlevel `Toon`과 `GradientOutline` 변형을 함께 수록한 아키타입입니다. 외곽선 색상이 캐릭터 그라데이션을 따라 변하는 기법을 Godot 역외피 셰이더에 추가하는 비교 샘플로 유익합니다."
    ),
    "M_MED_Teriyaki_Fish_Toon": (
        "적합", "중",
        "전용 툰 셰이더(`M_TeriyakiFishToon`), 컬러 스와치 큐브 BP 및 무려 53개 머티리얼 인스턴스가 포함된 아키타입입니다. 53개 파생 MI를 Godot 단일 셰이더 + 인스턴스 컬러/스와치 리소스로 압축하는 데이터 드리븐 샘플로 가치가 매우 높습니다."
    ),
    "M_MED_Pencil_A": (
        "조건부", "중",
        "9종 전용 연필 스케치 머티리얼(`PencilMaterials`)과 변형 리그를 갖춘 크로스해칭 캐릭터입니다. Forward Mobile에서 해칭 텍스처의 원거리 모아레(Moire) 억제 및 밉맵 바이어스를 실측해야 하는 핵심 NPR 샘플입니다."
    ),
    "Characters_Genshin_keli": (
        "적합", "소",
        "VRM4U MToonOptUnlitOpaque 4슬롯(표정/눈/얼굴/모자) 기반 애니메이션 캐릭터입니다. `Godot-Refactoring-NPR`의 CiciToon 캐릭터와 유사한 4~6슬롯 구조여서 VRM4U_MToon 애드온 호환성 검증용 샘플로 바로 쓰기 좋습니다."
    ),
    "Characters_Genshin_nilu": (
        "조건부", "중",
        "고해상도 텍스처와 6개 머티리얼 슬롯을 가진 VRM4U 원신 스타일 아키타입입니다. 장식·투명 레이어 텍스처 용량이 크므로 모바일 ETC2/ASTC 1024px 리사이즈 후 VRAM과 프레임 시간을 측정하는 벤치마크 샘플로 권합니다."
    ),
    "F_MED_TheHerald": (
        "부적합", "대",
        "`MF_FeatherSimulation_Core`, `MF_SkelMeshSphereNormal`, 공간 변환 등 14개 특수 정점/법선 셰이더가 결합된 고난이도 스킨입니다. 구형 법선 전사를 에셋 임포트 시 베이크할지 엔진 정점 셰이더 기능을 추가할지 엔진 검토가 필요합니다."
    ),
    "M_MED_Nebula": (
        "조건부", "중",
        "내부 성운 코어·외피 프레넬·15개 FX 머티리얼이 결합된 우주 캐릭터입니다. 반투명 다중 겹침(Overdraw)을 줄이기 위해 내부 코어를 단일 패럴랙스 패스로 통합하는 최적화 샘플 포팅에 적합합니다."
    ),
    "M_MED_ZirconSweep": (
        "조건부", "중",
        "Reactivity 파라미터와 Superlevel Galaxy Base T1/T2를 결합한 복합 스킨(162파일)입니다. 반응형 이벤트와 갤럭시 패럴랙스 통합 시 유니폼 수와 드로콜 변화를 점검하는 보조 샘플로 활용할 수 있습니다."
    ),
    "M_LRG_Slurp_Monster": (
        "조건부", "중",
        "대형(Large) 체형과 반투명 슬라임 외피·내부 코어 VFX(18개)를 가진 아키타입입니다. 실제 화면 굴절 대신 내부 노멀 오프셋 + Subsurface + YEBIS Bloom만으로 젤리 질감을 내는 모바일 근사 샘플로 좋습니다."
    ),
    "M_MED_Citadel": (
        "조건부", "중",
        "플라즈마 아머와 S23 BlackedDiffuse 슈퍼레벨을 결합한 중장갑 스킨입니다. 금속 갑옷 위에 발광 플라즈마 마스크를 겹쳐 YEBIS HDR 글레어 임계값 튜닝 샘플로 활용 가능합니다."
    ),
    "F_MED_Shapeshifter": (
        "부적합", "대",
        "24종의 커스텀 변신 머티리얼(CausticMagic 얼굴/바디, 색수차 플레어)이 포함된 고비용 이펙트 스킨입니다. 특수 변신 셰이더 로직이 분산되어 있어 핵심 코스틱 디졸브 기법만 발췌해 참고하는 것이 현실적입니다."
    ),
    "F_MED_Elastic": (
        "적합", "중",
        "커스텀 히어로 슈트(330파일)로 Base_CharacterGMapColor·홀로그램 심볼·다층 패턴 교체를 모두 활용합니다. 유저 커스터마이징 가능한 스킨 파이프라인의 표준 레퍼런스 샘플로 우선도가 높습니다."
    ),
    "F_MED_Cactus_Rocker": (
        "적합", "소",
        "음악/사운드 이퀄라이저 반응형 발광 막대와 트레일 머티리얼이 적용된 스킨입니다. Godot 오디오 스펙트럼 1D 텍스처와 YEBIS Bloom을 연동하는 리듬 반응형 셰이더 샘플로 흥미로운 데모를 만들 수 있습니다."
    ),
    "F_MED_Tie_Dye_Fashion": (
        "적합", "소",
        "12종 변형 머티리얼을 절차적 타이다이(`MF_TieDye`)로 생성하는 의상 아키타입입니다. 텍스처 복제 없이 팔레트 색조와 노이즈 시드만으로 무한 컬러 변형을 만드는 경량 샘플로 적합합니다."
    ),
    "M_MED_Inferno": (
        "부적합", "대",
        "40개 머티리얼과 다단계 SuperLevel G/PP/R·화염 VFX가 중첩된 고부하 스킨입니다. 모바일에서 전 슬롯을 그대로 유지하기는 어려우므로 핵심 불꽃 이글거림과 슈퍼레벨 마스크 구조만 발췌 샘플링하세요."
    ),
    "M_MED_Ancient_Gladiator": (
        "조건부", "중",
        "머리·머리카락·갑옷이 크리스탈 앰버로 변환되는 스킨입니다. 반투명 보석/앰버 프리셋(`MF_Gem_TechArt`)의 전신 적용 사례로 참고할 수 있습니다."
    ),
    "M_MED_RhombCamo": (
        "조건부", "중",
        "29종 머티리얼과 `MF_RhombCamoVisor` 애니메이션 바이저가 적용된 전술 아키타입입니다. 바이저 홀로그램 표정/스캔라인 부분만 별도 샘플로 분리 이식하는 편이 가볍습니다."
    ),
    "M_MED_LazarusLens_Wing": (
        "조건부", "중",
        "`MF_LazarusLens_Wings_FaceAnim` 등 14종 페이스/날개 애니메이션 셰이더를 포함합니다. 정점 오프셋+UV 스크롤 결합 방식으로 날개 깃털을 움직이는 특수 WPO 사례로 참고하세요."
    ),
    "F_MED_Neon_Tight_Suit": (
        "적합", "소",
        "어두운 라텍스 재질 위에 고휘도 네온 라인을 배치한 12종 머티리얼 수트입니다. YEBIS HDR Bloom·Glare·Auto Exposure가 캐릭터 실루엣을 망가뜨리지 않는 발광 상한선을 측정하는 캘리브레이션 샘플로 최적입니다."
    ),
    "M_MED_Cube_Ninja": (
        "적합", "중",
        "다크 큐브 글리프 문양과 내부 깊이 발광이 결합된 닌자 아키타입입니다. 파츠 수가 적고 이미시브 마스크가 명확해 2패스 이하 모바일 셰이더 샘플로 이식하기 좋습니다."
    ),
    "F_MED_SuperNovaTaro": (
        "부적합", "대",
        "18개 머티리얼과 복잡한 스파이크·리본 변형 VFX가 동반된 고비용 아키타입입니다. 파츠·이펙트 슬롯이 과도해 모바일 실시간 군중 캐릭터보다는 특수 보스/연출 참고용으로 분류합니다."
    ),
    "F_MED_Street_Racer_Drift_Remix": (
        "조건부", "중",
        "Body_E/T1/T234 멀티채널 텍스처 분리 및 키츠네 네온 FX가 들어간 아키타입입니다. 다중 텍스처 슬롯을 ORM+Emissive 2장 패킹으로 병합하는 아틀라스 최적화 샘플로 유용합니다."
    ),
    "Player_Base_Female_Male": (
        "적합", "중",
        "모든 Medium 남녀 스킨이 공유하는 표준 골격(`SK_M_*_Base_Skeleton`), 기본 노멀 및 Base 머티리얼 루트입니다. `Godot-Refactoring-MotionStudio`와 연계해 휴머노이드 캐릭터 애드온의 표준 스켈레톤 규격으로 채택하세요."
    ),
    "Core_Base_Head_3L_Rig": (
        "부적합", "대",
        "UE ControlRig 기반 3-Layer 페이셜 리그 및 커브 매핑 에셋입니다. UE ControlRig 그래프는 Godot에서 직접 실행되지 않으므로 표정 블렌드셰이프(Morph Target) 추출 가능성 외에는 포팅 보류합니다."
    ),
    "Characters_Mannequins_UE5": (
        "적합", "소",
        "`SKM_Manny`/`SKM_Quinn` 및 UE4 마네킹(총 122파일) 세트입니다. 라이선스 제약이 깔끔하고 리깅·UV·머티리얼이 표준화되어 Godot GLB 변환 및 MaterialLab 전 셰이더 테스트 바디 샘플로 즉시 사용하기 좋습니다."
    ),
    "Standard_Soldiers_Reference": (
        "조건부", "중",
        "M_Med_Soldier_04 및 F_Med_Soldier_01(총 1,496파일)은 초기 군용 PBR 텍스처와 다수 부속 메시를 포함합니다. 셰이더 혁신성보다 용량이 크므로 기본 PBR 비교용 1벌만 추출하고 나머지는 보류합니다."
    ),
    "Player_Female_Medium_Library": (
        "부적합", "대",
        "여성 Medium 바디 813종 + 헤드 370종(33,716파일, 약 9.6GiB)의 초대형 코스메틱 저장소입니다. 일괄 포팅 시 빌드·텍스처 관리가 불가능하므로 Lexa/Dazzle/Elastic 등 선별 아키타입만 추출하고 전체 풀은 보류합니다."
    ),
    "Player_Male_Medium_Library": (
        "부적합", "대",
        "남성 Medium 바디 1,032종 + 헤드 468종(36,689파일, 약 10.5GiB)의 초대형 코스메틱 저장소입니다. Teriyaki/Pencil/Nebula/Inferno 등 대표 셰이더 아키타입만 선별하고 라이브러리 전체 이식은 보류합니다."
    ),
    "Player_Large_Small_XLarge_Library": (
        "부적합", "대",
        "Large·Small·XLarge 체형 및 Legacy 스킨 풀(4,100+파일)입니다. 특수 셰이더보다 체형별 애니메이션 리타게팅 스케일 데이터가 핵심이므로 Slurp Monster 1종 외에는 이식을 보류합니다."
    ),

    # === 4. 파트·액세서리·비플레이어 (14) ===
    "CharacterColorSwatches_System": (
        "적합", "소",
        "피부 150종·팀 55종·헤어 5종·기타 37종의 컬러 스와치 데이터 에셋입니다. JSON/Godot Resource 팔레트 테이블로 추출해 `Base_CharacterGMapColor` 애드온에 연결하면 즉시 피부톤·머리색 커스터마이징이 동작합니다."
    ),
    "CharacterParts_Modular_BodyHead": (
        "부적합", "대",
        "UE C++ `UCustomCharacterPartData` 구조체 기반 파츠 정의(2,600+파일)입니다. 데이터 포맷 자체가 UE 프레임워크에 강하게 결합되어 있으므로 파츠 소켓/머티리얼 오버라이드 스키마만 참고하고 보류합니다."
    ),
    "CharacterParts_Backpacks_Accessories": (
        "부적합", "대",
        "1,850+개 백팩 및 등 장신구 데이터 풀입니다. 대부분 일반 PBR 스태틱/스켈레탈 부착물이므로 `M_AnimeOutline_BackPackInst` 등 셰이더 특화 1~2개 외에는 포팅을 보류합니다."
    ),
    "Accessories_Capes": (
        "적합", "소",
        "`MF_WindAnimationWPO`가 적용된 망토 머티리얼과 컬러 커브 세트입니다. 파일 수가 극소수이면서 `MF_ClothSimWPO_v2`의 실제 망토 적용 구조를 명확히 보여 주므로 WPO 망토 샘플로 채택하기 적합합니다."
    ),
    "CharacterParts_FaceAcc_Hats_Charms": (
        "부적합", "중",
        "2,450+개 모자·페이스 액세서리·참 정의 풀입니다. 개별 셰이더 로직이 거의 없으므로 파츠 숨김(`Core_HideElementsWithVertexColor`) 테스트 시 더미 파츠 1개만 활용하고 보류합니다."
    ),
    "Enemies_Husk_Family": (
        "적합", "중",
        "일반·데이모스·독/빙결 허스크(375파일)로 몬스터 피부 산란과 `MF_Deimos_HuskBubble_Jiggle` 버텍스 지글을 포함합니다. 군중 적 캐릭터의 모바일 LOD/경량 셰이더 스트레스 테스트 샘플로 유용합니다."
    ),
    "Enemies_MistMonsters": (
        "조건부", "중",
        "스매셔·테이커·블래스터 등 엘리트 몬스터(445파일)로 에너지 쉴드·발광 눈·MistMonster SSS 프로파일을 포함합니다. 프레넬 에너지 쉴드와 보스 발광 샘플로 선별 활용하기 좋습니다."
    ),
    "Pets_Stylized_Companions": (
        "적합", "소",
        "여우·부엉이·드래곤·강아지 등 23종 스타일라이즈드 펫(390파일)입니다. 기존 `Godot-Refactoring-NPR` Cartoon Owl 샘플과 연계해 동물 펫 프레넬/툰 셰이더 확장 샘플로 활용할 수 있습니다."
    ),
    "NPCs_Survivors_Trainers": (
        "부적합", "중",
        "세이브 더 월드 트레이너·생존자·디펜더 NPC 풀(413파일)입니다. 기본 PBR/레거시 셰이더 위주여서 `Player_Base` 및 `M_CharacterParent_2023`과 중복되므로 보류합니다."
    ),
    "Animation_Shared_Library": (
        "부적합", "대",
        "공용 애니메이션 블루프린트·블렌드스페이스·포즈 자산(900+파일, 320MiB)입니다. 본 트랙의 재질·셰이더 연구 범위를 벗어나며 동작 리타게팅은 `Godot-Refactoring-MotionStudio` 트랙으로 위임합니다."
    ),
    "Weapons_Wraps_MaterialFunctions": (
        "적합", "중",
        "무기·곡괭이 및 276종 랩(Wrap) 머티리얼 함수(638파일)입니다. 스킨과 동일한 `MF_Base_Customization` 랩 파이프라인을 공유하므로 장비/무기 공용 스킨 랩 애드온 구축 시 함께 통합하기 좋습니다."
    ),
    "Effects_Character_GameplayFX": (
        "부적합", "중",
        "나이아가라 파티클·카메라 이펙트·피격/치유 머티리얼(356파일)입니다. UE Niagara 시스템 의존성이 커서 피격/머드 표면 반응 머티리얼 개념만 발췌하고 전체 VFX 이식은 보류합니다."
    ),
    "ArtTools_LUT_DirectFX": (
        "적합", "소",
        "DirectFX 수중 커스틱 투영 함수와 `BRArt2500_inverse` LUT 5종입니다. 크기가 매우 작아 YEBIS 2D LUT 색보정 샘플 및 커스틱 데칼 예제로 가볍게 시험해 볼 수 있습니다."
    ),
    "Global_Default_Textures_Noise": (
        "적합", "소",
        "노이즈·레인보우 그라데이션·아이큐브맵·간접 스페큘러 등 공용 유틸리티 텍스처 묶음입니다. 애드온 셰이더들이 공통 참조하는 보조 텍스처이므로 경량 절차 텍스처 또는 소형 PNG로 내재화하기 좋습니다."
    ),

    # === 5. 참조·보류 (7) ===
    "ImpostorBaker_LOD": (
        "부적합", "중",
        "원거리 식생·프롭용 옥타헤드론 임포스터 베이커 블루프린트/머티리얼(259파일)입니다. 캐릭터 셰이더 포팅 목적과 거리가 있어 보류합니다(대규모 씬 LOD 최적화 시 별도 참고)."
    ),
    "NeverCook_ArtTools_Turntable": (
        "부적합", "소",
        "에디터 전용 턴테이블·블루틸리티·머티리얼 스와치 뷰어(256파일)입니다. 게임 런타임에 포함되지 않는 에디터 툴이므로 우리 PoC 스튜디오 씬 조명/턴테이블 배치 참고용으로만 두고 보류합니다."
    ),
    "Packages_Environment_Foliage": (
        "부적합", "중",
        "트리 바람·지형·폴리지 마스터 머티리얼(280+파일)로 캐릭터가 아닌 배경 에셋입니다. 이미 `Godot-Refactoring-NPR` 환경 트랙에서 다루고 있으므로 본 MaterialLab 트랙에서는 보류합니다."
    ),
    "WaterAndWind_Gerstner": (
        "부적합", "중",
        "게르스트너 파도 및 물 상호작용·바람 실린더 함수(21파일)입니다. 물 셰이더는 NPR 트랙의 `CartoonWaterShader`와 겹치며 캐릭터는 바람 벡터 BUS 규격만 참고해 보류합니다."
    ),
    "Athena_Maps_Vehicles": (
        "부적합", "대",
        "배틀로얄(Athena) 맵·차량·레벨 이펙트 자산(850+파일)입니다. 캐릭터 에셋·재질·셰이더 포팅 결정 범위 밖이므로 일괄 보류합니다."
    ),
    "Characters_Feedback_Audio": (
        "부적합", "소",
        "사운드 큐·포스 피드백·어빌리티·물리 재질 테이블(5,000+파일)입니다. 렌더링/셰이더 데이터와 무관한 사운드·게임플레이 로직이므로 포팅 평가 대상에서 제외합니다."
    ),
    "UE_WorldPartition_Admin": (
        "부적합", "소",
        "`__ExternalActors__`·`__ExternalObjects__`·`Collections`·`Developers` 관리 폴더 묶음입니다. UE 프로젝트 구조 메타데이터이며 셰이더·캐릭터 리소스가 아니므로 관리 분류로만 기록합니다."
    ),
}


def assess(item: dict[str, str]) -> dict[str, str]:
    name = item["name"]
    if name not in ASSESSMENTS:
        raise KeyError(f"Missing AI assessment for catalog item: {name}")
    mobile, effort, opinion = ASSESSMENTS[name]
    if mobile not in ALLOWED_MOBILE or effort not in ALLOWED_EFFORT or not opinion.strip():
        raise ValueError(f"Invalid AI assessment fields for {name}")
    return {"mobile": mobile, "effort": effort, "opinion": opinion}
