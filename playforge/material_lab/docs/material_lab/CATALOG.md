# PlayForge Material Lab 에셋·재질·셰이더 카탈로그

> 원본: `UE Content` (UE 5.4) · 총 **102개 분석 단위**

## 1. 요약 통계

### 분류별 분포

| 분류 | 수량 |
|---|---:|
| 마스터 셰이더 | 22 |
| 재질 함수·레이어 | 28 |
| 캐릭터 아키타입 | 31 |
| 파트·액세서리·비플레이어 | 14 |
| 참조·보류 | 7 |

### 포팅 적용 방식별 분포

| 적용 방식 | 수량 |
|---|---:|
| 애드온 | 27 |
| 엔진 검토 | 9 |
| 샘플 | 46 |
| 보류 | 19 |
| 관리 폴더 | 1 |

### 우선순위별 분포

| 우선순위 | 수량 |
|---|---:|
| P0 | 22 |
| P1 | 37 |
| P2 | 28 |
| P3 | 14 |
| — | 1 |

## 2. P0 핵심 착수 후보

| 단위 ID | 제목 | 적용 방식 | UE 셰이딩 모델 | Custom HLSL | Godot PoC | YEBIS·NPR 연계 |
|---|---|---|---|---|---|---|
| `M_CharacterParent_2023` | Character Parent 2023 마스터 | 애드온 | MSM_FromMaterialExpression, MSM_SubsurfaceProfile | No | poc_01_char_parent | NPR(Custom Lighting)+YEBIS(ACES) |
| `M_Character_Legacy_MASTER` | Character 레거시 마스터 | 애드온 | MSM_FromMaterialExpression | No | 웹/원본 | NPR(Multi-Layer PBR) |
| `M_MASTER_AnimeShading` | Anime Master 셀 셰이딩 | 애드온 | MSM_Cloth | Yes | poc_02_anime_shading | NPR(4-Tone Toon)+YEBIS(TOD/LUT) |
| `M_AnimeOutline` | Anime Inverted-Hull 외곽선 | 애드온 | MSM_Unlit | No | poc_03_anime_outline | NPR(Inverted Hull Outline) |
| `VRM4U_MToon` | VRM4U MToon 애니메이션 셰이더 | 애드온 | MSM_Unlit | Yes | poc_04_vrm_mtoon | NPR(MToon/MatCap)+FOV Fix |
| `Eye_System` | Eye 차세대 눈동자 시스템 | 애드온 | MSM_DefaultLit, MSM_FromMaterialExpression, MSM_SubsurfaceProfile | Yes | poc_05_eye | NPR(Eye Highlight)+Parallax |
| `M_Hair_2021_HairLightingModel` | Hair 2021 이중 로브 헤어 셰이더 | 엔진 검토 | MSM_DefaultLit, MSM_Hair | No | poc_06_hair_aniso | 엔진 MSM_Hair vs Kajiya-Kay |
| `Character_SubsurfaceProfile` | Character Subsurface Profile (피부) | 엔진 검토 | MSM_SubsurfaceProfile | No | poc_07_skin_sss | NPR(Skin LUT) vs Screen-Space SSS |
| `GlobalMaterialParameters_Bus` | 전역 머티리얼 파라미터 컬렉션 (MPC) | 애드온 | — | No | 웹/원본 | YEBIS(Exposure/Sun Sync) |
| `MF_ClothFuzz_TechArt` | 직물 벨벳 Fuzz 미세광 함수 | 애드온 | MSM_Cloth | No | 웹/원본 | NPR(Rim/Fuzz) |
| `MF_ThinFilm_TechArt` | 박막 간섭 무지개 반사 함수 | 애드온 | — | No | 웹/원본 | NPR(Iridescent/ThinFilm) |
| `Character_Rim_Suite` | 캐릭터 림라이트 함수군 (PreSkin/Mask) | 엔진 검토 | — | No | 웹/원본 | NPR(Rim)+PreSkinned 체크 |
| `Base_CharacterGMapColor` | 그레이스케일+그라디언트맵 색상화 | 애드온 | — | No | 웹/원본 | NPR(Ramp/LUT)+Palette |
| `Core_HideElementsWithVertexColor` | 정점 컬러 부위 숨김/LOD 마스킹 | 애드온 | — | No | 웹/원본 | Modular Parts Mask |
| `MF_ClothSimWPO_v2` | 정점 셰이더 기반 천/망토 흔들림 WPO | 애드온 | — | No | poc_10_cloth_wpo | Cloth(Physics vs Shader WPO) |
| `Superlevel_Galaxy` | 슈퍼레벨 갤럭시 스크린스페이스 시차 | 샘플 | — | No | poc_09_superlevel_thinfilm | YEBIS(Bloom/Star) |
| `Anime_CurveAtlas_TOD` | 시간대(TOD) 커브 아틀라스 & 역LUT | 애드온 | — | No | 웹/원본 | NPR(Toon Ramp)+YEBIS(LUT) |
| `F_MED_Lexa` | 렉사 (Lexa) — 2D/3D 셀 애니메이션 대표 | 애드온 | MSM_DefaultLit, MSM_FromMaterialExpression | No | 웹/원본 | NPR(Anime Face/Outline)+YEBIS |
| `F_MED_Dazzle` | 다즐 (Dazzle) — 하프톤 망점/외곽선 | 샘플 | MSM_Cloth, MSM_FromMaterialExpression, MSM_Unlit | No | 웹/원본 | NPR(Halftone/Outline) |
| `M_MED_Teriyaki_Fish_Toon` | 툰 피쉬스틱 — 완전 카툰 변형 아키타입 | 샘플 | MSM_Cloth, MSM_DefaultLit, MSM_Unlit | No | 웹/원본 | NPR(Toon)+Swatch Cube |
| `M_MED_Pencil_A` | 펜슬(Pencil A) — 크로스해칭 스케치 | 샘플 | MSM_Cloth, MSM_DefaultLit, MSM_Unlit | Yes | 웹/원본 | NPR(Sketch/Cross-Hatch) |
| `Player_Base_Female_Male` | 플레이어 남녀 표준 Base 바디·머티리얼 | 애드온 | MSM_FromMaterialExpression, MSM_SubsurfaceProfile | No | 웹/원본 | Base Character Rig |

## 3. 엔진 수정 검토(`엔진 검토`) 후보

| 단위 ID | 제목 | 핵심 UE 노드/제약 | 검증 과제 |
|---|---|---|---|
| `MFC_EyeShader_MSM_Eye` | MFC EyeShader (MSM_Eye 모델) | MSM_Eye / PreSkinnedNormal, PreSkinnedPos, TangentOutput, VertexInterp | Godot spatial light()로 MSM_Eye 홍채 산란 재현 시 엔진 수정 불필요 여부 대조 |
| `M_Hair_2021_HairLightingModel` | Hair 2021 이중 로브 헤어 셰이더 | MSM_DefaultLit, MSM_Hair / PreSkinnedNormal, VertexInterp, VirtualTexture | Forward Mobile에서 Kajiya-Kay 이중 로브 근사와 엔진 Marschner 셰이딩 모델 품질/비용 비교 |
| `Character_SubsurfaceProfile` | Character Subsurface Profile (피부) | MSM_SubsurfaceProfile / QualitySwitch | 모바일은 Pre-Integrated Skin LUT(애드온)로 대체하고 데스크톱 화면공간 SSS 엔진 훅 필요성 검토 |
| `SceneColor_Blur` | SceneColor 블러 (고비용 화면 샘플링) | — / FeatureLevel, SceneTexture | 재질별 SceneColor 복사 대신 YEBIS 다운샘플 블러 버퍼를 전역 텍스처로 공유하는 구조 비교 |
| `Stencil_ID_Definitions` | 커스텀 스텐실 ID 파이프라인 정의 | — / — | Godot Forward Mobile은 CustomStencil 미지원 — SubViewport 마스크 vs 엔진 RenderSceneBuffers 스텐실 패치 비교 |
| `Character_Rim_Suite` | 캐릭터 림라이트 함수군 (PreSkin/Mask) | — / MPC, PreSkinnedBounds, PreSkinnedNormal, PreSkinnedPos, QualitySwitch, VertexInterp | Godot 4.7 Spatial Shader에 PreSkinnedPosition 미제공 — 바인드포즈 UV/정점색 베이크 vs 엔진 Varying 추가 검토 |
| `DitherTemporalAA_Core` | DitherTemporalAA 투명/LOD 페이드 | — / PreSkinnedPos, VertexInterp | Godot 4.7 Alpha Scissor + Bayer 4x4 디더 대안 vs Forward Mobile TAA/FSR 지원 필요성 평가 |
| `MF_FPMeshCameraOffset` | 1인칭/근접 카메라 오프셋 & FOV | — / MPC, PreSkinnedBounds, PreSkinnedPos, VertexInterp | Godot 4.7 `POSITION = PROJECTION_MATRIX * ...` 정점 오프셋으로 재현 가능 여부 검증 |
| `F_MED_TheHerald` | 더 헤럴드 — 깃털 시뮬레이션 & 구형 법선 | MSM_DefaultLit, MSM_FromMaterialExpression, MSM_Unlit / PreSkinnedBounds, PreSkinnedNormal, PreSkinnedPos, VertexInterp, VirtualTexture | 스켈레탈 메시 구형 법선 전사(Sphere Normal)를 버텍스 컬러 베이크로 대체 가능한지 검증 |
