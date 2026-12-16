#!/usr/bin/env python3
"""Scan a UE Content directory, extract UE thumbnails, and build MaterialLab catalog."""
from __future__ import annotations

import collections
import csv
import hashlib
import json
import os
import re
from io import BytesIO
from pathlib import Path
from PIL import Image

CONTENT_ROOT = None
PROJECT_ROOT = Path(__file__).resolve().parents[1]
DOCS_DIR = PROJECT_ROOT / "docs" / "material_lab"
CATALOG_CSV = DOCS_DIR / "catalog.csv"
CATALOG_MD = DOCS_DIR / "CATALOG.md"
GUIDE_MD = DOCS_DIR / "PORTING_DECISION_GUIDE.md"
SOURCE_DIR = PROJECT_ROOT / "results" / "report_web" / "source"

PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
PNG_END = b"IEND\xaeB`\x82"

ENGINE_NODE_KEYWORDS = [
    ("MaterialExpressionCustom", "CustomHLSL"),
    ("PreSkinnedPosition", "PreSkinnedPos"),
    ("PreSkinnedNormal", "PreSkinnedNormal"),
    ("PreSkinnedLocalBounds", "PreSkinnedBounds"),
    ("MaterialExpressionSceneTexture", "SceneTexture"),
    ("MaterialExpressionSceneDepth", "SceneDepth"),
    ("RuntimeVirtualTexture", "RVT"),
    ("VirtualTexture", "VirtualTexture"),
    ("CurveAtlasRowParameter", "CurveAtlas"),
    ("MaterialExpressionCollectionParameter", "MPC"),
    ("MaterialExpressionQualitySwitch", "QualitySwitch"),
    ("MaterialExpressionFeatureLevelSwitch", "FeatureLevel"),
    ("MaterialExpressionTangentOutput", "TangentOutput"),
    ("MaterialExpressionVertexInterpolator", "VertexInterp"),
]

# 102 curated units spanning 100% of SourceAssets character assets, materials, shaders & references.
# Fields: name, title, category, source, paths, route, priority, yebis_npr_link, decision, verify_task, godot_shot, poc_kind
UNITS = [
    # === 1. 마스터 셰이더 (22) ===
    ("M_CharacterParent_2023", "Character Parent 2023 마스터", "마스터 셰이더", "MasterShader",
     ["Global/Materials/Character_Parent_2023"], "애드온", "P0",
     "NPR(Custom Lighting)+YEBIS(ACES)",
     "S-Map/M-Map 기반 2023 차세대 캐릭터 마스터 셰이더·피부·림·이미시브·Pre/PostFX 통합 파이프라인",
     "S-Map/M-Map 채널 규격 통일 및 Forward Mobile 다중 라이트 비용 측정", "poc_01_char_parent", "character"),
    ("M_Character_Legacy_MASTER", "Character 레거시 마스터", "마스터 셰이더", "MasterShader",
     ["Packages/SharedMaterials/Base_Material/M_Character_Legacy_MASTER.uasset"], "애드온", "P0",
     "NPR(Multi-Layer PBR)",
     "표준 캐릭터 마스터 그래프·MSM_FromMaterialExpression 기반 부위별 셰이딩 분기",
     "Godot ShaderMaterial 정적 변형 분리로 단일 우버셰이더 분기 오버헤드 제거", "", "character"),
    ("M_MASTER_AnimeShading", "Anime Master 셀 셰이딩", "마스터 셰이더", "MasterShader",
     ["Packages/SharedMaterials/Anime_Master_Material/M_MASTER_AnimeShading.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_AnimeShading.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_AnimeSkinFX.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_TODColorAdjustment.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_TODColorCurve.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_TODCustomColors.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_ToonFlipbookMouth.uasset"], "애드온", "P0",
     "NPR(4-Tone Toon)+YEBIS(TOD/LUT)",
     "4단/2단 셀 램프·비등방성 하이라이트·Custom HLSL 스카이 라이트 보정·TOD 밝기 억제",
     "SkyAtmosphereLightDirection 대체를 Godot DirectionalLight3D+YEBIS Exposure와 정렬", "poc_02_anime_shading", "anime"),
    ("M_AnimeOutline", "Anime Inverted-Hull 외곽선", "마스터 셰이더", "MasterShader",
     ["Packages/SharedMaterials/Anime_Master_Material/M_AnimeOutline.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/M_AnimeOutline_BackPackInst.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_ToonOutline_Mobile.uasset"], "애드온", "P0",
     "NPR(Inverted Hull Outline)",
     "스크린 공간 두께 보정+SceneDepth 거리 감쇠 역외피 외곽선(모바일 전용 MF_ToonOutline_Mobile 포함)",
     "playforge_npr/outline.gdshader와 백팩·관절 마스크 정합 및 GLES3 깊이 감쇠 확인", "poc_03_anime_outline", "outline"),
    ("VRM4U_MToon", "VRM4U MToon 애니메이션 셰이더", "마스터 셰이더", "VRM4U",
     ["VRM4U"], "애드온", "P0",
     "NPR(MToon/MatCap)+FOV Fix",
     "Shade Shift·Toony·MatCap UV·근접 FOV 왜곡 보정·서브서피스 스위치를 갖춘 VRM MToon 구현",
     "Custom HLSL 12종 중 MToon 핵심(MatCap/Rim/FOV)만 경량 GLSL로 내재화", "poc_04_vrm_mtoon", "mtoon"),
    ("Eye_System", "Eye 차세대 눈동자 시스템", "마스터 셰이더", "EyeShader",
     ["Characters/Shared/Eye", "Characters/Shared/EyeMaterials"], "애드온", "P0",
     "NPR(Eye Highlight)+Parallax",
     "코니아 시차 굴절(ML_EyeRefraction Custom HLSL)·림발 링·습윤 하이라이트·좌우 안구 메시",
     "Custom HLSL 굴절 벡터를 Godot VIEW 탄젠트 공간 시차 오프셋으로 이식 및 근접 검증", "poc_05_eye", "eye"),
    ("MFC_EyeShader_MSM_Eye", "MFC EyeShader (MSM_Eye 모델)", "마스터 셰이더", "MasterShader",
     ["Packages/SharedMaterials/Base_Material_Functions/MFC_EyeShader.uasset"], "엔진 검토", "P1",
     "엔진 MSM_Eye vs Custom Light()",
     "UE 전용 MSM_Eye 셰이딩 모델과 TangentOutput/PreSkinnedNormal을 결합한 눈동자 재질 함수",
     "Godot spatial light()로 MSM_Eye 홍채 산란 재현 시 엔진 수정 불필요 여부 대조", "", "eye"),
    ("M_Hair_2021_HairLightingModel", "Hair 2021 이중 로브 헤어 셰이더", "마스터 셰이더", "HairShader",
     ["Characters/Shared/Hair"], "엔진 검토", "P0",
     "엔진 MSM_Hair vs Kajiya-Kay",
     "UE MSM_Hair Marschner 다중 산란 모델과 PreSkinnedNormal·월드 노멀 헤어 테스트 세트",
     "Forward Mobile에서 Kajiya-Kay 이중 로브 근사와 엔진 Marschner 셰이딩 모델 품질/비용 비교", "poc_06_hair_aniso", "hair"),
    ("M_Character_Hair_MASTER", "Character Hair 마스터", "마스터 셰이더", "MasterShader",
     ["Packages/SharedMaterials/Base_Material/M_Character_Hair_MASTER.uasset"], "애드온", "P1",
     "NPR(Hair Aniso)",
     "캐릭터 공용 머리카락 마스터 셰이더(MSM_FromMaterialExpression 기반 카드/리본 분기)",
     "알파 컷/알파 해시 투과와 이중 로브 스페큘러의 모바일 MSAA 호환성 측정", "", "hair"),
    ("Character_SubsurfaceProfile", "Character Subsurface Profile (피부)", "마스터 셰이더", "MasterShader",
     ["Packages/SharedMaterials/SubSurfaceProfile",
      "Global/Materials/Character_Parent_2023/Functions/MF_CharacterParent_2023_Skin.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/Base_CharacterSkin.uasset"], "엔진 검토", "P0",
     "NPR(Skin LUT) vs Screen-Space SSS",
     "UE MSM_SubsurfaceProfile 기반 HeroSkin/MistMonster/EyeInner 피부 산란 프로파일 군",
     "모바일은 Pre-Integrated Skin LUT(애드온)로 대체하고 데스크톱 화면공간 SSS 엔진 훅 필요성 검토", "poc_07_skin_sss", "skin"),
    ("CharacterDeRezShader", "Character DeRez 홀로그램 소멸", "마스터 셰이더", "MasterShader",
     ["Packages/SharedMaterials/Base_Material/CharacterDeRezShader.uasset",
      "Packages/SharedMaterials/Base_Material/MI_CharacterDeRezShader_Galileo_Inst.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/CharacterDeRez_Transition.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/CharacterResInEffect.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/MF_CharacterDerez_BaseBlue.uasset"], "샘플", "P1",
     "YEBIS(Bloom/Glare) 연동 VFX",
     "스폰·처치 시 캐릭터가 청록색 복셀/그리드 홀로그램으로 분해·생성되는 디졸브 셰이더 세트",
     "YEBIS HDR Bloom과 결합해 에지 발광 강도 및 알파 시저 디더 전환 성능 확인", "poc_08_derez_holo", "derez"),
    ("M_MED_Glass_Master", "캐릭터 바이저·얼음 유리 마스터", "마스터 셰이더", "SharedShader",
     ["Characters/Player/Common/SharedMaterials/M_MED_Glass_Master.uasset",
      "Characters/Player/Common/SharedMaterials/M_MED_Glass_HighTower.uasset",
      "Characters/Player/Common/SharedMaterials/M_MED_Glass_WithDiffuse.uasset",
      "Characters/Player/Common/SharedMaterials/M_MED_Glass_WithMat.uasset",
      "Characters/Player/Common/SharedMaterials/M_TranslucentIce.uasset",
      "Characters/Player/Common/SharedMaterials/M_Ice_DeepCore.uasset"], "샘플", "P1",
     "YEBIS(Refraction/Bloom)",
     "헬멧 바이저·크리스탈·반투명 얼음 코어 등 캐릭터 반투명 굴절/프레넬 재질 모음",
     "모바일 SCREEN_TEXTURE 복사 최소화를 위한 단일 패스 프레넬+캡처 공유 여부 검증", "", "thinfilm"),
    ("SceneColor_Blur", "SceneColor 블러 (고비용 화면 샘플링)", "마스터 셰이더", "SharedShader",
     ["Characters/Player/Common/SharedMaterials/SceneColor_Blur.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_ProjectToScreenSpace.uasset"], "엔진 검토", "P2",
     "YEBIS(Downsample Blur 공유)",
     "Custom HLSL+SceneTexture(SceneColor) 직접 샘플링 기반 재질 내부 블러(포스트 대체 후보)",
     "재질별 SceneColor 복사 대신 YEBIS 다운샘플 블러 버퍼를 전역 텍스처로 공유하는 구조 비교", "", "thinfilm"),
    ("Common_Mouth_Eyes_Legacy", "공용 구강·레거시 안구 재질", "마스터 셰이더", "SharedShader",
     ["Characters/Player/Common/Eyes", "Characters/Player/Common/Mouth"], "샘플", "P2",
     "NPR(Skin/Eye)",
     "표준 인체 구강(MSM_SubsurfaceProfile) 및 기본 눈(Cornea MSM_PreintegratedSkin) 공용 에셋",
     "Eye 이전 레거시 눈·입 재질을 기본 캐릭터 템플릿 샘플로 단순화 이식", "", "eye"),
    ("M_Mannequin_Diffraction", "UE5 Mannequin 회절·레이어 마스터", "마스터 셰이더", "Mannequin",
     ["Characters/Mannequins/Materials", "Characters/Mannequin_UE4/Materials"], "샘플", "P2",
     "NPR(Hybrid PBR/Rim)",
     "UE5 마네킹 ML_BaseColorFallOff/MF_Diffraction/CA_Mannequin 및 UE4 레이어 블렌드 마스터",
     "Godot 캘리브레이션 마네킹 씬의 표준 다층 머티리얼 벤치마크 샘플로 활용", "", "thinfilm"),
    ("M_Chracter_Mud_Decal", "캐릭터 진흙 데칼·표면 오염", "마스터 셰이더", "TechArt",
     ["Characters/Player/TechArt/Chracter_Mud"], "샘플", "P2",
     "PBR+Wetness",
     "캐릭터 표면 진흙/오염 데칼 누적·거칠기 변화 테크아트 셰이더",
     "스킨드 메시 Decal vs 버텍스 컬러/마스크 블렌드 방식 모바일 비용 비교", "", "gmap"),
    ("ReactivityExample_System", "킬·음악 반응형 캐릭터 셰이더", "마스터 셰이더", "TechArt",
     ["Characters/Player/TechArt/ReactivityExample"], "샘플", "P1",
     "YEBIS(Emissive Pulse)",
     "파트 모디파이어 블루프린트 연동 실시간 발광·시간 마스크 반응형 셰이더 예제",
     "Godot ShaderMaterial 글로벌 유니폼(`global uniform`) 기반 반응형 파라미터 버스 연동 검증", "", "derez"),
    ("Enemy_Elemental_Modifiers", "적 속성(화염·빙결·번개) 오버레이", "마스터 셰이더", "EnemyShader",
     ["Characters/Enemies/MaterialModifiers", "Characters/Enemies/MaterialAttributes"], "샘플", "P1",
     "YEBIS(Emissive/Glare)",
     "적 몬스터 상태이상(화염·빙결·번개·디졸브) 동적 머티리얼 어트리뷰트 오버라이드 시스템",
     "Godot Material `next_pass` 오버레이 패턴으로 캐릭터·적 공용 상태이상 재질 구현", "", "elemental"),
    ("GlobalMaterialParameters_Bus", "전역 머티리얼 파라미터 컬렉션 (MPC)", "마스터 셰이더", "CorePipeline",
     ["Packages/SharedMaterials/GlobalMaterialParameters",
      "Global/MaterialFunctions/CollectionParameters"], "애드온", "P0",
     "YEBIS(Exposure/Sun Sync)",
     "태양 방향·노출·시간·바람 등 셰이더 전역 파라미터를 공유하는 UE MPC 버스",
     "Godot ProjectSettings `global_shader_parameter` 및 YEBIS Runtime Sync 브릿지 설계", "", "admin"),
    ("Stencil_ID_Definitions", "커스텀 스텐실 ID 파이프라인 정의", "마스터 셰이더", "CorePipeline",
     ["Packages/SharedMaterials/Stencil_ID_Definitions"], "엔진 검토", "P1",
     "YEBIS(Selective Post/Mask)",
     "캐릭터·무기·외곽선·포스트 필터 분리를 위한 UE CustomStencil 비트 정의 에셋",
     "Godot Forward Mobile은 CustomStencil 미지원 — SubViewport 마스크 vs 엔진 RenderSceneBuffers 스텐실 패치 비교", "", "outline"),
    ("PhysicalRimlight_Rig", "물리 기반 림라이트 컴포넌트 리그", "마스터 셰이더", "CorePipeline",
     ["Characters/Player/Common/PhysicalRimlight"], "샘플", "P1",
     "NPR(Directional Rim)",
     "환경/캐릭터 방향과 연동해 물리 림라이트 벡터를 구동하는 컴포넌트 리그",
     "ShaderMaterial 전역 림 방향 유니폼과 림라이트 프리셋으로 경량 재구현", "", "rim"),
    ("CharacterShader_LegacyOnly", "구형 레거시 캐릭터 셰이더 아카이브", "마스터 셰이더", "MasterShader",
     ["Packages/SharedMaterials/Base_Material/CharacterShader_Do_Not_Use_LegacyOnly.uasset",
      "Packages/SharedMaterials/Base_Material/DEMO_Master.uasset",
      "Packages/SharedMaterials/Base_Material/ShrinkModelInVertexShader.uasset"], "보류", "P3",
     "참고용 레퍼런스",
     "사용 중단된 구형 SubsurfaceProfile 캐릭터 셰이더 및 데모/정점 축소 테스트 셰이더",
     "M_CharacterParent_2023과 중복되므로 이관 제외(역사적 참고 전용)", "", "character"),

    # === 2. 재질 함수·레이어 (28) ===
    ("MF_Anisotropic_TechArt", "비등방성 정반사 함수 (TechArt)", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_Anisotropic_TechArt.uasset"], "애드온", "P1",
     "NPR(Spec/Aniso)",
     "브러시드 메탈·합성 직물용 방향성 비등방 스페큘러 재질 함수",
     "Godot `.gdshaderinc` 공용 비등방성 BRDF 라이브러리 함수로 추출", "", "hair"),
    ("MF_ClearCoat_TechArt", "클리어코트 이중 코팅 함수", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_ClearCoat_TechArt.uasset"], "샘플", "P1",
     "PBR Clearcoat",
     "도색 갑옷·라텍스·에나멜 장비용 MSM_ClearCoat 재질 함수",
     "Godot 기본 CLEARCOAT 출력과 모바일 2패스 근사 비용 비교", "", "thinfilm"),
    ("MF_ClothFuzz_TechArt", "직물 벨벳 Fuzz 미세광 함수", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_ClothFuzz_TechArt.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/FuzzyShadingWorldSpace.uasset"], "애드온", "P0",
     "NPR(Rim/Fuzz)",
     "MSM_Cloth 기반 직물 가장자리 벨벳 광택(Fuzz Color + Grazing Fresnel) 함수",
     "Godot light() 내 프레넬 벨벳 산란 함수(`ml_cloth_fuzz`)로 제로 오버헤드 이식", "", "cloth"),
    ("MF_ThinFilm_TechArt", "박막 간섭 무지개 반사 함수", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_ThinFilm_TechArt.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MFC_ThinFilm_Toon.uasset"], "애드온", "P0",
     "NPR(Iridescent/ThinFilm)",
     "시야각에 따라 무지개 간섭 스펙트럼이 변하는 박막 코팅·홀로그램 의상용 함수",
     "코사인 위상 간섭 근사 3채널 수식으로 룩업 텍스처 없이 모바일 1패스 구현", "", "thinfilm"),
    ("MF_MetalLUT_TechArt", "금속 반사 LUT 매핑 함수", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_MetalLUT_TechArt.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MFC_MetalLUT_Toon.uasset"], "애드온", "P1",
     "NPR(Toon Ramp/LUT)",
     "금속 곡선 룩업 텍스처를 이용한 스타일라이즈드 크롬·골드 반사(Toon 변형 포함)",
     "기존 Amplify/Colorama LUT 로더와 호환되는 1D 금속 스페큘러 곡선 지원", "", "thinfilm"),
    ("MF_Silk_TechArt", "실크 직물 이중 하이라이트 함수", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_Silk_TechArt.uasset"], "애드온", "P1",
     "NPR(Aniso Cloth)",
     "비단·새틴 의상 특유의 부드러운 비등방성 광택과 색상 변조를 제공하는 함수",
     "MF_Anisotropic_TechArt와 동일 `.gdshaderinc`로 묶어 의상 프리셋 제공", "", "cloth"),
    ("MF_Gem_TechArt", "보석·다중 내부 굴절 함수", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_Gem_TechArt.uasset"], "샘플", "P2",
     "YEBIS(Bloom/Star Glare)",
     "액세서리·검·장신구 보석의 내부 패싯 시차 및 분산 광채 시뮬레이션 함수",
     "시차 오프셋 1회 샘플링으로 경량화 후 YEBIS 스타 글레어와 조합 테스트", "", "thinfilm"),
    ("MF_Subsurface_TechArt", "서브서피스 일반 산란 함수", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_Subsurface_TechArt.uasset"], "애드온", "P1",
     "NPR(Wrapped Diffuse)",
     "왁스·나뭇잎·반투명 플라스틱·슬라임용 MSM_Subsurface 백라이트 투과 함수",
     "Wrapped Diffuse + 역광 투과 근사로 Godot Mobile/GLES3 공용 이식", "", "skin"),
    ("MF_AdvancedEmissive_TechArt", "고급 이미시브 애니메이션 함수", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_AdvancedEmissive_TechArt.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/MF_CosmeticEmissiveEyeAdaptation.uasset"], "애드온", "P1",
     "YEBIS(Auto Exposure 연동)",
     "노출 적응(EyeAdaptation) 보정 및 펄스/스캔라인 이미시브 강도를 제어하는 함수",
     "YEBIS Histogram Auto Exposure 값과 역보정 스케일 유니폼 연동 검증", "", "derez"),
    ("MF_Core_QualitySwitch", "품질 티어 분기 스위치 함수", "재질 함수·레이어", "TechArtFunc",
     ["Global/MaterialFunctions/TechArt/MF_Core_QualitySwitch_MaterialAttributes.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/MF_SimpleMaterial.uasset"], "애드온", "P1",
     "YEBIS(Adaptive Quality)",
     "저사양 모바일/중/고 품질 티어에 따라 복잡한 셰이더 노드를 단순화하는 분기 스위치",
     "Godot RenderingDevice 티어 및 YEBIS Adaptive Quality와 셰이더 LOD 자동 전환 연동", "", "admin"),
    ("Character_Rim_Suite", "캐릭터 림라이트 함수군 (PreSkin/Mask)", "재질 함수·레이어", "CharFunc",
     ["Global/Materials/Character_Parent_2023/Functions/MF_Character_Parent_2023_Rim.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/Character_Rim.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/Char_RimColor_v3.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/Char_RimMask.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/Char_RimPreSkin.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/MF_Rimlight_SingleLight.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/MF_Rimv2.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/Base_CharacterRim.uasset"], "엔진 검토", "P0",
     "NPR(Rim)+PreSkinned 체크",
     "PreSkinnedPosition/LocalBounds 기반 상하 그라데이션·방향성 림라이트 함수 8종 모음",
     "Godot 4.7 Spatial Shader에 PreSkinnedPosition 미제공 — 바인드포즈 UV/정점색 베이크 vs 엔진 Varying 추가 검토", "", "rim"),
    ("Base_CharacterGMapColor", "그레이스케일+그라디언트맵 색상화", "재질 함수·레이어", "CharFunc",
     ["Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/Base_CharacterGMapColor.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/CharacterGMapColor"], "애드온", "P0",
     "NPR(Ramp/LUT)+Palette",
     "4채널 마스크와 그라디언트 맵 텍스처로 캐릭터 컬러 스와치/팀 색상을 동적 조합하는 핵심 함수",
     "플레이어 커스터마이징 색상 스와치 시스템의 핵심 — 1D Palette 텍스처 룩업 애드온으로 직결", "", "gmap"),
    ("MF_Base_Customization_Primary", "코스메틱 랩/커스터마이징 함수군", "재질 함수·레이어", "CharFunc",
     ["Packages/SharedMaterials/Base_Material_Functions/BaseCustomizationFunctions"], "애드온", "P1",
     "NPR(GMap/Triplanar)",
     "무기/백팩/의상 랩(Wrap) 데칼, 4~5채널 블렌드, 트리플래너, 스크롤 이미시브 공용 라이브러리(32종)",
     "필수 Wrap/Blend4/Triplanar 함수 6종만 선별해 공통 `.gdshaderinc`로 경량화", "", "gmap"),
    ("DitherTemporalAA_Core", "DitherTemporalAA 투명/LOD 페이드", "재질 함수·레이어", "CharFunc",
     ["Packages/SharedMaterials/Base_Material_Functions/DitherTemporalAA_Core.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/Base_CharacterOpacity.uasset",
      "Global/Materials/Character_Parent_2023/Functions/Base_CharacterOpacity_2023.uasset",
      "Packages/SharedMaterials/Base_Material/MF_Fade_Along_UV.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_OrientationFade.uasset"], "엔진 검토", "P1",
     "TAA/Dither vs Alpha Hash",
     "Custom HLSL 디더 매트릭스 기반 카메라 근접 페이드·LOD 디졸브(모바일 TAA 부재 시 노이즈 이슈)",
     "Godot 4.7 Alpha Scissor + Bayer 4x4 디더 대안 vs Forward Mobile TAA/FSR 지원 필요성 평가", "", "derez"),
    ("Core_HideElementsWithVertexColor", "정점 컬러 부위 숨김/LOD 마스킹", "재질 함수·레이어", "CharFunc",
     ["Packages/SharedMaterials/Base_Material_Functions/Core_HideElementsWithVertexColor.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/Core_HideElementsWithVertexColor_2022.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/MF_HideElementsByVertexColor.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/VertexColorMask.uasset"], "애드온", "P0",
     "Modular Parts Mask",
     "동일 스켈레탈 메시에서 모자/갑옷 장착 시 특정 버텍스 컬러 채널 부위를 vertex()에서 폐기",
     "Godot vertex()에서 비활성 부위 정점을 NaN/퇴화 삼각형 처리하는 경량 모듈 파츠 마스크 구현", "", "character"),
    ("MF_FPMeshCameraOffset", "1인칭/근접 카메라 오프셋 & FOV", "재질 함수·레이어", "CharFunc",
     ["Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/MF_FPMeshCameraOffset.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/ViewSpaceTransformToClipSpace.uasset"], "엔진 검토", "P2",
     "Custom ViewModel Projection",
     "Custom HLSL+PreSkinnedBounds 기반 카메라 클리핑 방지 및 뷰공간→클립공간 변환 함수",
     "Godot 4.7 `POSITION = PROJECTION_MATRIX * ...` 정점 오프셋으로 재현 가능 여부 검증", "", "mtoon"),
    ("MF_VertexColorFaces_Flipbook", "정점 컬러 기반 플립북 표정/입모양", "재질 함수·레이어", "CharFunc",
     ["Characters/Player/Common/MaterialFunctions/VertexColorFaces"], "샘플", "P1",
     "NPR(Anime Face)",
     "9/11/16 프레임 입모양·표정 플립북을 3D 본 추가 없이 정점 컬러 UV 영역으로 전환",
     "애니메이션 캐릭터 립싱크/표정 교체 경량 샘플 씬 제작", "", "anime"),
    ("MF_S22ChromeCharacters", "크롬 액체금속 변신 효과", "재질 함수·레이어", "CharFunc",
     ["Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/MF_S22ChromeCharacters.uasset"], "샘플", "P1",
     "YEBIS(Reflection/Bloom)",
     "시즌22 크롬화 버프/스킨용 고반사 액체금속 질감 및 파동 오버레이",
     "Godot ReflectionProbe + 합성 소프트박스 리플렉션 셰이더 비용 비교", "", "thinfilm"),
    ("MF_HitGlow_Fringe", "피격 히트 글로우 & 프린지 효과", "재질 함수·레이어", "CharFunc",
     ["Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/MF_HitGlow.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/MF_Fringe_Effects.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/MF_TeamOutline.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/PickupEffectDistanceCullOverride.uasset"], "샘플", "P1",
     "NPR(Rim)+YEBIS(Glow)",
     "피격 순간 프레넬 플래시·아군 팀 아웃라인·프린지 광학 효과 함수 모음",
     "Godot `instance uniform` 피격 타임스탬프 기반 0-오버헤드 피격 플래시 구현", "", "rim"),
    ("CharacterSkinFX_Suite", "캐릭터 스킨 특수효과·2023 Pre/PostFX", "재질 함수·레이어", "CharFunc",
     ["Packages/SharedMaterials/Base_Material_Functions/BaseCharacterShaderFunctions/CharacterSkinFX.uasset",
      "Global/Materials/Character_Parent_2023/Functions/MF_CharacterParent_2023_PreFX.uasset",
      "Global/Materials/Character_Parent_2023/Functions/MF_CharacterParent_2023_PostFX.uasset",
      "Global/Materials/Character_Parent_2023/Functions/MF_CharacterParent_2023_Emissive.uasset",
      "Global/Materials/Character_Parent_2023/Functions/MF_CharacterParent_2023_BasicTechArt.uasset",
      "Global/Materials/Character_Parent_2023/Functions/MF_CharacterParent_2023_TextureInputs.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_AnimatedVisor.uasset"], "애드온", "P1",
     "NPR(Multi-Layer)+YEBIS",
     "CharacterParent_2023의 PreFX/PostFX/Emissive/TextureInputs 및 애니메이션 바이저 스테이지 함수",
     "Godot `.gdshaderinc`의 Pre/Surface/Post 3단 훅 규격으로 정식화", "", "character"),
    ("MF_ClothSimWPO_v2", "정점 셰이더 기반 천/망토 흔들림 WPO", "재질 함수·레이어", "ClothWPO",
     ["Global/MaterialFunctions/MF_ClothSimWPO_v2.uasset",
      "Global/MaterialFunctions/MF_ClothSimWPORegion.uasset",
      "Global/MaterialFunctions/MF_ClothSimNoise.uasset",
      "Global/MaterialFunctions/MF_DeployWobble_Simple.uasset"], "애드온", "P0",
     "Cloth(Physics vs Shader WPO)",
     "물리 본 시뮬레이션 없이 vertex() 노이즈·영역 마스크만으로 의상·망토를 흔드는 경량 WPO",
     "다수 군중 NPC용 WPO 셰이더와 Godot-Refactoring-Cloth 물리 시뮬레이션 간 프레임 시간 대조", "poc_10_cloth_wpo", "cloth"),
    ("VT_ClothSimWPO_RVT", "버추얼 텍스처 기반 Cloth WPO (14.7MB)", "재질 함수·레이어", "ClothWPO",
     ["Global/MaterialFunctions/VT_ClothSimWPO.uasset"], "보류", "P3",
     "엔진 RVT 미지원",
     "대용량 14.7MB 텍스처 캐시 기반 정점 천 애니메이션(모바일 메모리·RVT 의존 과다)",
     "모바일 VRAM 15MB 단일 텍스처 점유는 과도 — 절차적 MF_ClothSimWPO_v2로 대체", "", "cloth"),
    ("MF_SquashStretch_WPO", "스쿼시&스트레치 정점 변형 함수", "재질 함수·레이어", "CharFunc",
     ["Packages/SharedMaterials/Base_Material_Functions/MF_SquashStretch.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/MF_MusicalBeatBounce_WPO.uasset",
      "Packages/SharedMaterials/Base_Material_Functions/RotateVector_FromSkinning.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_ArcticIceWPO.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_BobbingWPO.uasset"], "샘플", "P2",
     "Animation/WPO",
     "Custom HLSL 정점 탄성·리듬 바운스·스키닝 회전 보정(RotateVector_FromSkinning) 함수군",
     "점프/착지 스쿼시·스트레치 정점 셰이더와 법선 재계산 정확도 테스트", "", "cloth"),
    ("Superlevel_Galaxy", "슈퍼레벨 갤럭시 스크린스페이스 시차", "재질 함수·레이어", "Superlevel",
     ["Characters/Player/Common/MaterialFunctions/Superlevel_Galaxy",
      "Characters/Player/Common/MaterialFunctions/Superlevel",
      "Packages/SharedMaterials/Base_Material_Functions/MFC_GalaxyScreenSpace.uasset"], "샘플", "P0",
     "YEBIS(Bloom/Star)",
     "카메라 이동 시 흔들리지 않는 안정화 스크린UV(`CharacterStabilizedScreenSpaceUVs`) 기반 은하수 스킨",
     "SCREEN_UV + 바운딩 중심 투영 보정으로 카메라 회전 시 어지럼증 없는 패럴랙스 구현", "poc_09_superlevel_thinfilm", "galaxy"),
    ("SuperPrisma_AnodizedRainbow", "슈퍼프리즈마 아노다이징 무지개", "재질 함수·레이어", "Superlevel",
     ["Characters/Player/Common/MaterialFunctions/SuperPrisma"], "샘플", "P1",
     "NPR(ThinFilm)+YEBIS",
     "아노다이징 티타늄·다층 천·고무·박막 금속이 결합된 슈퍼레벨 프리즘 변형 세트",
     "MF_ThinFilm_TechArt 프리셋 3종과 결합해 스킨 변형 갤러리 샘플 구성", "", "thinfilm"),
    ("Superlevel_DigitalCamo", "슈퍼레벨 디지털 카모 재질 세트", "재질 함수·레이어", "Superlevel",
     ["Characters/Player/Common/MaterialFunctions/Superlevel_DigitalCamo"], "샘플", "P2",
     "PBR+Emissive",
     "디지털 위장 패턴·고무·단순 천·금속·발광이 조합된 전술 슈퍼레벨 재질 함수군",
     "동일 Base Color 텍스처 위에 패턴 마스크 스왑만으로 변형 스킨 생성 예제화", "", "gmap"),
    ("Ravenesque_MaterialPack", "Ravenesque 회화풍 카모·실크 팩", "재질 함수·레이어", "Superlevel",
     ["Characters/Player/Common/MaterialFunctions/Ravenesque"], "샘플", "P2",
     "NPR(Painterly)",
     "Painterly Camo·Silk·Digital Rubber·Thinfilm Metals 4종이 결합된 아티스트 팩",
     "Brush Stroke 텍스처와 NPR 2-Tone 명암 결합 샘플 제작", "", "gmap"),
    ("Anime_CurveAtlas_TOD", "시간대(TOD) 커브 아틀라스 & 역LUT", "재질 함수·레이어", "AnimeFunc",
     ["Characters/Shared/CurveAtlas",
      "Packages/SharedMaterials/Anime_Master_Material/AnisoTropicHighLightCurve.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/AnisoTropicHighLightWideCurve.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/FourToneShadingCurve.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/TwoToneShadingCurve.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/ToonTODBrightness_Curve.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/VT_InverseLUT.uasset",
      "Packages/SharedMaterials/Anime_Master_Material/MF_ApplyLUT.uasset"], "애드온", "P0",
     "NPR(Toon Ramp)+YEBIS(LUT)",
     "CurveAtlasRowParameter 기반 2/4단 툰 곡선·이방성 곡선·역LUT(Inverse LUT) 아틀라스",
     "UE CurveAtlas 행 선택을 Godot Texture2DArray 또는 다중행 2D LUT(Height=N) 룩업 애드온으로 변환", "", "anime"),

    # === 3. 캐릭터 아키타입 (31) ===
    ("F_MED_Lexa", "렉사 (Lexa) — 2D/3D 셀 애니메이션 대표", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_Lexa"], "애드온", "P0",
     "NPR(Anime Face/Outline)+YEBIS",
     "초기 대표 셀 셰이딩 캐릭터·전용 Toon Lines·AnimeEyes·CartoonTest 셰이더 포함(24종 머티리얼)",
     "Lexa 전용 라인아트·눈동자·2D 명암 분리 구조를 Anime Master 애드온의 핵심 레퍼런스로 분석", "", "anime"),
    ("F_MED_Dazzle", "다즐 (Dazzle) — 하프톤 망점/외곽선", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_Dazzle"], "샘플", "P0",
     "NPR(Halftone/Outline)",
     "스크린/오브젝트 공간 하프톤 닷·툰 스퀴글(`T_HalfTone_ToonSquiggle`)·오버레이 아웃라인 대표 스킨",
     "하프톤 음영 패턴과 코믹 외곽선 2-패스 조합을 Godot 샘플로 이식", "", "anime"),
    ("F_MED_IndieBucket", "인디버킷 — 그라디언트 아웃라인 툰", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_IndieBucket"], "샘플", "P1",
     "NPR(Gradient Outline)",
     "Superlevel Toon과 GradientOutline 변형을 함께 탑재한 차세대 코믹 아웃라인 캐릭터",
     "단색 외곽선 vs 그라디언트 컬러 외곽선의 시각적 가독성 비교 샘플", "", "outline"),
    ("M_MED_Teriyaki_Fish_Toon", "툰 피쉬스틱 — 완전 카툰 변형 아키타입", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_Teriyaki_Fish_Toon"], "샘플", "P0",
     "NPR(Toon)+Swatch Cube",
     "M_TeriyakiFishToon·CS_Applicator·53개 변형 MI 및 전용 컬러 스와치 큐브 BP 포함 최다 인스턴스 아키타입",
     "대량 머티리얼 인스턴스(53종)를 Godot 단일 셰이더 + 인스턴스 컬러 파라미터로 통합하는 모범 사례", "", "anime"),
    ("M_MED_Pencil_A", "펜슬(Pencil A) — 크로스해칭 스케치", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_Pencil_A"], "샘플", "P0",
     "NPR(Sketch/Cross-Hatch)",
     "9종 전용 PencilMaterials·디폼 리그를 포함한 연필 스케치/크로스 해칭 스타일라이즈드 캐릭터",
     "Forward Mobile에서 3단 해칭 TAM(Tonal Art Map) 밉맵 블렌딩 안정성 검증", "", "anime"),
    ("Characters_Genshin_keli", "클레 (Keli) — VRM4U 원신 스타일", "캐릭터 아키타입", "Genshin",
     ["Characters/Genshin/keli"], "샘플", "P1",
     "NPR(MToon/Face SDF)",
     "VRM4U MToonOptUnlitOpaque(표정/눈/얼굴/모자 4파츠) 기반 애니메이션 캐릭터 벤치마크 샘플",
     "기존 Godot-Refactoring-NPR CiciToon 샘플과 동일 파이프라인 호환성 비교", "", "mtoon"),
    ("Characters_Genshin_nilu", "닐루 (Nilu) — VRM4U 다중 파츠", "캐릭터 아키타입", "Genshin",
     ["Characters/Genshin/nilu"], "샘플", "P1",
     "NPR(MToon/MatCap/Hair)",
     "VRM4U MToonOpt 6슬롯·고해상도 얼굴/헤어/의상 텍스처 및 스페큘러 맵 포함 캐릭터 샘플",
     "모바일 VRAM 압박 측정(고해상도 텍스처 ASTC/ETC2 압축 후 6슬롯 드로콜 벤치마크)", "", "mtoon"),
    ("F_MED_TheHerald", "더 헤럴드 — 깃털 시뮬레이션 & 구형 법선", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_TheHerald"], "엔진 검토", "P1",
     "Normal Transfer / Feather WPO",
     "MF_FeatherSimulation_Core·MF_SkelMeshSphereNormal·공간 변환 등 14종 커스텀 셰이더 함수 탑재",
     "스켈레탈 메시 구형 법선 전사(Sphere Normal)를 버텍스 컬러 베이크로 대체 가능한지 검증", "", "cloth"),
    ("M_MED_Nebula", "네뷸라 — 3D 홀로그램 바디 & 코어 FX", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_Nebula"], "샘플", "P1",
     "YEBIS(Bloom/DOF)+Parallax",
     "내부 성운 코어·글라이더/헤드 FX 머티리얼 15종을 포함한 반투명 우주 캐릭터 아키타입",
     "내부 시차 코어 + 외피 프레넬 이중 메시 렌더링의 모바일 필레이트 측정", "", "galaxy"),
    ("M_MED_ZirconSweep", "지르콘 스윕 — 반응형 갤럭시 슈퍼레벨", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_ZirconSweep"], "샘플", "P2",
     "YEBIS(Emissive)+Superlevel",
     "ZirconSweep 반응형 머티리얼 함수와 다단계 Galaxy Base T1/T2 변형을 결합한 스킨(162파일)",
     "반응형 파라미터 + 갤럭시 패럴랙스 통합 셰이더 비용 확인", "", "galaxy"),
    ("M_LRG_Slurp_Monster", "슬러프 몬스터 — 반투명 젤/액체 코어", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Large/Bodies/M_LRG_Slurp_Monster"], "샘플", "P1",
     "NPR(Subsurface)+YEBIS",
     "반투명 젤/슬라임 외피와 내부 유체 코어 VFX(18개)를 가진 대형(Large) 체형 아키타입",
     "Subsurface + 내부 굴절 근사 2-패스 vs 1-패스 림 블렌드 모바일 성능 비교", "", "skin"),
    ("M_MED_Citadel", "더 시타델 — 플라즈마 갑옷 & 슈퍼레벨", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_Citadel"], "샘플", "P2",
     "YEBIS(Glow)+BlackedDiffuse",
     "M_Citadel_Plasma 플라즈마 디테일과 S23 Superlevel BlackedDiffuse 셰이더 결합 중장갑 스킨",
     "금속 갑옷 PBR + 이미시브 플라즈마 마스크 분리 테스트", "", "derez"),
    ("F_MED_Shapeshifter", "셰이프시프터 — 코스틱 매직 & 색수차 FX", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_Shapeshifter"], "샘플", "P2",
     "YEBIS(Chromatic/Bloom)",
     "24종 커스텀 머티리얼(CausticMagic 얼굴·바디, FlickerChromatic 플레어) 변신형 캐릭터",
     "변신 트랜지션 디졸브 + 코스틱 스크롤 셰이더 구현 난이도 검증", "", "derez"),
    ("F_MED_Elastic", "일래스틱 — 홀로그램 히어로 & 커스텀 매핑", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_Elastic"], "샘플", "P1",
     "NPR(GMap/Emissive)",
     "330개 에셋 규모·M_Elastic_HologramsAnimated 및 다층 색상/문양 커스텀 스왑 대표 아키타입",
     "동적 문양 데칼 + 색상 스와치 조합 애드온 검증 기준 모델", "", "gmap"),
    ("F_MED_Cactus_Rocker", "선인장 로커 — 사운드 이퀄라이저 반응형", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_Cactus_Rocker"], "샘플", "P2",
     "YEBIS(Emissive Pulse)",
     "옷깃·신체에 오디오/비트 반응형 이퀄라이저 바 셰이더와 트레일을 결합한 아키타입",
     "Godot AudioEffectSpectrumAnalyzer와 셰이더 스펙트럼 1D 텍스처 연동 데모", "", "derez"),
    ("F_MED_Tie_Dye_Fashion", "타이다이 패션 — 절차적 염색 패턴", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_Tie_Dye_Fashion"], "샘플", "P2",
     "NPR(Procedural Color)",
     "MF_TieDye 절차적/팔레트 타이다이 패턴 12종 변형을 단일 셰이더로 생성하는 의상 스킨",
     "텍스처 12장을 1개 노이즈+팔레트 유니폼으로 대체해 VRAM 절감 실증", "", "gmap"),
    ("M_MED_Inferno", "인페르노 — 40종 셰이더·슈퍼레벨 종합", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_Inferno"], "샘플", "P1",
     "YEBIS(Glow/Heat)+Superlevel",
     "40종 머티리얼(CrossHair, SuperLevel G/PP/R 계층, 불꽃 FX)을 포함한 고밀도 이펙트 스킨",
     "복합 FX 셰이더 중 모바일 필수 레이어만 3종 프리셋으로 경량 분리", "", "elemental"),
    ("M_MED_Ancient_Gladiator", "고대 검투사 — 크리스탈/앰버 변신 스킨", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_Ancient_Gladiator"], "샘플", "P2",
     "PBR+Subsurface",
     "머리카락·얼굴·갑옷 전체가 크리스탈 앰버 재질로 전환되는 메나스(Menace) 아키타입",
     "고투과 앰버 재질 프리셋으로 MF_Gem_TechArt와 통합 검토", "", "thinfilm"),
    ("M_MED_RhombCamo", "롬브 카모 — 마름모 위장 & 발광 바이저", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_RhombCamo"], "샘플", "P2",
     "YEBIS(Bloom)",
     "29종 전용 머티리얼과 MF_RhombCamoVisor 바이저 애니메이션 함수를 갖춘 전술 캐릭터",
     "애니메이션 바이저(`MF_AnimatedVisor`)와 스캔라인 패턴 샘플화", "", "character"),
    ("M_MED_LazarusLens_Wing", "라자러스 윙 — 날개 페이스 애니메이션 셰이더", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_LazarusLens_Wing"], "샘플", "P2",
     "Animation/WPO",
     "MF_LazarusLens_Wings_FaceAnim 정점/UV 애니메이션 및 슈퍼레벨 변형 포함 아키타입",
     "날개 깃털 UV 스크롤+정점 웨이브 기법과 Cloth WPO 비교", "", "cloth"),
    ("F_MED_Neon_Tight_Suit", "네온 타이츠 — 발광 라이트 스트립 수트", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_Neon_Tight_Suit"], "샘플", "P1",
     "YEBIS(Bloom/Glare)",
     "12종 네온 머티리얼로 고대비 라이트 스트립과 어두운 라텍스 대조를 보여주는 아키타입",
     "YEBIS HDR Bloom 임계값·스타 글레어 캘리브레이션 기준 캐릭터로 적합", "", "derez"),
    ("M_MED_Cube_Ninja", "큐브 닌자 — 케빈 큐브 글리프 셰이더", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_MED_Cube_Ninja"], "샘플", "P2",
     "YEBIS(Emissive)+Parallax",
     "큐브 글리프 발광 문양과 다크 에너지 룬 VFX가 적용된 닌자 아키타입",
     "깊이 오프셋 룬 텍스처 + 이미시브 펄스 셰이더 샘플", "", "galaxy"),
    ("F_MED_SuperNovaTaro", "슈퍼노바 타로 — 동양풍 발광 VFX 아키타입", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_SuperNovaTaro"], "샘플", "P2",
     "YEBIS(Glow)+Cloth",
     "18종 커스텀 머티리얼과 다중 스파이크/리본 FX 변형을 탑재한 고밀도 판타지 아키타입",
     "다수 FX 슬롯 통합 시 드로콜 및 알파 오버드로우 병목 측정", "", "elemental"),
    ("F_MED_Street_Racer_Drift_Remix", "드리프트 리믹스 — 멀티채널 마스크 에디팅", "캐릭터 아키타입", "Character",
     ["Characters/Player/Female/Medium/Bodies/F_MED_Street_Racer_Drift_Remix"], "샘플", "P2",
     "NPR(Mask/Emissive)",
     "Body_E/T1/T234 등 멀티패스 텍스처 레이어 분리 및 네온 키츠네 이펙트를 적용한 스킨",
     "멀티 마스크 기반 재질 슬롯 통합 전략 샘플", "", "gmap"),
    ("Player_Base_Female_Male", "플레이어 남녀 표준 Base 바디·머티리얼", "캐릭터 아키타입", "BaseRig",
     ["Characters/Player/Female/Medium/Base", "Characters/Player/Male/Medium/Base"], "애드온", "P0",
     "Base Character Rig",
     "모든 남녀 Medium 체형이 상속받는 기본 골격(`SK_M_*_Base_Skeleton`)·노멀·Base 머티리얼",
     "Godot Humanoid 리타게팅 및 표준 Base Material 탬플릿의 루트 기준점으로 채택", "", "character"),
    ("Core_Base_Head_3L_Rig", "Source Base Head 3L 페이셜 컨트롤 리그", "캐릭터 아키타입", "BaseRig",
     ["Characters/Player/Common/Core_Base_Head"], "보류", "P2",
     "ControlRig (UE 전용)",
     "3-Layer 페이셜 컨트롤 리그·커브 매핑·ROM 테스트(UE ControlRig 전용 포맷)",
     "UE ControlRig 직접 이식 불가 — 블렌드셰이프(Morph Target) 추출 가능성만 참고", "", "character"),
    ("Characters_Mannequins_UE5", "UE5/UE4 표준 마네킹 전체 세트", "캐릭터 아키타입", "Mannequin",
     ["Characters/Mannequins", "Characters/Mannequin_UE4"], "샘플", "P1",
     "Calibration Benchmark",
     "SKM_Manny/SKM_Quinn 122개 에셋(리깅·포즈·텍스처·머티리얼) — 표준 셰이더 비교 기준 모델",
     "Godot 4.7.2 표준 캘리브레이션 모델(Manny/Quinn)로 1차 GLB 변환 테스트 후보", "", "character"),
    ("Standard_Soldiers_Reference", "초기 표준 솔저/커맨도 (M_Med_Soldier_04 / F_Med_Soldier_01)", "캐릭터 아키타입", "Character",
     ["Characters/Player/Male/Medium/Bodies/M_Med_Soldier_04",
      "Characters/Player/Female/Medium/Bodies/F_Med_Soldier_01"], "보류", "P2",
     "Legacy PBR Benchmark",
     "총 1,496개 파일(초기 군용 텍스처·수류탄·파츠 조합 레퍼런스)로 구성된 전통 PBR 아카이브",
     "쉐이더 다양성 대비 용량/중복이 크므로 대표 1종만 PBR 기준치 확인용으로 참고", "", "character"),
    ("Player_Female_Medium_Library", "여성 Medium 바디·헤드 전체 라이브러리 (813+370종)", "캐릭터 아키타입", "Library",
     ["Characters/Player/Female/Medium/Bodies", "Characters/Player/Female/Medium/Heads"], "보류", "P3",
     "Asset Catalog Pool",
     "813종 여성 바디 + 370종 헤드(약 33,700개 파일) 대규모 코스메틱 에셋 풀",
     "전체 일괄 포팅 제외 — 위 선정 아키타입(Lexa/Dazzle/Elastic 등) 선별 추출 정책 유지", "", "character"),
    ("Player_Male_Medium_Library", "남성 Medium 바디·헤드 전체 라이브러리 (1032+468종)", "캐릭터 아키타입", "Library",
     ["Characters/Player/Male/Medium/Bodies", "Characters/Player/Male/Medium/Heads"], "보류", "P3",
     "Asset Catalog Pool",
     "1,032종 남성 바디 + 468종 헤드(약 36,600개 파일) 대규모 코스메틱 에셋 풀",
     "전체 일괄 포팅 제외 — Teriyaki/Pencil/Nebula/Inferno 등 대표 셰이더 스킨만 선별", "", "character"),
    ("Player_Large_Small_XLarge_Library", "대형·소형·초대형 체형 바디·헤드 라이브러리", "캐릭터 아키타입", "Library",
     ["Characters/Player/Female/Large", "Characters/Player/Female/Small",
      "Characters/Player/Male/Large", "Characters/Player/Male/Small",
      "Characters/Player/Male/XLarge", "Characters/Player/Male/Male_Avg_Base",
      "Characters/Player/Male/LegacyAssets"], "보류", "P3",
     "Body Proportions Pool",
     "Constructor(Large)·Ninja/Outlander(Small)·XLarge 등 비표준 체형 스킨 풀(약 4,100파일)",
     "체형별 본 스케일 보정 규칙만 추출하고 스킨 대량 이식은 보류", "", "character"),

    # === 4. 파트·액세서리·비플레이어 (14) ===
    ("CharacterColorSwatches_System", "캐릭터 컬러 스와치 (Skin 150 / Hair / Team / Misc)", "파트·액세서리·비플레이어", "Swatch",
     ["Characters/CharacterColorSwatches"], "애드온", "P1",
     "NPR(Palette/GMap)",
     "피부 150종·팀 식별 55종·헤어 5종·특수 37종 컬러 데이터 에셋 — 피부톤/헤어 프리셋 DB",
     "JSON/Godot Resource 팔레트 DB로 파싱해 캐릭터 셰이더 피부·헤어 스와치 즉시 전환 지원", "", "gmap"),
    ("CharacterParts_Modular_BodyHead", "모듈러 캐릭터 파츠 정의 (Body/Head 데이터)", "파트·액세서리·비플레이어", "CharacterParts",
     ["Characters/CharacterParts/Female", "Characters/CharacterParts/Male",
      "Characters/CharacterParts/Common", "Characters/Player/DataTables",
      "Characters/Player/PreviewMeshes", "Characters/Player/Blueprints",
      "Characters/Player/Structures"], "보류", "P2",
     "Modular Assembly Data",
     "CharacterPart 데이터 에셋(2,600+파일) — 머티리얼 오버라이드·메시 결합 메타정보",
     "UE C++ `UCustomCharacterPartData` 의존이므로 파츠 조합 구조만 Godot Resource 설계에 참고", "", "character"),
    ("CharacterParts_Backpacks_Accessories", "등 장신구·백팩 에셋 & 재질 (Backpacks)", "파트·액세서리·비플레이어", "Accessories",
     ["Characters/CharacterParts/Backpacks", "Accessories/Backpacks"], "보류", "P3",
     "Modular Attachment",
     "1,850+개 백팩 파츠 정의 및 액세서리 텍스처/재질(애니메이션 본 부착 소켓 모델)",
     "M_AnimeOutline_BackPackInst 등 특화 외곽선/유리 백팩 1~2종만 샘플 참고", "", "character"),
    ("Accessories_Capes", "캐릭터 망토(Cape) WPO & VFX", "파트·액세서리·비플레이어", "Accessories",
     ["Accessories/Capes"], "샘플", "P1",
     "Cloth WPO + YEBIS",
     "MF_WindAnimationWPO 바람 흔들림 망토 및 Cube Ninja 망토 컬러 커브 세트",
     "MF_ClothSimWPO_v2 애드온 검증용 3D 망토 데모로 직접 활용", "", "cloth"),
    ("CharacterParts_FaceAcc_Hats_Charms", "모자·얼굴 액세서리·참 (2,450+종)", "파트·액세서리·비플레이어", "CharacterParts",
     ["Characters/CharacterParts/FaceAccessories", "Characters/CharacterParts/Hats",
      "Characters/CharacterParts/Charms", "Accessories/Hats"], "보류", "P3",
     "Modular Attachment",
     "헤어·모자·고글·페이스 액세서리 조합 정의 풀(머티리얼 슬롯 오버라이드 참조용)",
     "독립 셰이더 가치가 낮아 개별 이식 보류", "", "character"),
    ("Enemies_Husk_Family", "적 몬스터 허스크(Husk/Deimos) 재질군", "파트·액세서리·비플레이어", "Enemies",
     ["Characters/Enemies/Husk", "Characters/Enemies/Husk_Deimos",
      "Characters/Enemies/Husk_Deimos_Fiend_Poison", "Characters/Enemies/Husk_Deimos_Fiend_Ranged_Ice",
      "Characters/Enemies/Husk_Deimos_Husky", "Characters/Enemies/Husk_HuskyRiot"], "샘플", "P2",
     "Enemy PBR + Subsurface",
     "일반·데이모스·독/빙결 변종 허스크(375파일) — 괴수 피부 산란·버블 지글(`MF_Deimos_HuskBubble_Jiggle`)",
     "몬스터 군중 테스트용 경량 머티리얼/상태이상 오버레이 검증 후보", "", "elemental"),
    ("Enemies_MistMonsters", "안개 몬스터 (Blaster/Smasher/Taker/Flinger/Shielder)", "파트·액세서리·비플레이어", "Enemies",
     ["Characters/Enemies/Blaster", "Characters/Enemies/DUDEBRO", "Characters/Enemies/Flinger",
      "Characters/Enemies/Mist_Blaster", "Characters/Enemies/Shielder", "Characters/Enemies/Smasher",
      "Characters/Enemies/Smasher_Krampus", "Characters/Enemies/Smasher_V3", "Characters/Enemies/StormKing",
      "Characters/Enemies/Taker", "Characters/Enemies/Taker_V2", "Characters/Enemies/Thief",
      "Characters/Enemies/Zapper", "Characters/Enemies/Zapper_Retro_Sci_Fi",
      "Characters/Enemies/Apparition_Grunt", "Characters/Enemies/Apparition_Heavy",
      "Characters/Enemies/Cattus", "Characters/Enemies/Cattus_Head",
      "Characters/Enemies/Blueprints", "Characters/Enemies/DataTables",
      "Characters/Enemies/Interfaces", "Characters/Enemies/Soccer",
      "Characters/Enemies/Test", "Characters/Enemies/Textures"], "샘플", "P2",
     "YEBIS(Glow/SSS)+VFX",
     "스매셔·테이커·블래스터·스톰킹 등 보스/엘리트 몬스터 재질 및 에너지 쉴드 셰이더(445파일)",
     "SS_MistMonster_01 피부 산란 및 에너지 쉴드 프레넬 셰이더 샘플화 검토", "", "elemental"),
    ("Pets_Stylized_Companions", "스타일라이즈드 펫·컴패니언 (여우·드래곤·부엉이 등)", "파트·액세서리·비플레이어", "Pets",
     ["Characters/Pets", "Characters/PetsNoCarrier", "Characters/Prototype"], "샘플", "P2",
     "NPR(Fur/Toon)",
     "강아지·여우·부엉이·고양이·로봇 등 23종 펫 머티리얼/메시(390파일) — 모피/셀 질감 비교",
     "기존 Godot-Refactoring-NPR Cartoon Owl 샘플과 동급 동물 셰이더 확장 테스트 가능", "", "character"),
    ("NPCs_Survivors_Trainers", "NPC·트레이너·생존자·디펜더 셰이더", "파트·액세서리·비플레이어", "NPCs",
     ["Characters/NPCs", "Characters/Survivors", "Characters/MarketingPoses"], "보류", "P3",
     "Legacy Character Pool",
     "세이브 더 월드 트레이너·생존자·크레이트봇 등 NPC 메시·머티리얼 풀(413파일)",
     "Player Base 및 M_CharacterParent와 재질 중복이 높아 보류", "", "character"),
    ("Animation_Shared_Library", "공용 애니메이션·모션/머티리얼 자산", "파트·액세서리·비플레이어", "Animation",
     ["Animation", "Characters/Player/AnimationBlueprints"], "보류", "P2",
     "MotionStudio 연계",
     "애니메이션 블루프린트·블렌드스페이스·포즈 머티리얼 900+파일(320MiB)",
     "셰이더 포팅 범위 외 — MotionStudio 브랜치의 리타게팅 파이프라인으로 별도 관리", "", "character"),
    ("Weapons_Wraps_MaterialFunctions", "무기·곡괭이·랩(Wrap) 머티리얼 함수 (276+)", "파트·액세서리·비플레이어", "Weapons",
     ["Weapons"], "애드온", "P1",
     "NPR(Wrap Customization)",
     "276개 무기 랩(Wrap) 머티리얼 함수와 곡괭이·발사기 특수 재질(638파일) — 의상 커스터마이징과 공유",
     "MF_Base_Customization 무기 랩 스왑 함수를 캐릭터 장비 랩 공용 애드온으로 통합", "", "gmap"),
    ("Effects_Character_GameplayFX", "캐릭터·전투 VFX 머티리얼 & 나이아가라", "파트·액세서리·비플레이어", "Effects",
     ["Effects"], "보류", "P2",
     "YEBIS(Bloom/Glare)",
     "카메라 효과·플레이어 피격/회복·진흙 상호작용·나이아가라 머티리얼(356파일)",
     "캐릭터 표면 머티리얼에 직접 관련 있는 피격/머드 효과만 선별 참고", "", "derez"),
    ("ArtTools_LUT_DirectFX", "ArtTools DirectFX 커스틱 & Color LUT", "파트·액세서리·비플레이어", "ArtTools",
     ["ArtTools"], "샘플", "P1",
     "YEBIS(Color Grading LUT)",
     "BRArt2500 역LUT 및 DirectFX 수중 커스틱·데칼 투영 머티리얼 함수 5종",
     "YEBIS 2D Strip LUT 파이프라인에 BRArt2500 보정 LUT 테스트 가능", "", "anime"),
    ("Global_Default_Textures_Noise", "공용 캐릭터 노이즈·그래피티·아이콘 텍스처", "파트·액세서리·비플레이어", "Textures",
     ["Global/Textures", "Global/Base4Layers_2022", "Characters/Shared_Character",
      "Characters/Shared_CharacterShader", "Characters/Player/Common/Textures",
      "Characters/Player/Common/Head_Empty", "Characters/Player/Common/LODSettings",
      "Characters/Player/Common/BackpackScaleSettings",
      "Characters/Player/Common/AnimDataModifiers",
      "Characters/Player/Common/RemapAssets",
      "Characters/Player/Common/ROM",
      "Characters/Player/Common/SharedRigs",
      "Characters/Shared/Utility"], "애드온", "P1",
     "Shared Noise/LUT Textures",
     "스펙클 노이즈·레인보우 룩업·아이큐브맵·간접 스페큘러·기본 검정/회색 텍스처 세트",
     "용량이 작고 범용성이 높아 Godot 애드온 내부 합성 노이즈/큐브맵으로 경량 내재화", "", "thinfilm"),

    # === 5. 참조·보류 (7) ===
    ("ImpostorBaker_LOD", "원거리 임포스터 베이커 & 옥타헤드론 LOD", "참조·보류", "TechArtRef",
     ["ImpostorBaker"], "보류", "P3",
     "Octahedral Impostor",
     "식생·프롭 옥타헤드론 임포스터 베이킹 블루프린트 및 LOD 머티리얼(259파일)",
     "캐릭터 재질 범위 외(원거리 군중 임포스터 LOD 연구 시 참고)", "", "admin"),
    ("NeverCook_ArtTools_Turntable", "에디터 전용 턴테이블·아트툴·머티리얼 라이브러리", "참조·보류", "TechArtRef",
     ["NeverCook"], "보류", "P3",
     "Turntable Reference",
     "characterWPO·MaterialLibrary·Turntable·CosmeticTools 등 에디터 유틸리티(256파일)",
     "아티스트의 머티리얼 스와치 검증 환경 구성 방식 참고용", "", "admin"),
    ("Packages_Environment_Foliage", "환경·식생·지형 셰이더 패키지", "참조·보류", "EnvRef",
     ["Packages/Core_UniqueMaterials_1", "Packages/DS_Legacy",
      "Packages/DS_Core_Terrain_NoLOD", "Packages/Legacy_MaterialFunctions",
      "Environments", "Materials"], "보류", "P3",
     "NPR(Environment) 연계",
     "트리 바람·지형·폴리지 마스터 머티리얼(280+파일) — 캐릭터 외 배경 셰이더",
     "Godot-Refactoring-NPR 배경 포팅 트랙으로 이관 검토", "", "cloth"),
    ("WaterAndWind_Gerstner", "수면 게르스트너 파도 & 바람 포스 머티리얼", "참조·보류", "EnvRef",
     ["WaterAndWind"], "보류", "P3",
     "NPR(CartoonWater) 연계",
     "게르스트너 파도·물 상호작용·바람 실린더 머티리얼 함수(21파일)",
     "캐릭터 Cloth Wind 파라미터 연동 참고 외에는 보류", "", "cloth"),
    ("Athena_Maps_Vehicles", "배틀로얄(Athena) 차량·환경·맵 자산", "참조·보류", "MapRef",
     ["Athena", "Maps", "Creative", "Playgrounds", "Modules"], "보류", "P3",
     "Non-Character",
     "Athena 환경·차량·배틀로얄 특수 이펙트 및 레벨 맵(850+파일)",
     "캐릭터 재질/셰이더 포팅 결정 대상에서 제외", "", "admin"),
    ("Characters_Feedback_Audio", "캐릭터 사운드·피드백·어빌리티 데이터", "참조·보류", "AudioData",
     ["Characters/Feedback", "Sounds", "Abilities", "Balance", "Blueprints",
      "Curie", "PhysicalMaterials", "Gadgets", "GameplayCueNotifies",
      "GameplayEffectTemplates", "Items", "Macros", "Missions", "Spectating",
      "Sprite", "Tools", "UI", "VisualThreatManager", "2dAssets"], "보류", "P3",
     "Non-Rendering Data",
     "사운드 큐·포스 피드백·게임플레이 어빌리티·물리 재질 데이터(5,000+파일)",
     "렌더링/재질 분석 범위 외 데이터", "", "admin"),
    ("UE_WorldPartition_Admin", "UE 월드 파티션·관리 폴더 (__External* / Collections)", "참조·보류", "Admin",
     ["__ExternalActors__", "__ExternalObjects__", "Collections", "Developers"], "관리 폴더", "—",
     "UE Project Meta",
     "월드 파티션 액터/오브젝트 메타 폴더 및 에디터 컬렉션(166파일)",
     "Content 루트 관리 폴더 — 코드/셰이더 포팅 대상 아님", "", "admin"),
]

assert len({u[0] for u in UNITS}) == len(UNITS), "Duplicate unit names!"


def stable_id(source: str, rel_path: str) -> str:
    return hashlib.sha256((source + "\0" + rel_path).encode("utf-8")).hexdigest()[:24]


def find_embedded_images(blob: bytes):
    pos = 0
    while True:
        j = blob.find(b"\xff\xd8\xff", pos)
        if j < 0:
            break
        end = blob.find(b"\xff\xd9", j + 3)
        if end >= 0 and 1024 <= (end + 2 - j) <= 4_000_000:
            yield blob[j:end + 2], ".jpg"
        pos = j + 3
    pos = 0
    while True:
        j = blob.find(PNG_MAGIC, pos)
        if j < 0:
            break
        end = blob.find(PNG_END, j + 8)
        if end >= 0 and 1024 <= (end + 8 - j) <= 4_000_000:
            yield blob[j:end + 8], ".png"
        pos = j + 8


def is_rich_thumbnail(payload: bytes) -> tuple[bool, int]:
    try:
        with Image.open(BytesIO(payload)) as im:
            w, h = im.size
            if w < 32 or h < 32 or max(w / h, h / w) > 4.0:
                return False, 0
            sm = im.convert("RGB").resize((32, 32))
            px = list(sm.get_flattened_data())
    except Exception:
        return False, 0
    uniq = len({(r >> 3, g >> 3, b >> 3) for r, g, b in px})
    bright = sum(1 for r, g, b in px if max(r, g, b) > 70)
    dark = sum(1 for r, g, b in px if min(r, g, b) < 195)
    # Require clear color/shading richness so solid grey/black thumbnails are discarded
    if uniq < 20 or bright < 30 or dark < 30:
        return False, uniq
    return True, uniq


def asset_rank(p: Path) -> int:
    n = p.stem.lower()
    if any(x in n for x in ("icon", "swatch", "dummy", "black", "white", "mask", "noise", "skeleton", "physicsasset", "animbp", "ctrlrig")):
        return -50
    score = 10
    if n.startswith(("skm_", "sk_", "m_", "mi_", "mf_")):
        score += 35
    if any(x in n for x in ("body", "head", "master", "anime", "toon", "hair", "eye", "galaxy", "chrome", "derez", "glass", "keli", "nilu", "manny", "quinn")):
        score += 20
    if n.startswith("t_") or n.endswith(("_n", "_m", "_s", "_d")):
        score -= 10
    return score


# Paths in the report use neutral names. Match original path components by
# digest so the source tree can stay untouched and existing review IDs survive.
ALIASES = json.loads((PROJECT_ROOT / "tools/source_aliases.json").read_text(encoding="utf-8"))


def source_path(relative: str) -> Path:
    target = CONTENT_ROOT
    for part in Path(relative).parts:
        digest = ALIASES.get(part)
        if digest and not (target / part).exists():
            match = next((p for p in target.iterdir() if hashlib.sha256(p.name.encode()).hexdigest()[:24] == digest), None)
            if match is None:
                raise FileNotFoundError(relative)
            target = match
        else:
            target /= part
    return target


def collect_unit_files(rel_paths: list[str]) -> list[Path]:
    files: list[Path] = []
    seen = set()
    for rp in rel_paths:
        target = source_path(rp)
        if not target.exists():
            raise FileNotFoundError(f"Missing Source path: {target}")
        if target.is_file():
            if target not in seen:
                seen.add(target)
                files.append(target)
        else:
            for r, dirs, file_names in os.walk(target):
                dirs.sort()
                for file_name in sorted(file_names):
                    p = Path(r) / file_name
                    if p not in seen:
                        seen.add(p)
                        files.append(p)
    return files


def select_probe_files(uassets: list[Path], rel_paths: list[str], limit: int = 72) -> list[Path]:
    # For huge multi-skin libraries, sample evenly across folders instead of alphabetical bias
    if len(uassets) > 600:
        step = max(1, len(uassets) // limit)
        sampled = uassets[::step][:limit]
        # Prefer M_/MI_/SKM_/SK_ first
        m_first = [p for p in uassets if p.stem.lower().startswith(("m_", "mi_", "mf_", "skm_", "sk_"))]
        if m_first:
            step2 = max(1, len(m_first) // limit)
            sampled = m_first[::step2][:limit]
        return sorted(sampled, key=lambda p: (-asset_rank(p), str(p).lower()))
    ranked = sorted(uassets, key=lambda p: (-asset_rank(p), str(p).lower()))
    return ranked[:limit]


def main() -> None:
    import argparse
    global CONTENT_ROOT
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--content-root", type=Path, default=os.getenv("UE_CONTENT_ROOT"))
    args = parser.parse_args()
    if args.content_root is None:
        candidates = list(Path("E:/EpicGamesSamples").glob("*_AssetOnly/Content"))
        if len(candidates) != 1:
            parser.error("Specify --content-root or UE_CONTENT_ROOT")
        args.content_root = candidates[0]
    CONTENT_ROOT = args.content_root.resolve(strict=True)
    DOCS_DIR.mkdir(parents=True, exist_ok=True)
    SOURCE_DIR.mkdir(parents=True, exist_ok=True)

    rows = []
    stats = {"units": len(UNITS), "with_thumbs": 0, "total_thumbs": 0, "godot_shots": 0}

    for entry in UNITS:
        (name, title, category, source, rel_paths, route, priority,
         yebis_npr_link, decision, verify_task, godot_shot, poc_kind) = entry

        all_files = collect_unit_files(rel_paths)
        uassets = [p for p in all_files if p.suffix.lower() == ".uasset"]
        umaps = [p for p in all_files if p.suffix.lower() == ".umap"]
        total_bytes = sum(p.stat().st_size for p in all_files)
        mib = round(total_bytes / (1024 * 1024), 2)

        # Prefix counts
        pfx_counts = collections.Counter()
        for p in uassets:
            head = p.stem.split("_")[0].upper()
            if head in ("M", "MI", "MF", "MPC", "SK", "SKM", "SM", "T", "BP", "NS"):
                pfx_counts[head] += 1

        # Scan material/shader metadata + embedded thumbnails
        probe = select_probe_files(uassets, rel_paths, limit=75)
        shading_models = set()
        engine_nodes = set()
        custom_hlsl = False
        thumb_candidates = []
        seen_digests = set()

        for p in probe:
            try:
                blob = p.read_bytes()
            except OSError:
                continue
            for m in re.findall(rb"MSM_[A-Za-z0-9_]+", blob):
                shading_models.add(m.decode("ascii", "ignore"))
            for kw, label in ENGINE_NODE_KEYWORDS:
                if kw.encode("ascii") in blob:
                    if label == "CustomHLSL":
                        custom_hlsl = True
                    else:
                        engine_nodes.add(label)
            for payload, ext in find_embedded_images(blob):
                dig = hashlib.sha256(payload).digest()
                if dig in seen_digests:
                    continue
                seen_digests.add(dig)
                rich, uniq = is_rich_thumbnail(payload)
                if rich:
                    thumb_candidates.append((uniq + (asset_rank(p) * 2), len(payload), p, payload, ext))

        # Extract top 6 unique rich thumbnails for gallery items (unless godot_shot or admin)
        uid = stable_id(source, source_path(rel_paths[0]).relative_to(CONTENT_ROOT).as_posix())
        if godot_shot:
            stats["godot_shots"] += 1
        elif route != "관리 폴더" and thumb_candidates:
            thumb_candidates.sort(key=lambda x: (-x[0], -x[1], str(x[2]).lower()))
            chosen = thumb_candidates[:6]
            dest = SOURCE_DIR / uid
            dest.mkdir(parents=True, exist_ok=True)
            sources_meta = {}
            for idx, (_, _, src_p, payload, ext) in enumerate(chosen):
                bname = f"{idx}{ext}"
                (dest / bname).write_bytes(payload)
                sources_meta[bname] = f"{name} · {idx + 1}"
            (dest / "sources.json").write_text(json.dumps(sources_meta, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
            stats["with_thumbs"] += 1
            stats["total_thumbs"] += len(chosen)

        rows.append({
            "id": uid,
            "name": name,
            "title": title,
            "category": category,
            "source": source,
            "path": rel_paths[0],
            "all_paths": " | ".join(rel_paths),
            "ue": "5.4",
            "MiB": f"{mib:.2f}" if mib < 10 else f"{mib:.1f}",
            "uasset": str(len(uassets)),
            "umap": str(len(umaps)),
            "M": str(pfx_counts["M"]),
            "MI": str(pfx_counts["MI"]),
            "MF": str(pfx_counts["MF"]),
            "SK": str(pfx_counts["SK"] + pfx_counts["SKM"]),
            "T": str(pfx_counts["T"]),
            "shading_models": ", ".join(sorted(shading_models)) or "—",
            "custom_hlsl": "Yes" if custom_hlsl else "No",
            "engine_nodes": ", ".join(sorted(engine_nodes)) or "—",
            "route": route,
            "priority": priority,
            "yebis_npr_link": yebis_npr_link,
            "decision": decision,
            "verify_task": verify_task,
            "examples": ", ".join(Path(rp).stem for rp in rel_paths[:4]),
            "godot_shot": godot_shot,
            "poc_kind": poc_kind,
        })

    # Write catalog.csv
    fieldnames = list(rows[0].keys())
    with CATALOG_CSV.open("w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)

    # Generate CATALOG.md
    by_cat = collections.Counter(r["category"] for r in rows)
    by_route = collections.Counter(r["route"] for r in rows)
    by_prio = collections.Counter(r["priority"] for r in rows)
    engine_items = [r for r in rows if r["route"] == "엔진 검토"]
    p0_items = [r for r in rows if r["priority"] == "P0"]

    md = [
        "# PlayForge Material Lab 에셋·재질·셰이더 카탈로그\n",
        f"> 원본: `UE Content` (UE 5.4) · 총 **{len(rows)}개 분석 단위**\n",
        "## 1. 요약 통계\n",
        "### 분류별 분포\n",
        "| 분류 | 수량 |\n|---|---:|",
        *[f"| {k} | {v} |" for k, v in by_cat.items()],
        "\n### 포팅 적용 방식별 분포\n",
        "| 적용 방식 | 수량 |\n|---|---:|",
        *[f"| {k} | {v} |" for k, v in by_route.items()],
        "\n### 우선순위별 분포\n",
        "| 우선순위 | 수량 |\n|---|---:|",
        *[f"| {k} | {v} |" for k, v in by_prio.items()],
        "\n## 2. P0 핵심 착수 후보\n",
        "| 단위 ID | 제목 | 적용 방식 | UE 셰이딩 모델 | Custom HLSL | Godot PoC | YEBIS·NPR 연계 |\n|---|---|---|---|---|---|---|",
        *[f"| `{r['name']}` | {r['title']} | {r['route']} | {r['shading_models']} | {r['custom_hlsl']} | {r['godot_shot'] or '웹/원본'} | {r['yebis_npr_link']} |" for r in p0_items],
        "\n## 3. 엔진 수정 검토(`엔진 검토`) 후보\n",
        "| 단위 ID | 제목 | 핵심 UE 노드/제약 | 검증 과제 |\n|---|---|---|---|",
        *[f"| `{r['name']}` | {r['title']} | {r['shading_models']} / {r['engine_nodes']} | {r['verify_task']} |" for r in engine_items],
    ]
    CATALOG_MD.write_text("\n".join(md) + "\n", encoding="utf-8")

    # Generate PORTING_DECISION_GUIDE.md
    guide = [
        "# MaterialLab 포팅 의사결정 가이드 (Godot 4.7.2 Mobile + YEBIS + NPR)\n",
        "## 1. 포팅 트랙 기준표\n",
        "| 적용 방식 | 채택 기준 | 대표 대상 (`SourceAssets`) | Godot 구현 형태 |",
        "|---|---|---|---|",
        "| **샘플** (`Godot Example`) | 단일 아키타입 효과 검증·레퍼런스 씬 비교 | `CharacterDeRezShader`, `Superlevel_Galaxy`, `F_MED_Dazzle`, `M_MED_Pencil_A` | `playforge/material_lab/demo/` 또는 `playforge/yebis/demo/npr/` 씬 |",
        "| **애드온** (`Reusable Addon`) | 복수 캐릭터 공용 셰이더·마테리얼 함수·팔레트 버스 | `M_CharacterParent_2023`, `M_MASTER_AnimeShading`, `M_AnimeOutline`, `Eye_System`, `Base_CharacterGMapColor`, `MF_ClothSimWPO_v2` | `addons/playforge_npr/` 및 신규 `playforge_material_lab` `.gdshaderinc` |",
        "| **엔진 검토** (`Engine Mod`) | Godot 4.7 Spatial Shader 미제공 렌더 버퍼/셰이딩 모델 의존 | `Character_SubsurfaceProfile` (`MSM_SubsurfaceProfile`), `M_Hair_2021` (`MSM_Hair`), `Stencil_ID_Definitions` (`CustomStencil`), `Character_Rim_Suite` (`PreSkinnedPosition`), `SceneColor_Blur` (`SceneTexture`) | `Godot` 엔진 브랜치 C++/RD 패치 필요성 대조 후 채택 |",
        "| **보류** (`Hold`) | 대용량 에셋 풀, UE 전용 ControlRig, RVT 15MB 캐시, 중복 레거시 | `Player_Female_Medium_Library` (33k 파일), `Core_Base_Head_3L_Rig`, `VT_ClothSimWPO_RVT` | 선별 아키타입만 추출하고 일괄 이식 보류 |",
        "\n## 2. UE 5.4 핵심 기술 vs Godot 4.7.2 대응 매핑\n",
        "| UE 기능 / 노드 | Godot 애드온/셰이더 대체안 | 엔진 수정 필요 여부 | YEBIS / NPR 연계 |",
        "|---|---|---|---|",
        "| `MSM_FromMaterialExpression` | 기능별 정적 `.gdshader` 프리셋 분기 | 불필요 | `playforge_npr` 셰이더 아키텍처 확장 |",
        "| `MSM_SubsurfaceProfile` | Pre-Integrated Skin LUT + 2-Lobe Specular | **검토** (Screen-Space SSS 훅) | `ml_skin_sss.gdshader` + NPR Stage 01 |",
        "| `MSM_Hair` (Marschner) | Kajiya-Kay Dual-Lobe + Strand Tangent Jitter | **검토** (Forward+ Hair 모델) | `ml_hair_aniso.gdshader` + NPR Stage 04 |",
        "| `CustomStencil` (`Stencil_ID`) | 저해상도 SubViewport 마스크 / Pass 분리 | **검토** (RD 스텐실 ID 버퍼) | YEBIS Selective Post / NPR Outline |",
        "| `PreSkinnedPosition` / `LocalBounds` | 정점 컬러 / UV2 바인드포즈 베이크 | **검토** (Skinning 전 정점 Varying) | Rim gradient / Procedural FPMesh Offset |",
        "| `CurveAtlasRowParameter` | 2D LUT Strip (`height=N`) / `Texture2DArray` | 불필요 | YEBIS LUT Baker / NPR Ramp 통합 |",
        "| `MaterialCollectionParameter` (MPC) | `ProjectSettings` Global Shader Uniforms | 불필요 | YEBIS Exposure / Sun 방향 실시간 동기화 |",
        "| `DitherTemporalAA` | Alpha Scissor + Bayer 4x4 디더 (`ALPHA_HASH`) | 조건부 (Mobile TAA 여부) | LOD 페이드·반투명 헤어 경량 처리 |",
    ]
    GUIDE_MD.write_text("\n".join(guide) + "\n", encoding="utf-8")

    print(json.dumps(stats, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
